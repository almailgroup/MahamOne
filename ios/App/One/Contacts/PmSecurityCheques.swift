import MahamKit
import SwiftUI

// The security cheques register's writes (`src/apps/books/features/cheques/security-dialogs.tsx`
// and the register's row actions): a guarantee cheque added or changed,
// given back, cashed (it becomes a payment) or deleted when entered by
// mistake. One the company's rules keep for approvers is sent for
// confirmation instead.

/// The state of the security cheques' dialogs.
@MainActor
@Observable
final class PmSecurityState {
  /// The cheque whose actions are shown.
  var selected: JSONValue?
  /// The cheque being added or changed (`isNew` for a new one).
  var draft: JSONValue?
  var isNew = false
  var givingBack: JSONValue?
  var cashing: JSONValue?
  var date = ""
  var clientId: String?
  var applyToOpen = true
  var busy = false
  var confirm: DcConfirm?
  /// The register's tab the payment of a cheque just cashed joined (`onCashed`), until the register shows it.
  var cashedTab: String?
}

/// "Add security cheque", once they can be saved here.
struct PmAddSecurityButton: View {
  let state: PmSecurityState
  @Environment(AppModel.self) private var model

  var body: some View {
    if PmUI.security && PmUI.edits(model) {
      WebButton(t("Add security cheque"), icon: .plus, haptic: .press) { add() }
    }
  }

  private func add() {
    guard let companyId = model.one.companyId else { return }
    let currency = model.one.company?["currency"] ?? "KWD"
    Task { @MainActor in
      do {
        let draft = try await model.one.write { ctx in
          PmCheques.createSecurityCheque(ctx, companyId: companyId, [("currency", currency)])
        }
        state.isNew = true
        state.draft = draft
      } catch {
        PmUI.fail(model, error)
      }
    }
  }
}

/// The dialogs of the security cheques tab.
struct PmSecurityDialogs: ViewModifier {
  let state: PmSecurityState
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  func body(content: Content) -> some View {
    content
      .dcConfirm(confirmBinding)
      .webDialog(
        isPresented: shown(\.selected), title: t("Security cheque {number}", ["number": number(state.selected)]),
        description: amountLine(state.selected)
      ) {
        PmSecurityActionList(state: state)
      } footer: {
        WebButton(t("Close"), variant: .outline) { state.selected = nil }
      }
      .webDialog(
        isPresented: shown(\.draft),
        title: state.isNew ? t("Add security cheque") : t("Edit security cheque"),
        description: t("Kept off the books until it is cashed.")
      ) {
        PmSecurityForm(state: state)
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { state.draft = nil }
        WebButton(t("Save cheque"), loading: state.busy) { save() }
      }
      .webDialog(
        isPresented: shown(\.givingBack),
        title: state.givingBack?.str("direction") == "out" ? t("Cheque given back to us") : t("Give the cheque back"),
        description: amountLine(state.givingBack)
      ) {
        Field(t("Date")) { DateField(value: dateBinding, required: true) }
      } footer: {
        WebButton(t("Close"), variant: .outline) { state.givingBack = nil }
        WebButton(t("Give back"), loading: state.busy) { giveBack() }
      }
      .webDialog(
        isPresented: shown(\.cashing), title: t("Cash security cheque"), description: amountLine(state.cashing)
      ) {
        PmCashFields(state: state)
      } footer: {
        WebButton(t("Close"), variant: .outline) { state.cashing = nil }
        WebButton(t("Cash cheque"), loading: state.busy) { cash() }
      }
  }

  private func shown(_ key: ReferenceWritableKeyPath<PmSecurityState, JSONValue?>) -> Binding<Bool> {
    let state = self.state
    return Binding(get: { state[keyPath: key] != nil }, set: { if !$0 { state[keyPath: key] = nil } })
  }

  private var confirmBinding: Binding<DcConfirm?> {
    Binding(get: { state.confirm }, set: { state.confirm = $0 })
  }

  private var dateBinding: Binding<String> {
    Binding(get: { state.date }, set: { state.date = $0 })
  }

  private func number(_ cheque: JSONValue?) -> String { cheque?.str("number") ?? "" }

  /// "Cheque 555001 · KD 2,000.000".
  private func amountLine(_ cheque: JSONValue?) -> String {
    guard let cheque else { return "" }
    let amount = model.one.format.money(cheque.num("amount"), cheque.text("currency"))
    return t("Cheque {number} · {amount}", ["number": cheque.str("number"), "amount": amount])
  }

