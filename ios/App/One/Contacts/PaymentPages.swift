import MahamKit
import MessageUI
import SwiftUI

// Payments received and payments made (`src/apps/books/pages/payments/list.tsx`,
// `detail.tsx`): one `payments` table, `direction: "out"` for money paid to
// vendors, anything else received from clients.

/// The wording of the payment pages for each direction (`PAYMENT_COPY`).
struct CtPaymentCopy {
  let direction: PaymentDirection

  var out: Bool { direction == .made }
  var title: String { out ? t("Payments made") : t("Payments received") }
  var description: String {
    out ? t("Money paid to vendors and vendor credits applied.") : t("Money received and credit notes applied.")
  }
  var party: String { out ? t("Vendor") : t("Client") }
  var credit: String { out ? t("Vendor credit") : t("Credit note") }
  var account: String { out ? t("Paid from") : t("Deposit to") }
  var total: String { out ? t("Total paid") : t("Total received") }
  var empty: String {
    out
      ? t("Record what you pay vendors to keep bill balances up to date.")
      : t("Record payments as they arrive to keep invoice balances up to date.")
  }
  var notApplied: String { out ? t("Not applied to any bill.") : t("Not applied to any invoice.") }
  var deletedDoc: String { out ? t("Deleted bill") : t("Deleted invoice") }
  var unapplied: String { out ? t("Unapplied (advance to the vendor)") : t("Unapplied (client credit)") }
  var openParty: String { out ? t("Open vendor") : t("Open client") }
  var contactKind: ContactKind { out ? .vendor : .customer }

  /// "KD 400.000 from Blue Harbour Cafe", or from an unknown client.
  func from(amount: String, name: String?) -> String {
    guard let name, !name.isEmpty else {
      return out
        ? t("{amount} to an unknown vendor", ["amount": amount])
        : t("{amount} from an unknown client", ["amount": amount])
    }
    return out
      ? t("{amount} to {name}", ["amount": amount, "name": name])
      : t("{amount} from {name}", ["amount": amount, "name": name])
  }
}

// MARK: The list

