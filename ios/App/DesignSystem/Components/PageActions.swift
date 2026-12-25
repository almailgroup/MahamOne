import SwiftUI

// A page's buttons, the way an iPhone app has them: the page writes them as
// it always did (`WebButton`, `DropdownMenu`…), and its header puts them
// where they belong: "+" at the top for the new record, everything else in
// the "⋯" menu beside it, and a record's main steps as large buttons under
// its title.
//
// How: the header keeps the buttons in the page, unseen, in "collecting"
// mode. Each one then draws nothing and says what it is (`PageAction`); the
// header draws those natively. The buttons themselves stay alive in the
// page, so what they own (a sheet, a question, a spinner) works from there.

/// What a button does when it is tapped, always the latest: the header
/// keeps the box, and the button puts its newest action in it each time it
/// is drawn (an export exports what the list shows now).
@MainActor
final class PageActionBox {
  private(set) var run: () -> Void = {}

  func keep(_ action: @escaping () -> Void) { run = action }
}

/// One of a page's buttons, as its header draws it.
struct PageAction: Identifiable, Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    case button
    /// A menu of its own inside the "⋯" menu.
    case group([PageAction])
    /// A line between two groups.
    case divider
  }

  let box: PageActionBox
  var kind: Kind = .button
  var title = ""
  var icon: Icon?
  /// The page's main step (a primary button).
  var primary = false
  var danger = false
  var enabled = true
  var loading = false
  var checked = false
  /// One of the large buttons under a record's title (`pageTile()`).
  var tile = false

  var id: ObjectIdentifier { ObjectIdentifier(box) }

  static func == (a: PageAction, b: PageAction) -> Bool {
    a.box === b.box && a.kind == b.kind && a.title == b.title && a.icon == b.icon && a.primary == b.primary
      && a.danger == b.danger && a.enabled == b.enabled && a.loading == b.loading && a.checked == b.checked
      && a.tile == b.tile
  }

  var isButton: Bool { kind == .button }

  /// The icons that mean "make a new one": the header shows them as "+".
  var makesNew: Bool {
    switch icon {
    case .plus, .filePlus2, .userPlus: true
    default: false
    }
  }

  @MainActor
  func run() { box.run() }
}

struct PageActionsKey: PreferenceKey {
  static var defaultValue: [PageAction] { [] }

  static func reduce(value: inout [PageAction], nextValue: () -> [PageAction]) {
    value += nextValue()
  }
}

extension EnvironmentValues {
  /// Buttons say what they are instead of drawing themselves (`PageActionsHost`).
  @Entry var collectsPageActions = false
  /// The buttons inside are a record's large buttons (`pageTile()`).
  @Entry var pageActionTile = false
  /// The buttons inside go to the page's "⋯" (a report's Export and Print), when its header has one.
  @Entry var buttonsInPageMenu = false
  /// The page's "⋯" ends with Ask AI, when the company has it on (`RouteView`).
  @Entry var asksAI = false
}

extension View {
  /// What a sheet shows starts afresh: a button that opens one hands it its
  /// surroundings, and in a title bar's menu those say "draw nothing".
  func ownPage() -> some View {
    environment(\.collectsPageActions, false)
      .environment(\.pageActionTile, false)
      .environment(\.asksAI, false)
      .environment(\.hasMenuGlow, false)
      .environment(\.cardDepth, nil)
      .environment(\.buttonsInPageMenu, false)
      .environment(\.selectLook, .field)
      .environment(\.plainButtons, false)
      .environment(PageMenuParts?.none)
  }

  /// This button is in the page's "⋯", not where it is written.
  func inPageMenu() -> some View { environment(\.buttonsInPageMenu, true) }

  /// This button is one of the large ones under a record's title, not in its "⋯" menu.
  func pageTile() -> some View { environment(\.pageActionTile, true) }
}

/// Says what a button is, in its place: nothing is drawn.
struct PageActionProbe: View {
  let title: String
  var icon: Icon?
  var primary = false
  var danger = false
  var loading = false
  var checked = false
  let action: () -> Void
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.pageActionTile) private var tile
  @State private var box = PageActionBox()

  var body: some View {
    let _ = box.keep(action)
    Color.clear
      .frame(width: 0, height: 0)
      .preference(
        key: PageActionsKey.self,
        value: [
          PageAction(
            box: box, title: title, icon: icon, primary: primary, danger: danger, enabled: isEnabled,
            loading: loading, checked: checked, tile: tile)
        ])
  }
}

/// The buttons that parts of a page put in its "⋯" (`buttonsInPageMenu`): a
/// report's Export and Print are written with the report, and shown up there.
@MainActor
@Observable
final class PageMenuParts {
  private(set) var actions: [PageAction] = []
  /// A form's buttons besides Save (`stickyActions`).
  var form: [PageAction] = []

