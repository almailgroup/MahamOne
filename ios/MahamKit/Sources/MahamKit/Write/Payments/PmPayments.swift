import Foundation

/// The port of the web's payment writes (src/db/payments.ts): payments
/// received and made, with what they are applied to (allocations), what is
/// left unapplied, fees, cheques, voids, deletes and payment links, with
/// the web's reads, writes and refusals in the web's order. Credit notes
/// and vendor credits are applied as payments of method `credit_note`.
public enum PmPayments {
  /// `PAYMENT_POSTING_RULES`: a payment saved now posts under the current rules.
  public static let postingRules = 2

  // MARK: New records

  /// `createPayment(companyId, overrides)`: takes the next id (even when the overrides give one).
  public static func createPayment(_ ctx: WriteContext, companyId: String, _ overrides: DcPatch = []) -> JSONValue {
    let stamp = JSONValue.string(ctx.stamp)
    var fields: [String: JSONValue] = [
      "id": .string(ctx.newId()), "companyId": .string(companyId), "clientId": "", "number": "",
      "date": .string(ctx.today), "amount": 0, "currency": "KWD", "method": "bank_transfer", "reference": "",
      "notes": "", "allocations": [], "documentIds": [], "creditId": .null, "createdAt": stamp, "updatedAt": stamp,
    ]
    DcJS.apply(&fields, overrides)
    return .object(fields)
  }

  /// `newCheque(overrides)`: empty cheque details, dated today, in hand.
  public static func newCheque(today: String, _ overrides: DcPatch = []) -> JSONValue {
    var fields: [String: JSONValue] = [
      "number": "", "bank": "", "date": .string(today), "drawer": "", "status": "held",
    ]
    DcJS.apply(&fields, overrides)
    return .object(fields)
  }

  /// `normalizeAllocations(allocations, precision)`: one per document, rounded, none of zero.
  public static func normalizeAllocations(_ allocations: [JSONValue], _ precision: Int) -> [JSONValue] {
    var order: [String] = []
    var sums: [String: Double] = [:]
    for allocation in allocations {
      guard let id = allocation.dcNonEmpty("documentId") else { continue }
      if sums[id] == nil { order.append(id) }
      sums[id] = Money.toNumber(Money.dec(sums[id] ?? 0) + DcJS.dec(allocation["amount"]))
    }
    return order.compactMap { id in
      let amount = DcJS.round(sums[id] ?? 0, precision)
      return amount == 0 ? nil : .object(["documentId": .string(id), "amount": .number(amount)])
    }
  }

  /// `unappliedAmount(payment)`: what is not applied to any document.
  public static func unappliedAmount(_ payment: JSONValue) -> Double {
    var rest = DcJS.dec(payment["amount"])
    for allocation in payment.dcList("allocations") { rest -= DcJS.dec(allocation["amount"]) }
    return Money.toNumber(rest)
  }

  /// `isActivePayment`: everything except void ones.
  public static func isActive(_ payment: JSONValue) -> Bool { !WebJS.truthy(payment["voided"]) }

  /// `isChequeSettled`: a cheque that cleared, came back or was cancelled has entries of its own.
  public static func isChequeSettled(_ payment: JSONValue) -> Bool {
    let status = payment["cheque"]?["status"]?.string
    return status == "cleared" || status == "returned" || status == "cancelled"
  }

  /// `canEditPayment`.
  public static func canEdit(_ payment: JSONValue) -> Bool { !WebJS.truthy(payment["voided"]) }

  /// `canDeletePayment`: void payments, settled and printed cheques stay on record.
  public static func canDelete(_ payment: JSONValue) -> Bool {
    let cheque = payment["cheque"]
    let printed = WebJS.truthy(cheque?["printedAt"]) || !(cheque?["spoiledLeaves"]?.array ?? []).isEmpty
    return !WebJS.truthy(payment["voided"]) && !isChequeSettled(payment) && !printed
  }

  // MARK: Accounts