/// `/payments`, `/payments-made`: a method filter, search, one row per
/// payment (newest first) and the totals.
struct CtPaymentListPage: View {
  let direction: PaymentDirection
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let copy = CtPaymentCopy(direction: direction)
    let one = model.one
    let format = one.format
    let payments = self.payments
    let numbers = documentNumbers
    // `withFiles`: the payments with a file attached, for the paperclip.
    let withFiles = Set(one.records(.attachments).map { $0.str("ownerId") })
    CtListPage(
      title: copy.title, description: copy.description, records: payments.map(Rec.init),
      filter: .select(methodOptions(payments)), initial: "",
      matches: { record, method in method.isEmpty || record.raw.str("method") == method },
      searchPlaceholder: t("Search payments…"),
      searchText: { CtPaymentListPage.searchText($0.raw, one: one, numbers: numbers) },
      newLabel: recordLabel, onNew: record,
      emptyIcon: .creditCard, emptyTitle: t("No payments yet"), emptyDescription: copy.empty,
      noMatch: t("No payments match."),
      export: { visible in csv(visible.map(\.raw), numbers: numbers) },
      swipes: true
    ) { record in
      CtPaymentRow(
        payment: record.raw, format: format, direction: direction, numbers: numbers,
        files: withFiles.contains(record.id)
      )
      .rowActions { actions(record.raw) }
    } footer: { visible in
      CtPaymentFooter(payments: visible.map(\.raw), format: format, label: copy.total)
    }
  }

  /// Its voucher; the client (or vendor); a change.
  private func actions(_ payment: JSONValue) -> RowActions {
    var actions = RowActions()
    // A credit note applied is no money received: it has no voucher, as on its page.
    if payment.str("method") != "credit_note" {
      actions.main = RowAction(label: t("Print voucher"), icon: .printer, tint: .blue) {
        CtVoucher.open(CtVoucher.payment(payment, one: model.one), model)
      }
    }
    if PmUI.payments, PmUI.edits(model), !payment.flag("voided") {
      actions.others = [
        RowAction(label: t("Edit"), icon: .pencil, tint: .gray) {
          router.push(.editPayment(direction, id: payment.rid))
        }
      ]
    }
    if let id = payment.text("clientId"), model.one.record(.clients, id) != nil {
      let copy = CtPaymentCopy(direction: direction)
      actions.more = [
        RowAction(label: copy.openParty, icon: direction == .made ? .truck : .userRound) {
          router.push(.contact(copy.contactKind, id: id))
        }
      ]
    }
    return actions
  }

  /// "Record payment", once payments can be saved here.
  private var recordLabel: String? { PmUI.payments && PmUI.edits(model) ? t("Record payment") : nil }

  private var record: (() -> Void)? {
    guard PmUI.payments && PmUI.edits(model) else { return nil }
    let router = self.router
    let direction = self.direction
    return { router.push(.newPayment(direction)) }
  }

  /// This direction's payments, newest first: by date, then number.
  private var payments: [JSONValue] {
    let out = direction == .made
    return model.one.records(.payments)
      .filter { CtPayments.isOut($0) == out }
      .sorted { a, b in
        let (da, db) = (a.str("date"), b.str("date"))
        if da != db { return da > db }
        return ctNumeric(a.str("number"), b.str("number")) == .orderedDescending
      }
  }

  /// `exportCsv`: the payments shown, with the documents each was applied to.
  private func csv(_ payments: [JSONValue], numbers: [String: String]) -> CsvExport {
    let one = model.one
    let copy = CtPaymentCopy(direction: direction)
    let headers = [
      t("Number"), t("Date"), copy.party, t("Method"), t("Reference"), t("Cheque number"), t("Status"),
      t("Currency"), t("Amount"), t("Applied to"), t("Unapplied"),
    ]
    let rows: [[CsvValue]] = payments.map { payment in
      let client = one.record(.clients, payment.str("clientId"))
      let cheque = payment.obj("cheque")
      let status: String
      if let cheque {
        status = t(StatusMeta.cheque(cheque.str("status"), outgoing: direction == .made).label)
      } else {
        status = payment.flag("voided") ? t("Voided") : ""
      }
      let invoices = payment.list("documentIds").compactMap { $0.string.flatMap { numbers[$0] } }
        .filter { !$0.isEmpty }
      return [
        .text(payment.str("number")), .text(payment.str("date")), .text(client.map { localName($0) } ?? ""),
        .text(CtPayments.methodLabel(payment.str("method"))), .text(payment.str("reference")),
        .text(cheque?.str("number") ?? ""), .text(status), .text(payment.str("currency")),
        .number(payment.num("amount")), .text(invoices.joined(separator: " ")),
        .number(payment.flag("voided") ? 0 : CtPayments.unapplied(payment)),
      ]
    }
    return CsvExport(name: CsvExport.dated(direction.rawValue), headers: headers, rows: rows)
  }

  /// Document numbers by id, for the "applied to" line and the search.
  private var documentNumbers: [String: String] {
    var numbers: [String: String] = [:]
    for doc in model.one.records(.documents) { numbers[doc.rid] = doc.str("number") }
    return numbers
  }

  /// "All methods", the methods offered now, then older ones still in use.
  private func methodOptions(_ payments: [JSONValue]) -> [SelectOption<String>] {
    let offered = CtPayments.offered(direction)
    var methods = offered
    for payment in payments {
      let method = payment.str("method")
      if !method.isEmpty, !methods.contains(method) { methods.append(method) }
    }
    return [SelectOption("", t("All methods"))] + methods.map { SelectOption($0, CtPayments.methodLabel($0)) }
  }

  /// Number, contact, reference, cheque number and the documents it paid.
  static func searchText(_ payment: JSONValue, one: OneData, numbers: [String: String]) -> String {
    let contact = one.record(.clients, payment.str("clientId"))
    let invoices = payment.list("documentIds").compactMap { $0.string.flatMap { numbers[$0] } }
    return [
      payment.str("number"), contact?.str("name") ?? "", contact?.str("nameAr") ?? "", payment.str("reference"),
      payment.obj("cheque")?.str("number") ?? "", invoices.joined(separator: " "),
    ].joined(separator: " ")
  }
}

/// A payment in the list: the contact; "number · date"; the method, cheque
/// or reference and what it paid; its cheque's status (or what is not
/// applied yet); a paperclip when files are attached, and the amount, struck
/// through once void. `CtListRow`'s layout, with the web's `line-through`.
struct CtPaymentRow: View {
  let payment: JSONValue
  let format: CompanyFormat
  let direction: PaymentDirection
  let numbers: [String: String]
  /// A file is attached: a paperclip before the amount (`withFiles`).
  var files = false
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    Button {
      Haptics.play(.tap)
      router.push(.payment(direction, id: payment.rid))
    } label: {
      HStack(alignment: .center, spacing: 12) {
        texts.frame(maxWidth: .infinity, alignment: .leading)
        trailing.fixedSize()
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .frame(minHeight: 56)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressedFill(radius: 0, color: .slate(100)))
    .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
  }

