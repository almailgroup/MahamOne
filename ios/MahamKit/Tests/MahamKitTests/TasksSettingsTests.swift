import Foundation
import Testing

@testable import MahamKit

/// The holidays of Settings (holiday-actions.ts, holiday-settings.tsx).
@Suite struct TasksSettingsTests {
  @Test func daysOfAHoliday() {
    #expect(TasksHolidays.days(from: "2026-03-19", to: "2026-03-21") == ["2026-03-19", "2026-03-20", "2026-03-21"])
    #expect(TasksHolidays.days(from: "2026-12-30", to: "2027-01-02").count == 4)
  }

  @Test func whatCantBeSaved() {
    #expect(TasksHolidays.problem(name: " ", from: "2026-03-19", to: "2026-03-19") == "holiday.nameRequired")
    #expect(TasksHolidays.problem(name: "Eid", from: "2026-03-21", to: "2026-03-19") == "holiday.endBeforeStart")
    #expect(TasksHolidays.problem(name: "Eid", from: "2026-03-01", to: "2026-03-15") == "holiday.tooLong")
    #expect(TasksHolidays.problem(name: "Eid", from: "2026-03-01", to: "2026-03-14") == nil)
    #expect(TasksHolidays.problem(name: "Eid", from: "2026-3-1", to: "2026-03-14") == "holiday.badDate")
  }

  @Test func runsOfTheSameName() {
    let holidays = [
      TasksHoliday(day: "2026-03-20", name: "Eid"), TasksHoliday(day: "2026-03-19", name: "Eid"),
      TasksHoliday(day: "2026-03-21", name: "Eid"), TasksHoliday(day: "2026-02-25", name: "National Day"),
      TasksHoliday(day: "2026-02-26", name: "Liberation Day"), TasksHoliday(day: "2026-01-01", name: "New Year"),
    ]
    let runs = TasksHolidays.upcomingRuns(holidays, today: "2026-02-26")
    #expect(runs.map(\.name) == ["Liberation Day", "Eid"])
    #expect(runs.last?.days == 3 && runs.last?.from == "2026-03-19" && runs.last?.to == "2026-03-21")
  }

  @Test func theFixedDaysYear() {
    #expect(TasksHolidays.fixedYear(today: "2026-02-26") == 2026)
    #expect(TasksHolidays.fixedYear(today: "2026-02-27") == 2027)
  }

  @Test func labelNames() throws {
    #expect(throws: TasksActionError("label.nameRequired")) { try TasksRepository.labelName("  ") }
    #expect(throws: TasksActionError("label.nameTooLong")) { try TasksRepository.labelName(String(repeating: "a", count: 31)) }
    #expect(try TasksRepository.labelName(" Bank ") == "Bank")
  }
}

/// Reminder settings (profile-actions.ts).
@Suite struct TasksReminderPrefsTests {
  @Test func whatsAppNumbersAreInternational() {
    #expect(TasksReminderPrefs.isWhatsAppNumber("+96550000000"))
    #expect(!TasksReminderPrefs.isWhatsAppNumber("96550000000"))
    #expect(!TasksReminderPrefs.isWhatsAppNumber("+0655000000"))
    #expect(!TasksReminderPrefs.isWhatsAppNumber("+12345"))
    // Arabic-Indic digits are refused, as the website's `\d` in JavaScript does.
    #expect(!TasksReminderPrefs.isWhatsAppNumber("+٩٦٥٥٠٠٠٠٠٠٠"))
  }

  @Test func leadHoursAndCodes() {
    #expect(TasksReminderPrefs.lead(0) == 1 && TasksReminderPrefs.lead(500) == 168 && TasksReminderPrefs.lead(24) == 24)
    let code = TasksReminderPrefs.linkCode()
    #expect(code.count == 8 && !code.contains("O") && !code.contains("0") && !code.contains("I") && !code.contains("1"))
  }

  /// `newMemberSchema`: every field's problem at once, as the invite dialog shows them.
  @Test func newMemberProblemsTogether() {
    #expect(TasksNewMember.problems(fullName: " ", email: "nope") == [
      "fullName": "validation.enterTheirName", "email": "validation.emailInvalid",
    ])
    #expect(TasksNewMember.problems(fullName: "Sara Ahmed", email: "") == ["email": "validation.emailRequired"])
    #expect(TasksNewMember.problems(fullName: "Sara Ahmed", email: " Sara@Example.test ").isEmpty)
  }

  /// A teammate's join date is read with the team.
  @Test func profileReadsItsJoinDate() throws {
    let json = #"{"id":"a","email":"a@example.test","full_name":null,"avatar_url":null,"role":"member","job_title":null,"created_at":"2026-12-01T08:00:00Z"}"#
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let profile = try decoder.decode(TasksProfile.self, from: Data(json.utf8))
    #expect(profile.createdAt != nil)
    let older = #"{"id":"b","email":"b@example.test","role":"admin"}"#
    #expect(try decoder.decode(TasksProfile.self, from: Data(older.utf8)).createdAt == nil)
  }
}
