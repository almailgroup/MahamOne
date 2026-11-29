import Foundation

/// The port of the web's cheque requests (src/db/cheque-approvals.ts): what
/// a person who isn't an approver asks for when the company's rules keep a
/// cheque for approvers, and how an approver's device carries it out.
public enum PmChequeApprovals {
  /// `PAYMENT_EDIT_FIELDS`.
  public static let paymentFields = [
    "method", "direction", "clientId", "date", "amount", "currency", "exchangeRate", "accountId", "provider", "fee",
    "feeAccountId", "creditId", "reference", "notes", "allocations",
  ]
  /// `CHEQUE_EDIT_FIELDS`.
  public static let chequeFields = ["number", "bank", "date", "drawer", "drawerCivilId"]
  /// `SECURITY_EDIT_FIELDS`.
  public static let securityFields = [
    "direction", "clientId", "number", "bank", "date", "amount", "currency", "drawer", "drawerCivilId", "purpose",
    "notes",
  ]
  /// `CASHED_FIELDS`: what the payment a security cheque is cashed as takes from it.
  static let cashedFields = ["direction", "number", "bank", "date", "amount", "currency", "drawer", "drawerCivilId"]

  static func pick(_ record: JSONValue?, _ fields: [String]) -> JSONValue {
    let row = WebJS.spread(WebJS.present(record))
    var out: [String: JSONValue] = [:]
    for field in fields { if let value = row[field] { out[field] = value } }
    return .object(out)
  }

  /// `paymentParts(payment)`: its fields and its cheque's, as `before` keeps them.
  public static func paymentParts(_ payment: JSONValue) -> JSONValue {
    var parts = WebJS.spread(pick(payment, paymentFields))
    let cheque = WebJS.present(payment["cheque"])
    parts["cheque"] = cheque.map { WebJS.truthy($0) ? pick($0, chequeFields) : .null } ?? .null
    return .object(parts)
  }

  /// `securityParts(cheque)`.
  public static func securityParts(_ cheque: JSONValue) -> JSONValue { pick(cheque, securityFields) }

  /// `cashedChequeChanged(request, current)`: the security cheque changed,
  /// in what its payment takes from it, since cashing it was asked for.
  public static func cashedChequeChanged(_ request: JSONValue, _ current: JSONValue) -> Bool {
    guard request["kind"] == .string("security_cheque_cash"), let before = WebJS.present(request["before"]),
      WebJS.truthy(before)
    else { return false }
    return !Roles.sameData(pick(current, cashedFields), pick(before, cashedFields))
  }

  /// A request about to be written (`Asked`).
  struct Asked {
    var companyId: JSONValue
    var kind: String
    var subjectTbl: String
    var subjectId: String
    var subjectNumber: String
    var before: JSONValue
    var after: JSONValue
  }

  static func chequeNumberOf(_ payment: JSONValue) -> String {
    let number = WebJS.trim(payment["cheque"]?["number"]?.string ?? "")
    return number.isEmpty ? payment.dcText("number") : number
  }

