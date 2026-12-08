import Foundation

// What the People forms show while they are filled in, worked out as the
// web's dialogs work it out, so the app shows (and then saves) the same:
// the employee form's category, probation and pay summary
// (employee-form.tsx), the leave dialog's days, balance and warnings
// (leave-dialog.tsx), a pay line as it is typed (line-dialog.tsx), the
// final settlement's figures (payroll/settlement.tsx), the months a pay run
// or a loan's first instalment can be in (payroll/index.tsx,
// loan-dialog.tsx), and a spreadsheet of opening leave balances
// (`planLeaveSheet` of src/db/leave-openings.ts).

// MARK: - The employee form

extension PwEmployees {
  /// `categoryForNationality(nationality)`: the category that usually goes
  /// with a nationality (domestic workers are chosen by hand).
  public static func categoryForNationality(_ nationality: String) -> String {
    let code = nationality.uppercased()
    if code == "KW" { return "kuwaiti" }
    if PwSettings.gccCountries.contains(code) { return "gcc" }
    return "expat"
  }

  /// The category once a nationality is chosen on the form (`setNationality`):
  /// a domestic worker stays one, anyone else takes the nationality's.
  public static func category(choosing nationality: String, current: String) -> String {
    current == "domestic" ? "domestic" : categoryForNationality(nationality)
  }

  /// `MAX_PROBATION_WORKING_DAYS` (Labour Law art. 32).
  public static let maxProbationWorkingDays = 100

  /// `isWorkingDay(date)`: not Friday or Saturday and not an official holiday
  /// (the holidays of each year worked out once, as the web caches them).
  static func isWorkingDay(_ date: String, _ holidays: inout [Int: Set<String>]) -> Bool {
    if Kuwait.weekend.contains(PwDates.weekday(date)) { return false }
    let year = Int(WebJS.prefix(date, 4)) ?? 0
    if holidays[year] == nil { holidays[year] = Set(Kuwait.kuwaitHolidays(year).map(\.date)) }
    return !(holidays[year]?.contains(date) ?? false)
  }

  /// `probationLimit(hireDate)`: the last day a probation starting on the hire date may run to (its 100th working day).
  public static func probationLimit(_ hireDate: String, workingDays: Int = maxProbationWorkingDays) -> String {
    guard PwDates.isDate(hireDate) else { return hireDate }
    var holidays: [Int: Set<String>] = [:]
    func isWorkingDay(_ date: String) -> Bool { Self.isWorkingDay(date, &holidays) }
    var date = hireDate
    var counted = isWorkingDay(date) ? 1 : 0
    var guardDays = 0
    while counted < workingDays && guardDays < 3660 {
      date = PwDates.addDays(date, 1)
      if isWorkingDay(date) { counted += 1 }
      guardDays += 1
    }
    return date
  }

  /// The form's pay summary: "Monthly pay" (basic salary and every
  /// allowance) and "Wage for end of service" (`eosWage`), in the currency's places.
  public static func payFigures(_ employee: JSONValue, currency: String) -> (monthly: Double, eosWage: Double) {
    let p = PwM.places(currency)
    let allowances = employee.pwList("allowances")
    let monthly = PwM.round(
      PwM.total(allowances.map { $0.pwNum("amount") }) + PwM.dec(employee.pwNum("basicSalary")), p)
    return (monthly, PwPay.eosWage(employee.pwNum("basicSalary"), allowances, p))
  }

  /// `ALLOWANCE_SUGGESTIONS`: common allowances with their Arabic names (the English is a key to translate).
  public static let allowanceSuggestions: [(en: String, ar: String)] = [
    ("Housing allowance", "بدل سكن"), ("Transport allowance", "بدل مواصلات"), ("Phone allowance", "بدل هاتف"),
    ("Food allowance", "بدل طعام"), ("Social allowance", "علاوة اجتماعية"),
  ]

