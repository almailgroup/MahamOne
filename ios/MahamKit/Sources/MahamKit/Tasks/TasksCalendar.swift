import Foundation

/// The Calendar page's month (maham-tasks/src/lib/calendar.ts): six weeks
/// from the Sunday on or before the 1st (the company's week starts on
/// Sunday), read a day either side so every time zone's days are whole.
public enum TasksCalendar {
  /// `FIRST_DAY_OF_WEEK`: Sunday, in `Calendar` numbering.
  public static let firstWeekday = 1

  /// `startOfMonth`.
  public static func startOfMonth(_ date: Date, calendar: Calendar = TasksWorkWeek.gregorian) -> Date {
    calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
  }

  /// `addMonths`: the 1st of the month `delta` months on.
  public static func adding(months delta: Int, to month: Date, calendar: Calendar = TasksWorkWeek.gregorian) -> Date {
    calendar.date(byAdding: .month, value: delta, to: startOfMonth(month, calendar: calendar)) ?? month
  }

  /// `monthGrid`: the 42 days shown, Sunday first.
  public static func grid(_ month: Date, calendar: Calendar = TasksWorkWeek.gregorian) -> [Date] {
    let first = startOfMonth(month, calendar: calendar)
    let back = (calendar.component(.weekday, from: first) - firstWeekday + 7) % 7
    let start = calendar.date(byAdding: .day, value: -back, to: first) ?? first
    return (0..<42).map { calendar.date(byAdding: .day, value: $0, to: start) ?? start }
  }

  /// `monthWindow`: from the day before the grid to two days after its last day.
  public static func window(_ month: Date, calendar: Calendar = TasksWorkWeek.gregorian) -> (from: Date, to: Date) {
    let days = grid(month, calendar: calendar)
    let from = calendar.date(byAdding: .day, value: -1, to: days[0]) ?? days[0]
    let to = calendar.date(byAdding: .day, value: 2, to: days[41]) ?? days[41]
    return (from, to)
  }

  /// `monthParam`: "2026-11".
  public static func param(_ month: Date, calendar: Calendar = TasksWorkWeek.gregorian) -> String {
    let parts = calendar.dateComponents([.year, .month], from: month)
    return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
  }

  /// The tasks by their due day (`dayKey`), each day's in due order.
  public static func byDay(_ tasks: [TaskItem], calendar: Calendar = TasksWorkWeek.gregorian) -> [String: [TaskItem]] {
    var days: [String: [TaskItem]] = [:]
    for task in tasks {
      guard let due = task.dueAt else { continue }
      days[TasksWorkWeek.isoDay(due, calendar: calendar), default: []].append(task)
    }
    return days.mapValues { $0.sorted { ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture) } }
  }

  /// "{n} due this month": the tasks on days of the month itself.
  public static func dueIn(_ month: Date, _ tasks: [TaskItem], calendar: Calendar = TasksWorkWeek.gregorian) -> Int {
    let key = param(month, calendar: calendar)
    return tasks.filter { task in task.dueAt.map { param($0, calendar: calendar) == key } ?? false }.count
  }
}

extension TasksRepository {
  /// `getTasksDueBetween(from, to)`: due in the window, the soonest first,
  /// with the total; with the labels, the steps and what each waits on
  /// (`withLabels`), for the day's list to show them as the website's does.
  public func tasksDue(from: Date, to: Date) async throws -> TaskPage {
    let (rows, total): ([TaskItem], Int?) = try await withLabels { columns in
      let query: [Query] = [
        .select(columns), .isNull("deleted_at"), .gte("due_at", TasksDays.stamp(from)),
        .lt("due_at", TasksDays.stamp(to)), .order("due_at"), .limit(Self.pageSize),
      ]
      return try await db.selectCounted("tasks", schema: .tasks, query)
    }
    return TaskPage(tasks: rows, total: total ?? rows.count)
  }

  /// `countUndatedTasks`: every task with no due date, whatever its status.
  public func undatedCount() async throws -> Int {
    try await db.count("tasks", schema: .tasks, [.isNull("deleted_at"), .isNull("due_at")])
  }
}

/// The sidebar clock's answer to "how far away is that?" (lib/dates.ts):
/// whole calendar days, said as "Today", "In 12 days", "9 days ago", and
/// broken into weeks for anything a fortnight or more away.
public enum TasksDayGap {
  /// `daysBetween`: calendar days from one day to the other, whatever the
  /// time of day or a clock change between them.
  public static func days(from: Date, to: Date, calendar: Calendar = TasksWorkWeek.gregorian) -> Int {
    calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
  }

  /// `describeDayGap`.
  public static func describe(
    _ days: Int, t: (String) -> String, tn: (String, Int) -> String
  ) -> String {
    switch days {
    case 0: t("gap.today")
    case 1: t("gap.tomorrow")
    case -1: t("gap.yesterday")
    default: days > 0 ? tn("gap.inDays", days) : tn("gap.daysAgo", -days)
    }
  }

  /// `describeDayGapDetail`: "1 week, 5 days", or nil under a fortnight.
  public static func detail(
    _ days: Int, t: (String) -> String, tn: (String, Int) -> String
  ) -> String? {
    let total = abs(days)
    guard total >= 14 else { return nil }
    let weeks = tn("gap.weeks", total / 7)
    let rest = total % 7
    return rest == 0 ? weeks : weeks + t("gap.join") + tn("gap.days", rest)
  }
}
