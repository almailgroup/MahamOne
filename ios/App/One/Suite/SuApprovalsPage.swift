import MahamKit
import SwiftUI

// Approval requests (`src/pages/approvals.tsx`, `src/features/approvals`):
// changes waiting for an approver, the person's own requests and the
// decided ones, decided here as on the web (SuDecide.swift).

enum SuApprovals {
  /// What each kind of request asks for (English keys).
  static func kindLabel(_ kind: String) -> String {
    switch kind {
    case "invoice_edit": "Change to an issued document"
    case "invoice_void": "Void"
    case "invoice_unvoid": "Restore from void"
    case "cheque_create": "New cheque"
    case "cheque_edit": "Change to a cheque"
    case "cheque_delete": "Cheque deleted"
    case "cheque_replace": "Cheque replaced"
    case "security_cheque_cash": "Security cheque cashed"
    case "payroll": "Pay run"
    case "letter": "Employee letter"
    case "stock_issue": "Items issued"
    default: "Approval request"
    }
  }

  /// A request's state: its words and tone.
  static func status(_ status: String) -> StatusMeta {
    switch status {
    case "pending": StatusMeta(label: "Waiting for approval", tone: .amber)
    case "approved": StatusMeta(label: "Approved", tone: .blue)
    case "rejected": StatusMeta(label: "Rejected", tone: .red)
    case "cancelled": StatusMeta(label: "Cancelled", tone: .gray)
    case "applied": StatusMeta(label: "Approved and done", tone: .green)
    default: StatusMeta(label: "Approval request", tone: .gray)
    }
  }

  /// What each field of a document is called (`FIELD_LABELS`).
  static let fieldLabels: [String: String] = [
    "type": "Document type", "number": "Number", "clientId": "Customer", "issueDate": "Issue date",
    "dueDate": "Due date", "poNumber": "PO number", "vendorReference": "Vendor reference", "currency": "Currency",
    "exchangeRate": "Exchange rate", "items": "Lines", "discount": "Discount", "discountType": "Discount type",
    "taxes": "Taxes", "charges": "Charges", "pricesIncludeTax": "Prices include tax", "deposit": "Deposit requested",
    "depositDueDate": "Deposit due", "notes": "Notes", "terms": "Terms", "footer": "Footer", "intro": "Introduction",
    "templateId": "Template", "accentColor": "Colour of this document", "deliveryDate": "Delivery date",
    "deliveryPlace": "Delivery place", "retentionPercent": "Retention", "retentionKind": "Retention kind",
    "replacesNumber": "Replaces",
  ]

  /// The fields an edit request changes, in the order a document shows them.
  static func changes(_ request: JSONValue) -> [SuFieldChange] {
    guard request.str("kind") == "invoice_edit" else { return [] }
    let before = request["before"]
    let after = request["after"]
    return Roles.invoiceContentFields.compactMap { (field: String) -> SuFieldChange? in
      let old = before?[field]
      let asked = after?[field]
      if Roles.sameData(old, asked) { return nil }
      return SuFieldChange(field: field, label: fieldLabels[field] ?? field, before: old, after: asked)
    }
  }

  /// The requests the person may see, as the tab shows them.
  static func shown(_ all: [JSONValue], tab: String, userId: String) -> [JSONValue] {
    switch tab {
    case "waiting":
      return all.filter { $0.str("status") == "pending" }.sorted { $0.str("requestedAt") < $1.str("requestedAt") }
    case "mine":
      return all.filter { $0.str("requestedBy") == userId }.sorted(by: newest)
    default:
      return Array(all.filter { $0.str("status") != "pending" }.sorted(by: newest).prefix(100))
    }
  }

  static func newest(_ a: JSONValue, _ b: JSONValue) -> Bool {
    (a.text("decidedAt") ?? a.str("requestedAt")) > (b.text("decidedAt") ?? b.str("requestedAt"))
  }

  /// `expirePending(company.id)`, as the web's Approvals runs it when an
  /// approver opens it (inbox.tsx): requests that waited longer than the
  /// rules allow are cancelled and marked expired, on this approver's
  /// iPhone, of those the person is shown. Only once this iPhone has caught
  /// up with the cloud (`useCaughtUp`): one still waiting here may have been
  /// decided on another device meanwhile. Saved like every decision (the
  /// parity-tested port in MahamKit); a new cheque's request that expires
  /// leaves its scans once the cloud has it, as the web's sync tidies up
  /// (`settleDecisions`).
  /// The companies whose overdue requests are being ended now.
  @MainActor private static var expiring: Set<String> = []

