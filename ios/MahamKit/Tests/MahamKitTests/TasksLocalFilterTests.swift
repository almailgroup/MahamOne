import Foundation
import Testing

@testable import MahamKit

/// The Tasks page's filters over the copy kept on the iPhone, as the database answers them.
@Suite struct TasksLocalFilterTests {
  let zone = TimeZone(identifier: "Asia/Kuwait")!
  // Sunday 29 November 2026, 10:00 in Kuwait.
  let now = ISO8601DateFormatter().date(from: "2026-11-29T07:00:00Z")!

  func task(_ id: String, _ status: TaskStatus = .todo, hours: Double?) -> TaskItem {
    TaskItem(id: id, title: id, status: status, dueAt: hours.map { now.addingTimeInterval($0 * 3600) })
  }

  var tasks: [TaskItem] {
    [
      task("late", hours: -2),  // 08:00 today: late and due today
      task("tonight", .inProgress, hours: 10),  // 20:00 today
      task("tomorrow", .inReview, hours: 20),  // 06:00 tomorrow
      task("yesterday", hours: -14),  // 20:00 yesterday
      task("finished", .done, hours: -1),
      task("undated", hours: nil),
    ]
  }

  func ids(_ filter: TaskFilter) -> [String] { filter.apply(tasks, now: now, zone: zone).map(\.id) }

  @Test func filtersAsTheDatabaseDoes() {
    #expect(ids(.overdue) == ["yesterday", "late"])
    #expect(ids(.dueToday) == ["late", "tonight"])
    #expect(ids(.pending) == ["yesterday", "late", "tonight", "tomorrow", "undated"])
    #expect(ids(.inReview) == ["tomorrow"])
    #expect(ids(.done) == ["finished"])
    #expect(ids(.all).last == "undated")
  }

  @Test func countsTheChips() {
    let counts = TaskCounts(tasks: tasks, now: now, zone: zone)
    #expect(counts.total == 6 && counts.done == 1 && counts.pending == 5)
    #expect(counts.todo == 3 && counts.inProgress == 1 && counts.inReview == 1)
    #expect(counts.overdue == 2 && counts.dueToday == 2)
  }

  /// Home's last full read is kept on the iPhone: the counts and the
  /// workload come back from the cache as the database gave them.
  @Test func keepsHomesFiguresThroughTheCache() throws {
    let counts = TaskCounts(tasks: tasks, now: now, zone: zone)
    let backCounts = try MahamJSON.decoder().decode(TaskCounts.self, from: MahamJSON.encoder().encode(counts))
    #expect(backCounts == counts)
    let json = Data(#"[{"user_id":"u1","open":4,"done":2,"overdue":1}]"#.utf8)
    let workload = try MahamJSON.decoder().decode([TasksWorkload].self, from: json)
    let backWorkload = try MahamJSON.decoder().decode(
      [TasksWorkload].self, from: MahamJSON.encoder().encode(workload))
    #expect(backWorkload == workload)
    #expect(backWorkload.first?.userId == "u1" && backWorkload.first?.overdue == 1)
  }
}
