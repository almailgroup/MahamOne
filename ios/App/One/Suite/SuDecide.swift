import MahamKit
import SwiftUI

// Deciding approval requests on the iPhone, as the web decides them
// (src/features/approvals/decide.ts and the request cards): an approver
// approves or rejects, whoever asked takes it back, and an approved request
// is carried out once the cloud has the decision, only while the cloud
// still has it as approved. The saves are the parity-tested ports in
// MahamKit (PmApprovals).

/// What became of an approval: carried out, or waiting for this iPhone to reach the cloud.
enum SuCarried {
  case done, waiting
}

@MainActor
enum SuDecide {
  /// `approve(id, manager)`.
  static func approve(_ model: AppModel, _ id: String, note: String = "") async throws -> SuCarried {
    let one = model.one
    let link = one.writeLink
    let pwLink = one.pwLink
    let payroll = PwApprovals.on(one.company, pwLink)
    let now = try await one.write { ctx in
      try PmApprovals.decideApproval(
        ctx, id: id, decision: "approved", note: note, link: link, payrollApprovalOn: payroll, pwLink: pwLink)
    }
    if now {
      try await apply(model, id)
      return .done
    }
    return try await carryOut(model, id)
  }

  /// `carryOut(id, manager)`: an approved request carried out (again), once
  /// the cloud has the decision and still has it as approved.
  static func carryOut(_ model: AppModel, _ id: String) async throws -> SuCarried {
    let one = model.one
    guard one.record(.approvals, id) != nil else { throw WriteFailure("This request has already been decided.") }
    // A sync already running may have started before the decision was saved.
    for _ in 0..<3 where one.decisionUnsent(id).unsent { await one.syncNow() }
    let status = one.record(.approvals, id)?.str("status")
    if status == "applied" { return .done }
    guard status == "approved" else { throw WriteFailure("This request was decided on another device meanwhile.") }
    let state = one.decisionUnsent(id)
    if state.unsent {
      if state.refused { throw WriteFailure("The cloud did not take this decision. See Settings → Cloud and sync.") }
      // Carried out after the sync that sends it (`settleWaiting`), as the
      // web notes every decision this device sends (`noteDecision`).
      Waiting.add(model, id)
      return .waiting
    }
    // What the cloud keeps decides, not this iPhone's copy.
    let kept: String?
    do {
      kept = try await one.cloudRecord("approvals", id).map { $0["status"]?.string ?? "pending" }
    } catch {
      throw WriteFailure(
        "This device can’t reach the cloud, which keeps the last word on this request. Carry it out again once it is online."
      )
    }
    if kept != "approved" {
      await one.syncNow()
      if kept == "applied" { return .done }
      throw WriteFailure("This request was decided on another device meanwhile.")
    }
    try await apply(model, id)
    return .done
  }

  /// `applyApproval(id)`, with a number from the cloud when carrying it out issues a document.
  private static func apply(_ model: AppModel, _ id: String) async throws {
    let one = model.one
    let link = one.writeLink
    let pwLink = one.pwLink
    let tr = PmUI.words
    let request = one.peek { ctx in PmApprovals.counterRequest(ctx, id: id) } ?? nil
    let reserved = await one.reserveNumber(request)
    try await one.write { ctx in
      try PmApprovals.applyApproval(ctx, id: id, link: link, reserved: reserved, tr: tr, pwLink: pwLink)
    }
  }

  /// `decideApproval(id, 'rejected', note)`.
  static func reject(_ model: AppModel, _ id: String, note: String) async throws {
    let one = model.one
    let link = one.writeLink
    let payroll = PwApprovals.on(one.company, one.pwLink)
    try await one.write { ctx in
      try PmApprovals.decideApproval(
        ctx, id: id, decision: "rejected", note: note, link: link, payrollApprovalOn: payroll)
    }
  }

  /// `cancelApproval(id)`: taken back while it waits.
  static func takeBack(_ model: AppModel, _ id: String) async throws {
    let link = model.one.writeLink
    try await model.one.write { ctx in PmApprovals.cancelApproval(ctx, id: id, link: link) }
  }