  /// An allowance's English name typed: its Arabic one filled in when it is a
  /// suggestion and none was typed yet; and the other way round.
  public static func namingAllowance(_ allowance: JSONValue, english: String? = nil, arabic: String? = nil)
    -> JSONValue
  {
    var next = allowance
    if let english {
      next.set("name", .string(english))
      if let known = allowanceSuggestions.first(where: { $0.en == english }), allowance.pwStr("nameAr").isEmpty {
        next.set("nameAr", .string(known.ar))
      }
    }
    if let arabic {
      next.set("nameAr", .string(arabic))
      if let known = allowanceSuggestions.first(where: { $0.ar == arabic }), allowance.pwStr("name").isEmpty {
        next.set("name", .string(known.en))
      }
    }
    return next
  }

  /// A department's name typed with "Other…", as the field is left
  /// (`DepartmentSelect`'s `onBlur`): a department of the company's list,
  /// typed in English or Arabic, is that department, kept by its English
  /// name. Nil when it is none of the list's, or an archived one: the name
  /// stays as typed.
  public static func listedDepartment(_ typed: String, settings: JSONValue?) -> String? {
    let list = PwSettings.normalizeDepartments(settings?["departments"])
    guard let found = PwSettings.findDepartment(list, typed), found["archived"]?.bool != true else { return nil }
    return found.pwStr("name")
  }
}

// MARK: - Rows of a list being edited

/// The rows of a list a form edits (a pay line's additions and deductions,
/// an employee's allowances), told apart on screen as the web tells them apart.
public enum PwRows {
  /// What each row is known by: its own id (the web's `key={a.id}`), so a
  /// field being typed in stays with its row when another row is removed. A
  /// row with no id, or with the id of a row before it, is known by its place.
  public static func keys(_ rows: [JSONValue]) -> [String] {
    var seen = Set<String>()
    return rows.enumerated().map { index, row -> String in
      let id = row.pwStr("id")
      if !id.isEmpty && seen.insert(id).inserted { return id }
      return "\u{0}" + String(index)
    }
  }
}

// MARK: - Recording leave

/// What the leave dialog shows while leave is filled in (`LeaveDialog`): the
/// days it counts, the annual balance on its first day, the chosen reason's
/// own balance and days a year, and what to check (`leaveWarnings`).
public enum PwLeaveCheck {
  /// `LeaveWarning`.
  public enum Warning: Sendable, Equatable {
    case overBalance(balance: Double)
    case notEligible(date: String)
    case overLimit(limit: Double)
    case hajjTaken
    case overlap
    /// More than a reason's days a year, with what was taken that year before.
    case overYearMax(limit: Double, taken: Double)
    /// More than a reason's own balance (compensatory days).
    case overReasonBalance(balance: Double)
  }

  public struct Preview: Sendable, Equatable {
    /// The type the leave is counted and saved as: the reason's own, or the one chosen.
    public var type: String
    /// "working" or "calendar" (`leaveCounting`).
    public var counting: String
    public var days: Int
    /// The annual leave balance on the first day; nil without an employee.
    public var balance: Double?
    /// The company's reason chosen, as offered to the employee.
    public var reasonId: String?
    /// How the reason is paid, in words (an English key).
    public var reasonPay: String?
    /// A reason paid from days added by hand: those added and not taken.
    public var reasonLeft: Double?
    /// A reason with days a year: those taken in the first day's year, and the limit.
    public var reasonTaken: Double?
    public var reasonMax: Double?
    public var noteRequired: Bool
    /// `firstYearMonths` of the policy (the law's 9 without one).
    public var firstYearMonths: Int
    public var warnings: [Warning]
  }

  /// `LEAVE_TYPE_ORDER`.
  public static let typeOrder = PwLeave.typeOrder

  /// The company's reasons offered for an employee's new leave, once switched on (`reasonsFor`).
  public static func offeredReasons(settings: JSONValue?, employee: JSONValue?) -> [JSONValue] {
    guard let settings, settings.pwTruthy("leaveReasonsOn") else { return [] }
    return PwLeave.reasonsFor(settings.pwList("leaveReasons"), category: employee?.pwText("category"))
  }