  @MainActor
  static func expirePending(_ model: AppModel) async {
    let one = model.one
    guard let link = one.writeLink, DcApprovals.approverOf(link), let companyId = one.companyId else { return }
    // One run a company at a time (Home and Approvals both ask): a second
    // one would read the same requests as still waiting and end them twice.
    guard !expiring.contains(companyId) else { return }
    expiring.insert(companyId)
    defer { expiring.remove(companyId) }
    // `requestShownTo(request, link)`: a pay run's or a letter's is left to
    // approvers the owner didn't close Maham People to, and to the next
    // look while the owner's limits on this one aren't known yet.
    func peopleClosed(_ link: DcLink) -> Bool { !Roles.opensPeople(link.role, copy: one.link) }
    // Nothing waited too long: nothing to catch up for.
    let due =
      one.peek { ctx in
        PmApprovals.expirePending(ctx, companyId: companyId, link: link, peopleClosed: peopleClosed(link))
      } ?? 0
    guard due > 0 else { return }
    let asked = Date()
    await one.syncNow()
    guard one.companyId == companyId, let state = one.syncState, state.status == .ready,
      let synced = state.lastSyncAt, synced >= asked, let fresh = one.writeLink, DcApprovals.approverOf(fresh)
    else { return }
    let newCheques = one.records(.approvals).filter {
      $0.str("status") == "pending" && $0.str("kind") == "cheque_create" && $0.str("subjectTbl") == "payments"
    }.map(\.rid)
    let closed = peopleClosed(fresh)
    guard
      let expired = try? await one.write({ ctx in
        PmApprovals.expirePending(ctx, companyId: companyId, link: fresh, peopleClosed: closed)
      }), expired > 0
    else { return }
    let ended = newCheques.filter { one.record(.approvals, $0)?.flag("expired") == true }
    if !ended.isEmpty {
      Task { for id in ended { await SuDecide.settle(model, id) } }
    }
  }
}

/// A field a request changes: what it says now and what is asked for.
struct SuFieldChange: Identifiable {
  let field: String
  let label: String
  let before: JSONValue?
  let after: JSONValue?
  var id: String { field }
}

/// `/approvals`: Waiting, Asked by me and Decided.
struct SuApprovalsPage: View {
  @Environment(AppModel.self) private var model
  @State private var tab = "waiting"

  var body: some View {
    let role = SuRole(model)
    // Requests about People data (a pay run's, a letter's) stay out of sight
    // of those who don't see People, or whom the owner gave no access to it
    // (`requestShownTo`), and of everyone but the owner until the company's
    // copy has been told the owner's limits (`OwnerLimits.opensPeople`): the
    // cloud sends them to admins and accountants whatever their limits.
    let people = OwnerLimits.opensPeople(model)
    let all = model.one.records(.approvals).filter {
      people || !Privacy.isPrivateRecord("approvals", $0)
    }
    let shown = SuApprovals.shown(all, tab: tab, userId: role.userId)
    let waiting = all.filter { $0.str("status") == "pending" }.count
    WebPage(refresh: { [model] in await model.one.sync() }) {
      PageHeader(
        t("Approval requests"),
        description: t(
          "Changes to issued documents that wait for the owner or a member the owner allowed to approve."))
      if suLoading(model, empty: all.isEmpty) {
        SuLoadingCard()
      } else {
        ListCard {
          Segmented(
            selection: $tab,
            options: [
              SegmentOption("waiting", t("Waiting"), count: waiting),
              SegmentOption("mine", t("Asked by me")),
              SegmentOption("decided", t("Decided")),
            ])
        } rows: {
          if shown.isEmpty {
            WebEmptyState(
              icon: .clipboardCheck,
              title: tab == "waiting" ? t("Nothing is waiting for approval.") : t("No requests yet."),
              description: role.approver
                ? t("Changes that need your approval show here.")
                : t("Changes you send for approval show here until they are decided."))
          } else {
            ForEach(shown.map(Rec.init)) { record in
              SuRow {
                if InvIssues.isRequest(record.raw) {
                  // `IssueRequestCard`: who is given what, from where and when.
                  SuIssueRequestRow(request: record.raw)
                } else {
                  SuRequestCard(request: record.raw)
                }
              }
            }
          }
        }
      }
    }
    // Opened by an approver (again, once the person becomes one, and once a
    // sync goes through after one failed).
    .task(id: expiryKey) { await SuApprovals.expirePending(model) }
  }

