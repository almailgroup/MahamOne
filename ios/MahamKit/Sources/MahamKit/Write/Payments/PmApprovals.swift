import Foundation

/// The port of the web's approval requests (src/db/approvals.ts): deciding
/// them (approve, reject), taking them back, letting them expire, and
/// carrying out an approved change on the approver's device: on documents
/// (edit, void, un-void), payments and cheques (src/db/cheque-approvals.ts)
/// and items issued to employees. Requests for documents are made by
/// `DcApprovals.requestApproval`, for cheques by `PmChequeApprovals.requestConfirmation`.
public enum PmApprovals {
  // MARK: The activity log

  static let documentLog: [String: String] = [
    "asked": "Approval asked for on {number}", "cancelled": "Approval request on {number} cancelled",
    "approved": "Approval request on {number} approved", "rejected": "Approval request on {number} rejected",
    "expired": "Approval request on {number} expired",
  ]
  static let chequeLog: [String: String] = [
    "asked": "Confirmation asked for cheque {number}", "cancelled": "Confirmation request for cheque {number} cancelled",
    "approved": "Cheque {number} confirmed", "rejected": "Cheque {number} not confirmed",
    "expired": "Confirmation request for cheque {number} expired",
  ]
  static let payrollLog: [String: String] = [
    "asked": "Pay run {period} sent for approval", "cancelled": "Approval request for pay run {period} cancelled",
    "approved": "Approval given for pay run {period}", "rejected": "Approval refused for pay run {period}",
    "expired": "Approval request for pay run {period} expired",
  ]
  static let letterLog: [String: String] = [
    "asked": "Letter sent for approval", "cancelled": "Approval request for a letter cancelled",
    "approved": "Approval given to issue a letter", "rejected": "Approval refused to issue a letter",
    "expired": "Approval request for a letter expired",
  ]
  static let issueLog: [String: String] = [
    "asked": "Items to issue to {name} sent for approval", "cancelled": "Request to issue items to {name} cancelled",
    "approved": "Items issued to {name} confirmed", "rejected": "Items to issue to {name} not confirmed",
    "expired": "Request to issue items to {name} expired",
  ]

  static func isStockIssue(_ request: JSONValue) -> Bool {
    request["kind"] == .string("stock_issue") && request["subjectTbl"] == .string("stockIssues")
  }

  /// `chequeContact(request)`: the contact a cheque request is about.
  static func chequeContact(_ ctx: WriteContext, _ request: JSONValue) -> String? {
    if let client = request["after"]?["clientId"]?.string, !client.isEmpty { return client }
    let table = request.dcText("subjectTbl") == "payments" ? "payments" : "securityCheques"
    return ctx.get(table, request.dcText("subjectId"))?.dcNonEmpty("clientId")
  }

  /// `logRequest(request, what)`: on the activity of the record it is about.
  public static func logRequest(_ ctx: WriteContext, _ request: JSONValue, _ what: String) {
    let action = "approval:\(what)"
    let subjectId = request.dcText("subjectId")
    let number = ["number": request.dcText("subjectNumber")]
    if Roles.isPayrollApproval(request) {
      // Payroll activity: private, as the pay run is.
      ctx.logActivity(
        entity: "payroll", entityId: subjectId, action: action,
        message: ActivityMessage(payrollLog[what] ?? what, vars: ["period": request.dcText("subjectNumber")]))
      return
    }
    if Roles.isLetterApproval(request) {
      let employee = request["after"]?["employeeId"]?.string
      let about = (employee?.isEmpty ?? true) ? nil : employee
      ctx.logActivity(
        entity: "employee", entityId: about ?? subjectId, action: action, message: ActivityMessage(letterLog[what] ?? what),
        refs: ActivityRefs(employeeId: about))
      return
    }
    if isStockIssue(request) {
      if what == "asked" { return }
      let recipient = request["after"]?["recipient"]
      let name = recipient?["name"]?.string ?? ""
      let nameAr = recipient?["nameAr"]?.string ?? ""
      ctx.logActivity(
        entity: "stock", entityId: subjectId, action: action,
        message: ActivityMessage(issueLog[what] ?? what, vars: ["name": name], arabic: ["name": nameAr.isEmpty ? name : nameAr]))
      return
    }
    let table = request.dcText("subjectTbl")
    if table == "payments" || table == "securityCheques" {
      ctx.logActivity(
        entity: table == "payments" ? "payment" : "cheque", entityId: subjectId, action: action,
        message: ActivityMessage(chequeLog[what] ?? what, vars: number),
        refs: ActivityRefs(clientId: chequeContact(ctx, request)))
      return
    }
    guard table == "documents" else { return }
    let doc = ctx.get("documents", subjectId)
    ctx.logActivity(
      entity: doc?["type"]?.string ?? "invoice", entityId: subjectId, action: action,
      message: ActivityMessage(documentLog[what] ?? what, vars: number),
      refs: ActivityRefs(clientId: doc?.dcNonEmpty("clientId"), documentId: subjectId))
  }

