import MahamKit
import SwiftUI

// What a payment's page can do (`payments/detail.tsx` and
// `src/apps/books/features/cheques/action-dialogs.tsx`): its cheque deposited,
// cleared, returned, cancelled or replaced, and the payment deleted, with
// the web's dialogs and words. Saving goes through the ports of the web's
// cheque writes (MahamKit/Write/Payments).

/// A cheque action (`ChequeAction`).
enum PmChequeAction: String, Identifiable {
  case deposit, clear, returned, cancel, replace
  var id: String { rawValue }

  var label: String {
    switch self {
    case .deposit: t("Deposit at bank")
    case .clear: t("Mark cleared")
    case .returned: t("Mark returned")
    case .replace: t("Replace")
    case .cancel: t("Cancel cheque")
    }
  }

  var icon: Icon {
    switch self {
    case .deposit: .landmark
    case .clear: .circleCheck
    case .returned: .undo2
    case .replace: .`repeat`
    case .cancel: .ban
    }
  }

  /// `chequeActions(payment)`: what can be done with a cheque as it stands.
  static func available(_ payment: JSONValue) -> [PmChequeAction] {
    guard let cheque = payment.obj("cheque") else { return [] }
    let out = payment.str("direction") == "out"
    switch cheque.str("status") {
    case "held": return out ? [.clear, .returned, .replace, .cancel] : [.deposit, .clear, .returned, .replace, .cancel]
    case "deposited": return [.clear, .returned, .replace, .cancel]
    case "cleared": return [.returned]
    case "returned", "cancelled": return cheque.text("replacedById") == nil ? [.replace] : []
    default: return []
    }
  }
}

/// The state of a payment page's dialogs.
@MainActor
@Observable
final class PmChequeState {
  var action: PmChequeAction?
  var date = ""
  /// "" is no account chosen (the bank by default).
  var bankAccountId = ""
  var reasonChoice = PmCheques.returnReasons[0]
  var otherReason = ""
  var charge: Double = 0
  var reason = ""
  var amount: Double = 0
  var cheque: JSONValue = .object([:])
  var busy = false
  var confirm: DcConfirm?
  /// Deleting a cheque the rules keep for approvers: asked for instead, with a note.
  var asking: PmChequeAsk?
  var note = ""
}

extension PmChequeState {
  /// Opens an action's dialog for this payment's cheque, its fields as the
  /// website starts them (dates not before the payment or the deposit).
  func prepare(_ action: PmChequeAction, payment: JSONValue) {
    let today = ISODates.today()
    let notBefore = { (earliest: String) in today < earliest ? earliest : today }
    let cheque = payment.obj("cheque") ?? .object([:])
    bankAccountId = cheque.str("bankAccountId")
    charge = 0
    reason = ""
    otherReason = ""
    reasonChoice = PmCheques.returnReasons[0]
    switch action {
    case .clear:
      date = notBefore(cheque.text("depositedOn") ?? payment.str("date"))
    case .replace:
      date = notBefore(payment.str("date"))
      amount = payment.num("amount")
      var patch: DcPatch = [
        ("bank", cheque["bank"] ?? ""), ("drawer", cheque["drawer"] ?? ""), ("date", .string(today)),
      ]
      if let civil = cheque["drawerCivilId"] { patch.append(("drawerCivilId", civil)) }
      self.cheque = PmPayments.newCheque(today: today, patch)
    default:
      date = notBefore(payment.str("date"))
    }
    self.action = action
  }
}