  /// The leave dialog's figures for leave from `start` to `end` of a type
  /// (`annual`, `sick`, …) or of one of the company's reasons.
  public static func preview(
    company: JSONValue?, settings: JSONValue?, employee: JSONValue?, records: [JSONValue], type chosenType: String,
    reasonId: String?, start: String, end: String
  ) -> Preview {
    let policy = WebJS.present(settings?["leavePolicy"])
    let dayOff = PwDayOff(company: company)
    let own = records.filter { $0.pwStr("employeeId") == (employee?.pwId ?? "") }
    let reason = reasonId.flatMap { id in offeredReasons(settings: settings, employee: employee).first { $0.pwId == id } }
    let type = reason.map { $0.pwStr("base") } ?? (PwLeave.typeOrder.contains(chosenType) ? chosenType : "annual")
    let days = PwLeave.countDays(type, start, end, dayOff, policy)
    let balance = employee.map {
      PwLeave.employeeBalance($0, own, on: start, policy: policy, pauseFrom: PwLeave.pauseFrom(settings))
    }
    let record: JSONValue = [
      "id": "", "type": .string(type), "kind": "leave", "start": .string(start), "end": .string(end),
      "days": .number(Double(days)),
    ]
    let warnings = PwLeave.warnings(record, others: own, balance: balance, reason: reason, dayOff, policy)
    var preview = Preview(
      type: type, counting: PwLeave.counting(type, policy), days: days, balance: balance?.balance,
      reasonId: reason?.pwId, reasonPay: nil, reasonLeft: nil, reasonTaken: nil, reasonMax: nil,
      noteRequired: reason?.pwTruthy("noteRequired") ?? false,
      firstYearMonths: Int(policy?.pwNumber("firstYearMonths") ?? PwLeave.firstYearMonths), warnings: warnings)
    if let reason {
      let pay = reason.pwStr("pay")
      preview.reasonPay = PwLeave.reasonPay[pay]?.label ?? "Other leave"
      if pay == "balance" {
        preview.reasonLeft = PwLeave.reasonBalance(own, reason.pwId, on: "9999-12-31").balance
      }
      if let max = reason.pwNumber("maxDaysPerYear"), max != 0 {
        preview.reasonMax = max
        preview.reasonTaken = PwLeave.reasonDaysInYear(
          own, reason.pwId, Int(WebJS.prefix(start, 4)) ?? 0, dayOff, policy)
      }
    }
    return preview
  }
}

// MARK: - A pay line as it is typed

extension PwPayRuns {
  /// `calculatePayLine({ ...line, overtime, absentDays, adjustments, loans }, run.rules, precision)`:
  /// what a line comes to with what is being entered, before it is saved.
  public static func previewLine(_ line: JSONValue, rules: JSONValue, precision: Int, _ changes: LineChanges)
    -> JSONValue
  {
    var next = line
    if let overtime = changes.overtime {
      next.set(
        "overtime",
        ["normal": .number(overtime.normal), "restDay": .number(overtime.restDay), "holiday": .number(overtime.holiday)])
    }
    if let absent = changes.absentDays { next.set("absentDays", .number(absent)) }
    if let adjustments = changes.adjustments { next.set("adjustments", .array(adjustments)) }
    if let loans = changes.loans { next.set("loans", .array(loans)) }
    return PwPay.calculate(next, rules, precision)
  }

  /// `dailyRate(rateWage(line, rules), rules.dailyDivisor)`, not rounded.
  public static func dailyRate(_ line: JSONValue, rules: JSONValue) -> Double {
    PwM.num(PwPay.dailyRate(PwPay.rateWage(line, rules), rules.pwNum("dailyDivisor")))
  }

  /// `payLineWarnings(line, rules, precision)`: the codes of what to check on a worked-out line.
  public static func lineWarnings(_ line: JSONValue, rules: JSONValue, precision: Int) -> [String] {
    PwPay.warnings(line, rules, precision)
  }

  /// `openMonths(runs)` and the month the New pay run dialog starts on: a
  /// year back to next month without a run yet, and the month after the
  /// latest run (else this month, or the latest open one before it).
  public static func newRunMonths(periods: [String], today: String) -> (months: [String], suggested: String) {
    let now = PwPay.periodOf(today)
    let taken = Set(periods)
    var months: [String] = []
    for i in stride(from: 1, through: -12, by: -1) {
      let period = PwPay.addPeriods(now, i)
      if !taken.contains(period) { months.append(period) }
    }
    let latest = periods.sorted { WebJS.less($1, $0) }.first
    let wanted = latest.map { PwPay.addPeriods($0, 1) } ?? now
    let suggested = months.contains(wanted) ? wanted : (months.first { !WebJS.less(now, $0) } ?? "")
    return (months, suggested)
  }
}

