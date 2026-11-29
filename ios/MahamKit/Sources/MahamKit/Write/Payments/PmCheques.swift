import Foundation

/// What carrying out a confirmed request gives the payment it makes (`MadeFor`).
public struct PmMadeFor: Sendable, Equatable {
  /// The payment's id, the same on every approver's device.
  public var paymentId: String?
  /// The request it was confirmed by.
  public var approvalId: String?

  public init(paymentId: String? = nil, approvalId: String? = nil) {
    self.paymentId = paymentId
    self.approvalId = approvalId
  }

  var fields: DcPatch {
    var patch: DcPatch = []
    if let paymentId, !paymentId.isEmpty { patch.append(("id", .string(paymentId))) }
    if let approvalId, !approvalId.isEmpty { patch.append(("approvalId", .string(approvalId))) }
    return patch
  }
}

/// The port of the web's cheque writes (src/db/cheques.ts): the life of a
/// cheque after it is recorded with a payment (deposited, cleared,
/// returned, cancelled, replaced) and the security cheques register.
public enum PmCheques {
  /// `RETURN_REASONS`: common reasons banks give (English; show them with `t`).
  public static let returnReasons = [
    "Insufficient funds", "Signature differs", "Account closed", "Payment stopped by the drawer",
    "Post-dated or out of date", "Amount in words and figures differ",
  ]

  // MARK: Reading

  /// `load(paymentId)`: the cheque payment and its company.
  static func load(_ ctx: WriteContext, _ paymentId: String) throws -> (payment: JSONValue, company: JSONValue) {
    guard let payment = ctx.get("payments", paymentId), let cheque = WebJS.present(payment["cheque"]),
      WebJS.truthy(cheque), payment["method"] == .string("cheque")
    else { throw WriteFailure("Cheque not found.") }
    guard let company = ctx.get("companies", payment.dcText("companyId")) else {
      throw WriteFailure("Company not found.")
    }
    return (payment, company)
  }

  static func isOut(_ payment: JSONValue) -> Bool { payment["direction"] == .string("out") }

  static func cheque(_ payment: JSONValue) -> JSONValue { payment["cheque"] ?? .object([:]) }

  static func status(_ payment: JSONValue) -> String { cheque(payment).dcText("status") }

  /// `companyAmount(payment, company)`: the cheque's value in the company currency.
  static func companyAmount(_ payment: JSONValue, _ company: JSONValue) -> Double {
    let p = Money.precision(company.dcText("currency"))
    return Money.toNumber(Money.fromMinor(PmChequeRules.paymentMinor(payment, company.dcText("currency"), p), p))
  }

  /// `bankAccount(company, id, out)`: the chosen bank account, or the company's bank.
  static func bankAccount(_ ctx: WriteContext, _ company: JSONValue, _ id: String?, out: Bool) throws -> JSONValue {
    let companyId = company.dcId
    let accounts = ctx.all("accounts") { $0["companyId"] == .string(companyId) }
    let chosen = id.flatMap { wanted in wanted.isEmpty ? nil : accounts.first { $0.dcId == wanted } }
    let bank = DcBooks.roleMap(accounts)["bank"]
    let account = chosen ?? accounts.first { $0.dcId == bank }
    guard let account, account["type"] == .string("asset_cash") else {
      throw WriteFailure(
        out ? "Choose the bank account the cheque was paid from." : "Choose the bank account the cheque cleared into.")
    }
    return account
  }

  /// `chequesAccount(company, payment)`: the post-dated cheques account the payment posted to.
  static func chequesAccount(_ ctx: WriteContext, _ company: JSONValue, _ payment: JSONValue) -> String {
    if let id = payment.dcNonEmpty("accountId"), let account = ctx.get("accounts", id),
      account["companyId"] == company["id"]
    {
      return account.dcId
    }
    return PmPayments.ensureAccount(ctx, company, isOut(payment) ? "chequesIssued" : "chequesReceived").dcId
  }