/// The page's buttons: the cheque's actions and Delete.
struct PmPaymentActions: View {
  let payment: JSONValue
  let state: PmChequeState
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let actions = PmChequeAction.available(payment)
    if PmUI.edits(model) {
      if !actions.isEmpty && PmUI.cheques {
        DropdownMenu(name: t("Cheque"), grouped: true, icon: .walletCards) {
          HStack(spacing: 6) {
            Text(t("Cheque"))
            IconView(.moreHorizontal, size: 16)
          }
          .foregroundStyle(palette.slate(700))
          .padding(.horizontal, 8)
        } items: {
          ForEach(actions) { action in
            DropdownItem(action.label, icon: action.icon, danger: action == .returned || action == .cancel) {
              open(action)
            }
          }
        }
      }
      if PmUI.deletes && PmPayments.canDelete(payment) {
        WebButton(t("Delete"), icon: .trash2, variant: .outline, size: .sm) { remove() }
      }
    }
  }

  private var today: String { ISODates.today() }

  /// The later of today and `earliest`.
  private func notBefore(_ earliest: String) -> String { today < earliest ? earliest : today }

  private func open(_ action: PmChequeAction) {
    state.prepare(action, payment: payment)
  }

  private func remove() {
    let out = payment.str("direction") == "out"
    let files = model.one.records(.attachments).contains { $0.str("ownerId") == payment.rid }
    let first =
      out
      ? t("Bills it was applied to will show the amount as unpaid again.")
      : t("Invoices it was applied to will show the amount as unpaid again.")
    let description = [first, files ? t("Its attached files are deleted with it.") : ""]
      .filter { !$0.isEmpty }.joined(separator: " ")
    let id = payment.rid
    state.confirm = DcConfirm(
      title: t("Delete payment {number}?", ["number": payment.str("number")]), description: description,
      confirmLabel: t("Delete"), danger: true
    ) {
      Task { @MainActor in
        let link = model.one.writeLink
        do {
          try await model.one.write { ctx in try PmPayments.deletePayment(ctx, id: id, link: link) }
          model.confirm(t("Payment deleted"), haptic: .delete)
          router.leave(to: .payments(out ? .made : .received))
        } catch let wait as PmChequeConfirmationRequired {
          state.note = ""
          state.asking = wait.ask
        } catch {
          PmUI.fail(model, error)
        }
      }
    }
  }
}

/// The dialogs of a payment's page (and of the register's rows).
struct PmChequeDialogs: ViewModifier {
  let payment: JSONValue?
  let state: PmChequeState
  /// The payment's page opens the new payment once a cheque is replaced (`onReplaced`); the register stays.
  var opensReplacement = true
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  func body(content: Content) -> some View {
    content
      .dcConfirm(confirmBinding)
      .webDialog(isPresented: shown(.deposit), title: t("Deposit cheque"), description: subtitle) {
        PmDepositFields(payment: payment ?? .null, state: state)
      } footer: {
        footer(t("Deposit at bank"), danger: false) { deposit() }
      }
      .webDialog(isPresented: shown(.clear), title: t("Mark cheque cleared"), description: subtitle) {
        PmClearFields(payment: payment ?? .null, state: state)
      } footer: {
        footer(t("Mark cleared"), danger: false) { clear() }
      }
      .webDialog(isPresented: shown(.returned), title: t("Mark cheque returned"), description: subtitle) {
        PmReturnFields(payment: payment ?? .null, state: state)
      } footer: {
        footer(t("Mark returned"), danger: true) { returned() }
      }
      .webDialog(isPresented: shown(.cancel), title: t("Cancel cheque"), description: subtitle) {
        PmCancelFields(payment: payment ?? .null, state: state)
      } footer: {
        footer(t("Cancel cheque"), danger: true) { cancel() }
      }
      .webDialog(isPresented: shown(.replace), title: t("Replace cheque"), description: subtitle) {
        PmReplaceFields(payment: payment ?? .null, state: state)
      } footer: {
        footer(t("Record new cheque"), danger: false) { replace() }
      }
      .webDialog(
        isPresented: askingShown, title: t("Send for confirmation"),
        description: t("Deleting this cheque waits for an approver. It stays as it is until they confirm it.")
      ) {
        Field(t("Note for the approver"), optional: true) {
          DcTextArea(text: noteBinding, lines: 3)
        }
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { state.asking = nil }
        WebButton(t("Send for confirmation"), icon: .send, loading: state.busy) { sendDelete() }
      }
  }