  /// `ensurePaymentAccount(company, key)`: one of the accounts payments post
  /// to, created with a free code when the company's chart lacks it.
  @discardableResult
  public static func ensureAccount(_ ctx: WriteContext, _ company: JSONValue, _ key: String) -> JSONValue {
    let companyId = company.dcId
    let list = ctx.all("accounts") { $0["companyId"] == .string(companyId) }
    if let found = PmMethods.findAccount(list, key, template: DcBooks.template(company)) { return found }
    let spec = PmMethods.accounts[key] ?? PmAccountSpec(code: "", name: "", nameAr: "", type: "expense")
    let account = AwAccounts.create(
      ctx, companyId: companyId,
      [
        "code": .string(PmMethods.freeAccountCode(list, spec.code)), "name": .string(spec.name),
        "nameAr": .string(spec.nameAr), "type": .string(spec.type),
      ])
    ctx.put("accounts", account)
    ctx.logActivity(
      entity: "account", entityId: account.dcId, action: "created",
      message: ActivityMessage(
        "Account {code} {name} created", vars: ["code": account.dcText("code"), "name": account.dcText("name")],
        arabic: ["name": account["nameAr"]?.string]))
    return account
  }

  // MARK: Cheques

  /// Same bank, whether written as a code ("NBOK") or a name.
  static func sameBank(_ a: String, _ b: String) -> Bool {
    WebJS.trim(a).lowercased() == WebJS.trim(b).lowercased()
  }

  /// `chequeNumberTaken(companyId, cheque)`: why a cheque number can't be
  /// recorded again (on another payment, from the same client for cheques
  /// received, or waiting for confirmation); nil when it is free.
  public static func chequeNumberTaken(
    _ ctx: WriteContext, companyId: String, id: String, direction: String, clientId: String, number rawNumber: String,
    bank: String
  ) -> WriteFailure? {
    let out = direction == "out"
    let number = WebJS.trim(rawNumber)
    let duplicate = ctx.all("payments").first { p in
      guard p["companyId"] == .string(companyId), p.dcId != id, !WebJS.truthy(p["voided"]),
        p["method"] == .string("cheque"), let cheque = WebJS.present(p["cheque"]), WebJS.truthy(cheque)
      else { return false }
      return (p["direction"] == .string("out")) == out && (out || p.dcText("clientId") == clientId)
        && WebJS.trim(cheque.dcText("number")) == number && sameBank(cheque.dcText("bank"), bank)
    }
    if let duplicate {
      return WriteFailure(
        "Cheque {number} is already recorded on payment {payment}.",
        ["number": number, "payment": duplicate.dcText("number")])
    }
    let waiting = PmConfirm.waitingCheques(ctx, companyId: companyId).first { w in
      w.subjectId != id && (w.direction == "out") == out && (out || w.clientId == clientId) && w.number == number
        && sameBank(w.bank, bank)
    }
    return waiting == nil ? nil : WriteFailure("Cheque {number} is already waiting for confirmation.", ["number": number])
  }

  /// `CHEQUE_LIFECYCLE`: set by the cheque register, never by the payment form.
  static let lifecycleFields = [
    "status", "depositedOn", "clearedOn", "bankAccountId", "returnedOn", "returnReason", "clearingJournalId",
    "reversalJournalId", "returnChargeExpenseId", "replacedById", "replacesId",
  ]

  /// `CHEQUE_PRINT`: set by the cheque print page, never by the form.
  static let printFields = ["printedAt", "printCount", "printedLayoutId", "printedText", "crossed", "spoiledLeaves"]

