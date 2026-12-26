import MahamKit
import SwiftUI

// The nine document types the web keeps in `documents` (`type`), sharing
// one list and one page (`src/apps/books/pages/documents/list.tsx`,
// `view.tsx`): invoices, quotes, credit notes, proformas, sales orders and
// delivery notes; bills, vendor credits and purchase orders.

/// A document type, as the web names it, with its words and its pages.
enum DocType: String, CaseIterable, Sendable {
  case invoice, quote, credit, proforma
  case salesOrder = "sales_order"
  case deliveryNote = "delivery_note"
  case bill
  case vendorCredit = "vendor_credit"
  case purchaseOrder = "purchase_order"

  init(_ kind: SalesDocumentKind) {
    switch kind {
    case .invoice: self = .invoice
    case .quote: self = .quote
    case .credit: self = .credit
    case .proforma: self = .proforma
    case .salesOrder: self = .salesOrder
    case .deliveryNote: self = .deliveryNote
    }
  }

  init(_ kind: PurchaseDocumentKind) {
    switch kind {
    case .bill: self = .bill
    case .vendorCredit: self = .vendorCredit
    case .purchaseOrder: self = .purchaseOrder
    }
  }

  var isPurchase: Bool { self == .bill || self == .vendorCredit || self == .purchaseOrder }
  /// Delivery notes have no prices.
  var priced: Bool { self != .deliveryNote }

  var plural: String {
    switch self {
    case .invoice: "Invoices"
    case .quote: "Quotes"
    case .credit: "Credit notes"
    case .proforma: "Proforma invoices"
    case .salesOrder: "Sales orders"
    case .deliveryNote: "Delivery notes"
    case .bill: "Bills"
    case .vendorCredit: "Vendor credits"
    case .purchaseOrder: "Purchase orders"
    }
  }

  var singular: String {
    switch self {
    case .invoice: "Invoice"
    case .quote: "Quote"
    case .credit: "Credit note"
    case .proforma: "Proforma invoice"
    case .salesOrder: "Sales order"
    case .deliveryNote: "Delivery note"
    case .bill: "Bill"
    case .vendorCredit: "Vendor credit"
    case .purchaseOrder: "Purchase order"
    }
  }

  var newLabel: String {
    switch self {
    case .invoice: "New invoice"
    case .quote: "New quote"
    case .credit: "New credit note"
    case .proforma: "New proforma invoice"
    case .salesOrder: "New sales order"
    case .deliveryNote: "New delivery note"
    case .bill: "New bill"
    case .vendorCredit: "New vendor credit"
    case .purchaseOrder: "New purchase order"
    }
  }

  /// The list's empty state.
  var emptyTitle: String {
    switch self {
    case .invoice: "No invoices yet"
    case .quote: "No quotes yet"
    case .credit: "No credit notes yet"
    case .proforma: "No proforma invoices yet"
    case .salesOrder: "No sales orders yet"
    case .deliveryNote: "No delivery notes yet"
    case .bill: "No bills yet"
    case .vendorCredit: "No vendor credits yet"
    case .purchaseOrder: "No purchase orders yet"
    }
  }

  var icon: Icon {
    switch self {
    case .invoice: .fileText
    case .quote: .scrollText
    case .credit: .fileMinus
    case .bill: .receipt
    case .vendorCredit: .receiptText
    case .proforma: .fileClock
    case .salesOrder: .clipboardList
    case .purchaseOrder: .shoppingCart
    case .deliveryNote: .packageCheck
    }
  }

  /// The second date: due, valid until or delivery.
  var secondDateLabel: String {
    switch self {
    case .quote, .proforma: "Valid until"
    case .salesOrder, .purchaseOrder, .deliveryNote: "Delivery date"
    default: "Due"
    }
  }

  func secondDate(_ doc: JSONValue) -> String? {
    switch self {
    case .salesOrder, .purchaseOrder, .deliveryNote: doc.text("deliveryDate")
    default: doc.text("dueDate")
    }
  }

  /// The status chips (`FILTERS`).
  var chips: [ListChip] {
    let all = ListChip("all", t("All"))
    let draft = ListChip("draft", t("Draft"))
    switch self {
    case .invoice, .bill:
      return [all, draft, ListChip("unpaid", t("Unpaid")), ListChip("overdue", t("Overdue")),
        ListChip("paid", t("Paid")), ListChip("void", t("Void"))]
    case .quote:
      return [all, draft, ListChip("sent", t("Sent")), ListChip("accepted", t("Accepted")),
        ListChip("expired", t("Expired")), ListChip("invoiced", t("Invoiced")),
        ListChip("converted", t("Converted")), ListChip("declined", t("Declined"))]
    case .credit:
      return [all, draft, ListChip("sent", t("Open")), ListChip("applied", t("Applied")), ListChip("void", t("Void"))]
    case .vendorCredit:
      return [all, draft, ListChip("open", t("Open")), ListChip("applied", t("Applied")), ListChip("void", t("Void"))]
    case .proforma:
      return [all, draft, ListChip("sent", t("Sent")), ListChip("accepted", t("Accepted")),
        ListChip("expired", t("Expired")), ListChip("converted", t("Converted"))]
    case .salesOrder:
      return [all, draft, ListChip("confirmed", t("Confirmed")),
        ListChip("partially_invoiced", t("Partially invoiced")), ListChip("invoiced", t("Invoiced")),
        ListChip("cancelled", t("Cancelled"))]
    case .purchaseOrder:
      return [all, draft, ListChip("issued", t("Issued")), ListChip("partially_billed", t("Partially billed")),
        ListChip("billed", t("Billed")), ListChip("cancelled", t("Cancelled"))]
    case .deliveryNote:
      return [all, draft, ListChip("delivered", t("Delivered")), ListChip("cancelled", t("Cancelled"))]
    }
  }

  /// The route of a document of this type.
  func route(_ id: String) -> Route {
    switch self {
    case .invoice: .salesDocument(.invoice, id: id)
    case .quote: .salesDocument(.quote, id: id)
    case .credit: .salesDocument(.credit, id: id)
    case .proforma: .salesDocument(.proforma, id: id)
    case .salesOrder: .salesDocument(.salesOrder, id: id)
    case .deliveryNote: .salesDocument(.deliveryNote, id: id)
    case .bill: .purchaseDocument(.bill, id: id)
    case .vendorCredit: .purchaseDocument(.vendorCredit, id: id)
    case .purchaseOrder: .purchaseDocument(.purchaseOrder, id: id)
    }
  }

  /// The route of the new-document page.
  var newRoute: Route {
    switch self {
    case .invoice: .newSalesDocument(.invoice)
    case .quote: .newSalesDocument(.quote)
    case .credit: .newSalesDocument(.credit)
    case .proforma: .newSalesDocument(.proforma)
    case .salesOrder: .newSalesDocument(.salesOrder)
    case .deliveryNote: .newSalesDocument(.deliveryNote)
    case .bill: .newPurchaseDocument(.bill)
    case .vendorCredit: .newPurchaseDocument(.vendorCredit)
    case .purchaseOrder: .newPurchaseDocument(.purchaseOrder)
    }
  }
}

/// A document's rules for showing it.
enum DocRules {
  /// Today, as the web compares dates ("2026-11-26").
  static var today: String { ISODates.today() }

