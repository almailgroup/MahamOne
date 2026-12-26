import MahamKit
import SwiftUI

// A document's payments (`src/apps/books/features/documents/payment-dialogs.tsx`
// and `src/apps/books/features/payments/payment-link.tsx`): a payment recorded
// against an invoice or a bill, a credit note or vendor credit applied to an
// open invoice or bill, and an invoice's online payment link. Saving goes
// through the ports of the web's `savePayment` and `setPaymentLink`.

/// What the document page's payment dialogs are doing.
@MainActor
@Observable
final class PmDocumentPaymentState {
  var recording = false
  var applying = false
  var linking = false
  var busy = false
  var confirm: DcConfirm?
  // Record payment
  var amount: Double = 0
  var date = ""
  var method = "bank_transfer"
  var provider = ""
  var fee: Double = 0
  var cheque: JSONValue?
  var drawerEdited = false
  var reference = ""
  var notes = ""
  var accountId = ""
  var cashConfirmed = false
  /// The payment's id, known before saving so scans can be attached to the payment to be.
  var paymentId = ""
  /// A scan of the cheque or the transfer receipt, saved with the payment.
  var files: [DcDraftFile] = []
  // Apply credit
  var targetId = ""
  var applyAmount: Double = 0
  // Payment link
  var linkProvider = "myfatoorah"
  var linkUrl = ""
  var linkExpires = ""

  /// Record payment on an invoice or bill: its balance, today, by bank transfer.
  func startRecording(_ doc: JSONValue) {
    amount = max(0, doc.obj("totals")?.num("balance") ?? 0)
    date = ISODates.today()
    method = "bank_transfer"
    provider = ""
    fee = 0
    cheque = nil
    drawerEdited = false
    reference = ""
    notes = ""
    accountId = ""
    cashConfirmed = false
    paymentId = MahamKit.newId()
    files = []
    recording = true
  }
}

/// The page's payment buttons: Record payment, Apply to invoice (or bill).
struct PmDocumentPaymentActions: View {
  let type: DocType
  let doc: JSONValue
  let state: PmDocumentPaymentState
  @Environment(AppModel.self) private var model

  var body: some View {
    let status = doc.str("status")
    let open = status == "sent" || status == "partial"
    let balance = doc.obj("totals")?.num("balance") ?? 0
    if PmUI.payments && PmUI.edits(model) && open {
      if type == .invoice || type == .bill {
        WebButton(t("Record payment"), icon: .creditCard, size: .sm) { startRecording() }
      } else if (type == .credit || type == .vendorCredit) && balance > 0 {
        WebButton(type == .credit ? t("Apply to invoice") : t("Apply to bill"), icon: .creditCard, size: .sm) {
          startApplying()
        }
      }
    }
  }

  private func startRecording() {
    state.startRecording(doc)
  }

  private func startApplying() {
    state.targetId = ""
    state.applyAmount = 0
    state.applying = true
  }
}

/// The dialogs of the document page's payments.
struct PmDocumentPaymentDialogs: ViewModifier {
  let doc: JSONValue?
  let state: PmDocumentPaymentState
  @Environment(AppModel.self) private var model

  func body(content: Content) -> some View {
    let format = model.one.format
    let balance = doc?.obj("totals")?.num("balance") ?? 0
    let money = format.money(balance, doc?.text("currency"))
    let vendor = doc?.str("type") == "vendor_credit"
    content
      .dcConfirm(confirmBinding)
      .webDialog(
        isPresented: flag(\.recording), title: t("Record payment"),
        description: t("{number} · balance {amount}", ["number": doc?.str("number") ?? "", "amount": money])
      ) {
        PmRecordPaymentFields(doc: doc ?? .null, state: state)
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { state.recording = false }
        WebButton(waits ? t("Send for confirmation") : t("Record payment"), loading: state.busy) { record() }
      }
      .webDialog(
        isPresented: flag(\.applying), title: vendor ? t("Apply vendor credit") : t("Apply credit note"),
        description: t("{number} · {amount} available", ["number": doc?.str("number") ?? "", "amount": money])
      ) {
        PmApplyCreditFields(credit: doc ?? .null, state: state)
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { state.applying = false }
        WebButton(t("Apply credit"), loading: state.busy) { apply() }
      }
      .webDialog(
        isPresented: flag(\.linking),
        title: doc?.obj("paymentLink") != nil ? t("Change payment link") : t("Add payment link"),
        description: t(
          "The client pays online with KNET or a card. The link is printed on the PDF and sent with WhatsApp messages.")
      ) {
        PmPaymentLinkFields(state: state)
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { state.linking = false }
        WebButton(t("Save link"), loading: state.busy) { saveLink() }
      }
  }