  // MARK: Reading

  /// `pendingRequests(companyId)`: waiting for a decision, the oldest first.
  public static func pendingRequests(_ ctx: WriteContext, companyId: String) -> [JSONValue] {
    let waiting = ctx.all("approvals") { $0["companyId"] == .string(companyId) && $0["status"] == .string("pending") }
    return waiting.enumerated().sorted { a, b in
      let x = a.element.dcText("requestedAt")
      let y = b.element.dcText("requestedAt")
      return x == y ? a.offset < b.offset : WebJS.less(x, y)
    }.map(\.element)
  }

  /// `requestShownTo(request, link)`: a request about People data is left
  /// out for a member the owner gave no access to Maham People.
  public static func requestShownTo(_ request: JSONValue, peopleClosed: Bool) -> Bool {
    !(Privacy.isPrivateRecord("approvals", request) && peopleClosed)
  }

  /// A request for a new cheque payment: its scans wait with it under the payment's id.
  static func asksForNewCheque(_ request: JSONValue) -> Bool {
    request["subjectTbl"] == .string("payments") && request["kind"] == .string("cheque_create")
  }

  /// `dropUnusedFiles(requests)`: a cheque that was never recorded keeps no files.
  static func dropUnusedFiles(_ ctx: WriteContext, _ requests: [JSONValue]) {
    for request in requests where asksForNewCheque(request) {
      let id = request.dcText("subjectId")
      if ctx.get("payments", id) != nil { continue }
      for file in ctx.all("attachments", where: { $0["ownerId"] == .string(id) }) { ctx.delete("attachments", file.dcId) }
    }
  }

  // MARK: Deciding

  /// `cancelApproval(id)`: taken back while it waits (whoever asked), or cancelled (an approver).
  public static func cancelApproval(_ ctx: WriteContext, id: String, link: DcLink?) {
    guard let current = ctx.get("approvals", id), current["status"] == .string("pending") else { return }
    let now = JSONValue.string(ctx.stamp)
    ctx.put(
      "approvals",
      DcJS.merge(
        current,
        [
          ("status", "cancelled"), ("decidedBy", link.map { JSONValue.string($0.userId) } ?? .null), ("decidedAt", now),
          ("updatedAt", now),
        ]))
    logRequest(ctx, current, "cancelled")
    // In the cloud, the sync that sends it tidies up.
    if link == nil { dropUnusedFiles(ctx, [current]) }
  }

  /// `decideApproval(id, decision, note)`: an approver's decision, saved.
  /// Returns whether to carry it out now (`applyApproval`): in a company kept
  /// in the cloud it is carried out once the cloud has taken the decision
  /// (`carryOutDecided`, after the sync that sends it). `payrollApprovalOn`:
  /// salary approval is on for this company (`payrollApprovalOn`).
  @discardableResult
  public static func decideApproval(
    _ ctx: WriteContext, id: String, decision: String, note: String = "", link: DcLink?, payrollApprovalOn: Bool = false,
    pwLink: PwLink? = nil
  ) throws -> Bool {
    let request = ctx.get("approvals", id)
    let turnedDown = request?["status"] == .string("approved") && decision == "rejected"
    guard let request, request["status"] == .string("pending") || turnedDown else {
      throw WriteFailure("This request has already been decided.")
    }
    if !DcApprovals.approverOf(link) { throw WriteFailure("Only an approver decides approval requests.") }
    if decision == "approved" && Roles.isPayrollApproval(request) {
      try assertPayrollDecision(ctx, request, link: link, on: payrollApprovalOn)
    }
    if decision == "approved" && Roles.isLetterApproval(request) {
      try PwLetters.assertRequest(ctx, request, link: pwLink)
    }
    let now = JSONValue.string(ctx.stamp)
    ctx.put(
      "approvals",
      DcJS.merge(
        request,
        [
          ("status", .string(decision)), ("decidedBy", link.map { JSONValue.string($0.userId) } ?? .null),
          ("decidedAt", now), ("decisionNote", .string(WebJS.trim(note))), ("updatedAt", now),
        ]))
    logRequest(ctx, request, decision)
    if link != nil { return false }
    if decision == "approved" { return true }
    dropUnusedFiles(ctx, [request])
    return false
  }