  /// The contact, "number · date", the detail line and the badge.
  private var texts: some View {
    let name = model.one.contactName(payment.text("clientId"))
    let subtitle = "\(payment.str("number")) · \(format.date(payment.text("date")))"
    return VStack(alignment: .leading, spacing: 2) {
      Text(name.isEmpty ? "—" : name)
        .font(.web(16, .medium))
        .foregroundStyle(palette.slate(900))
        .lineLimit(1)
      Text(subtitle)
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
        .lineLimit(1)
      if !detail.isEmpty {
        Text(detail)
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
          .lineLimit(2)
      }
      FlowLayout(spacing: 4, lineSpacing: 4) { badge }
        .padding(.top, 4)
    }
  }

  @ViewBuilder private var badge: some View {
    let currency = payment.text("currency")
    let unapplied = payment.flag("voided") ? 0 : CtPayments.unapplied(payment)
    if let status = CtPayments.status(payment) {
      Badge(status: status)
    } else if unapplied > 0 {
      Badge(t("{amount} unapplied", ["amount": format.money(unapplied, currency)]), tone: .amber)
    }
  }

  /// The paperclip and the amount.
  private var trailing: some View {
    HStack(spacing: 6) {
      if files {
        IconView(.paperclip, size: 14, label: t("Files attached"))
          .foregroundStyle(palette.slate(400))
      }
      CtPaymentAmount(
        text: format.money(payment.num("amount"), payment.text("currency")), voided: payment.flag("voided"))
    }
  }

  private var detail: String {
    var parts = [CtPayments.methodLabel(payment.str("method"))]
    if let number = payment.obj("cheque")?.text("number") {
      parts.append(t("Cheque {number}", ["number": number]))
    } else if let reference = payment.text("reference") {
      parts.append(reference)
    }
    let invoices = payment.list("documentIds").compactMap { $0.string.flatMap { numbers[$0] } }
    if !invoices.isEmpty { parts.append(invoices.joined(separator: ", ")) }
    return parts.joined(separator: " · ")
  }
}

/// A payment's amount (14pt, tabular): slate-900 and semibold, or struck
/// through in slate-500 once the payment is void (`line-through`).
struct CtPaymentAmount: View {
  let text: String
  let voided: Bool
  @Environment(\.palette) private var palette

  var body: some View {
    Text(text)
      .font(.web(14, voided ? .regular : .semibold, tabular: true))
      .strikethrough(voided)
      .foregroundStyle(voided ? palette.slate(500) : palette.slate(900))
      .lineLimit(1)
      .environment(\.layoutDirection, .leftToRight)
  }
}

/// Under the list: how many, and the total per currency (credit notes and
/// void payments left out).
struct CtPaymentFooter: View {
  let payments: [JSONValue]
  let format: CompanyFormat
  let label: String
  @Environment(\.palette) private var palette

  var body: some View {
    Text(tp(payments.count, "{count} payment", "{count} payments"))
    ForEach(totals) { sum in
      HStack(spacing: 4) {
        Text(label)
        Text(format.money(sum.total, sum.currency))
          .foregroundStyle(palette.slate(900))
          .fontWeight(.semibold)
          .environment(\.layoutDirection, .leftToRight)
      }
    }
  }

  private var totals: [CurrencyTotal] {
    var sums: [String: Decimal] = [:]
    var order: [String] = []
    for payment in payments where payment.str("method") != "credit_note" && !payment.flag("voided") {
      let currency = payment.text("currency") ?? format.currency
      if sums[currency] == nil { order.append(currency) }
      sums[currency, default: 0] += Money.dec(payment.num("amount"))
    }
    return order.map { currency in
      let rounded = Money.round(sums[currency] ?? 0, Money.precision(currency))
      return CurrencyTotal(currency: currency, total: Money.toNumber(rounded), balance: 0)
    }
  }
}

// MARK: A payment