  private func flag(_ key: ReferenceWritableKeyPath<PmDocumentPaymentState, Bool>) -> Binding<Bool> {
    let state = self.state
    return Binding(get: { state[keyPath: key] }, set: { state[keyPath: key] = $0 })
  }

  private var confirmBinding: Binding<DcConfirm?> {
    Binding(get: { state.confirm }, set: { state.confirm = $0 })
  }

  private var out: Bool { doc?.str("type") == "bill" }

  /// A cheque the company's rules keep for an approver's confirmation.
  private var waits: Bool {
    let probe: JSONValue = ["method": .string(state.method), "direction": .string(out ? "out" : "in")]
    return PmConfirm.waits(model.one.company, model.one.writeLink, "payments", nil, probe)
  }

  /// The cheque as the dialog shows it: the contact's name as the drawer until it is typed.
  static func cheque(_ state: PmDocumentPaymentState, contactName: String) -> JSONValue? {
    guard var cheque = state.cheque else { return nil }
    if cheque.str("drawer").isEmpty && !state.drawerEdited && !contactName.isEmpty {
      cheque.set("drawer", .string(contactName))
    }
    return cheque
  }

  private func record() {
    guard let doc, !state.busy else { return }
    let out = self.out
    let isCheque = state.method == "cheque"
    let contactName = model.one.record(.clients, doc.str("clientId"))?.str("name") ?? ""
    let cheque = PmDocumentPaymentDialogs.cheque(state, contactName: contactName)
    if !(state.amount > 0) {
      model.toast = Toast(kind: .error, message: out ? t("Enter the amount paid.") : t("Enter the amount received."))
      return
    }
    if isCheque && (cheque?.str("number") ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
      model.toast = Toast(kind: .error, message: t("Enter the cheque number."))
      return
    }
    let side = out ? "out" : "in"
    let probe: JSONValue = [
      "method": .string(state.method), "amount": .number(state.amount), "currency": doc["currency"] ?? .null,
      "exchangeRate": doc["exchangeRate"] ?? .null,
    ]
    switch PmPaymentMainCard.cashCheck(model.one.company, probe, side: side) {
    case .overLimit, .banned:
      if !state.cashConfirmed {
        model.toast = Toast(kind: .error, message: t("Confirm the cash payment first."))
        return
      }
    default:
      break
    }
    let precision = Money.precision(doc.str("currency"))
    let balance = doc.obj("totals")?.num("balance") ?? 0
    let applied = min(state.amount, max(0, balance))
    let rounded = Money.toNumber(Money.round(applied, precision))
    let allocations: JSONValue = applied > 0 ? [["documentId": .string(doc.rid), "amount": .number(rounded)]] : []
    let typed = state.reference.trimmingCharacters(in: .whitespacesAndNewlines)
    let number = (cheque?.str("number") ?? "").trimmingCharacters(in: .whitespaces)
    let fee: JSONValue? = PmMethods.takesFee(state.method, side) && state.fee > 0 ? .number(state.fee) : nil
    // Known before saving, so its scans are kept with it (`paymentId`).
    let paymentId = state.paymentId.isEmpty ? MahamKit.newId() : state.paymentId
    state.paymentId = paymentId
    let patch: DcPatch = [
      ("id", .string(paymentId)), ("direction", .string(side)), ("clientId", doc["clientId"] ?? ""),
      ("accountId", state.accountId.isEmpty ? JSONValue.null : JSONValue.string(state.accountId)),
      ("date", .string(state.date)), ("amount", .number(state.amount)), ("currency", doc["currency"] ?? "KWD"),
      ("exchangeRate", doc["exchangeRate"]), ("method", .string(state.method)),
      ("provider", state.provider.isEmpty ? JSONValue.null : JSONValue.string(state.provider)), ("fee", fee),
      ("cheque", isCheque ? (cheque ?? JSONValue.null) : JSONValue.null),
      ("reference", .string(typed.isEmpty ? (isCheque ? number : "") : typed)),
      ("notes", .string(state.notes.trimmingCharacters(in: .whitespacesAndNewlines))), ("allocations", allocations),
    ]
    let companyId = doc.str("companyId")
    let link = model.one.writeLink
    let tr = PmUI.words
    let amount = model.one.format.money(state.amount, doc.text("currency"))
    let files = state.files
    state.busy = true
    Task { @MainActor in
      defer { state.busy = false }
      do {
        let saved = try await model.one.write { ctx in
          try PmPayments.savePayment(ctx, PmPayments.createPayment(ctx, companyId: companyId, patch), link: link, tr: tr)
        }
        // Then its files, as the web's `attachments.commit` saves them.
        if await DcDraftFiles.commit(model, files, ownerId: paymentId) {
          model.confirm(t("Payment of {amount} recorded", ["amount": amount]), haptic: .money)
        } else {
          model.toast = Toast(
            kind: .error,
            message: t(
              "Payment {number} saved, but its files were not. Attach them again on the payment.",
              ["number": saved.str("number")]))
        }
        state.files = []
        state.recording = false
      } catch let wait as PmChequeConfirmationRequired {
        // Not a payment yet: it waits for an approver, with its scans.
        do {
          try await model.one.write { ctx in
            try PmChequeApprovals.requestConfirmation(ctx, wait.ask, byName: ctx.userName, link: link, tr: tr)
          }
          _ = await DcDraftFiles.commit(model, files, ownerId: paymentId)
          model.confirm(t("Sent for confirmation. The cheque is recorded once an approver confirms it."), haptic: .send)
          state.files = []
          state.recording = false
        } catch {
          PmUI.fail(model, error)
        }
      } catch {
        PmUI.fail(model, error)
      }
    }
  }

