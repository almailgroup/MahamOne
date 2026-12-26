import Observation
import SwiftUI

/// What pages need to know about the screen round them.
@MainActor
@Observable
final class ShellChrome {
  var keyboardVisible = false
  /// The search over everything is on screen.
  var searchOpen = false {
    didSet { GlowPause.hold() }
  }
  /// An item to show over the items' list (the assistant found it).
  var itemToOpen: String?
  /// The screen's safe area and size, measured at the root of the shell.
  var safeArea = EdgeInsets()
  var screenSize = CGSize(width: 390, height: 844)
}

/// A page: grey behind its white groups, scrolling under the iPhone's own
/// title bar and tab bar, 16pt at the sides (wider on an iPad). With
/// `refresh`, pulling down reloads it, with the refresh haptic.
struct WebPage<Content: View>: View {
  private let spacing: CGFloat
  private let refresh: (@Sendable () async -> Void)?
  private let content: Content
  @Environment(\.palette) private var palette
  /// The banner of an app the person may only look at (`AppGateView`).
  @Environment(\.appViewOnly) private var viewOnly
  /// The page's width, for wider margins on an iPad.
  @State private var width: CGFloat = 0
  /// What the page's parts put in its "⋯"; a form's page shares the form's (`stickyActions`).
  @State private var ownMenu = PageMenuParts()
  @Environment(PageMenuParts.self) private var formMenu: PageMenuParts?
  /// The page has slid in: what is below the fold is drawn too (`AfterOpening`).
  @State private var settled = PageSettling.atOnce

  /// `spacing` between the page's sections.
  init(
    spacing: CGFloat = 0, refresh: (@Sendable () async -> Void)? = nil, @ViewBuilder content: () -> Content
  ) {
    self.spacing = spacing
    self.refresh = refresh
    self.content = content()
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: spacing) {
        if let viewOnly {
          // 20pt above the page, whatever its spacing.
          AppViewOnlyBanner(text: viewOnly).padding(.bottom, max(0, 20 - spacing))
        }
        content
      }
      .environment(\.cardDepth, 0)
      .environment(formMenu ?? ownMenu)
      .environment(\.pageSettled, settled)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, Self.margin(width))
      // On an iPad the page stays 1,280pt wide at most, in the middle.
      .frame(maxWidth: 1280)
      .frame(maxWidth: .infinity)
      .padding(.top, 8)
      .padding(.bottom, 32)
    }
    .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
    .scrollDismissesKeyboard(.interactively)
    #if DEBUG
      // Preview mode's screenshots of what is below the fold.
      .defaultScrollAnchor(PreviewMode.isOn ? PreviewMode.options.scroll.map { UnitPoint(x: 0.5, y: $0) } : nil)
    #endif
    .modifier(PullToRefresh(action: refresh))
    .onScrollPhaseChange { _, phase in
      if phase == .interacting { OpenRow.close() }
    }
    .background { PageBackdrop() }
    .task {
      guard !settled else { return }
      try? await Task.sleep(for: PageSettling.wait)
      // Left before that: it goes on once the page is back.
      if !Task.isCancelled { withAnimation(WebMotion.fade) { settled = true } }
    }
  }
}

/// The lower part of a long page, which comes once the page has slid in: a
/// tap answers at once instead of waiting for cards nobody sees yet. Only
/// for what is below the fold on an iPhone; an iPad draws it all as it opens.
struct AfterOpening<Content: View>: View {
  @ViewBuilder let content: () -> Content
  @Environment(\.pageSettled) private var settled

  var body: some View {
    if settled { content() }
  }
}

extension EnvironmentValues {
  /// The page has slid in (`AfterOpening`); true off a page.
  @Entry var pageSettled = true
}

@MainActor
private enum PageSettling {
  static let wait = Duration.milliseconds(420)

  static var atOnce: Bool {
    #if DEBUG
      // Preview mode's screenshots of what is below the fold.
      if PreviewMode.isOn, PreviewMode.options.scroll != nil { return true }
    #endif
    return UIDevice.current.userInterfaceIdiom != .phone
  }
}

extension WebPage {
  /// The web's page margins by width: 16pt on a phone, 24pt from 640pt, 32pt from 1,024pt.
  static func margin(_ width: CGFloat) -> CGFloat {
    width >= 1024 ? 32 : width >= 640 ? 24 : 16
  }
}

