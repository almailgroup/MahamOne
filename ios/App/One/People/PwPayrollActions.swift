import MahamKit
import SwiftUI

// Pay runs saved natively: preparing a month, updating a draft from the
// records, what is entered for one employee, the pay date, sending it for
// the Super Admin's approval, approving (posting), paying, undoing the
// payment and reopening, with the web's confirmations and words.

/// "New pay run" on the payroll page: the month, then the run prepared.
struct PwNewPayRunButton: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var open = false
  @State private var period = ""
  @State private var saving = false

  var body: some View {
    if PwKinds.can(PwKinds.payRun) && !model.one.records(.employees).isEmpty {
      WebButton(t("New pay run"), icon: .plus, haptic: .press) {
        period = choices.suggested
        open = true
      }
      .webDialog(
        isPresented: $open, title: t("New pay run"),
        description: t(
          "Every employee on the payroll that month is added with their salary, allowances, leave and loan instalments.")
      ) {
        Field(t("Month")) { PwMonthSelect(period: $period, months: choices.months) }
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { open = false }
        WebButton(t("Prepare pay run"), loading: saving) { Task { await prepare() } }
          .disabled(period.isEmpty)
      }
    }
  }

  /// `openMonths(runs)`: next month to a year back without a run yet, from
  /// the month after the latest run (`NewRunDialog`).
  private var choices: (months: [String], suggested: String) {
    PwPayRuns.newRunMonths(periods: model.one.records(.payRuns).map { $0.str("period") }, today: ISODates.today())
  }

  private func prepare() async {
    saving = true
    defer { saving = false }
    let month = period
    guard let run = await PwSave.run(model, { ctx in try PwPayRuns.create(ctx, period: month) }) else { return }
    open = false
    model.confirm(t("Payroll for {month} prepared", ["month": PePayroll.formatPeriod(month, model.one.format)]))
    router.push(.payRun(id: run.rid))
  }
}

/// What can be done with a pay run, by where it stands.
struct PwPayRunActions: View {
  let runId: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var dialog: Dialog?
  @State private var confirming: Confirming?
  @State private var busy = false
  @State private var salaryFile: PwSalaryFileState?

  enum Dialog: Identifiable {
    case pay, ask
    var id: Self { self }
  }

  enum Confirming: Identifiable {
    case approve, reopen, undo, delete
    var id: Self { self }
  }

  var body: some View {
    if let run = model.one.record(.payRuns, runId) {
      FlowLayout(spacing: 8) {
        buttons(run)
      }
      .modifier(PwPayRunDialogs(run: run, dialog: $dialog))
      .webDialog(
        isPresented: Binding(get: { salaryFile != nil }, set: { if !$0 { salaryFile = nil } }),
        title: t("Salary transfer file"),
        description: t(
          "Upload it to your bank’s corporate service to pay the salaries. Banks use different layouts: ask yours and set the columns to match."
        )
      ) {
        if let salaryFile { PwSalaryFileBody(run: run, state: salaryFile) }
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { salaryFile = nil }
        WebButton(t("Download file"), icon: .download, loading: salaryFile?.busy == true) {
          guard let state = salaryFile else { return }
          Task {
            if await PwSalaryFile.save(model, run: run, state: state) { salaryFile = nil }
          }
        }
        .disabled(!PwSalaryFile.ready(salaryFile?.result))
      }
      .modifier(PwPayRunConfirms(run: run, confirming: $confirming, busy: $busy))
    }
  }

  @ViewBuilder
  private func buttons(_ run: JSONValue) -> some View {
    switch run.str("status") {
    case "draft":
      draftButtons(run)
      registerButton(run)
    case "approved":
      payslipsButton(run).pageTile()
      approvedButtons
      salaryFileButton.pageTile()
      registerButton(run)
    case "paid":
      payslipsButton(run).pageTile()
      salaryFileButton.pageTile()
      registerButton(run)
      paidButtons
    default: EmptyView()
    }
  }

