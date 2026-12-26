import MahamKit
import SwiftUI

// Recording or changing a payment (`src/apps/books/pages/payments/form.tsx`):
// who paid (or was paid), the amount, currency and date, the method and its
// provider, fee and account, a credit note to apply, the cheque, and what it
// is applied to. Saving goes through the port of the web's `savePayment`
// (MahamKit/Write/Payments); a cheque the company's rules keep for an
// approver is sent for confirmation instead.

/// The wording of the form for each direction (`PAYMENT_COPY`).
struct PmFormCopy {
  let out: Bool

  var docType: String { out ? "bill" : "invoice" }
  var creditType: String { out ? "vendor_credit" : "credit" }
  var party: String { out ? t("Vendor") : t("Client") }
  var doc: String { out ? t("Bill") : t("Invoice") }
  var credit: String { out ? t("Vendor credit") : t("Credit note") }
  var amount: String { out ? t("Amount paid") : t("Amount received") }
  var account: String { out ? t("Paid from") : t("Deposit to") }
  var accountHint: String {
    out ? t("The bank, cash or card account the money came from.") : t("The bank, cash or KNET account the money went into.")
  }
  var who: String { out ? t("Who did you pay?") : t("Who paid?") }
  var searchParties: String { out ? t("Search vendors…") : t("Search clients…") }
  var chooseParty: String { out ? t("Choose a vendor.") : t("Choose a client.") }
  var enterAmount: String { out ? t("Enter the amount paid.") : t("Enter the amount received.") }
  var overApplied: String {
    out ? t("More is applied to bills than the payment amount.") : t("More is applied to invoices than the payment amount.")
  }
  var chooseCredit: String { out ? t("Choose the vendor credit to apply.") : t("Choose the credit note to apply.") }
  var chooseCreditOption: String { out ? t("Choose a vendor credit…") : t("Choose a credit note…") }
  var noCredits: String { out ? t("This vendor has no open vendor credits") : t("This client has no open credit notes") }
  func creditAvailable(_ amount: String) -> String {
    out
      ? t("The vendor credit only has {amount} available.", ["amount": amount])
      : t("The credit note only has {amount} available.", ["amount": amount])
  }
  var applyTitle: String { out ? t("Apply to bills") : t("Apply to invoices") }
  var applyDescription: String {
    out ? t("Split the payment across the vendor’s open bills.") : t("Split the payment across the client’s open invoices.")
  }
  var pickPartyFirst: String {
    out ? t("Choose a vendor to see their open bills.") : t("Choose a client to see their open invoices.")
  }
  func noOpenDocs(_ currency: String) -> String {
    out
      ? t("No open bills in {currency}. The payment will be kept as an advance to the vendor.", ["currency": currency])
      : t("No open invoices in {currency}. The payment will be kept as client credit.", ["currency": currency])
  }
  var recordTitle: String { out ? t("Record a payment made") : t("Record a payment") }
  var title: String { out ? t("Payments made") : t("Payments received") }
}

/// An open document the payment can be applied to, with what is available on it.
struct PmOpenDoc: Identifiable {
  let doc: JSONValue
  let available: Double
  var id: String { doc.rid }
}

struct PmPaymentFormPage: View {
  let direction: PaymentDirection
  let id: String?
  /// `METHODS`: the ways of paying a new payment may start with (`?method=`).
  static let methods: Set<String> = [
    "bank_transfer", "knet", "cash", "wamd", "cheque", "link", "card", "bnpl", "cod", "other",
  ]
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var payment: JSONValue?
  @State private var original: JSONValue?
  /// What the page that opened it handed over.
  @State private var handed: NewIntent.Handed?
  @State private var missing = false
  @State private var saving = false
  @State private var cashConfirmed = false
  @State private var asking: PmChequeAsk?
  @State private var note = ""
  @State private var sending = false
  @State private var confirm: DcConfirm?
  /// Its scans, saved with it (`useDraftAttachments(payment.id)`).
  @State private var files = DcFileChanges()

  init(direction: PaymentDirection, id: String?) {
    self.direction = direction
    self.id = id
  }

  private var copy: PmFormCopy { PmFormCopy(out: direction == .made) }
  private var side: String { PmUI.side(direction) }

