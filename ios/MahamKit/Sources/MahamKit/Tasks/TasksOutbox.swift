import Foundation

/// Changes made without a connection, kept to send later
/// (maham-tasks/src/lib/outbox.ts): moves and status changes, due dates, step
/// ticks and comments. A newer change to the same thing replaces the older;
/// comments are each kept. They go oldest first.
public struct TasksOutboxItem: Codable, Sendable, Equatable, Identifiable {
  public enum Change: Codable, Sendable, Equatable {
    case move(taskId: String, status: TaskStatus, position: Double, title: String)
    case status(taskId: String, status: TaskStatus, title: String)
    case reschedule(taskId: String, dueAt: Date?, title: String)
    case checklist(taskId: String, itemId: String, done: Bool)
    case comment(taskId: String, content: String)

    public var taskId: String {
      switch self {
      case .move(let id, _, _, _), .status(let id, _, _), .reschedule(let id, _, _), .checklist(let id, _, _),
        .comment(let id, _):
        id
      }
    }
  }

  public var id: String
  public var at: Date
  public var owner: String
  public var change: Change

  public init(id: String = UUID().uuidString, at: Date = Date(), owner: String, change: Change) {
    self.id = id
    self.at = at
    self.owner = owner
    self.change = change
  }

  /// `sameTarget`: the same task's status, the same task's due date, or the same step.
  func replaces(_ other: TasksOutboxItem) -> Bool {
    guard owner == other.owner else { return false }
    switch (change, other.change) {
    case (.move, .move), (.move, .status), (.status, .move), (.status, .status),
      (.reschedule, .reschedule):
      return change.taskId == other.change.taskId
    case (.checklist(_, let a, _), .checklist(_, let b, _)):
      return a == b
    default:
      return false
    }
  }
}

public enum TasksOutbox {
  /// `keepChange`: the list with this change added, replacing an older one to the same thing.
  public static func keep(_ item: TasksOutboxItem, in items: [TasksOutboxItem]) -> [TasksOutboxItem] {
    items.filter { !item.replaces($0) } + [item]
  }

  /// `changesFor`: one person's, oldest first.
  public static func changes(for owner: String, in items: [TasksOutboxItem]) -> [TasksOutboxItem] {
    items.filter { $0.owner == owner }.sorted { $0.at < $1.at }
  }

  /// `withPending`: the tasks as they will be once the kept changes are sent.
  public static func applied(_ tasks: [TaskItem], _ pending: [TasksOutboxItem]) -> [TaskItem] {
    guard !pending.isEmpty else { return tasks }
    return tasks.map { task in
      var next = task
      for item in pending where item.change.taskId == task.id {
        switch item.change {
        case .move(_, let status, _, _), .status(_, let status, _): next.status = status
        case .reschedule(_, let due, _): next.dueAt = due
        default: break
        }
      }
      return next
    }
  }

  /// The tasks with a change waiting to send.
  public static func waiting(_ pending: [TasksOutboxItem]) -> Set<String> {
    Set(pending.map(\.change.taskId))
  }
}