  /// `decideAndSend(id, decision, manager, note)`: a pay run's decision, which
  /// carries nothing out here, sent to the cloud now.
  static func decideAndSend(_ model: AppModel, _ id: String, decision: String, note: String) async throws
    -> SuCarried
  {
    if decision == "approved" {
      let one = model.one
      let link = one.writeLink
      let payroll = PwApprovals.on(one.company, one.pwLink)
      try await one.write { ctx in
        try PmApprovals.decideApproval(
          ctx, id: id, decision: "approved", note: note, link: link, payrollApprovalOn: payroll)
      }
    } else {
      try await reject(model, id, note: note)
    }
    return try await send(model, id)
  }

  /// The decision sent to the cloud now (up to three syncs).
  private static func send(_ model: AppModel, _ id: String) async throws -> SuCarried {
    let one = model.one
    for _ in 0..<3 where one.decisionUnsent(id).unsent { await one.syncNow() }
    let state = one.decisionUnsent(id)
    guard state.unsent else { return .done }
    if state.refused { throw WriteFailure("The cloud did not take this decision. See Settings → Cloud and sync.") }
    return .waiting
  }

  /// What the web's sync does once the cloud has a decision this iPhone sent
  /// that carries nothing out (`settleDecisions`): a new cheque turned down
  /// or taken back leaves its scans when the cloud has no payment for it.
  static func settle(_ model: AppModel, _ id: String) async {
    let companyId = model.one.companyId
    let sent = try? await send(model, id)
    // Another company opened meanwhile: what was said was about its copy.
    guard model.one.companyId == companyId else { return }
    if sent == .waiting {
      // Not sent yet (offline): tidied after the sync that sends it (`settleWaiting`),
      // as the web notes every decision this device sends.
      Waiting.add(model, id)
      return
    }
    guard sent == .done else { return }
    await tidy(model, id)
  }

  /// The decisions this iPhone made that hadn't reached the cloud when they
  /// were made, settled once a sync has sent them (`settleDecisions`): an
  /// approval carried out, only while the cloud still has it as approved (a
  /// request taken back or decided on another device first stays as the
  /// cloud keeps it); a new cheque turned down or taken back tidied. Run
  /// after every sync of the company open.
  static func settleWaiting(_ model: AppModel) async {
    // Only once the company's copy is open: before that every decision
    // would read as sent.
    guard model.one.link != nil else { return }
    for id in Waiting.ids(model) where !model.one.decisionUnsent(id).unsent {
      Waiting.remove(model, id)
      if model.one.record(.approvals, id)?.str("status") == "approved" {
        // `carryOutDecided`: what fails stays approved, with Carry it out again on the request.
        _ = try? await carryOut(model, id)
      } else {
        await tidy(model, id)
      }
    }
  }

  /// A new cheque turned down or taken back leaves its scans when the cloud
  /// has no payment for it.
  private static func tidy(_ model: AppModel, _ id: String) async {
    guard let request = model.one.record(.approvals, id),
      request.str("subjectTbl") == "payments", request.str("kind") == "cheque_create",
      let companyId = model.one.companyId
    else { return }
    let subject = request.str("subjectId")
    // `(await ctx.api.getRecord(companyId, tbl, id)) !== null`: whether the
    // cloud has a payment for it, once it could be asked.
    let inCloud: Bool
    do {
      let kept: JSONValue? = try await model.one.cloudRecord("payments", subject)
      // Asked, and it has none. (Not `kept != nil`: a JSONValue can be written as nil too.)
      if case .some = kept { inCloud = true } else { inCloud = false }
    } catch {
      // Can't tell: the files stay.
      inCloud = true
    }
    let link = model.one.writeLink
    _ = try? await model.one.write { ctx in
      PmApprovals.carryOutDecided(ctx, companyId: companyId, ids: [id], link: link, inCloud: { _ in inCloud })
    }
  }
}

/// The decisions waiting to be tidied, by account and company, kept on this
/// iPhone between launches (only ids, nothing of what they are about).
@MainActor
private enum Waiting {
  private static func key(_ model: AppModel) -> String? {
    guard let userId = model.one.userId, let companyId = model.one.companyId else { return nil }
    return "maham.decisions.unsettled.\(userId).\(companyId)"
  }