  var body: some View {
    content
      .task(id: model.one.revision) { await load() }
      // Changes not saved yet: the language or company switch asks first.
      .unsavedChanges(dirty)
      .dcConfirm($confirm)
      .webDialog(
        isPresented: askingShown, title: t("Send for confirmation"),
        description: t(
          "The cheque stays as it is, and your change waits for an approver. It is made when they confirm it.")
      ) {
        Field(t("Note for the approver"), optional: true) {
          DcTextArea(text: $note, lines: 3)
        }
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { asking = nil }
        WebButton(t("Send for confirmation"), icon: .send, loading: sending) {
          Task { await sendAsked() }
        }
      }
  }

  @ViewBuilder
  private var content: some View {
    if let payment {
      if payment.flag("voided") {
        WebPage {
          Card {
            WebEmptyState(icon: .ban, title: t("This payment is void and can no longer be changed.")) {
              WebButton(t("Open the payment"), variant: .outline) {
                router.back(or: .payments(direction))
              }
            }
          }
        }
      } else {
        form(payment)
      }
    } else if missing {
      WebPage {
        Card {
          WebEmptyState(icon: .fileSearch, title: t("This payment could not be found.")) {
            WebButton(t("Back to {list}", ["list": copy.title]), variant: .outline) {
              router.leave(to: .payments(direction))
            }
          }
        }
      }
    } else {
      WebPage { Card { DataLoadingRow() } }
    }
  }

  @ViewBuilder
  private func form(_ current: JSONValue) -> some View {
    let open = openDocs(current)
    WebPage(spacing: 16) {
      PageHeader(
        id == nil ? copy.recordTitle : t("Edit payment {number}", ["number": current.str("number")]),
        breadcrumb: copy.title, onBreadcrumb: { cancel() })
      PmPaymentMainCard(
        payment: binding(current), copy: copy, side: side, settled: settled, cashConfirmed: $cashConfirmed,
        credits: credits(current), before: original, onParty: { pickParty($0) }, onMethod: { changeMethod($0) },
        isNew: id == nil)
      if current.str("method") == "cheque" {
        PmPaymentChequeCard(
          payment: binding(current), side: side, before: original, settled: settled, waits: waits, isNew: id == nil)
      }
      AfterOpening {
        PmAllocationsCard(payment: binding(current), copy: copy, open: open) { autoApply(open) }
        filesCard(current)
      }
    }
    .stickyActions {
      WebButton(t("Cancel"), variant: .ghost) { cancel() }
      WebButton(waits ? t("Send for confirmation") : t("Save"), loading: saving) {
        Task { await save() }
      }
    }
  }

  private func binding(_ fallback: JSONValue) -> Binding<JSONValue> {
    Binding(get: { payment ?? fallback }, set: { payment = $0 })
  }