  /// `displayStatus`: "overdue", "expired" and "open" as the web shows them.
  static func displayStatus(_ doc: JSONValue, today: String = DocRules.today) -> String {
    let type = doc.str("type")
    let status = doc.str("status")
    let due = doc.text("dueDate")
    let balance = doc.obj("totals")?.num("balance") ?? 0
    if (type == "invoice" || type == "bill"), status == "sent" || status == "partial", let due, due < today,
      balance > 0
    {
      return "overdue"
    }
    if (type == "quote" || type == "proforma"), status == "sent", let due, due < today { return "expired" }
    if (type == "bill" || type == "vendor_credit"), status == "sent" { return "open" }
    return status
  }

  /// A status chip holds a status (`matches`).
  /// The documents with a change waiting for an approver (`db.approvals`, pending, on documents).
  @MainActor
  static func waiting(_ one: OneData) -> Set<String> {
    let companyId = one.companyId ?? ""
    return Set(
      one.records(.approvals).filter {
        $0.str("companyId") == companyId && $0.str("status") == "pending" && $0.str("subjectTbl") == "documents"
      }.map { $0.str("subjectId") })
  }

  static func matches(_ chip: String, _ status: String) -> Bool {
    switch chip {
    case "all": true
    case "unpaid": ["sent", "open", "partial", "overdue"].contains(status)
    case "sent": status == "sent" || status == "partial"
    case "open": status == "open" || status == "partial"
    default: status == chip
    }
  }

  /// Newest first: by issue date, then number.
  static func newestFirst(_ a: JSONValue, _ b: JSONValue) -> Bool {
    let (da, db) = (a.str("issueDate"), b.str("issueDate"))
    if da != db { return da > db }
    return a.str("number").localizedStandardCompare(b.str("number")) == .orderedDescending
  }

  /// A line's amount before tax: quantity × price, less its discount.
  static func lineAmount(_ line: JSONValue) -> Double {
    let gross = line.num("quantity") * line.num("unitPrice")
    let discount = line.num("discount")
    let off = line.str("discountType") == "amount" ? discount : gross * discount / 100
    return gross - off
  }
}

// MARK: The list

/// `/invoices`, `/quotes`, … and `/bills`, …: every document of a type.
struct DocumentListPage: View {
  let type: DocType
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  /// The documents a row's payment and a row's message are for, apart: a message takes a moment to
  /// be made ready, and another row's payment opened meanwhile must not change what is sent.
  @State private var paying: String?
  @State private var sending: String?
  @State private var paymentState = PmDocumentPaymentState()
  @State private var sendState = DcSendState()

  var body: some View {
    let one = model.one
    let format = one.format
    let today = one.day
    // Sorted and counted once while the records stay as they are, not at each letter searched.
    let list = one.memo("documents|\(type.rawValue)|\(LanguageStore.shared.isArabic)") {
      let docs = documents
      let waiting = DocRules.waiting(one)
      return DocumentList(
        records: docs.map(Rec.init), chips: chips(docs, today: today, waiting: waiting), waiting: waiting)
    }
    let waiting = list.waiting
    RecordListPage(
      title: t(type.plural), records: list.records, chips: list.chips,
      chipFilter: { record, chip in
        chip == "approval"
          ? waiting.contains(record.id) : DocRules.matches(chip, DocRules.displayStatus(record.raw, today: today))
      },
      searchPlaceholder: type.isPurchase ? t("Search number, vendor, reference…") : t("Search number, client, PO…"),
      searchText: { record in
        let doc = record.raw
        let contact = one.record(.clients, doc.str("clientId"))
        return [
          doc.str("number"), contact?.str("name") ?? "", contact?.str("nameAr") ?? "", doc.str("poNumber"),
          doc.str("vendorReference"), doc.str("receiverName"),
        ].joined(separator: " ")
      },
      newLabel: DcWrite.documents && DcWrite.edits(model) ? t(type.newLabel) : nil, onNew: { router.push(type.newRoute) },
      emptyIcon: type.icon, emptyTitle: t(type.emptyTitle), emptyDescription: t("It only takes a minute."),
      export: { visible in csv(visible.map(\.raw), today: today) },
      // `/templates?type=quote`.
      extra: type == .quote
        ? RecordListAction(label: t("Quote design"), icon: .palette) {
          SuTemplatesPage.opening = "quote"
          router.push(.templates)
        } : nil,
      swipes: true
    ) { record in
      DocumentRow(doc: record.raw, type: type, format: format, waiting: waiting.contains(record.id))
        .rowActions { actions(record.raw) }
    } footer: { visible in
      DocumentListFooter(docs: visible.map(\.raw), type: type, format: format, today: today)
    }
    .modifier(PmDocumentPaymentDialogs(doc: document(paying), state: paymentState))
    .modifier(DcSendSheets(type: type, doc: document(sending), state: sendState))
  }

  private func document(_ id: String?) -> JSONValue? { id.flatMap { model.one.record(.documents, $0) } }

  /// What a row does without opening it, by where its document stands: a payment, a reminder, its
  /// message, its editor. The page has the rest.
  private func actions(_ doc: JSONValue) -> RowActions {
    let edits = DcWrite.documents && DcWrite.edits(model)
    let status = doc.str("status")
    let issued = status == "sent" || status == "partial"
    let owed = (type == .invoice || type == .bill) && issued && (doc.obj("totals")?.num("balance") ?? 0) > 0
    var actions = RowActions()
    let edit = RowAction(label: t("Edit"), icon: .pencil, tint: .gray) {
      router.push(DcWrite.editRoute(type, id: doc.rid))
    }
    if owed, PmUI.payments, PmUI.edits(model) {
      actions.main = RowAction(label: t("Record payment"), icon: .creditCard, tint: .green) {
        paying = doc.rid
        paymentState.startRecording(doc)
      }
    } else if edits, status == "draft" {
      actions.main = RowAction(label: t("Edit"), icon: .pencil, tint: .blue, run: edit.run)
    }
    if owed, type == .invoice {
      actions.others.append(
        RowAction(label: t("Send reminder"), icon: .bellRing, tint: .amber) { send(.email(reminder: true), doc) })
    }
    // A draft may take its number as it goes out: only from the menu, never by a swipe too far.
    let whatsapp = RowAction(label: t("WhatsApp"), icon: .messageCircle, tint: .green) { send(.whatsapp, doc) }
    if DcSend.whatsapp.contains(type), status != "void" {
      if status == "draft" { actions.more.append(whatsapp) } else { actions.others.append(whatsapp) }
    }
    if DcSend.emailed.contains(type), status != "void" {
      let email = RowAction(label: t("Send by email"), icon: .send, tint: .blue) { send(.email(reminder: false), doc) }
      if status == "draft" || owed { actions.more.append(email) } else { actions.others.insert(email, at: 0) }
    }
    if edits, status != "draft", status != "void", status != "cancelled" {
      if type.isPurchase { actions.others.append(edit) } else { actions.more.append(edit) }
    }
    if let id = doc.text("clientId"), model.one.record(.clients, id) != nil {
      actions.more.append(
        RowAction(
          label: type.isPurchase ? t("Open vendor") : t("Open client"), icon: type.isPurchase ? .truck : .userRound
        ) { router.push(.contact(type.isPurchase ? .vendor : .customer, id: id)) })
    }
    return actions
  }