  static func ids(_ model: AppModel) -> [String] {
    guard let key = key(model) else { return [] }
    return UserDefaults.standard.stringArray(forKey: key) ?? []
  }

  static func add(_ model: AppModel, _ id: String) {
    guard let key = key(model) else { return }
    var ids = UserDefaults.standard.stringArray(forKey: key) ?? []
    guard !ids.contains(id) else { return }
    ids.append(id)
    UserDefaults.standard.set(ids, forKey: key)
  }

  static func remove(_ model: AppModel, _ id: String) {
    guard let key = key(model) else { return }
    let ids = (UserDefaults.standard.stringArray(forKey: key) ?? []).filter { $0 != id }
    if ids.isEmpty { UserDefaults.standard.removeObject(forKey: key) } else { UserDefaults.standard.set(ids, forKey: key) }
  }
}

/// What a request is about, for the words of its buttons and messages.
enum SuRequestKind {
  case document, cheque, issue, payroll, letter

  init(_ request: JSONValue) {
    if Roles.isPayrollApproval(request) {
      self = .payroll
    } else if Roles.isLetterApproval(request) {
      self = .letter
    } else if request.str("kind") == "stock_issue" {
      self = .issue
    } else if PmConfirm.isChequeRequest(request) {
      self = .cheque
    } else {
      self = .document
    }
  }
}

/// The note asked for when deciding.
private struct SuDeciding: Identifiable {
  let id = UUID()
  let decision: String
  let title: String
  let description: String
  let confirmLabel: String
  let danger: Bool
}

/// What the person may do with a request: decide it, take it back, or carry it out again.
struct SuRequestActions: View {
  let request: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var busy: String?
  @State private var deciding: SuDeciding?
  @State private var note = ""

  var body: some View {
    let role = SuRole(model)
    let approver = role.approver && !role.readOnly
    let status = request.str("status")
    let pending = status == "pending"
    let approved = status == "approved"
    let mine = !role.userId.isEmpty && request.str("requestedBy") == role.userId
    let kind = SuRequestKind(request)
    VStack(alignment: .leading, spacing: 8) {
      if kind == .issue && approver && (pending || approved) {
        issueNotes(pending: pending)
      }
      if approved && kind != .payroll && kind != .letter && model.one.decisionUnsent(request.rid).unsent {
        Text(waitingText(kind))
          .font(.web(12))
          .foregroundStyle(palette[.amber(700)])
      }
      if kind == .payroll {
        payrollButtons(approver: approver, pending: pending, mine: mine, owner: role.role == .owner)
      } else if kind == .letter {
        letterButtons(approver: approver, pending: pending, mine: mine)
      } else {
        FlowLayout(spacing: 8, lineSpacing: 8) {
          if pending && approver {
            WebButton(confirmLabel(kind), icon: .check, size: .sm, loading: busy == "approve") {
              run("approve", done: doneText(kind)) { try await SuDecide.approve(model, request.rid) }
            }
            .disabled(busy != nil || !canApprove(kind))
            WebButton(t("Reject"), icon: .x, variant: .outline, size: .sm) { askReject(kind) }
              .disabled(busy != nil)
          }
          if pending && mine && !approver {
            takeBackButton
          }
          if approved && approver && PmApprovals.canCarryOut(request) {
            WebButton(t("Carry it out again"), icon: .rotateCcw, variant: .outline, size: .sm, loading: busy == "apply") {
              run("apply", done: doneText(kind)) { try await SuDecide.carryOut(model, request.rid) }
            }
            .disabled(busy != nil || !canApprove(kind))
            WebButton(t("Reject"), icon: .x, variant: .outline, size: .sm) { askReject(kind) }
              .disabled(busy != nil)
          }
        }
      }
    }
    .webDialog(isPresented: decidingShown, title: deciding?.title ?? "", description: deciding?.description) {
      Field(t("Note for whoever asked"), optional: true) {
        DcTextArea(text: $note, lines: 3)
      }
    } footer: {
      WebButton(t("Cancel"), variant: .outline) { deciding = nil }
      WebButton(
        deciding?.confirmLabel ?? t("Reject"), variant: deciding?.danger == true ? .danger : .primary,
        loading: busy == "decide"
      ) { confirmDecision() }
    }
  }

  // MARK: Kinds

