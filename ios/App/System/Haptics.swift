import SwiftUI
import UIKit

/// What a haptic says. Every kind the iPhone has is here: the five impacts (light, medium,
/// heavy, soft, rigid), the selection tick, the three notifications, the canvas's two, and the
/// app's own patterns for Core Haptics (`HapticPattern`). Each has one meaning, the same all over
/// the app, so a hand learns them.
enum Haptic: String, Sendable, Equatable, CaseIterable, Identifiable {
  // Touching
  /// A button or a row tapped: a crisp tap.
  case tap
  /// A main action (Save, the +, a confirmed dialog): a firmer tap.
  case press
  /// One choice among several: a tab, a segment, a menu item, a day, an app.
  case selection
  /// One step of many, close together: a number turned, a list scrubbed, a line crossed.
  case tick
  /// A switch turned on, or off.
  case on, off
  /// A number made bigger, or smaller.
  case increase, decrease

  // Moving about
  /// A panel opening (the create menu, the assistant), or closing.
  case open, close
  /// Back to the page before.
  case back
  /// Something that changes the whole screen: the theme, the language.
  case change
  /// Pull to refresh: it starts, and the new figures are there.
  case refresh, refreshed
  /// The end of something: nothing further that way.
  case limit

  // Holding and dragging
  /// A row held until its menu opens, or picked up.
  case lift
  /// What was held is put down.
  case drop
  /// Swiped far enough: letting go now does it.
  case ready
  /// Lined up, in its place (the canvas's alignment).
  case align
  /// A drawing finished (the canvas's path completed): a signature.
  case drawn

  // What came of it
  /// Done, saved.
  case success
  /// Something to be careful with: it asks before it deletes.
  case warning
  /// Something refused or failed.
  case error
  /// Deleted: a heavy thud.
  case delete
  /// On its way to a client or an approver.
  case send
  /// Money recorded.
  case money
  /// Unlocked, signed in.
  case unlock

  // The assistant
  /// The microphone opens, or closes.
  case start, stop
  /// It is thinking: a slow, faint heartbeat.
  case think
  /// It writes its answer: a faint grain under the words.
  case write
  /// It has something for you: the day's report.
  case knock

  var id: String { rawValue }
}

/// How strong the haptics are on this iPhone (Settings → Haptics).
enum HapticLevel: String, CaseIterable, Identifiable, Sendable {
  case off, light, strong
  var id: String { rawValue }

  var strength: Float {
    switch self {
    case .off: 0
    case .light: 0.55
    case .strong: 1
    }
  }
}

/// The app's haptics, in one place so they feel the same everywhere. Simple ones are UIKit's own,
/// kept awake so they come with the touch, not after it; the richer ones are played by Core
/// Haptics, which can swell, fade and follow a finger. Full strength unless Settings says
/// otherwise.
///
///     Haptics.play(.tap)
///     .haptic(.selection, trigger: filter)
///     .refreshable { await Haptics.refresh(); await store.refresh() }
@MainActor
enum Haptics {
  /// Chosen in Settings → Haptics; strong until then.
  static var level: HapticLevel = UserDefaults.standard.string(forKey: key).flatMap(HapticLevel.init) ?? .strong {
    didSet { UserDefaults.standard.set(level.rawValue, forKey: key) }
  }

  /// Counts what has played: a button plays its own tap only when its action played nothing (`Button`).
  private(set) static var played = 0

  /// When a button was last tapped (`Button`).
  static var pressedAt: TimeInterval = 0
  static var justPressed: Bool { ProcessInfo.processInfo.systemUptime - pressedAt < 1 }

  private static let key = "haptics.level"

  /// Taps closer together than this are felt as one (a button whose action
  /// also changes a selection). What came of it always plays.
  private static let minimumGap: TimeInterval = 0.07
  private static var lastPlayed: TimeInterval = 0
  private static var last: Haptic?

  /// One of UIKit's own.
  private enum Simple {
    case impact(UIImpactFeedbackGenerator.FeedbackStyle)
    case selection
    case notification(UINotificationFeedbackGenerator.FeedbackType)
  }

  private static func simple(_ haptic: Haptic) -> Simple? {
    switch haptic {
    case .tap, .selection: .impact(.rigid)
    case .press, .change, .open, .refresh: .impact(.medium)
    case .close, .back, .off: .impact(.light)
    case .on, .ready: .impact(.rigid)
    case .drop: .impact(.heavy)
    case .limit: .impact(.soft)
    case .tick: .selection
    case .success: .notification(.success)
    case .warning: .notification(.warning)
    case .error: .notification(.error)
    default: nil
    }
  }

  /// Plays with whatever else is playing, and again as soon as it is asked.
  private static func isOutcome(_ haptic: Haptic) -> Bool {
    switch haptic {
    case .success, .warning, .error, .delete, .send, .money, .unlock, .start, .stop, .ready, .lift: true
    default: false
    }
  }

