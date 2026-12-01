import Foundation
import Testing

@testable import MahamKit

/// What the People forms show while they are filled in (MahamKit/Write/People/PwForms.swift),
/// against the web's own answers for invented records (src/lib/hr/leave.ts `leaveWarnings`,
/// src/lib/hr/employees.ts, src/db/leave-openings.ts `planLeaveSheet`), worked out with the
/// web's modules for these same records.
struct PwFormsTests {
  // MARK: Leave

  static let company: JSONValue = ["id": "c1", "holidays": []]
  static let employee: JSONValue = [
    "id": "e1", "companyId": "c1", "hireDate": "2026-06-01", "category": "expat", "leaveOpening": .null,
    "annualLeaveDays": .null, "annualLeaveDaysFrom": .null,
  ]
  static let records: [JSONValue] = [
    [
      "id": "l1", "employeeId": "e1", "type": "annual", "kind": "leave", "start": "2026-11-10", "end": "2026-11-11",
      "days": 2, "status": "approved",
    ],
    [
      "id": "l2", "employeeId": "e1", "type": "hajj", "kind": "leave", "start": "2026-05-20", "end": "2026-05-30",
      "days": 11, "status": "approved",
    ],
    [
      "id": "l3", "employeeId": "e1", "type": "bereavement", "kind": "leave", "reasonId": "r-max",
      "start": "2026-03-01", "end": "2026-03-04", "days": 4, "status": "approved",
    ],
    [
      "id": "l4", "employeeId": "e1", "type": "bereavement", "kind": "adjustment", "reasonId": "r-bal",
      "start": "2026-02-01", "end": "2026-02-01", "days": 2, "status": "approved",
    ],
    [
      "id": "l5", "employeeId": "e1", "type": "bereavement", "kind": "leave", "reasonId": "r-max",
      "start": "2025-12-28", "end": "2026-01-06", "days": 6, "status": "approved",
    ],
  ]
  static let settings: JSONValue = [
    "leaveReasonsOn": true,
    "leaveReasons": [
      ["id": "r-max", "name": "Family", "base": "bereavement", "pay": "full", "maxDaysPerYear": 6],
      ["id": "r-bal", "name": "Comp", "base": "bereavement", "pay": "balance"],
      ["id": "r-old", "name": "Gone", "base": "unpaid", "pay": "unpaid", "archived": true],
    ],
  ]

  static func check(_ type: String, _ start: String, _ end: String, reason: String? = nil) -> PwLeaveCheck.Preview {
    PwLeaveCheck.preview(
      company: company, settings: settings, employee: employee, records: records, type: type, reasonId: reason,
      start: start, end: end)
  }

  @Test func annualLeaveOverTheBalanceBeforeNineMonthsAndOverlapping() {
    let p = Self.check("annual", "2026-11-01", "2026-11-19")
    #expect(p.days == 15 && p.counting == "working" && p.balance == 12.5)
    #expect(p.warnings == [.overBalance(balance: 12.5), .notEligible(date: "2027-03-01"), .overlap])
  }

  @Test func hajjOverItsLimitAndASecondTime() {
    let p = Self.check("hajj", "2026-11-01", "2026-11-25")
    #expect(p.days == 25 && p.counting == "calendar")
    #expect(p.warnings == [.overLimit(limit: 21), .hajjTaken, .overlap])
  }

  @Test func aReasonsDaysAYearAndItsOwnBalance() {
    let max = Self.check("annual", "2026-11-01", "2026-11-03", reason: "r-max")
    #expect(max.type == "bereavement" && max.days == 3)
    #expect(max.warnings == [.overYearMax(limit: 6, taken: 7)])
    #expect(max.reasonTaken == 7 && max.reasonMax == 6 && max.reasonPay == "Full pay")
    let own = Self.check("annual", "2026-11-01", "2026-11-03", reason: "r-bal")
    #expect(own.warnings == [.overReasonBalance(balance: 2)])
    #expect(own.reasonLeft == 2 && own.reasonPay == "Full pay, from days added by hand")
    // Leave crossing 31 December: each year's days counted with the company's days off.
    let crossing = Self.check("annual", "2026-12-29", "2027-01-04", reason: "r-max")
    #expect(crossing.days == 5 && crossing.balance == 13)
    #expect(crossing.warnings == [.overYearMax(limit: 6, taken: 7)])
  }