  /// `asked(ask)`: checked as the save would be, and made a request.
  static func asked(_ ctx: WriteContext, _ ask: PmChequeAsk, tr: I18n.Translator) throws -> Asked {
    switch ask {
    case .savePayment(let record):
      let existing = ctx.get("payments", record.dcId)
      let valid = try PmPayments.validatePayment(ctx, record, tr: tr)
      if let existing, Roles.sameData(paymentParts(existing), paymentParts(valid)) {
        throw WriteFailure("Nothing has changed.")
      }
      let number = valid["cheque"]?["number"]?.string ?? ""
      return Asked(
        companyId: valid["companyId"] ?? .null, kind: existing != nil ? "cheque_edit" : "cheque_create",
        subjectTbl: "payments", subjectId: valid.dcId,
        subjectNumber: !number.isEmpty ? number : (existing.map(chequeNumberOf) ?? ""),
        before: existing.map(paymentParts) ?? .null,
        // Numbered when it is recorded, as confirmed.
        after: existing != nil ? valid : DcJS.merge(valid, [("number", "")]))
    case .saveSecurity(let record):
      let existing = ctx.get("securityCheques", record.dcId)
      let valid = try PmCheques.validateSecurity(ctx, record)
      if let existing, Roles.sameData(securityParts(existing), securityParts(valid)) {
        throw WriteFailure("Nothing has changed.")
      }
      return Asked(
        companyId: valid["companyId"] ?? .null, kind: existing != nil ? "cheque_edit" : "cheque_create",
        subjectTbl: "securityCheques", subjectId: valid.dcId, subjectNumber: valid.dcText("number"),
        before: existing.map(securityParts) ?? .null, after: valid)
    case .deletePayment(let id):
      guard let payment = ctx.get("payments", id) else { throw WriteFailure("Cheque not found.") }
      try PmPayments.checkDeletable(payment)
      return Asked(
        companyId: payment["companyId"] ?? .null, kind: "cheque_delete", subjectTbl: "payments",
        subjectId: payment.dcId, subjectNumber: chequeNumberOf(payment), before: paymentParts(payment),
        after: ["action": "delete"])
    case .deleteSecurity(let id):
      guard let cheque = ctx.get("securityCheques", id) else { throw WriteFailure("Cheque not found.") }
      if cheque["status"] != .string("held") {
        throw WriteFailure("Only a security cheque that is still held can be deleted.")
      }
      return Asked(
        companyId: cheque["companyId"] ?? .null, kind: "cheque_delete", subjectTbl: "securityCheques",
        subjectId: cheque.dcId, subjectNumber: cheque.dcText("number"), before: securityParts(cheque),
        after: ["action": "delete"])
    case .replace(let id, let given):
      guard let old = ctx.get("payments", id), let oldCheque = WebJS.present(old["cheque"]), WebJS.truthy(oldCheque),
        old["method"] == .string("cheque")
      else { throw WriteFailure("Cheque not found.") }
      try PmCheques.checkReplacement(old, given)
      let chequeIn = given["cheque"] ?? .object([:])
      let number = WebJS.trim(chequeIn.dcText("number"))
      if number.isEmpty { throw WriteFailure("Enter the cheque number.") }
      let direction = old["direction"] == .string("out") ? "out" : "in"
      if let taken = PmPayments.chequeNumberTaken(
        ctx, companyId: old.dcText("companyId"), id: ctx.newId(), direction: direction,
        clientId: old.dcText("clientId"), number: number, bank: chequeIn.dcText("bank"))
      {
        throw taken
      }
      let bank = WebJS.trim(chequeIn.dcText("bank"))
      let amount = DcJS.round(DcJS.dec(given["amount"]), Money.precision(old.dcText("currency")))
      let cheque = DcJS.merge(chequeIn, [("number", .string(number)), ("bank", .string(bank))])
      let input = DcJS.merge(given, [("amount", .number(amount)), ("cheque", cheque)])
      var after: [String: JSONValue] = [
        "action": "replace", "sourceId": .string(old.dcId), "input": input, "direction": .string(direction),
        "clientId": old["clientId"] ?? .null, "number": .string(number), "bank": .string(bank),
        "amount": .number(amount), "currency": old["currency"] ?? .null,
        "drawer": .string(WebJS.trim(cheque.dcText("drawer"))),
      ]
      if let date = input["date"] { after["date"] = date }
      if let chequeDate = cheque["date"] { after["chequeDate"] = chequeDate }
      return Asked(
        companyId: old["companyId"] ?? .null, kind: "cheque_replace", subjectTbl: "payments", subjectId: old.dcId,
        subjectNumber: oldCheque.dcText("number"), before: paymentParts(old), after: .object(after))
    case .cash(let id, let given):
      guard let cheque = ctx.get("securityCheques", id) else { throw WriteFailure("Cheque not found.") }
      if cheque["status"] != .string("held") {
        throw WriteFailure("Only a security cheque that is still held can be cashed.")
      }
      guard let clientId = given.dcNonEmpty("clientId") ?? cheque.dcNonEmpty("clientId") else {
        throw WriteFailure(cheque["direction"] == .string("out") ? "Choose the vendor." : "Choose the client.")
      }
      if let taken = PmPayments.chequeNumberTaken(
        ctx, companyId: cheque.dcText("companyId"), id: ctx.newId(), direction: cheque.dcText("direction"),
        clientId: clientId, number: cheque.dcText("number"), bank: cheque.dcText("bank"))
      {
        throw taken
      }
      var input: [String: JSONValue] = [
        "clientId": .string(clientId), "applyToOpen": .bool(WebJS.truthy(given["applyToOpen"])),
      ]
      if let date = given["date"] { input["date"] = date }
      var after: [String: JSONValue] = [
        "action": "cash", "sourceId": .string(cheque.dcId), "input": .object(input),
        "direction": cheque["direction"] ?? .null, "clientId": .string(clientId), "number": cheque["number"] ?? .null,
        "bank": cheque["bank"] ?? .null, "amount": cheque["amount"] ?? .null, "currency": cheque["currency"] ?? .null,
        "drawer": cheque["drawer"] ?? .null,
      ]
      if let date = given["date"] { after["date"] = date }
      if let chequeDate = cheque["date"] { after["chequeDate"] = chequeDate }
      return Asked(
        companyId: cheque["companyId"] ?? .null, kind: "security_cheque_cash", subjectTbl: "securityCheques",
        subjectId: cheque.dcId, subjectNumber: cheque.dcText("number"), before: securityParts(cheque),
        after: .object(after))
    }
  }