  private static func isFaint(_ haptic: Haptic) -> Bool { haptic == .think || haptic == .write }

  static func play(_ haptic: Haptic) {
    let now = ProcessInfo.processInfo.systemUptime
    // Under the assistant's words, never in place of a tap, nor on top of one.
    if isFaint(haptic) {
      if level != .off, now - lastPlayed > 0.15 {
        _ = HapticEngine.shared.play(HapticPattern.of(haptic), strength: level.strength)
      }
      return
    }
    // Two of the same outcome at once (three fields refused together) are one.
    if now - lastPlayed < (isOutcome(haptic) ? (last == haptic ? 0.3 : 0) : minimumGap) { return }
    lastPlayed = now
    last = haptic
    played += 1
    guard level != .off else { return }
    if let simple = simple(haptic) {
      fire(simple)
    } else if canvas(haptic) {
      return
    } else if !HapticEngine.shared.play(HapticPattern.of(haptic), strength: level.strength) {
      // No Core Haptics now: the nearest of UIKit's.
      fire(.impact(.medium))
    }
  }

  private static func fire(_ simple: Simple) {
    switch simple {
    case .impact(let style):
      let generator = generator(style)
      generator.impactOccurred(intensity: CGFloat(level.strength))
      generator.prepare()
    case .selection:
      selections.selectionChanged()
      selections.prepare()
    case .notification(let type):
      if level == .light, HapticEngine.shared.play(HapticPattern.gentle(type), strength: level.strength) { return }
      notifications.notificationOccurred(type)
      notifications.prepare()
    }
  }

  /// Wakes the Taptic Engine for a haptic that is about to play (a button
  /// being pressed), so it is felt without delay.
  static func prepare(_ haptic: Haptic = .tap) {
    guard level != .off else { return }
    switch simple(haptic) {
    case .impact(let style): generator(style).prepare()
    case .selection: selections.prepare()
    case .notification: notifications.prepare()
    case nil: HapticEngine.shared.wake()
    }
  }

  /// Pull to refresh's haptic, from a `.refreshable` action.
  nonisolated static func refresh() async {
    await MainActor.run { play(.refresh) }
  }

  // MARK: UIKit's generators

  private static var impacts: [Int: UIImpactFeedbackGenerator] = [:]
  private static let selections = UISelectionFeedbackGenerator()
  private static let notifications = UINotificationFeedbackGenerator()

  private static func generator(_ style: UIImpactFeedbackGenerator.FeedbackStyle) -> UIImpactFeedbackGenerator {
    if let found = impacts[style.rawValue] { return found }
    let made = UIImpactFeedbackGenerator(style: style)
    impacts[style.rawValue] = made
    return made
  }

  /// The canvas's two are felt in an Apple Pencil Pro or a trackpad, which is where an iPad
  /// draws; an iPhone, drawn on with a finger, has a pattern of its own for each.
  private static var canvases: UICanvasFeedbackGenerator?

  private static func canvas(_ haptic: Haptic) -> Bool {
    guard haptic == .align || haptic == .drawn, UIDevice.current.userInterfaceIdiom == .pad else { return false }
    let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
    guard let window = windows.first else { return false }
    if canvases?.view !== window { canvases = UICanvasFeedbackGenerator(view: window) }
    let middle = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
    if haptic == .align { canvases?.alignmentOccurred(at: middle) } else { canvases?.pathCompleted(at: middle) }
    return true
  }
}

@MainActor
extension View {
  /// Plays a haptic each time `trigger` changes (SwiftUI's `sensoryFeedback`,
  /// at the app's strength).
  func haptic<T: Equatable>(_ haptic: Haptic, trigger: T) -> some View {
    onChange(of: trigger) { _, _ in Haptics.play(haptic) }
  }

  /// Plays a haptic when `trigger` changes and `condition(old, new)` holds.
  func haptic<T: Equatable>(_ haptic: Haptic, trigger: T, condition: @escaping (T, T) -> Bool) -> some View {
    onChange(of: trigger) { old, new in
      if condition(old, new) { Haptics.play(haptic) }
    }
  }

  /// Plays the haptic `choose(old, new)` returns, if any, when `trigger` changes.
  func haptic<T: Equatable>(trigger: T, _ choose: @escaping (T, T) -> Haptic?) -> some View {
    onChange(of: trigger) { old, new in
      if let haptic = choose(old, new) { Haptics.play(haptic) }
    }
  }

  /// A number turned up or down: a rising step or a falling one.
  func stepHaptic<T: Comparable>(_ value: T) -> some View {
    haptic(trigger: value) { old, new in new > old ? .increase : .decrease }
  }
}

extension Binding where Value: Equatable & Sendable {
  /// A picker's choice, felt when the person makes another.
  @MainActor
  func felt(_ haptic: Haptic = .selection) -> Binding<Value> {
    Binding(
      get: { wrappedValue },
      set: { picked in
        if picked != wrappedValue { Haptics.play(haptic) }
        wrappedValue = picked
      })
  }
}