  @Test func aReasonNotOfferedCountsAsAnnualLeave() {
    // Archived, or with the reasons switched off: the type chosen, else annual leave.
    let archived = Self.check("reason:r-old", "2026-11-01", "2026-11-03", reason: "r-old")
    #expect(archived.type == "annual" && archived.reasonId == nil)
    let off = PwLeaveCheck.preview(
      company: Self.company, settings: ["leaveReasonsOn": false], employee: Self.employee, records: Self.records,
      type: "sick", reasonId: "r-max", start: "2026-11-01", end: "2026-11-03")
    #expect(off.type == "sick" && off.reasonId == nil && off.warnings.isEmpty)
  }

  // MARK: The employee form

  @Test func categoryFromTheNationality() {
    #expect(["KW", "sa", "IN", ""].map(PwEmployees.categoryForNationality) == ["kuwaiti", "gcc", "expat", "expat"])
    #expect(PwEmployees.category(choosing: "KW", current: "domestic") == "domestic")
    #expect(PwEmployees.category(choosing: "BH", current: "expat") == "gcc")
    // The import reads it the same way.
    #expect(ImportWrites.categoryForNationality("OM") == "gcc")
  }

  @Test func probationLimitIsTheHundredthWorkingDay() {
    #expect(PwEmployees.probationLimit("2026-11-01") == "2027-03-25")
    #expect(PwEmployees.probationLimit("2026-03-01") == "2026-07-23")
    #expect(PwEmployees.probationLimit("2026-06-05") == "2026-10-26")
  }

  @Test func payFiguresAndAllowanceNames() {
    let e: JSONValue = [
      "basicSalary": 450.5,
      "allowances": [
        ["id": "a", "name": "H", "amount": 60.25, "countsForEos": true],
        ["id": "b", "name": "T", "amount": 15, "countsForEos": false],
      ],
    ]
    let pay = PwEmployees.payFigures(e, currency: "KWD")
    #expect(pay.monthly == 525.75 && pay.eosWage == 510.75)
    let named = PwEmployees.namingAllowance(["name": "", "nameAr": ""], english: "Housing allowance")
    #expect(named["nameAr"]?.string == "بدل سكن")
    let kept = PwEmployees.namingAllowance(["name": "", "nameAr": "سكن"], english: "Housing allowance")
    #expect(kept["nameAr"]?.string == "سكن")
    let back = PwEmployees.namingAllowance(["name": "", "nameAr": ""], arabic: "بدل هاتف")
    #expect(back["name"]?.string == "Phone allowance")
  }

  /// `DepartmentSelect`'s `onBlur` (src/features/people/department-select.tsx): a name typed
  /// with "Other…" that is a department of the list is kept by the list's English name.
  @Test func aDepartmentTypedIsTheListsOwn() {
    let settings: JSONValue = [
      "departments": [
        ["id": "d1", "name": "Sales", "nameAr": "المبيعات"],
        ["id": "d2", "name": "Front  Office", "nameAr": ""],
        ["id": "d3", "name": "Stores", "nameAr": "المخازن", "archived": true],
      ]
    ]
    #expect(PwEmployees.listedDepartment("المبيعات", settings: settings) == "Sales")
    #expect(PwEmployees.listedDepartment("  sales ", settings: settings) == "Sales")
    #expect(PwEmployees.listedDepartment("Sales", settings: settings) == "Sales")
    #expect(PwEmployees.listedDepartment("front office", settings: settings) == "Front Office")
    // Not of the list, or of an archived one: kept as typed.
    #expect(PwEmployees.listedDepartment("Sales East", settings: settings) == nil)
    #expect(PwEmployees.listedDepartment("المخازن", settings: settings) == nil)
    #expect(PwEmployees.listedDepartment("stores", settings: settings) == nil)
    #expect(PwEmployees.listedDepartment("", settings: settings) == nil)
    #expect(PwEmployees.listedDepartment("   ", settings: settings) == nil)
    // No list, or no settings yet.
    #expect(PwEmployees.listedDepartment("Sales", settings: ["departments": []]) == nil)
    #expect(PwEmployees.listedDepartment("Sales", settings: nil) == nil)
  }

  // MARK: Rows of a list being edited

