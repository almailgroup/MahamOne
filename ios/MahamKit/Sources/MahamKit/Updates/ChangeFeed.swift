import Foundation

// Updates (src/pages/notifications.tsx): the changes of the team from the
// cloud's change feed (20261123000000_change_feed.sql), for the owner and the
// members the owner allowed to approve. The types of src/cloud/api.ts, the
// calls of src/cloud/supabase-api.ts and the kinds of src/cloud/change-feed.ts
// and src/alerts/changes.ts.
//
// The web names its type `ChangeEvent`; here it is `ChangeFeedEvent`, as
// MahamKit already has a `ChangeEvent` (One/OneModels.swift, a shorter
// reading of the same feed for the older Business screens).

/// A change of the team's, from the change feed (`ChangeEvent` of
/// src/cloud/api.ts): who made it, what kind of record and what happened.
/// Folds of ordinary changes of one sync have a count above 1.
public struct ChangeFeedEvent: Sendable, Identifiable, Hashable {
  public var id: Int64
  /// When, as the server wrote it ("2026-10-06T07:00:00.123456+00:00").
  public var at: String
  /// The account that made it; nil for the server's own changes.
  public var actor: String?
  public var actorName: String
  /// For team changes: the member it was about.
  public var subjectName: String
  /// document, payment, cheque, approval, settings, member, people… (`ChangeFeed.kinds`).
  public var kind: String
  /// insert, update, delete, or mixed for a fold.
  public var op: String
  public var tbl: String
  public var recordId: String
  public var count: Int
  public var important: Bool
  /// About payroll or people data: no names or amounts in it (`private` on the web).
  public var isPrivate: Bool
  public var summary: [String: JSONValue]
  public var unread: Bool

  public init(
    id: Int64, at: String, actor: String? = nil, actorName: String = "", subjectName: String = "",
    kind: String, op: String = "update", tbl: String, recordId: String = "", count: Int = 1,
    important: Bool = false, isPrivate: Bool = false, summary: [String: JSONValue] = [:], unread: Bool = false
  ) {
    self.id = id
    self.at = at
    self.actor = actor
    self.actorName = actorName
    self.subjectName = subjectName
    self.kind = kind
    self.op = op
    self.tbl = tbl
    self.recordId = recordId
    self.count = count
    self.important = important
    self.isPrivate = isPrivate
    self.summary = summary
    self.unread = unread
  }

  /// `changeEvent(row)`: a row of notification_feed, read the way the web
  /// reads it (bigints that come as text, a count of at least 1, a summary
  /// that is always an object).
  public static func read(_ row: JSONValue) -> ChangeFeedEvent {
    /// `String(row.x ?? '')`.
    func text(_ value: JSONValue?) -> String {
      guard let value = WebJS.present(value) else { return "" }
      return WebJS.string(value)
    }
    let actor = WebJS.present(row["actor"]).map { WebJS.string($0) }
    // `Math.max(1, Number(row.count) || 1)`.
    let number = WebJS.toNumber(row["count"])
    let count = number.isNaN || number == 0 ? 1 : max(1, number)
    return ChangeFeedEvent(
      id: SupabaseCloudAPI.int64(row["id"]) ?? whole(WebJS.toNumber(row["id"])),
      at: text(row["at"]), actor: actor, actorName: text(row["actor_name"]), subjectName: text(row["subject_name"]),
      kind: text(row["kind"]), op: text(row["op"]), tbl: text(row["tbl"]), recordId: text(row["record_id"]),
      count: Int(clamping: whole(count)), important: WebJS.truthy(row["important"]),
      isPrivate: WebJS.truthy(row["private"]), summary: row["summary"]?.object ?? [:],
      unread: WebJS.truthy(row["unread"]))
  }

  /// A number as a whole Int64 (0 for NaN; bigints never have a fraction).
  static func whole(_ value: Double) -> Int64 {
    guard value.isFinite else { return value.isNaN ? 0 : (value > 0 ? .max : .min) }
    if value >= 9.2e18 { return .max }
    if value <= -9.2e18 { return .min }
    return Int64(value.rounded(.towardZero))
  }
}

/// Whether the person gets the changes of the team, and what is unread
/// (`ChangeFeedStatus`, from notification_status).
public struct ChangeFeedStatus: Sendable, Hashable {
  public var enabled: Bool
  /// Unread changes, counted up to 100.
  public var unread: Int
  /// The newest change the person may see; 0 when there is none.
  public var latest: Int64

  public init(enabled: Bool, unread: Int, latest: Int64) {
    self.enabled = enabled
    self.unread = unread
    self.latest = latest
  }

  /// The first row of notification_status, as `changeFeedStatus` reads it.
  static func read(_ row: JSONValue?) -> ChangeFeedStatus {
    // `Number(row?.unread ?? 0) || 0`.
    func number(_ value: JSONValue?) -> Int64 {
      let found = WebJS.toNumber(WebJS.present(value) ?? .number(0))
      return found.isNaN ? 0 : ChangeFeedEvent.whole(found)
    }
    return ChangeFeedStatus(
      enabled: WebJS.truthy(row?["enabled"]), unread: Int(clamping: number(row?["unread"])),
      latest: number(row?["latest"]))
  }
}