  /// "Payslips": the web's payslips of the run (`/payroll/runs/:id/payslips`).
  private func payslipsButton(_ run: JSONValue) -> some View {
    PrintPageButton(
      title: t("Payslips"), page: .payslips, path: "/payroll/runs/\(run.rid)/payslips",
      name: "Payslips \(run.str("period"))", paperSizes: true)
  }

  /// "Salary file": the bank's salary transfer file.
  private var salaryFileButton: some View {
    WebButton(t("Salary file"), icon: .fileSpreadsheet, variant: .outline, size: .sm) {
      salaryFile = PwSalaryFileState()
    }
  }

  /// "Register by department" (`/payroll/runs/:id/summary`).
  private func registerButton(_ run: JSONValue) -> some View {
    PrintPageButton(
      title: t("Register by department"), icon: .layoutList, page: .payrollSummary,
      path: "/payroll/runs/\(run.rid)/summary", name: "Payroll by department \(run.str("period"))", paperSizes: true)
  }

  /// A pay date still being typed (`PwPayDateCard`) is saved before the run is
  /// updated, sent, approved, paid or reopened, as the web's click on the
  /// button leaves the field first (`DateFieldTyping`).
  @ViewBuilder
  private func draftButtons(_ run: JSONValue) -> some View {
    if PwKinds.can(PwKinds.payRun) {
      WebButton(t("Update from records"), icon: .refreshCw, variant: .outline, size: .sm, loading: busy) {
        Task { await refresh() }
      }
    }
    if needsApproval(run) {
      if PwKinds.can(PwKinds.approvals) && canAsk(run) {
        WebButton(t("Ask for approval"), icon: .send, size: .sm) {
          DateFieldTyping.use()
          dialog = .ask
        }
      }
    } else if PwKinds.can(PwKinds.posting) {
      WebButton(t("Approve"), icon: .check, size: .sm) {
        DateFieldTyping.use()
        confirming = .approve
      }
    }
    // Offered on every draft, as on the website; one approved before is kept, and deleting it says why.
    if PwKinds.can(PwKinds.payRun) {
      WebButton(t("Delete draft"), icon: .trash2, variant: .ghost, size: .sm) { confirming = .delete }
    }
  }

  @ViewBuilder
  private var approvedButtons: some View {
    if PwKinds.can(PwKinds.posting) {
      WebButton(t("Record payment"), icon: .banknote, size: .sm) {
        DateFieldTyping.use()
        dialog = .pay
      }
      .pageTile()
      WebButton(t("Reopen"), icon: .rotateCcw, variant: .outline, size: .sm) {
        DateFieldTyping.use()
        confirming = .reopen
      }
    }
  }

  @ViewBuilder
  private var paidButtons: some View {
    if PwKinds.can(PwKinds.posting) {
      WebButton(t("Undo payment"), icon: .undo2, variant: .outline, size: .sm) { confirming = .undo }
    }
  }

  /// With salary approval on, someone other than the owner sends the run first.
  /// `canAsk`: sent (again) only by someone who may post pay runs, not the
  /// owner, and when no request waits for, or approved, the run as it is.
  private func canAsk(_ run: JSONValue) -> Bool {
    let one = model.one
    guard let link = one.pwLink, link.role != .owner, run.str("status") == "draft",
      Roles.canPostPayroll(link.role, link.rolesPermissions)
    else { return false }
    let requests = one.records(.approvals).filter { $0.str("subjectId") == runId && Roles.isPayrollApproval($0) }
    if case .request(let status, _, let current) = PwApprovals.state(run, requests), current,
      status == "pending" || status == "approved"
    {
      return false
    }
    return true
  }

  private func needsApproval(_ run: JSONValue) -> Bool {
    let one = model.one
    let requests = one.records(.approvals).filter { $0.str("subjectId") == runId }
    return !PwApprovals.postable(one.company, one.pwLink, run, requests)
  }

