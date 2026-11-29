import Foundation

/// What a person asked for that waits for an approver's confirmation
/// (`ChequeAsk` of src/db/cheque-rules.ts).
public enum PmChequeAsk: Sendable, Equatable {
  /// A new cheque payment, or a change of one: the payment as it would be stored.
  case savePayment(JSONValue)
  /// A new security cheque, or a change of one.
  case saveSecurity(JSONValue)
  case deletePayment(String)
  case deleteSecurity(String)
  /// The cheque that replaces a returned (or unpresented) one (`ReplacementInput`).
  case replace(id: String, input: JSONValue)
  /// Cashing a security cheque (`CashInput`).
  case cash(id: String, input: JSONValue)
}

/// A cheque change that waits for an approver
/// (`ChequeConfirmationRequiredError`): send `ask` with
/// `PmChequeApprovals.requestConfirmation` instead.
public struct PmChequeConfirmationRequired: Error, Sendable, CustomStringConvertible {
  public let ask: PmChequeAsk
  public let failure = WriteFailure("This cheque needs confirmation. Send it for confirmation instead.")

  public init(ask: PmChequeAsk) { self.ask = ask }

  public var description: String { failure.description }
}

/// A cheque a waiting request would record (`WaitingCheque`).
public struct PmWaitingCheque: Sendable, Equatable {
  public var requestId: String
  /// The payment or security cheque the request is about.
  public var subjectId: String
  public var direction: String
  public var clientId: String
  public var number: String
  public var bank: String
}

/// Cheque confirmation (src/db/cheque-rules.ts): under the owner's rules a
/// cheque recorded by anyone but an approver is a request, not a payment.
public enum PmConfirm {
  /// `chequeWaits(company, link, table, before, after)`: whether storing
  /// `after` over `before` (nil: new, or deleted) waits for an approver, for
  /// this person. `link` nil: a company kept on a device only, or a write
  /// inside another one (the web reads no rules then).
  public static func waits(
    _ company: JSONValue?, _ link: DcLink?, _ table: String, _ before: JSONValue?, _ after: JSONValue?
  ) -> Bool {
    if DcApprovals.approverOf(link) { return false }
    return Roles.chequeChangeNeedsApprover(DcApprovals.rulesInEffect(company, link), table, before, after)
  }

  /// `assertChequeConfirmed(ctx, table, before, after, ask)`.
  static func assertConfirmed(
    _ company: JSONValue?, _ link: DcLink?, _ table: String, _ before: JSONValue?, _ after: JSONValue?,
    _ ask: () -> PmChequeAsk
  ) throws {
    guard link != nil, waits(company, link, table, before, after) else { return }
    throw PmChequeConfirmationRequired(ask: ask())
  }

  /// `isChequeRequest`: about a payment or a security cheque.
  public static func isChequeRequest(_ request: JSONValue) -> Bool {
    let table = request.dcText("subjectTbl")
    return table == "payments" || table == "securityCheques"
  }

  static func text(_ value: JSONValue?) -> String {
    guard case .string(let s)? = value else { return "" }
    return WebJS.trim(s)
  }

  /// `proposedPayment(request)`: the payment a request about a payment proposes, if any.
  public static func proposedPayment(_ request: JSONValue) -> JSONValue? {
    guard request["subjectTbl"] == .string("payments") else { return nil }
    let kind = request.dcText("kind")
    guard kind == "cheque_create" || kind == "cheque_edit" else { return nil }
    guard let after = request["after"], case .object = after, case .string? = after["id"] else { return nil }
    return after
  }

  /// `waitingCheque(request)`: the cheque a waiting request would record as a payment.
  public static func waitingCheque(_ request: JSONValue) -> PmWaitingCheque? {
    let after = WebJS.present(request["after"]) ?? .object([:])
    let id = request.dcText("id")
    let subject = request.dcText("subjectId")
    if let proposal = proposedPayment(request), proposal["method"] == .string("cheque"),
      let cheque = WebJS.present(proposal["cheque"]), WebJS.truthy(cheque)
    {
      return PmWaitingCheque(
        requestId: id, subjectId: subject, direction: proposal["direction"] == .string("out") ? "out" : "in",
        clientId: proposal.dcText("clientId"), number: text(cheque["number"]), bank: text(cheque["bank"]))
    }
    let kind = request.dcText("kind")
    if kind == "cheque_replace" || kind == "security_cheque_cash" {
      let number = text(after["number"])
      if number.isEmpty { return nil }
      return PmWaitingCheque(
        requestId: id, subjectId: subject, direction: after["direction"] == .string("out") ? "out" : "in",
        clientId: text(after["clientId"]), number: number, bank: text(after["bank"]))
    }
    return nil
  }

  /// `waitingCheques(companyId)`: what the company's waiting requests would record.
  public static func waitingCheques(_ ctx: WriteContext, companyId: String) -> [PmWaitingCheque] {
    ctx.all("approvals") { $0["companyId"] == .string(companyId) && $0["status"] == .string("pending") }
      .filter(isChequeRequest)
      .compactMap(waitingCheque)
  }
}
