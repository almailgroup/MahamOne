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