  private func apply() {
    guard let credit = doc, !state.busy else { return }
    let vendor = credit.str("type") == "vendor_credit"
    guard let target = model.one.record(.documents, state.targetId), state.applyAmount > 0 else {
      model.toast = Toast(
        kind: .error, message: vendor ? t("Choose a bill and an amount.") : t("Choose an invoice and an amount."))
      return
    }
    let available = min(credit.obj("totals")?.num("balance") ?? 0, target.obj("totals")?.num("balance") ?? 0)
    let value = min(state.applyAmount, available)
    let patch: DcPatch = [
      ("direction", .string(vendor ? "out" : "in")), ("clientId", credit["clientId"] ?? ""),
      ("date", .string(ISODates.today())), ("amount", .number(value)), ("currency", credit["currency"] ?? "KWD"),
      ("method", "credit_note"), ("creditId", .string(credit.rid)), ("reference", credit["number"] ?? ""),
      ("allocations", [["documentId": .string(target.rid), "amount": .number(value)]]),
    ]
    let companyId = credit.str("companyId")
    let link = model.one.writeLink
    let tr = PmUI.words
    let done = t(
      "{amount} applied to {number}",
      ["amount": model.one.format.money(value, credit.text("currency")), "number": target.str("number")])
    state.busy = true
    Task { @MainActor in
      defer { state.busy = false }
      do {
        try await model.one.write { ctx in
          try PmPayments.savePayment(ctx, PmPayments.createPayment(ctx, companyId: companyId, patch), link: link, tr: tr)
        }
        model.confirm(done, haptic: .money)
        state.applying = false
      } catch {
        PmUI.fail(model, error)
      }
    }
  }

  private func saveLink() {
    guard let doc, !state.busy else { return }
    let id = doc.rid
    let provider = state.linkProvider
    let url = state.linkUrl
    let expires = state.linkExpires
    state.busy = true
    Task { @MainActor in
      defer { state.busy = false }
      do {
        try await model.one.write { ctx in
          try PmPayments.setPaymentLink(ctx, documentId: id, provider: provider, url: url, expiresAt: expires)
        }
        model.confirm(t("Payment link saved"))
        state.linking = false
      } catch {
        PmUI.fail(model, error)
      }
    }
  }
}

/// The record payment dialog's fields.
struct PmRecordPaymentFields: View {
  let doc: JSONValue
  let state: PmDocumentPaymentState
  @Environment(AppModel.self) private var model

