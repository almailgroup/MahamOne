import Foundation
import Testing

@testable import MahamKit

/// Ports of maham-tasks/tests/unit/project-health.test.ts.
@Suite struct TasksAttentionTests {
  let now = ISO8601DateFormatter().date(from: "2026-10-02T09:00:00Z")!
  func daysAgo(_ n: Int) -> Date { now.addingTimeInterval(-Double(n) * 86_400) }

  func row(
    _ name: String, status: String? = "on_track", at: Date?? = .none, open: Int = 3, overdue: Int = 0
  ) -> TasksProjectHealth {
    let latest: Date? =
      switch at {
      case .none: daysAgo(1)
      case .some(let value): value
      }
    return TasksProjectHealth(
      projectId: name, name: name, latestStatus: status, latestBody: "Fine.", latestAt: latest, latestAuthor: "Sara Khan",
      openTasks: open, overdueTasks: overdue)
  }

  func names(_ rows: [TasksProjectHealth]) -> [String] { TasksAttention.items(rows, now: now).map(\.name) }

  @Test func leavesOutAProjectOnTrackCurrentAndOnTime() {
    #expect(TasksAttention.items([row("Fine")], now: now).isEmpty)
  }

  @Test func listsOffTrackAndAtRisk() {
    #expect(names([row("Off", status: "off_track"), row("Risk", status: "at_risk")]) == ["Off", "Risk"])
  }

  @Test func listsLateWorkEvenWhenOnTrack() {
    let items = TasksAttention.items([row("Late", overdue: 2)], now: now)
    #expect(items.first?.reasons == [.overdue(2)])
  }

  @Test func listsOpenWorkWithNoWordInTwoWeeks() {
    let items = TasksAttention.items([row("Quiet", at: .some(daysAgo(TasksAttention.staleAfterDays + 1)))], now: now)
    if case .silent = items.first?.reasons.first {} else { Issue.record("expected silent") }
  }

  @Test func listsOneThatNeverHadAnUpdate() {
    let items = TasksAttention.items([row("New", status: nil, at: .some(nil))], now: now)
    #expect(items.first?.reasons == [.silent(since: nil)])
  }

  @Test func doesNotNagAboutAQuietProjectWithNothingOpen() {
    #expect(names([row("Done", status: nil, at: .some(nil), open: 0)]).isEmpty)
  }

  @Test func givesEveryReasonOnce() {
    let items = TasksAttention.items([row("All of it", status: "at_risk", at: .some(daysAgo(30)), overdue: 4)], now: now)
    #expect(items.first?.reasons == [.status("at_risk"), .overdue(4), .silent(since: daysAgo(30))])
  }

  @Test func putsTheWorstFirst() {
    #expect(
      names([
        row("Quiet", at: .some(daysAgo(20))), row("Late", overdue: 1), row("Risk", status: "at_risk"),
        row("Off", status: "off_track"),
      ]) == ["Off", "Risk", "Late", "Quiet"])
  }

  @Test func weeksSince() {
    #expect(TasksAttention.weeks(since: daysAgo(20), now: now) == 2)
    #expect(TasksAttention.weeks(since: daysAgo(6), now: now) == 0)
  }
}
