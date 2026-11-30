import Foundation

/// A refused change sent for an approver instead (src/features/approvals/parked.ts):
/// the record goes back to the cloud's copy (`discardParked`) and the
/// change waits for an approver as a request, written as the web writes it
/// (`requestApproval`, `requestChequeConfirmation`).
extension SyncEngine {
  /// `sendParkedForApproval(companyId, entry, ctx, reason, byName)`: turns a
  /// change of an issued document the cloud refused (made before this
  /// device knew the company's approval rules, or on an older version) into
  /// an approval request: the document goes back to the cloud's copy, and
  /// the change waits for an approver. Returns the request.
  @discardableResult
  public func sendParkedForApproval(table: String, id: String, reason: String, byName: String?) async throws
    -> JSONValue
  {
    if WebJS.trim(reason).isEmpty { throw WriteFailure("Say why, for the approver.") }
    if table != "documents" { throw WriteFailure("Nothing to send for approval.") }
    // Deleted here when there is none: an issued document is asked to be voided instead.
    let proposal = mirror.record("documents", id)
    // What the cloud has: the change is asked for against it.
    let cloudCopy = (try? await api.getRecord(company: companyId, table: "documents", id: id))?.data
    guard let shown = proposal ?? cloudCopy else { throw WriteFailure("Nothing to send for approval.") }
    if pendingRequest(subjectId: id) {
      throw WriteFailure("A request on {number} is already waiting for approval.", ["number": shown.dcText("number")])
    }
    let company = mirror.record("companies", companyId)
    var kind: String?
    if let cloudCopy {
      if let proposal {
        kind = DcApprovals.changeKind(cloudCopy, proposal)
      } else if cloudCopy["status"] != .string("draft") && cloudCopy["status"] != .string("void")
        && Roles.rulesCoverDocument(Roles.approvalRulesOf(company), cloudCopy["type"])
      {
        kind = "invoice_void"
      }
    }
    guard let kind else { throw WriteFailure("This change can’t be sent for approval. Undo it instead.") }
    if try await discardParked(table: table, id: id) != .undone {
      throw WriteFailure("Nothing to send for approval.")
    }
    guard let subject = mirror.record("documents", id) else { throw WriteFailure("Nothing to send for approval.") }
    let link = writeLink
    return try write(byName: byName) { ctx in
      try DcApprovals.requestApproval(
        ctx, kind: kind, subject: subject, proposal: proposal, reason: reason, byName: byName, link: link)
    }
  }

  /// `sendParkedForConfirmation(companyId, entry, ctx, reason, byName)`:
  /// turns a cheque the cloud refused (recorded, changed or deleted before
  /// this device knew the company's cheque rules, or on an older version)
  /// into a request for confirmation: the record goes back to the cloud's
  /// copy (a new one leaves this device, and the documents it paid are open
  /// again), and the change waits for an approver. Returns the request.
  @discardableResult
  public func sendParkedForConfirmation(
    table: String, id: String, reason: String, byName: String?, tr: I18n.Translator = .english
  ) async throws -> JSONValue {
    guard SyncProblems.canSendForConfirmation(table: table, error: CloudErrorCode.approvalRequired.rawValue) else {
      throw WriteFailure("Nothing to send for confirmation.")
    }
    let local = mirror.record(table, id)
    let remote = (try? await api.getRecord(company: companyId, table: table, id: id))?.data
    if local == nil && remote == nil { throw WriteFailure("Nothing to send for confirmation.") }
    if pendingRequest(subjectId: id) {
      throw WriteFailure("A request on this cheque is already waiting for confirmation.")
    }
    // Back to the cloud's copy: the change is asked for against it.
    _ = try await discardParked(table: table, id: id, deleteNew: true)
    if table == "payments" {
      var paid: [String] = []
      for payment in [local, remote].compactMap({ $0 }) {
        paid += (payment["documentIds"]?.array ?? []).compactMap(\.string)
        if WebJS.truthy(payment["creditId"]), let credit = payment["creditId"]?.string { paid.append(credit) }
      }
      // One document at a time, as the web saves each.
      for documentId in DcJS.unique(paid) {
        try write(byName: byName) { ctx in DcDocuments.recalculateDocuments(ctx, [documentId]) }
      }
    }
    let ask: PmChequeAsk
    if let local {
      if table == "payments" {
        // A new cheque is numbered once it is confirmed.
        ask = .savePayment(remote != nil ? local : local.setting("number", ""))
      } else {
        ask = .saveSecurity(local)
      }
    } else {
      ask = table == "payments" ? .deletePayment(id) : .deleteSecurity(id)
    }
    let link = writeLink
    return try write(byName: byName) { ctx in
      try PmChequeApprovals.requestConfirmation(ctx, ask, reason: reason, byName: byName, link: link, tr: tr)
    }
  }

  /// `pendingRequestFor(subjectId)`: a request waits on the record.
  func pendingRequest(subjectId: String) -> Bool {
    mirror.records("approvals").contains {
      $0["subjectId"] == .string(subjectId) && $0["status"] == .string("pending")
    }
  }

  /// The signed-in person's link to the company, as the web's write
  /// functions read it from `db.syncState`.
  var writeLink: DcLink {
    let state = mirror.state
    return DcLink(userId: state.userId, role: state.role, approver: state.approver == true)
  }

  /// One write, as the app saves a user action: `body` reads the records
  /// here and writes its changes, which are applied and queued together.
  func write<T>(byName: String?, _ body: (WriteContext) throws -> T) throws -> T {
    let mirror = self.mirror
    let context = WriteContext(
      companyId: companyId, userId: userId, userName: byName, role: mirror.state.role, now: config.now(),
      records: { mirror.recordsById($0) })
    let result = try body(context)
    let changes = context.changes
    if !changes.isEmpty { try perform(group: changes) }
    return result
  }
}