  /// `updateCheque(payment, patch, cheque)`.
  @discardableResult
  static func updateCheque(_ ctx: WriteContext, _ payment: JSONValue, _ patch: DcPatch, _ chequePatch: DcPatch) -> JSONValue {
    var next = DcJS.merge(payment, patch)
    next = DcJS.merge(next, [("cheque", DcJS.merge(cheque(payment), chequePatch)), ("updatedAt", .string(ctx.stamp))])
    ctx.put("payments", next)
    return next
  }

  static func vars(_ payment: JSONValue) -> [String: String] {
    ["number": cheque(payment).dcText("number"), "payment": payment.dcText("number")]
  }

  static func refs(_ payment: JSONValue) -> ActivityRefs {
    ActivityRefs(clientId: payment.dcNonEmpty("clientId"), documentId: payment.dcList("documentIds").first?.string)
  }

  static func touched(_ payment: JSONValue) -> [String] {
    var ids = payment.dcList("documentIds").compactMap(\.string)
    if let credit = payment.dcNonEmpty("creditId") { ids.append(credit) }
    return ids
  }

  // MARK: Deposit, clear, return, cancel

  /// `depositCheque(paymentId, { date, bankAccountId })`: deposited at the bank (no entry until it clears).
  @discardableResult
  public static func deposit(_ ctx: WriteContext, paymentId: String, date: String, bankAccountId: String? = nil) throws
    -> JSONValue
  {
    let (payment, company) = try load(ctx, paymentId)
    if WebJS.truthy(payment["voided"]) || status(payment) != "held" || isOut(payment) {
      throw WriteFailure("Only a cheque in hand can be deposited.")
    }
    if WebJS.less(date, payment.dcText("date")) {
      throw WriteFailure("The cheque can’t be deposited before the payment date.")
    }
    let bank = bankAccountId.flatMap { $0.isEmpty ? nil : $0 }
    if let bank { _ = try bankAccount(ctx, company, bank, out: false) }
    var patch: DcPatch = [("status", "deposited"), ("depositedOn", .string(date))]
    if let bank { patch.append(("bankAccountId", .string(bank))) }
    let next = updateCheque(ctx, payment, [], patch)
    ctx.logActivity(
      entity: "payment", entityId: payment.dcId, action: "cheque_deposited",
      message: ActivityMessage("Cheque {number} on payment {payment} deposited", vars: vars(payment)),
      refs: refs(payment))
    return next
  }

  /// The two lines moving the amount between the post-dated cheques account and the bank.
  static func lines(
    _ ctx: WriteContext, holdingFirst: Bool, holding: String, bank: String, amount: Double, reference: String,
    contactId: String?
  ) -> [JSONValue] {
    let contact = contactId.map(JSONValue.string) ?? .null
    if holdingFirst {
      let first = AwJournals.newLine(
        ctx,
        ["accountId": .string(holding), "debit": .number(amount), "description": .string(reference), "contactId": contact])
      let second = AwJournals.newLine(
        ctx, ["accountId": .string(bank), "credit": .number(amount), "description": .string(reference)])
      return [first, second]
    }
    let first = AwJournals.newLine(
      ctx, ["accountId": .string(bank), "debit": .number(amount), "description": .string(reference)])
    let second = AwJournals.newLine(
      ctx,
      ["accountId": .string(holding), "credit": .number(amount), "description": .string(reference), "contactId": contact])
    return [first, second]
  }