  func set(_ action: PageAction) {
    if let index = actions.firstIndex(where: { $0.id == action.id }) {
      if actions[index] != action { actions[index] = action }
    } else {
      actions.append(action)
    }
  }

  func remove(_ box: PageActionBox) {
    actions.removeAll { $0.box === box }
  }
}

/// One such button, in its place: nothing is drawn there.
struct PageMenuButton: View {
  let title: String
  var icon: Icon?
  var danger = false
  var loading = false
  let action: () -> Void
  @Environment(\.isEnabled) private var isEnabled
  @Environment(PageMenuParts.self) private var parts: PageMenuParts?
  @State private var box = PageActionBox()

  var body: some View {
    let _ = box.keep(action)
    let now = PageAction(
      box: box, title: title, icon: icon, danger: danger, enabled: isEnabled, loading: loading)
    Color.clear
      .frame(width: 0, height: 0)
      .onChange(of: now, initial: true) { _, latest in parts?.set(latest) }
      .onAppear { parts?.set(now) }
      .onDisappear { parts?.remove(box) }
  }
}

/// A line between the groups of the "⋯" menu, in its place.
struct PageActionDivider: View {
  @State private var box = PageActionBox()

  var body: some View {
    Color.clear
      .frame(width: 0, height: 0)
      .preference(key: PageActionsKey.self, value: [PageAction(box: box, kind: .divider)])
  }
}

/// Buttons that share one entry: tapped, it opens a small menu of them
/// ("Send": by email, by WhatsApp, a reminder). Only for a page's buttons.
struct PageActionGroup<Content: View>: View {
  let title: String
  var icon: Icon?
  /// The page's main step.
  var primary = false
  var loading = false
  @ViewBuilder let content: () -> Content
  @Environment(\.pageActionTile) private var tile
  @State private var box = PageActionBox()

  var body: some View {
    let box = self.box
    let title = self.title
    let icon = self.icon
    let tile = self.tile
    let primary = self.primary
    let loading = self.loading
    ZStack { content() }
      .transformPreference(PageActionsKey.self) { value in
        let inside = value.filter { $0.kind != .divider }
        // Nothing inside, nothing to show; one thing inside is that thing.
        guard var only = inside.first else {
          value = []
          return
        }
        if inside.count == 1 {
          only.tile = tile
          only.primary = primary
          if tile {
            only.title = title
            only.icon = icon ?? only.icon
          }
          value = [only]
        } else {
          value = [
            PageAction(
              box: box, kind: .group(value), title: title, icon: icon, primary: primary,
              loading: loading || inside.contains { $0.loading }, tile: tile)
          ]
        }
      }
  }
}

/// The page's buttons, unseen, telling `actions` what they are.
struct PageActionsHost<Content: View>: View {
  @Binding var actions: [PageAction]
  @ViewBuilder let content: () -> Content

  var body: some View {
    ZStack { content() }
      .environment(\.collectsPageActions, true)
      .frame(width: 0, height: 0)
      .opacity(0)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .onPreferenceChange(PageActionsKey.self) { [$actions] found in
        $actions.wrappedValue = found
      }
  }
}

/// A list of buttons as a native menu's rows.
struct PageActionRows: View {
  let actions: [PageAction]

  var body: some View {
    ForEach(Self.tidy(actions)) { action in
      switch action.kind {
      case .divider:
        Divider()
      case .group(let inside):
        Menu {
          PageActionRows(actions: inside)
        } label: {
          PageActionLabel(action: action)
        }
      case .button:
        Button(role: action.danger ? .destructive : nil) {
          action.run()
        } label: {
          PageActionLabel(action: action)
        }
        .disabled(!action.enabled || action.loading)
      }
    }
  }

  /// No line at the start or the end, nor two together.
  private static func tidy(_ actions: [PageAction]) -> [PageAction] {
    var out: [PageAction] = []
    for action in actions {
      if action.kind == .divider, out.isEmpty || out.last?.kind == .divider { continue }
      out.append(action)
    }
    while out.last?.kind == .divider { out.removeLast() }
    return out
  }
}

private struct PageActionLabel: View {
  let action: PageAction

  var body: some View {
    if action.checked {
      Label(action.title, systemImage: "checkmark")
    } else if let icon = action.icon {
      Label {
        Text(action.title)
      } icon: {
        Image(icon.rawValue).renderingMode(.template)
      }
    } else {
      Text(action.title)
    }
  }
}