  var body: some View {
    let one = model.one
    let format = one.format
    let out = doc.str("type") == "bill"
    let side = out ? "out" : "in"
    let currency = doc.str("currency")
    let balance = doc.obj("totals")?.num("balance") ?? 0
    let precision = Money.precision(currency)
    let over = Money.toMinor(state.amount, precision) > Money.toMinor(balance, precision)
    let extra = format.money(Money.toNumber(Money.round(Money.dec(state.amount) - Money.dec(balance), precision)), currency)
    let isCheque = state.method == "cheque"
    let probe: JSONValue = [
      "method": .string(state.method), "amount": .number(state.amount), "currency": doc["currency"] ?? .null,
      "exchangeRate": doc["exchangeRate"] ?? .null,
    ]
    VStack(alignment: .leading, spacing: 16) {
      Field(
        t("Amount ({currency})", ["currency": currency]),
        hint: over
          ? (out
            ? t("The extra {amount} stays as an advance to the vendor.", ["amount": extra])
            : t("The extra {amount} stays as client credit.", ["amount": extra])) : nil
      ) {
        DcAmountField(value: amountBinding)
      }
      Field(t("Date")) { DateField(value: dateBinding, required: true) }
      Field(t("Method"), hint: PmUI.noCashHint(one.company, direction: side)) {
        Select(
          selection: methodBinding,
          options: PmUI.methods(one.company, direction: side, current: state.method, creditNotes: false))
      }
      if !isCheque {
        Field(out ? t("Paid from") : t("Deposit to")) {
          Select(
            selection: accountBinding,
            options: PmUI.paymentAccounts(one, direction: side, method: state.method, chosen: state.accountId))
        }
      }
      if !PmMethods.providersFor(state.method).isEmpty {
        Field(t("Provider"), optional: true) {
          Select(selection: providerBinding, options: PmUI.providers(state.method))
        }
      }
      if PmMethods.takesFee(state.method, side) {
        Field(t("Fee"), hint: t("Recorded as KNET and card fees."), optional: true) {
          DcAmountField(value: feeBinding)
        }
      }
      if !isCheque {
        Field(t("Reference"), optional: true) {
          DcTextField(text: referenceBinding, placeholder: t("Transaction ID or KNET reference"))
        }
      }
      if isCheque {
        PmChequeFields(cheque: chequeBinding, direction: side, paymentDate: state.date)
      }
      if PmConfirm.waits(one.company, one.writeLink, "payments", nil, ["method": .string(state.method), "direction": .string(side)]) {
        CtNote(
          .warning,
          lines: [
            t(
              "This cheque waits for an approver’s confirmation. It is recorded, numbered and paid against the documents once confirmed, dated {date}.",
              ["date": format.date(state.date)])
          ])
      }
      PmCashNotice(
        company: one.company, check: PmPaymentMainCard.cashCheck(one.company, probe, side: side),
        confirmed: cashBinding)
      Field(t("Notes"), optional: true) {
        DcTextArea(text: notesBinding, lines: 2)
      }
      // `AttachmentList` (camera, compact): kept here until the payment is saved.
      Field(t("Attachments"), optional: true) {
        DcDraftAttachmentList(
          files: filesBinding, emptyText: t("A scan of the cheque or the transfer receipt."),
          editable: OneData.canWrite(.attachments) && PmUI.edits(model))
      }
    }
  }

  private var filesBinding: Binding<[DcDraftFile]> {
    Binding(get: { state.files }, set: { state.files = $0 })
  }

  private var contactName: String { model.one.record(.clients, doc.str("clientId"))?.str("name") ?? "" }

  private var amountBinding: Binding<Double> {
    Binding(get: { state.amount }, set: { state.amount = $0 })
  }

  private var dateBinding: Binding<String> {
    Binding(get: { state.date }, set: { state.date = $0.isEmpty ? ISODates.today() : $0 })
  }

  /// `changeMethod`: back to the method's own account; a cheque with the contact as its drawer.
  private var methodBinding: Binding<String> {
    let name = contactName
    return Binding<String>(
      get: { state.method },
      set: { next in
        state.method = next
        state.accountId = ""
        state.cashConfirmed = false
        if !PmMethods.providersFor(next).contains(where: { $0.value == state.provider }) { state.provider = "" }
        if next == "cheque" && state.cheque == nil {
          state.cheque = PmPayments.newCheque(
            today: ISODates.today(), [("date", .string(state.date)), ("drawer", .string(name))])
        }
      })
  }