  private func send(_ mode: DcSendState.Mode, _ doc: JSONValue) {
    // One message at a time: the one being made ready is this document's.
    guard !sendState.loading, sendState.mode == nil else { return }
    sending = doc.rid
    DcSend.open(mode, type: type, doc: doc, state: sendState, model: model, router: router)
  }

  /// `exportCsv`: the documents shown, as the web exports them.
  private func csv(_ docs: [JSONValue], today: String) -> CsvExport {
    let one = model.one
    let posts: [DocType] = [.invoice, .credit, .bill, .vendorCredit]
    let booked = posts.contains(type)
    let money = { (value: Double) -> CsvValue in type.priced ? .number(value) : .empty }
    let headers = [
      t("Number"), t("Status"), type.isPurchase ? t("Vendor") : t("Client"), t("Issue date"), t(type.secondDateLabel),
      type.isPurchase ? t("Vendor reference") : t("PO number"), t("Currency"), t("Subtotal"), t("Discount"),
      t("Tax"), t("Total"), t("Paid"), t("Balance"),
    ]
    let rows: [[CsvValue]] = docs.map { doc in
      let totals = doc.obj("totals")
      let status = DocRules.displayStatus(doc, today: today)
      let client = one.record(.clients, doc.str("clientId"))
      return [
        .text(doc.str("number")), .text(t(StatusMeta.document(status).label)), .text(client?.str("name") ?? ""),
        .text(doc.str("issueDate")), .text(type.secondDate(doc) ?? ""),
        .text(type.isPurchase ? doc.str("vendorReference") : doc.str("poNumber")), .text(doc.str("currency")),
        money(totals?.num("subtotal") ?? 0), money(totals?.num("discount") ?? 0), money(totals?.num("taxTotal") ?? 0),
        money(totals?.num("total") ?? 0), booked ? .number(totals?.num("paid") ?? 0) : .empty,
        booked ? .number(totals?.num("balance") ?? 0) : .empty,
      ]
    }
    let base = type.plural.lowercased().split(separator: " ").joined(separator: "-")
    return CsvExport(name: CsvExport.dated(base), headers: headers, rows: rows)
  }

  /// This type's documents, newest first.
  private var documents: [JSONValue] {
    model.one.records(.documents)
      .filter { $0.str("type") == type.rawValue && !$0.flag("archived") }
      .sorted(by: DocRules.newestFirst)
  }

  /// The chips with their counts; Waiting for approval once the company's rules ask approvers about
  /// this type, or one of its documents waits for one.
  private func chips(_ docs: [JSONValue], today: String, waiting: Set<String>) -> [ListChip] {
    let statuses = docs.map { DocRules.displayStatus($0, today: today) }
    // Every chip counted, All included (`counts` on the web).
    var chips = type.chips.map { chip in
      var counted = chip
      counted.count = statuses.filter { DocRules.matches(chip.id, $0) }.count
      return counted
    }
    let ruled = (model.one.company?["approvalRules"]?["documentTypes"]?.array ?? []).contains(.string(type.rawValue))
    let held = docs.filter { waiting.contains($0.rid) }.count
    if ruled || held > 0 {
      var chip = ListChip("approval", t("Waiting for approval"))
      chip.count = held
      chips.append(chip)
    }
    return chips
  }
}

/// A type's documents, newest first, its chips with their counts, and those that wait for an approver.
private struct DocumentList {
  let records: [Rec]
  let chips: [ListChip]
  let waiting: Set<String>
}

/// A document in a list: the contact; "number · date"; the total and the badges.
struct DocumentRow: View {
  let doc: JSONValue
  let type: DocType
  let format: CompanyFormat
  /// A change to it waits for an approver.
  var waiting = false
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let name = model.one.contactName(doc.text("clientId"))
    let number = doc.text("number") ?? t("Draft")
    let status = DocRules.displayStatus(doc, today: model.one.day)
    ListRow(
      title: name.isEmpty ? "—" : name,
      subtitle: "\(number) · \(format.date(doc.text("issueDate")))",
      amount: type.priced ? format.money(doc.obj("totals")?.num("total") ?? 0, doc.text("currency")) : nil
    ) {
      statusBadge(status)
      // `DeliveryBadge`: every sales order past draft and not cancelled says how far delivery has got,
      // "Not delivered" included.
      if type == .salesOrder, !["draft", "cancelled"].contains(doc.str("status")) {
        Badge(status: StatusMeta.delivery(doc.text("deliveryStatus") ?? "not_delivered"))
      }
      if waiting { Badge(t("Waiting for approval"), tone: .amber) }
    } action: {
      router.push(type.route(doc.rid))
    }
  }
}

/// Under the list: how many, and the totals per currency (with what is
/// still owed on invoices).
private struct DocumentListFooter: View {
  let docs: [JSONValue]
  let type: DocType
  let format: CompanyFormat
  let today: String
  @Environment(\.palette) private var palette

  var body: some View {
    Text(tp(docs.count, "{count} document", "{count} documents", ["count": format.count(docs.count)]))
    if type.priced {
      ForEach(totals) { sum in
        // Each label stays with its amount; the pairs wrap as a whole.
        FlowLayout(spacing: 12, lineSpacing: 4) {
          DocumentFooterAmount(label: t("Total"), amount: format.money(sum.total, sum.currency))
          // Outstanding on invoices only, as the web's foot (bills add up a balance it never shows).
          if type == .invoice {
            DocumentFooterAmount(label: t("Outstanding"), amount: format.money(sum.balance, sum.currency))
          }
        }
      }
    }
  }

  private var totals: [CurrencyTotal] {
    var sums: [String: (Double, Double)] = [:]
    var order: [String] = []
    for doc in docs {
      let status = DocRules.displayStatus(doc, today: today)
      if status == "void" || status == "cancelled" { continue }
      let currency = doc.text("currency") ?? format.currency
      if sums[currency] == nil { order.append(currency) }
      var entry = sums[currency] ?? (0, 0)
      entry.0 += doc.obj("totals")?.num("total") ?? 0
      if (type == .invoice || type == .bill), status != "draft" { entry.1 += doc.obj("totals")?.num("balance") ?? 0 }
      sums[currency] = entry
    }
    return order.map { CurrencyTotal(currency: $0, total: sums[$0]!.0, balance: sums[$0]!.1) }
  }
}

/// "Total KWD 4,826.250" under a list, the amount in bold.
private struct DocumentFooterAmount: View {
  let label: String
  let amount: String
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 4) {
      Text(label)
      Text(amount)
        .font(.web(14, .semibold, tabular: true))
        .foregroundStyle(palette.slate(900))
        .environment(\.layoutDirection, .leftToRight)
    }
    .fixedSize()
  }
}

/// A list's total in one currency, and what is still owed.
struct CurrencyTotal: Identifiable {
  let currency: String
  var total: Double
  var balance: Double
  var id: String { currency }
}

// MARK: A document

/// `/invoices/:id`, `/bills/:id`, …: the title, its status and contact, the
/// summary, the lines, the notes, the payments, what it came from and
/// turned into.
struct DocumentPage: View {
  let type: DocType
  let id: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  /// What the page's actions are doing, and their dialogs (DcActions.swift).
  @State private var actionState = DcActionState()
  /// Recording a payment, applying a credit, the payment link (PmDocumentPayments.swift).
  @State private var paymentState = PmDocumentPaymentState()
  /// Sending by email or WhatsApp (DcSendSheet.swift).
  @State private var sendState = DcSendState()
  /// The approval request that stays at the top, though decided meanwhile.
  @State private var keptRequest: String?