  private func refresh() async {
    DateFieldTyping.use()
    busy = true
    defer { busy = false }
    // A pay date just chosen is saved first: prepared from the run as it was
    // before, the update would put the earlier pay date back.
    await PwPayDateSaving.finished()
    let id = runId
    await PwSave.run(model, success: t("Pay run updated from the records")) { ctx in try PwPayRuns.refresh(ctx, id: id) }
  }
}

// MARK: - Dialogs

/// What the pay run's dialogs are filling in. Kept by the modifier, not by
/// the dialogs' bodies, which are laid out twice (whole, or scrolling).
struct PwPayRunValues {
  var lineId = ""
  var normal = 0.0
  var restDay = 0.0
  var holiday = 0.0
  var absent = 0.0
  var adjustments: [PwDraft] = []
  var loans: [PwDraft] = []
  var paidOn = ""
  var account = ""
  var note = ""
  var saving = false
  /// Why the line wasn't saved, shown in its dialog.
  var error = ""

  /// What is entered for one employee of the run, as saved.
  mutating func load(line id: String, of run: JSONValue) {
    lineId = id
    guard let line = run.list("lines").first(where: { $0.rid == id }) else { return }
    let overtime = line.obj("overtime")
    normal = overtime?.num("normal") ?? 0
    restDay = overtime?.num("restDay") ?? 0
    holiday = overtime?.num("holiday") ?? 0
    absent = line.num("absentDays")
    adjustments = line.list("adjustments").map { PwDraft($0) }
    loans = line.list("loans").map { PwDraft($0) }
  }
}

private struct PwPayRunDialogs: ViewModifier {
  let run: JSONValue
  @Binding var dialog: PwPayRunActions.Dialog?
  @Environment(AppModel.self) private var model
  @State private var values = PwPayRunValues()

  func body(content: Content) -> some View {
    content
      .webDialog(
        isPresented: shown(.pay), title: t("Pay the salaries for {month}", ["month": month]),
        description: t("Records the transfer from the bank: Dr salaries payable, Cr bank.")
      ) {
        PwPayRunPayment(run: run, values: $values) { dialog = nil }
      }
      .webDialog(
        isPresented: shown(.ask), title: t("Ask the Super Admin to approve the payroll for {month}?", ["month": month]),
        description: t(
          "The owner and the members allowed to approve get its totals by department and position by email, and see each employee’s pay here. Any change to the pay run after this asks for a new approval."
        )
      ) {
        PwAskApproval(run: run, values: $values) { dialog = nil }
      }
      .onChange(of: dialog) { _, opened in
        guard opened != nil else { return }
        start()
      }
  }

  private var month: String { PePayroll.formatPeriod(run.str("period"), model.one.format) }

  private func shown(_ which: PwPayRunActions.Dialog) -> Binding<Bool> {
    Binding<Bool>(get: { dialog == which }, set: { if !$0 { dialog = nil } })
  }

  /// A dialog opening: its fields as the run has them.
  private func start() {
    var fresh = PwPayRunValues()
    fresh.paidOn = run.str("payDate")
    fresh.account = PwAccounts.defaultCash(model.one)
    values = fresh
  }
}

private struct PwPayRunConfirms: ViewModifier {
  let run: JSONValue
  @Binding var confirming: PwPayRunActions.Confirming?
  @Binding var busy: Bool
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  private var month: String { PePayroll.formatPeriod(run.str("period"), model.one.format) }

  private var posted: String {
    t(
      "Salaries, PIFSS and deductions are posted to the books on {date}. You can reopen the pay run until it is paid.",
      ["date": model.one.format.date(run.str("date"))])
  }