  /// `clearCheque(paymentId, { date, bankAccountId })`: the money reached (or
  /// left) the bank: a journal on the clearing date between the post-dated
  /// cheques account and the bank.
  @discardableResult
  public static func clear(
    _ ctx: WriteContext, paymentId: String, date: String, bankAccountId: String? = nil, tr: I18n.Translator = .english
  ) throws -> JSONValue {
    let (payment, company) = try load(ctx, paymentId)
    let state = status(payment)
    if WebJS.truthy(payment["voided"]) || (state != "held" && state != "deposited") {
      throw WriteFailure("This cheque can no longer be cleared.")
    }
    let deposited = cheque(payment).dcNonEmpty("depositedOn")
    if WebJS.less(date, payment.dcText("date")) || (deposited.map { WebJS.less(date, $0) } ?? false) {
      throw WriteFailure("The clearing date can’t be before the cheque was received or deposited.")
    }
    let out = isOut(payment)
    let chosen = bankAccountId ?? WebJS.present(cheque(payment)["bankAccountId"])?.string
    let bank = try bankAccount(ctx, company, chosen, out: out)
    let holding = chequesAccount(ctx, company, payment)
    let amount = companyAmount(payment, company)
    let reference = tr.t("Cheque {number} cleared", ["number": cheque(payment).dcText("number")])
    let journalLines = lines(
      ctx, holdingFirst: out, holding: holding, bank: bank.dcId, amount: amount, reference: reference,
      contactId: payment.dcNonEmpty("clientId"))
    let journal = try AwJournals.save(
      ctx,
      AwJournals.create(
        ctx, companyId: company.dcId,
        [
          "date": .string(date), "kind": "cheque_clearing", "paymentId": .string(payment.dcId),
          "reference": .string(reference), "status": "posted", "lines": .array(journalLines),
        ]), tr: tr)
    let next = updateCheque(
      ctx, payment, [],
      [
        ("status", "cleared"), ("clearedOn", .string(date)), ("bankAccountId", .string(bank.dcId)),
        ("clearingJournalId", .string(journal.dcId)),
      ])
    ctx.logActivity(
      entity: "payment", entityId: payment.dcId, action: "cheque_cleared",
      message: ActivityMessage("Cheque {number} on payment {payment} cleared", vars: vars(payment)), refs: refs(payment))
    return next
  }

  /// `returnCheque(paymentId, { date, reason, charge, chargeAccountId })`: the
  /// bank returned it unpaid. The payment is voided (its documents are owed
  /// again), it and any clearing are reversed on the return date, and the
  /// bank's charge is recorded as an expense.
  @discardableResult
  public static func returnCheque(
    _ ctx: WriteContext, paymentId: String, date: String, reason rawReason: String, charge rawCharge: Double = 0,
    chargeAccountId: String? = nil, tr: I18n.Translator = .english
  ) throws -> JSONValue {
    let (payment, company) = try load(ctx, paymentId)
    let state = status(payment)
    if WebJS.truthy(payment["voided"]) || (state != "held" && state != "deposited" && state != "cleared") {
      throw WriteFailure("This cheque can no longer be marked as returned.")
    }
    if WebJS.less(date, payment.dcText("date")) {
      throw WriteFailure("The return date can’t be before the payment date.")
    }
    try DcBooks.assertUnlocked(company, date)
    let out = isOut(payment)
    let trimmed = WebJS.trim(rawReason)
    let reason = trimmed.isEmpty ? tr.t("Cheque returned") : trimmed
    let precision = Money.precision(company.dcText("currency"))
    let charge = DcJS.round(rawCharge, precision)
    if charge < 0 { throw WriteFailure("The bank charge cannot be negative.") }

    var reversal: JSONValue?
    let stored = WebJS.present(cheque(payment)["bankAccountId"])?.string
    if state == "cleared" {
      let bank = try bankAccount(ctx, company, stored, out: out)
      let holding = chequesAccount(ctx, company, payment)
      let amount = companyAmount(payment, company)
      let reference = tr.t("Cheque {number} returned", ["number": cheque(payment).dcText("number")])
      let journalLines = lines(
        ctx, holdingFirst: !out, holding: holding, bank: bank.dcId, amount: amount, reference: reference,
        contactId: payment.dcNonEmpty("clientId"))
      reversal = try AwJournals.save(
        ctx,
        AwJournals.create(
          ctx, companyId: company.dcId,
          [
            "date": .string(date), "kind": "cheque_return", "paymentId": .string(payment.dcId),
            "reference": .string(reference), "status": "posted", "lines": .array(journalLines),
          ]), tr: tr)
    }

    var chargeExpenseId: String?
    if charge > 0 {
      let companyId = company.dcId
      let roles = DcBooks.roleMap(ctx.all("accounts") { $0["companyId"] == .string(companyId) })
      guard let category = roles["bank_fees"] ?? roles["expense"] else {
        throw WriteFailure("Set up a bank charges account first.")
      }
      let paidFrom = try bankAccount(ctx, company, chargeAccountId ?? stored, out: true)
      let number = cheque(payment).dcText("number")
      let expense = try PmExpenses.saveExpense(
        ctx,
        PmExpenses.createExpense(
          ctx, companyId: companyId,
          [
            ("date", .string(date)), ("accountId", .string(category)),
            ("description", .string(tr.t("Returned cheque charge, cheque {number}", ["number": number]))),
            ("amount", .number(charge)), ("currency", company["currency"] ?? .null),
            ("paidFromAccountId", .string(paidFrom.dcId)), ("vendorId", .null), ("reference", .string(number)),
          ]))
      chargeExpenseId = expense.dcId
    }

    var chequePatch: DcPatch = [("status", "returned"), ("returnedOn", .string(date)), ("returnReason", .string(reason))]
    if let reversal { chequePatch.append(("reversalJournalId", .string(reversal.dcId))) }
    if let chargeExpenseId { chequePatch.append(("returnChargeExpenseId", .string(chargeExpenseId))) }
    let next = updateCheque(
      ctx, payment, [("voided", .bool(true)), ("voidReason", .string(reason)), ("voidedOn", .string(date))], chequePatch)
    DcDocuments.recalculateDocuments(ctx, touched(payment))
    var words = vars(payment)
    words["reason"] = reason
    ctx.logActivity(
      entity: "payment", entityId: payment.dcId, action: "cheque_returned",
      message: ActivityMessage("Cheque {number} on payment {payment} returned: {reason}", vars: words),
      refs: refs(payment))
    return next
  }