  /// `requestChequeConfirmation(ask, { reason, byName })`: a cheque sent for
  /// an approver's confirmation, checked as saving it would be; nothing is
  /// recorded as a payment until it is confirmed. One request waits on a
  /// cheque at a time. Returns the request.
  @discardableResult
  public static func requestConfirmation(
    _ ctx: WriteContext, _ ask: PmChequeAsk, reason: String = "", byName: String? = nil, link: DcLink?,
    tr: I18n.Translator = .english
  ) throws -> JSONValue {
    let parts = try asked(ctx, ask, tr: tr)
    if DcApprovals.pendingRequest(ctx, subjectId: parts.subjectId) != nil {
      throw WriteFailure("Cheque {number} is already waiting for confirmation.", ["number": parts.subjectNumber])
    }
    let now = JSONValue.string(ctx.stamp)
    var request: [String: JSONValue] = [
      "id": .string(ctx.newId()), "companyId": parts.companyId, "kind": .string(parts.kind),
      "subjectTbl": .string(parts.subjectTbl), "subjectId": .string(parts.subjectId),
      "subjectNumber": .string(parts.subjectNumber), "before": parts.before, "after": parts.after,
      "reason": .string(WebJS.trim(reason)), "status": "pending",
      // The cloud stamps both with its own.
      "requestedBy": .string(link?.userId ?? ""), "requestedAt": now, "decidedBy": .null, "decidedAt": .null,
      "decisionNote": "", "createdAt": now, "updatedAt": now,
    ]
    let name = WebJS.trim(byName ?? "")
    if !name.isEmpty { request["requestedByName"] = .string(WebJS.prefix(name, 200)) }
    let stored = JSONValue.object(request)
    ctx.put("approvals", stored)
    PmApprovals.logRequest(ctx, stored, "asked")
    return stored
  }

  // MARK: Confirming

  /// `mergePaymentEdit(current, before, proposal)`: only what the request
  /// changed, carried onto the payment as it is now.
  public static func mergePaymentEdit(_ current: JSONValue, _ before: JSONValue, _ proposal: JSONValue) -> JSONValue {
    let asked = paymentParts(proposal)
    var merged = WebJS.spread(current)
    for field in paymentFields {
      if Roles.sameData(before[field], asked[field]) { continue }
      if let value = proposal[field] { merged[field] = value } else { merged.removeValue(forKey: field) }
    }
    if !Roles.sameData(before["cheque"], asked["cheque"]) {
      if let proposed = WebJS.present(proposal["cheque"]), WebJS.truthy(proposed) {
        var cheque = WebJS.spread(WebJS.present(current["cheque"]).flatMap { WebJS.truthy($0) ? $0 : nil } ?? proposed)
        for field in chequeFields {
          if let value = proposed[field] { cheque[field] = value } else { cheque.removeValue(forKey: field) }
        }
        merged["cheque"] = .object(cheque)
      } else {
        merged["cheque"] = .null
      }
    }
    return .object(merged)
  }

  /// `assertStillOpen(companyId, allocations, current)`: the documents a
  /// cheque pays are still open for what it pays.
  static func assertStillOpen(_ ctx: WriteContext, companyId: String, _ allocations: [JSONValue], current: JSONValue?)
    throws
  {
    let company = ctx.get("companies", companyId)
    for allocation in allocations {
      let id = allocation.dcText("documentId")
      guard let doc = ctx.get("documents", id) else {
        throw WriteFailure("A document this cheque pays is no longer here. Reject the request and record it again.")
      }
      let precision = Money.precision(doc.dcText("currency"))
      let held = current?.dcList("allocations").first { $0["documentId"] == .string(id) }?["amount"]
      let balance = max(0, doc["totals"]?["balance"]?.double ?? 0)
      let open = DcJS.round(Money.dec(balance) + DcJS.dec(held ?? .number(0)), precision)
      if Money.toMinor(DcJS.dec(allocation["amount"]), precision) > Money.toMinor(open, precision) {
        let locale = company?.dcNonEmpty("locale") ?? "en"
        let display: Format.CurrencyDisplay = company?["currencyDisplay"]?.string == "code" ? .code : .local
        let amount = Format.money(open, currency: doc.dcText("currency"), locale: FormatLocale(locale), display: display)
        throw WriteFailure(
          "{number} has been paid meanwhile: only {amount} is left to pay. Reject this request, and record the cheque again if it is still needed.",
          ["number": doc.dcText("number"), "amount": amount])
      }
    }
  }