  func body(content: Content) -> some View {
    content
      .webDialog(
        isPresented: shown(.approve), title: t("Approve the payroll for {month}?", ["month": month]),
        description: posted
      ) {
        PwApproveNotes(run: run)
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { confirming = nil }
        WebButton(t("Approve")) {
          confirming = nil
          Task { await approve(month) }
        }
      }
      .pwConfirm(
        shown(.reopen), title: t("Reopen the payroll for {month}?", ["month": month]),
        description: t("Its entries are reversed so you can change it and approve it again."),
        confirmLabel: t("Reopen")
      ) { Task { await act(t("Pay run reopened")) { ctx, id, text in try PwPayRuns.reopen(ctx, id: id, text: text) } } }
      .pwConfirm(
        shown(.undo), title: t("Undo the payment?"),
        description: t("The payment entry is reversed and the pay run goes back to approved."),
        confirmLabel: t("Undo payment"), danger: true
      ) { Task { await act(t("Payment undone")) { ctx, id, text in try PwPayRuns.undoPayment(ctx, id: id, text: text) } } }
      .pwConfirm(
        shown(.delete), title: t("Delete this draft?"),
        description: t("Nothing was posted for it. You can prepare the month again later."), confirmLabel: t("Delete"),
        danger: true
      ) { Task { await remove() } }
  }

  private func shown(_ which: PwPayRunActions.Confirming) -> Binding<Bool> {
    Binding<Bool>(get: { confirming == which }, set: { if !$0 { confirming = nil } })
  }

  private func act(_ success: String, _ port: @escaping (WriteContext, String, PwText) throws -> JSONValue) async {
    busy = true
    defer { busy = false }
    let id = run.rid
    let text = PwText.app
    await PwSave.run(model, success: success) { ctx in try port(ctx, id, text) }
  }

  private func approve(_ month: String) async {
    busy = true
    defer { busy = false }
    let id = run.rid
    let link = model.one.pwLink
    let text = PwText.app
    guard
      let approved = await PwSave.run(
        model, success: t("Payroll for {month} approved", ["month": month]),
        { ctx in try PwPayRuns.approve(ctx, id: id, link: link, text: text) })
    else { return }
    // The request it was posted with, marked done on its own: the posting stands whatever becomes of it.
    if let request = approved.requestId, PwKinds.can(PwKinds.approvals) {
      _ = try? await model.one.write { ctx in PwApprovals.markApplied(ctx, requestId: request, link: link) }
    }
  }

  private func remove() async {
    let id = run.rid
    guard await PwSave.run(model, success: t("Draft deleted"), { ctx in try PwPayRuns.delete(ctx, id: id) }) != nil
    else { return }
    // `navigate('/payroll')`: the pay runs, wherever the draft was opened from.
    router.leave(to: .payroll)
  }
}