  @ViewBuilder
  private func footer(_ label: String, danger: Bool, _ action: @escaping () -> Void) -> some View {
    WebButton(t("Close"), variant: .outline) { state.action = nil }
    WebButton(label, variant: danger ? .danger : .primary, loading: state.busy) { action() }
  }

  private var subtitle: String {
    guard let payment else { return "" }
    return PmUI.chequeTitle(payment, format: model.one.format)
  }

  private var number: String { payment?.obj("cheque")?.str("number") ?? "" }

  private func shown(_ action: PmChequeAction) -> Binding<Bool> {
    Binding(get: { state.action == action }, set: { if !$0 { state.action = nil } })
  }

  private var confirmBinding: Binding<DcConfirm?> {
    Binding(get: { state.confirm }, set: { state.confirm = $0 })
  }

  private var askingShown: Binding<Bool> {
    Binding(get: { state.asking != nil }, set: { if !$0 { state.asking = nil } })
  }

  private var noteBinding: Binding<String> {
    Binding(get: { state.note }, set: { state.note = $0 })
  }

  private var chosenAccount: String? { state.bankAccountId.isEmpty ? nil : state.bankAccountId }

  /// Runs one action; its toast once saved, the web's words when refused.
  private func run(_ done: String, _ body: @escaping (WriteContext, I18n.Translator) throws -> Void) {
    guard !state.busy else { return }
    state.busy = true
    let tr = PmUI.words
    Task { @MainActor in
      defer { state.busy = false }
      do {
        try await model.one.write { ctx in try body(ctx, tr) }
        model.confirm(done)
        state.action = nil
      } catch {
        PmUI.fail(model, error)
      }
    }
  }

  private func deposit() {
    guard let id = payment?.rid else { return }
    let date = state.date
    let account = chosenAccount
    run(t("Cheque {number} deposited", ["number": number])) { ctx, _ in
      try PmCheques.deposit(ctx, paymentId: id, date: date, bankAccountId: account)
    }
  }

  private func clear() {
    guard let id = payment?.rid else { return }
    let date = state.date
    let account = chosenAccount
    run(t("Cheque {number} cleared", ["number": number])) { ctx, tr in
      try PmCheques.clear(ctx, paymentId: id, date: date, bankAccountId: account, tr: tr)
    }
  }

  private func returned() {
    guard let id = payment?.rid else { return }
    let date = state.date
    let reason =
      state.reasonChoice == "__other"
      ? state.otherReason.trimmingCharacters(in: .whitespacesAndNewlines) : t(state.reasonChoice)
    let charge = state.charge
    let account = chosenAccount
    run(t("Cheque {number} marked as returned", ["number": number])) { ctx, tr in
      try PmCheques.returnCheque(
        ctx, paymentId: id, date: date, reason: reason, charge: charge, chargeAccountId: account, tr: tr)
    }
  }

  private func cancel() {
    guard let id = payment?.rid else { return }
    let date = state.date
    let reason = state.reason
    run(t("Cheque {number} cancelled", ["number": number])) { ctx, tr in
      try PmCheques.cancel(ctx, paymentId: id, date: date, reason: reason, tr: tr)
    }
  }