extension SupabaseCloudAPI {
  /// `changeFeedStatus(companyId)`: whether the signed-in person gets the
  /// changes of the team (the owner or an approver who turned them on) and
  /// how many are unread. Nil when the server doesn't have the change feed yet.
  public func changeFeedStatus(company: String) async throws -> ChangeFeedStatus? {
    guard let answer = try await optionalCall("notification_status", ["p_company": .string(company)]) else {
      return nil
    }
    return ChangeFeedStatus.read(Self.rows(answer).first)
  }

  /// `changeFeed(companyId, { after, before, limit })`: the changes of the
  /// team, newest first, after or before a change (owner and approvers
  /// only). Nil when the server doesn't have the feed yet.
  public func changeFeed(
    company: String, after: Int64? = nil, before: Int64? = nil, limit: Int = ChangeFeed.pageSize
  ) async throws -> [ChangeFeedEvent]? {
    guard
      let answer = try await optionalCall(
        "notification_feed",
        [
          "p_company": .string(company), "p_after": .number(Double(after ?? 0)),
          "p_before": before.map { .number(Double($0)) } ?? .null, "p_limit": .number(Double(limit)),
        ])
    else { return nil }
    return Self.rows(answer).map(ChangeFeedEvent.read)
  }

  /// `markChangesRead(companyId, upto)`: marks the changes up to `upto` as read.
  public func markChangesRead(company: String, upto: Int64) async throws {
    _ = try await call("mark_notifications_read", ["p_company": .string(company), "p_upto": .number(Double(upto))])
  }
}

/// The kinds of change and who gets the feed.
public enum ChangeFeed {
  /// Changes asked for at a time (`PAGE` of the Updates page).
  public static let pageSize = 50

  /// `CHANGE_KINDS` (src/cloud/change-feed.ts): the kinds of change; team changes are "member".
  public static let kinds = [
    "document", "payment", "cheque", "approval", "settings", "member", "people", "compliance", "contact", "item",
    "expense", "accounting", "file",
  ]

  /// `CHANGE_KIND_LABELS` (src/alerts/changes.ts): the kinds in words
  /// (English keys), for the filters, in the web's order. It also has
  /// "document_expiry", the morning's expiry reminders.
  public static let kindLabels: [(kind: String, label: String)] = [
    ("document", "Invoices and documents"),
    ("payment", "Payments"),
    ("cheque", "Cheques"),
    ("approval", "Approval requests"),
    ("settings", "Company settings"),
    ("member", "Team"),
    ("people", "Payroll and people"),
    ("compliance", "Compliance"),
    ("contact", "Customers and vendors"),
    ("item", "Items and stock"),
    ("expense", "Expenses"),
    ("accounting", "Accounting"),
    ("file", "Files"),
    ("document_expiry", "Expiry reminders"),
  ]

  static let kindLabelTable: [String: String] = Dictionary(
    kindLabels.map { ($0.kind, $0.label) }, uniquingKeysWith: { first, _ in first })

  /// The kinds the filter offers (`kinds` of the Updates page): each kind
  /// among the changes loaded once, in JavaScript's default sort order.
  public static func filterKinds(_ events: [ChangeFeedEvent]) -> [String] {
    Set(events.map(\.kind)).sorted(by: WebJS.less)
  }

  /// `useChangeFeedAccess(companyId)`: the person signed in gets the changes
  /// of a company only when it is kept in the cloud with their account
  /// (`link`), its server has the change feed, and they are its owner or a
  /// member the owner allowed to approve.
  public static func hasAccess(link: SyncState?, userId: String?) -> Bool {
    guard let link, let userId, !userId.isEmpty, !link.companyId.isEmpty else { return false }
    return link.status != .removed && link.userId == userId && link.has("change_feed")
      && Roles.getsChangeFeed(link.role, link.approver)
  }

  /// Why there is no feed, as the Updates page says it when `hasAccess` is
  /// false (an English key): nil link means a company not kept in the cloud.
  public static func noAccessReason(link: SyncState?) -> String {
    guard let link else { return "Updates are for companies kept in the cloud, where a team works together." }
    if !link.has("change_feed") {
      return "The cloud needs the latest database script first. Ask the owner of the company to run it."
    }
    if !Roles.getsChangeFeed(link.role, link.approver) {
      return "Only the owner and the members the owner allowed to approve see the changes of the team."
    }
    return "Sign in to see the changes of the team."
  }
}

/// `changeKindLabel(kind)`: a kind in words (an English key, translate it
/// with `t`), also one a newer version records.
public func changeKindLabel(_ kind: String) -> String {
  ChangeFeed.kindLabelTable[kind] ?? "Other changes"
}