  /// `cancelCheque(paymentId, { date, reason })`: a cheque never presented
  /// (given back, lost or stopped) is voided and reversed on that date.
  @discardableResult
  public static func cancel(
    _ ctx: WriteContext, paymentId: String, date: String, reason rawReason: String, tr: I18n.Translator = .english
  ) throws -> JSONValue {
    let (payment, company) = try load(ctx, paymentId)
    let state = status(payment)
    if WebJS.truthy(payment["voided"]) || (state != "held" && state != "deposited") {
      throw WriteFailure("Only a cheque that has not cleared can be cancelled.")
    }
    if WebJS.less(date, payment.dcText("date")) {
      throw WriteFailure("The cancellation date can’t be before the payment date.")
    }
    try DcBooks.assertUnlocked(company, date)
    let trimmed = WebJS.trim(rawReason)
    let reason = trimmed.isEmpty ? tr.t("Cheque cancelled") : trimmed
    let next = updateCheque(
      ctx, payment, [("voided", .bool(true)), ("voidReason", .string(reason)), ("voidedOn", .string(date))],
      [("status", "cancelled")])
    DcDocuments.recalculateDocuments(ctx, touched(payment))
    var words = vars(payment)
    words["reason"] = reason
    ctx.logActivity(
      entity: "payment", entityId: payment.dcId, action: "cheque_cancelled",
      message: ActivityMessage("Cheque {number} on payment {payment} cancelled: {reason}", vars: words),
      refs: refs(payment))
    return next
  }

  // MARK: Replacing

  /// A replacement as the web takes it (`ReplacementInput`): the new cheque,
  /// its amount and the date it was received or issued.
  public static func replacement(
    number: String, bank: String, chequeDate: String, drawer: String, drawerCivilId: String? = nil, amount: Double,
    date: String
  ) -> JSONValue {
    var cheque: [String: JSONValue] = [
      "number": .string(number), "bank": .string(bank), "date": .string(chequeDate), "drawer": .string(drawer),
    ]
    if let drawerCivilId, !drawerCivilId.isEmpty { cheque["drawerCivilId"] = .string(drawerCivilId) }
    return .object(["cheque": .object(cheque), "amount": .number(amount), "date": .string(date)])
  }

