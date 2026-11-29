import Foundation
import Testing

@testable import MahamKit

/// Working days as maham-tasks/src/lib/work-week.ts counts them: Sunday to Thursday, around holidays.
@Suite struct TasksWorkWeekTests {
  var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Kuwait")!
    return calendar
  }

  func day(_ text: String, _ hour: Int = 10) -> Date {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour))!
  }

  @Test func nextWorkingDays() {
    // Thursday 26 November 2026: the next working day is Sunday the 29th.
    #expect(TasksWorkWeek.isoDay(TasksWorkWeek.nextWorkingDay(from: day("2026-11-26"), holidays: [], calendar: calendar), calendar: calendar) == "2026-11-29")
    // Sunday a holiday: Monday.
    #expect(TasksWorkWeek.isoDay(TasksWorkWeek.nextWorkingDay(from: day("2026-11-26"), holidays: ["2026-11-29"], calendar: calendar), calendar: calendar) == "2026-11-30")
    // Three working days from Tuesday 1 December: Sunday 6 December.
    #expect(TasksWorkWeek.isoDay(TasksWorkWeek.adding(3, to: day("2026-12-01"), holidays: [], calendar: calendar), calendar: calendar) == "2026-12-06")
    let swipe = TasksWorkWeek.nextWorkingDay(after: day("2026-11-29"), holidays: [], calendar: calendar)
    #expect(TasksWorkWeek.isoDay(swipe, calendar: calendar) == "2026-11-30" && calendar.component(.hour, from: swipe) == 17)
  }
}

/// maham-tasks/tests/unit/quick-dates.test.ts.
@Suite struct TasksQuickDateTests {
  var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Kuwait")!
    return calendar
  }

  func at(_ text: String, _ hour: Int = 10) -> Date {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour))!
  }

  func show(_ date: Date) -> String {
    "\(TasksWorkWeek.isoDay(date, calendar: calendar)) \(calendar.component(.hour, from: date))"
  }

  @Test func fromAThursday() {
    let thursday = at("2026-11-26")
    let value = { (choice: TasksQuickDate) in show(choice.value(now: thursday, holidays: [], calendar: self.calendar)) }
    #expect(value(.laterToday) == "2026-11-26 17")
    #expect(value(.nextWorkingDay) == "2026-11-29 17")
    #expect(value(.in3WorkingDays) == "2026-12-01 17")
    #expect(value(.nextWeek) == "2026-11-29 9")
    // 3 December is a Thursday, a working day.
    #expect(value(.inAWeek) == "2026-12-03 17")
  }

  @Test func theStartOfNextWeekFromTheWeekendIsTheComingSunday() {
    #expect(TasksWorkWeek.isoDay(TasksWorkWeek.startOfNextWeek(from: at("2026-11-27"), holidays: [], calendar: calendar), calendar: calendar) == "2026-11-29")
    #expect(TasksWorkWeek.isoDay(TasksWorkWeek.startOfNextWeek(from: at("2026-11-28"), holidays: [], calendar: calendar), calendar: calendar) == "2026-11-29")
    // From a Sunday, the Sunday after; a holiday moves it on.
    #expect(TasksWorkWeek.isoDay(TasksWorkWeek.startOfNextWeek(from: at("2026-11-29"), holidays: ["2026-12-06"], calendar: calendar), calendar: calendar) == "2026-12-07")
  }

  @Test func followUpsHaveNoLaterTodayAndAreAtNine() {
    #expect(!TasksQuickDate.options(includeToday: false).contains(.laterToday))
    #expect(show(TasksQuickDate.nextWorkingDay.value(now: at("2026-11-26"), holidays: [], hour: 9, calendar: calendar)) == "2026-11-29 9")
  }
}