  /// The web keys a pay line's additions and deductions and an employee's allowances by their
  /// own ids (line-dialog.tsx, employee-form.tsx): the rows left keep theirs when one is removed.
  @Test func rowsAreKnownByTheirOwnIds() {
    let rows: [JSONValue] = [
      ["id": "a", "amount": 10], ["id": "b", "amount": 20], ["id": "c", "amount": 30],
    ]
    #expect(PwRows.keys(rows) == ["a", "b", "c"])
    // The first row removed: the others are still known as they were, not by their new places.
    #expect(PwRows.keys(Array(rows.dropFirst())) == ["b", "c"])
    #expect(PwRows.keys([]).isEmpty)
    // A row without an id, or with the id of a row before it, is known by its place: no two alike.
    let odd: [JSONValue] = [["id": "a"], ["id": ""], ["amount": 5], ["id": "a"], ["id": "d"], ["id": 7]]
    let keys = PwRows.keys(odd)
    #expect(keys == ["a", "\u{0}1", "\u{0}2", "\u{0}3", "d", "\u{0}5"])
    #expect(Set(keys).count == odd.count)
  }

  // MARK: Pay runs and loans

  @Test func newPayRunMonths() {
    let none = PwPayRuns.newRunMonths(periods: [], today: "2026-11-30")
    #expect(none.months.count == 14 && none.months.first == "2026-12" && none.months.last == "2025-11")
    #expect(none.suggested == "2026-11")
    let run = PwPayRuns.newRunMonths(periods: ["2026-09", "2026-10"], today: "2026-11-30")
    #expect(!run.months.contains("2026-10") && run.suggested == "2026-11")
    // The month after the latest is taken or out of range: the latest open month up to this one.
    let ahead = PwPayRuns.newRunMonths(periods: ["2026-11", "2026-12"], today: "2026-11-30")
    #expect(ahead.suggested == "2026-10")
  }

  @Test func loanScheduleAndCap() {
    #expect(PwPayroll.instalmentMonths(today: "2026-11-30") == (0..<14).map { PwPay.addPeriods("2026-11", $0 - 1) })
    let schedule = PwPayroll.loanSchedule(amount: 1000, instalment: 300, firstPeriod: "2026-12")
    #expect(schedule?.count == 4 && schedule?.lastPeriod == "2027-03")
    #expect(PwPayroll.loanSchedule(amount: 0.3, instalment: 0.1, firstPeriod: "2026-12")?.count == 3)
    #expect(PwPayroll.loanSchedule(amount: 100, instalment: 0, firstPeriod: "2026-12") == nil)
    let e: JSONValue = ["basicSalary": 450, "allowances": [["amount": 55.555]]]
    #expect(PwPayroll.loanCap(e, currency: "KWD") == 50.556)
  }

  @Test func aLineAsItIsTypedIsWhatTheSaveWorksOut() {
    let rules: JSONValue = ["dailyDivisor": 26, "rateBase": "wage", "pifss": .null, "gcc": [], "minimumWage": 75]
    let line: JSONValue = [
      "id": "p1", "category": "expat", "nationality": "IN", "monthlyBasic": 450,
      "allowances": [["id": "h", "name": "Housing", "monthly": 60, "amount": 60]], "daysWorked": 30,
      "daysInMonth": 30, "overtime": ["normal": 0, "restDay": 0, "holiday": 0], "absentDays": 0,
      "unpaidLeaveDays": 0, "reducedPay": [], "adjustments": [], "loans": [["loanId": "L", "amount": 20]],
      "iban": "", "accountNumber": "123",
    ]
    let changes = PwPayRuns.LineChanges(
      overtime: (2, 0, 0), absentDays: 1,
      adjustments: [["id": "x", "type": "deduction", "amount": 5, "note": "Uniform"]],
      loans: [["loanId": "L", "amount": 60]])
    let preview = PwPayRuns.previewLine(line, rules: rules, precision: 3, changes)
    #expect(preview.pwNum("overtimePay") == 6.13 && preview.pwNum("absenceDeduction") == 19.615)
    #expect(preview.pwNum("loanDeduction") == 60 && preview.pwNum("otherDeductions") == 5)
    #expect(PwPayRuns.lineWarnings(preview, rules: rules, precision: 3).contains("loan_cap"))
    #expect(abs(PwPayRuns.dailyRate(line, rules: rules) - 510.0 / 26) < 1e-9)
  }

  // MARK: The final settlement