  /// `checkReplacement(old, input)`: why a cheque can't be replaced as asked.
  public static func checkReplacement(_ old: JSONValue, _ input: JSONValue) throws {
    if WebJS.truthy(old["cheque"]?["replacedById"]) { throw WriteFailure("This cheque has already been replaced.") }
    if old["cheque"]?["status"] == .string("cleared") {
      throw WriteFailure("A cleared cheque can’t be replaced. Mark it returned first.")
    }
    let amount = DcJS.round(DcJS.dec(input["amount"]), Money.precision(old.dcText("currency")))
    if !(amount > 0) { throw WriteFailure("Enter the amount of the new cheque.") }
  }

  /// `replaceCheque(oldPaymentId, input, made)`: the cheque that replaces a
  /// returned (or still unpresented) one. The old one is cancelled first when
  /// still open; the new payment pays the same documents, as far as they are
  /// still open. Returns the new payment.
  @discardableResult
  public static func replace(
    _ ctx: WriteContext, paymentId: String, input: JSONValue, made: PmMadeFor = PmMadeFor(), link: DcLink? = nil,
    tr: I18n.Translator = .english
  ) throws -> JSONValue {
    let (old, company) = try load(ctx, paymentId)
    try checkReplacement(old, input)
    let direction = WebJS.present(old["direction"]) ?? .string("in")
    // The new cheque is one the company's rules keep for approvers: asked for instead.
    try PmConfirm.assertConfirmed(
      company, link, "payments", nil, .object(["method": "cheque", "direction": direction])
    ) { .replace(id: old.dcId, input: input) }
    let given = input["cheque"] ?? .object([:])
    let state = status(old)
    if state == "held" || state == "deposited" {
      try cancel(
        ctx, paymentId: old.dcId, date: input.dcText("date"),
        reason: tr.t("Replaced by cheque {number}", ["number": WebJS.trim(given.dcText("number"))]), tr: tr)
    }
    let precision = Money.precision(old.dcText("currency"))
    let amount = DcJS.round(DcJS.dec(input["amount"]), precision)
    // Pay the same documents again, as far as they are open now.
    var remaining = Money.dec(amount)
    var allocations: [JSONValue] = []
    for allocation in old.dcList("allocations") {
      guard let doc = ctx.get("documents", allocation.dcText("documentId")), doc["status"] != .string("void"),
        remaining > 0
      else { continue }
      let balance = doc["totals"]?["balance"]?.double ?? 0
      let share = min(allocation["amount"]?.double ?? 0, max(0, balance), Money.toNumber(remaining))
      let value = DcJS.round(share, precision)
      if Money.toMinor(value, precision) <= 0 { continue }
      allocations.append(.object(["documentId": doc["id"] ?? .null, "amount": .number(value)]))
      remaining -= Money.dec(value)
    }
    var chequePatch: DcPatch = []
    for (key, value) in WebJS.spread(given).sorted(by: { $0.key < $1.key }) { chequePatch.append((key, value)) }
    chequePatch += [("status", "held"), ("replacesId", .string(old.dcId))]
    var overrides = made.fields
    overrides += [
      ("direction", direction), ("clientId", old["clientId"]), ("date", input["date"]), ("amount", .number(amount)),
      ("currency", old["currency"]), ("exchangeRate", old["exchangeRate"]), ("method", "cheque"),
      ("reference", .string(WebJS.trim(given.dcText("number")))), ("notes", ""), ("allocations", .array(allocations)),
      ("cheque", PmPayments.newCheque(today: ctx.today, chequePatch)),
    ]
    let created = PmPayments.createPayment(ctx, companyId: company.dcId, overrides)
    let saved = try PmPayments.savePayment(ctx, created, link: nil, tr: tr)
    if let current = ctx.get("payments", old.dcId) {
      updateCheque(ctx, current, [], [("replacedById", .string(saved.dcId))])
    }
    ctx.logActivity(
      entity: "payment", entityId: old.dcId, action: "cheque_replaced",
      message: ActivityMessage(
        "Cheque {number} replaced by cheque {replacement}",
        vars: ["number": cheque(old).dcText("number"), "replacement": saved["cheque"]?["number"]?.string ?? ""]),
      refs: refs(old))
    return saved
  }