/// Pull to refresh, when the page can reload: felt as it starts, and as the new figures land.
private struct PullToRefresh: ViewModifier {
  let action: (@Sendable () async -> Void)?

  func body(content: Content) -> some View {
    if let action {
      content.refreshable {
        await Haptics.refresh()
        await action()
        await MainActor.run { Haptics.play(.refreshed) }
      }
    } else {
      content
    }
  }
}

/// A page's title and buttons, in the iPhone's own title bar: a large title
/// on a main page, a small one with the back button on a page opened from
/// it (`breadcrumb`); "+" and "⋯" at the end (`PageToolbarItems`). In the
/// page itself, only the description, in grey. With `keepsActions` the
/// buttons stay in the page (a calendar's previous and next); with
/// `largeSteps` the page's main steps are large buttons under the
/// description, as a record's are (a pay run's).
struct PageHeader<Actions: View>: View {
  let title: String
  var description: String?
  var breadcrumb: String?
  private let keepsActions: Bool
  private let largeSteps: Bool
  private let actions: () -> Actions
  @Environment(\.palette) private var palette
  @Environment(\.asksAI) private var asksAI
  @Environment(PageMenuParts.self) private var menu: PageMenuParts?
  @State private var found: [PageAction] = []

  /// `onBreadcrumb` is the back button's own work now; pages still say
  /// where they lead for the address they came from.
  init(
    _ title: String, description: String? = nil, breadcrumb: String? = nil,
    onBreadcrumb: (() -> Void)? = nil, keepsActions: Bool = false, largeSteps: Bool = false,
    @ViewBuilder actions: @escaping () -> Actions
  ) {
    self.title = title
    self.description = description
    self.breadcrumb = breadcrumb
    self.keepsActions = keepsActions
    self.largeSteps = largeSteps
    self.actions = actions
  }

  var body: some View {
    let tiles = largeSteps ? PageAction.tiles(found) : []
    let others: [PageAction] = found.filter { action in !tiles.contains { $0.id == action.id } }
    let rest: [PageAction] = others + (menu?.form ?? []) + (menu?.actions ?? [])
    VStack(alignment: .leading, spacing: 12) {
      if let description, !description.isEmpty {
        Text(description)
          .font(.web(15))
          .foregroundStyle(palette.slate(500))
          .fixedSize(horizontal: false, vertical: true)
      }
      if keepsActions {
        FlowLayout(spacing: 8, lineSpacing: 8) { actions() }
      }
      if !tiles.isEmpty { PageActionTiles(actions: tiles) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.bottom, keepsActions || !tiles.isEmpty || !(description ?? "").isEmpty ? 16 : 0)
    .background {
      if !keepsActions, Actions.self != EmptyView.self {
        PageActionsHost(actions: $found, content: actions)
      }
    }
    .pageTitle(title, large: breadcrumb == nil)
    .toolbar {
      if asksAI || !rest.isEmpty {
        ToolbarItemGroup(placement: .topBarTrailing) {
          PageToolbarItems(actions: rest)
        }
      }
    }
  }
}

extension PageHeader where Actions == EmptyView {
  init(_ title: String, description: String? = nil, breadcrumb: String? = nil, onBreadcrumb: (() -> Void)? = nil) {
    self.init(title, description: description, breadcrumb: breadcrumb, onBreadcrumb: onBreadcrumb) { EmptyView() }
  }
}

extension View {
  /// The page's name in the title bar: large on a main page, small on one opened from it.
  func pageTitle(_ title: String, large: Bool) -> some View {
    navigationTitle(Text(title))
      .navigationBarTitleDisplayMode(large ? .large : .inline)
  }
}

/// A page that shows its name in large letters itself (a record's): the title bar takes it over
/// once it has scrolled away.
struct ScrolledTitle: View {
  let title: String
  let shown: Bool

  var body: some View {
    Text(title)
      .font(.web(17, .semibold))
      .lineLimit(1)
      .opacity(shown ? 1 : 0)
      .accessibilityHidden(!shown)
  }
}

/// Views in rows that wrap, as CSS `flex-wrap` does.
struct FlowLayout: Layout {
  var spacing: CGFloat = 8
  var lineSpacing: CGFloat = 8