  private var accountBinding: Binding<String> {
    Binding(get: { state.accountId }, set: { state.accountId = $0 })
  }

  private var providerBinding: Binding<String> {
    Binding(get: { state.provider }, set: { state.provider = $0 })
  }

  private var feeBinding: Binding<Double> {
    Binding(get: { state.fee }, set: { state.fee = $0 })
  }

  private var referenceBinding: Binding<String> {
    Binding(get: { state.reference }, set: { state.reference = $0 })
  }

  private var notesBinding: Binding<String> {
    Binding(get: { state.notes }, set: { state.notes = $0 })
  }

  private var cashBinding: Binding<Bool> {
    Binding(get: { state.cashConfirmed }, set: { state.cashConfirmed = $0 })
  }

  private var chequeBinding: Binding<JSONValue> {
    let name = contactName
    return Binding<JSONValue>(
      get: { PmDocumentPaymentDialogs.cheque(state, contactName: name) ?? .object([:]) },
      set: { next in
        if next.str("drawer") != (PmDocumentPaymentDialogs.cheque(state, contactName: name)?.str("drawer") ?? "") {
          state.drawerEdited = true
        }
        state.cheque = next
      })
  }
}

/// The apply credit dialog's fields: an open invoice (or bill) and the amount.
struct PmApplyCreditFields: View {
  let credit: JSONValue
  let state: PmDocumentPaymentState
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    let vendor = credit.str("type") == "vendor_credit"
    let targets = self.targets
    let balance = credit.obj("totals")?.num("balance") ?? 0
    let chosen = targets.first { $0.rid == state.targetId }
    let max = chosen.map { Swift.min(balance, $0.obj("totals")?.num("balance") ?? 0) } ?? balance
    VStack(alignment: .leading, spacing: 16) {
      if targets.isEmpty {
        Text(
          vendor
            ? t("This vendor has no open bills in {currency}.", ["currency": credit.str("currency")])
            : t("This client has no open invoices in {currency}.", ["currency": credit.str("currency")])
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(600))
      } else {
        Field(vendor ? t("Bill") : t("Invoice")) {
          Select(selection: targetBinding(targets), options: options(targets, vendor: vendor, format: format))
        }
        Field(t("Amount to apply"), hint: t("Up to {amount}", ["amount": format.money(max, credit.text("currency"))])) {
          DcAmountField(value: amountBinding)
        }
      }
    }
  }

  /// The contact's open invoices (or bills) in the credit's currency.
  private var targets: [JSONValue] {
    let target = credit.str("type") == "vendor_credit" ? "bill" : "invoice"
    let clientId = credit.str("clientId")
    let currency = credit.str("currency")
    return model.one.records(.documents).filter { doc in
      let status = doc.str("status")
      return doc.str("clientId") == clientId && doc.str("type") == target && (status == "sent" || status == "partial")
        && (doc.obj("totals")?.num("balance") ?? 0) > 0 && doc.str("currency") == currency
    }
  }

  private func options(_ targets: [JSONValue], vendor: Bool, format: CompanyFormat) -> [SelectOption<String>] {
    let first = SelectOption("", vendor ? t("Choose a bill…") : t("Choose an invoice…"))
    return [first]
      + targets.map { doc in
        let line = t(
          "{number} · {date} · balance {amount}",
          [
            "number": doc.str("number"), "date": format.date(doc.text("issueDate")),
            "amount": format.money(doc.obj("totals")?.num("balance") ?? 0, doc.text("currency")),
          ])
        return SelectOption(doc.rid, line)
      }
  }

  private func targetBinding(_ targets: [JSONValue]) -> Binding<String> {
    let balance = credit.obj("totals")?.num("balance") ?? 0
    return Binding<String>(
      get: { state.targetId },
      set: { picked in
        state.targetId = picked
        if let doc = targets.first(where: { $0.rid == picked }) {
          state.applyAmount = Swift.min(balance, doc.obj("totals")?.num("balance") ?? 0)
        }
      })
  }

  private var amountBinding: Binding<Double> {
    Binding(get: { state.applyAmount }, set: { state.applyAmount = $0 })
  }
}

/// The payment link dialog's fields.
struct PmPaymentLinkFields: View {
  let state: PmDocumentPaymentState