  init(type: DocType, id: String) {
    self.type = type
    self.id = id
  }

  var body: some View {
    let one = model.one
    let format = one.format
    let doc = one.record(.documents, id)
    let currency = doc?.text("currency") ?? format.currency
    let status = doc.map { DocRules.displayStatus($0) } ?? ""
    let number = doc?.text("number") ?? t("Draft")
    RecordDetailPage(
      record: doc, title: doc == nil ? t(type.singular) : doc?.text("number") ?? "\(t(type.singular)) \(number)",
      breadcrumb: t(type.plural),
      hero: doc.map { AnyView(DocumentHero(doc: $0, type: type, format: format)) }
    ) {
      EmptyView()
    } actions: {
      if let doc {
        PageActionGroup(title: t("Send"), icon: .send, primary: doc.str("status") == "draft") {
          DcSendButtons(type: type, doc: doc, state: sendState)
        }
        .pageTile()
        PmDocumentPaymentActions(type: type, doc: doc, state: paymentState).pageTile()
        // Bills and vendor credits are the vendor's documents: the app prints no PDF of them (`isPrintable`).
        if type != .bill && type != .vendorCredit {
          DcPdfButtons(type: type, doc: doc)
        }
        DcDocumentActions(type: type, doc: doc, state: actionState)
      }
    } content: {
      if let doc {
        let progress = self.progress(doc)
        SuDocumentApprovals(docId: doc.rid, top: true, kept: $keptRequest)
        InfoCard(t("Details"), rows: summary(doc, status: status, format: format, currency: currency))
        if type == .invoice || type == .bill {
          DocumentWaitingChequesNote(doc: doc, format: format)
        }
        DocumentLinesCard(doc: doc, type: type, format: format, currency: currency, billed: billed(progress))
        AfterOpening { below(doc, progress: progress, format: format) }
      }
    }
    .modifier(DcActionDialogs(state: actionState))
    .modifier(PmDocumentPaymentDialogs(doc: doc, state: paymentState))
    .modifier(DcSendSheets(type: type, doc: doc, state: sendState))
    // Opened by the assistant to send it: its message comes up, to check first.
    .task(id: doc == nil ? nil : DcSendRequest.shared.ticket(id)) {
      guard let doc, let ticket = DcSendRequest.shared.ticket(id) else { return }
      // Once the page has slid in; left before then, nothing opens later either.
      let stays: Void? = try? await Task.sleep(for: .milliseconds(650))
      guard let mode = DcSendRequest.shared.take(ticket), stays != nil else { return }
      // Opening the message of a draft that is numbered when it is issued issues it, which only
      // the person does, by the page's own Send.
      if mode != .email(reminder: true), DcRules.waitsForNumber(company: model.one.company, doc) { return }
      DcSend.open(mode, type: type, doc: doc, state: sendState, model: model, router: router)
    }
  }

  /// Under the lines: what it says, its payments, links, files and history.
  @ViewBuilder
  private func below(_ doc: JSONValue, progress: [DcLineProgress], format: CompanyFormat) -> some View {
    TextCard(title: t("Introduction"), text: doc.text("intro"))
    TextCard(title: t("Notes"), text: doc.text("notes"))
    TextCard(title: t("Terms"), text: doc.text("terms"))
    TextCard(title: t("Private notes"), text: doc.text("privateNotes"))
    if type == .invoice {
      PmPaymentLinkCard(doc: doc, state: paymentState)
    }
    // A sales order's progress; an invoice's delivery once something is on a delivery note.
    if (type == .salesOrder && !progress.isEmpty)
      || (type == .invoice && progress.contains(where: { $0.delivered != 0 || $0.inDelivery != 0 }))
    {
      DocumentOrderProgressCard(type: type, progress: progress, format: format)
    }
    DocumentPaymentsCard(doc: doc, type: type, format: format, onAdd: addPayment(doc))
    DocumentLinksCard(doc: doc, format: format)
    // `useQuoteCosting`: the manpower costing a quote was made from, for those who see People.
    if let costing = doc.text("costingId").flatMap({ model.one.record(.staffingCostings, $0) }),
      costing.str("companyId") == model.one.companyId ?? "", OwnerLimits.opensPeople(model)
    {
      RelatedCard(t("Manpower costing"), records: [Rec(costing)]) { record in
        ListRow(title: record.raw.str("name"), action: { router.push(.costing(id: record.id)) })
      }
    }
    // The vendor's own document, kept with it (bills, vendor credits, purchase orders).
    if type.isPurchase {
      CtRowsCard(
        t("Attachments"),
        description: type == .bill
          ? t("The bill as you received it.")
          : type == .purchaseOrder ? t("Quotes or other files for this order.") : t("The credit note as you received it.")
      ) {
        AttachmentEditor(
          ownerId: doc.rid, emptyText: t("No files attached."),
          editable: DcWrite.can([.attachments, .activities]) && DcWrite.edits(model))
      }
    }
    SuDocumentApprovals(docId: doc.rid, top: false, kept: $keptRequest)
    DocumentActivityCard(docId: doc.rid, format: format)
  }
}

/// The top of a document's page: who it is for (a tap opens them), what is
/// owed or what it comes to, in large figures, its status and its due date.
struct DocumentHero: View {
  let doc: JSONValue
  let type: DocType
  let format: CompanyFormat
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let status = DocRules.displayStatus(doc)
    let totals = doc.obj("totals")
    let currency = doc.text("currency") ?? format.currency
    let balance = totals?.num("balance") ?? 0
    // Still owed: what is left of it; else what it comes to.
    let owed = (type == .invoice || type == .bill) && ["sent", "open", "partial", "overdue"].contains(status) && balance > 0
    VStack(spacing: 6) {
      contact
      if type.priced {
        Text(format.money(owed ? balance : totals?.num("total") ?? 0, currency))
          .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
          .foregroundStyle(palette.slate(900))
          .lineLimit(1)
          .minimumScaleFactor(0.5)
          .environment(\.layoutDirection, .leftToRight)
          .accessibilityLabel(
            Text(verbatim: "\(owed ? t("Amount due") : t("Total")) \(format.money(owed ? balance : totals?.num("total") ?? 0, currency))"))
      }
      if let line = dueLine(status: status, total: totals?.num("total") ?? 0, paid: totals?.num("paid") ?? 0, owed: owed) {
        Text(line)
          .font(.web(15, .medium))
          .foregroundStyle(status == "overdue" ? palette[.red(600)] : palette.slate(500))
          .multilineTextAlignment(.center)
      }
      HStack(spacing: 6) {
        statusBadge(status)
        // `DeliveryBadge`: past draft and not cancelled, "Not delivered" when nothing says otherwise.
        if type == .salesOrder, !["draft", "cancelled"].contains(doc.str("status")) {
          Badge(status: StatusMeta.delivery(doc.text("deliveryStatus")))
        }
      }
      .padding(.top, 2)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 8)
  }

  @ViewBuilder private var contact: some View {
    let id = doc.text("clientId")
    let name = model.one.contactName(id)
    if let id, !name.isEmpty {
      Button {
        Haptics.play(.tap)
        router.push(.contact(type.isPurchase ? .vendor : .customer, id: id))
      } label: {
        HStack(spacing: 4) {
          Text(name).font(.web(17, .medium)).lineLimit(2).multilineTextAlignment(.center)
          Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).accessibilityHidden(true)
        }
        .foregroundStyle(palette.primary(700))
        .frame(minHeight: 32)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint(Text(type.isPurchase ? t("Open vendor") : t("Open client")))
    }
  }

  /// "Due 07/01/2027 · 73% paid", "3 days late", "Valid until 07/01/2027".
  private func dueLine(status: String, total: Double, paid: Double, owed: Bool) -> String? {
    let date = type.secondDate(doc)
    var parts: [String] = []
    if status == "overdue", let late = doc.text("dueDate").flatMap({ ISODates.daysBetween($0, DocRules.today) }), late > 0 {
      parts.append(tp(late, "{count} day late", "{count} days late"))
    } else if owed, let date {
      parts.append(t("Due {date}", ["date": format.date(date)]))
    } else if type == .quote || type == .proforma, let date {
      parts.append(t("Valid until {date}", ["date": format.date(date)]))
    }
    if owed, paid > 0, total > 0 {
      // Rounded down, so it never says all of it is paid while some is owed.
      parts.append(t("{percent} paid", ["percent": format.percent((paid / total * 100).rounded(.down))]))
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }
}

