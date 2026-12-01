import Foundation
import Testing

@testable import MahamKit

@Suite("Settings: accounting's read-only lines")
struct AccountingSettingsTests {
  @Test("the current financial year, as the website says it")
  func currentYear() {
    let calendar = AccountingSettings.currentYear("2026-12-01", FiscalYearEnd(month: 12, day: 31))
    #expect(calendar.from == "2026-01-01" && calendar.to == "2026-12-31")
    let april = AccountingSettings.currentYear("2026-12-01", FiscalYearEnd(month: 3, day: 31))
    #expect(april.from == "2026-04-01" && april.to == "2027-03-31")
    let before = AccountingSettings.currentYear("2026-03-31", FiscalYearEnd(month: 3, day: 31))
    #expect(before.from == "2025-04-01" && before.to == "2026-03-31")
    // 29 February ends a year on the 28th when there is none.
    let leap = AccountingSettings.currentYear("2027-03-01", FiscalYearEnd(month: 2, day: 29))
    #expect(leap.from == "2027-03-01" && leap.to == "2028-02-29")
  }

  @Test("each automatic posting with its account, active accounts first")
  func postings() {
    let accounts: [JSONValue] = [
      ["id": "a1", "code": "1100", "name": "Old debtors", "role": "receivable", "archived": true],
      ["id": "a2", "code": "1110", "name": "Trade debtors", "role": "receivable", "archived": false],
      ["id": "a3", "code": "4000", "name": "Sales", "role": "sales", "archived": false],
    ]
    let lines = AccountingSettings.postingAccounts(accounts)
    #expect(lines.count == AccountingSettings.postingRoles.count)
    #expect(lines.first?.label == "Money owed by clients")
    #expect(lines.first?.account?["id"] == "a2")
    #expect(lines.first { $0.label == "Sales (unless a product says otherwise)" }?.account?["id"] == "a3")
    #expect(lines.first { $0.label == "Money owed to vendors" }?.account == nil)
  }
}