  static func cannot() -> WriteFailure { WriteFailure("This version of the app can’t carry out this request.") }

  /// `madeBy(request)`: the id of the payment a replacement or cashing makes,
  /// the same on every approver's device.
  public static func madeBy(_ request: JSONValue) -> String {
    stableId("approval-payment:\(request.dcText("id"))")
  }

  /// `applyChequeRequest(request)`: a confirmed cheque request carried out
  /// on this (the approver's) device. Returns what it made (the payment or
  /// the security cheque), or nil for a deletion.
  public static func applyChequeRequest(
    _ ctx: WriteContext, _ request: JSONValue, link: DcLink?, tr: I18n.Translator = .english
  ) throws -> String? {
    let after = WebJS.present(request["after"]) ?? .object([:])
    let before = WebJS.present(request["before"]) ?? .object([:])
    let subjectId = request.dcText("subjectId")
    let companyId = request["companyId"] ?? .null
    let kind = request.dcText("kind")
    let source = after["sourceId"]?.string
    let made = PmMadeFor(paymentId: madeBy(request), approvalId: request.dcText("id"))
    switch request.dcText("subjectTbl") {
    case "payments":
      switch kind {
      case "cheque_create":
        // Recorded already (carried out on another device of an approver).
        if ctx.get("payments", subjectId) != nil { return subjectId }
        guard let proposal = PmConfirm.proposedPayment(request) else { throw cannot() }
        try assertStillOpen(ctx, companyId: companyId.string ?? "", proposal.dcList("allocations"), current: nil)
        let input = DcJS.merge(
          proposal,
          [
            ("id", .string(subjectId)), ("companyId", companyId), ("number", ""),
            ("approvalId", request["id"] ?? .null),
          ])
        return try PmPayments.savePayment(ctx, input, link: link, tr: tr).dcId
      case "cheque_edit":
        guard let current = ctx.get("payments", subjectId) else {
          throw WriteFailure("The payment of this request no longer exists.")
        }
        guard let proposal = PmConfirm.proposedPayment(request) else { throw cannot() }
        let merged = mergePaymentEdit(current, before, proposal)
        try assertStillOpen(ctx, companyId: companyId.string ?? "", merged.dcList("allocations"), current: current)
        let input = DcJS.merge(merged, [("approvalId", request["id"] ?? .null)])
        return try PmPayments.savePayment(ctx, input, link: link, tr: tr).dcId
      case "cheque_delete":
        if ctx.get("payments", subjectId) != nil { try PmPayments.deletePayment(ctx, id: subjectId, link: link) }
        return nil
      case "cheque_replace":
        guard let input = WebJS.present(after["input"]), let source else { throw cannot() }
        // Made already (carried out on another device of an approver).
        if ctx.get("payments", made.paymentId ?? "") != nil { return made.paymentId }
        return try PmCheques.replace(ctx, paymentId: source, input: input, made: made, link: link, tr: tr).dcId
      default:
        throw cannot()
      }
    case "securityCheques":
      switch kind {
      case "cheque_create":
        if ctx.get("securityCheques", subjectId) != nil { return subjectId }
        let input = DcJS.merge(after, [("id", .string(subjectId)), ("companyId", companyId)])
        return try PmCheques.saveSecurity(ctx, input, link: link).dcId
      case "cheque_edit":
        guard let current = ctx.get("securityCheques", subjectId) else {
          throw WriteFailure("The cheque of this request no longer exists.")
        }
        var merged = WebJS.spread(current)
        for field in securityFields {
          if Roles.sameData(before[field], after[field]) { continue }
          if let value = after[field] { merged[field] = value } else { merged.removeValue(forKey: field) }
        }
        return try PmCheques.saveSecurity(ctx, .object(merged), link: link).dcId
      case "cheque_delete":
        try PmCheques.deleteSecurity(ctx, id: subjectId, link: link)
        return nil
      case "security_cheque_cash":
        guard let input = WebJS.present(after["input"]), let source else { throw cannot() }
        if ctx.get("payments", made.paymentId ?? "") != nil { return made.paymentId }
        if let current = ctx.get("securityCheques", source), cashedChequeChanged(request, current) {
          throw WriteFailure(
            "Security cheque {number} has changed since cashing it was asked for. Reject this request, and ask again if it is still needed.",
            ["number": current.dcText("number")])
        }
        return try PmCheques.cashSecurity(ctx, id: source, input: input, made: made, link: link, tr: tr).dcId
      default:
        throw cannot()
      }
    default:
      throw cannot()
    }
  }
}
