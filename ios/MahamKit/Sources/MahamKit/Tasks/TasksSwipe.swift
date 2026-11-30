import Foundation

/// What a swipe on a phone's task card does, worked out without the gesture
/// (maham-tasks/src/lib/swipe.ts).
///
/// Towards the end of the line (right in English, left in Arabic) moves the
/// work on: a manager closes it; a member, who cannot close work, starts it
/// or sends it for review. Towards the start puts it off to the next working
/// day, which only managers may do, since only they set dates.
///
/// Distances are along the line, in the reading direction: positive is
/// towards the end of it, whichever way the language runs.
public enum TasksSwipe {
  /// `SwipeAction`.
  public enum Action: Sendable, Equatable {
    case status(TaskStatus)
    case nextWorkingDay

    /// The status a forward swipe moves the task to.
    public var status: TaskStatus? {
      if case .status(let status) = self { return status }
      return nil
    }
  }

  /// `SwipeActions`: what each direction does, if anything.
  public struct Actions: Sendable, Equatable {
    public var forward: Action?
    public var back: Action?

    public init(forward: Action? = nil, back: Action? = nil) {
      self.forward = forward
      self.back = back
    }

    /// Either direction does something: the card can be swiped at all.
    public var any: Bool { forward != nil || back != nil }
  }

  /// `swipeActionsFor`, by the same rules as the long-press menu
  /// (`TasksPermissions.forward`, `canPutOff`).
  public static func actions(for task: TaskItem, can: TasksPermissions) -> Actions {
    Actions(forward: can.forward(task).map { .status($0) }, back: can.canPutOff(task) ? .nextWorkingDay : nil)
  }

  /// `SWIPE_START_PX`: sideways and far enough to be a swipe, not a wobble
  /// on the way to a scroll.
  public static let startDistance: Double = 12

  /// `SWIPE_COMMIT`: how far, as a share of the card, a swipe must go to count.
  public static let commit: Double = 0.38

  /// `RESISTANCE`: past the line the card keeps following, but more slowly.
  static let resistance: Double = 0.35

  /// `isSideways`: whether a gesture that has moved this far is a sideways
  /// swipe. Vertical movement wins ties: the list scrolls far more often than
  /// it is swiped.
  public static func isSideways(dx: Double, dy: Double) -> Bool {
    abs(dx) >= startDistance && abs(dx) > abs(dy) * 1.5
  }

  /// `cardOffset`: where the card sits for a finger `dx` along the line,
  /// given which directions have an action. A direction with nothing to do
  /// does not move at all.
  public static func offset(_ dx: Double, width: Double, actions: Actions) -> Double {
    if dx > 0 && actions.forward == nil { return 0 }
    if dx < 0 && actions.back == nil { return 0 }
    let limit = width * commit
    let distance = abs(dx)
    let eased = distance <= limit ? distance : limit + (distance - limit) * resistance
    let sign: Double = dx > 0 ? 1 : dx < 0 ? -1 : 0
    return sign * min(eased, width * 0.8)
  }

  /// `releasedAction`: which action, if any, a swipe let go at `offset` triggers.
  public static func released(at offset: Double, width: Double, actions: Actions) -> Action? {
    guard width > 0, abs(offset) >= width * commit else { return nil }
    return offset > 0 ? actions.forward : actions.back
  }

  /// How near the card is to the line: 0 at rest, 1 there and beyond. What
  /// is underneath grows and brightens with it.
  public static func progress(_ offset: Double, width: Double) -> Double {
    width > 0 ? min(1, abs(offset) / (width * commit)) : 0
  }

  /// Whether a card at `offset` is past the line, so letting go acts.
  public static func armed(_ offset: Double, width: Double) -> Bool {
    width > 0 && abs(offset) >= width * commit
  }
}