// MARK: - Loans

extension PwPayroll {
  /// The months a loan's first instalment can be in: last month to a year ahead (`months` of the loan dialog).
  public static func instalmentMonths(today: String) -> [String] {
    let now = PwPay.periodOf(today)
    return (0..<14).map { PwPay.addPeriods(now, $0 - 1) }
  }

  /// `count` of the loan dialog: the instalments a loan takes, and the month of the last one; nil until both are set.
  public static func loanSchedule(amount: Double, instalment: Double, firstPeriod: String) -> (
    count: Int, lastPeriod: String
  )? {
    guard amount > 0, instalment > 0 else { return nil }
    // Past 100,000 instalments (8,000 years) a typing slip, not a loan: no schedule rather than a stop.
    let ratio = PwM.round(amount / instalment, 6).rounded(.up)
    guard ratio.isFinite, ratio <= 100_000 else { return nil }
    let count = Int(ratio)
    guard count > 0 else { return nil }
    return (count, PwPay.addPeriods(firstPeriod, count - 1))
  }

  /// `cap` of the loan dialog: 10% of the monthly wage (basic salary and allowances), the most an instalment should be (art. 59).
  public static func loanCap(_ employee: JSONValue?, currency: String) -> Double {
    guard let employee else { return 0 }
    let wage =
      PwM.total(employee.pwList("allowances").map { $0.pwNum("amount") }) + PwM.dec(employee.pwNum("basicSalary"))
    return PwM.round(wage * PwM.dec(PwPay.loanCapPercent) / 100, PwM.places(currency))
  }
}

// MARK: - The final settlement

extension PwSettlements {
  /// What a settlement form comes to, as the page shows it (`computeSettlement(settlementInput(...))`).
  public struct Figures: Sendable, Equatable {
    public var years: Double
    public var eosWage: Double
    /// `eosi.share`; nil for a domestic worker (one month's wage a year).
    public var shareNumerator: Int?
    public var shareDenominator: Int?
    public var indemnity: Double
    public var noticePay: Double
    public var leavePay: Double
    /// The last salary's days, the month's days, its gross and the employee's PIFSS share.
    public var lastDays: Int?
    public var lastDaysInMonth: Int?
    public var lastGross: Double
    public var lastPifssEmployee: Double
    public var loanRecovery: Double
    public var otherDeductions: Double
    public var net: Double
  }

  /// The figures of a form for an employee (the record as it is), in the company's currency.
  public static func figures(employee: JSONValue, currency: String, _ form: Form, _ setup: Setup) -> Figures {
    let a = PwPay.settlement(input(employee, form, setup, PwM.places(currency)))
    let share = a.eosi?["share"]
    let last = a.lastSalary
    return Figures(
      years: a.years, eosWage: a.eosWage,
      shareNumerator: share.map { Int($0.pwNum("numerator")) }, shareDenominator: share.map { Int($0.pwNum("denominator")) },
      indemnity: a.indemnity, noticePay: a.noticePay, leavePay: a.leavePay,
      lastDays: last.map { Int($0.pwNum("days")) }, lastDaysInMonth: last.map { Int($0.pwNum("daysInMonth")) },
      lastGross: last?.pwNum("gross") ?? 0, lastPifssEmployee: last?.pwNum("pifssEmployee") ?? 0,
      loanRecovery: a.loanRecovery, otherDeductions: a.otherDeductions, net: a.net)
  }

  /// `knownReason(employee)`: the reason a settlement starts from, one someone
  /// chose; "Other" or none is asked for.
  public static func knownReason(_ employee: JSONValue) -> String {
    let reason = employee.pwStr("leavingReason")
    return reason == "other" ? "" : reason
  }