  /// `assertPayrollDecision(request, link)`: a member never approves a pay
  /// run they sent themselves (the owner may), and only as it was sent.
  static func assertPayrollDecision(_ ctx: WriteContext, _ request: JSONValue, link: DcLink?, on: Bool) throws {
    guard let link, on else { return }
    if request["requestedBy"] == .string(link.userId) && link.role != .owner {
      throw WriteFailure("Only the owner approves a pay run they sent for approval themselves.")
    }
    guard let run = ctx.get("payRuns", request.dcText("subjectId")) else {
      throw WriteFailure("This pay run isn’t on this device yet. Let it sync, then decide.")
    }
    if run["updatedAt"] != request["after"]?["runUpdatedAt"] {
      throw WriteFailure(
        "The pay run on this device isn’t as it was sent for approval. Let the device sync; if it still differs, the pay run changed since: reject this request, and it can be sent again."
      )
    }
  }

  /// Whether this app can carry out an approved request of this kind.
  public static func canCarryOut(_ request: JSONValue) -> Bool {
    if Roles.isPayrollApproval(request) { return false }
    if Roles.isLetterApproval(request) || isStockIssue(request) || PmConfirm.isChequeRequest(request) { return true }
    guard request["subjectTbl"] == .string("documents") else { return false }
    let kind = request.dcText("kind")
    return kind == "invoice_edit" || kind == "invoice_void" || kind == "invoice_unvoid"
  }

  /// `mergeProposal(current, before, after)`: only the fields the request
  /// changed, carried onto the document as it is now.
  public static func mergeProposal(_ current: JSONValue, _ before: JSONValue, _ after: JSONValue) -> JSONValue {
    var merged = WebJS.spread(current)
    for field in Roles.invoiceContentFields {
      if Roles.sameData(before[field], after[field]) { continue }
      if let value = after[field] { merged[field] = value } else { merged.removeValue(forKey: field) }
    }
    return .object(merged)
  }

  /// `changedSinceAsked(request, current)`: the document changed, in what it says, since the request was made.
  public static func changedSinceAsked(_ request: JSONValue, _ current: JSONValue) -> Bool {
    guard request["kind"] == .string("invoice_edit"), let before = WebJS.present(request["before"]), WebJS.truthy(before)
    else { return false }
    return !Roles.sameData(Roles.invoiceContent(current), before)
  }

  /// The cloud's counter a request takes when carrying it out issues a
  /// document without a number (restoring a void draft that never had one).
  public static func counterRequest(_ ctx: WriteContext, id: String) -> DcCounterRequest? {
    guard let request = ctx.get("approvals", id), request["status"] == .string("approved") else { return nil }
    if Roles.isLetterApproval(request) { return PwLetters.requestCounter(ctx, request) }
    guard request["subjectTbl"] == .string("documents"), request["kind"] == .string("invoice_unvoid") else {
      return nil
    }
    return DcDocuments.issueCounterRequest(ctx, id: request.dcText("subjectId"), status: "sent")
  }

  /// `applyApproval(id)`: an approved request carried out on this (the
  /// approver's) device, and marked applied.
  public static func applyApproval(
    _ ctx: WriteContext, id: String, link: DcLink?, reserved: ReservedCounter? = nil, tr: I18n.Translator = .english,
    pwLink: PwLink? = nil
  ) throws {
    guard let request = ctx.get("approvals", id), request["status"] == .string("approved") else { return }
    // A pay run's approval is carried out by whoever posts the pay run.
    if Roles.isPayrollApproval(request) { return }
    if Roles.isLetterApproval(request) {
      // Issued on this (the approver's) device, as it was sent.
      try PwLetters.applyRequest(ctx, request, reserved: reserved, link: pwLink)
      markApplied(ctx, id, resultId: nil)
      return
    }
    if isStockIssue(request) {
      let resultId = try IwStockIssues.applyStockIssueRequest(ctx, request)
      markApplied(ctx, id, resultId: resultId)
      return
    }
    if PmConfirm.isChequeRequest(request) {
      let resultId = try PmChequeApprovals.applyChequeRequest(ctx, request, link: link, tr: tr)
      markApplied(ctx, id, resultId: resultId)
      return
    }
    guard request["subjectTbl"] == .string("documents") else { throw PmChequeApprovals.cannot() }
    guard let doc = ctx.get("documents", request.dcText("subjectId")) else {
      throw WriteFailure("The document of this request no longer exists.")
    }
    let after = WebJS.present(request["after"]) ?? .object([:])
    switch request.dcText("kind") {
    case "invoice_edit":
      let before = WebJS.present(request["before"]) ?? .object([:])
      try DcDocuments.saveDocument(ctx, mergeProposal(doc, before, after), reserved: reserved, link: link)
    case "invoice_void":
      if doc["status"] != .string("void") {
        let reason = after["voidReason"]?.string ?? request.dcText("reason")
        try DcDocuments.setDocumentStatus(
          ctx, id: doc.dcId, status: "void", patch: [("voidReason", .string(reason))], reserved: reserved, link: link)
      }
    case "invoice_unvoid":
      if doc["status"] == .string("void") {
        try DcDocuments.setDocumentStatus(ctx, id: doc.dcId, status: "sent", reserved: reserved, link: link)
      }
    default:
      throw PmChequeApprovals.cannot()
    }
    markApplied(ctx, id, resultId: nil)
  }