  private var askingShown: Binding<Bool> {
    Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })
  }

  private var dirty: Bool { payment != nil && (payment != original || files.dirty) }

  /// A cheque that cleared, came back or was cancelled keeps its money as it is.
  private var settled: Bool { original.map { PmPayments.isChequeSettled($0) } ?? false }

  /// What is saved: no credit unless it applies one, no cheque unless it is one.
  private var toSave: JSONValue? {
    guard let payment else { return nil }
    let credit = payment.str("method") == "credit_note"
    let cheque = payment.str("method") == "cheque"
    return DcDocuments.applying(
      payment,
      [
        ("creditId", credit ? (payment["creditId"] ?? JSONValue.null) : JSONValue.null),
        ("cheque", cheque ? (payment["cheque"] ?? JSONValue.null) : JSONValue.null),
      ])
  }

  /// A cheque the company's rules keep for an approver's confirmation.
  private var waits: Bool {
    guard let toSave else { return false }
    return PmConfirm.waits(model.one.company, model.one.writeLink, "payments", original, toSave)
  }

  // MARK: Loading

  private func load() async {
    guard payment == nil, !missing else { return }
    let one = model.one
    if let id {
      guard let found = one.record(.payments, id), CtPayments.direction(found) == direction else {
        missing = one.hasData && one.phase == .ready
        return
      }
      payment = found
      original = found
      return
    }
    guard let company = one.company, let companyId = one.companyId else { return }
    let side = self.side
    // `?client=` and `?method=`: opened from a contact or the cheque register.
    let intent = handed ?? NewIntent.takeAll()
    handed = intent
    let said = intent.said
    // Only a contact of this company.
    let client = intent.client.flatMap { $0.isEmpty ? nil : one.record(.clients, $0) }
    let clientId = client?.rid ?? ""
    let wanted = intent.method ?? ""
    let method = PmPaymentFormPage.methods.contains(wanted) ? wanted : "bank_transfer"
    let known = said.amount == nil ? nil : said.currency.map(JSONValue.string)
    let currency = known ?? client?["currency"].flatMap { $0.isNull ? nil : $0 } ?? company["currency"] ?? .null
    let cheque: JSONValue =
      method == "cheque"
      ? PmPayments.newCheque(today: ISODates.today(), [("drawer", .string(client?.str("name") ?? ""))]) : .null
    do {
      let fresh = try await one.write { ctx in
        PmPayments.createPayment(
          ctx, companyId: companyId,
          [
            ("direction", .string(side)), ("clientId", .string(clientId)), ("currency", currency),
            ("method", .string(method)), ("cheque", cheque),
          ])
      }
      guard payment == nil else { return }
      // Its starting copy too (`setOriginal`): untouched, it holds no changes.
      payment = fresh
      original = fresh
      // The amount said to the assistant, applied to the document it is for, then the oldest.
      if let amount = said.amount {
        payment?.set("amount", .number(amount))
        if let filled = payment, !clientId.isEmpty {
          let open = openDocs(filled)
          autoApply(open.filter { $0.id == said.document } + open.filter { $0.id != said.document })
          // At that document's own exchange rate, as its page's Record payment.
          if let paid = open.first(where: { $0.id == said.document })?.doc,
            let rate = paid.number("exchangeRate"), rate > 0
          {
            payment?.set("exchangeRate", .number(rate))
          }
        }
      }
    } catch {
      PmUI.fail(model, error)
    }
  }

  // MARK: What it can be applied to

  /// The client's (or vendor's) open documents in the payment's currency, oldest due first;
  /// what the payment already holds on one is available again.
  private func openDocs(_ current: JSONValue) -> [PmOpenDoc] {
    let clientId = current.str("clientId")
    guard !clientId.isEmpty else { return [] }
    var previous: [String: Double] = [:]
    for allocation in original?.list("allocations") ?? [] {
      previous[allocation.str("documentId")] = allocation.num("amount")
    }
    let currency = current.str("currency")
    let docs = model.one.records(.documents).filter { doc in
      let status = doc.str("status")
      return doc.str("clientId") == clientId && doc.str("type") == copy.docType && doc.str("currency") == currency
        && (status == "sent" || status == "partial" || previous[doc.rid] != nil)
    }
    let listed = docs.map { doc -> PmOpenDoc in
      let balance = doc.obj("totals")?.num("balance") ?? 0
      let sum = Money.dec(balance) + Money.dec(previous[doc.rid] ?? 0)
      return PmOpenDoc(doc: doc, available: Money.toNumber(Money.round(sum, Money.precision(currency))))
    }
    let kept = listed.filter { $0.available > 0 || previous[$0.doc.rid] != nil }
    let due = { (d: JSONValue) in d.text("dueDate") ?? d.str("issueDate") }
    let ordered = kept.enumerated().sorted { a, b in
      let x = due(a.element.doc)
      let y = due(b.element.doc)
      return x == y ? a.offset < b.offset : x < y
    }
    return ordered.map { $0.element }
  }

  /// The client's credit notes (or vendor credits) in the payment's currency.
  private func credits(_ current: JSONValue) -> [JSONValue] {
    let clientId = current.str("clientId")
    guard !clientId.isEmpty else { return [] }
    let currency = current.str("currency")
    let previous = original?.str("creditId") ?? ""
    return model.one.records(.documents).filter { doc in
      let status = doc.str("status")
      return doc.str("clientId") == clientId && doc.str("type") == copy.creditType && doc.str("currency") == currency
        && (status == "sent" || status == "partial" || doc.rid == previous)
    }
  }

  // MARK: Changes

  private func pickParty(_ clientId: String) {
    guard var next = payment else { return }
    let one = model.one
    let picked = one.record(.clients, clientId)
    let previous = one.record(.clients, next.str("clientId"))
    next.set("clientId", .string(clientId))
    next.set("allocations", .array([]))
    next.set("creditId", .null)
    // `next?.currency ?? company.currency`: a contact's currency is null unless it has its own.
    let own = picked?["currency"].flatMap { $0.isNull ? nil : $0 }
    next.set("currency", own ?? one.company?["currency"].flatMap { $0.isNull ? nil : $0 } ?? "KWD")
    if var cheque = next.obj("cheque") {
      let drawer = cheque.str("drawer")
      if drawer.isEmpty || drawer == previous?.str("name") {
        cheque.set("drawer", .string(picked?.str("name") ?? ""))
        next.set("cheque", cheque)
      }
    }
    payment = next
  }

  private func changeMethod(_ method: String) {
    guard var next = payment else { return }
    cashConfirmed = false
    let provider = next.str("provider")
    let keeps = PmMethods.providersFor(method).contains { $0.value == provider }
    // `legacyCheque` as the form stands before the change: an old cheque left for
    // another method and picked again is a new cheque, tracked from now on.
    let legacy =
      next.str("method") == "cheque" && next.obj("cheque") == nil && original?.str("method") == "cheque"
      && original?.obj("cheque") == nil
    next.set("method", .string(method))
    next.set("creditId", .null)
    next.set("accountId", .null)
    next.set("provider", keeps ? (next["provider"] ?? JSONValue.null) : JSONValue.null)
    if method == "cheque" && next.obj("cheque") == nil && !legacy {
      let drawer = model.one.record(.clients, next.str("clientId"))?.str("name") ?? ""
      next.set(
        "cheque",
        PmPayments.newCheque(today: ISODates.today(), [("date", next["date"]), ("drawer", .string(drawer))]))
    }
    payment = next
  }

  /// "Apply oldest first".
  private func autoApply(_ open: [PmOpenDoc]) {
    guard var next = payment else { return }
    let precision = Money.precision(next.str("currency"))
    var remaining = Money.dec(next.num("amount"))
    var allocations: [JSONValue] = []
    for item in open {
      if remaining <= 0 { break }
      let amount = Money.toNumber(Money.round(min(Money.dec(item.available), remaining), precision))
      if amount > 0 {
        allocations.append(["documentId": .string(item.doc.rid), "amount": .number(amount)])
        remaining -= Money.dec(amount)
      }
    }
    next.set("allocations", .array(allocations))
    payment = next
  }

  // MARK: Saving

  private func cancel() {
    if dirty {
      confirm = DcConfirm(
        title: t("Discard unsaved changes?"), description: t("You have changes that have not been saved yet."),
        confirmLabel: t("Discard changes"), cancelLabel: t("Keep editing"), danger: true
      ) { [router, direction] in router.back(or: .payments(direction)) }
    } else {
      router.back(or: .payments(direction))
    }
  }

  /// What the form checks before saving, as the web's toasts say it.
  private func problem(_ payment: JSONValue) -> String? {
    let format = model.one.format
    let precision = Money.precision(payment.str("currency"))
    let minor = { (value: Double) in Money.toMinor(value, precision) }
    if payment.str("clientId").isEmpty { return copy.chooseParty }
    if !(payment.num("amount") > 0) { return copy.enterAmount }
    var allocated = Decimal(0)
    for allocation in payment.list("allocations") { allocated += Money.dec(allocation.num("amount")) }
    if Money.toMinor(allocated, precision) > minor(payment.num("amount")) { return copy.overApplied }
    for item in openDocs(payment) {
      let applied = payment.list("allocations").first { $0.str("documentId") == item.doc.rid }?.num("amount") ?? 0
      if minor(applied) > minor(item.available) {
        return t(
          "{number} only has {amount} left to pay.",
          ["number": item.doc.str("number"), "amount": format.money(item.available, item.doc.text("currency"))])
      }
    }
    if payment.str("method") == "credit_note" {
      let credit = credits(payment).first { $0.rid == payment.str("creditId") }
      guard let credit else { return copy.chooseCredit }
      let available = PmPaymentMainCard.available(credit, before: original, currency: payment.str("currency"))
      if minor(payment.num("amount")) > minor(available) {
        return copy.creditAvailable(format.money(available, payment.text("currency")))
      }
    }
    let legacy = payment.str("method") == "cheque" && payment.obj("cheque") == nil && original?.obj("cheque") == nil
      && original?.str("method") == "cheque"
    if payment.str("method") == "cheque" && !legacy
      && (payment.obj("cheque")?.str("number") ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    {
      return t("Enter the cheque number.")
    }
    let check = PmPaymentMainCard.cashCheck(model.one.company, payment, side: side)
    switch check {
    case .overLimit, .banned:
      if !cashConfirmed { return t("Confirm the cash payment first.") }
    default:
      break
    }
    return nil
  }

  /// The payment's files and those picked now, kept until it saves.
  private func filesCard(_ current: JSONValue) -> some View {
    let stored = model.one.records(.attachments).filter { file in
      file.str("ownerId") == current.rid && !files.removed.contains(file.rid)
    }
    return Card {
      CardHeader(t("Attachments"), description: t("A scan of the cheque or the transfer receipt."))
      CardBody {
        DcDraftAttachmentList(
          files: $files.added, editable: OneData.canWrite(.attachments) && PmUI.edits(model), stored: stored,
          onRemoveStored: { id in files.removed.append(id) })
      }
    }
  }

  /// `attachments.commit(company.id)`: the files picked saved with the
  /// payment, those taken off removed. False when one of them wasn't.
  private func commitFiles(_ ownerId: String) async -> Bool {
    let changes = files
    files = DcFileChanges()
    guard changes.dirty else { return true }
    return await DcDraftFiles.commit(model, changes, ownerId: ownerId)
  }

  private func save() async {
    guard let input = toSave, !saving else { return }
    if let problem = problem(input) {
      model.toast = Toast(kind: .error, message: problem)
      return
    }
    saving = true
    defer { saving = false }
    let one = model.one
    let link = one.writeLink
    let tr = PmUI.words
    do {
      let saved = try await one.write { ctx in try PmPayments.savePayment(ctx, input, link: link, tr: tr) }
      // The payment is saved even when its files can't be: say so.
      if await commitFiles(input.rid) {
        model.confirm(t("Payment {number} saved", ["number": saved.str("number")]), haptic: .money)
      } else {
        model.toast = Toast(
          kind: .error,
          message: t(
            "Payment {number} saved, but its files were not. Attach them again on the payment.",
            ["number": saved.str("number")]))
      }
      original = payment
      finish(saved.rid)
    } catch let wait as PmChequeConfirmationRequired {
      // A new cheque is sent at once; a change says why, for the approver.
      if id == nil {
        await send(wait.ask, reason: "")
      } else {
        note = ""
        asking = wait.ask
      }
    } catch {
      PmUI.fail(model, error)
    }
  }

  private func sendAsked() async {
    guard let ask = asking else { return }
    sending = true
    defer { sending = false }
    await send(ask, reason: note)
  }

  /// Sends the cheque for an approver's confirmation.
  private func send(_ ask: PmChequeAsk, reason: String) async {
    let link = model.one.writeLink
    let tr = PmUI.words
    do {
      try await model.one.write { ctx in
        try PmChequeApprovals.requestConfirmation(ctx, ask, reason: reason, byName: ctx.userName, link: link, tr: tr)
      }
      // Its scans go with the request.
      _ = await commitFiles(payment?.rid ?? "")
      model.confirm(t("Sent for confirmation. The cheque is recorded once an approver confirms it."), haptic: .send)
      asking = nil
      original = payment
      if let id {
        router.leaveForm(for: Route.payment(direction, id: id))
      } else {
        // The cheque register's list of cheques waiting for confirmation.
        let waiting = "/cheques?tab=\(direction == .made ? "issued" : "received")&filter=pending"
        if router.path.isEmpty {
          router.go(path: waiting)
        } else {
          router.back()
          router.push(path: waiting)
        }
      }
    } catch {
      PmUI.fail(model, error)
    }
  }

  /// The payment's own page.
  private func finish(_ savedId: String) {
    router.leaveForm(for: Route.payment(direction, id: savedId))
  }
}