  /// `returnedCheques(clientId)`: cheques a customer gave that came back unpaid, newest first.
  public static func returnedCheques(_ payments: [JSONValue], clientId: String) -> [JSONValue] {
    let returned = payments.filter {
      $0["clientId"] == .string(clientId) && $0["direction"] != .string("out")
        && $0["cheque"]?["status"] == .string("returned")
    }
    let key = { (p: JSONValue) in p["cheque"]?["returnedOn"]?.string ?? p.dcText("date") }
    return returned.enumerated().sorted { a, b in
      let x = key(a.element)
      let y = key(b.element)
      return x == y ? a.offset < b.offset : WebJS.less(y, x)
    }.map(\.element)
  }

  // MARK: Security cheques

  /// `createSecurityCheque(companyId, overrides)`.
  public static func createSecurityCheque(_ ctx: WriteContext, companyId: String, _ overrides: DcPatch = []) -> JSONValue {
    let stamp = JSONValue.string(ctx.stamp)
    var fields: [String: JSONValue] = [
      "id": .string(ctx.newId()), "companyId": .string(companyId), "direction": "in", "clientId": .null, "number": "",
      "bank": "", "date": .null, "amount": 0, "currency": "KWD", "drawer": "", "purpose": "", "notes": "",
      "status": "held", "returnedOn": .null, "cashedOn": .null, "paymentId": .null, "createdAt": stamp,
      "updatedAt": stamp,
    ]
    DcJS.apply(&fields, overrides)
    return .object(fields)
  }

  /// `checkSecurityCheque(input, existing)`: as it would be stored, or why it can't be.
  static func checkSecurity(_ ctx: WriteContext, _ input: JSONValue, _ existing: JSONValue?) throws -> JSONValue {
    if let existing, existing["status"] != .string("held") {
      throw WriteFailure("Only a security cheque that is still held can be changed.")
    }
    let number = WebJS.trim(input.dcText("number"))
    if number.isEmpty { throw WriteFailure("Enter the cheque number.") }
    let amount = DcJS.round(DcJS.dec(input["amount"]), Money.precision(input.dcText("currency")))
    if !(amount > 0) { throw WriteFailure("Enter the amount of the cheque.") }
    let civilId = WebJS.removing(WebJS.present(input["drawerCivilId"])?.string ?? "", where: WebJS.isSpace)
    if !civilId.isEmpty && !Kuwait.isValidCivilId(civilId) {
      throw WriteFailure("Check the Civil ID number: it has 12 digits.")
    }
    var cheque = WebJS.spread(input)
    cheque["number"] = .string(number)
    cheque["amount"] = .number(amount)
    cheque["bank"] = .string(WebJS.trim(input.dcText("bank")))
    cheque["drawer"] = .string(WebJS.trim(input.dcText("drawer")))
    cheque["purpose"] = .string(WebJS.trim(input.dcText("purpose")))
    cheque["date"] = WebJS.truthy(input["date"]) ? input["date"] : .null
    cheque["status"] = WebJS.present(existing?["status"]) ?? .string("held")
    cheque["updatedAt"] = .string(ctx.stamp)
    if !civilId.isEmpty { cheque["drawerCivilId"] = .string(civilId) } else { cheque.removeValue(forKey: "drawerCivilId") }
    return .object(cheque)
  }

  /// `validateSecurityCheque(input)`: checked as saving would, without saving.
  public static func validateSecurity(_ ctx: WriteContext, _ input: JSONValue) throws -> JSONValue {
    try checkSecurity(ctx, input, ctx.get("securityCheques", input.dcId))
  }

  /// `assertNotWaitingToCash(cheque)`: while cashing it waits, it stays as it was asked.
  static func assertNotWaitingToCash(_ ctx: WriteContext, _ cheque: JSONValue) throws {
    guard let waiting = DcApprovals.pendingRequest(ctx, subjectId: cheque.dcId),
      waiting["kind"] == .string("security_cheque_cash")
    else { return }
    throw WriteFailure(
      "Cashing security cheque {number} is waiting for confirmation. Until that request is decided or taken back, the cheque can’t be changed or deleted.",
      ["number": cheque.dcText("number")])
  }

