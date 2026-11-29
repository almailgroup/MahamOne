import Foundation
import Testing

@testable import MahamKit

/// Ports of maham-tasks/tests/unit/calendar.test.ts's month grid.
@Suite struct TasksCalendarTests {
  var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Kuwait")!
    return calendar
  }

  func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
  }

  @Test func theGridStartsOnTheSundayOnOrBeforeTheFirst() {
    // 1 November 2026 is a Sunday: the grid starts on it.
    let november = TasksCalendar.grid(day(2026, 11, 15), calendar: calendar)
    #expect(november.count == 42)
    #expect(TasksWorkWeek.isoDay(november[0], calendar: calendar) == "2026-11-01")
    #expect(TasksWorkWeek.isoDay(november[41], calendar: calendar) == "2026-12-12")
    // 1 December 2026 is a Tuesday: the grid starts on Sunday 29 November.
    let december = TasksCalendar.grid(day(2026, 12, 1), calendar: calendar)
    #expect(TasksWorkWeek.isoDay(december[0], calendar: calendar) == "2026-11-29")
  }

  @Test func theWindowReachesADayEitherSide() {
    let window = TasksCalendar.window(day(2026, 12, 1), calendar: calendar)
    #expect(TasksWorkWeek.isoDay(window.from, calendar: calendar) == "2026-11-28")
    #expect(TasksWorkWeek.isoDay(window.to, calendar: calendar) == "2027-01-11")
  }

  @Test func monthsMoveFromTheFirst() {
    #expect(TasksCalendar.param(TasksCalendar.adding(months: 1, to: day(2026, 1, 31), calendar: calendar), calendar: calendar) == "2026-02")
    #expect(TasksCalendar.param(TasksCalendar.adding(months: -1, to: day(2026, 1, 5), calendar: calendar), calendar: calendar) == "2025-12")
  }

  @Test func tasksByDayAndThisMonthsCount() {
    let tasks = [
      TaskItem(id: "b", title: "b", dueAt: day(2026, 12, 2, 15)),
      TaskItem(id: "a", title: "a", dueAt: day(2026, 12, 2, 9)),
      TaskItem(id: "c", title: "c", dueAt: day(2026, 11, 30)),
      TaskItem(id: "d", title: "d"),
    ]
    let days = TasksCalendar.byDay(tasks, calendar: calendar)
    #expect(days["2026-12-02"]?.map(\.id) == ["a", "b"])
    #expect(TasksCalendar.dueIn(day(2026, 12, 10), tasks, calendar: calendar) == 2)
  }
}