extension DocumentPage {
  /// A purchase's rows around its total.
  typealias PurchaseTaxRows = (beforeTotal: [InfoRow], afterTotal: [InfoRow])

  /// The summary card's rows: dates, references, the totals and what happened to it.
  func summary(_ doc: JSONValue, status: String, format: CompanyFormat, currency: String) -> [InfoRow] {
    let totals = doc.obj("totals")
    let money = { (value: Double) in format.money(value, currency) }
    let optional = { (value: Double) in value == 0 ? "" : money(value) }
    // `overdueDays`: an overdue invoice or bill says how many days late it is, in red.
    let due = doc.text("dueDate")
    let late = status == "overdue" ? (due.flatMap { ISODates.daysBetween($0, DocRules.today) } ?? 0) : 0
    let dueRow = { (label: String) in
      InfoRow(
        label,
        late > 0 ? "\(format.date(due)) · \(tp(late, "{count} day late", "{count} days late"))" : format.date(due),
        tone: late > 0 ? .red(600) : nil)
    }
    var rows: [InfoRow] = []
    if type.isPurchase {
      // bill-view.tsx: the bill's or order's own dates, the vendor's references, an order's delivery.
      let order = type == .purchaseOrder
      rows.append(
        InfoRow(
          type == .bill ? t("Bill date") : order ? t("Order date") : t("Date"), format.date(doc.text("issueDate"))))
      if type == .bill { rows.append(dueRow(t("Due date"))) }
      rows.append(InfoRow(order ? t("Vendor's quote number") : t("Vendor reference"), doc.str("vendorReference")))
      if order {
        rows.append(InfoRow(t("Delivery date"), format.date(doc.text("deliveryDate"))))
        rows.append(InfoRow(t("Deliver to"), doc.str("deliveryPlace")))
      } else {
        rows.append(InfoRow(t("PO / reference"), doc.str("poNumber")))
      }
    } else {
      // view.tsx: due (or valid until) and the delivery date whenever the document has them.
      rows.append(InfoRow(t("Issue date"), format.date(doc.text("issueDate"))))
      rows.append(dueRow(type == .quote || type == .proforma ? t("Valid until") : t("Due")))
      rows.append(InfoRow(t("Delivery date"), format.date(doc.text("deliveryDate"))))
      rows.append(InfoRow(t("PO number"), doc.str("poNumber")))
      if type == .deliveryNote {
        rows.append(InfoRow(t("Deliver to"), doc.str("deliveryPlace")))
        // Who received it, only while it is delivered ("Mark as not delivered" keeps the name).
        if doc.str("status") == "delivered", let receiver = doc.text("receiverName") {
          let civilId = doc.text("receiverCivilId")
          rows.append(InfoRow(t("Received by"), civilId.map { "\(receiver) · \($0)" } ?? receiver))
        }
      }
    }
    rows.append(InfoRow(t("Currency"), currency == format.currency ? "" : currency))
    // A bill or vendor credit in another currency: the rate its books use.
    if type == .bill || type == .vendorCredit, currency != format.currency {
      let rate = doc.num("exchangeRate")
      rows.append(
        InfoRow(
          t("Exchange rate"), rate != 0 ? "1 \(currency) = \(Money.jsString(rate)) \(format.currency)" : t("Not set"),
          tabular: true))
    }
    if type.priced {
      // A void document is owed nothing: voiding keeps the stored balance, and the web shows 0.
      let balance = doc.str("status") == "void" ? 0 : (totals?.num("balance") ?? 0)
      let owes: [DocType] = [.invoice, .bill, .credit, .vendorCredit]
      let taxes: PurchaseTaxRows? = type.isPurchase ? purchaseTaxes(doc, format: format, currency: currency) : nil
      rows.append(InfoRow(t("Subtotal"), money(totals?.num("subtotal") ?? 0), tabular: true))
      rows.append(InfoRow(t("Discount"), optional(-(totals?.num("discount") ?? 0)), tabular: true))
      if let taxes {
        rows += taxes.beforeTotal
      } else {
        rows.append(InfoRow(t("Tax"), optional(totals?.num("taxTotal") ?? 0), tabular: true))
      }
      rows.append(InfoRow(t("Total"), money(totals?.num("total") ?? 0), strong: true, tabular: true))
      rows += taxes?.afterTotal ?? []
      if type == .proforma || type == .invoice {
        rows.append(InfoRow(t("Deposit requested"), optional(doc.num("deposit")), tabular: true))
      }
      // A credit is applied, not paid, and what is left of it remains (view.tsx, bill-view.tsx); shown at
      // zero too, on what posts to the books.
      let credit = type == .credit || type == .vendorCredit
      rows.append(
        InfoRow(
          credit ? t("Applied") : t("Paid"), owes.contains(type) ? money(totals?.num("paid") ?? 0) : "",
          tabular: true))
      rows.append(
        InfoRow(
          credit ? t("Remaining") : type == .bill ? t("Balance due") : t("Balance"),
          owes.contains(type) ? money(balance) : "", strong: true, tabular: true,
          tone: balance > 0 && status == "overdue" ? .red(600) : nil))
    }
    // A sales order is confirmed, not sent; delivery notes and the vendor's documents have no such row.
    if !type.isPurchase && type != .deliveryNote {
      rows.append(InfoRow(type == .salesOrder ? t("Confirmed") : t("Sent"), format.dateTime(doc.text("sentAt"))))
    }
    // Voided, and why, only while it is void (restoring it keeps the date).
    if doc.str("status") == "void" {
      rows.append(InfoRow(t("Voided"), format.dateTime(doc.text("voidedAt"))))
      rows.append(InfoRow(t("Reason"), doc.str("voidReason")))
    }
    // `replacesId` / `replacedById`: the void document this one reissues, and the one reissuing it.
    if let replaces = doc.text("replacesId") {
      let number = doc.text("replacesNumber") ?? model.one.record(.documents, replaces)?.text("number")
      rows.append(InfoRow(t("Replaces"), number ?? t("Void document")) { router.push(type.route(replaces)) })
    }
    if let id = doc.text("replacedById"), let replacement = model.one.record(.documents, id) {
      rows.append(InfoRow(t("Replaced by"), replacement.text("number") ?? t("Draft")) { router.push(type.route(id)) })
    }
    return rows
  }