  /// `start(date, reason, keep)` of the settlement page: the form the law and
  /// the records give for a date and a reason (a blank one until the reason
  /// is chosen), keeping what was typed that isn't worked out
  /// (the PIFSS offset, the indemnity entered, other deductions, the deduction's reason and the notes).
  public static func start(_ draft: Draft?, employeeId: String, leavingDate: String, reason: String, keep: Form?)
    -> Form
  {
    var form =
      reason.isEmpty || draft == nil
      ? Form(employeeId: employeeId, leavingDate: leavingDate, reason: reason) : draft!.form
    if let keep {
      form.pifssOffset = keep.pifssOffset
      form.indemnityOverride = keep.indemnityOverride
      form.otherDeductions = keep.otherDeductions
      form.deductionNote = keep.deductionNote
      form.notes = keep.notes
    }
    return form
  }

  /// A loan's recovery typed on the form (`set({ loans: [...others, { loanId, amount }] })`): the line moves to the end, as the web keeps it.
  public static func recovering(_ form: Form, loanId: String, amount: Double) -> Form {
    var next = form
    next.loans = form.loans.filter { $0.pwStr("loanId") != loanId } + [
      ["loanId": .string(loanId), "amount": .number(amount)]
    ]
    return next
  }
}

// MARK: - Opening leave balances from a spreadsheet

/// A spreadsheet of opening leave balances read (`planLeaveSheet`): which
/// employee each row is for, by employee number, the days and the row's own
/// date. Rows that can't be used say why.
public enum PwLeaveSheet {
  /// `LeaveSheetRow`.
  public struct Row: Sendable, Equatable {
    /// Row of the file: 2 is the first under the column names.
    public var line: Int
    public var number: String
    public var employeeId: String?
    public var days: Double?
    /// The row's own date; nil takes the date chosen for the whole file.
    public var date: String?
    /// "ready", "unmatched" or "invalid".
    public var status: String
    /// Why the row is not used: an English key and its values.
    public var problem: String
    public var problemVars: [String: String]
    /// The employee has an opening balance already: the spreadsheet replaces it.
    public var replaces: Bool
  }

  /// `LeaveSheetPlan`.
  public struct Plan: Sendable, Equatable {
    public var number: Int?
    public var days: Int?
    public var asOf: Int?
    public var headers: [String]
    /// Labels (English keys) of the columns the file needs and doesn't have.
    public var missing: [String]
    public var rows: [Row]
    public var matched = 0
    public var unmatched = 0
    public var invalid = 0

    public var ready: [Row] { rows.filter { $0.status == "ready" } }
  }

  /// `LEAVE_SHEET_COLUMNS`.
  static var columns: [ImportColumn] {
    let number = ImportColumns.columns(.employees).first { $0.key == "number" }
    let balance = ImportColumns.columns(.employees).first { $0.key == "leaveBalance" }
    return [
      ImportColumn(
        "number", number?.label ?? "Employee number", required: true, aliases: number?.aliases ?? [],
        exact: number?.exact ?? []),
      ImportColumn(
        "days", "Days", required: true,
        aliases: (balance?.aliases ?? []) + ["days brought forward", "opening balance"],
        exact: (balance?.exact ?? []) + ["days", "الأيام", "أيام"]),
      ImportColumn(
        "asOf", "As of",
        aliases: ["as of date", "as at", "balance date", "balance as of", "تاريخ الرصيد", "كما في"],
        exact: ["date", "on", "التاريخ", "تاريخ", "بتاريخ"]),
    ]
  }

  /// `dateFormatOf(values, preferDayFirst)`: the format that reads the most of the values (day first on a tie).
  static func dateFormat(_ values: [String], preferDayFirst: Bool) -> ImportFile.DateFormat? {
    if values.isEmpty { return nil }
    if let every = ImportFile.detectDateFormats(values, preferDayFirst: preferDayFirst).first { return every }
    var best: (format: ImportFile.DateFormat, read: Int)?
    for format in ImportFile.DateFormat.choices.map(\.format) {
      let read = values.filter { ImportFile.parseDate($0, format) != nil }.count
      if read > (best?.read ?? 0) { best = (format, read) }
    }
    return best?.format
  }