  private func confirmLabel(_ kind: SuRequestKind) -> String {
    kind == .cheque || kind == .issue ? t("Confirm") : t("Approve")
  }

  private func doneText(_ kind: SuRequestKind) -> String {
    switch kind {
    case .cheque: t("Cheque confirmed and recorded")
    case .issue: t("Confirmed: the items are issued")
    default: t("Approved and done")
    }
  }

  private func waitingText(_ kind: SuRequestKind) -> String {
    switch kind {
    case .document: t("Approved. It is carried out once this device has synced.")
    case .payroll, .letter: t("Decided. It reaches the cloud once this device syncs.")
    default: t("Confirmed. It is recorded once this device has synced.")
    }
  }

  /// The web's cards keep Approve off when it would approve what isn't asked.
  private func canApprove(_ kind: SuRequestKind) -> Bool {
    let one = model.one
    switch kind {
    case .document:
      return one.record(.documents, request.str("subjectId")) != nil
    case .cheque:
      guard request.str("kind") == "security_cheque_cash" else { return true }
      guard let cheque = one.record(.securityCheques, request.str("subjectId")) else { return true }
      return !PmChequeApprovals.cashedChequeChanged(request, cheque)
    case .issue:
      return issueProblem == nil
    case .payroll, .letter:
      return true
    }
  }

  /// `issueRequestProblem(request)`: what keeps items to issue from being
  /// confirmed (an item that isn't a stock item, a quantity that isn't
  /// positive…), or nil.
  private var issueProblem: WriteFailure? {
    let request = self.request
    return model.one.peek { ctx in IwStockIssues.issueRequestProblem(ctx, request) } ?? nil
  }

  /// As the web's issue card says them: why Confirm is off, or else what
  /// the warehouse no longer holds of what is asked (`issueShortfall`): the
  /// approver may still confirm it, and the stock goes below zero.
  @ViewBuilder
  private func issueNotes(pending: Bool) -> some View {
    let request = self.request
    if let problem = issueProblem {
      Text(t(problem.message, problem.vars))
        .font(.web(14))
        .foregroundStyle(palette[.red(700)])
    } else if pending, let shortfall = model.one.peek({ ctx in IwStockIssues.issueShortfall(ctx, request) }) ?? nil {
      Text(
        verbatim:
          "\(t(shortfall.message, shortfall.vars)) \(t("Confirming it takes the stock below zero; send more stock to the warehouse first."))"
      )
      .font(.web(14))
      .foregroundStyle(palette[.amber(700)])
    }
  }

  private func askReject(_ kind: SuRequestKind) {
    let (title, description): (String, String) =
      switch kind {
      case .cheque: (t("Reject this cheque?"), t("Nothing is recorded. Whoever asked sees why."))
      case .issue: (t("Reject these items?"), t("Nothing leaves the warehouse. Whoever asked sees why."))
      default: (t("Reject this request?"), t("The document stays as it is. Whoever asked sees why."))
      }
    note = ""
    deciding = SuDeciding(
      decision: "rejected", title: title, description: description, confirmLabel: t("Reject"), danger: true)
  }

  // MARK: Pay runs and letters

  @ViewBuilder
  private func payrollButtons(approver: Bool, pending: Bool, mine: Bool, owner: Bool) -> some View {
    if pending {
      // A pay run not on this iPhone yet counts as current, as on the web:
      // giving approval then says to let it sync first.
      let current = model.one.record(.payRuns, request.str("subjectId")).map { PwApprovals.askedForRun(request, $0) } ?? true
      // A member allowed to approve never approves what they sent; the owner may.
      let mayApprove = approver && (!mine || owner) && current
      let month = PePayroll.formatPeriod(request.str("subjectNumber"), model.one.format)
      FlowLayout(spacing: 8, lineSpacing: 8) {
        if mayApprove {
          WebButton(t("Give approval"), icon: .check, size: .sm) {
            note = ""
            deciding = SuDeciding(
              decision: "approved", title: t("Give approval to the payroll for {month}?", ["month": month]),
              description: t(
                "It can then be approved (posted to the books) and paid as it stands. Any change to it asks for a new approval."
              ), confirmLabel: t("Give approval"), danger: false)
          }
          .disabled(busy != nil)
        }
        if approver {
          WebButton(t("Reject"), icon: .x, variant: .outline, size: .sm) {
            note = ""
            deciding = SuDeciding(
              decision: "rejected", title: t("Don’t approve the payroll for {month}?", ["month": month]),
              description: t("The pay run stays a draft. Whoever sent it sees why."), confirmLabel: t("Reject"),
              danger: true)
          }
          .disabled(busy != nil)
        }
        if mine { takeBackButton }
      }
      if approver && mine && !owner {
        Text(t("You sent it, so the owner or another member allowed to approve decides it."))
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
      }
    }
  }