/// Who, how much, when and how.
struct PmPaymentMainCard: View {
  @Binding var payment: JSONValue
  let copy: PmFormCopy
  let side: String
  let settled: Bool
  @Binding var cashConfirmed: Bool
  let credits: [JSONValue]
  let before: JSONValue?
  let onParty: (String) -> Void
  let onMethod: (String) -> Void
  var isNew = false
  @Environment(AppModel.self) private var model

  var body: some View {
    let one = model.one
    let company = one.company
    let format = one.format
    let method = payment.str("method")
    let currency = payment.str("currency")
    let companyCurrency = company?.str("currency") ?? "KWD"
    let credit = method == "credit_note"
    let cheque = method == "cheque"
    Card {
      CardBody {
        Field(copy.party) {
          Combobox(
            selection: partyBinding, options: PmUI.parties(one, out: side == "out", chosen: payment.str("clientId")),
            placeholder: copy.who, searchPlaceholder: copy.searchParties,
            recent: { RecentChoices.contacts(model.one, purchase: side == "out") })
          .disabled(settled)
        }
        Field(copy.amount) {
          DcAmountField(value: $payment.dcDouble("amount"), allowNegative: false).disabled(settled)
        }
        Field(t("Date")) {
          DateField(value: dateBinding)
        }
        Field(t("Method"), hint: PmUI.noCashHint(company, direction: side)) {
          if settled {
            Text(t("Cheque")).font(.web(16)).frame(maxWidth: .infinity, alignment: .leading)
          } else {
            Select(selection: methodBinding, options: PmUI.methods(company, direction: side, current: method))
          }
        }
        if !credit && !cheque {
          Field(copy.account, hint: copy.accountHint) {
            Select(
              selection: accountBinding,
              options: PmUI.paymentAccounts(one, direction: side, method: method, chosen: payment.str("accountId")))
          }
        }
        if !credit && currency != companyCurrency {
          Field(t("Exchange rate"), hint: rateHint(companyCurrency)) {
            DcAmountField(value: $payment.dcDouble("exchangeRate"), allowNegative: false).disabled(settled)
          }
        }
        if credit {
          Field(copy.credit, hint: creditHint(format: format)) {
            Select(selection: creditBinding, options: creditOptions(format: format))
          }
        }
        MoreFields(
          PmMethods.takesFee(method, side) ? t("Currency, fee, reference and notes") : t("Currency, reference and notes"),
          folds: isNew, needs: currency != companyCurrency
        ) {
          Field(t("Currency")) {
            Select(selection: currencyBinding, options: DcOptions.currencies())
          }
          if !PmMethods.providersFor(method).isEmpty {
            Field(t("Provider"), optional: true) {
              Select(selection: providerBinding, options: PmUI.providers(method))
            }
          }
          if PmMethods.takesFee(method, side) {
            Field(t("Fee"), hint: feeHint(format: format), optional: true) {
              DcAmountField(value: $payment.dcDouble("fee"), allowNegative: false)
            }
          }
          Field(t("Reference"), optional: true) {
            DcTextField(text: $payment.dcString("reference"), placeholder: t("Transaction ID or KNET reference"))
          }
          Field(t("Notes"), optional: true) {
            DcTextArea(text: $payment.dcString("notes"), lines: 2)
          }
        }
        PmCashNotice(
          company: company, check: PmPaymentMainCard.cashCheck(company, payment, side: side),
          confirmed: $cashConfirmed)
      }
    }
  }