  /// `saveSecurityCheque(input)`: one the company's rules keep for approvers
  /// (given to someone) is refused with `PmChequeConfirmationRequired`.
  @discardableResult
  public static func saveSecurity(_ ctx: WriteContext, _ input: JSONValue, link: DcLink? = nil) throws -> JSONValue {
    let existing = ctx.get("securityCheques", input.dcId)
    if let existing { try assertNotWaitingToCash(ctx, existing) }
    var cheque = try checkSecurity(ctx, input, existing)
    let company = ctx.get("companies", input.dcText("companyId"))
    try PmConfirm.assertConfirmed(company, link, "securityCheques", existing, cheque) { .saveSecurity(cheque) }
    if existing == nil { cheque = DcJS.merge(cheque, [("createdAt", cheque["updatedAt"])]) }
    ctx.put("securityCheques", cheque)
    let number = ["number": cheque.dcText("number")]
    ctx.logActivity(
      entity: "cheque", entityId: cheque.dcId, action: existing != nil ? "updated" : "created",
      message: existing != nil
        ? ActivityMessage("Security cheque {number} updated", vars: number)
        : ActivityMessage("Security cheque {number} recorded", vars: number),
      refs: ActivityRefs(clientId: cheque.dcNonEmpty("clientId")))
    return cheque
  }

  /// `returnSecurityCheque(id, date)`: given back to the person who gave it (or back to us).
  @discardableResult
  public static func returnSecurity(_ ctx: WriteContext, id: String, date: String) throws -> JSONValue {
    guard let cheque = ctx.get("securityCheques", id) else { throw WriteFailure("Cheque not found.") }
    if cheque["status"] != .string("held") {
      throw WriteFailure("Only a security cheque that is still held can be given back.")
    }
    let next = DcJS.merge(cheque, [("status", "returned"), ("returnedOn", .string(date)), ("updatedAt", .string(ctx.stamp))])
    ctx.put("securityCheques", next)
    ctx.logActivity(
      entity: "cheque", entityId: cheque.dcId, action: "returned",
      message: ActivityMessage("Security cheque {number} given back", vars: ["number": cheque.dcText("number")]),
      refs: ActivityRefs(clientId: cheque.dcNonEmpty("clientId")))
    return next
  }

  /// A cashing as the web takes it (`CashInput`).
  public static func cashInput(date: String, clientId: String? = nil, applyToOpen: Bool = false) -> JSONValue {
    var fields: [String: JSONValue] = ["date": .string(date)]
    if let clientId { fields["clientId"] = .string(clientId) }
    if applyToOpen { fields["applyToOpen"] = .bool(true) }
    return .object(fields)
  }