/// `/payments/:id`, `/payments-made/:id`: the amount and who paid (or was
/// paid), a void payment's reason, the details, the cheque, what it was
/// applied to and its files.
struct CtPaymentPage: View {
  let direction: PaymentDirection
  let id: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var cheques = PmChequeState()

  var body: some View {
    let one = model.one
    let payment = one.record(.payments, id)
    // Links that only know "a payment" land on the right page.
    let shown = payment.map { CtPayments.direction($0) } ?? direction
    let copy = CtPaymentCopy(direction: shown)
    let status = payment.flatMap { CtPayments.status($0) }
    let clientId = payment?.text("clientId")
    let hasContact = clientId.flatMap { one.record(.clients, $0) } != nil
    RecordDetailPage(
      record: payment, title: t("Payment {number}", ["number": payment?.str("number") ?? ""]),
      subtitle: payment.map { subtitle($0, copy: copy) }, breadcrumb: copy.title
    ) {
      if let status { Badge(status: status) }
    } actions: {
      if let clientId, hasContact {
        WebButton(copy.openParty, icon: .userRound, variant: .outline, size: .sm) {
          router.push(.contact(copy.contactKind, id: clientId))
        }
      }
      if let payment, printable(payment) {
        WebButton(t("Print cheque"), icon: .printer, variant: .outline, size: .sm) {
          router.push(.chequePrint(id: payment.rid))
        }
      }
      if let payment, payment.str("method") != "credit_note" {
        CtVoucherButtons(input: CtVoucher.payment(payment, one: model.one))
      }
      if let payment, shown == .received, !payment.flag("voided") {
        WebButton(t("Email receipt"), icon: .mail, variant: .outline, size: .sm) { emailReceipt(payment) }
      }
      if let payment {
        PmPaymentActions(payment: payment, state: cheques)
      }
      if let payment, !payment.flag("voided"), PmUI.payments, PmUI.edits(model) {
        WebButton(t("Edit"), icon: .pencil, variant: .outline, size: .sm) {
          router.push(.editPayment(shown, id: payment.rid))
        }
      }
    } content: {
      if let payment {
        CtPaymentBody(payment: payment, direction: shown)
      }
    }
    .modifier(PmChequeDialogs(payment: payment, state: cheques))
  }

  /// `printable`: a cheque issued, once the company prints cheques, on a bank with a layout, that prints
  /// now or after a leaf is marked spoiled.
  private func printable(_ payment: JSONValue) -> Bool {
    let one = model.one
    guard one.company?["chequePrinting"]?.bool == true, payment.str("direction") == "out", PmUI.payments,
      PmUI.edits(model), let cheque = payment.obj("cheque")
    else { return false }
    let saved = one.records(.chequeLayouts).filter { $0.str("companyId") == one.companyId ?? "" }
    let hasLayout = PmChequePrint.layoutFor(cheque.str("bank"), saved: saved, companyId: one.companyId ?? "") != nil
    return hasLayout && PmChequePrint.printableAfterLeaf(PmChequePrint.printRefusal(payment))
  }

  /// `receipt`: an email to the client from the company's payment template (Settings → Emails).
  private func emailReceipt(_ payment: JSONValue) {
    let one = model.one
    let format = one.format
    let company = one.company ?? .null
    let client = payment.text("clientId").flatMap { one.record(.clients, $0) }
    let contacts = client?["contacts"]?.array ?? []
    let contact = contacts.first { $0["primary"]?.bool == true } ?? contacts.first
    let email = contact?.text("email") ?? client?.text("email") ?? ""
    let values: [String: String] = [
      "client": client?.str("name") ?? "",
      "contact": contact?.text("name") ?? client?.text("name") ?? "there",
      "number": payment.str("number"),
      "amount": format.money(payment.num("amount"), payment.text("currency")),
      "balance": "", "issueDate": format.date(payment.text("date")), "dueDate": "",
      "company": company.str("name"), "paymentLink": "",
    ]
    let template = company["emailTemplates"]?["payment"]
    let subject = CtEmail.fill(template?.str("subject") ?? "", values)
    let body = CtEmail.fill(template?.str("body") ?? "", values)
    let to = email.isEmpty ? [] : [email]
    if MFMailComposeViewController.canSendMail() {
      Presenter.mail(to: to, subject: subject, body: body, attachment: nil) { _ in }
    } else if let url = CtEmail.mailto(to: to, subject: subject, body: body) {
      UIApplication.shared.open(url)
    }
  }

