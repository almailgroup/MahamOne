import Foundation
import Testing

@testable import MahamKit

@Suite("Tasks timeline")
struct TasksTimelineTests {
  /// Noon in Kuwait on a day.
  func at(_ day: String, hour: Int = 12) -> Date {
    TasksTimeline.noon(day).addingTimeInterval(Double(hour - 15) * 3600)
  }

  func task(_ id: String, due: String?, status: TaskStatus = .todo, milestone: String? = nil) -> TaskItem {
    var task = TaskItem(id: id, title: "Task \(id)", status: status, dueAt: due.map { at($0) })
    task.milestoneId = milestone
    return task
  }

  func milestone(_ id: String, _ day: String, title: String? = nil, reached: Bool = false) -> TasksMilestone {
    TasksMilestone(id: id, projectId: "p", title: title ?? "Milestone \(id)", dueOn: day, doneAt: reached ? Date() : nil)
  }

  @Test("days count from 1970 and back")
  func dayNumbers() {
    #expect(TasksTimeline.dayNumber("1970-01-01") == 0)
    #expect(TasksTimeline.dayNumber("1970-01-02") == 1)
    #expect(TasksTimeline.day(fromNumber: TasksTimeline.dayNumber("2026-11-29")) == "2026-11-29")
  }

  @Test("the office's day is Kuwait's")
  func officeDay() {
    // 22:30 UTC on 29 November is 01:30 on 30 November in Kuwait.
    let late = Date(timeIntervalSince1970: TimeInterval(TasksTimeline.dayNumber("2026-11-29")) * 86_400 + 22.5 * 3600)
    #expect(TasksTimeline.officeDay(late) == "2026-11-30")
  }

  @Test("a milestone is reached, late or due, with the days to it")
  func states() {
    let due = TasksTimeline.state(of: milestone("a", "2026-12-01"), today: "2026-11-29")
    #expect(due.state == .due && due.daysLeft == 2)
    #expect(TasksTimeline.state(of: milestone("a", "2026-11-26"), today: "2026-11-29").state == .late)
    #expect(TasksTimeline.state(of: milestone("a", "2026-11-26"), today: "2026-11-29").daysLeft == -3)
    #expect(TasksTimeline.state(of: milestone("a", "2026-11-26", reached: true), today: "2026-11-29").state == .reached)
  }

  @Test("milestones in date order, the same day by name")
  func sorting() {
    let sorted = TasksTimeline.sorted([
      milestone("c", "2026-12-05", title: "B"), milestone("a", "2026-12-01"), milestone("b", "2026-12-05", title: "A"),
    ])
    #expect(sorted.map(\.id) == ["a", "b", "c"])
  }

  @Test("the range runs Sunday to Saturday, at least a fortnight past today")
  func range() {
    // 29 November 2026 is a Sunday.
    let layout = TasksTimeline.layout(milestones: [], tasks: [], now: at("2026-11-29"))
    #expect(layout.first == "2026-11-29")
    #expect(layout.last == "2026-12-12")
    #expect(layout.days == 14)
    #expect(layout.grain == .week)
    #expect(layout.ticks.map(\.day) == ["2026-11-29", "2026-12-06"])
    #expect(abs(layout.today - 0.5 / 14) < 0.0001)
    #expect(layout.lanes.isEmpty)
  }

  @Test("a lane per milestone, then the loose open work; done loose work is left off")
  func lanes() {
    let milestones = [milestone("m2", "2026-12-20"), milestone("m1", "2026-12-10")]
    let tasks = [
      task("a", due: "2026-12-03", milestone: "m1"),
      task("b", due: "2026-12-08", status: .done, milestone: "m1"),
      task("c", due: "2026-12-04"),
      task("d", due: "2026-11-30", status: .done),
      task("e", due: nil, milestone: "m2"),
    ]
    let layout = TasksTimeline.layout(milestones: milestones, tasks: tasks, now: at("2026-11-29"))
    #expect(layout.lanes.map { $0.milestone?.id } == ["m1", "m2", nil])
    #expect(layout.lanes[0].points.map(\.task.id) == ["a", "b"])
    #expect(layout.lanes[0].from < layout.lanes[0].to)
    #expect(layout.lanes[1].points.isEmpty)
    #expect(layout.lanes[1].from == layout.lanes[1].to)
    #expect(layout.lanes[2].points.map(\.task.id) == ["c"])
    #expect(layout.last == "2026-12-26")
  }

  @Test("over sixteen weeks reads month by month")
  func months() {
    let layout = TasksTimeline.layout(
      milestones: [milestone("m", "2027-06-15")], tasks: [], now: at("2026-11-29"))
    #expect(layout.grain == .month)
    #expect(layout.ticks.first?.day == "2026-12-01")
    #expect(layout.ticks.allSatisfy { $0.day.hasSuffix("-01") })
  }

  @Test("an open task past its time is late on the chart")
  func overdue() {
    let layout = TasksTimeline.layout(
      milestones: [milestone("m", "2026-12-01")], tasks: [task("a", due: "2026-11-20", milestone: "m")],
      now: at("2026-11-29"))
    #expect(layout.lanes[0].points.first?.overdue == true)
    #expect(layout.first == "2026-11-15")
  }

  @Test("progress counts every task under the milestone")
  func progress() {
    let tasks = [
      task("a", due: nil, status: .done, milestone: "m"), task("b", due: nil, milestone: "m"), task("c", due: nil),
    ]
    let progress = TasksTimeline.progress("m", tasks: tasks)
    #expect(progress.done == 1 && progress.total == 2)
    #expect(TasksTimeline.loose(tasks, milestones: [milestone("m", "2026-12-01")]).map(\.id) == ["c"])
  }

  @Test("a milestone needs a name of up to 120 characters and a real day")
  func checks() throws {
    let checked = try TasksTimeline.checked(title: "  Site live ", dueOn: "2026-12-01")
    #expect(checked.title == "Site live" && checked.dueOn == "2026-12-01")
    #expect(throws: TasksActionError("milestone.titleNeeded")) { try TasksTimeline.checked(title: " ", dueOn: "2026-12-01") }
    #expect(throws: TasksActionError("milestone.titleTooLong")) {
      try TasksTimeline.checked(title: String(repeating: "a", count: 121), dueOn: "2026-12-01")
    }
    #expect(throws: TasksActionError("milestone.dateNeeded")) { try TasksTimeline.checked(title: "A", dueOn: "2026-02-30") }
    #expect(throws: TasksActionError("milestone.dateNeeded")) { try TasksTimeline.checked(title: "A", dueOn: "") }
  }

  @Test("the database's own refusals have their words")
  func raised() {
    let error = MahamError.server(status: 400, code: "P0001", message: "That milestone belongs to another project.")
    #expect(TasksRaised.key(for: error) == "milestone.otherProject")
    #expect(TasksRaised.key(for: MahamError.offline) == nil)
  }

  @Test("a task reads its milestone")
  func decodes() throws {
    let json = #"{"id":"t","title":"T","status":"todo","priority":"medium","position":1,"repeat_interval":1,"milestone_id":"m"}"#
    let task = try MahamJSON.decoder().decode(TaskItem.self, from: Data(json.utf8))
    #expect(task.milestoneId == "m")
  }
}