  /// `cashSecurityCheque(id, input, made)`: it becomes a real payment,
  /// deposited on the date, optionally paying the contact's open invoices
  /// (or bills), oldest first. Returns the payment.
  @discardableResult
  public static func cashSecurity(
    _ ctx: WriteContext, id: String, input: JSONValue, made: PmMadeFor = PmMadeFor(), link: DcLink? = nil,
    tr: I18n.Translator = .english
  ) throws -> JSONValue {
    guard let cheque = ctx.get("securityCheques", id) else { throw WriteFailure("Cheque not found.") }
    if cheque["status"] != .string("held") {
      throw WriteFailure("Only a security cheque that is still held can be cashed.")
    }
    let clientId = input.dcNonEmpty("clientId") ?? cheque.dcNonEmpty("clientId")
    guard let clientId else {
      throw WriteFailure(cheque["direction"] == .string("out") ? "Choose the vendor." : "Choose the client.")
    }
    let company = ctx.get("companies", cheque.dcText("companyId"))
    let direction = cheque["direction"] ?? .null
    try PmConfirm.assertConfirmed(
      company, link, "payments", nil, .object(["method": "cheque", "direction": direction])
    ) { .cash(id: id, input: input) }
    let out = cheque["direction"] == .string("out")
    let precision = Money.precision(cheque.dcText("currency"))
    let date = input.dcText("date")
    var allocations: [JSONValue] = []
    if WebJS.truthy(input["applyToOpen"]) {
      let type = out ? "bill" : "invoice"
      let open = ctx.all("documents").filter { d in
        let status = d.dcText("status")
        return d["clientId"] == .string(clientId) && d["type"] == .string(type)
          && (status == "sent" || status == "partial") && d["currency"] == cheque["currency"]
          && (d["totals"]?["balance"]?.double ?? 0) > 0
      }
      let due = { (d: JSONValue) in WebJS.present(d["dueDate"])?.string ?? d.dcText("issueDate") }
      let sorted = open.enumerated().sorted { a, b in
        let x = due(a.element)
        let y = due(b.element)
        return x == y ? a.offset < b.offset : WebJS.less(x, y)
      }.map(\.element)
      var remaining = DcJS.dec(cheque["amount"])
      for doc in sorted {
        if remaining <= 0 { break }
        let value = DcJS.round(min(doc["totals"]?["balance"]?.double ?? 0, Money.toNumber(remaining)), precision)
        if value <= 0 { continue }
        allocations.append(.object(["documentId": doc["id"] ?? .null, "amount": .number(value)]))
        remaining -= Money.dec(value)
      }
    }
    var chequePatch: DcPatch = [
      ("number", cheque["number"]), ("bank", cheque["bank"]),
      ("date", WebJS.present(cheque["date"]) ?? .string(date)), ("drawer", cheque["drawer"]),
    ]
    if WebJS.truthy(cheque["drawerCivilId"]) { chequePatch.append(("drawerCivilId", cheque["drawerCivilId"])) }
    chequePatch += [("status", out ? "held" : "deposited"), ("depositedOn", out ? JSONValue.null : JSONValue.string(date))]
    var overrides = made.fields
    overrides += [
      ("direction", direction), ("clientId", .string(clientId)), ("date", .string(date)), ("amount", cheque["amount"]),
      ("currency", cheque["currency"]), ("method", "cheque"), ("reference", cheque["number"]),
      ("notes", cheque["purpose"]), ("allocations", .array(allocations)),
      ("cheque", PmPayments.newCheque(today: ctx.today, chequePatch)),
    ]
    let payment = try PmPayments.savePayment(
      ctx, PmPayments.createPayment(ctx, companyId: cheque.dcText("companyId"), overrides), link: nil, tr: tr)
    ctx.put(
      "securityCheques",
      DcJS.merge(
        cheque,
        [
          ("clientId", .string(clientId)), ("status", "cashed"), ("cashedOn", .string(date)),
          ("paymentId", .string(payment.dcId)), ("updatedAt", .string(ctx.stamp)),
        ]))
    ctx.logActivity(
      entity: "cheque", entityId: cheque.dcId, action: "cashed",
      message: ActivityMessage(
        "Security cheque {number} cashed as payment {payment}",
        vars: ["number": cheque.dcText("number"), "payment": payment.dcText("number")]),
      refs: ActivityRefs(clientId: clientId))
    return payment
  }

  /// `deleteSecurityCheque(id)`: one entered by mistake (only while held; nothing was posted).
  public static func deleteSecurity(_ ctx: WriteContext, id: String, link: DcLink? = nil) throws {
    guard let cheque = ctx.get("securityCheques", id) else { return }
    if cheque["status"] != .string("held") {
      throw WriteFailure("Only a security cheque that is still held can be deleted.")
    }
    try assertNotWaitingToCash(ctx, cheque)
    let company = ctx.get("companies", cheque.dcText("companyId"))
    try PmConfirm.assertConfirmed(company, link, "securityCheques", cheque, nil) { .deleteSecurity(id) }
    ctx.delete("securityCheques", id)
    ctx.logActivity(
      entity: "cheque", entityId: cheque.dcId, action: "deleted",
      message: ActivityMessage("Security cheque {number} deleted", vars: ["number": cheque.dcText("number")]),
      refs: ActivityRefs(clientId: cheque.dcNonEmpty("clientId")))
  }
}