  /// Each piece's own size, and the lines for the widths asked about: SwiftUI asks for several
  /// before it places them. It starts afresh when the pieces change.
  struct Cache {
    var ideals: [CGSize] = []
    var lines: [CGFloat: [Row]] = [:]
  }

  func makeCache(subviews: Subviews) -> Cache { Cache() }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
    let rows = arranged(width: proposal.width ?? .infinity, subviews: subviews, cache: &cache)
    let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
    let width = rows.map(\.width).max() ?? 0
    return CGSize(width: width, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
    var y = bounds.minY
    for row in arranged(width: bounds.width, subviews: subviews, cache: &cache) {
      var x = bounds.minX
      for (index, size) in row.items {
        subviews[index].place(
          at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
        x += size.width + spacing
      }
      y += row.height + lineSpacing
    }
  }

  struct Row {
    var items: [(index: Int, size: CGSize)] = []
    var width: CGFloat = 0
    var height: CGFloat = 0
  }

  private func arranged(width: CGFloat, subviews: Subviews, cache: inout Cache) -> [Row] {
    if let known = cache.lines[width] { return known }
    if cache.ideals.count != subviews.count { cache.ideals = subviews.map { $0.sizeThatFits(.unspecified) } }
    let rows = arrange(width: width, subviews: subviews, ideals: cache.ideals)
    cache.lines[width] = rows
    return rows
  }

  /// A piece at its own width, or, when that is wider than the line (a long
  /// sentence), wrapped to the line: never wider than the page.
  private func fitted(_ subview: LayoutSubview, ideal: CGSize, within width: CGFloat) -> CGSize {
    guard width.isFinite, ideal.width > width else { return ideal }
    return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
  }

  private func arrange(width: CGFloat, subviews: Subviews, ideals: [CGSize]) -> [Row] {
    var rows: [Row] = []
    var row = Row()
    for index in subviews.indices {
      let measured = fitted(subviews[index], ideal: ideals[index], within: width)
      let needed = row.items.isEmpty ? measured.width : row.width + spacing + measured.width
      if !row.items.isEmpty, needed > width {
        rows.append(row)
        row = Row()
      }
      row.width = row.items.isEmpty ? measured.width : row.width + spacing + measured.width
      row.height = max(row.height, measured.height)
      row.items.append((index, measured))
    }
    if !row.items.isEmpty { rows.append(row) }
    return rows
  }
}

/// The web's `EmptyState`: centred, 24×56pt padding, a 68pt primary-50
/// circle with its emoji, the title (16pt, 600) and the
/// description (14pt slate-500, at most 384pt wide), then the action.
struct WebEmptyState<Action: View>: View {
  var icon: Icon?
  let title: String
  var description: String?
  private let action: Action
  @Environment(\.palette) private var palette

  init(icon: Icon? = nil, title: String, description: String? = nil, @ViewBuilder action: () -> Action) {
    self.icon = icon
    self.title = title
    self.description = description
    self.action = action()
  }

  var body: some View {
    VStack(spacing: 0) {
      if let icon {
        EmojiIcon(icon, size: icon.emoji == nil ? 24 : 34)
          .foregroundStyle(palette.primary(600))
          .frame(width: 68, height: 68)
          .background(palette.primary(50), in: Circle())
          .padding(.bottom, 16)
      }
      Text(title)
        .font(.web(16, .semibold))
        .foregroundStyle(palette.slate(900))
        .multilineTextAlignment(.center)
      if let description {
        Text(description)
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .multilineTextAlignment(.center)
          .frame(maxWidth: 384)
          .padding(.top, 4)
      }
      if Action.self != EmptyView.self {
        action.padding(.top, 20)
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 24)
    .padding(.vertical, 56)
  }
}

extension WebEmptyState where Action == EmptyView {
  init(icon: Icon? = nil, title: String, description: String? = nil) {
    self.init(icon: icon, title: title, description: description) { EmptyView() }
  }
}

/// No skeletons on the web: a 16pt spinning `Loader2` with 14pt slate-500 text.
struct Spinner: View {
  var label: String?
  @Environment(\.palette) private var palette

  init(_ label: String? = nil) {
    self.label = label
  }

  var body: some View {
    HStack(spacing: 8) {
      SpinningIcon(size: 16)
      if let label {
        Text(label)
      }
    }
    .font(.web(14))
    .foregroundStyle(palette.slate(500))
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(label ?? t("Loading")))
  }
}