  /// A change the company's rules keep for approvers, sent for confirmation instead.
  private func sendForConfirmation(_ ask: PmChequeAsk, done: String) async -> Bool {
    let link = model.one.writeLink
    let tr = PmUI.words
    do {
      try await model.one.write { ctx in
        try PmChequeApprovals.requestConfirmation(ctx, ask, byName: ctx.userName, link: link, tr: tr)
      }
      model.confirm(done)
      return true
    } catch {
      PmUI.fail(model, error)
      return false
    }
  }

  private func save() {
    guard let draft = state.draft, !state.busy else { return }
    state.busy = true
    let isNew = state.isNew
    let link = model.one.writeLink
    let trimmed = draft.str("number").trimmingCharacters(in: .whitespacesAndNewlines)
    Task { @MainActor in
      defer { state.busy = false }
      do {
        try await model.one.write { ctx in try PmCheques.saveSecurity(ctx, draft, link: link) }
        model.confirm(
          isNew
            ? t("Security cheque {number} recorded", ["number": trimmed])
            : t("Security cheque {number} updated", ["number": trimmed]))
        state.draft = nil
      } catch let wait as PmChequeConfirmationRequired {
        let done = t("Sent for confirmation. It is recorded once an approver confirms it.")
        if await sendForConfirmation(wait.ask, done: done) { state.draft = nil }
      } catch {
        PmUI.fail(model, error)
      }
    }
  }

  private func giveBack() {
    guard let cheque = state.givingBack, !state.busy else { return }
    state.busy = true
    let id = cheque.rid
    let date = state.date
    Task { @MainActor in
      defer { state.busy = false }
      do {
        try await model.one.write { ctx in try PmCheques.returnSecurity(ctx, id: id, date: date) }
        model.confirm(t("Security cheque {number} given back", ["number": cheque.str("number")]))
        state.givingBack = nil
      } catch {
        PmUI.fail(model, error)
      }
    }
  }

  private func cash() {
    guard let cheque = state.cashing, !state.busy else { return }
    state.busy = true
    let id = cheque.rid
    let input = PmCheques.cashInput(date: state.date, clientId: state.clientId, applyToOpen: state.applyToOpen)
    let link = model.one.writeLink
    let tr = PmUI.words
    let joined = cheque.str("direction") == "out" ? "issued" : "received"
    Task { @MainActor in
      defer { state.busy = false }
      do {
        let payment = try await model.one.write { ctx in
          try PmCheques.cashSecurity(ctx, id: id, input: input, link: link, tr: tr)
        }
        model.confirm(
          t(
            "Security cheque {number} cashed as payment {payment}",
            ["number": cheque.str("number"), "payment": payment.str("number")]))
        state.cashing = nil
        // `onCashed`: the register, on the cheques received (or issued) the payment joined; only the
        // tab changes (`setView({ tab })`), not the filter as a link to the register would.
        state.cashedTab = joined
      } catch let wait as PmChequeConfirmationRequired {
        let done = t("Sent for confirmation. It is recorded once an approver confirms it.")
        if await sendForConfirmation(wait.ask, done: done) { state.cashing = nil }
      } catch {
        PmUI.fail(model, error)
      }
    }
  }
}

