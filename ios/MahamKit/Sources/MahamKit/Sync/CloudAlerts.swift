import Foundation

// Settings → Email alerts (src/pages/settings/alerts.tsx, change-alerts.tsx):
// each person's own morning email for a company, the kinds of paper it
// covers, the email sent now, and the team's changes by email. The
// database's functions and the email-alerts Edge Function, called as the
// signed-in person (src/cloud/supabase-api.ts).

/// The morning email as kept for the person (`email_alert_settings`).
public struct EmailAlertSettings: Sendable, Equatable {
  public var enabled: Bool
  public var topics: [String]
  public var lastSentAt: String?
  public var lastError: String
  public var lastErrorAt: String?
  /// The email sender is set up in Supabase.
  public var functionReady: Bool

  /// `ALERT_TOPICS`.
  public static let topics = ["documents", "deadlines", "cheques", "bills", "invoices"]
  /// `BOOKS_TOPICS`: left out for a member the owner gave no access to Books.
  public static let booksTopics = ["cheques", "bills", "invoices"]
  /// `DOCUMENT_ALERT_KINDS`.
  public static let documentKinds = ["company", "vehicle", "staff", "client"]

  static func read(_ row: JSONValue?) -> EmailAlertSettings {
    EmailAlertSettings(
      enabled: row?["enabled"] == .bool(true),
      topics: (row?["topics"]?.array?.compactMap(\.string) ?? topics).filter { topics.contains($0) },
      lastSentAt: row?["last_sent_at"]?.string, lastError: row?["last_error"]?.string ?? "",
      lastErrorAt: row?["last_error_at"]?.string, functionReady: row?["function_ready"] == .bool(true))
  }
}

/// The team's changes by email (`change_notification_settings`).
public struct ChangeNotificationSettings: Sendable, Equatable {
  public var enabled: Bool
  public var immediateKinds: [String]
  /// "daily" or "off".
  public var digest: String
  public var lastSentAt: String?
  public var lastError: String
  public var lastErrorAt: String?
  public var functionReady: Bool

  /// `IMMEDIATE_KINDS`.
  public static let immediateKinds = ["document", "cheque", "approval", "member", "settings", "people"]

  static func read(_ row: JSONValue?) -> ChangeNotificationSettings {
    ChangeNotificationSettings(
      enabled: row?["enabled"] == .bool(true),
      immediateKinds: (row?["immediate_kinds"]?.array?.compactMap(\.string) ?? immediateKinds).filter {
        immediateKinds.contains($0)
      },
      digest: row?["digest"]?.string == "off" ? "off" : "daily", lastSentAt: row?["last_sent_at"]?.string,
      lastError: row?["last_error"]?.string ?? "", lastErrorAt: row?["last_error_at"]?.string,
      functionReady: row?["function_ready"] == .bool(true))
  }
}

/// Why the email wasn't sent (`AlertEmailError`).
public struct AlertEmailError: Error, Sendable, Equatable {
  /// offline, auth, permission, invalid, not_enabled, too_soon, no_company,
  /// not_configured, not_ready, not_deployed, send_failed, failed.
  public var code: String
  public var detail: String

  public init(_ code: String, _ detail: String = "") {
    self.code = code
    self.detail = detail
  }

  static let codes: Set<String> = [
    "offline", "auth", "permission", "invalid", "not_enabled", "too_soon", "no_company", "not_configured",
    "not_ready", "not_deployed", "send_failed", "failed",
  ]
}

/// The kinds of paper the person chose (`email_alert_scope`).
public enum EmailAlertScope: Sendable, Equatable {
  /// The server can't keep them yet.
  case unsupported
  case kinds([String])
}

extension SupabaseCloudAPI {
  /// `emailAlerts`: nil when the server doesn't have email alerts yet.
  public func emailAlerts(company: String) async throws -> EmailAlertSettings? {
    guard let answer = try await optionalCall("email_alert_settings", ["p_company": .string(company)]) else {
      return nil
    }
    return EmailAlertSettings.read(Self.rows(answer).first)
  }

