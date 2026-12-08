import Foundation

/// How long a task has been open, as the board's cards say it
/// (maham-tasks/src/lib/dates.ts `compactAge` and `formatElapsed`).
public enum TasksAge {
  /// A compact age: the words' key (`compact.seconds` … `compact.weeks`) and its number.
  public struct Compact: Sendable, Equatable {
    public let key: String
    public let n: Int

    public init(key: String, n: Int) {
      self.key = key
      self.n = n
    }
  }

  /// `compactAge`: "45s", "12m", "5h", "3d", then "2w"; never below nothing,
  /// so a clock a little behind the server's says "0s".
  public static func compact(from start: Date, now: Date) -> Compact {
    let seconds = wholeSeconds(from: start, now: now)
    if seconds < 60 { return Compact(key: "compact.seconds", n: seconds) }
    let minutes = seconds / 60
    if minutes < 60 { return Compact(key: "compact.minutes", n: minutes) }
    let hours = minutes / 60
    if hours < 24 { return Compact(key: "compact.hours", n: hours) }
    let days = hours / 24
    if days < 7 { return Compact(key: "compact.days", n: days) }
    return Compact(key: "compact.weeks", n: days / 7)
  }

  /// The first moment after `now` when `compact` may say something else:
  /// the next second in the first minute, the next whole minute to the
  /// hour, then the next whole hour (a day and a week are whole hours). A
  /// start ahead of this clock says "0s" until a second past it. A badge
  /// redrawn only then shows what one redrawn every second would.
  public static func nextChange(from start: Date, after now: Date) -> Date {
    let age = now.timeIntervalSince(start)
    let step: TimeInterval = age < 60 ? 1 : age < 3600 ? 60 : 3600
    let next = start.addingTimeInterval((floor(max(0, age) / step) + 1) * step)
    return next > now ? next : now.addingTimeInterval(1)
  }

  /// `formatElapsed`: hours, minutes and seconds ("73:04:11"); the hours are
  /// not folded into days, so it stays one comparable number.
  public static func elapsed(from start: Date, now: Date) -> String {
    let seconds = wholeSeconds(from: start, now: now)
    let pad = { (n: Int) in n < 10 ? "0\(n)" : String(n) }
    return "\(seconds / 3600):\(pad((seconds % 3600) / 60)):\(pad(seconds % 60))"
  }

  private static func wholeSeconds(from start: Date, now: Date) -> Int {
    max(0, Int(floor(now.timeIntervalSince(start))))
  }
}
