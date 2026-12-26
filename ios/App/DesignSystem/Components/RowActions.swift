import MahamKit
import SwiftUI
import UIKit

// What a row of a list can do without opening it. Swiped, as in Mail: its main action towards the
// end of the line, one or two more towards the start; all the way, the first is done at once. Held,
// a menu has them all, with the rest. Both are only quicker ways: everything is on the record's
// own page too.

/// One thing a row can do.
@MainActor
struct RowAction: Identifiable {
  let label: String
  let icon: Icon
  var tint: RowTint = .primary
  /// Red in the menu: it takes something back.
  var danger = false
  let run: () -> Void
  var id: String { label }
}

/// A row's actions. Asked for only when the row is swiped or held.
@MainActor
struct RowActions {
  /// Swiped towards the end of the line.
  var main: RowAction?
  /// Swiped towards the start: the first is the one done by a full swipe.
  var others: [RowAction] = []
  /// Only in the menu.
  var more: [RowAction] = []

  var all: [RowAction] { (main.map { [$0] } ?? []) + others + more }
}

extension View {
  /// Swipes and a press-and-hold menu for a row of a `ListCard`.
  func rowActions(_ actions: @escaping @MainActor () -> RowActions) -> some View {
    modifier(RowActionsModifier(actions: actions))
  }
}

/// The one row left open by a swipe: the next swipe, a scroll or a tap closes it.
@MainActor
enum OpenRow {
  private static var id: UUID?
  private static var shut: (() -> Void)?
  /// The row under the finger: it is not closed from under it.
  static var dragged: UUID?

  static func opened(_ row: UUID, shut: @escaping () -> Void) {
    if id != row { close() }
    id = row
    self.shut = shut
  }

  static func closed(_ row: UUID) {
    if id == row {
      id = nil
      shut = nil
    }
  }

  static func close() {
    guard id == nil || id != dragged else { return }
    let shut = shut
    id = nil
    self.shut = nil
    shut?()
  }
}

private struct RowActionsModifier: ViewModifier {
  let actions: @MainActor () -> RowActions
  @Environment(\.palette) private var palette
  @Environment(\.layoutDirection) private var direction
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var id = UUID()
  /// Along the line: positive towards its end.
  @State private var slide: CGFloat = 0
  /// Where it stands while no finger is on it.
  @State private var rest: CGFloat = 0
  @State private var shown: RowActions?
  @State private var width: CGFloat = 0
  @State private var full = false
  /// A drag on an empty side is told once that there is nothing there.
  @State private var refused = false

  /// A button's width.
  private static let button: CGFloat = 82

  func body(content: Content) -> some View {
    content
      .overlay {
        // Open, a tap on the row closes it.
        if rest != 0 {
          Color.clear.contentShape(Rectangle())
            .onTapGesture {
              Haptics.play(.close)
              settle(0)
            }
        }
      }
      .background(palette.surface)
      .contextMenu { RowMenu(actions: actions) }
      // A distance on the screen, whichever way the words run.
      .environment(\.layoutDirection, direction)
      .offset(x: slide * sign)
      .environment(\.layoutDirection, .leftToRight)
      .background {
        if let shown, slide != 0 { buttons(shown).environment(\.layoutDirection, direction) }
      }
      .clipped()
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
      .gesture(
        RowPan(
          begins: { towardsRight in begins(towardsRight) }, onChanged: { follow($0 * sign) },
          onEnded: { velocity in release(velocity.map { $0 * sign }) }))
      .onDisappear {
        Haptics.pullEnded()
        if OpenRow.dragged == id { OpenRow.dragged = nil }
        OpenRow.closed(id)
        // Closed when the page is back, with what the record allows then.
        rest = 0
        slide = 0
        full = false
        shown = nil
      }
  }

  private var sign: CGFloat { direction == .rightToLeft ? -1 : 1 }

  // MARK: Under the row