  /// The company, whether the person approves in it, and whether the last
  /// sync went through: what the expiry runs again for. Syncs that keep
  /// failing (offline) leave it as it is, so nothing runs again until one
  /// goes through.
  private var expiryKey: String {
    let one = model.one
    let approver = one.writeLink.map { DcApprovals.approverOf($0) } ?? false
    return "\(one.companyId ?? "")|\(approver)|\(one.engineStatus?.error == nil)"
  }
}

/// A request to issue items in the list, as the web's inbox shows it
/// (`IssueRequestCard` with `showSubject`); without the items it was sent
/// with, only what it is and where it stands.
private struct SuIssueRequestRow: View {
  let request: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var names: [String: String] = [:]

  var body: some View {
    let format = model.one.format
    if let issue = InvIssues.requestedIssue(request) {
      InvIssueRequestCard(
        request: request, issue: issue, warehouse: InvText.name(model.one.record(.warehouses, issue.str("warehouseId"))),
        format: format, names: names, inList: true
      )
      .task(id: model.one.companyId) { names = await SuMemberNames.names(model) }
    } else {
      Text(suJoin([t(SuApprovals.kindLabel(request.str("kind"))), t(InvIssues.requestMeta(request.str("status")).label)]))
        .font(.web(14))
        .foregroundStyle(palette.slate(600))
    }
  }
}

/// One request: what is asked and about what, its state, who asked and
/// when, why, the fields it changes, and the decision. A cheque's
/// (`ChequeRequestCard`) also says the cheque it would record or is about,
/// and shows the scans attached to a new one.
struct SuRequestCard: View {
  let request: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  /// The team's names by account (`useMemberNames`), once the cloud has answered.
  @State private var names: [String: String] = [:]