/// What can be done with a security cheque: cash it, give it back, change it, delete it, or open its payment.
struct PmSecurityActionList: View {
  let state: PmSecurityState
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let cheque = state.selected ?? .null
    let held = cheque.str("status") == "held"
    let given = cheque.str("direction") == "out"
    VStack(alignment: .leading, spacing: 8) {
      CtDetailRows(rows: rows(cheque))
      if held && PmUI.security && PmUI.edits(model) {
        WebButton(t("Mark cashed"), icon: .banknote, variant: .outline) { startCash(cheque) }
        WebButton(given ? t("Mark given back to us") : t("Give back to the drawer"), icon: .undo2, variant: .outline) {
          startGiveBack(cheque)
        }
        WebButton(t("Edit"), icon: .pencil, variant: .outline) {
          state.selected = nil
          state.isNew = false
          state.draft = cheque
        }
        WebButton(t("Delete"), icon: .trash2, variant: .danger) { remove(cheque) }
      }
      if let paymentId = cheque.text("paymentId") {
        WebButton(t("Open the payment"), icon: .externalLink, variant: .outline) {
          state.selected = nil
          router.push(.payment(given ? .made : .received, id: paymentId))
        }
      }
    }
  }

  private func rows(_ cheque: JSONValue) -> [CtRow] {
    let format = model.one.format
    var rows: [CtRow] = []
    rows.append(CtRow(t("Status"), t(StatusMeta.securityCheque(cheque.str("status")).label)))
    rows.append(CtRow(cheque.str("direction") == "out" ? t("Vendor") : t("Client"), model.one.contactName(cheque.text("clientId"))))
    rows.append(CtRow(cheque.str("direction") == "out" ? t("Held by") : t("Drawer"), cheque.str("drawer")))
    rows.append(CtRow(t("Bank"), CtCheques.bankName(cheque.str("bank"))))
    rows.append(CtRow(t("Cheque date"), cheque.text("date").map { format.date($0) } ?? t("Undated")))
    rows.append(CtRow(t("Purpose"), cheque.str("purpose")))
    rows.append(CtRow(t("Notes"), cheque.str("notes"), multiline: true))
    return rows
  }

  private func startCash(_ cheque: JSONValue) {
    state.selected = nil
    state.date = ISODates.today()
    state.clientId = cheque.text("clientId")
    state.applyToOpen = true
    state.cashing = cheque
  }

  private func startGiveBack(_ cheque: JSONValue) {
    state.selected = nil
    state.date = ISODates.today()
    state.givingBack = cheque
  }

  private func remove(_ cheque: JSONValue) {
    state.selected = nil
    let id = cheque.rid
    let number = cheque.str("number")
    state.confirm = DcConfirm(
      title: t("Delete security cheque {number}?", ["number": number]),
      description: t("Use this only for a cheque entered by mistake."), confirmLabel: t("Delete"), danger: true
    ) {
      Task { @MainActor in
        let link = model.one.writeLink
        let tr = PmUI.words
        do {
          try await model.one.write { ctx in try PmCheques.deleteSecurity(ctx, id: id, link: link) }
          model.confirm(t("Security cheque {number} deleted", ["number": number]), haptic: .delete)
        } catch let wait as PmChequeConfirmationRequired {
          do {
            try await model.one.write { ctx in
              try PmChequeApprovals.requestConfirmation(ctx, wait.ask, byName: ctx.userName, link: link, tr: tr)
            }
            model.confirm(t("Sent for confirmation"), haptic: .send)
          } catch {
            PmUI.fail(model, error)
          }
        } catch {
          PmUI.fail(model, error)
        }
      }
    }
  }
}

/// A security cheque's fields (`SecurityChequeDialog`).
struct PmSecurityForm: View {
  let state: PmSecurityState
  @Environment(AppModel.self) private var model

  var body: some View {
    let draft = state.draft ?? .null
    let given = draft.str("direction") == "out"
    VStack(alignment: .leading, spacing: 16) {
      if state.isNew {
        Segmented(
          selection: directionBinding,
          options: [SegmentOption("in", t("Received from someone")), SegmentOption("out", t("Given to someone"))],
          small: true)
      }
      Field(given ? t("Vendor") : t("Client"), optional: true) {
        Combobox(
          selection: contactBinding,
          options: PmUI.parties(model.one, out: given, chosen: draft.str("clientId")),
          placeholder: t("Choose a contact…"), searchPlaceholder: given ? t("Search vendors…") : t("Search clients…"))
      }
      Field(given ? t("Held by") : t("Drawer")) {
        DcTextField(
          text: field("drawer"), placeholder: given ? t("Who holds the cheque") : t("Who signed the cheque"))
      }
      Field(t("Cheque number")) {
        DcTextField(text: field("number"), keyboard: .numberPad, leftToRight: true)
      }
      Field(t("Bank")) {
        PmBankSelect(value: field("bank"))
      }
      Field(t("Amount")) {
        DcAmountField(value: amountBinding)
      }
      Field(t("Currency")) {
        Select(selection: field("currency"), options: DcOptions.currencies())
      }
      Field(t("Cheque date"), hint: t("Security cheques are often undated."), optional: true) {
        DateField(value: dateBinding)
      }
      if !given {
        Field(
          t("Drawer’s Civil ID"), error: civilError(draft) ? t("Check the Civil ID number: it has 12 digits.") : nil,
          optional: true
        ) {
          DcTextField(text: field("drawerCivilId"), keyboard: .numberPad, leftToRight: true)
        }
      }
      Field(t("Purpose")) {
        DcTextField(text: field("purpose"), placeholder: t("Rent deposit, shop 4"))
      }
      Field(t("Notes"), optional: true) {
        DcTextArea(text: field("notes"), lines: 2)
      }
    }
    // `maxLength={14}`: cut once it is kept, so the field shows the cut too.
    .onChange(of: draft.str("drawerCivilId")) { _, civil in
      if let cut = PmUI.civilIdCut(civil) { edit { $0.set("drawerCivilId", .string(cut)) } }
    }
  }