/// What is entered for one employee of a draft (`PayLineDialog`): overtime,
/// absence, loan instalments, additions and deductions; how the pay adds up
/// and what to check, worked out again as it is typed.
struct PwPayLineFields: View {
  let run: JSONValue
  @Binding var values: PwPayRunValues
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let one = model.one
    let format = one.format
    let p = one.pePrecision
    let rules = run["rules"] ?? .object([:])
    if let line = run.list("lines").first(where: { $0.rid == values.lineId }) {
      let result = PePayLine(PwPayRuns.previewLine(line, rules: rules, precision: p, values.changes))
      let daily = PwPayRuns.dailyRate(line, rules: rules)
      let warnings = PePayroll.warnings(result, PePayRun(run).rules, p).map { PePayroll.warningText($0, format) }
      VStack(alignment: .leading, spacing: 20) {
        if result.daysWorked < result.daysInMonth {
          PeNote(
            t(
              "Paid for {days} of {total} days this month.",
              ["days": String(result.daysWorked), "total": String(result.daysInMonth)]), tone: .blue)
        }
        VStack(alignment: .leading, spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text(t("Overtime hours")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
            PeHint(t("Hourly rate {rate}: the daily rate over 8 hours.", ["rate": format.money(daily / 8)]))
          }
          Field(t("Working days (+25%)")) { PwNumberField(value: $values.normal) }
          Field(t("Rest days (+50%)")) { PwNumberField(value: $values.restDay) }
          Field(t("Public holidays (double)")) { PwNumberField(value: $values.holiday) }
        }
        VStack(alignment: .leading, spacing: 6) {
          Field(t("Unpaid absence (days)"), hint: t("Deducted at the daily rate of {rate}.", ["rate": format.money(daily)])) {
            PwNumberField(value: $values.absent)
          }
          ForEach(Array(PwPayLineTexts.leave(line, format).enumerated()), id: \.offset) { item in
            Text(item.element).font(.web(12)).foregroundStyle(palette.slate(600))
          }
          let detail = PePayLine(line).leaveDetail
          ForEach(0..<detail.count, id: \.self) { index in
            Text(PeLeaveDetailText.text(detail[index], format)).font(.web(12)).foregroundStyle(palette.slate(600))
          }
        }
        if !values.loans.isEmpty {
          VStack(alignment: .leading, spacing: 12) {
            Text(t("Loan instalments")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
            ForEach(values.loans.indices, id: \.self) { index in
              Field(loanLabel(values.loans[index].text("loanId"), format)) {
                PwNumberField(value: $values.loans.row(index).number("amount"))
              }
            }
          }
        }
        adjustments
        PeAmountList(rows: rows(result, format))
          .padding(.horizontal, 16)
          .padding(.vertical, 4)
          .border(palette.slate(200), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
        PwWarningLines(texts: warnings)
        if !values.error.isEmpty {
          Text(values.error).font(.web(14)).foregroundStyle(palette[.red(600)])
        }
      }
    }
  }

  @ViewBuilder
  private var adjustments: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(t("Additions and deductions")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
      if values.adjustments.isEmpty {
        Text(t("Bonuses, commissions, fines or other one-off amounts."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
      }
      // Each row known by its own id, as the web keys them (`key={a.id}`): an
      // amount being typed stays with its row when another row is removed.
      ForEach(Array(PwRows.keys(values.adjustments.map(\.json)).enumerated()), id: \.element) { row in
        PwAdjustmentRow(adjustment: $values.adjustments.row(row.offset)) {
          if values.adjustments.indices.contains(row.offset) { values.adjustments.remove(at: row.offset) }
        }
      }
      WebButton(t("Add an addition or deduction"), icon: .plus, variant: .outline, size: .sm) {
        values.adjustments.append(PwDraft(["id": .string(shortId()), "type": "addition", "amount": 0, "note": ""]))
      }
    }
  }

  /// A loan's line: a PIFSS share owed, or the loan with its amount and date (`Loan` when it is gone).
  private func loanLabel(_ loanId: String, _ format: CompanyFormat) -> String {
    guard let loan = model.one.record(.staffLoans, loanId) else { return t("Loan") }
    if let run = loan.text("payRunId"), !run.isEmpty {
      return t(
        "PIFSS share owed from {month}",
        ["month": PePayroll.formatPeriod(String(loan.str("date").prefix(7)), format)])
    }
    return t(
      "Loan of {amount} from {date}", ["amount": format.money(loan.num("amount")), "date": format.date(loan.str("date"))])
  }

  private func rows(_ line: PePayLine, _ format: CompanyFormat) -> [PeAmount] {
    var rows = PeAmountRows()
    rows.add(t("Basic salary"), format.money(line.basic))
    for allowance in line.allowances { rows.add(allowance.displayName, format.money(allowance.amount)) }
    if line.overtimePay > 0 { rows.add(t("Overtime"), format.money(line.overtimePay)) }
    if line.additions > 0 { rows.add(t("Additions"), format.money(line.additions)) }
    if line.absenceDeduction > 0 { rows.add(t("Unpaid days"), "−" + format.money(line.absenceDeduction)) }
    rows.add(t("Gross pay"), format.money(line.gross), strong: true)
    if line.pifssEmployee > 0 { rows.add(t("PIFSS – employee share"), "−" + format.money(line.pifssEmployee)) }
    if line.pifssOwed > 0 {
      rows.add(t("Owed by the employee, not covered by this month’s pay"), "+" + format.money(line.pifssOwed))
    }
    if line.loanDeduction > 0 { rows.add(t("Loan recovery"), "−" + format.money(line.loanDeduction)) }
    if line.otherDeductions > 0 { rows.add(t("Other deductions"), "−" + format.money(line.otherDeductions)) }
    rows.add(t("Net pay"), format.money(line.net), strong: true)
    if line.pifssEmployer > 0 { rows.add(t("PIFSS – employer share"), format.money(line.pifssEmployer), muted: true) }
    return rows.rows
  }
}

extension PwPayRunValues {
  /// `{ overtime, absentDays, adjustments, loans }` as typed (`updatePayLine`'s changes).
  var changes: PwPayRuns.LineChanges {
    PwPayRuns.LineChanges(
      overtime: (normal, restDay, holiday), absentDays: absent, adjustments: adjustments.map(\.json),
      loans: loans.map(\.json))
  }
}

/// Saving what is entered for one employee (`updatePayLine(run.id, line.id, changes)`).
@MainActor
enum PwPayLineSave {
  static func run(_ model: AppModel, run: JSONValue, values: Binding<PwPayRunValues>) async -> Bool {
    let v = values.wrappedValue
    values.wrappedValue.saving = true
    values.wrappedValue.error = ""
    defer { values.wrappedValue.saving = false }
    // A pay date just chosen is saved first: the line is saved into the run with it.
    await PwPayDateSaving.finished()
    let runId = run.rid
    let id = v.lineId
    let changes = v.changes
    let name = run.list("lines").first { $0.rid == id }.map { localName($0.str("name"), $0.text("nameAr")) } ?? ""
    return await PwSave.run(
      model, success: t("Pay of {name} updated", ["name": name]), failed: { values.wrappedValue.error = $0 },
      { ctx in try PwPayRuns.updateLine(ctx, runId: runId, lineId: id, changes) }) != nil
  }
}

private struct PwAdjustmentRow: View {
  @Binding var adjustment: PwDraft
  let onRemove: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Field(t("Type")) {
        Select(
          selection: $adjustment.text("type"),
          options: [SelectOption("addition", t("Addition")), SelectOption("deduction", t("Deduction"))])
      }
      Field(t("Amount")) { PwNumberField(value: $adjustment.number("amount")) }
      Field(t("Note"), optional: true) { TextInput(text: $adjustment.text("note"), placeholder: t("Note")) }
      WebButton(t("Remove"), icon: .trash2, variant: .ghost, size: .sm, action: onRemove)
    }
    .padding(12)
    .modifier(InputChrome(focused: false))
  }
}