  static func markApplied(_ ctx: WriteContext, _ id: String, resultId: String?) {
    guard let done = ctx.get("approvals", id), done["status"] == .string("approved") else { return }
    var patch: DcPatch = [("status", "applied")]
    if let resultId, !resultId.isEmpty { patch.append(("resultId", .string(resultId))) }
    patch.append(("updatedAt", .string(ctx.stamp)))
    ctx.put("approvals", DcJS.merge(done, patch))
  }

  /// `carryOutDecided(companyId, ids, inCloud)`: what the sync does with the
  /// decisions this device sent, once the cloud has taken them, with the
  /// requests as the cloud keeps them: an approved one is carried out (each
  /// on its own; one that can't be stays approved, to be carried out again
  /// or rejected); a new cheque turned down or taken back leaves its scans
  /// only when the cloud has no payment for it (`inCloud` answers true when
  /// it can't tell). Returns the requests that couldn't be carried out, with why.
  @discardableResult
  public static func carryOutDecided(
    _ ctx: WriteContext, companyId: String, ids: [String], link: DcLink?, inCloud: (String) -> Bool = { _ in true },
    tr: I18n.Translator = .english, pwLink: PwLink? = nil
  ) -> [String: Error] {
    var failed: [String: Error] = [:]
    for id in DcJS.unique(ids) {
      guard let request = ctx.get("approvals", id), request["companyId"] == .string(companyId) else { continue }
      let status = request.dcText("status")
      if status == "approved" {
        var problem: Error?
        _ = PmWrite.attempt(ctx) { child in
          do {
            try applyApproval(child, id: id, link: link, tr: tr, pwLink: pwLink)
          } catch {
            problem = error
            throw error
          }
        }
        if let problem { failed[id] = problem }
      } else if (status == "rejected" || status == "cancelled") && asksForNewCheque(request),
        ctx.get("payments", request.dcText("subjectId")) == nil, !inCloud(request.dcText("subjectId"))
      {
        dropUnusedFiles(ctx, [request])
      }
    }
    return failed
  }

  /// `expirePending(companyId, on)`: requests that waited longer than the
  /// rules allow are cancelled, on an approver's device, of those the person
  /// is shown. Returns how many.
  @discardableResult
  public static func expirePending(
    _ ctx: WriteContext, companyId: String, on: String? = nil, link: DcLink?, peopleClosed: Bool = false
  ) -> Int {
    let company = ctx.get("companies", companyId)
    guard let days = DcApprovals.rulesInEffect(company, link)?["expireDays"]?.double, days > 0,
      DcApprovals.approverOf(link)
    else { return 0 }
    let day = on ?? ctx.today
    let waiting = ctx.all("approvals") { $0["companyId"] == .string(companyId) && $0["status"] == .string("pending") }
    let old = waiting.filter { request in
      let asked = WebJS.prefix(request.dcText("requestedAt"), 10)
      return WebJS.less(ISODates.addDays(asked, Int(days.rounded(.towardZero))), day)
        && requestShownTo(request, peopleClosed: peopleClosed)
    }
    for request in old {
      let now = JSONValue.string(ctx.stamp)
      ctx.put(
        "approvals",
        DcJS.merge(
          request,
          [
            ("status", "cancelled"), ("decidedBy", link.map { JSONValue.string($0.userId) } ?? .null),
            ("decidedAt", now), ("expired", .bool(true)), ("updatedAt", now),
          ]))
      logRequest(ctx, request, "expired")
    }
    return old.count
  }
}
