import Foundation
import Testing

@testable import MahamKit

/// Compliance settings → expiry reminders (Write/Suite/SwExpiryReminders)
/// against what the web's form makes of the same settings and typing
/// (src/features/renewals/expiry-reminders.tsx, run on these cases), and the
/// People settings saved from it as `savePeopleSettings` saves them.
@Suite("Expiry reminders, as the web's settings form keeps them")
struct ExpiryRemindersTests {
  private static let base: JSONValue = [
    "id": "c1", "companyId": "c1", "reminderDays": [60, 30, 7], "auditFilingMonths": 3, "pifssDueDay": 15,
    "eosDailyDivisor": 26, "kuwaitizationTarget": .null, "updatedAt": "",
  ]

  private static func with(_ fields: [String: JSONValue]) -> JSONValue {
    var settings = base
    for (key, value) in fields { settings.set(key, value) }
    return settings
  }

  @Test("the form starts from what is saved (`expiryDraft`)")
  func draft() {
    #expect(SwExpiryReminders.draft(Self.base) == SwExpiryDraft())
    let set = SwExpiryReminders.draft(
      Self.with([
        "reminderDaysByType": ["residency": [90, 60, 30, 7], "passport": [180, 90, 30]], "expiredRepeatDays": 10,
        "newCopyGraceDays": 30, "expiryUpdates": true,
      ]))
    #expect(
      set
        == SwExpiryDraft(
          byType: true,
          rows: [
            SwExpiryRow(type: "passport", days: "180, 90, 30"), SwExpiryRow(type: "residency", days: "90, 60, 30, 7"),
          ], remindAgain: true, repeatDays: 10, newCopy: true, graceDays: 30, updates: true))
    // Out of range, or not true: off, with the recommended days ready.
    let outOfRange = SwExpiryReminders.draft(
      Self.with(["expiredRepeatDays": 91, "newCopyGraceDays": 0.5, "expiryUpdates": "yes"]))
    #expect(outOfRange == SwExpiryDraft())
    let fraction = SwExpiryReminders.draft(Self.with(["expiredRepeatDays": 7.9, "newCopyGraceDays": 365]))
    #expect(fraction == SwExpiryDraft(remindAgain: true, repeatDays: 7, newCopy: true, graceDays: 365))
    // A type's empty list is still a row (`typeRows`).
    #expect(
      SwExpiryReminders.typeRows(["reminderDaysByType": ["passport": [180, 90], "residency": []]])
        == [SwExpiryRow(type: "passport", days: "180, 90"), SwExpiryRow(type: "residency", days: "")])
  }

  @Test("reads the days typed for each type (`rowsToDays`)")
  func rows() {
    let rows = SwExpiryReminders.rowsToDays([
      SwExpiryRow(type: "passport", days: "180, 90; 30 30"), SwExpiryRow(type: "residency", days: "٩٠، ٦٠ ، 7"),
      SwExpiryRow(type: "work_permit", days: ""), SwExpiryRow(type: "", days: "10"),
      SwExpiryRow(type: "civil_id", days: "0, -5, 1, 2, 3, 4, 5, 6"), SwExpiryRow(type: "passport", days: "1"),
      SwExpiryRow(type: "lease", days: "007 1e3"),
    ])
    #expect(
      rows == [
        "passport": [180, 90, 30], "residency": [90, 60, 7], "civil_id": [6, 5, 4, 3, 2], "lease": [7, 3, 1],
      ])
  }

  @Test("saves only what is on (`expirySettings`)")
  func settings() {
    let off = SwExpiryDraft(byType: false, rows: [SwExpiryRow(type: "passport", days: "1")])
    #expect(SwExpiryReminders.settings(off) == [:])
    let on = SwExpiryDraft(
      byType: true, rows: [SwExpiryRow(type: "passport", days: "30, 7")], remindAgain: true, repeatDays: 12.7,
      newCopy: true, graceDays: 400, updates: true)
    #expect(
      SwExpiryReminders.settings(on) == [
        "reminderDaysByType": ["passport": [30, 7]], "expiredRepeatDays": 12, "expiryUpdates": true,
      ])
    let empty = SwExpiryDraft(
      byType: true, rows: [SwExpiryRow(type: "passport", days: "x")], remindAgain: true, repeatDays: 0, newCopy: true,
      graceDays: 365)
    #expect(SwExpiryReminders.settings(empty) == ["reminderDaysByType": [:], "newCopyGraceDays": 365])
  }

  @Test("by type starts with the recommended lead times; Add type offers the rest")
  func editing() {
    var draft = SwExpiryDraft()
    draft.setByType(true)
    #expect(draft.rows.map(\.type) == ["residency", "passport", "vehicle_registration", "vehicle_insurance"])
    #expect(draft.rows.first?.days == "90, 60, 30, 7")
    #expect(!draft.freeTypes.contains("passport") && !draft.freeTypes.contains("other"))
    #expect(draft.freeTypes.first == "commercial_licence")
    draft.addType("work_permit")
    #expect(draft.rows.last == SwExpiryRow(type: "work_permit", days: "60, 30, 7"))
    // Off and on again keeps the rows as they were.
    draft.rows.removeFirst()
    draft.setByType(false)
    draft.setByType(true)
    #expect(draft.rows.count == 4 && draft.byType)
  }

  /// `savePeopleSettings({ ...settings, reminderDays, ...expirySettings(draft) })`, saved three times on the web.
  @Test("People's settings saved as the web saves them")
  func saved() throws {
    var tables: [String: [String: JSONValue]] = [
      "peopleSettings": ["c1": Self.with(["updatedAt": "x", "newCopySince": "2026-01-01"])]
    ]
    let now = try #require(ISO8601DateFormatter().date(from: "2026-11-30T08:00:00Z"))
    func save(_ change: (inout SwExpiryDraft) -> Void) throws -> JSONValue {
      let stored = tables["peopleSettings"]?["c1"] ?? .null
      var draft = SwExpiryReminders.draft(stored)
      change(&draft)
      let snapshot = tables
      let ctx = WriteContext(
        companyId: "c1", userId: "u1", role: .owner, now: now, today: "2026-11-30", records: { snapshot[$0] ?? [:] })
      var input = stored
      input.set("reminderDays", [60, 30, 7])
      let saved = try PwSettings.savePeopleSettings(ctx, SwExpiryReminders.applying(draft, to: input))
      tables["peopleSettings"]?["c1"] = saved
      return saved
    }
    let common: [String: JSONValue] = [
      "id": "c1", "companyId": "c1", "kuwaitizationTarget": .null, "eosDailyDivisor": 26, "reminderDays": [60, 30, 7],
      "auditFilingMonths": 3, "pifssDueDay": 15, "updatedAt": "2026-11-30T08:00:00.000Z",
    ]
    func expected(_ fields: [String: JSONValue]) -> JSONValue {
      .object(common.merging(fields) { _, new in new })
    }
    let on = try save { draft in
      draft.byType = true
      draft.rows = [SwExpiryRow(type: "passport", days: "180, 90, 30"), SwExpiryRow(type: "work_permit", days: "")]
      draft.remindAgain = true
      draft.repeatDays = 10
      draft.newCopy = true
      draft.graceDays = 21
      draft.updates = true
    }
    let turnedOn: [String: JSONValue] = [
      "reminderDaysByType": ["passport": [180, 90, 30]], "expiredRepeatDays": 10, "newCopyGraceDays": 21,
      "newCopySince": "2026-11-30", "expiryUpdates": true,
    ]
    #expect(on == expected(turnedOn), "\(WriteParity.difference(on, expected(turnedOn)))")
    let again = try save { $0.graceDays = 30 }
    let changed = turnedOn.merging(["newCopyGraceDays": 30]) { _, new in new }
    #expect(again == expected(changed), "\(WriteParity.difference(again, expected(changed)))")
    let off = try save { draft in
      draft.byType = false
      draft.remindAgain = false
      draft.newCopy = false
      draft.updates = false
    }
    #expect(off == expected([:]), "\(WriteParity.difference(off, expected([:])))")
  }
}