  var body: some View {
    let cheque = PmConfirm.isChequeRequest(request)
    let summary = PmChequeChanges.summary(request)
    let meta = cheque ? SuApprovals.chequeStatus(request.str("status")) : SuApprovals.status(request.str("status"))
    let format = model.one.format
    let changes = cheque ? SuApprovals.chequeChanges(request) : SuApprovals.changes(request)
    let scans = self.scans
    VStack(alignment: .leading, spacing: 12) {
      FlowLayout(spacing: 8, lineSpacing: 6) {
        Text(t(SuApprovals.kindLabel(request.str("kind"))))
          .font(.web(16, .medium))
          .foregroundStyle(palette.slate(900))
        subject
        Badge(status: meta)
        if request.flag("expired") { Badge(t("Expired"), tone: .gray) }
      }
      if let summary {
        SuChequeDetails(summary: summary)
      }
      Text(t("Asked by {name} · {date}", ["name": askedBy, "date": format.dateTime(request.text("requestedAt"))]))
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
      if let reason = request.text("reason") {
        Text(reason)
          .font(.web(14))
          .foregroundStyle(palette.slate(700))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.sm, style: .continuous))
      }
      // A letter waiting to be issued, as it would print (`LetterRequestCard`).
      if Roles.isLetterApproval(request), request.str("status") == "pending" {
        if let letter = model.one.record(.employeeLetters, request.str("subjectId")) {
          PeLetterPreview(letter: letter)
        } else {
          Text(t("This letter isn’t on this device yet. Let it sync, then decide."))
            .font(.web(12))
            .foregroundStyle(palette[.amber(700)])
        }
      }
      if !changes.isEmpty {
        SuChangesTable(
          changes: changes, chequeCurrency: cheque ? (summary?.currency ?? "") : nil, totals: cheque ? nil : totals)
      }
      if request.str("kind") == "cheque_delete" {
        Text(t("Asks to delete this cheque."))
          .font(.web(14))
          .foregroundStyle(palette.slate(600))
      }
      if let cashing = changedCashing {
        Text(
          t(
            "Security cheque {number} has changed since cashing it was asked for. Reject this request, and ask again if it is still needed.",
            ["number": cashing.str("number")])
        )
        .font(.web(14))
        .foregroundStyle(palette[.amber(700)])
      }
      if !scans.isEmpty {
        SuChequeScans(files: scans)
      }
      // A pay run's: its totals by department and position, and each employee's pay on this iPhone.
      if request.str("kind") == "payroll" {
        if let details = request["after"], details["totals"] != nil {
          PwPayrollTotals(details: details)
        }
        if let run = model.one.record(.payRuns, request.str("subjectId")) {
          if pending && run["updatedAt"] != request["after"]?["runUpdatedAt"] {
            Text(
              t(
                "The pay run on this device isn’t as it was sent for approval. Let the device sync; if it still differs, the pay run changed since: reject this request, and it can be sent again."
              )
            )
            .font(.web(12))
            .foregroundStyle(palette[.amber(700)])
          }
          PwPayrollRunEmployees(run: run)
        }
      }
      if pending, let doc, changedSinceAsked(doc) {
        Text(t("The document has changed since this was asked. Approving changes only what was asked for."))
          .font(.web(12))
          .foregroundStyle(palette[.amber(700)])
      }
      if let decided = request.text("decidedAt"), !pending {
        Text(decision(meta, decided: decided, format: format))
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
      }
      // Not on a pay run's: approved is its normal state until the run is posted.
      if request.str("status") == "approved" && !Roles.isPayrollApproval(request)
        && !model.one.decisionUnsent(request.rid).unsent
      {
        Text(
          cheque
            ? t(
              "Confirmed, but not recorded yet on this device. Carry it out again, or reject it if it can’t be recorded."
            )
            : t(
              "Approved, but not carried out yet on this device. Carry it out again, or reject it if it can’t be carried out."
            )
        )
        .font(.web(12))
        .foregroundStyle(palette[.amber(700)])
      }
      SuRequestActions(request: request)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 4)
    .task(id: model.one.companyId) { names = await SuMemberNames.names(model) }
  }

  private var pending: Bool { request.str("status") == "pending" }

  /// The scans attached to a new cheque, for the approver to see.
  private var scans: [JSONValue] {
    guard request.str("kind") == "cheque_create", request.str("subjectTbl") == "payments" else { return [] }
    let owner = request.str("subjectId")
    return model.one.records(.attachments).filter { $0.str("ownerId") == owner }
  }

  /// The security cheque to cash as it is now, when it changed since cashing
  /// it was asked for: it can't be confirmed (the approver would confirm what isn't asked).
  private var changedCashing: JSONValue? {
    let status = request.str("status")
    guard request.str("kind") == "security_cheque_cash", status == "pending" || status == "approved",
      let cheque = model.one.record(.securityCheques, request.str("subjectId")),
      PmChequeApprovals.cashedChequeChanged(request, cheque)
    else { return nil }
    return cheque
  }

  /// `subjectLink`: the payment recorded (or the one a change is about);
  /// else the register's tab, on the requests waiting or on all of them.
  private var chequeLink: (route: Route, path: String?) {
    let one = model.one
    let payments = request.str("subjectTbl") == "payments"
    var targets: [String] = []
    if request.str("status") == "applied", payments, let result = request.text("resultId") { targets.append(result) }
    if payments && request.str("kind") != "cheque_create" { targets.append(request.str("subjectId")) }
    for target in targets {
      if let payment = one.record(.payments, target) {
        return (.payment(payment.str("direction") == "out" ? .made : .received, id: target), nil)
      }
    }
    let tab =
      request.str("subjectTbl") == "securityCheques"
      ? "security" : PmChequeChanges.summary(request)?.direction == "out" ? "issued" : "received"
    let filter = request.str("status") == "pending" ? "pending" : "all"
    return (.cheques, Route.cheques.path + "?tab=\(tab)&filter=\(filter)")
  }

  /// The document it is about, when it is on this iPhone.
  private var doc: JSONValue? {
    guard request.str("subjectTbl") == "documents" else { return nil }
    return model.one.record(.documents, request.str("subjectId"))
  }

  /// The card is on its subject's own page (a document's `DocumentApprovals`,
  /// a payment's `ChequeApprovals`, which the web shows without
  /// `showSubject`): a link there would open the page it is on again.
  private func onItsPage(_ route: Route) -> Bool {
    let shown = router.current
    // A payment's page, whichever list it was opened from.
    if case .payment(_, let id) = route, case .payment(_, let open) = shown { return id == open }
    return shown == route
  }

  /// "Invoice INV-0042", opening the document when it is here.
  @ViewBuilder
  private var subject: some View {
    let number = request.str("subjectNumber")
    let id = request.str("subjectId")
    let one = model.one
    if let doc, let type = DocType(rawValue: doc.str("type")) {
      // Not named again on the document's own page.
      if !onItsPage(type.route(doc.rid)) {
        SuLink("\(t(type.singular)) \(number)") { router.push(type.route(doc.rid)) }
      }
    } else if PmConfirm.isChequeRequest(request) {
      // "Cheque received 000123", "Security cheque given S-55"…
      let title = "\(t(SuApprovals.chequeWhat(PmChequeChanges.summary(request)))) \(number)"
      // Plain words on the payment's own page, as while the cheque is only asked for.
      let link = chequeLink
      if link.path != nil || !onItsPage(link.route) {
        SuLink(title) {
          if let path = link.path { router.push(path: path) } else { router.push(link.route) }
        }
      } else {
        Text(verbatim: title).font(.web(14)).foregroundStyle(palette.slate(600))
      }
    } else if request.str("subjectTbl") == "payRuns", one.record(.payRuns, id) != nil {
      SuLink("\(subjectLabel) \(number)") { router.push(.payRun(id: id)) }
    } else if request.str("subjectTbl") == "stockIssues", one.record(.stockIssues, id) != nil {
      SuLink("\(t("Items issued")) \(number)") { router.push(.stockIssue(id: id)) }
    } else if !number.isEmpty {
      Text(verbatim: "\(subjectLabel) \(number)").font(.web(14)).foregroundStyle(palette.slate(600))
    }
  }

  private var subjectLabel: String {
    let type = request["after"]?["type"]?.string ?? ""
    switch request.str("subjectTbl") {
    case "documents": return DocType(rawValue: type).map { t($0.singular) } ?? t("Document")
    case "payRuns": return t("Pay run")
    case "employeeLetters": return t("Letter")
    default: return ""
    }
  }

  /// `nameOf(requestedBy, names, requestedByName)`: by the team's names, or the name kept with the request.
  private var askedBy: String {
    SuMemberNames.nameOf(request.text("requestedBy"), names, kept: request.text("requestedByName"), model: model)
  }

  private func decision(_ meta: StatusMeta, decided: String, format: CompanyFormat) -> String {
    let name = SuMemberNames.nameOf(request.text("decidedBy"), names, model: model)
    let line = t(
      "{status} by {name} · {date}",
      ["status": t(meta.label), "name": name, "date": format.dateTime(decided)])
    return suJoin([line, request.text("decisionNote")])
  }

  /// `totalsOfRequest(request, doc, client)`: an edit's total before and as
  /// it would make it, worked out on the document as it is now (payments
  /// made since included); shown when it changes.
  private var totals: SuRequestTotals? {
    guard request.str("kind") == "invoice_edit", let doc else { return nil }
    let client = model.one.record(.clients, doc.str("clientId"))
    // `request.before ?? {}`.
    let before = request["before"].flatMap { $0.isNull ? nil : $0 } ?? .object([:])
    let after = request["after"].flatMap { $0.isNull ? nil : $0 } ?? .object([:])
    func total(_ merged: JSONValue) -> Double {
      DcCalc.computeDocument(merged, taxExempt: DcCalc.documentTaxExempt(merged, contact: client)).total
    }
    let was = total(PmApprovals.mergeProposal(doc, after, before))
    let would = total(PmApprovals.mergeProposal(doc, before, after))
    return was == would ? nil : SuRequestTotals(before: was, after: would, currency: doc.text("currency"))
  }

  /// `changedSinceAsked(request, doc)`: the document changed, in what it
  /// says, since the request was made (all of it, as the web compares it).
  private func changedSinceAsked(_ doc: JSONValue) -> Bool {
    PmApprovals.changedSinceAsked(request, doc)
  }
}