  /// `useCashCheck`: the cash rules for the payment as it stands.
  static func cashCheck(_ company: JSONValue?, _ payment: JSONValue, side: String) -> PmMethods.CashCheck {
    let activity = KuwaitRules.kuwaitProfile(company)["activity"]?.string
    let kwd = PmMethods.kwdValue(
      payment.num("amount"), payment.str("currency"), company?.str("currency") ?? "KWD", payment.number("exchangeRate"))
    return PmMethods.checkCash(activity, payment.str("method"), side, kwd)
  }

  /// What a credit note has left to apply, with what this payment held on it.
  static func available(_ credit: JSONValue, before: JSONValue?, currency: String) -> Double {
    let held = before?.str("creditId") == credit.rid ? (before?.num("amount") ?? 0) : 0
    let sum = Money.dec(credit.obj("totals")?.num("balance") ?? 0) + Money.dec(held)
    return Money.toNumber(Money.round(sum, Money.precision(currency)))
  }

  private func feeHint(format: CompanyFormat) -> String {
    let fee = payment.num("fee")
    guard fee > 0 else { return t("What KNET, the bank or the provider keeps. Recorded as KNET and card fees.") }
    let precision = Money.precision(payment.str("currency"))
    let left = Money.toNumber(Money.round(Money.dec(payment.num("amount")) - Money.dec(fee), precision))
    return t("{amount} reaches the account after the fee.", ["amount": format.money(left, payment.text("currency"))])
  }