  private func subtitle(_ payment: JSONValue, copy: CtPaymentCopy) -> String {
    let format = model.one.format
    let amount = format.money(payment.num("amount"), payment.text("currency"))
    return copy.from(amount: amount, name: model.one.contactName(payment.text("clientId")))
  }
}

/// The cards of a payment's page.
struct CtPaymentBody: View {
  let payment: JSONValue
  let direction: PaymentDirection
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let copy = CtPaymentCopy(direction: direction)
    let format = model.one.format
    let status = CtPayments.status(payment)
    if payment.flag("voided") {
      CtVoidNotice(payment: payment)
    }
    CtPaymentChequeApprovals(paymentId: payment.rid)
    CtInfoCard(t("Details"), rows: detailRows(copy: copy, format: format))
    if let cheque = payment.obj("cheque") {
      let rows = chequeRows(format: format)
      Card {
        CardHeader(t("Cheque")) {
          if let status { Badge(status: status) }
        }
        VStack(spacing: 0) {
          CtDetailRows(rows: rows.printed, inset: 20)
          // `printedLeafChanged`: an issued cheque changed on another device after its leaf was printed.
          if direction == .made && cheque.str("status") == "held" && PmChequePrint.printedLeafChanged(payment) {
            CtNote(
              .warning,
              lines: [
                t(
                  "The cheque was changed on another device after leaf {number} was printed: the leaf no longer matches it. Mark the leaf spoiled on Print cheque before the cheque is handed over.",
                  ["number": PmChequeRules.printedLeafNumber(cheque)])
              ]
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
          }
          let rest = rows.after.filter { !$0.value.isEmpty }
          if !rest.isEmpty {
            CtDetailRows(rows: rest, inset: 20)
              .overlay(alignment: .top) { RowSeparator() }
          }
        }
        .padding(.vertical, 4)
      }
    }
    CtRowsCard(t("Applied to")) {
      if payment.list("allocations").isEmpty {
        CtEmptyText(copy.notApplied)
      } else {
        ForEach(Array(payment.list("allocations").enumerated()), id: \.offset) { _, allocation in
          allocationRow(allocation, copy: copy, format: format)
        }
      }
    }
    CtRowsCard(t("Attachments"), description: t("A scan of the cheque or the transfer receipt.")) {
      AttachmentEditor(
        ownerId: payment.rid, emptyText: t("No files attached."),
        editable: PmUI.payments)
    }
  }

  private var money: (Double) -> String {
    let format = model.one.format
    let currency = payment.text("currency")
    return { format.money($0, currency) }
  }

  private var files: [JSONValue] {
    let id = payment.rid
    return model.one.records(.attachments).filter { $0.str("ownerId") == id }
  }

  /// The account the money went into (or came from), as the ledger picks it:
  /// the one stored, else cash or bank by the method.
  private var account: JSONValue? {
    let accounts = model.one.records(.accounts)
    let method = payment.str("method")
    let role = method == "cash" || method == "cod" ? "cash" : "bank"
    if let id = payment.text("accountId"), let stored = accounts.first(where: { $0.rid == id }) { return stored }
    return accounts.first { $0.str("role") == role } ?? accounts.first { $0.str("role") == "bank" }
  }

  private func detailRows(copy: CtPaymentCopy, format: CompanyFormat) -> [CtRow] {
    let one = model.one
    let money = self.money
    var rows: [CtRow] = []
    rows.append(CtRow(t("Amount"), money(payment.num("amount")), strong: true, tabular: true))
    rows.append(CtRow(t("Date"), format.date(payment.text("date"))))
    rows.append(CtRow(t("Method"), CtPayments.methodLabel(payment.str("method"))))
    if let provider = payment.text("provider") {
      rows.append(CtRow(t("Provider"), CtPayments.providerLabel(provider)))
    }
    let fee = payment.num("fee")
    if fee != 0 {
      let feeAccount = payment.text("feeAccountId").flatMap { one.record(.accounts, $0) }
      rows.append(CtRow(t("Fee"), "\(money(fee)) (\(ctAccountLabel(feeAccount)))", tabular: true))
    }
    if payment.str("method") != "credit_note" {
      let label = payment.obj("cheque") != nil ? t("Held in") : copy.account
      rows.append(CtRow(label, ctAccountLabel(account)))
    }
    rows.append(CtRow(t("Reference"), payment.str("reference")))
    if let creditId = payment.text("creditId"), let credit = one.record(.documents, creditId) {
      let route = DocType(rawValue: credit.str("type")).map { $0.route(credit.rid) }
      rows.append(CtRow(copy.credit, credit.str("number"), route: route))
    }
    let unapplied = payment.flag("voided") ? 0 : CtPayments.unapplied(payment)
    if unapplied > 0 {
      rows.append(CtRow(copy.unapplied, money(unapplied), tabular: true, tone: .amber(700)))
    }
    rows.append(CtRow(t("Notes"), payment.str("notes"), multiline: true))
    return rows
  }

