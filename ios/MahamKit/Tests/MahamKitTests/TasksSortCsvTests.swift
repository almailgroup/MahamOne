import Foundation
import Testing

@testable import MahamKit

/// Ports of task-filters.test.ts (sorting) and csv.test.ts.
@Suite struct TasksSortCsvTests {
  let now = ISO8601DateFormatter().date(from: "2026-11-29T07:00:00Z")!
  var tasks: [TaskItem] {
    [
      TaskItem(id: "b", title: "beta", status: .done, priority: .low, dueAt: now.addingTimeInterval(3600)),
      TaskItem(id: "a", title: "Alpha", status: .inReview, priority: .urgent),
      TaskItem(id: "c", title: "charlie", status: .todo, priority: .high, dueAt: now),
    ]
  }

  @Test func sortsByEachField() {
    #expect(TasksSort(.title).apply(tasks).map(\.id) == ["a", "b", "c"])
    #expect(TasksSort(.title, ascending: false).apply(tasks).map(\.id) == ["c", "b", "a"])
    #expect(TasksSort(.status).apply(tasks).map(\.id) == ["c", "a", "b"])
    #expect(TasksSort(.priority, ascending: false).apply(tasks).map(\.id) == ["a", "c", "b"])
  }

  @Test func undatedStayLastBothWays() {
    #expect(TasksSort(.due).apply(tasks).map(\.id) == ["c", "b", "a"])
    #expect(TasksSort(.due, ascending: false).apply(tasks).map(\.id) == ["b", "c", "a"])
  }

  @Test func cyclesAscendingDescendingNone() {
    let first = TasksSort.next(nil, .title)
    #expect(first == TasksSort(.title))
    let second = TasksSort.next(first, .title)
    #expect(second == TasksSort(.title, ascending: false))
    #expect(TasksSort.next(second, .title) == nil)
    #expect(TasksSort.next(second, .due) == TasksSort(.due))
  }

  @Test func csvCellsAndFile() {
    #expect(TasksCsv.cell("plain") == "plain")
    #expect(TasksCsv.cell("a, b") == "\"a, b\"")
    #expect(TasksCsv.cell("say \"hi\"") == "\"say \"\"hi\"\"\"")
    // A website textarea sends CRLF, which Swift reads as one character.
    #expect(TasksCsv.cell("one\r\ntwo") == "\"one\r\ntwo\"")
    #expect(TasksCsv.cell("one\rtwo") == "\"one\rtwo\"")
    let csv = TasksCsv.tasks(
      [TaskItem(id: "x", title: "Pay rent", description: "line 1\nline 2", status: .todo, priority: .high)],
      header: [:], status: { $0.rawValue }, priority: { $0.rawValue }, assignees: { _ in ["Noor", "Omar"] },
      projectName: { _ in "General" })
    #expect(csv.hasPrefix("\u{FEFF}Title,Project,status,priority,due,assignees,created,description\r\n"))
    #expect(csv.contains("Pay rent,General,todo,high,,Noor; Omar,,\"line 1\nline 2\"\r\n"))
    #expect(TasksCsv.filename("Overdue Tasks", now: now) == "overdue-tasks-2026-11-29.csv")
    #expect(TasksCsv.filename("مهام", now: now) == "tasks-2026-11-29.csv")
  }

  @Test("the list's filters: status, priority, who, label and words")
  func listFilters() {
    var task = TaskItem(id: "t", title: "Renew the licence", description: "At the ministry", status: .inProgress,
      priority: .high, assigneeIds: ["u1"])
    task.labelIds = ["l1"]
    var unassigned = TaskItem(id: "u", title: "Tidy up", priority: .low)
    unassigned.labelIds = []
    #expect(TasksListFilters().matches(task))
    #expect(!TasksListFilters().isActive)
    #expect(TasksListFilters(status: .inProgress).matches(task))
    #expect(!TasksListFilters(status: .todo).matches(task))
    #expect(!TasksListFilters(priority: .low).matches(task))
    #expect(TasksListFilters(assignee: "u1").matches(task))
    #expect(!TasksListFilters(assignee: "u2").matches(task))
    #expect(TasksListFilters(assignee: TasksListFilters.unassigned).matches(unassigned))
    #expect(!TasksListFilters(assignee: TasksListFilters.unassigned).matches(task))
    #expect(TasksListFilters(label: "l1").matches(task))
    #expect(!TasksListFilters(label: "l1").matches(unassigned))
    #expect(TasksListFilters(query: " MINISTRY ").matches(task))
    #expect(!TasksListFilters(query: "payroll").matches(task))
    #expect(TasksListFilters(query: " ").isActive == false)
  }
}