/// "Pay date" on a pay run that isn't paid yet, saved as it is chosen
/// (`updatePayRun(run.id, { payDate })`), approved or not.
struct PwPayDateCard: View {
  let run: JSONValue
  @Environment(AppModel.self) private var model

  var body: some View {
    Card {
      CardBody {
        Field(t("Pay date"), hint: t("Wages are due within 7 days of the end of the month (art. 56).")) {
          DateField(
            value: Binding(
              get: { run.str("payDate") },
              set: { day in
                if !day.isEmpty && day != run.str("payDate") { PwPayDateSaving.last = Task { await save(day) } }
              }),
            required: true)
        }
        .disabled(!PwKinds.can(PwKinds.payRun))
      }
    }
  }

  private func save(_ day: String) async {
    let id = run.rid
    await PwSave.run(model) { ctx in try PwPayRuns.updateRun(ctx, id: id, payDate: day) }
  }
}

/// A pay date on its way to being saved. The web's saves run one after the
/// other; here, one started before the pay date is in reads the run without it.
@MainActor
enum PwPayDateSaving {
  static var last: Task<Void, Never>?

  /// Returns once the pay date last chosen is saved (or refused).
  static func finished() async {
    if let saving = last { await saving.value }
  }
}

/// What the approval's confirmation points out (`approve` of run.tsx): PIFSS
/// shares the month's pay doesn't cover, and staff whose leave before they
/// were added here isn't known.
private struct PwApproveNotes: View {
  let run: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let texts = notes
    if !texts.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(0..<texts.count, id: \.self) { index in
          Text(texts[index]).font(.web(14)).foregroundStyle(palette[.amber(800)])
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
  }