  @ViewBuilder private func buttons(_ shown: RowActions) -> some View {
    if slide > 0, let main = shown.main {
      HStack(spacing: 0) {
        button(main, width: slide)
        Spacer(minLength: 0)
      }
    } else if slide < 0, !shown.others.isEmpty {
      let each = -slide / CGFloat(shown.others.count)
      HStack(spacing: 0) {
        Spacer(minLength: 0)
        // The first is at the edge, where a full swipe ends; past the line it takes the whole width.
        ForEach(shown.others.reversed()) { action in
          let first = action.id == shown.others.first?.id
          button(action, width: full ? (first ? -slide : 0) : each)
        }
      }
    }
  }

  private func button(_ action: RowAction, width: CGFloat) -> some View {
    Button {
      settle(0)
      run(action)
    } label: {
      VStack(spacing: 4) {
        IconView(action.icon, size: 20)
        Text(action.label)
          .font(.web(12, .medium))
          .lineLimit(2)
          .multilineTextAlignment(.center)
          .minimumScaleFactor(0.8)
      }
      .foregroundStyle(.white)
      .scaleEffect(full ? 1.12 : 1)
      .frame(width: max(Self.button - 10, 0))
      .frame(width: max(0, width))
      .frame(maxHeight: .infinity)
      .background(action.tint.color(palette))
      .clipped()
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: full)
    .accessibilityHidden(true)
  }

  /// Asked again as it is done: the record may have changed (paid by a colleague, say) since the
  /// row was opened, and what it no longer allows is not done.
  private func run(_ action: RowAction) {
    guard let now = actions().all.first(where: { $0.id == action.id }) else {
      Haptics.play(.limit)
      return
    }
    Haptics.play(.press)
    now.run()
  }

  // MARK: The finger

  /// Whether a sideways drag is this row's: not when it has nothing that way, so the swipe back to
  /// the page before still works there.
  private func begins(_ towardsRight: Bool) -> Bool {
    if rest != 0 { return true }
    let now = actions()
    let forward = towardsRight == (sign > 0)
    let has = forward ? now.main != nil : !now.others.isEmpty
    guard has || !forward else { return false }
    guard has || now.main != nil else { return false }
    shown = now
    refused = false
    full = false
    OpenRow.close()
    HapticEngine.shared.wake()
    return true
  }

  /// How far the row stays open on a side.
  private func room(_ side: CGFloat) -> CGFloat {
    guard let shown else { return 0 }
    return side > 0
      ? (shown.main == nil ? 0 : Self.button) : CGFloat(shown.others.count) * Self.button
  }

  /// Past here, letting go does it.
  private func line(_ side: CGFloat) -> CGFloat { max(room(side) + 56, width * 0.56) }

  private func follow(_ moved: CGFloat) {
    OpenRow.dragged = id
    let wanted = rest + moved
    let room = room(wanted)
    guard room > 0 else {
      // Nothing that way: it gives a little, and says so.
      slide = max(-14, min(14, wanted * 0.2))
      if abs(wanted) > 24, !refused {
        refused = true
        Haptics.play(.limit)
      }
      return
    }
    let distance = abs(wanted)
    let line = line(wanted)
    let was = abs(slide)
    slide = min(distance, width) * (wanted > 0 ? 1 : -1)
    // Its buttons are all out: it will stay open.
    if was < room, distance >= room { Haptics.play(.tick) }
    let now = distance >= line
    if now != full {
      full = now
      Haptics.play(now ? .ready : .tick)
    }
    // The pull is felt growing towards the line, then gives.
    Haptics.pull(now || distance <= room ? 0 : Double((distance - room) / (line - room)))
  }

  /// Let go (nil: taken away by the system).
  private func release(_ velocity: CGFloat?) {
    Haptics.pullEnded()
    if OpenRow.dragged == id { OpenRow.dragged = nil }
    guard let velocity, let shown, room(slide) > 0 else {
      settle(velocity == nil ? rest : 0)
      return
    }
    SwipeHint.used()
    if full {
      let action = slide > 0 ? shown.main : shown.others.first
      settle(0)
      if let action { run(action) }
      return
    }
    let side: CGFloat = slide > 0 ? 1 : -1
    // Where it was heading.
    let heading = abs(slide) + velocity * side * 0.12
    settle(heading > room(side) * 0.5 ? room(side) * side : 0)
  }