/// An edit's total before and as it would make it, in the document's currency.
struct SuRequestTotals {
  let before: Double
  let after: Double
  let currency: String?
}

/// "Field / Now / Asked for", and the total when it changes.
private struct SuChangesTable: View {
  let changes: [SuFieldChange]
  /// A cheque's changes, written in its currency (the cheque card's `Value`); nil: a document's.
  var chequeCurrency: String?
  var totals: SuRequestTotals?
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
      GridRow {
        Text(t("Field"))
        Text(t("Now"))
        Text(t("Asked for"))
      }
      .font(.web(12, .medium))
      .foregroundStyle(palette.slate(500))
      ForEach(changes) { change in
        Rectangle().fill(palette.slate(100)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
        GridRow {
          Text(t(change.label)).font(.web(14)).foregroundStyle(palette.slate(600))
          Text(written(change.before, field: change.field)).font(.web(14)).foregroundStyle(palette.slate(500))
          Text(written(change.after, field: change.field))
            .font(.web(14, .medium))
            .foregroundStyle(palette.slate(900))
        }
      }
      if let totals {
        let format = model.one.format
        Rectangle().fill(palette.slate(100)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
        GridRow {
          Text(t("Total")).font(.web(14)).foregroundStyle(palette.slate(600))
          Text(format.money(totals.before, totals.currency))
            .font(.web(14, tabular: true))
            .foregroundStyle(palette.slate(500))
          Text(format.money(totals.after, totals.currency))
            .font(.web(14, .medium, tabular: true))
            .foregroundStyle(palette.slate(900))
        }
      }
    }
  }