  /// The cheque's lines up to when it was printed, and those after (the
  /// warning about a changed leaf goes between, as on the web).
  private func chequeRows(format: CompanyFormat) -> (printed: [CtRow], after: [CtRow]) {
    guard let cheque = payment.obj("cheque") else { return ([], []) }
    let one = model.one
    var rows: [CtRow] = []
    rows.append(CtRow(t("Cheque number"), cheque.str("number")))
    rows.append(CtRow(t("Bank"), CtCheques.bankName(cheque.str("bank"))))
    rows.append(CtRow(t("Cheque date"), format.date(cheque.text("date"))))
    rows.append(CtRow(direction == .made ? t("Pay to") : t("Drawer"), cheque.str("drawer")))
    rows.append(CtRow(t("Civil ID"), cheque.str("drawerCivilId")))
    if let printed = cheque.text("printedAt") {
      let crossed = cheque.flag("crossed") ? " · \(t("A/C payee only"))" : ""
      rows.append(CtRow(t("Printed on"), format.dateTime(printed) + crossed))
    }
    let printedRows = rows
    rows = []
    let spoiled = cheque.list("spoiledLeaves").map { $0.str("number") }.filter { !$0.isEmpty }
    rows.append(CtRow(t("Spoiled leaves"), spoiled.joined(separator: ", ")))
    rows.append(CtRow(t("Deposited on"), format.date(cheque.text("depositedOn"))))
    if let cleared = cheque.text("clearedOn") {
      let bank = cheque.text("bankAccountId").flatMap { one.record(.accounts, $0) }
      rows.append(CtRow(t("Cleared on"), "\(format.date(cleared)) · \(ctAccountLabel(bank))"))
    }
    if let returned = cheque.text("returnedOn") {
      rows.append(CtRow(t("Returned on"), "\(format.date(returned)) · \(cheque.str("returnReason"))"))
    }
    if let journal = cheque.text("clearingJournalId") {
      rows.append(CtRow(t("Clearing entry"), t("View entry"), route: .journal(id: journal)))
    }
    if let other = linked(cheque.text("replacesId")) { rows.append(linkRow(t("Replaces"), other)) }
    if let other = linked(cheque.text("replacedById")) { rows.append(linkRow(t("Replaced by"), other)) }
    return (printedRows, rows)
  }

  private func linked(_ id: String?) -> JSONValue? {
    id.flatMap { model.one.record(.payments, $0) }
  }

  /// "Cheque 100482 · PAY-0051", opening that payment.
  private func linkRow(_ label: String, _ other: JSONValue) -> CtRow {
    let cheque = t("Cheque {number}", ["number": other.obj("cheque")?.str("number") ?? ""])
    return CtRow(
      label, "\(cheque) · \(other.str("number"))", route: .payment(CtPayments.direction(other), id: other.rid))
  }

  private func allocationRow(_ allocation: JSONValue, copy: CtPaymentCopy, format: CompanyFormat) -> some View {
    let doc = model.one.record(.documents, allocation.str("documentId"))
    let route = doc.flatMap { found in DocType(rawValue: found.str("type")).map { $0.route(found.rid) } }
    return CtAllocationRow(
      title: doc?.text("number") ?? copy.deletedDoc,
      subtitle: doc.map { format.date($0.text("issueDate")) },
      amount: money(allocation.num("amount")), voided: payment.flag("voided"),
      action: opening(route))
  }

  private func opening(_ route: Route?) -> (() -> Void)? {
    guard let route else { return nil }
    return { router.push(route) }
  }
}

/// A document a payment was applied to (`ListRow`'s layout): its number and
/// date, opening it, and the amount, struck through once the payment is void.
private struct CtAllocationRow: View {
  let title: String
  let subtitle: String?
  let amount: String
  let voided: Bool
  let action: (() -> Void)?
  @Environment(\.palette) private var palette

