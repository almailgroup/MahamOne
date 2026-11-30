import Foundation

/// A type's reminder days as typed, before they are read (`TypeRow`).
public struct SwExpiryRow: Sendable, Equatable, Identifiable {
  public var type: String
  /// "90, 60, 30, 7" as typed.
  public var days: String
  public var id: String { type }

  public init(type: String, days: String) {
    self.type = type
    self.days = days
  }
}

/// The expiry reminders' form as it is edited (`ExpiryReminderDraft`).
public struct SwExpiryDraft: Sendable, Equatable {
  /// Reminders by document type.
  public var byType: Bool
  public var rows: [SwExpiryRow]
  /// Remind again after expiry (`repeat`), every `repeatDays`.
  public var remindAgain: Bool
  public var repeatDays: Double
  /// Ask for the new copy after a renewal, within `graceDays`.
  public var newCopy: Bool
  public var graceDays: Double
  /// Show the reminders in Updates.
  public var updates: Bool

  public init(
    byType: Bool = false, rows: [SwExpiryRow] = [], remindAgain: Bool = false,
    repeatDays: Double = SwExpiryReminders.recommendedRepeatDays, newCopy: Bool = false,
    graceDays: Double = SwExpiryReminders.recommendedGraceDays, updates: Bool = false
  ) {
    self.byType = byType
    self.rows = rows
    self.remindAgain = remindAgain
    self.repeatDays = repeatDays
    self.newCopy = newCopy
    self.graceDays = graceDays
    self.updates = updates
  }

  /// The switch of reminders by type: turned on with no types listed, the
  /// owner's recommended lead times are offered.
  public mutating func setByType(_ on: Bool) {
    if on && rows.isEmpty { rows = SwExpiryReminders.recommendedRows() }
    byType = on
  }

  /// The types not listed yet, for "Add type".
  public var freeTypes: [String] {
    let used = Set(rows.map(\.type))
    return SwExpiryReminders.typeChoices.filter { !used.contains($0) }
  }

  /// "Add type": a type listed at the end with 60, 30 and 7 days.
  public mutating func addType(_ type: String) {
    guard !type.isEmpty else { return }
    rows.append(SwExpiryRow(type: type, days: SwExpiryReminders.newTypeDays))
  }
}

/// The port of Compliance settings → expiry reminders (#18,
/// src/features/renewals/expiry-reminders.tsx `expiryDraft`,
/// `expirySettings`, `typeRows`, `rowsToDays`): lead times by document
/// type, reminders again after expiry, the new copy asked for after a
/// renewal, and the reminders in Updates. Each starts off; while off it is
/// left out of People's settings, so nothing differs from before. Saved
/// with the rest of those settings (`PwSettings.savePeopleSettings`).
public enum SwExpiryReminders {
  /// `MAX_REMINDERS`: at most this many reminders a type.
  public static let maxReminders = 5
  /// `MAX_REPEAT_DAYS`.
  public static let maxRepeatDays: Double = 90
  /// `MAX_NEW_COPY_DAYS`.
  public static let maxNewCopyDays: Double = 365
  /// `RECOMMENDED_EXPIRED_REPEAT_DAYS`: once expired, every 7 days.
  public static let recommendedRepeatDays: Double = 7
  /// `RECOMMENDED_NEW_COPY_GRACE_DAYS`: the new copy 14 days after the renewal.
  public static let recommendedGraceDays: Double = 14
  /// What a type added to the list starts with.
  public static let newTypeDays = "60, 30, 7"

  /// `RECOMMENDED_REMINDER_DAYS_BY_TYPE`, in its order: residencies 90, 60,
  /// 30 and 7 days before, passports 180, 90 and 30, vehicles' papers 30, 14 and 7.
  public static let recommended: [(type: String, days: [Double])] = [
    ("residency", [90, 60, 30, 7]), ("passport", [180, 90, 30]), ("vehicle_registration", [30, 14, 7]),
    ("vehicle_insurance", [30, 14, 7]),
  ]

  /// `TYPE_CHOICES`: every type a paper can be but Other, in the web's order.
  public static var typeChoices: [String] { SwDocTypes.order.filter { $0 != "other" } }

  /// The settings this form saves; whatever is off is left out of them.
  public static let keys = ["reminderDaysByType", "expiredRepeatDays", "newCopyGraceDays", "expiryUpdates"]

  // MARK: Reading what is typed

