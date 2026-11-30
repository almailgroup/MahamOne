import MahamKit
import SwiftUI

// The final settlement saved natively: the form filled in as the law and
// the records give it (`settlementDefaults`), posted on the leaving date
// with the employee marked as left, then paid from the bank, or reversed.

/// On the settlement page: the form for an employee without a live
/// settlement, the payment and the reversal for one with.
struct PwSettlementActions: View {
  let employeeId: String
  @Environment(AppModel.self) private var model

  var body: some View {
    if let settlement = live {
      PwSettlementRecordActions(settlement: settlement)
    } else if PwKinds.can(PwKinds.settlement), model.one.record(.employees, employeeId) != nil {
      PwSettlementFormCard(employeeId: employeeId)
    }
  }

  private var live: JSONValue? {
    model.one.records(.finalSettlements).first {
      $0.str("employeeId") == employeeId && $0.str("status") != "reversed"
    }
  }
}

/// `SettlementFormView`: the form starts from the employee's leaving date and
/// the reason on their record ("Other" or none is asked for), worked out as
/// the law and the records give it; a new date or reason works it out again,
/// keeping what was typed that isn't worked out.
private struct PwSettlementFormCard: View {
  let employeeId: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var form: PwSettlements.Form?
  @State private var setup: PwSettlements.Setup?
  /// The latest date or reason asked for: an older answer is dropped.
  @State private var asked = 0
  @State private var confirming = false
  @State private var busy = false
  @State private var error = ""

