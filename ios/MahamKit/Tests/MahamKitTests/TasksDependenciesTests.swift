import Foundation
import Testing

@testable import MahamKit

@Suite("Tasks dependencies")
struct TasksDependenciesTests {
  func ref(_ id: String, _ status: TaskStatus) -> TasksTaskRef {
    TasksTaskRef(id: id, title: "Task \(id)", status: status)
  }

  @Test("open tasks come first, each group in its order")
  func openFirst() {
    let sorted = TasksDependencies.openFirst([
      ref("a", .done), ref("b", .todo), ref("c", .done), ref("d", .inProgress),
    ])
    #expect(sorted.map(\.id) == ["b", "d", "a", "c"])
  }

  @Test("the open count leaves out finished tasks")
  func openCount() {
    let links = TasksDependencies(waitingOn: [ref("a", .done), ref("b", .todo)], holdingUp: [ref("c", .todo)])
    #expect(links.openCount == 1)
    #expect(TasksDependencies(waitingOn: [ref("a", .done)]).openCount == 0)
  }

  @Test("a row reads the embedded task")
  func decodes() throws {
    struct Row: Decodable { let task: TasksTaskRef? }
    let json = #"[{"blocked_by":"x","task":{"id":"x","title":"Order paper","status":"in_progress"}},{"blocked_by":"y","task":null}]"#
    let rows = try MahamJSON.decoder().decode([Row].self, from: Data(json.utf8))
    #expect(rows.compactMap(\.task) == [ref("x", .inProgress).with(title: "Order paper")])
  }
}

extension TasksTaskRef {
  fileprivate func with(title: String) -> TasksTaskRef {
    TasksTaskRef(id: id, title: title, status: status)
  }
}

@Suite("Task counts on cards")
struct TaskCardCountsTests {
  @Test("a task reads its steps and what it waits on, and keeps them on the iPhone")
  func counts() throws {
    let json = #"{"id":"t","title":"T","status":"todo","priority":"medium","position":1,"repeat_interval":1,"checklist":[{"done":true},{"done":false},{"done":true}],"waiting_on":2}"#
    let task = try MahamJSON.decoder().decode(TaskItem.self, from: Data(json.utf8))
    #expect(task.stepsDone == 2 && task.stepsTotal == 3 && task.waitingOn == 2)
    let kept = try MahamJSON.decoder().decode(TaskItem.self, from: MahamJSON.encoder().encode(task))
    #expect(kept.stepsDone == 2 && kept.stepsTotal == 3 && kept.waitingOn == 2)
    let plain = try MahamJSON.decoder().decode(
      TaskItem.self, from: Data(#"{"id":"t","title":"T","status":"todo","priority":"medium"}"#.utf8))
    #expect(plain.stepsTotal == 0 && plain.waitingOn == 0)
  }
}