  /// `parseDays`: the whole days in the text (Arabic digits too), cleaned
  /// as `cleanReminderDays` cleans them (none stay none), five at most.
  public static func parseDays(_ text: String) -> [Double] {
    var numbers: [JSONValue] = []
    var digits = ""
    for character in Money.normalizeDigits(text) + " " {
      if character.isASCII, character.isNumber {
        digits.append(character)
      } else if !digits.isEmpty {
        numbers.append(.number(Double(digits) ?? 0))
        digits = ""
      }
    }
    return Array(SwReminders.clean(.array(numbers)).prefix(maxReminders))
  }

  /// `wholeDays(value, max)`: whole days from 1 to `max`, else 0.
  static func wholeDays(_ value: Double?, max: Double) -> Double {
    guard let value, value.isFinite else { return 0 }
    let days = value < 0 ? (-value).rounded(.down) * -1 : value.rounded(.down)
    return days >= 1 && days <= max ? days : 0
  }

  // MARK: The form

  /// `typeRows(settings)`: the rows of reminders by type, from what is
  /// saved. A stored record keeps no order of its keys: they come in the
  /// web's order of types, any this version doesn't know after them.
  public static func typeRows(_ settings: JSONValue?) -> [SwExpiryRow] {
    let saved = settings?["reminderDaysByType"]?.object ?? [:]
    let order = Dictionary(SwDocTypes.order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    let types = saved.keys.sorted { a, b in
      let (ia, ib) = (order[a] ?? Int.max, order[b] ?? Int.max)
      return ia != ib ? ia < ib : a < b
    }
    return types.map { type in
      // `(days ?? []).join(', ')`: a list's items as text, nothing for null.
      let items = saved[type]?.array ?? []
      let days = items.map { $0.isNull ? "" : WebJS.string($0) }.joined(separator: ", ")
      return SwExpiryRow(type: type, days: days)
    }
  }

  /// `rowsToDays(rows)`: the reminders by type the rows say; a row without
  /// days (or without a type, or a type listed twice) is left out.
  public static func rowsToDays(_ rows: [SwExpiryRow]) -> [String: [Double]] {
    var out: [String: [Double]] = [:]
    for row in rows {
      let days = parseDays(row.days)
      if !row.type.isEmpty && !days.isEmpty && out[row.type] == nil { out[row.type] = days }
    }
    return out
  }

  /// The recommended lead times as rows (`recommendedRows`).
  public static func recommendedRows() -> [SwExpiryRow] {
    recommended.map { SwExpiryRow(type: $0.type, days: $0.days.map { WebJS.string(.number($0)) }.joined(separator: ", ")) }
  }

  /// `expiryDraft(settings)`: the form's state for what is saved (People's
  /// settings as `getPeopleSettings` reads them); a setting that is off
  /// shows the recommended days for when it is turned on.
  public static func draft(_ settings: JSONValue?) -> SwExpiryDraft {
    let rows = typeRows(settings)
    let repeatDays = wholeDays(settings?["expiredRepeatDays"]?.double, max: maxRepeatDays)
    let graceDays = wholeDays(settings?["newCopyGraceDays"]?.double, max: maxNewCopyDays)
    return SwExpiryDraft(
      byType: !rows.isEmpty, rows: rows, remindAgain: repeatDays > 0,
      repeatDays: repeatDays > 0 ? repeatDays : recommendedRepeatDays, newCopy: graceDays > 0,
      graceDays: graceDays > 0 ? graceDays : recommendedGraceDays, updates: settings?["expiryUpdates"] == .bool(true))
  }

  /// `expirySettings(draft)`: what the form saves, by `keys`; whatever is
  /// off (or no longer whole days in range) is missing, so it is left out.
  public static func settings(_ draft: SwExpiryDraft) -> [String: JSONValue] {
    var out: [String: JSONValue] = [:]
    if draft.byType {
      out["reminderDaysByType"] = .object(rowsToDays(draft.rows).mapValues { .array($0.map { .number($0) }) })
    }
    let repeatDays = wholeDays(draft.repeatDays, max: maxRepeatDays)
    if draft.remindAgain && repeatDays > 0 { out["expiredRepeatDays"] = .number(repeatDays) }
    let graceDays = wholeDays(draft.graceDays, max: maxNewCopyDays)
    if draft.newCopy && graceDays > 0 { out["newCopyGraceDays"] = .number(graceDays) }
    if draft.updates { out["expiryUpdates"] = true }
    return out
  }

  /// People's settings with the form's over them (`{ ...settings,
  /// ...expirySettings(draft) }`): each of `keys` the form's, or gone.
  public static func applying(_ draft: SwExpiryDraft, to input: JSONValue) -> JSONValue {
    let saved = settings(draft)
    var next = input
    for key in keys { next.set(key, saved[key]) }
    return next
  }
}