  private func replace() {
    guard let payment, !state.busy else { return }
    state.busy = true
    let id = payment.rid
    let input: JSONValue = ["date": .string(state.date), "amount": .number(state.amount), "cheque": state.cheque]
    let link = model.one.writeLink
    let tr = PmUI.words
    let direction = CtPayments.direction(payment)
    let opens = opensReplacement
    Task { @MainActor in
      defer { state.busy = false }
      do {
        let made = try await model.one.write { ctx in
          try PmCheques.replace(ctx, paymentId: id, input: input, link: link, tr: tr)
        }
        model.confirm(
          t(
            "Cheque {number} recorded as payment {payment}",
            ["number": made.obj("cheque")?.str("number") ?? "", "payment": made.str("number")]))
        state.action = nil
        if opens { router.push(.payment(direction, id: made.rid)) }
      } catch let wait as PmChequeConfirmationRequired {
        // The new cheque waits for an approver; the current one stays as it is until then.
        do {
          try await model.one.write { ctx in
            try PmChequeApprovals.requestConfirmation(ctx, wait.ask, byName: ctx.userName, link: link, tr: tr)
          }
          model.confirm(t("Sent for confirmation. The cheque is recorded once an approver confirms it."), haptic: .send)
          state.action = nil
        } catch {
          PmUI.fail(model, error)
        }
      } catch {
        PmUI.fail(model, error)
      }
    }
  }

  private func sendDelete() {
    guard let ask = state.asking, !state.busy else { return }
    state.busy = true
    let note = state.note
    let link = model.one.writeLink
    let tr = PmUI.words
    Task { @MainActor in
      defer { state.busy = false }
      do {
        try await model.one.write { ctx in
          try PmChequeApprovals.requestConfirmation(ctx, ask, reason: note, byName: ctx.userName, link: link, tr: tr)
        }
        model.confirm(t("Sent for confirmation"), haptic: .send)
        state.asking = nil
      } catch {
        PmUI.fail(model, error)
      }
    }
  }
}

/// A bank or cash account to clear into or pay a charge from (`BankAccountSelect`).
struct PmBankAccountField: View {
  let label: String
  let state: PmChequeState
  @Environment(AppModel.self) private var model

  var body: some View {
    let one = model.one
    Field(label) {
      Select(selection: binding(bank: PmUI.bankId(one)), options: PmUI.bankAccounts(one, chosen: state.bankAccountId))
    }
  }

  private func binding(bank: String) -> Binding<String> {
    Binding<String>(
      get: { state.bankAccountId.isEmpty ? bank : state.bankAccountId },
      set: { state.bankAccountId = $0 })
  }
}

struct PmDepositFields: View {
  let payment: JSONValue
  let state: PmChequeState
  @Environment(AppModel.self) private var model

  var body: some View {
    let format = model.one.format
    let chequeDate = payment.obj("cheque")?.str("date") ?? ""
    let early = state.date < chequeDate
    VStack(alignment: .leading, spacing: 16) {
      Field(
        t("Deposit date"),
        hint: early
          ? t(
            "The cheque is dated {date}. It can be presented early, but agree this with the drawer first.",
            ["date": format.date(chequeDate)])
          : t("Nothing is posted until the cheque clears.")
      ) {
        DateField(value: dateBinding, min: payment.str("date"), required: true)
      }
      PmBankAccountField(label: t("Deposited to"), state: state)
    }
  }

  private var dateBinding: Binding<String> {
    Binding(get: { state.date }, set: { state.date = $0 })
  }
}

struct PmClearFields: View {
  let payment: JSONValue
  let state: PmChequeState
  @Environment(\.palette) private var palette

  var body: some View {
    let out = payment.str("direction") == "out"
    let earliest = payment.obj("cheque")?.text("depositedOn") ?? payment.str("date")
    VStack(alignment: .leading, spacing: 16) {
      Text(
        out
          ? t("The amount leaves the bank account on the clearing date.")
          : t("The amount moves from post-dated cheques to the bank account on the clearing date.")
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(600))
      Field(t("Clearing date")) {
        DateField(value: dateBinding, min: earliest, required: true)
      }
      PmBankAccountField(label: out ? t("Paid from") : t("Cleared into"), state: state)
    }
  }

  private var dateBinding: Binding<String> {
    Binding(get: { state.date }, set: { state.date = $0 })
  }
}

struct PmReturnFields: View {
  let payment: JSONValue
  let state: PmChequeState
  @Environment(AppModel.self) private var model