  /// `checkCheque(input, existing)`: the cheque as it is stored, or nil (`null`) when the payment has none.
  static func checkCheque(_ ctx: WriteContext, _ input: JSONValue, _ existing: JSONValue?) throws -> JSONValue? {
    if input["method"] != .string("cheque") { return nil }
    guard let cheque = WebJS.present(input["cheque"]), WebJS.truthy(cheque) else {
      // Cheque payments recorded before cheques were tracked keep posting to the bank.
      if let existing, existing["method"] == .string("cheque"), !WebJS.truthy(existing["cheque"]) { return nil }
      throw WriteFailure("Enter the cheque number.")
    }
    let number = WebJS.trim(cheque.dcText("number"))
    if number.isEmpty { throw WriteFailure("Enter the cheque number.") }
    let civilId = WebJS.removing(WebJS.present(cheque["drawerCivilId"])?.string ?? "", where: WebJS.isSpace)
    if !civilId.isEmpty && !Kuwait.isValidCivilId(civilId) {
      throw WriteFailure("Check the Civil ID number: it has 12 digits.")
    }
    let out = input["direction"] == .string("out")
    if let taken = chequeNumberTaken(
      ctx, companyId: input.dcText("companyId"), id: input.dcId, direction: out ? "out" : "in",
      clientId: input.dcText("clientId"), number: number, bank: cheque.dcText("bank"))
    {
      throw taken
    }
    // A leaf recorded as spoiled was destroyed: its number is not used again.
    let existingNumber = WebJS.present(existing?["cheque"]).map { WebJS.trim($0.dcText("number")) }
    if out && number != existingNumber {
      let bank = cheque.dcText("bank")
      func isSpoiled(_ p: JSONValue) -> Bool {
        guard p["direction"] == .string("out"), let c = WebJS.present(p["cheque"]), WebJS.truthy(c),
          sameBank(c.dcText("bank"), bank)
        else { return false }
        return c.dcList("spoiledLeaves").contains { WebJS.trim($0.dcText("number")) == number }
      }
      let companyId = input.dcText("companyId")
      let id = input.dcId
      let spoiled =
        (existing.map(isSpoiled) ?? false)
        || ctx.all("payments").contains { $0["companyId"] == .string(companyId) && $0.dcId != id && isSpoiled($0) }
      if spoiled { throw WriteFailure("Leaf {number} is spoiled: enter the next one.", ["number": number]) }
    }
    var details = WebJS.spread(cheque)
    details["number"] = .string(number)
    details["bank"] = .string(WebJS.trim(cheque.dcText("bank")))
    details["date"] = WebJS.truthy(cheque["date"]) ? cheque["date"] : input["date"]
    details["drawer"] = .string(WebJS.trim(cheque.dcText("drawer")))
    details["status"] = WebJS.present(cheque["status"]) ?? .string("held")
    if let stored = WebJS.present(existing?["cheque"]), WebJS.truthy(stored) {
      for key in lifecycleFields {
        if let value = stored[key] { details[key] = value }
      }
    }
    if !civilId.isEmpty { details["drawerCivilId"] = .string(civilId) } else { details.removeValue(forKey: "drawerCivilId") }
    // withPrintRecord: the print record of the stored cheque, whatever the form sent.
    let stored = WebJS.present(existing?["cheque"])
    for key in printFields {
      if let value = stored?[key] { details[key] = value } else { details.removeValue(forKey: key) }
    }
    return .object(details)
  }

  // MARK: Checks

  /// `notIssuedError(doc)`: why nothing (more) can be applied to a document that is not in the books.
  static func notIssued(_ doc: JSONValue) -> WriteFailure {
    let number = ["number": doc.dcText("number")]
    if doc["status"] == .string("void") {
      return WriteFailure("{number} is void, so nothing more can be applied to it.", number)
    }
    switch doc.dcText("type") {
    case "invoice": return WriteFailure("Issue invoice {number} first.", number)
    case "bill": return WriteFailure("Mark bill {number} as open first.", number)
    case "credit": return WriteFailure("Issue credit note {number} first.", number)
    case "vendor_credit": return WriteFailure("Mark vendor credit {number} as open first.", number)
    default: return WriteFailure("{number} can’t take payments.", number)
    }
  }