  var body: some View {
    Group {
      if let action {
        Button {
          Haptics.play(.tap)
          action()
        } label: {
          content
        }
        .buttonStyle(PressedFill(radius: 0, color: .slate(100)))
      } else {
        content
      }
    }
    .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
  }

  private var content: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.web(16, .medium))
          .foregroundStyle(palette.slate(900))
          .lineLimit(1)
        if let subtitle {
          Text(subtitle)
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      CtPaymentAmount(text: amount, voided: voided).fixedSize()
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(minHeight: 56)
    .contentShape(Rectangle())
  }
}

/// A void payment's notice (`role="status"`): why, that it no longer counts,
/// and the payment that replaced its cheque, its number opening it (the web's
/// `<Link>` inside the sentence). `CtNote`'s danger look.
private struct CtVoidNotice: View {
  let payment: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  /// Stands for the payment's number in the translated sentence until it is put in.
  private static let marker = "\u{E000}"

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    HStack(alignment: .top, spacing: 10) {
      IconView(.triangleAlert, size: 20)
        .foregroundStyle(palette[.red(500)])
        .padding(.top, 1)
      VStack(alignment: .leading, spacing: 4) {
        Text(t("This payment is void: {reason}", ["reason": payment.text("voidReason") ?? t("Voided")]))
          .font(.web(14, .medium))
        Text(t("It no longer counts in the books or against the documents it paid.")).font(.web(14))
        if let replacement {
          replaced(replacement)
        }
      }
      .foregroundStyle(palette[.red(900)])
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(palette[.red(50)], in: shape)
    .border(palette[.red(200)], in: shape)
    .accessibilityElement(children: .contain)
  }

  /// The payment that replaced this one's cheque.
  private var replacement: JSONValue? {
    payment.obj("cheque")?.text("replacedById").flatMap { model.one.record(.payments, $0) }
  }

  /// "Replaced by payment PAY-0052.", the number underlined and opening it.
  private func replaced(_ replacement: JSONValue) -> some View {
    let parts = t("Replaced by payment {payment}.", ["payment": CtVoidNotice.marker])
      .components(separatedBy: CtVoidNotice.marker)
    var sentence = AttributedString(parts.first ?? "")
    var number = AttributedString(replacement.str("number"))
    number.link = URL(string: "maham-payment://replacement")
    number.underlineStyle = Text.LineStyle.single
    number.font = Font.web(14, .medium)
    sentence += number
    sentence += AttributedString(parts.dropFirst().joined(separator: CtVoidNotice.marker))
    return Text(sentence)
      .font(.web(14))
      .fixedSize(horizontal: false, vertical: true)
      .tint(palette[.red(900)])
      .environment(\.openURL, OpenURLAction { url in follow(url, to: replacement) })
  }

  /// The replacement's page, in the app; any other address goes nowhere.
  private func follow(_ url: URL, to replacement: JSONValue) -> OpenURLAction.Result {
    guard url.scheme == "maham-payment" else { return .discarded }
    Haptics.play(.tap)
    router.push(.payment(CtPayments.direction(replacement), id: replacement.rid))
    return .handled
  }
}