  private func rateHint(_ base: String) -> String {
    let rate = payment.number("exchangeRate").flatMap { $0 == 0 ? nil : Money.jsString($0) } ?? "?"
    return t(
      "1 {currency} = {rate} {base} on the payment date", ["currency": payment.str("currency"), "rate": rate, "base": base])
  }

  private func creditHint(format: CompanyFormat) -> String? {
    guard let chosen = credits.first(where: { $0.rid == payment.str("creditId") }) else { return nil }
    let available = PmPaymentMainCard.available(chosen, before: before, currency: payment.str("currency"))
    return t("{amount} available", ["amount": format.money(available, payment.text("currency"))])
  }

  private func creditOptions(format: CompanyFormat) -> [SelectOption<String>] {
    let first = SelectOption("", credits.isEmpty ? copy.noCredits : copy.chooseCreditOption)
    let listed = credits.map { credit in
      let amount = format.money(credit.obj("totals")?.num("balance") ?? 0, credit.text("currency"))
      return SelectOption(credit.rid, "\(credit.str("number")) · \(t("{amount} available", ["amount": amount]))")
    }
    return [first] + listed
  }

  private var partyBinding: Binding<String?> {
    Binding<String?>(
      get: { payment.text("clientId") },
      set: { picked in
        if let picked { onParty(picked) }
      })
  }