  /// `checkIssued`: payments and credits are applied only to documents in the books.
  static func checkIssued(
    _ allocations: [JSONValue], _ docs: [String: JSONValue], _ existing: JSONValue?, _ precision: Int
  ) throws {
    for allocation in allocations {
      let id = allocation.dcText("documentId")
      guard let doc = docs[id], !DcRules.isPosted(doc) else { continue }
      let before = existing?.dcList("allocations").first { $0["documentId"] == .string(id) }?["amount"]
      if Money.toMinor(DcJS.dec(allocation["amount"]), precision) > Money.toMinor(DcJS.dec(before ?? .number(0)), precision) {
        throw notIssued(doc)
      }
    }
  }

  /// `same(a, b)` of `sameEntries`: `JSON.stringify(a ?? null) === JSON.stringify(b ?? null)`.
  static func same(_ a: JSONValue?, _ b: JSONValue?) -> Bool {
    WebJS.json(WebJS.present(a) ?? .null) == WebJS.json(WebJS.present(b) ?? .null)
  }

  /// `x || null`.
  static func orNull(_ value: JSONValue?) -> JSONValue { WebJS.truthy(value) ? (value ?? .null) : .null }

  /// `sameEntries(before, next, docs, company)`: the change posts nothing new
  /// (only the documents it pays or its notes change, all in the company currency).
  static func sameEntries(_ before: JSONValue, _ next: JSONValue, _ docs: [String: JSONValue], _ company: JSONValue)
    -> Bool
  {
    let currency = company["currency"] ?? .null
    let precision = Money.precision(company.dcText("currency"))
    let direction = { (p: JSONValue) in WebJS.present(p["direction"]) ?? .string("in") }
    if before["currency"] != currency || next["currency"] != currency || before["date"] != next["date"]
      || Money.toMinor(DcJS.dec(before["amount"]), precision) != Money.toMinor(DcJS.dec(next["amount"]), precision)
      || direction(before) != direction(next) || before["method"] != next["method"]
      || before["clientId"] != next["clientId"] || !same(before["accountId"], next["accountId"])
      || !same(orNull(before["fee"]), orNull(next["fee"])) || !same(before["feeAccountId"], next["feeAccountId"])
      || !same(before["creditId"], next["creditId"]) || WebJS.truthy(before["voided"]) != WebJS.truthy(next["voided"])
    {
      return false
    }
    var ids = before.dcList("documentIds") + next.dcList("documentIds")
    ids.append(before["creditId"] ?? .null)
    ids.append(next["creditId"] ?? .null)
    return ids.allSatisfy { id in
      guard WebJS.truthy(id), let key = id.string else { return true }
      return docs[key]?["currency"] == currency
    }
  }

  /// What `checkPayment` found.
  struct Checked {
    let company: JSONValue
    let existing: JSONValue?
    let docs: [String: JSONValue]
    let direction: String
    let precision: Int
    /// The payment as it would be stored, but for its accounts and its number.
    let payment: JSONValue
    let printed: JSONValue?
    let spoiled: Bool
  }