  /// A purchase's charges and each tax with its rate, as `computeDocument`
  /// gives them (bill-view.tsx): taxes before the total ("Includes …" when the
  /// prices include them), reverse charge after it, as the vendor charges none.
  private func purchaseTaxes(_ doc: JSONValue, format: CompanyFormat, currency: String) -> PurchaseTaxRows {
    let vendor = model.one.record(.clients, doc.str("clientId"))
    let result = DcCalc.computeDocument(
      doc, paid: doc.obj("totals")?.num("paid") ?? 0, taxExempt: DcCalc.documentTaxExempt(doc, contact: vendor))
    let money = { (value: Double) in format.money(value, currency) }
    let named = { (tax: DcTaxSummary) in "\(tax.name) \(format.percent(tax.rate))" }
    var charged: [InfoRow] = doc.list("charges").map { charge in
      let label = charge.str("label")
      return InfoRow(label.isEmpty ? t("Charge") : label, money(charge.num("amount")), tabular: true)
    }
    for tax in result.taxes where tax.kind != "reverse_charge" {
      let label = doc.flag("pricesIncludeTax") ? t("Includes {tax}", ["tax": named(tax)]) : named(tax)
      charged.append(InfoRow(label, money(tax.amount), tabular: true))
    }
    let reverse = result.taxes.filter { $0.kind == "reverse_charge" }.map { tax in
      InfoRow(t("Reverse charge {tax}", ["tax": named(tax)]), money(tax.amount), tabular: true)
    }
    return (charged, reverse)
  }

  /// `progressOf(doc)`: how far each line of a sales order, purchase order or
  /// invoice has gone, from the documents made from it (none for the others).
  func progress(_ doc: JSONValue) -> [DcLineProgress] {
    guard type == .salesOrder || type == .purchaseOrder || type == .invoice else { return [] }
    return DcActionRunner(model: model, router: router, state: actionState, type: type, doc: doc).progress
  }

  /// A purchase order's lines: how much of each is on bills (`progressOf`, `invoiced`).
  private func billed(_ progress: [DcLineProgress]) -> [String: Double] {
    guard type == .purchaseOrder else { return [:] }
    var quantities: [String: Double] = [:]
    for line in progress { quantities[line.line.rid] = line.invoiced }
    return quantities
  }

  /// The payments card's Add: a payment on an issued invoice or an open bill
  /// (a draft is issued first), where payments can be saved.
  private func addPayment(_ doc: JSONValue) -> (() -> Void)? {
    let status = doc.str("status")
    guard type == .invoice || type == .bill, status == "sent" || status == "partial", PmUI.payments, PmUI.edits(model)
    else { return nil }
    let state = paymentState
    return { state.startRecording(doc) }
  }
}

/// The document's lines: each item's name and description, "quantity unit ×
/// price" and its amount; section headings in between. A purchase's lines
/// also show their taxes and category, and a purchase order's what is billed.
struct DocumentLinesCard: View {
  let doc: JSONValue
  let type: DocType
  let format: CompanyFormat
  let currency: String
  /// A purchase order's quantities on bills, by line.
  var billed: [String: Double] = [:]
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let lines = doc.list("items")
    if !lines.isEmpty {
      Card {
        CardHeader(t("Items"))
        VStack(spacing: 0) {
          ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
            if line.str("kind") == "heading" {
              Text(localName(line))
                .font(.web(13, .semibold))
                .foregroundStyle(palette.slate(600))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 6)
            } else {
              HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                  Text(localName(line))
                    .font(.web(16, .medium))
                    .foregroundStyle(palette.slate(900))
                  if let description = line.text("description") {
                    Text(description)
                      .font(.web(13))
                      .foregroundStyle(palette.slate(500))
                      .lineLimit(3)
                  }
                  if type.isPurchase {
                    if !line.list("taxes").isEmpty {
                      Text(taxesText(line))
                        .font(.web(13))
                        .foregroundStyle(palette.slate(500))
                    }
                    Text("\(t("Category")): \(categoryText(line))")
                      .font(.web(13))
                      .foregroundStyle(palette.slate(600))
                  }
                  Text(quantityText(line))
                    .font(.web(13, tabular: true))
                    .foregroundStyle(palette.slate(500))
                  if type == .purchaseOrder {
                    // All of it billed: in green, as the web marks it.
                    let done = billed[line.rid] ?? 0
                    let all = done >= line.num("quantity") && line.num("quantity") > 0
                    Text("\(t("Billed")) \(format.quantity(done))")
                      .font(.web(13, all ? .medium : .regular, tabular: true))
                      .foregroundStyle(all ? palette[.emerald(700)] : palette.slate(500))
                  }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if type.priced {
                  Text(format.money(DocRules.lineAmount(line), currency))
                    .font(.web(16, .semibold, tabular: true))
                    .foregroundStyle(palette.slate(900))
                    .environment(\.layoutDirection, .leftToRight)
                }
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 12)
              .overlay(alignment: .top) {
                if index > 0 { RowSeparator() }
              }
            }
          }
        }
      }
    }
  }

  private func quantityText(_ line: JSONValue) -> String {
    let quantity = format.quantity(line.num("quantity"))
    let unit = line.str("unit")
    let counted = unit.isEmpty ? quantity : "\(quantity) \(unit)"
    guard type.priced else { return counted }
    var text = "\(counted) × \(format.money(line.num("unitPrice"), currency))"
    if line.num("discount") > 0 {
      let off = line.str("discountType") == "amount"
        ? format.money(line.num("discount"), currency) : format.percent(line.num("discount"))
      text += " · " + t("Discount") + " " + off
    }
    return text
  }

  /// "VAT 5%, Levy 1%": the line's taxes with their rates.
  private func taxesText(_ line: JSONValue) -> String {
    line.list("taxes").map { "\($0.str("name")) \(format.percent($0.num("rate")))" }.joined(separator: ", ")
  }

  /// `accountName`: the line's account, "6000 General expenses", or General
  /// expenses when it has none the company knows.
  private func categoryText(_ line: JSONValue) -> String {
    let one = model.one
    guard let id = line.text("accountId"), let account = one.record(.accounts, id),
      account.str("companyId") == one.companyId ?? ""
    else { return t("General expenses") }
    return "\(account.str("code")) \(localName(account))"
  }
}

/// On an invoice or bill, `Payments`: the payments that settle it
/// (`documentIds`), each with what it put against it; on a credit note or
/// vendor credit, `Applied to`: the applications made from it (`creditId`),
/// each for its amount. Each row has the date and the cheque's status (or
/// void), the method with the cheque number or reference, and opens the
/// payment. Other documents post no payments and have no card.
struct DocumentPaymentsCard: View {
  let doc: JSONValue
  let type: DocType
  let format: CompanyFormat
  /// Add: record a payment against it (an issued invoice or an open bill).
  var onAdd: (() -> Void)?
  @Environment(AppModel.self) private var model