/// `PaymentChequeApprovals` (src/features/approvals/cheque-approvals.tsx): on
/// a payment's page, the cheque request waiting on it (a change or its
/// deletion), or the last one that was turned down or confirmed but not
/// recorded, so whoever asked sees why. It is the request as Approvals and
/// the cheque register show it: approvers confirm or reject it here, whoever
/// asked takes it back.
struct CtPaymentChequeApprovals: View {
  let paymentId: String
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    if let request = latest, ["pending", "rejected", "approved"].contains(request.str("status")) {
      let pending = request.str("status") == "pending"
      Card {
        HStack(spacing: 8) {
          IconView(.clipboardCheck, size: 16)
            .foregroundStyle(palette[.amber(600)])
            .accessibilityHidden(true)
          Text(pending ? t("Waiting for confirmation") : t("Cheque confirmation")).webText(.cardTitle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
        CardBody {
          SuRequestCard(request: request)
        }
      }
      .overlay {
        if pending {
          RoundedRectangle(cornerRadius: WebRadius.xl).stroke(palette[.amber(500)].opacity(0.4), lineWidth: 1)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel(Text(t("Cheque confirmation")))
    }
  }

  /// The payment's latest cheque request (`requestedAt`, newest first).
  private var latest: JSONValue? {
    model.one.records(.approvals)
      .filter { $0.str("subjectId") == paymentId && PmConfirm.isChequeRequest($0) }
      .max { $0.str("requestedAt") < $1.str("requestedAt") }
  }
}

/// The web's vouchers (`src/apps/books/pages/payments/voucher.tsx`): what they are made from.
@MainActor
enum CtVoucher {
  /// A voucher in the iPhone's viewer, to print or share.
  @MainActor
  static func open(_ input: JSONValue, _ model: AppModel) {
    Task { @MainActor in
      do {
        let made = try await PDFRenderer.shared.voucher(input)
        FileViewer.show(try AppFiles.write(made.data, name: made.name, type: "application/pdf", key: "voucher"))
      } catch {
        model.toast = Toast(kind: .error, message: DcPdf.message(error))
      }
    }
  }

  /// A payment's voucher: its party and the documents it paid.
  static func payment(_ payment: JSONValue, one: OneData) -> JSONValue {
    let docs = payment.list("documentIds").compactMap { $0.string.flatMap { one.record(.documents, $0) } }
    return .object([
      "kind": "payment", "source": payment, "company": one.company ?? .null,
      "party": payment.text("clientId").flatMap { one.record(.clients, $0) } ?? .null, "documents": .array(docs),
    ])
  }

  /// An expense's voucher: the vendor, where the money came from (the bank when none is named) and the category.
  static func expense(_ expense: JSONValue, one: OneData) -> JSONValue {
    let paidFrom =
      expense.text("paidFromAccountId").flatMap { one.record(.accounts, $0) }
      ?? one.records(.accounts).first { $0.str("role") == "bank" }
    return .object([
      "kind": "expense", "source": expense, "company": one.company ?? .null,
      "party": expense.text("vendorId").flatMap { one.record(.clients, $0) } ?? .null,
      "paidFrom": paidFrom ?? .null,
      "category": one.record(.accounts, expense.str("accountId")) ?? .null,
    ])
  }
}

/// Voucher (the PDF in the iPhone's viewer) and Print.
struct CtVoucherButtons: View {
  let input: JSONValue
  @Environment(AppModel.self) private var model
  @State private var busy: String?

  var body: some View {
    WebButton(t("Voucher"), icon: .fileText, variant: .outline, size: .sm, loading: busy == "pdf") {
      run("pdf") { FileViewer.show($0) }
    }
    WebButton(icon: .printer, label: t("Print"), variant: .outline, size: .iconSmall, loading: busy == "print") {
      run("print") { DcPdf.print($0) }
    }
  }

  private func run(_ key: String, _ then: @escaping @MainActor (URL) -> Void) {
    guard busy == nil else { return }
    busy = key
    let model = self.model
    let input = self.input
    Task { @MainActor in
      defer { busy = nil }
      do {
        let made = try await PDFRenderer.shared.voucher(input)
        then(try AppFiles.write(made.data, name: made.name, type: "application/pdf", key: "voucher"))
      } catch {
        model.toast = Toast(kind: .error, message: DcPdf.message(error))
      }
    }
  }
}

/// An email's texts (src/lib/email.ts).
enum CtEmail {
  /// `fillTemplate(template, values)`: each `{key}` given replaced, three or more line breaks made two, trimmed.
  static func fill(_ template: String, _ values: [String: String]) -> String {
    var out = ""
    var rest = Substring(template)
    while let open = rest.firstIndex(of: "{") {
      out += rest[..<open]
      let after = rest[rest.index(after: open)...]
      if let close = after.firstIndex(of: "}") {
        let key = String(after[..<close])
        let word = !key.isEmpty && key.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "_" }
        if word, let value = values[key] {
          out += value
          rest = after[after.index(after: close)...]
          continue
        }
      }
      out += "{"
      rest = after
    }
    out += rest
    while out.contains("\n\n\n") { out = out.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
    return out.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// `mailtoLink`: line breaks as CRLF.
  static func mailto(to: [String], subject: String, body: String) -> URL? {
    var parts = URLComponents()
    parts.scheme = "mailto"
    parts.path = to.joined(separator: ",")
    parts.queryItems = [
      URLQueryItem(name: "subject", value: subject),
      URLQueryItem(name: "body", value: body.replacingOccurrences(of: "\n", with: "\r\n")),
    ]
    return parts.url
  }
}