  /// `checkPayment(input)`: everything saving checks before it writes. Reads only.
  static func checkPayment(_ ctx: WriteContext, _ input: JSONValue, tr: I18n.Translator) throws -> Checked {
    guard let company = ctx.get("companies", input.dcText("companyId")) else {
      throw WriteFailure("Company not found.")
    }
    let existing = ctx.get("payments", input.dcId)
    if let existing, WebJS.truthy(existing["voided"]) {
      throw WriteFailure("This payment is void and can no longer be changed.")
    }
    let out = input["direction"] == .string("out")
    let direction = out ? "out" : "in"
    let precision = Money.precision(input.dcText("currency"))
    let allocations = normalizeAllocations(input.dcList("allocations"), precision)
    let amount = DcJS.round(DcJS.dec(input["amount"]), precision)
    var allocated = Decimal(0)
    for allocation in allocations { allocated += DcJS.dec(allocation["amount"]) }
    if amount >= 0 && Money.toMinor(allocated, precision) > Money.toMinor(amount, precision) {
      throw WriteFailure(
        out
          ? "The amounts applied to bills are larger than the payment."
          : "The amounts applied to invoices are larger than the payment.")
    }
    let creditId = WebJS.present(input["creditId"])
    var related: [String] = allocations.map { $0.dcText("documentId") }
    related += (existing?.dcList("documentIds") ?? []).compactMap(\.string)
    for value in [creditId, existing?["creditId"]] {
      if let id = value?.string, !id.isEmpty { related.append(id) }
    }
    var docs: [String: JSONValue] = [:]
    for id in DcJS.unique(related.filter { !$0.isEmpty }) {
      if let doc = ctx.get("documents", id) { docs[id] = doc }
    }
    try checkIssued(allocations, docs, existing, precision)
    if input["method"] == .string("credit_note"), let id = creditId?.string, !id.isEmpty {
      let kept =
        existing?["creditId"] == .string(id)
        && Money.toMinor(amount, precision) <= Money.toMinor(DcJS.dec(existing?["amount"]), precision)
      if let credit = docs[id], !DcRules.isPosted(credit), !kept { throw notIssued(credit) }
    }

    var cheque = try checkCheque(ctx, input, existing)
    // A printed cheque that changes no longer matches its leaf: the leaf is spoiled, while still in hand.
    var printed: JSONValue?
    if let stored = WebJS.present(existing?["cheque"]), WebJS.truthy(stored["printedAt"]),
      stored["status"] == .string("held")
    {
      printed = stored
    }
    var spoiled = false
    if printed != nil, let existing {
      let after = DcJS.merge(input, [("amount", .number(amount)), ("cheque", cheque ?? .null)])
      spoiled = PmChequeRules.printedFaceChanged(existing, after)
    }
    if let leaf = printed, spoiled {
      guard let current = cheque else {
        throw WriteFailure("This cheque was printed. Cancel the cheque instead of paying another way.")
      }
      cheque = PmChequeRules.spoilPrintedLeaf(leaf, current, reason: tr.t("Changed after printing"), at: ctx.stamp)
    }

    let method = input.dcText("method")
    let fee = PmMethods.takesFee(method, direction) ? DcJS.round(DcJS.dec(WebJS.present(input["fee"]) ?? .number(0)), precision) : 0
    if fee < 0 { throw WriteFailure("The fee cannot be negative.") }
    if fee > 0 && Money.toMinor(fee, precision) >= Money.toMinor(amount, precision) {
      throw WriteFailure("The fee must be less than the amount received.")
    }

    var payment = WebJS.spread(input)
    payment["amount"] = .number(amount)
    payment["allocations"] = .array(allocations)
    payment["documentIds"] = .array(allocations.map { $0["documentId"] ?? .null })
    payment["provider"] = PmMethods.providersFor(method).isEmpty ? .null : (WebJS.present(input["provider"]) ?? .null)
    payment["fee"] = .number(fee)
    payment["cheque"] = cheque ?? .null
    payment["postingRules"] = .number(Double(postingRules))
    if fee == 0 { payment.removeValue(forKey: "fee") }
    return Checked(
      company: company, existing: existing, docs: docs, direction: direction, precision: precision,
      payment: .object(payment), printed: printed, spoiled: spoiled)
  }

  /// `assertSettledKept`: the money of a settled cheque stays as it was booked.
  /// `accountId` nil: not compared (`undefined`).
  static func assertSettledKept(_ existing: JSONValue?, _ next: JSONValue, _ precision: Int, accountId: JSONValue?) throws {
    guard let existing, isChequeSettled(existing) else { return }
    let direction = { (p: JSONValue) in WebJS.present(p["direction"]) ?? .string("in") }
    let rate = { (p: JSONValue) in WebJS.present(p["exchangeRate"]) ?? .number(1) }
    var changed =
      Money.toMinor(DcJS.dec(existing["amount"]), precision) != Money.toMinor(DcJS.dec(next["amount"]), precision)
      || existing["currency"] != next["currency"] || rate(existing) != rate(next) || existing["method"] != next["method"]
      || direction(existing) != direction(next)
    if let accountId, (WebJS.present(existing["accountId"]) ?? .null) != accountId { changed = true }
    if changed {
      throw WriteFailure("This cheque has its own entries now. Only the notes and the documents it pays can change.")
    }
  }