  /// A letter's request (`LetterRequestActions`): approving it issues the
  /// letter here, as it was sent.
  @ViewBuilder
  private func letterButtons(approver: Bool, pending: Bool, mine: Bool) -> some View {
    let approved = request.str("status") == "approved"
    if pending || (approved && approver) {
      let canIssue = PwLetters.canIssue(model.one.pwLink)
      if approver && !canIssue {
        Text(
          t(
            "Your access to Maham People doesn’t let you issue letters, so you can’t approve this request. The owner or another approver can."
          )
        )
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
      }
      FlowLayout(spacing: 8, lineSpacing: 8) {
        if approver && canIssue && pending {
          WebButton(t("Approve and issue"), icon: .check, size: .sm) {
            note = ""
            deciding = SuDeciding(
              decision: "approved", title: t("Approve and issue this letter?"),
              description: t(
                "It is issued on this device as it was sent: it gets the next letter number, and its text is frozen."),
              confirmLabel: t("Approve and issue"), danger: false)
          }
          .disabled(busy != nil)
        }
        if approver && canIssue && approved {
          WebButton(t("Carry it out again"), icon: .rotateCcw, variant: .outline, size: .sm, loading: busy == "apply") {
            run("apply", done: t("Letter issued")) { try await SuDecide.carryOut(model, request.rid) }
          }
          .disabled(busy != nil)
        }
        if approver {
          WebButton(t("Reject"), icon: .x, variant: .outline, size: .sm) {
            note = ""
            deciding = SuDeciding(
              decision: "rejected", title: t("Don’t issue this letter?"),
              description: t("The letter stays a draft. Whoever asked sees why."), confirmLabel: t("Reject"),
              danger: true)
          }
          .disabled(busy != nil)
        }
        if mine && pending { takeBackButton }
      }
    }
  }

  private var takeBackButton: some View {
    WebButton(t("Take back"), icon: .undo2, variant: .outline, size: .sm, loading: busy == "cancel") {
      let id = request.rid
      run("cancel", done: t("Request taken back")) {
        try await SuDecide.takeBack(model, id)
        Task { await SuDecide.settle(model, id) }
        return .done
      }
    }
    .disabled(busy != nil)
  }

  // MARK: Running

  private var decidingShown: Binding<Bool> {
    Binding(get: { deciding != nil }, set: { if !$0 { deciding = nil } })
  }

  private func confirmDecision() {
    guard let deciding else { return }
    let id = request.rid
    let note = self.note
    let kind = SuRequestKind(request)
    if kind == .payroll {
      let decision = deciding.decision
      run("decide", done: decision == "approved" ? t("Approval given") : t("Rejected"), close: true) {
        try await SuDecide.decideAndSend(model, id, decision: decision, note: note)
      }
    } else if kind == .letter && deciding.decision == "approved" {
      run("decide", done: t("Approved, and the letter is issued"), close: true) {
        try await SuDecide.approve(model, id, note: note)
      }
    } else {
      run("decide", done: t("Rejected"), close: true) {
        try await SuDecide.reject(model, id, note: note)
        Task { await SuDecide.settle(model, id) }
        return .done
      }
    }
  }

  private func run(_ key: String, done: String, close: Bool = false, _ work: @escaping () async throws -> SuCarried) {
    let kind = SuRequestKind(request)
    busy = key
    Task {
      defer { busy = nil }
      do {
        let outcome = try await work()
        if close { deciding = nil }
        model.toast = Toast(kind: .success, message: outcome == .waiting ? waitingText(kind) : done)
      } catch {
        DcWrite.fail(model, error)
      }
    }
  }
}