  private func settle(_ place: CGFloat) {
    rest = place
    full = false
    if place == 0 {
      OpenRow.closed(id)
    } else {
      OpenRow.opened(id) { settle(0) }
    }
    withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { slide = place }
  }
}

/// The menu of a row held: made only when it opens.
private struct RowMenu: View {
  let actions: @MainActor () -> RowActions

  var body: some View {
    ForEach(actions().all) { action in
      Button(role: action.danger ? .destructive : nil) {
        Haptics.play(action.danger ? .warning : .press)
        action.run()
      } label: {
        Label {
          Text(action.label)
        } icon: {
          IconView(action.icon, size: 18)
        }
      }
    }
  }
}

/// A sideways drag on a row, as UIKit's pan: one that goes up or down stays the list's to scroll.
private struct RowPan: UIGestureRecognizerRepresentable {
  /// Asked as it starts, whether it goes to the right.
  let begins: (Bool) -> Bool
  let onChanged: (CGFloat) -> Void
  /// With its speed, or nil when the system took it away.
  let onEnded: (CGFloat?) -> Void

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.delegate = context.coordinator
    pan.maximumNumberOfTouches = 1
    context.coordinator.begins = begins
    return pan
  }

  func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
    context.coordinator.begins = begins
  }

  func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
    switch recognizer.state {
    case .began, .changed: onChanged(recognizer.translation(in: nil).x)
    case .ended: onEnded(recognizer.velocity(in: nil).x)
    case .cancelled, .failed: onEnded(nil)
    default: break
    }
  }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var begins: (Bool) -> Bool = { _ in false }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
      guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
      let moved = pan.translation(in: nil)
      let way = moved == .zero ? pan.velocity(in: nil) : moved
      guard abs(way.x) > abs(way.y) * 1.5 else { return false }
      return begins(way.x > 0)
    }

    /// Beside the list's own pan, which has nothing to scroll sideways.
    func gestureRecognizer(
      _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
      other.view is UIScrollView
    }

    /// Before the swipe back to the page before, which can start anywhere on the page. From the
    /// screen's edge it is always the page's.
    func gestureRecognizer(
      _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
      other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer) && !(other.view is UIScrollView)
    }
  }
}

extension RowAction {
  /// Rings a number, in the iPhone's Phone; nil without one.
  static func call(_ phone: String?) -> RowAction? {
    let digits = (phone ?? "").filter { !$0.isWhitespace }
    guard !digits.isEmpty, let url = URL(string: "tel:\(digits)") else { return nil }
    return RowAction(label: t("Call"), icon: .phone, tint: .blue) { UIApplication.shared.open(url) }
  }

  /// Opens a chat with a number, empty; nil when WhatsApp couldn't tell whose it is.
  static func whatsapp(_ phone: String?) -> RowAction? {
    guard let phone, let number = DcSend.whatsappNumber(phone), let url = URL(string: "https://wa.me/\(number)")
    else { return nil }
    return RowAction(label: t("WhatsApp"), icon: .messageCircle, tint: .green) { UIApplication.shared.open(url) }
  }
}

/// The first time a list with swipes is opened: what they are, until put away or used.
struct SwipeHint: View {
  /// Read as the page opens: used while it is on screen, it stays till the page is left, so the
  /// rows don't move under the finger.
  @State private var seen = UserDefaults.standard.bool(forKey: Self.key)
  @Environment(\.palette) private var palette

  var body: some View {
    if !seen {
      HStack(spacing: 12) {
        EmojiIcon(.hand, size: 22)
        Text(t("Swipe a row for quick actions, or hold it to see them all."))
          .font(.web(14))
          .foregroundStyle(palette.slate(700))
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
        WebButton(t("Got it"), variant: .subtle, size: .sm) {
          Self.used()
          withAnimation(WebMotion.fade) { seen = true }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .background(palette.surface, in: RoundedRectangle(cornerRadius: NativeMetrics.radius, style: .continuous))
      .padding(.bottom, 12)
    }
  }

  private static let key = "hint.swipe"

  /// Used once, they need no telling.
  static func used() { UserDefaults.standard.set(true, forKey: key) }
}