  /// `validatePayment(input)`: checked as saving would, without saving: the
  /// payment as it would be stored, but for its accounts and its number.
  public static func validatePayment(_ ctx: WriteContext, _ input: JSONValue, tr: I18n.Translator = .english) throws
    -> JSONValue
  {
    let checked = try checkPayment(ctx, input, tr: tr)
    try assertSettledKept(checked.existing, checked.payment, checked.precision, accountId: nil)
    var comparable = checked.payment
    if let existing = checked.existing, existing["method"] == .string("cheque"),
      checked.payment["method"] == .string("cheque")
    {
      comparable = DcJS.merge(checked.payment, [("accountId", existing["accountId"])])
    }
    if checked.existing == nil || !sameEntries(checked.existing!, comparable, checked.docs, checked.company) {
      try DcBooks.assertUnlocked(checked.company, checked.payment["date"]?.string, checked.existing?["date"]?.string)
    }
    return checked.payment
  }

  // MARK: Saving

  /// `savePayment(input)`: the accounts it posts to, its number, the
  /// documents it pays recalculated, logged. `link`: the person's link to
  /// the company (nil inside another write, where the web reads none):
  /// a cheque the company's rules keep for approvers is refused with
  /// `PmChequeConfirmationRequired`, to be sent for confirmation instead.
  @discardableResult
  public static func savePayment(
    _ ctx: WriteContext, _ input: JSONValue, link: DcLink? = nil, tr: I18n.Translator = .english
  ) throws -> JSONValue {
    let checked = try checkPayment(ctx, input, tr: tr)
    let company = checked.company
    let existing = checked.existing
    let out = checked.direction == "out"
    var asked = checked.payment
    if let existing, existing["method"] == .string("cheque"), checked.payment["method"] == .string("cheque") {
      asked = DcJS.merge(checked.payment, [("accountId", existing["accountId"])])
    }
    try PmConfirm.assertConfirmed(company, link, "payments", existing, asked) { .savePayment(checked.payment) }
    let cheque = WebJS.present(checked.payment["cheque"])
    let fee = checked.payment["fee"]?.double ?? 0
    let companyId = company.dcId
    let template = DcBooks.template(company)
    let accounts = ctx.all("accounts") { $0["companyId"] == .string(companyId) }
    let chequeAccounts = Set(
      ["chequesReceived", "chequesIssued"].compactMap { PmMethods.findAccount(accounts, $0, template: template)?.dcId })
    var accountId: JSONValue = WebJS.present(input["accountId"]) ?? .null
    if cheque != nil {
      accountId = .string(ensureAccount(ctx, company, out ? "chequesIssued" : "chequesReceived").dcId)
      // Whoever can't change what was confirmed on a cheque leaves it booked where it is.
      if let existing, WebJS.truthy(existing["accountId"]), let link,
        PmConfirm.waits(company, link, "payments", existing, DcJS.merge(checked.payment, [("accountId", accountId)]))
      {
        accountId = existing["accountId"] ?? .null
      }
    } else {
      // Leaving the cheque method: the cheques account is not a money account.
      if WebJS.truthy(accountId), let id = accountId.string, chequeAccounts.contains(id) { accountId = .null }
      if !WebJS.truthy(accountId),
        PmMethods.defaultDestination(input.dcText("method"), checked.direction) == "clearing"
      {
        accountId = .string(ensureAccount(ctx, company, "clearing").dcId)
      }
    }

    var feeAccountId = JSONValue.null
    if fee > 0 {
      let wanted = input.dcNonEmpty("feeAccountId")
      let current = ctx.all("accounts") { $0["companyId"] == .string(companyId) }
      if let wanted, current.contains(where: { $0.dcId == wanted }) {
        feeAccountId = .string(wanted)
      } else {
        feeAccountId = .string(ensureAccount(ctx, company, "cardFees").dcId)
      }
    }
    try assertSettledKept(existing, checked.payment, checked.precision, accountId: accountId)

    var fields = WebJS.spread(checked.payment)
    fields["accountId"] = accountId
    fields["feeAccountId"] = feeAccountId
    fields["updatedAt"] = .string(ctx.stamp)
    // A closed period keeps its entries; a change that posts nothing new is fine.
    if existing == nil || !sameEntries(existing!, .object(fields), checked.docs, company) {
      try DcBooks.assertUnlocked(company, fields["date"]?.string, existing?["date"]?.string)
    }
    if WebJS.trim(JSONValue.object(fields).dcText("number")).isEmpty {
      let taken = Set(ctx.all("payments") { $0["companyId"] == .string(companyId) }.map { $0.dcText("number").lowercased() })
      // Payments made have their own series, like bills.
      let key = out ? "payment_made" : "payment"
      let allocated = Numbering.allocateNumber(DcRules.rule(company, key), fields["date"]?.string ?? "") {
        taken.contains($0.lowercased())
      }
      fields["number"] = .string(allocated.number)
      var numbering = WebJS.spread(company["numbering"])
      numbering[key] = allocated.rule.raw
      ctx.put("companies", DcJS.merge(company, [("numbering", .object(numbering))]))
    }
    if existing == nil { fields["createdAt"] = fields["updatedAt"] }
    let payment = JSONValue.object(fields)
    ctx.put("payments", payment)

    var touched = (existing?.dcList("documentIds") ?? []).compactMap(\.string)
    touched += payment.dcList("documentIds").compactMap(\.string)
    if let id = existing?.dcNonEmpty("creditId") { touched.append(id) }
    if let id = payment.dcNonEmpty("creditId") { touched.append(id) }
    DcDocuments.recalculateDocuments(ctx, touched)

    let numbers = payment.dcList("documentIds").compactMap { $0.string.flatMap { ctx.get("documents", $0) } }
      .map { $0.dcText("number") }
    let amount = payment["amount"]?.double ?? 0
    let currency = payment.dcText("currency")
    let vars = [
      "number": payment.dcText("number"),
      "amount": activityMoney(amount, currency, company),
      "documents": numbers.joined(separator: ", "),
    ]
    let money = ["amount": (amount: amount, currency: currency)]
    let text: String
    if existing != nil {
      text = "Payment {number} of {amount} updated"
    } else {
      text = numbers.isEmpty ? "Payment {number} of {amount} recorded" : "Payment {number} of {amount} recorded for {documents}"
    }
    let refs = ActivityRefs(clientId: payment.dcNonEmpty("clientId"), documentId: payment.dcList("documentIds").first?.string)
    ctx.logActivity(
      entity: "payment", entityId: payment.dcId, action: existing != nil ? "updated" : "created",
      message: ActivityMessage(text, vars: vars, money: money), refs: refs)
    if let leaf = checked.printed, checked.spoiled {
      ctx.logActivity(
        entity: "payment", entityId: payment.dcId, action: "cheque_leaf_spoiled",
        message: ActivityMessage(
          "Cheque leaf {number} spoiled: payment {payment} changed after printing",
          vars: ["number": leaf.dcText("number"), "payment": payment.dcText("number")]),
        refs: refs)
    }
    return payment
  }