  /// `planLeaveSheet(rows, employees, records, { preferDayFirst })`.
  public static func plan(
    _ rows: [[String]], employees: [JSONValue], records: [JSONValue], preferDayFirst: Bool = true,
    translator: I18n.Translator = .english
  ) -> Plan {
    let headers = rows.first ?? []
    let fields = columns
    let mapping = ImportColumns.match(fields, headers: headers, translator: translator)
    var plan = Plan(
      number: mapping["number"], days: mapping["days"], asOf: mapping["asOf"], headers: headers,
      missing: fields.filter { $0.required && mapping[$0.key] == nil }.map(\.label), rows: [])
    if !plan.missing.isEmpty { return plan }

    var byNumber: [String: JSONValue] = [:]
    for e in employees where !WebJS.trim(e.pwStr("number")).isEmpty {
      byNumber[ImportPeople.employeeNumberKey(e.pwStr("number"))] = e
    }
    let opened = Set(records.filter(PwLeave.isOpening).map { $0.pwStr("employeeId") })
    func cell(_ row: [String], _ index: Int?) -> String {
      guard let index, index >= 0 else { return "" }
      return WebJS.trim(Money.normalizeDigits(index < row.count ? row[index] : ""))
    }
    let body = Array(rows.dropFirst())
    // Spreadsheet dates come as yyyy-MM-dd; dates written as text, the way most of them read.
    let format = dateFormat(
      body.map { cell($0, plan.asOf) }.filter { !$0.isEmpty && ImportFile.leadingISODate($0) == nil },
      preferDayFirst: preferDayFirst)
    func readDate(_ value: String) -> String? {
      if let iso = ImportFile.leadingISODate(value) { return ISODates.isISODate(iso) ? iso : nil }
      return format.flatMap { ImportFile.parseDate(value, $0) }
    }

    var seen: [String: Int] = [:]
    for (i, row) in body.enumerated() {
      let line = i + 2
      let number = cell(row, plan.number)
      let daysText = cell(row, plan.days)
      let dateText = cell(row, plan.asOf)
      if number.isEmpty && daysText.isEmpty && dateText.isEmpty { continue }
      func add(
        _ status: String, _ problem: String, _ vars: [String: String] = [:], employee: JSONValue? = nil,
        days: Double? = nil, date: String? = nil, replaces: Bool = false
      ) {
        plan.rows.append(
          Row(
            line: line, number: number, employeeId: employee?.pwId, days: days, date: date, status: status,
            problem: problem, problemVars: vars, replaces: replaces))
        switch status {
        case "ready": plan.matched += 1
        case "unmatched": plan.unmatched += 1
        default: plan.invalid += 1
        }
      }
      if number.isEmpty {
        add("unmatched", "No employee number.")
        continue
      }
      guard let employee = byNumber[ImportPeople.employeeNumberKey(number)] else {
        add("unmatched", "No employee has this number.")
        continue
      }
      if let before = seen[employee.pwId] {
        add("invalid", "The same employee is on row {line}.", ["line": String(before)], employee: employee)
        continue
      }
      seen[employee.pwId] = line
      let amount = daysText.isEmpty ? nil : ImportFile.parseAmount(daysText)
      guard let amount else {
        if daysText.isEmpty {
          add("invalid", "No days.", employee: employee)
        } else {
          add(
            "invalid", "“{value}” is not a number of days.", ["value": "\u{2068}\(daysText)\u{2069}"],
            employee: employee)
        }
        continue
      }
      if amount < 0 {
        add("invalid", "The days can’t be below 0.", employee: employee)
        continue
      }
      let date = dateText.isEmpty ? nil : readDate(dateText)
      if !dateText.isEmpty && date == nil {
        add("invalid", "“{value}” is not a date.", ["value": "\u{2068}\(dateText)\u{2069}"], employee: employee)
        continue
      }
      let confirmed = WebJS.present(employee["leaveOpening"])?.pwTruthy("confirmed") ?? false
      add(
        "ready", "", employee: employee, days: PwM.jsRound(amount * 100) / 100, date: date,
        replaces: confirmed || opened.contains(employee.pwId))
    }
    return plan
  }
}
