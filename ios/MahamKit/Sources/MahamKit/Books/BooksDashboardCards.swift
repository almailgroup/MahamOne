import Foundation

// The Books dashboard's "Payroll" and "Deadlines and renewals" cards
// (`PayrollCard` and `ComplianceCard` in src/apps/books/pages/dashboard.tsx):
// who gets them, and what they say. Payroll is people data: its card is only
// for someone who may open Maham People (`useAppAccess().people !== 'none'`,
// with the owner's limits), never for staff or viewers. The deadlines card is
// everyone's, but an employee's papers and confidential ones are people data
// too: someone whose role doesn't see people never gets them (their copy of
// the company holds none, as on the web; this keeps it so whatever is there),
// nor does a member the owner closed Maham People to (their copy holds them:
// the app is the only lock, as Home's Needs attention already is).

public enum BooksDashboardCards {
  /// Days ahead the deadlines card looks (`COMPLIANCE_DAYS`).
  public static let complianceDays = 30
  /// Deadlines and papers the card lists at most.
  public static let complianceRows = 5

  /// A pay run, with what the payroll card reads of it.
  public struct PayRun: Hashable, Sendable {
    public var id: String
    /// `yyyy-MM`.
    public var period: String
    /// "draft", "approved" or "paid".
    public var status: String
    /// `yyyy-MM-dd`.
    public var payDate: String

    public init(id: String, period: String, status: String, payDate: String) {
      self.id = id
      self.period = period
      self.status = status
      self.payDate = payDate
    }
  }

  /// What the payroll card says.
  public enum PayrollState: Hashable, Sendable {
    /// The earliest month not paid yet: its run, a draft ("Draft, not
    /// approved") or approved ("Approved, not paid"); late once its pay date
    /// has passed.
    case unpaid(PayRun, late: Bool)
    /// This month has no pay run yet: "Not prepared yet · pay day …".
    case notPrepared(month: String, payDay: String)
    /// "{month} is paid."
    case paid(month: String)
  }

  /// Whether the payroll card shows: for someone who may open Maham People
  /// (`peopleOpens`: the role and the owner's limits) and whose role sees
  /// payroll, in a company with current employees. Staff and viewers never.
  public static func showsPayroll(role: MemberRole?, peopleOpens: Bool, currentEmployees: Int) -> Bool {
    peopleOpens && Roles.canSeePeople(role) && currentEmployees > 0
  }

  /// `PayrollCard`'s body on `today`: the earliest run not paid, else this
  /// month's pay day while it has no run, else that it is paid.
  public static func payrollState(_ runs: [PayRun], today: String, payDay: Double) -> PayrollState {
    let month = periodOf(today)
    // The earliest month first; runs of the same month keep their order.
    let unpaid = runs.enumerated()
      .filter { $0.element.status != "paid" }
      .min { a, b in a.element.period != b.element.period ? a.element.period < b.element.period : a.offset < b.offset }?
      .element
    if let unpaid { return .unpaid(unpaid, late: unpaid.payDate < today) }
    if !runs.contains(where: { $0.period == month }) {
      return .notPrepared(month: month, payDay: payDateFor(month, payDay: payDay))
    }
    return .paid(month: month)
  }

  /// `periodOf(date)`: "2026-11" of "2026-11-30".
  public static func periodOf(_ date: String) -> String {
    String(date.prefix(7))
  }

  /// `payDateFor(period, payDay)`: the pay day in the month, rounded, at
  /// least the 1st and at most the month's last day.
  public static func payDateFor(_ period: String, payDay: Double) -> String {
    // `Math.round(payDay) || 1`.
    var wanted = payDay.isNaN ? 1 : (payDay + 0.5).rounded(.down)
    if wanted == 0 { wanted = 1 }
    let day = Int(min(max(1, wanted), Double(daysIn(period))))
    return period + "-" + (day < 10 ? "0\(day)" : "\(day)")
  }

  /// Days in a month (`yyyy-MM`); 31 for what isn't one.
  static func daysIn(_ period: String) -> Int {
    let parts = period.split(separator: "-")
    guard parts.count == 2, let year = Int(parts[0]), let month = Int(parts[1]), (1...12).contains(month) else {
      return 31
    }
    switch month {
    case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
    case 4, 6, 9, 11: return 30
    default: return 31
    }
  }

  /// Whether a paper of the register is shown (the deadlines card, the
  /// compliance calendar and the register): an employee's paper or a
  /// confidential one only for someone who may open Maham People
  /// (`peopleOpens`: the owner's limits, once they are known) and whose role
  /// sees people. Never for staff or viewers, nor for a member the owner
  /// closed People to.
  public static func showsRegisterPaper(
    role: MemberRole?, peopleOpens: Bool, employeeOwned: Bool, confidential: Bool
  ) -> Bool {
    (peopleOpens && Roles.canSeePeople(role)) || (!employeeOwned && !confidential)
  }
}
