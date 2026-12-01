import Foundation
import Testing

@testable import MahamKit

/// The Books dashboard's Payroll and "Deadlines and renewals" cards
/// (`PayrollCard`, `ComplianceCard` and their gates in
/// src/apps/books/pages/dashboard.tsx; `payDateFor` of src/lib/hr/payroll.ts).
/// Made-up pay runs only.
@Suite("Books dashboard: payroll and deadlines")
struct BooksDashboardCardsTests {
  typealias Cards = BooksDashboardCards

  func run(_ id: String, _ period: String, _ status: String, pay: String? = nil) -> Cards.PayRun {
    Cards.PayRun(id: id, period: period, status: status, payDate: pay ?? "\(period)-28")
  }

  @Test func payrollIsNeverForStaffOrViewers() {
    for role: MemberRole? in [.staff, .viewer] {
      #expect(!Cards.showsPayroll(role: role, peopleOpens: true, currentEmployees: 12))
      #expect(!Cards.showsPayroll(role: role, peopleOpens: false, currentEmployees: 12))
      for opens in [true, false] {
        #expect(!Cards.showsRegisterPaper(role: role, peopleOpens: opens, employeeOwned: true, confidential: false))
        #expect(!Cards.showsRegisterPaper(role: role, peopleOpens: opens, employeeOwned: false, confidential: true))
        #expect(Cards.showsRegisterPaper(role: role, peopleOpens: opens, employeeOwned: false, confidential: false))
      }
    }
    for role: MemberRole? in [nil, .owner, .admin, .accountant] {
      #expect(Cards.showsPayroll(role: role, peopleOpens: true, currentEmployees: 3))
      // The owner turned People off for them, or nobody is employed now.
      #expect(!Cards.showsPayroll(role: role, peopleOpens: false, currentEmployees: 3))
      #expect(!Cards.showsPayroll(role: role, peopleOpens: true, currentEmployees: 0))
      #expect(Cards.showsRegisterPaper(role: role, peopleOpens: true, employeeOwned: true, confidential: true))
    }
  }

  /// A member the owner closed Maham People to (or whose limits aren't known
  /// yet) gets the company's own papers, never an employee's or a
  /// confidential one, though their role would see them.
  @Test func employeesAndConfidentialPapersNeedPeopleOpen() {
    for role: MemberRole? in [.admin, .accountant] {
      #expect(!Cards.showsRegisterPaper(role: role, peopleOpens: false, employeeOwned: true, confidential: false))
      #expect(!Cards.showsRegisterPaper(role: role, peopleOpens: false, employeeOwned: false, confidential: true))
      #expect(!Cards.showsRegisterPaper(role: role, peopleOpens: false, employeeOwned: true, confidential: true))
      #expect(Cards.showsRegisterPaper(role: role, peopleOpens: false, employeeOwned: false, confidential: false))
      #expect(Cards.showsRegisterPaper(role: role, peopleOpens: true, employeeOwned: true, confidential: false))
      #expect(Cards.showsRegisterPaper(role: role, peopleOpens: true, employeeOwned: false, confidential: true))
    }
  }

  @Test func theEarliestRunNotPaidFirst() {
    let runs = [
      run("r-nov", "2026-11", "draft", pay: "2026-11-30"),
      run("r-oct", "2026-10", "approved", pay: "2026-10-31"),
      run("r-sep", "2026-09", "paid"),
    ]
    #expect(
      Cards.payrollState(runs, today: "2026-11-30", payDay: 31)
        == .unpaid(run("r-oct", "2026-10", "approved", pay: "2026-10-31"), late: true))
    #expect(
      Cards.payrollState(Array(runs.prefix(1)), today: "2026-11-30", payDay: 31)
        == .unpaid(run("r-nov", "2026-11", "draft", pay: "2026-11-30"), late: false))
    // Two runs of one month: the first of them.
    let twins = [run("a", "2026-10", "draft"), run("b", "2026-10", "approved")]
    #expect(Cards.payrollState(twins, today: "2026-11-02", payDay: 25) == .unpaid(twins[0], late: true))
  }

  @Test func thisMonthNotPreparedOrPaid() {
    let paid = [run("r-oct", "2026-10", "paid"), run("r-sep", "2026-09", "paid")]
    #expect(
      Cards.payrollState(paid, today: "2026-11-12", payDay: 25)
        == .notPrepared(month: "2026-11", payDay: "2026-11-25"))
    #expect(
      Cards.payrollState([], today: "2026-02-03", payDay: 31) == .notPrepared(month: "2026-02", payDay: "2026-02-28"))
    #expect(
      Cards.payrollState(paid + [run("r-nov", "2026-11", "paid")], today: "2026-11-12", payDay: 25)
        == .paid(month: "2026-11"))
  }

  @Test func payDateForAsTheWeb() {
    #expect(Cards.payDateFor("2026-11", payDay: 31) == "2026-11-30")
    #expect(Cards.payDateFor("2028-02", payDay: 30) == "2028-02-29")
    #expect(Cards.payDateFor("2026-02", payDay: 29) == "2026-02-28")
    #expect(Cards.payDateFor("2026-05", payDay: 4.5) == "2026-05-05")
    #expect(Cards.payDateFor("2026-05", payDay: 0) == "2026-05-01")
    #expect(Cards.payDateFor("2026-05", payDay: -3) == "2026-05-01")
    #expect(Cards.payDateFor("2026-05", payDay: .nan) == "2026-05-01")
    #expect(Cards.periodOf("2026-11-30") == "2026-11")
  }
}