  private var notes: [String] {
    let one = model.one
    let format = one.format
    let p = one.pePrecision
    let rules = run["rules"] ?? .object([:])
    let pifssRules = PePayRun(run).rules
    var out: [String] = []
    for line in run.list("lines") {
      let worked = PePayLine(PwPayRuns.previewLine(line, rules: rules, precision: p, PwPayRuns.LineChanges()))
      for warning in PePayroll.warnings(worked, pifssRules, p) {
        if case .pifssOwed = warning { out.append(PePayroll.warningText(warning, format)) }
      }
    }
    let inRun = Set(run.list("lines").map { $0.str("employeeId") })
    let needing = PeLeave.needingOpening(one.peEmployees.filter { inRun.contains($0.id) }, one.peLeaveRecords)
    let noOpening = needing.filter { $0.leaveOpening == nil }.count
    let unconfirmed = needing.filter { $0.leaveOpening.map { !$0.confirmed } ?? false }.count
    if noOpening > 0 {
      out.append(
        tp(
          noOpening,
          "{count} employee has no opening leave balance: their leave is counted from their hire date.",
          "{count} employees have no opening leave balance: their leave is counted from their hire date."))
    }
    if unconfirmed > 0 {
      out.append(
        tp(
          unconfirmed,
          "{count} employee in this pay run has leave brought forward that isn’t confirmed: their leave provision counts from the import date, with 0 days before it.",
          "{count} employees in this pay run have leave brought forward that isn’t confirmed: their leave provision counts from the import date, with 0 days before it."
        ))
    }
    return out
  }
}

/// Recording the salaries as paid.
private struct PwPayRunPayment: View {
  let run: JSONValue
  @Binding var values: PwPayRunValues
  let onDone: () -> Void
  @Environment(AppModel.self) private var model

  var body: some View {
    let one = model.one
    let totals = PePayroll.totals(PePayRun(run).lines, one.pePrecision)
    VStack(alignment: .leading, spacing: 16) {
      Field(t("Amount")) { Text(one.format.money(totals.net)).font(.web(16, .semibold)) }
      Field(t("Payment date")) { DateField(value: $values.paidOn) }
      Field(t("Paid from")) { Select(selection: $values.account, options: PwAccounts.cash(one)) }
      HStack {
        WebButton(t("Cancel"), variant: .outline, action: onDone)
        WebButton(t("Record payment"), loading: values.saving) { Task { await pay() } }
      }
    }
  }

  private func pay() async {
    // A date still being typed is used first, as the web's click leaves its field.
    DateFieldTyping.use()
    values.saving = true
    defer { values.saving = false }
    let id = run.rid
    let day = values.paidOn
    let bank = values.account.isEmpty ? nil : values.account
    let text = PwText.app
    let month = PePayroll.formatPeriod(run.str("period"), model.one.format)
    guard
      await PwSave.run(
        model, success: t("Salaries for {month} paid", ["month": month]),
        { ctx in try PwPayRuns.pay(ctx, id: id, date: day, bankAccountId: bank, text: text) }) != nil
    else { return }
    onDone()
  }
}