  private var currencyBinding: Binding<String> {
    Binding<String>(
      get: { payment.str("currency") },
      set: { currency in
        payment.set("currency", .string(currency))
        payment.set("allocations", .array([]))
        payment.set("creditId", .null)
      })
  }

  /// `onChange`: only another method changes it, as a select's change event.
  private var methodBinding: Binding<String> {
    Binding<String>(
      get: { payment.str("method") },
      set: { picked in
        if picked != payment.str("method") { onMethod(picked) }
      })
  }

  /// `iso || today()`: a date cleared is today's.
  private var dateBinding: Binding<String> {
    Binding<String>(
      get: { payment.str("date") },
      set: { iso in payment.set("date", .string(iso.isEmpty ? ISODates.today() : iso)) })
  }

  private var providerBinding: Binding<String> {
    Binding<String>(
      get: { payment.str("provider") },
      set: { picked in payment.set("provider", picked.isEmpty ? JSONValue.null : JSONValue.string(picked)) })
  }

  private var accountBinding: Binding<String> {
    Binding<String>(
      get: { payment.str("accountId") },
      set: { picked in payment.set("accountId", picked.isEmpty ? JSONValue.null : JSONValue.string(picked)) })
  }

  private var creditBinding: Binding<String> {
    Binding<String>(
      get: { payment.str("creditId") },
      set: { picked in
        let credit = credits.first { $0.rid == picked }
        payment.set("creditId", picked.isEmpty ? JSONValue.null : JSONValue.string(picked))
        if let credit {
          payment.set("reference", credit["number"] ?? "")
          payment.set("amount", .number(credit.obj("totals")?.num("balance") ?? 0))
        }
      })
  }
}

/// The cheque of a payment by cheque, where it waits, and what saving it does.
struct PmPaymentChequeCard: View {
  @Binding var payment: JSONValue
  let side: String
  let before: JSONValue?
  let settled: Bool
  let waits: Bool
  /// A payment being recorded (`!id`), not one being changed.
  let isNew: Bool
  @Environment(AppModel.self) private var model

  var body: some View {
    let format = model.one.format
    let legacy = payment.obj("cheque") == nil && before?.str("method") == "cheque" && before?.obj("cheque") == nil
    let status = payment.obj("cheque").map { StatusMeta.cheque($0.str("status"), outgoing: side == "out") }
    Card {
      CardHeader(t("Cheque"), description: legacy ? nil : heldIn) {
        if let status { Badge(status: status) }
      }
      CardBody {
        if legacy {
          CtNote(
            .info,
            lines: [t("This cheque was recorded before cheques were tracked, so it is not in the cheque register.")])
        } else if payment.obj("cheque") != nil {
          PmChequeFields(cheque: chequeBinding, direction: side, paymentDate: payment.str("date"))
        }
        if let printed = before?.obj("cheque")?.text("printedAt"), !settled {
          CtNote(
            .warning,
            lines: [
              t(
                "This cheque was printed on {date}. Saving another amount, payee, number, bank or date marks the printed leaf spoiled: destroy it and print the cheque again.",
                ["date": format.dateTime(printed)])
            ])
        }
        if settled {
          CtNote(
            .info, lines: [t("This cheque has its own entries now. Only the notes and the documents it pays can change.")])
        }
        if waits {
          CtNote(.warning, lines: [waitText(format: format)])
        }
      }
    }
  }

  private func waitText(format: CompanyFormat) -> String {
    if !isNew {
      return t(
        "This change waits for an approver’s confirmation. The cheque stays as it is until it is confirmed.")
    }
    return t(
      "This cheque waits for an approver’s confirmation. It is recorded, numbered and paid against the documents once confirmed, dated {date}.",
      ["date": format.date(payment.text("date"))])
  }

