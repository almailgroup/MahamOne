import Foundation

/// The company's working week (maham-tasks/src/lib/work-week.ts): Sunday to
/// Thursday, as Kuwait works; Friday and Saturday off, and the company's
/// holidays ("2026-03-20"). Dates are the phone's own calendar days.
public enum TasksWorkWeek {
  /// Friday and Saturday, in `Calendar` weekday numbering (Sunday = 1).
  static let weekend: Set<Int> = [6, 7]

  /// The website's days: Gregorian dates in the phone's time zone, also on
  /// a phone set to the Islamic or another calendar (whose "2026-03-20"
  /// would be another day, and miss the company's holidays).
  public static var gregorian: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    return calendar
  }

  /// "2026-03-20" in the phone's time zone (`isoDay`).
  public static func isoDay(_ date: Date, calendar: Calendar = TasksWorkWeek.gregorian) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }

  public static func isWorkingDay(_ date: Date, holidays: Set<String>, calendar: Calendar = TasksWorkWeek.gregorian) -> Bool {
    !weekend.contains(calendar.component(.weekday, from: date)) && !holidays.contains(isoDay(date, calendar: calendar))
  }

  /// `onOrAfterWorkingDay`: the day itself when it is a working day, else the next one.
  public static func onOrAfter(_ date: Date, holidays: Set<String>, calendar: Calendar = TasksWorkWeek.gregorian) -> Date {
    var day = date
    for _ in 0..<366 where !isWorkingDay(day, holidays: holidays, calendar: calendar) {
      day = calendar.date(byAdding: .day, value: 1, to: day) ?? day
    }
    return day
  }

  /// `nextWorkingDay`: the first working day strictly after `from`.
  public static func nextWorkingDay(from: Date, holidays: Set<String>, calendar: Calendar = TasksWorkWeek.gregorian) -> Date {
    onOrAfter(calendar.date(byAdding: .day, value: 1, to: from) ?? from, holidays: holidays, calendar: calendar)
  }

  /// `addWorkingDays`: `count` working days after `from`.
  public static func adding(_ count: Int, to from: Date, holidays: Set<String>, calendar: Calendar = TasksWorkWeek.gregorian) -> Date {
    var day = from
    for _ in 0..<max(0, count) { day = nextWorkingDay(from: day, holidays: holidays, calendar: calendar) }
    return day
  }

  /// The day at `hour`:00 (`atHour`).
  public static func at(_ hour: Int, on day: Date, calendar: Calendar = TasksWorkWeek.gregorian) -> Date {
    calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
  }

  /// The swipe back and "Next working day": the next working day at 17:00,
  /// the end of the working day.
  public static func nextWorkingDay(after now: Date, holidays: Set<String>, calendar: Calendar = TasksWorkWeek.gregorian) -> Date {
    at(17, on: nextWorkingDay(from: now, holidays: holidays, calendar: calendar), calendar: calendar)
  }
}