/// Sending a draft for the Super Admin's approval, with a note.
private struct PwAskApproval: View {
  let run: JSONValue
  @Binding var values: PwPayRunValues
  let onDone: () -> Void
  @Environment(AppModel.self) private var model

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Field(t("Note for the Super Admin"), optional: true) { TextInput(text: $values.note) }
      HStack {
        WebButton(t("Cancel"), variant: .outline, action: onDone)
        WebButton(t("Ask for approval"), loading: values.saving) { Task { await ask() } }
      }
    }
  }

  private func ask() async {
    values.saving = true
    defer { values.saving = false }
    let id = run.rid
    let typed = values.note
    let link = model.one.pwLink
    let name = model.session?.user.fullName ?? model.session?.user.email ?? ""
    let text = PwText.app
    guard
      await PwSave.run(
        model, success: t("Sent for the Super Admin’s approval"),
        { ctx in try PwApprovals.request(ctx, runId: id, note: typed, byName: name, link: link, text: text) }) != nil
    else { return }
    onDone()
  }
}

/// "Other deductions go to": the account a draft pay run's fines and recoveries are posted to.
struct PwDeductionAccountCard: View {
  let run: JSONValue
  let amount: Double
  @Environment(AppModel.self) private var model

  var body: some View {
    let one = model.one
    let accounts = one.records(.accounts)
    let fallback = one.company.flatMap { company in
      PwLedger.otherDeductionsDefault(accounts, settings: one.pePayrollSettings.raw ?? .object([:]), company: company)
    }
    let label = { (account: JSONValue) in
      [account.str("code"), localName(account.str("name"), account.text("nameAr"))].joined(separator: " ")
    }
    let options =
      [SelectOption("", fallback.map(label) ?? t("Default account"))]
      + accounts.filter { !$0.flag("archived") && $0.rid != fallback?.rid }
      .sorted { $0.str("code").compare($1.str("code"), options: .numeric) == .orderedAscending }
      .map { SelectOption($0.rid, label($0)) }
    Card {
      CardBody {
        Field(
          t("Other deductions go to"),
          hint: t("Fines and recoveries of {amount} this month.", ["amount": one.format.money(amount)])
        ) {
          Select(
            selection: Binding(
              get: { run.text("deductionAccountId") ?? "" },
              // The account already chosen, picked again, saves nothing (the web's select says nothing then).
              set: { value in if value != (run.text("deductionAccountId") ?? "") { Task { await save(value) } } }),
            options: options)
        }
        .disabled(!PwKinds.can(PwKinds.payRun))
      }
    }
  }

  private func save(_ value: String) async {
    let id = run.rid
    let chosen: String? = value.isEmpty ? nil : value
    await PwSave.run(model, { ctx in try PwPayRuns.updateRun(ctx, id: id, deductionAccountId: .some(chosen)) })
  }
}

/// A pay line's notes from the leave records, in the draft editor and the read-only line alike.
@MainActor
enum PwPayLineTexts {
  /// `lineLeave(line)`: leave without pay, or at part pay, from the leave records.
  static func leave(_ line: JSONValue, _ format: CompanyFormat) -> [String] {
    let calendarLeave = line.obj("calendarLeave")
    let calendar = calendarLeave != nil || line.str("leaveBasis") == "calendar"
    let unpaid = calendarLeave?.num("unpaidDays") ?? line.num("unpaidLeaveDays")
    let reduced = calendarLeave?.list("reducedPay") ?? line.list("reducedPay")
    // Days at reduced pay may be a company's reason paid in part, not only sick leave.
    let partPaid =
      calendar
      && line.list("leaveDetail").contains { $0.num("percent") > 0 && $0.num("percent") < 100 }
    var out: [String] = []
    if unpaid > 0 {
      out.append(
        calendar
          ? t("From leave records: {days} calendar days without pay.", ["days": format.quantity(unpaid)])
          : t("From leave records: {days} working days without pay.", ["days": format.quantity(unpaid)]))
    }
    for r in reduced {
      let vars = ["days": format.quantity(r.num("days")), "percent": format.percent(r.num("percent"))]
      if partPaid {
        out.append(t("From leave records: {days} calendar days at {percent} pay.", vars))
      } else if calendar {
        out.append(t("From leave records: {days} calendar days of sick leave at {percent} pay.", vars))
      } else {
        out.append(t("From leave records: {days} working days of sick leave at {percent} pay.", vars))
      }
    }
    return out
  }

}