  var body: some View {
    let credit = type == .credit || type == .vendorCredit
    let booked: [DocType] = [.invoice, .credit, .bill, .vendorCredit]
    if booked.contains(type) {
      let payments = self.payments(credit: credit)
      CtRowsCard(credit ? t("Applied to") : t("Payments")) {
        if let onAdd {
          WebButton(t("Add"), variant: .ghost, size: .sm) { onAdd() }
        }
      } rows: {
        if payments.isEmpty {
          CtEmptyText(empty)
        } else {
          ForEach(payments.map(Rec.init)) { record in
            DocumentPaymentRow(payment: record.raw, amount: amount(record.raw, credit: credit), format: format)
          }
        }
      }
    }
  }

  /// Newest first (`b.date.localeCompare(a.date)`); the same day in the order they are kept.
  private func payments(credit: Bool) -> [JSONValue] {
    let id = doc.rid
    return model.one.records(.payments)
      .filter { payment in
        credit ? payment.str("creditId") == id : payment.list("documentIds").contains { $0.string == id }
      }
      .sorted { a, b in
        let (da, db) = (a.str("date"), b.str("date"))
        return da != db ? da > db : a.rid < b.rid
      }
  }

  /// A credit's application for all of it; a payment for what it put against this document.
  private func amount(_ payment: JSONValue, credit: Bool) -> Double {
    if credit { return payment.num("amount") }
    let id = doc.rid
    return payment.list("allocations").filter { $0.str("documentId") == id }.reduce(0.0) { $0 + $1.num("amount") }
  }

  private var empty: String {
    switch type {
    case .credit: t("Not applied to any invoice yet.")
    case .vendorCredit: t("Not applied to any bill yet.")
    default: t("No payments recorded yet.")
    }
  }
}

/// A payment on a document's card: "date · status", "method · Cheque 100482"
/// (or the reference), the amount (struck through when void).
private struct DocumentPaymentRow: View {
  let payment: JSONValue
  let amount: Double
  let format: CompanyFormat
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let voided = payment.flag("voided")
    Button {
      Haptics.play(.tap)
      router.push(.payment(CtPayments.direction(payment), id: payment.rid))
    } label: {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          FlowLayout(spacing: 6, lineSpacing: 4) {
            Text(format.date(payment.text("date")))
              .font(.web(16, .medium))
              .foregroundStyle(palette.slate(800))
            if let status = CtPayments.status(payment) {
              Badge(status: status)
            }
          }
          Text(detail)
            .font(.web(13))
            .foregroundStyle(palette.slate(500))
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Text(format.money(amount, payment.text("currency")))
          .font(.web(16, voided ? .regular : .medium, tabular: true))
          .strikethrough(voided)
          .foregroundStyle(voided ? palette.slate(500) : palette.slate(900))
          .environment(\.layoutDirection, .leftToRight)
          .fixedSize()
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressedFill(radius: 0, color: .slate(100)))
    .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
  }

  /// `paymentMethodLabel(method)`, then the cheque's number or the reference.
  private var detail: String {
    let method = CtPayments.methodLabel(payment.str("method"))
    if let number = payment.obj("cheque")?.text("number") {
      return "\(method) · \(t("Cheque {number}", ["number": number]))"
    }
    if let reference = payment.text("reference") { return "\(method) · \(reference)" }
    return method
  }
}

/// `OrderProgressCard`: the ordered, invoiced and delivered quantities of
/// each line of a sales order, or what of an invoice has gone out on
/// delivery notes; all of it done in green, what is on draft delivery notes
/// under what is delivered.
struct DocumentOrderProgressCard: View {
  let type: DocType
  let progress: [DcLineProgress]
  let format: CompanyFormat
  @Environment(\.palette) private var palette