  var body: some View {
    let invalid = !state.linkUrl.trimmingCharacters(in: .whitespaces).isEmpty && !PmMethods.isValidLink(state.linkUrl)
    VStack(alignment: .leading, spacing: 16) {
      Field(t("Provider")) {
        Select(selection: providerBinding, options: providers)
      }
      Field(t("Link"), error: invalid ? t("Enter the full link, starting with https://") : nil) {
        DcTextField(text: urlBinding, placeholder: "https://", keyboard: .URL, leftToRight: true)
      }
      Field(t("Valid until"), hint: t("Some links stop working after 24 hours."), optional: true) {
        HStack(spacing: 8) {
          DateField(value: expiresBinding)
          WebButton(t("24 hours"), variant: .outline) { state.linkExpires = ISODates.addDays(ISODates.today(), 1) }
        }
      }
    }
  }

  /// `PAYMENT_PROVIDERS` without the buy-now-pay-later ones.
  private var providers: [SelectOption<String>] {
    PmMethods.providers.filter { $0.kind != "bnpl" }.map { SelectOption($0.value, t($0.label)) }
  }

  private var providerBinding: Binding<String> {
    Binding(get: { state.linkProvider }, set: { state.linkProvider = $0 })
  }

  private var urlBinding: Binding<String> {
    Binding(get: { state.linkUrl }, set: { state.linkUrl = $0 })
  }

  private var expiresBinding: Binding<String> {
    Binding(get: { state.linkExpires }, set: { state.linkExpires = $0 })
  }
}

/// An invoice's online payment link (`PaymentLinkCard`).
struct PmPaymentLinkCard: View {
  let doc: JSONValue
  let state: PmDocumentPaymentState
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    let link = doc.obj("paymentLink")
    let today = ISODates.today()
    let expires = link?.text("expiresAt")
    let expired = expires.map { $0 < today } ?? false
    let writable = DcWrite.documents && DcWrite.edits(model)
    let status = doc.str("status")
    let canAdd = status != "void" && status != "paid"
    // On an issued invoice the rules cover, an approver's to change.
    let kept = link?.text("url") != nil && DcApprovals.waitsForApproval(model.one.company, model.one.writeLink, doc)
    Card {
      CardHeader(t("Payment link")) {
        if link != nil && writable && !kept {
          WebButton(icon: .pencil, label: t("Change payment link"), variant: .ghost, size: .sm) { edit(link) }
          WebButton(icon: .trash2, label: t("Remove the payment link"), variant: .ghost, size: .sm) { remove() }
        }
      }
      CardBody {
        if let link {
          Text(t(PmMethods.providerLabel(link.str("provider")))).font(.web(14)).foregroundStyle(palette.slate(500))
          Text(link.str("url"))
            .font(.web(14, .medium))
            .foregroundStyle(palette.primary(700))
            .environment(\.layoutDirection, .leftToRight)
            .textSelection(.enabled)
          if expired, let expires {
            CtNote(
              .warning,
              lines: [
                t(
                  "This link expired on {date}. Add a new one before sending the invoice.",
                  ["date": format.date(expires)])
              ])
          } else if let expires {
            Text(t("Valid until {date}", ["date": format.date(expires)]))
              .font(.web(14))
              .foregroundStyle(palette.slate(500))
          }
          if kept {
            Text(t("Only an approver can change or remove this payment link."))
              .font(.web(12))
              .foregroundStyle(palette.slate(500))
          }
        } else {
          Text(t("Let the client pay online with KNET or a card through MyFatoorah, Tap or your bank."))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
          if canAdd && writable {
            WebButton(t("Add payment link"), icon: .link2, variant: .outline, size: .sm) { edit(nil) }
          }
        }
      }
    }
  }

  private func edit(_ link: JSONValue?) {
    state.linkProvider = link?.text("provider") ?? "myfatoorah"
    state.linkUrl = link?.str("url") ?? ""
    state.linkExpires = link?.str("expiresAt") ?? ""
    state.linking = true
  }

  private func remove() {
    let id = doc.rid
    state.confirm = DcConfirm(
      title: t("Remove the payment link?"), description: "", confirmLabel: t("Remove"), danger: true
    ) {
      Task { @MainActor in
        do {
          try await model.one.write { ctx in try PmPayments.setPaymentLink(ctx, documentId: id) }
          model.confirm(t("Payment link removed"), haptic: .delete)
        } catch {
          PmUI.fail(model, error)
        }
      }
    }
  }
}