  @Test func settlementKeepsWhatWasTypedAndMovesALoanLast() {
    let worked = PwSettlements.Form(
      employeeId: "e1", leavingDate: "2026-11-15", reason: "termination", noticeMonths: 3, leaveDays: 10,
      lastSalaryDays: 15, loans: [["loanId": "a", "amount": 1], ["loanId": "b", "amount": 2]])
    let setup = PwSettlements.Setup(
      rules: [:], eosDivisor: 26, leaveBalance: 10, loans: [], provisions: (0, 0), paidInRun: nil)
    var typed = worked
    typed.pifssOffset = 12
    typed.indemnityOverride = 900
    typed.otherDeductions = 3
    typed.deductionNote = "Uniform"
    typed.notes = "Checked"
    typed.noticeMonths = 1
    let next = PwSettlements.start(
      PwSettlements.Draft(setup: setup, form: worked), employeeId: "e1", leavingDate: "2026-11-15",
      reason: "termination", keep: typed)
    #expect(next.noticeMonths == 3 && next.pifssOffset == 12 && next.indemnityOverride == 900)
    #expect(next.otherDeductions == 3 && next.deductionNote == "Uniform" && next.notes == "Checked")
    // No reason yet: nothing worked out, what was typed kept.
    let blank = PwSettlements.start(nil, employeeId: "e1", leavingDate: "2026-11-20", reason: "", keep: typed)
    #expect(blank.leaveDays == 0 && blank.loans.isEmpty && blank.notes == "Checked" && blank.reason.isEmpty)
    let moved = PwSettlements.recovering(worked, loanId: "a", amount: 5)
    #expect(moved.loans.map { $0.pwStr("loanId") } == ["b", "a"] && moved.loans[1].pwNum("amount") == 5)
    #expect(PwSettlements.knownReason(["leavingReason": "other"]).isEmpty)
    #expect(PwSettlements.knownReason(["leavingReason": "resignation"]) == "resignation")
  }

  // MARK: Opening balances from a spreadsheet

  static let sheetEmployees: [JSONValue] = [
    ["id": "e1", "number": "0042", "name": "One", "leaveOpening": .null],
    ["id": "e2", "number": "EMP-7", "name": "Two", "leaveOpening": ["date": "2026-01-01", "days": 3, "confirmed": true]],
    ["id": "e3", "number": "15", "name": "Three", "leaveOpening": .null],
  ]

  @Test func leaveSheetAsTheWebReadsIt() {
    let rows = [
      ["Emp No", "Leave balance", "As of"], ["42", "12.345", "31/01/2026"], ["emp-7", "٣", ""], ["99", "1", ""],
      ["", "", ""], ["42", "2", ""], ["15", "x", ""], ["", "5", ""], ["15", "4", "2026-02-30"],
    ]
    let opening: JSONValue = [
      "id": "o1", "employeeId": "e3", "type": "annual", "kind": "opening", "status": "approved", "start": "2026-01-01",
      "end": "2026-01-01", "days": 1,
    ]
    let plan = PwLeaveSheet.plan(rows, employees: Self.sheetEmployees, records: [opening])
    #expect(plan.number == 0 && plan.days == 1 && plan.asOf == 2 && plan.missing.isEmpty)
    #expect(plan.matched == 2 && plan.unmatched == 2 && plan.invalid == 3)
    let got = plan.rows.map { [String($0.line), $0.number, $0.employeeId ?? "-", $0.status, $0.problem] }
    #expect(
      got == [
        ["2", "42", "e1", "ready", ""], ["3", "emp-7", "e2", "ready", ""],
        ["4", "99", "-", "unmatched", "No employee has this number."],
        ["6", "42", "e1", "invalid", "The same employee is on row {line}."],
        ["7", "15", "e3", "invalid", "“{value}” is not a number of days."],
        ["8", "", "-", "unmatched", "No employee number."],
        ["9", "15", "e3", "invalid", "The same employee is on row {line}."],
      ])
    #expect(plan.rows[0].days == 12.35 && plan.rows[0].date == "2026-01-31" && !plan.rows[0].replaces)
    #expect(plan.rows[1].days == 3 && plan.rows[1].date == nil && plan.rows[1].replaces)
    #expect(plan.rows[3].problemVars == ["line": "2"] && plan.rows[6].problemVars == ["line": "7"])
    #expect(plan.rows[4].problemVars == ["value": "\u{2068}x\u{2069}"])
    let below = PwLeaveSheet.plan([["Number", "Days", "Date"], ["15", "-1", ""]], employees: Self.sheetEmployees, records: [])
    #expect(below.rows.map(\.problem) == ["The days can’t be below 0."])
    let missing = PwLeaveSheet.plan([["Name", "Salary"], ["x", "1"]], employees: Self.sheetEmployees, records: [])
    #expect(missing.missing == ["Employee number", "Days"] && missing.rows.isEmpty)
  }
}