  /// "Held in 1150 Post-dated cheques received until it clears."
  private var heldIn: String {
    let key = side == "out" ? "chequesIssued" : "chequesReceived"
    let template = AwBooks.template(model.one.company ?? .null)
    let account = PmMethods.findAccount(PmUI.accounts(model.one), key, template: template)
    let spec = PmMethods.accounts[key]
    let name: String
    if let account {
      name = PmUI.accountLabel(account)
    } else {
      name = "\(spec?.code ?? "") \(LanguageStore.shared.isArabic ? (spec?.nameAr ?? "") : (spec?.name ?? ""))"
    }
    return side == "out"
      ? t("Held in {account} until the vendor presents it.", ["account": name])
      : t("Held in {account} until it clears.", ["account": name])
  }

  private var chequeBinding: Binding<JSONValue> {
    Binding<JSONValue>(
      get: { payment.obj("cheque") ?? .object([:]) },
      set: { cheque in payment.set("cheque", cheque) })
  }
}

/// The open documents and how much of the payment goes to each.
struct PmAllocationsCard: View {
  @Binding var payment: JSONValue
  let copy: PmFormCopy
  let open: [PmOpenDoc]
  let autoApply: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    let currency = payment.text("currency")
    let precision = Money.precision(payment.str("currency"))
    let allocated = Money.round(
      payment.list("allocations").reduce(Decimal(0)) { $0 + Money.dec($1.num("amount")) }, precision)
    let unapplied = Money.round(Money.dec(payment.num("amount")) - allocated, precision)
    Card {
      CardHeader(copy.applyTitle, description: copy.applyDescription) {
        if !open.isEmpty {
          WebButton(t("Apply oldest first"), icon: .wand2, variant: .outline, size: .sm) { autoApply() }
            .disabled(!(payment.num("amount") > 0))
        }
      }
      if payment.str("clientId").isEmpty {
        CtEmptyText(copy.pickPartyFirst, centered: true)
      } else if open.isEmpty {
        CtEmptyText(copy.noOpenDocs(payment.str("currency")), centered: true)
      } else {
        VStack(spacing: 0) {
          ForEach(open) { item in
            row(item, format: format)
          }
        }
      }
      HStack(spacing: 16) {
        Spacer(minLength: 0)
        Text("\(t("Applied")) \(format.money(Money.toNumber(allocated), currency))")
          .foregroundStyle(palette.slate(500))
        Text("\(t("Unapplied")) \(format.money(Money.toNumber(unapplied), currency))")
          .foregroundStyle(unapplied < 0 ? palette[.red(600)] : palette.slate(500))
      }
      .font(.web(14, tabular: true))
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
    }
  }

  private func row(_ item: PmOpenDoc, format: CompanyFormat) -> some View {
    let doc = item.doc
    let due = format.date(doc.text("dueDate"))
    return HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        number(doc)
        Text("\(t("Due")) \(due.isEmpty ? "—" : due) · \(format.money(item.available, doc.text("currency")))")
          .font(.web(12, tabular: true))
          .foregroundStyle(palette.slate(500))
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      DcAmountField(value: allocation(doc.rid), allowNegative: false)
        .frame(width: 130)
        .accessibilityLabel(Text(t("Amount applied to {number}", ["number": doc.str("number")])))
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
  }

  /// The document's number, opening it (pushed over the form, which keeps its
  /// changes), and "Draft" on one not issued yet.
  private func number(_ doc: JSONValue) -> some View {
    HStack(spacing: 8) {
      Button {
        Haptics.play(.tap)
        router.push(DcWrite.viewRoute(doc))
      } label: {
        Text(doc.str("number")).font(.web(14, .medium)).foregroundStyle(palette.primary(700))
      }
      .buttonStyle(.plain)
      if doc.str("status") == "draft" {
        Badge(t("Draft"))
      }
    }
  }

  /// `setAllocation(docId, amount)`: the document's amount, none when 0.
  private func allocation(_ docId: String) -> Binding<Double> {
    Binding<Double>(
      get: { payment.list("allocations").first { $0.str("documentId") == docId }?.num("amount") ?? 0 },
      set: { amount in
        var rest = payment.list("allocations").filter { $0.str("documentId") != docId }
        if amount != 0 { rest.append(["documentId": .string(docId), "amount": .number(amount)]) }
        payment.set("allocations", .array(rest))
      })
  }
}