  /// A value as the request card writes it.
  private func written(_ raw: JSONValue?, field: String) -> String {
    guard let raw, !raw.isNull, raw.string != "" else { return "—" }
    if let chequeCurrency { return chequeWritten(raw, field: field, currency: chequeCurrency) }
    let format = model.one.format
    if field == "clientId", let id = raw.string {
      let name = model.one.contactName(id)
      return name.isEmpty ? t("Another customer") : name
    }
    if field == "items", let lines = raw.array { return tp(lines.count, "{count} line", "{count} lines") }
    if let flag = raw.bool { return flag ? t("Yes") : t("No") }
    if let text = raw.string { return ISODates.isISODate(text) ? format.date(text) : text }
    if let number = raw.double { return Money.jsString(number) }
    return t("Changed")
  }

  /// A cheque's value, as the cheque card writes it.
  private func chequeWritten(_ raw: JSONValue, field: String, currency: String) -> String {
    let format = model.one.format
    if field == "clientId", let id = raw.string {
      let name = model.one.contactName(id)
      return name.isEmpty ? t("Another contact") : name
    }
    // A Civil ID stays on the cheque: the request only says it changed.
    if field.hasSuffix("drawerCivilId") { return t("Changed") }
    if field == "allocations", let list = raw.array { return tp(list.count, "{count} document", "{count} documents") }
    if field == "amount" || field == "fee", let amount = raw.double { return format.money(amount, currency) }
    if field.hasSuffix("bank"), let bank = raw.string { return CtCheques.bankName(bank) }
    if let text = raw.string { return ISODates.isISODate(text) ? format.date(text) : text }
    if let number = raw.double { return Money.jsString(number) }
    return t("Changed")
  }
}

/// `DocumentApprovals`: on a document's page, its latest approval request (waiting, rejected or approved),
/// to decide or take back there as on Approvals. One that still needs someone (waiting, or approved and not
/// carried out yet) stands at the top of the page; one that is over goes further down, with the document's
/// history (`top`: which of the two this place is for). One decided while the page is open stays where it
/// was (`kept`): its card is still doing the work.
struct SuDocumentApprovals: View {
  let docId: String
  let top: Bool
  /// The request seen at the top since the page was opened.
  @Binding var kept: String?
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let latest = model.one.records(.approvals).filter { $0.str("subjectId") == docId }
      .sorted { $0.str("requestedAt") > $1.str("requestedAt") }.first
    let pending = latest?.str("status") == "pending"
    let needsSomeone = pending || latest?.str("status") == "approved"
    if let latest, ["pending", "rejected", "approved"].contains(latest.str("status")),
      top == (needsSomeone || latest.rid == kept)
    {
      Card {
        CardHeader(pending ? t("Waiting for approval") : t("Approval request"))
        CardBody {
          SuRequestCard(request: latest)
        }
      }
      .overlay {
        if pending {
          RoundedRectangle(cornerRadius: WebRadius.xl).stroke(palette[.amber(500)].opacity(0.4), lineWidth: 1)
        }
      }
      .accessibilityLabel(Text(t("Approval request")))
      .onChange(of: latest.rid, initial: true) { _, id in if top { kept = id } }
    }
  }
}