  var body: some View {
    let one = model.one
    if let employee = one.record(.employees, employeeId) {
      VStack(alignment: .leading, spacing: 24) {
        if let missing = PwSettlements.missingText(employee, text: PwText.app) {
          Card {
            VStack(alignment: .leading, spacing: 16) {
              Text(t(missing.message, missing.vars))
                .font(.web(14))
                .foregroundStyle(palette[.red(700)])
              if PwKinds.can(PwKinds.employee) {
                WebButton(t("Edit the employee"), variant: .outline) { router.push(.editEmployee(id: employeeId)) }
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
          }
        } else if let form {
          leaving(form)
          if form.reason.isEmpty {
            Card {
              Text(
                t(
                  "Choose the reason for leaving first: it decides the end-of-service indemnity and the notice pay."
                )
              )
              .font(.web(14))
              .foregroundStyle(palette.slate(600))
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(24)
            }
          } else if let setup {
            let figures = PwSettlements.figures(employee: employee, currency: one.format.currency, form, setup)
            indemnity(employee, form, figures)
            notice(form, setup)
            deductions(form, setup)
            totals(form, setup, figures)
          } else {
            Card { DataLoadingRow() }
          }
        } else {
          Card { DataLoadingRow() }
        }
      }
      .onAppear { start(employee) }
      .pwConfirm(
        $confirming, title: t("Post the final settlement?"),
        description: t(
          "{name} is marked as left on {date} and the settlement is posted to the books. You can reverse it while it is unpaid.",
          ["name": name, "date": one.format.date(form?.leavingDate ?? "")]),
        confirmLabel: t("Post settlement")
      ) { Task { await post() } }
    }
  }

  // MARK: Cards

  private func leaving(_ form: PwSettlements.Form) -> some View {
    PeCard(t("Leaving")) {
      Field(t("Leaving date")) {
        DateField(
          value: Binding(
            get: { form.leavingDate },
            set: { day in if !day.isEmpty { restart(day, self.form?.reason ?? "") } }), required: true)
      }
      Field(t("Reason"), error: form.reason.isEmpty ? t("Choose the reason for leaving.") : nil) {
        Select(
          selection: Binding(
            get: { form.reason },
            set: { reason in
              // The reason already chosen, picked again, changes nothing (the web's
              // select says nothing then): what was typed is not worked out afresh.
              guard reason != (self.form?.reason ?? form.reason) else { return }
              restart(self.form?.leavingDate ?? form.leavingDate, reason)
            }),
          options: [SelectOption("", t("Choose a reason"))]
            + PePeople.leavingReasons.map { SelectOption($0, PePeople.leavingReasonLabel($0)) })
      }
    }
  }

  private func indemnity(_ employee: JSONValue, _ form: PwSettlements.Form, _ figures: PwSettlements.Figures)
    -> some View
  {
    let format = model.one.format
    let insured = ["kuwaiti", "gcc"].contains(employee.str("category"))
    return PeCard(
      t("End-of-service indemnity"),
      description: figures.shareDenominator != nil
        ? t("Labour Law 6/2010, articles 51 and 53. An estimate, not legal advice.")
        : t("Domestic workers: one month’s wage for each year of service (Law 68/2015).")
    ) {
      PeFigureLine(label: t("Years of service"), value: format.quantity(PeMoney.jsRound(figures.years * 100) / 100))
      PeFigureLine(label: t("Monthly wage"), value: format.money(figures.eosWage))
      if let share = shareText(figures) {
        PeFigureLine(label: t("Share paid"), value: share)
      }
      if insured {
        Field(
          t("Covered by PIFSS contributions"),
          hint: t(
            "For staff insured with PIFSS, the employer pays only the difference over what its contributions already cover. Enter that amount to deduct it."
          )
        ) {
          PwNumberField(value: number(\.pifssOffset))
        }
      }
      Switch(
        t("Enter the indemnity myself"),
        isOn: Binding(
          get: { self.form?.indemnityOverride != nil },
          set: { on in self.form?.indemnityOverride = on ? figures.indemnity : nil }))
      if form.indemnityOverride != nil {
        Field(t("Indemnity")) {
          PwOptionalNumberField(
            value: Binding(
              get: { self.form?.indemnityOverride }, set: { self.form?.indemnityOverride = $0 ?? 0 }))
        }
      }
      Text(format.money(figures.indemnity))
        .font(.web(18, .semibold, tabular: true))
        .foregroundStyle(palette.slate(900))
    }
  }

  private func notice(_ form: PwSettlements.Form, _ setup: PwSettlements.Setup) -> some View {
    let format = model.one.format
    let month = PePayroll.formatPeriod(String(form.leavingDate.prefix(7)), format)
    return PeCard(t("Notice, leave and last salary")) {
      Field(
        t("Notice pay (months)"),
        hint: t(
          "When the employer ends an unlimited contract without notice: 3 months for monthly-paid staff, 1 for others (art. 44)."
        )
      ) {
        PwNumberField(value: number(\.noticeMonths))
      }
      Field(
        t("Unused leave (days)"),
        hint: t(
          "Balance on the leaving date: {days} days. Paid out on leaving (art. 73).",
          ["days": format.quantity(setup.leaveBalance)])
      ) {
        PwNumberField(value: number(\.leaveDays))
      }
      Field(
        t("Last salary (days)"),
        hint: setup.paidInRun != nil
          ? t("The {month} pay run already pays this month.", ["month": month])
          : t("Days worked in {month}.", ["month": month])
      ) {
        PwNumberField(value: number(\.lastSalaryDays))
          .disabled(setup.paidInRun != nil)
      }
    }
  }

  private func deductions(_ form: PwSettlements.Form, _ setup: PwSettlements.Setup) -> some View {
    let format = model.one.format
    return PeCard(t("Deductions")) {
      ForEach(0..<setup.loans.count, id: \.self) { index in
        let entry = setup.loans[index]
        let loanId = entry.loan.str("id")
        Field(
          t(
            "Loan of {amount} from {date}",
            ["amount": format.money(entry.loan.num("amount")), "date": format.date(entry.loan.str("date"))]),
          hint: t("Left on the loan: {amount}.", ["amount": format.money(entry.balance)])
        ) {
          PwNumberField(
            value: Binding(
              get: { self.form?.loans.first { $0.str("loanId") == loanId }?.num("amount") ?? 0 },
              set: { amount in
                guard let current = self.form else { return }
                self.form = PwSettlements.recovering(current, loanId: loanId, amount: amount)
              }))
        }
      }
      Field(t("Other deductions")) { PwNumberField(value: number(\.otherDeductions)) }
      Field(t("Reason for the deduction"), optional: true) { TextInput(text: text(\.deductionNote)) }
      Field(t("Notes"), optional: true) { PwTextArea(text: text(\.notes), minHeight: 64) }
    }
  }

  private func totals(_ form: PwSettlements.Form, _ setup: PwSettlements.Setup, _ figures: PwSettlements.Figures)
    -> some View
  {
    let format = model.one.format
    let last: PeSettlementSalary? = figures.lastDays.map { days in
      PeSettlementSalary(
        period: String(form.leavingDate.prefix(7)), days: days, daysInMonth: figures.lastDaysInMonth ?? 0, basic: 0,
        allowances: 0, gross: figures.lastGross, pifssEmployee: figures.lastPifssEmployee, pifssEmployer: 0)
    }
    let breakdown = PeSettlementFigures(
      indemnity: figures.indemnity, noticeMonths: form.noticeMonths, noticePay: figures.noticePay,
      leaveDays: form.leaveDays, leavePay: figures.leavePay, lastSalary: last, loanRecovery: figures.loanRecovery,
      otherDeductions: figures.otherDeductions, net: figures.net)
    return PeCard(t("Settlement")) {
      PeAmountList(rows: PeSettlementRows.rows(breakdown, format: format))
      if setup.provisions.eos > 0 || setup.provisions.leave > 0 {
        PeHint(
          t(
            "Releases {eos} of the end-of-service provision and {leave} of the leave provision; the difference is expensed.",
            ["eos": format.money(setup.provisions.eos), "leave": format.money(setup.provisions.leave)]))
      }
      if figures.net < 0 {
        Text(t("The deductions are more than what is due. Lower the loan recovery or other deductions."))
          .font(.web(14))
          .foregroundStyle(palette[.red(600)])
      }
      if !error.isEmpty {
        Text(error).font(.web(14)).foregroundStyle(palette[.red(600)])
      }
      WebButton(t("Post settlement"), loading: busy) {
        // A leaving date still being typed is used first, as the web's click
        // leaves its field. The figures are then worked out again for it:
        // posting is asked for once they show.
        DateFieldTyping.use()
        if self.setup != nil { confirming = true }
      }
      .disabled(figures.net < 0)
    }
  }

  // MARK: Working it out

  private var name: String { model.one.peEmployee(employeeId)?.displayName ?? "" }

  /// "In full", "Nothing", "Half" or "Two thirds" (`shareText`); nil for a domestic worker.
  private func shareText(_ figures: PwSettlements.Figures) -> String? {
    guard let numerator = figures.shareNumerator, let denominator = figures.shareDenominator else { return nil }
    if numerator == denominator { return t("In full") }
    if numerator == 0 { return t("Nothing") }
    if numerator * 2 == denominator { return t("Half") }
    return t("Two thirds")
  }

  private func number(_ path: WritableKeyPath<PwSettlements.Form, Double>) -> Binding<Double> {
    Binding<Double>(get: { form?[keyPath: path] ?? 0 }, set: { form?[keyPath: path] = $0 })
  }

  private func text(_ path: WritableKeyPath<PwSettlements.Form, String>) -> Binding<String> {
    Binding<String>(get: { form?[keyPath: path] ?? "" }, set: { form?[keyPath: path] = $0 })
  }

  /// The form as the web starts it: the employee's leaving date (today
  /// without one) and the reason on their record.
  private func start(_ employee: JSONValue) {
    guard form == nil else { return }
    let date = employee.text("leavingDate").flatMap { $0.isEmpty ? nil : $0 } ?? ISODates.today()
    restart(date, PwSettlements.knownReason(employee))
  }

  /// `start(date, reason, keep)`: what the law and the records give for the
  /// date and the reason, with what was typed and isn't worked out kept.
  private func restart(_ date: String, _ reason: String) {
    let keep = form
    asked += 1
    let generation = asked
    // The new date and reason show at once; the figures follow.
    if var shown = form {
      shown.leavingDate = date
      shown.reason = reason
      form = shown
    }
    guard !reason.isEmpty else {
      form = PwSettlements.start(nil, employeeId: employeeId, leavingDate: date, reason: "", keep: keep)
      return
    }
    // Nothing is worked out on the old date's records meanwhile.
    setup = nil
    let id = employeeId
    Task {
      let draft = await PwSave.read(model) { ctx in
        try PwSettlements.draft(ctx, employeeId: id, leavingDate: date, reason: reason)
      }
      guard generation == asked else { return }
      form = PwSettlements.start(draft, employeeId: id, leavingDate: date, reason: reason, keep: keep)
      setup = draft?.setup
    }
  }

  private func post() async {
    // Never while the figures are being worked out again for another date or reason.
    guard let input = form, !input.reason.isEmpty, setup != nil else { return }
    busy = true
    error = ""
    defer { busy = false }
    let text = PwText.app
    await PwSave.run(model, success: t("Final settlement posted"), failed: { error = $0 }) { ctx in
      try PwSettlements.post(ctx, input, text: text)
    }
  }
}

/// A posted settlement: paid from the bank, its payment undone, or reversed.
private struct PwSettlementRecordActions: View {
  let settlement: JSONValue
  @Environment(AppModel.self) private var model
  @State private var paying = false
  @State private var undoing = false
  @State private var date = ISODates.today()
  @State private var account = ""
  @State private var busy = false

  var body: some View {
    if PwKinds.can(PwKinds.settlement) {
      HStack(spacing: 8) {
        if settlement.str("status") == "posted" {
          WebButton(t("Record payment"), icon: .banknote, size: .sm) { paying = true }
          WebButton(t("Reverse"), icon: .rotateCcw, variant: .outline, size: .sm) { undoing = true }
        } else if settlement.str("status") == "paid" {
          WebButton(t("Undo payment"), icon: .undo2, variant: .outline, size: .sm) { undoing = true }
        }
      }
      .webDialog(isPresented: $paying, title: t("Pay the final settlement"), description: name) {
        VStack(alignment: .leading, spacing: 16) {
          Field(t("Amount")) { Text(model.one.format.money(settlement.num("net"))).font(.web(16, .semibold)) }
          Field(t("Payment date")) { DateField(value: $date) }
          Field(t("Paid from")) { Select(selection: $account, options: PwAccounts.cash(model.one)) }
        }
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { paying = false }
        WebButton(t("Record payment"), loading: busy) { Task { await pay() } }
      }
      .pwConfirm(
        $undoing, title: paid ? t("Undo the payment?") : t("Reverse the settlement?"),
        description: paid
          ? t("The payment entry is reversed and the settlement goes back to unpaid.")
          : t(
            "Its entry is reversed on the leaving date. The employee stays marked as left; you can prepare a new settlement."
          ),
        confirmLabel: paid ? t("Undo payment") : t("Reverse"), danger: true
      ) { Task { await reverse() } }
      .onAppear { account = PwAccounts.defaultCash(model.one) }
    }
  }

  private var paid: Bool { settlement.str("status") == "paid" }

  private var name: String { model.one.peEmployee(settlement.str("employeeId"))?.displayName ?? "" }

  private func pay() async {
    // A date still being typed is used first, as the web's click leaves its field.
    DateFieldTyping.use()
    busy = true
    defer { busy = false }
    let id = settlement.rid
    let day = date
    let bank = account.isEmpty ? nil : account
    let text = PwText.app
    guard
      await PwSave.run(
        model, success: t("Final settlement paid"),
        { ctx in try PwSettlements.pay(ctx, id: id, date: day, bankAccountId: bank, text: text) }) != nil
    else { return }
    paying = false
  }

  private func reverse() async {
    let id = settlement.rid
    let text = PwText.app
    let success = paid ? t("Payment undone") : t("Settlement reversed")
    await PwSave.run(model, success: success) { ctx in try PwSettlements.reverse(ctx, id: id, text: text) }
  }
}
