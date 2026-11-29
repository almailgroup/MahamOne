import Foundation
import Testing

@testable import MahamKit

/// Ports of maham-tasks/tests/unit/report.test.ts.
@Suite struct TasksReportTests {
  /// Saturday 17 October 2026, 23:30 in Kuwait — still the 17th there.
  let lateSaturday = ISO8601DateFormatter().date(from: "2026-10-17T20:30:00Z")!
  /// Sunday 18 October, 00:30 in Kuwait, but the 17th in UTC.
  let justAfterMidnight = ISO8601DateFormatter().date(from: "2026-10-17T21:30:00Z")!

  @Test func periodsEndTodayOfficeTime() {
    let range = TasksReportRange(.fourWeeks, now: lateSaturday)
    #expect(range.first == "2026-09-20" && range.last == "2026-10-17" && range.grain == "week")
    #expect(TasksReportRange(.fourWeeks, now: justAfterMidnight).last == "2026-10-18")
  }

  @Test func twelveWeeksAndTheYear() {
    #expect(TasksReportRange(.twelveWeeks, now: lateSaturday).first == "2026-07-26")
    let year = TasksReportRange(.year, now: lateSaturday)
    #expect(year.first == "2026-01-01" && year.grain == "month")
  }

  @Test func theNumbers() {
    #expect(TasksWorkReport.onTimeRate(0, 0) == nil)
    #expect(TasksWorkReport.onTimeRate(3, 4) == 75)
    #expect([0, 3, 7, 12, 23, 48, 130].map { TasksWorkReport.niceMax($0) } == [4, 4, 10, 20, 25, 50, 200])
  }

  @Test func decodesTheReport() throws {
    let json = """
      {"finished":5,"finishedBefore":3,"added":8,"addedBefore":6,"onTime":4,"withDue":5,"onTimeBefore":2,
       "withDueBefore":4,"overdueNow":2,"buckets":[{"starts":"2026-10-11","added":3,"finished":2}],
       "people":[{"id":"u1","name":"Noor","open":4,"overdue":1}],
       "projects":[{"id":"p1","name":"Office move","total":10,"done":6,"overdue":1}]}
      """
    let report = try JSONDecoder().decode(TasksWorkReport.self, from: Data(json.utf8))
    #expect(report.buckets.first?.added == 3 && report.people.first?.open == 4 && report.projects.first?.done == 6)
  }
}