  /// `formatMoney(amount, currency, company.locale, company.currencyDisplay ?? 'local')`.
  static func activityMoney(_ amount: Double, _ currency: String, _ company: JSONValue) -> String {
    let locale = company.dcNonEmpty("locale") ?? "en-KW"
    let display: Format.CurrencyDisplay = company["currencyDisplay"]?.string == "code" ? .code : .local
    return Format.money(amount, currency: currency, locale: FormatLocale(locale), display: display)
  }

  // MARK: Deleting

  /// `checkDeletable(payment)`: void payments, settled and printed cheques stay on record.
  public static func checkDeletable(_ payment: JSONValue) throws {
    if WebJS.truthy(payment["voided"]) {
      throw WriteFailure("A void payment stays on record and cannot be deleted.")
    }
    if isChequeSettled(payment) {
      throw WriteFailure("This cheque has its own entries now. Mark it returned instead of deleting it.")
    }
    let cheque = payment["cheque"]
    if WebJS.truthy(cheque?["printedAt"]) || !(cheque?["spoiledLeaves"]?.array ?? []).isEmpty {
      throw WriteFailure("Leaves of this cheque were printed. Cancel the cheque instead of deleting it.")
    }
  }

  /// `deletePayment(id)`: with its files; a replacement no longer replaces,
  /// a cashed security cheque is held again, the documents owe again.
  public static func deletePayment(_ ctx: WriteContext, id: String, link: DcLink? = nil) throws {
    guard let payment = ctx.get("payments", id) else { return }
    try checkDeletable(payment)
    let company = ctx.get("companies", payment.dcText("companyId"))
    try PmConfirm.assertConfirmed(company, link, "payments", payment, nil) { .deletePayment(id) }
    if let company { try DcBooks.assertUnlocked(company, payment["date"]?.string) }
    ctx.delete("payments", id)
    for file in ctx.all("attachments", where: { $0["ownerId"] == .string(id) }) { ctx.delete("attachments", file.dcId) }
    // A replacement cheque that is deleted no longer replaces anything.
    if let replacesId = payment["cheque"]?["replacesId"]?.string, !replacesId.isEmpty,
      let replaced = ctx.get("payments", replacesId), replaced["cheque"]?["replacedById"] == .string(id)
    {
      let cheque = DcJS.merge(replaced["cheque"] ?? .null, [("replacedById", .null)])
      ctx.put("payments", DcJS.merge(replaced, [("cheque", cheque), ("updatedAt", .string(ctx.stamp))]))
    }
    // A cashed security cheque whose payment is deleted is held again.
    let companyId = payment.dcText("companyId")
    for security in ctx.all("securityCheques", where: { $0["companyId"] == .string(companyId) && $0["paymentId"] == .string(id) }) {
      ctx.put(
        "securityCheques",
        DcJS.merge(
          security,
          [("status", "held"), ("cashedOn", .null), ("paymentId", .null), ("updatedAt", .string(ctx.stamp))]))
    }
    var touched = payment.dcList("documentIds").compactMap(\.string)
    if let credit = payment.dcNonEmpty("creditId") { touched.append(credit) }
    DcDocuments.recalculateDocuments(ctx, touched)
    ctx.logActivity(
      entity: "payment", entityId: id, action: "deleted",
      message: ActivityMessage("Payment {number} deleted", vars: ["number": payment.dcText("number")]),
      refs: ActivityRefs(clientId: payment.dcNonEmpty("clientId")))
  }

