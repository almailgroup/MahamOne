import Foundation

/// Where and when a person's task reminders go (`notification_preferences`).
public struct TasksReminderPrefs: Codable, Sendable, Equatable {
  public var emailEnabled: Bool
  public var telegramEnabled: Bool
  public var whatsappEnabled: Bool
  public var telegramChatId: String?
  public var whatsappNumber: String?
  public var telegramLinkCode: String?
  public var remindAssigned: Bool
  public var remindDueSoon: Bool
  public var remindOverdue: Bool
  public var remindFollowUp: Bool
  /// Absent before the database's migration 37.
  public var morningSummary: Bool?
  public var dueSoonLeadHours: Int

  enum CodingKeys: String, CodingKey {
    case emailEnabled = "email_enabled"
    case telegramEnabled = "telegram_enabled"
    case whatsappEnabled = "whatsapp_enabled"
    case telegramChatId = "telegram_chat_id"
    case whatsappNumber = "whatsapp_number"
    case telegramLinkCode = "telegram_link_code"
    case remindAssigned = "remind_assigned"
    case remindDueSoon = "remind_due_soon"
    case remindOverdue = "remind_overdue"
    case remindFollowUp = "remind_follow_up"
    case morningSummary = "morning_summary"
    case dueSoonLeadHours = "due_soon_lead_hours"
  }

  /// `+` and 7 to 15 digits, the first not 0.
  public static func isWhatsAppNumber(_ text: String) -> Bool {
    let number = text.trimmingCharacters(in: .whitespaces)
    guard number.hasPrefix("+") else { return false }
    let digits = number.dropFirst()
    // `/^\+[1-9]\d{6,14}$/`: ASCII digits only (Arabic-Indic ones are refused, as the website's).
    return (7...15).contains(digits.count) && digits.allSatisfy { ("0"..."9").contains($0) } && digits.first != "0"
  }

  /// The hours ahead a due-soon reminder goes, 1 to 168.
  public static func lead(_ hours: Int) -> Int { min(168, max(1, hours)) }

  /// `createTelegramLinkCode`: eight characters people can't misread.
  public static func linkCode() -> String {
    let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    return String((0..<8).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
  }
}

extension TasksRepository {
  public func reminderPrefs(userId: String) async throws -> TasksReminderPrefs? {
    let rows: [TasksReminderPrefs] = try await db.select(
      "notification_preferences", schema: .tasks, [.select("*"), .eq("user_id", userId), .limit(1)])
    return rows.first
  }

  /// `updateNotificationPreferences`.
  public func saveReminderPrefs(_ prefs: TasksReminderPrefs, userId: String) async throws {
    let number = (prefs.whatsappNumber ?? "").trimmingCharacters(in: .whitespaces)
    if prefs.whatsappEnabled && !TasksReminderPrefs.isWhatsAppNumber(number) {
      throw TasksActionError("action.whatsappFormat")
    }
    struct Patch: Encodable {
      let email_enabled: Bool
      let telegram_enabled: Bool
      let whatsapp_enabled: Bool
      let whatsapp_number: String?
      let remind_assigned: Bool
      let remind_due_soon: Bool
      let remind_overdue: Bool
      let remind_follow_up: Bool
      let morning_summary: Bool?
      let due_soon_lead_hours: Int
      func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(email_enabled, forKey: .email_enabled)
        try c.encode(telegram_enabled, forKey: .telegram_enabled)
        try c.encode(whatsapp_enabled, forKey: .whatsapp_enabled)
        try c.encode(whatsapp_number, forKey: .whatsapp_number)
        try c.encode(remind_assigned, forKey: .remind_assigned)
        try c.encode(remind_due_soon, forKey: .remind_due_soon)
        try c.encode(remind_overdue, forKey: .remind_overdue)
        try c.encode(remind_follow_up, forKey: .remind_follow_up)
        try c.encodeIfPresent(morning_summary, forKey: .morning_summary)
        try c.encode(due_soon_lead_hours, forKey: .due_soon_lead_hours)
      }
      enum CodingKeys: String, CodingKey {
        case email_enabled, telegram_enabled, whatsapp_enabled, whatsapp_number, remind_assigned, remind_due_soon
        case remind_overdue, remind_follow_up, morning_summary, due_soon_lead_hours
      }
    }
    struct Row: Decodable { let user_id: String }
    do {
      let _: [Row] = try await db.update(
        "notification_preferences", schema: .tasks,
        Patch(
          email_enabled: prefs.emailEnabled, telegram_enabled: prefs.telegramEnabled,
          whatsapp_enabled: prefs.whatsappEnabled, whatsapp_number: number.isEmpty ? nil : number,
          remind_assigned: prefs.remindAssigned, remind_due_soon: prefs.remindDueSoon,
          remind_overdue: prefs.remindOverdue, remind_follow_up: prefs.remindFollowUp,
          morning_summary: prefs.morningSummary, due_soon_lead_hours: TasksReminderPrefs.lead(prefs.dueSoonLeadHours)),
        where: [.eq("user_id", userId)], returning: "user_id")
    } catch MahamError.server(_, let code, _) where code == "23514" {
      throw TasksActionError("action.channelNeedsTarget")
    }
  }

  /// A new code to send the Telegram bot, which links the chat.
  public func telegramLinkCode(userId: String) async throws -> String {
    let code = TasksReminderPrefs.linkCode()
    struct Row: Decodable { let user_id: String }
    let _: [Row] = try await db.update(
      "notification_preferences", schema: .tasks, ["telegram_link_code": code], where: [.eq("user_id", userId)],
      returning: "user_id")
    return code
  }

  /// `unlinkTelegram`.
  public func unlinkTelegram(userId: String) async throws {
    struct Patch: Encodable {
      func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(false, forKey: .telegram_enabled)
        try c.encodeNil(forKey: .telegram_chat_id)
        try c.encodeNil(forKey: .telegram_link_code)
      }
      enum Key: String, CodingKey { case telegram_enabled, telegram_chat_id, telegram_link_code }
    }
    struct Row: Decodable { let user_id: String }
    let _: [Row] = try await db.update(
      "notification_preferences", schema: .tasks, Patch(), where: [.eq("user_id", userId)], returning: "user_id")
  }

  /// `updateProfile`: the person's own name (2–120 characters).
  public func setMyName(_ name: String, userId: String) async throws {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    try TasksValidation.checkName(trimmed, short: "validation.enterFullName")
    struct Row: Decodable { let id: String }
    let _: [Row] = try await db.update(
      "profiles", schema: .tasks, ["full_name": trimmed], where: [.eq("id", userId)], returning: "id")
  }
}
