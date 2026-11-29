import Foundation

/// A reminder that couldn't be delivered (`my_reminder_failures`,
/// `reminder_failures`): which way, how often it was tried, and why.
public struct TasksReminderFailure: Decodable, Sendable, Equatable {
  /// The admin's list names whose it was.
  public var userId: String?
  public var person: String?
  /// "email", "telegram", "whatsapp" or "push".
  public var channel: String
  public var kind: String
  public var attempts: Int
  public var lastError: String?
  public var failedAt: Date

  enum CodingKeys: String, CodingKey {
    case person, channel, kind, attempts
    case userId = "user_id"
    case lastError = "last_error"
    case failedAt = "failed_at"
  }

  /// The channel's words (delivery-failures.tsx's `CHANNEL`).
  public var channelKey: String {
    switch channel {
    case "telegram": "remind.telegram"
    case "whatsapp": "remind.whatsapp"
    case "push": "remind.push"
    default: "auth.email"
    }
  }
}

/// A fault, as an admin sees it (`recent_errors`): grouped and counted.
public struct TasksAppError: Decodable, Sendable, Equatable {
  public var occurredAt: Date
  public var person: String?
  public var source: String
  public var message: String
  public var route: String?
  public var seen: Int

  enum CodingKeys: String, CodingKey {
    case person, source, message, route, seen
    case occurredAt = "occurred_at"
  }
}

extension TasksRepository {
  /// Your own reminders that couldn't be delivered in the last week.
  public func myReminderFailures() async throws -> [TasksReminderFailure] {
    try await db.rpc("my_reminder_failures", schema: .tasks, ["since_hours": 168])
  }

  /// The team's (an admin's; the database refuses anyone else).
  public func teamReminderFailures() async throws -> [TasksReminderFailure] {
    try await db.rpc("reminder_failures", schema: .tasks, ["since_hours": 168])
  }

  /// The last three days' faults (an admin's).
  public func recentErrors() async throws -> [TasksAppError] {
    try await db.rpc("recent_errors", schema: .tasks, ["since_hours": 72])
  }
}