  private func civilError(_ draft: JSONValue) -> Bool {
    let civil = draft.str("drawerCivilId").filter { !$0.isWhitespace }
    return !civil.isEmpty && !Kuwait.isValidCivilId(civil)
  }

  private func edit(_ change: (inout JSONValue) -> Void) {
    guard var draft = state.draft else { return }
    change(&draft)
    state.draft = draft
  }

  private func field(_ key: String) -> Binding<String> {
    Binding<String>(
      get: { state.draft?.str(key) ?? "" },
      set: { text in edit { $0.set(key, .string(text)) } })
  }

  private var amountBinding: Binding<Double> {
    Binding<Double>(get: { state.draft?.num("amount") ?? 0 }, set: { value in edit { $0.set("amount", .number(value)) } })
  }

  /// "" is no date (`null`).
  private var dateBinding: Binding<String> {
    Binding<String>(
      get: { state.draft?.str("date") ?? "" },
      set: { date in edit { $0.set("date", date.isEmpty ? JSONValue.null : JSONValue.string(date)) } })
  }

  private var directionBinding: Binding<String> {
    Binding<String>(
      get: { state.draft?.str("direction") ?? "in" },
      set: { direction in
        edit { draft in
          draft.set("direction", .string(direction))
          draft.set("clientId", .null)
        }
      })
  }

  /// A contact picked fills in the drawer and their Civil ID when those are empty.
  private var contactBinding: Binding<String?> {
    let one = model.one
    return Binding<String?>(
      get: { state.draft?.text("clientId") },
      set: { picked in
        let contact = picked.flatMap { one.record(.clients, $0) }
        edit { draft in
          draft.set("clientId", picked.map { JSONValue.string($0) } ?? JSONValue.null)
          if draft.str("drawer").isEmpty { draft.set("drawer", .string(contact?.str("name") ?? "")) }
          if draft.str("drawerCivilId").isEmpty, let civil = contact?.text("civilId") {
            draft.set("drawerCivilId", .string(civil))
          }
        }
      })
  }
}

/// When it is cashed, for whom, and whether it pays the open documents.
struct PmCashFields: View {
  let state: PmSecurityState
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let cheque = state.cashing ?? .null
    let given = cheque.str("direction") == "out"
    VStack(alignment: .leading, spacing: 16) {
      Text(
        given
          ? t("The cheque becomes a payment made and waits in the register until it clears.")
          : t(
            "The cheque becomes a payment received, deposited on this date, and waits in the register until it clears."
          )
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(600))
      Field(t("Date")) { DateField(value: dateBinding, required: true) }
      if cheque.text("clientId") == nil {
        Field(given ? t("Vendor") : t("Client")) {
          Combobox(
            selection: contactBinding, options: PmUI.parties(model.one, out: given, chosen: state.clientId ?? ""),
            placeholder: t("Choose a contact…"), searchPlaceholder: given ? t("Search vendors…") : t("Search clients…"))
        }
      }
      Switch(
        given ? t("Pay open bills, oldest first") : t("Pay open invoices, oldest first"),
        description: t("Anything left over stays as credit."), isOn: applyBinding)
    }
  }

  private var dateBinding: Binding<String> {
    Binding(get: { state.date }, set: { state.date = $0 })
  }

  private var contactBinding: Binding<String?> {
    Binding(get: { state.clientId }, set: { state.clientId = $0 })
  }

  private var applyBinding: Binding<Bool> {
    Binding(get: { state.applyToOpen }, set: { state.applyToOpen = $0 })
  }
}
