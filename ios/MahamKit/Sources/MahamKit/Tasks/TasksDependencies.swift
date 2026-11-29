import Foundation

/// A task another waits on, or one waiting on it (`task_dependencies`).
public struct TasksTaskRef: Decodable, Sendable, Equatable, Identifiable {
  public let id: String
  public var title: String
  public var status: TaskStatus
}

/// `listTaskDependencies`: what a task waits on, and what waits on it, the open ones first.
public struct TasksDependencies: Sendable, Equatable {
  public var waitingOn: [TasksTaskRef] = []
  public var holdingUp: [TasksTaskRef] = []
  /// Open tasks it still waits on.
  public var openCount: Int { waitingOn.filter { $0.status != .done }.count }

  public init(waitingOn: [TasksTaskRef] = [], holdingUp: [TasksTaskRef] = []) {
    self.waitingOn = waitingOn
    self.holdingUp = holdingUp
  }

  static func openFirst(_ tasks: [TasksTaskRef]) -> [TasksTaskRef] {
    tasks.enumerated().sorted { a, b in
      let x = a.element.status == .done ? 1 : 0, y = b.element.status == .done ? 1 : 0
      return x != y ? x < y : a.offset < b.offset
    }.map(\.element)
  }
}

extension TasksRepository {
  /// nil when the database has no dependencies yet.
  public func dependencies(of taskId: String) async throws -> TasksDependencies? {
    struct Waiting: Decodable { let task: TasksTaskRef? }
    do {
      async let waiting: [Waiting] = db.select(
        "task_dependencies", schema: .tasks,
        [.select("blocked_by,task:tasks!task_dependencies_blocked_by_fkey(id,title,status)"), .eq("task_id", taskId)])
      async let holding: [Waiting] = db.select(
        "task_dependencies", schema: .tasks,
        [.select("task_id,task:tasks!task_dependencies_task_id_fkey(id,title,status)"), .eq("blocked_by", taskId)])
      let (w, h) = try await (waiting, holding)
      return TasksDependencies(
        waitingOn: TasksDependencies.openFirst(w.compactMap(\.task)),
        holdingUp: TasksDependencies.openFirst(h.compactMap(\.task)))
    } catch MahamError.server(_, let code, _) where code == "PGRST205" || code == "42P01" {
      return nil
    }
  }

  /// `addTaskDependency`: this task waits on `blockedBy` (already so is fine; a circle is refused).
  public func addDependency(_ taskId: String, waitsOn blockedBy: String) async throws {
    guard taskId != blockedBy else { throw TasksActionError("dependency.itself") }
    do {
      try await db.insert("task_dependencies", schema: .tasks, ["task_id": taskId, "blocked_by": blockedBy])
    } catch MahamError.server(let status, let code, let message) {
      if message.contains("task.dependencyCycle") { throw TasksActionError("dependency.cycle") }
      if code == "23505" { return }
      throw MahamError.server(status: status, code: code, message: message)
    }
  }

  /// `removeTaskDependency`.
  public func removeDependency(_ taskId: String, waitsOn blockedBy: String) async throws {
    try await db.delete(
      "task_dependencies", schema: .tasks, where: [.eq("task_id", taskId), .eq("blocked_by", blockedBy)])
  }
}