  var body: some View {
    let out = payment.str("direction") == "out"
    let cleared = payment.obj("cheque")?.str("status") == "cleared"
    let first =
      out
      ? t("The payment is voided and the bills it paid are open again.")
      : t(
        "The payment is voided and the invoices it paid are open again. Returned cheques are counted against the client."
      )
    let currency = model.one.company?.str("currency") ?? "KWD"
    VStack(alignment: .leading, spacing: 16) {
      CtNote(.warning, lines: [cleared ? "\(first) \(t("The clearing is reversed on the return date."))" : first])
      Field(t("Return date")) {
        DateField(value: dateBinding, min: payment.str("date"), required: true)
      }
      Field(t("Reason")) {
        Select(selection: choiceBinding, options: reasons)
      }
      if state.reasonChoice == "__other" {
        Field(t("Other reason")) {
          DcTextArea(text: otherBinding, lines: 2)
        }
      }
      Field(
        t("Bank charge ({currency})", ["currency": currency]), hint: t("Recorded as a bank charges expense."),
        optional: true
      ) {
        DcAmountField(value: chargeBinding)
      }
      if state.charge > 0 {
        PmBankAccountField(label: t("Charged to"), state: state)
      }
    }
  }

  private var reasons: [SelectOption<String>] {
    PmCheques.returnReasons.map { SelectOption($0, t($0)) } + [SelectOption("__other", t("Other reason"))]
  }

  private var dateBinding: Binding<String> {
    Binding(get: { state.date }, set: { state.date = $0 })
  }

  private var choiceBinding: Binding<String> {
    Binding(get: { state.reasonChoice }, set: { state.reasonChoice = $0 })
  }

  private var otherBinding: Binding<String> {
    Binding(get: { state.otherReason }, set: { state.otherReason = $0 })
  }

  private var chargeBinding: Binding<Double> {
    Binding(get: { state.charge }, set: { state.charge = $0 })
  }
}

struct PmCancelFields: View {
  let payment: JSONValue
  let state: PmChequeState
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(
        t(
          "For a cheque given back or stopped before it was presented. The payment is voided and the documents it paid are open again."
        )
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(600))
      Field(t("Date")) {
        DateField(value: dateBinding, min: payment.str("date"), required: true)
      }
      Field(t("Reason"), optional: true) {
        TextInput(text: reasonBinding, placeholder: t("Given back to the client"))
      }
    }
  }

  private var dateBinding: Binding<String> {
    Binding(get: { state.date }, set: { state.date = $0 })
  }

  private var reasonBinding: Binding<String> {
    Binding(get: { state.reason }, set: { state.reason = $0 })
  }
}

struct PmReplaceFields: View {
  let payment: JSONValue
  let state: PmChequeState
  @Environment(\.palette) private var palette

  var body: some View {
    let status = payment.obj("cheque")?.str("status") ?? ""
    let open = status == "held" || status == "deposited"
    let side = payment.str("direction") == "out" ? "out" : "in"
    VStack(alignment: .leading, spacing: 16) {
      Text(
        open
          ? t("The current cheque is cancelled and the new one pays the same documents.")
          : t("The new cheque pays the same documents, as far as they are still open.")
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(600))
      Field(t("Amount ({currency})", ["currency": payment.str("currency")])) {
        DcAmountField(value: amountBinding)
      }
      Field(side == "out" ? t("Date issued") : t("Date received")) {
        DateField(value: dateBinding, required: true)
      }
      PmChequeFields(cheque: chequeBinding, direction: side, paymentDate: state.date)
    }
  }

  private var amountBinding: Binding<Double> {
    Binding(get: { state.amount }, set: { state.amount = $0 })
  }

  private var dateBinding: Binding<String> {
    Binding(get: { state.date }, set: { state.date = $0 })
  }

  private var chequeBinding: Binding<JSONValue> {
    Binding(get: { state.cheque }, set: { state.cheque = $0 })
  }
}