  /// `setEmailAlerts`: `appUrl` is where the button in the email leads.
  public func setEmailAlerts(
    company: String, enabled: Bool, topics: [String], appUrl: String
  ) async throws -> EmailAlertSettings? {
    guard
      let answer = try await optionalCall(
        "set_email_alerts",
        [
          "p_company": .string(company), "p_enabled": .bool(enabled), "p_topics": .array(topics.map(JSONValue.string)),
          "p_app_url": .string(appUrl),
        ])
    else { return nil }
    return EmailAlertSettings.read(Self.rows(answer).first)
  }

  /// `emailAlertScope`: every kind (`kindsOf(null)`) until some are chosen.
  public func emailAlertScope(company: String) async throws -> EmailAlertScope {
    guard let answer = try await optionalCall("email_alert_scope", ["p_company": .string(company)]) else {
      return .unsupported
    }
    let kinds = (Self.rows(answer).first?["document_kinds"]?.array ?? []).compactMap(\.string)
      .filter { EmailAlertSettings.documentKinds.contains($0) }
    return .kinds(kinds.isEmpty ? EmailAlertSettings.documentKinds : EmailAlertSettings.documentKinds.filter(kinds.contains))
  }

  /// `setEmailAlertScope`: nil for every kind; false when the server can't keep them.
  public func setEmailAlertScope(company: String, kinds: [String]?) async throws -> Bool {
    let answer = try await optionalCall(
      "set_email_alert_scope",
      ["p_company": .string(company), "p_kinds": kinds.map { .array($0.map(JSONValue.string)) } ?? .null])
    // A function that answers nothing (void) still kept them; nil only when it is missing.
    return answer != nil || !isMissing("set_email_alert_scope")
  }

  /// `sendAlertEmail`: the morning email now (the email-alerts function).
  public func sendAlertEmail(company: String, db: DatabaseClient) async throws -> (to: String, count: Int) {
    let body = try JSONValue.object(["action": .string("send"), "companyId": .string(company)]).data()
    let answer: (status: Int, data: Data)
    do {
      answer = try await db.function("email-alerts", body: body)
    } catch {
      let cloud = CloudError.from(error)
      throw AlertEmailError(cloud.code == .offline ? "offline" : cloud.code == .auth ? "auth" : "failed")
    }
    let value = try? JSONValue.parse(answer.data)
    if (200..<300).contains(answer.status), let to = value?["to"]?.string {
      return (to, value?["count"]?.int ?? 0)
    }
    if let code = value?["error"]?.string, AlertEmailError.codes.contains(code) {
      throw AlertEmailError(code, value?["message"]?.string ?? "")
    }
    // Supabase answers for a function that isn't there.
    if answer.status == 404 { throw AlertEmailError("not_deployed") }
    throw AlertEmailError("failed", "HTTP \(answer.status)")
  }

  /// `changeNotifications`: nil when the server doesn't have the feed.
  public func changeNotifications(company: String) async throws -> ChangeNotificationSettings? {
    guard let answer = try await optionalCall("change_notification_settings", ["p_company": .string(company)])
    else { return nil }
    return ChangeNotificationSettings.read(Self.rows(answer).first)
  }

  /// `setChangeNotifications`.
  public func setChangeNotifications(
    company: String, enabled: Bool, immediateKinds: [String], digest: String, appUrl: String
  ) async throws -> ChangeNotificationSettings? {
    guard
      let answer = try await optionalCall(
        "set_change_notifications",
        [
          "p_company": .string(company), "p_enabled": .bool(enabled),
          "p_immediate_kinds": .array(immediateKinds.map(JSONValue.string)), "p_digest": .string(digest),
          "p_app_url": .string(appUrl),
        ])
    else { return nil }
    return ChangeNotificationSettings.read(Self.rows(answer).first)
  }
}
