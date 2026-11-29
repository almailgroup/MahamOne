import Foundation
import Testing

@testable import MahamKit

/// Ports of maham-tasks/tests/unit/outbox.test.ts.
@Suite struct TasksOutboxTests {
  let start = Date(timeIntervalSince1970: 1_800_000_000)
  func item(_ change: TasksOutboxItem.Change, owner: String = "me", after seconds: Double = 0) -> TasksOutboxItem {
    TasksOutboxItem(id: UUID().uuidString, at: start.addingTimeInterval(seconds), owner: owner, change: change)
  }

  @Test func aNewerChangeToTheSameThingReplacesTheOlder() {
    var items: [TasksOutboxItem] = []
    items = TasksOutbox.keep(item(.status(taskId: "t", status: .inProgress, title: "T")), in: items)
    items = TasksOutbox.keep(item(.move(taskId: "t", status: .inReview, position: 1, title: "T"), after: 1), in: items)
    #expect(items.count == 1)
    items = TasksOutbox.keep(item(.reschedule(taskId: "t", dueAt: nil, title: "T"), after: 2), in: items)
    items = TasksOutbox.keep(item(.checklist(taskId: "t", itemId: "s1", done: true), after: 3), in: items)
    items = TasksOutbox.keep(item(.checklist(taskId: "t", itemId: "s1", done: false), after: 4), in: items)
    #expect(items.count == 3)
  }

  @Test func commentsAreEachKeptAndOwnersApart() {
    var items: [TasksOutboxItem] = []
    items = TasksOutbox.keep(item(.comment(taskId: "t", content: "one")), in: items)
    items = TasksOutbox.keep(item(.comment(taskId: "t", content: "two"), after: 1), in: items)
    items = TasksOutbox.keep(item(.status(taskId: "t", status: .done, title: "T"), owner: "other", after: 2), in: items)
    items = TasksOutbox.keep(item(.status(taskId: "t", status: .todo, title: "T"), after: 3), in: items)
    #expect(items.count == 4)
    #expect(TasksOutbox.changes(for: "me", in: items).count == 3)
  }

  @Test func listsShowWhatIsWaiting() {
    let tasks = [TaskItem(id: "t", title: "T", status: .todo), TaskItem(id: "u", title: "U")]
    let due = start.addingTimeInterval(86_400)
    let pending = [
      item(.move(taskId: "t", status: .inProgress, position: 9, title: "T")),
      item(.reschedule(taskId: "t", dueAt: due, title: "T"), after: 1),
    ]
    let shown = TasksOutbox.applied(tasks, pending)
    #expect(shown[0].status == .inProgress && shown[0].dueAt == due)
    #expect(shown[1] == tasks[1])
    #expect(TasksOutbox.waiting(pending) == ["t"])
  }

  @Test func itemsSurviveBeingKept() throws {
    let original = item(.reschedule(taskId: "t", dueAt: start, title: "T"))
    let data = try JSONEncoder().encode([original])
    #expect(try JSONDecoder().decode([TasksOutboxItem].self, from: data) == [original])
  }
}
