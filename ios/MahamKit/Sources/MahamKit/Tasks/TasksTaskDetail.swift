import Foundation

/// The quick dates of a due date or a follow-up (`quickDateOptions`,
/// maham-tasks/src/lib/dates.ts): in working days, Sunday to Thursday around
/// the company's holidays; at 17:00 for a due date, 09:00 for a follow-up;
/// the start of next week always at 09:00.
public enum TasksQuickDate: String, CaseIterable, Sendable {
  case laterToday, nextWorkingDay, in3WorkingDays, nextWeek, inAWeek

  /// The words' key (`quick.*`).
  public var key: String { "quick.\(rawValue)" }

  /// The choices in order; "Later today" only for a due date.
  public static func options(includeToday: Bool) -> [TasksQuickDate] {
    includeToday ? allCases : allCases.filter { $0 != .laterToday }
  }

  public func value(
    now: Date = Date(), holidays: Set<String>, hour: Int = 17, calendar: Calendar = TasksWorkWeek.gregorian
  ) -> Date {
    switch self {
    case .laterToday:
      return TasksWorkWeek.at(hour, on: now, calendar: calendar)
    case .nextWorkingDay:
      return TasksWorkWeek.at(hour, on: TasksWorkWeek.nextWorkingDay(from: now, holidays: holidays, calendar: calendar), calendar: calendar)
    case .in3WorkingDays:
      return TasksWorkWeek.at(hour, on: TasksWorkWeek.adding(3, to: now, holidays: holidays, calendar: calendar), calendar: calendar)
    case .nextWeek:
      return TasksWorkWeek.at(9, on: TasksWorkWeek.startOfNextWeek(from: now, holidays: holidays, calendar: calendar), calendar: calendar)
    case .inAWeek:
      let weekOn = calendar.date(byAdding: .day, value: 7, to: now) ?? now
      return TasksWorkWeek.at(hour, on: TasksWorkWeek.onOrAfter(weekOn, holidays: holidays, calendar: calendar), calendar: calendar)
    }
  }
}

extension TasksWorkWeek {
  /// `startOfNextWeek`: the coming Sunday (from Friday or Saturday, the day
  /// after the weekend), or the first working day from it.
  public static func startOfNextWeek(from: Date, holidays: Set<String>, calendar: Calendar = TasksWorkWeek.gregorian) -> Date {
    let weekday = calendar.component(.weekday, from: from)
    let until = (1 - weekday + 7) % 7
    let ahead = calendar.date(byAdding: .day, value: until == 0 ? 7 : until, to: from) ?? from
    return onOrAfter(ahead, holidays: holidays, calendar: calendar)
  }
}

/// A line of a task's history (`task_activity`), with who did it.
public struct TasksActivity: Decodable, Sendable, Equatable, Identifiable {
  public let id: String
  public var actorId: String?
  public var action: String
  public var field: String?
  public var oldValue: String?
  public var newValue: String?
  public var createdAt: Date
  public var actor: TasksProfile?

  enum CodingKeys: String, CodingKey {
    case id, action, field, actor
    case actorId = "actor_id"
    case oldValue = "old_value"
    case newValue = "new_value"
    case createdAt = "created_at"
  }
}

extension TasksRepository {
  /// `getTaskActivity`: the latest 100, newest first.
  public func activity(taskId: String) async throws -> [TasksActivity] {
    try await db.select(
      "task_activity", schema: .tasks,
      [.select("*,actor:profiles(*)"), .eq("task_id", taskId), .order("created_at", ascending: false), .limit(100)])
  }

  /// `setFollowUp`: when, and what to chase (≤500); nil clears both.
  public func setFollowUp(taskId: String, at: Date?, note: String?) async throws {
    struct Patch: Encodable {
      let follow_up_at: Date?
      let follow_up_note: String?
      func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(follow_up_at, forKey: .follow_up_at)
        try c.encode(follow_up_note, forKey: .follow_up_note)
      }
      enum CodingKeys: String, CodingKey { case follow_up_at, follow_up_note }
    }
    let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if trimmed.utf16.count > 500 { throw TasksActionError("follow.pickValid") }
    struct Row: Decodable { let id: String }
    let rows: [Row] = try await db.update(
      "tasks", schema: .tasks,
      Patch(follow_up_at: at, follow_up_note: at == nil || trimmed.isEmpty ? nil : trimmed),
      where: [.eq("id", taskId)], returning: "id")
    if rows.isEmpty { throw TasksActionError("action.noPermissionFollowUp") }
  }

  /// `removeChecklistItem`: a manager's.
  public func removeStep(_ id: String) async throws {
    let gone = try await db.deleteCounting("task_checklist_items", schema: .tasks, where: [.eq("id", id)])
    if gone == 0 { throw TasksActionError("checklist.noPermission") }
  }

  /// `deleteComment`: a manager's.
  public func deleteComment(_ id: String) async throws {
    let gone = try await db.deleteCounting("comments", schema: .tasks, where: [.eq("id", id)])
    if gone == 0 { throw TasksActionError("action.noPermissionDeleteComment") }
  }
}