  // MARK: Payment links

  /// `setPaymentLink(documentId, link)`: adds, changes or removes the online
  /// payment link of an invoice or quote (`link` nil removes it).
  public static func setPaymentLink(
    _ ctx: WriteContext, documentId: String, provider: String? = nil, url: String? = nil, expiresAt: String? = nil
  ) throws {
    guard let doc = ctx.get("documents", documentId) else { throw WriteFailure("Document not found.") }
    var value = JSONValue.null
    if let url {
      let text = WebJS.trim(url)
      if !PmMethods.isValidLink(text) { throw WriteFailure("Enter the full link, starting with https://") }
      let expiry = expiresAt.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null
      value = .object(["provider": provider.map(JSONValue.string) ?? .null, "url": .string(text), "expiresAt": expiry])
    }
    ctx.put("documents", DcJS.merge(doc, [("paymentLink", value), ("updatedAt", .string(ctx.stamp))]))
    let number = ["number": doc.dcText("number")]
    ctx.logActivity(
      entity: doc.dcText("type"), entityId: doc.dcId, action: value.isNull ? "payment_link_removed" : "payment_link",
      message: value.isNull
        ? ActivityMessage("Payment link removed from {number}", vars: number)
        : ActivityMessage("Payment link added to {number}", vars: number),
      refs: ActivityRefs(clientId: doc.dcNonEmpty("clientId"), documentId: doc.dcId))
  }
}