  var body: some View {
    let invoiced = type == .salesOrder || type == .purchaseOrder
    let delivered = type == .salesOrder || type == .invoice
    Card {
      CardHeader(type == .invoice ? t("Delivery") : t("Order progress"), description: description)
      Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 8) {
        GridRow {
          Text(t("Item")).frame(maxWidth: .infinity, alignment: .leading)
          Text(type == .invoice ? t("Quantity") : t("Ordered")).gridColumnAlignment(.trailing)
          if invoiced {
            Text(type == .purchaseOrder ? t("Billed") : t("Invoiced")).gridColumnAlignment(.trailing)
          }
          if delivered {
            Text(t("Delivered")).gridColumnAlignment(.trailing)
          }
        }
        .font(.web(12, .medium))
        .foregroundStyle(palette.slate(500))
        ForEach(Array(progress.enumerated()), id: \.offset) { _, line in
          Rectangle().fill(palette.slate(100)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
          GridRow {
            Text(name(line.line))
              .font(.web(14))
              .foregroundStyle(palette.slate(800))
              .lineLimit(1)
              .frame(maxWidth: .infinity, alignment: .leading)
            Text(ordered(line))
              .font(.web(14, tabular: true))
              .foregroundStyle(palette.slate(800))
              .lineLimit(1)
            if invoiced {
              quantity(line.invoiced, of: line.ordered)
            }
            if delivered {
              VStack(alignment: .trailing, spacing: 0) {
                quantity(line.delivered, of: line.ordered)
                if line.inDelivery != 0 {
                  Text(verbatim: "+\(format.quantity(line.inDelivery))")
                    .font(.web(12, tabular: true))
                    .foregroundStyle(palette.slate(500))
                    .accessibilityLabel(Text(verbatim: "\(t("On draft delivery notes")) \(format.quantity(line.inDelivery))"))
                }
              }
            }
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
    }
  }

  private var description: String {
    switch type {
    case .purchaseOrder: t("What has been billed so far.")
    case .invoice: t("What has gone out on delivery notes.")
    default: t("What has been invoiced and delivered so far.")
    }
  }

  /// `localName(line) || line.description || '—'`.
  private func name(_ line: JSONValue) -> String {
    let name = localName(line)
    if !name.isEmpty { return name }
    return line.text("description") ?? "—"
  }

  /// The quantity ordered, with its unit.
  private func ordered(_ line: DcLineProgress) -> String {
    let unit = line.line.str("unit")
    return unit.isEmpty ? format.quantity(line.ordered) : "\(format.quantity(line.ordered)) \(unit)"
  }

  /// All of it done: in green.
  private func quantity(_ have: Double, of ordered: Double) -> some View {
    let done = have >= ordered && ordered > 0
    return Text(format.quantity(have))
      .lineLimit(1)
      .font(.web(14, done ? .medium : .regular, tabular: true))
      .foregroundStyle(done ? palette[.emerald(700)] : palette.slate(600))
  }
}

/// What the document came from, turned into, replaces or was replaced by.
struct DocumentLinksCard: View {
  let doc: JSONValue
  let format: CompanyFormat
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let source = doc.text("sourceId")
    let converted = doc.text("convertedToId")
    RelatedCard(t("Related documents"), records: linked.map(Rec.init)) { record in
      let other = record.raw
      let type = DocType(rawValue: other.str("type")) ?? .invoice
      let number = other.text("number") ?? t("Draft")
      // `RelatedDocuments`: how each is related, "Created from quote QT-1", "Converted to invoice INV-2".
      let noun = t(type.singular).lowercased()
      let title =
        record.id == source
        ? t("Created from {document} {number}", ["document": noun, "number": number])
        : record.id == converted
          ? t("Converted to {document} {number}", ["document": noun, "number": number])
          : "\(t(type.singular)) \(number)"
      ListRow(
        title: title,
        subtitle: format.date(other.text("issueDate")),
        amount: type.priced ? format.money(other.obj("totals")?.num("total") ?? 0, other.text("currency")) : nil
      ) {
        statusBadge(DocRules.displayStatus(other))
      } action: {
        router.push(type.route(other.rid))
      }
    }
  }

  private var linked: [JSONValue] {
    let one = model.one
    let id = doc.rid
    var found: [JSONValue] = []
    // What it was created from and converted into ("Replaces" and "Replaced by" are in the summary).
    for key in ["sourceId", "convertedToId"] {
      if let other = doc.text(key), let record = one.record(.documents, other) { found.append(record) }
    }
    // Documents made from this one (invoices from an order, notes from an invoice), by type in the
    // web's order, then by number.
    let ids = Set(found.map(\.rid))
    let order = ["proforma", "sales_order", "invoice", "delivery_note", "credit", "bill", "vendor_credit"]
    let rank = { (doc: JSONValue) in order.firstIndex(of: doc.str("type")) ?? order.count }
    found += one.records(.documents)
      .filter { $0.str("sourceId") == id && !ids.contains($0.rid) && $0.str("companyId") == doc.str("companyId") }
      .sorted {
        rank($0) != rank($1)
          ? rank($0) < rank($1)
          : $0.str("number").compare($1.str("number"), options: .numeric) == .orderedAscending
      }
    return found
  }
}

/// `WaitingChequesNote`: on an invoice or bill, the cheques for it that wait
/// for an approver's confirmation, so nobody records the cheque a second
/// time. They don't count towards its balance until they are confirmed.
struct DocumentWaitingChequesNote: View {
  let doc: JSONValue
  let format: CompanyFormat
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let waiting = requests
    if !waiting.isEmpty {
      let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
      HStack(alignment: .top, spacing: 12) {
        IconView(.hourglass, size: 20)
          .foregroundStyle(palette[.amber(600)])
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          ForEach(waiting.map(Rec.init)) { record in
            Text(
              t(
                "Cheque {number} of {amount} for this document is waiting for confirmation. It counts once an approver confirms it.",
                ["number": record.raw.str("subjectNumber"), "amount": amount(record.raw)]))
          }
          // The register's waiting cheques, on a bill's cheques issued or another document's received.
          Button {
            Haptics.play(.tap)
            let tab = doc.str("type") == "bill" ? "issued" : "received"
            router.push(path: "/cheques?tab=\(tab)&filter=pending")
          } label: {
            Text(t("Cheques waiting for confirmation")).font(.web(14, .medium)).underline()
          }
          .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .font(.web(14))
      .foregroundStyle(palette[.amber(900)])
      .padding(16)
      .background(palette[.amber(50)], in: shape)
      .overlay { shape.strokeBorder(palette[.amber(200)], lineWidth: 1) }
    }
  }

  /// `usePendingChequeRequests`: the company's new cheques waiting for an
  /// approver whose payment would settle this document.
  private var requests: [JSONValue] {
    let companyId = model.one.companyId ?? ""
    let id = doc.rid
    return model.one.records(.approvals).filter { request in
      guard request.str("companyId") == companyId, request.str("status") == "pending",
        PmConfirm.isChequeRequest(request), request.str("kind") == "cheque_create",
        let payment = Self.payment(request)
      else { return false }
      return payment.list("allocations").contains { $0.str("documentId") == id }
    }
  }

  /// The payment `chequeSummary(request)` reads a new cheque from: the one
  /// proposed, else the one before; a security cheque settles no document.
  private static func payment(_ request: JSONValue) -> JSONValue? {
    if let proposal = PmConfirm.proposedPayment(request) { return proposal }
    return request.str("subjectTbl") == "securityCheques" ? nil : request["before"]
  }

  /// `fmt.money(summary.amount, summary.currency)`.
  private func amount(_ request: JSONValue) -> String {
    let payment = Self.payment(request)
    return format.money(payment?["amount"]?.double ?? 0, payment?.text("currency"))
  }
}

/// `Activity`: the document's log, the twelve latest first, each with when
/// it happened and by whom when that is known.
struct DocumentActivityCard: View {
  let docId: String
  let format: CompanyFormat
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let entries = model.one.records(.activities).filter { $0.str("documentId") == docId }
      .sorted { $0.str("at") > $1.str("at") }
      .prefix(12)
    Card {
      CardHeader(t("Activity"))
      if entries.isEmpty {
        Text(t("No activity yet."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
      } else {
        // A line down the side with a dot at each entry.
        VStack(alignment: .leading, spacing: 16) {
          ForEach(Array(entries).map(Rec.init)) { record in
            HStack(alignment: .top, spacing: 12) {
              Circle()
                .fill(palette.primary(500))
                .overlay { Circle().strokeBorder(palette.surface, lineWidth: 2) }
                .frame(width: 10, height: 10)
                .padding(.top, 5)
              VStack(alignment: .leading, spacing: 2) {
                Text(DcActivity.text(record.raw, format: format))
                  .font(.web(14))
                  .foregroundStyle(palette.slate(700))
                Text(DcActivity.byline(record.raw, when: format.dateTime(record.raw.text("at"))))
                  .font(.web(12))
                  .foregroundStyle(palette.slate(500))
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }
        .background(alignment: .leading) {
          Rectangle().fill(palette.slate(200)).frame(width: 1).padding(.leading, 4.5)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
      }
    }
  }
}

/// The words of an activity entry (src/db/activity.ts).
@MainActor
enum DcActivity {
  /// `activityText(activity, fmt)`: the message in the reader's language,
  /// its dates and amounts as the company writes them.
  static func text(_ entry: JSONValue, format: CompanyFormat) -> String {
    let key = entry.str("messageKey")
    if key.isEmpty { return dates(entry.str("message"), format) }
    var vars: [String: String] = [:]
    let arabic = LanguageStore.shared.isArabic ? entry.obj("messageVarsAr") : nil
    for (name, value) in entry.obj("messageVars")?.object ?? [:] {
      // `names[key] ?? value`: an Arabic name when there is one.
      let own = arabic?[name]
      let shown = own.flatMap { $0.isNull ? nil : $0 } ?? value
      if let text = shown.string {
        vars[name] = dates(text, format)
      } else if let number = shown.double {
        vars[name] = Money.jsString(number)
      }
    }
    for (name, money) in entry.obj("messageMoney")?.object ?? [:] {
      vars[name] = format.money(money.num("amount"), money.text("currency"))
    }
    return t(key, vars)
  }

  /// `activityByline(activity, when)`: "{when} · by {name}" once who did it is known.
  static func byline(_ entry: JSONValue, when: String) -> String {
    let name = entry.str("byName").trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? when : t("{when} · by {name}", ["when": when, "name": name])
  }

  /// Every day written as "2026-11-30" (`/\b\d{4}-\d{2}-\d{2}\b/g`) in the company's format.
  private static func dates(_ text: String, _ format: CompanyFormat) -> String {
    let pattern = "(?<![A-Za-z0-9_])[0-9]{4}-[0-9]{2}-[0-9]{2}(?![A-Za-z0-9_])"
    guard let iso = try? NSRegularExpression(pattern: pattern) else { return text }
    var out = text
    // From the end, so the ranges still ahead stay where they were.
    for match in iso.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
      guard let range = Range(match.range, in: out) else { continue }
      out.replaceSubrange(range, with: format.date(String(out[range])))
    }
    return out
  }
}