/// What a page has at the top end: "⋯" with everything else (Ask AI last,
/// told which page it is on), then "+" (or the page's main step in a word).
struct PageToolbarItems: View {
  let actions: [PageAction]
  @Environment(\.asksAI) private var asksAI
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let main = Self.main(actions)
    let rest = actions.filter { $0.id != main?.id }
    if asksAI || rest.contains(where: { $0.kind != .divider }) {
      Menu {
        PageActionRows(actions: rest)
        if asksAI {
          Section {
            Button {
              model.ai.open()
            } label: {
              Label {
                Text(t("Ask AI"))
              } icon: {
                Image(Icon.sparkles.rawValue).renderingMode(.template)
              }
            }
          }
        }
      } label: {
        if rest.contains(where: \.loading) {
          ProgressView()
        } else {
          Image(systemName: "ellipsis")
        }
      }
      .accessibilityLabel(Text(t("More actions")))
    }
    if let main {
      Button {
        main.run()
      } label: {
        if main.loading {
          ProgressView()
        } else if main.makesNew {
          Image(systemName: "plus")
        } else {
          Text(main.title).fontWeight(.semibold)
        }
      }
      .disabled(!main.enabled || main.loading)
      .accessibilityLabel(Text(main.title))
    }
  }

  /// The page's main step: its primary button, when it is a "new" one or its
  /// words are short enough for the title bar (else it is the first in "⋯").
  static func main(_ actions: [PageAction]) -> PageAction? {
    guard let found = actions.first(where: { $0.isButton && $0.primary }) else { return nil }
    return found.makesNew || found.title.count <= 12 ? found : nil
  }
}

extension PageAction {
  /// A record's large buttons: those it names (`pageTile()`), three at most, else its main step when
  /// that isn't a new record (a "+" in the title bar).
  static func tiles(_ actions: [PageAction]) -> [PageAction] {
    let named = actions.filter(\.tile)
    if !named.isEmpty { return Array(named.prefix(3)) }
    return actions.first { $0.isButton && $0.primary && !$0.makesNew }.map { [$0] } ?? []
  }
}

/// A record's main steps under its title: up to three large buttons, the
/// page's main one filled. One alone is a wide button.
struct PageActionTiles: View {
  let actions: [PageAction]
  @Environment(\.palette) private var palette

  /// All of them or none: an emoji beside a line icon looks like a mistake.
  private var emojis: Bool { actions.allSatisfy { $0.icon == nil || $0.icon?.emoji != nil } }

  var body: some View {
    if actions.count == 1, let only = actions.first {
      wide(only)
    } else {
      HStack(spacing: 10) {
        ForEach(actions) { action in
          tile(action, emojis: emojis)
        }
      }
    }
  }

  @ViewBuilder
  private func tile(_ action: PageAction, emojis: Bool) -> some View {
    let face = PageActionTileFace(action: action, emojis: emojis)
    if case .group(let inside) = action.kind {
      Menu {
        PageActionRows(actions: inside)
      } label: {
        face
      }
      .disabled(action.loading)
    } else {
      Button {
        action.run()
      } label: {
        face
      }
      .buttonStyle(PressedScale())
      .disabled(!action.enabled || action.loading)
      .opacity(action.enabled ? 1 : 0.5)
    }
  }

  @ViewBuilder
  private func wide(_ action: PageAction) -> some View {
    let shape = RoundedRectangle(cornerRadius: NativeMetrics.radius, style: .continuous)
    let face = HStack(spacing: 8) {
      if action.loading {
        ProgressView().tint(action.primary ? palette.onPrimary : palette.primary(600))
      } else if let icon = action.icon {
        IconView(icon, size: 18)
      }
      Text(action.title).lineLimit(1).minimumScaleFactor(0.8)
    }
    .font(.web(17, .semibold))
    .foregroundStyle(action.primary ? palette.onPrimary : palette.primary(700))
    .frame(maxWidth: .infinity, minHeight: 50)
    .padding(.horizontal, 16)
    .background(action.primary ? palette.primarySolid : palette.surface, in: shape)
    .contentShape(shape)
    if case .group(let inside) = action.kind {
      Menu {
        PageActionRows(actions: inside)
      } label: {
        face
      }
      .disabled(action.loading)
    } else {
      Button {
        action.run()
      } label: {
        face
      }
      .buttonStyle(PressedScale())
      .disabled(!action.enabled || action.loading)
      .opacity(action.enabled ? 1 : 0.5)
    }
  }
}

private struct PageActionTileFace: View {
  let action: PageAction
  let emojis: Bool
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: NativeMetrics.radius, style: .continuous)
    let ink = action.primary ? palette.onPrimary : palette.primary(700)
    VStack(spacing: 5) {
      if action.loading {
        ProgressView().tint(ink).frame(height: 22)
      } else if let icon = action.icon {
        if emojis {
          EmojiIcon(icon, size: 22).frame(height: 24)
        } else {
          IconView(icon, size: 22)
        }
      }
      Text(action.title)
        .font(.web(13, action.primary ? .semibold : .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }
    .foregroundStyle(ink)
    .padding(.horizontal, 6)
    .frame(maxWidth: .infinity, minHeight: 66)
    .background(action.primary ? palette.primarySolid : palette.surface, in: shape)
    .contentShape(shape)
  }
}
