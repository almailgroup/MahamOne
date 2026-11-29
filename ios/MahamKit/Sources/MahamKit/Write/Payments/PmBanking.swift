import Foundation

/// What a statement line becomes when the books don't have it yet, of the
/// kinds ported here (`CreateAction`'s document and expense; the transfer
/// and the journal are `AwBanking.createFromLine`).
public enum PmCreateAction: Sendable, Equatable {
  /// A payment of an invoice (money in) or a bill (money out), by bank transfer.
  case document(documentId: String)
  /// An expense paid from the account (money out).
  case expense(accountId: String, taxes: JSONValue = .array([]), vendorId: String? = nil)
}

/// The port of `createFromTransaction(id, action)` of src/db/banking.ts for
/// a document's payment and an expense: the statement line recorded in the
/// books and matched to what was made.
public enum PmBanking {
  /// `createFromTransaction(id, action)`. `link`: the person's link (the
  /// payment is saved outside another write on the web).
  @discardableResult
  public static func createFromLine(
    _ ctx: WriteContext, id: String, action: PmCreateAction, link: DcLink? = nil, tr: I18n.Translator = .english
  ) throws -> JSONValue {
    guard let line = ctx.get("bankTransactions", id) else { throw WriteFailure("Statement line not found.") }
    guard let company = ctx.get("companies", line.dcText("companyId")) else { throw WriteFailure("Company not found") }
    let lineAmount = line["amount"]?.double ?? 0
    let amount = abs(lineAmount)
    let reference = line.dcText("reference")
    let memo = reference.isEmpty ? line.dcText("description") : reference
    let found: JSONValue
    switch action {
    case .document(let documentId):
      guard let doc = ctx.get("documents", documentId), doc["companyId"] == company["id"] else {
        throw WriteFailure("Document not found.")
      }
      let out = doc["type"] == .string("bill")
      if out != (lineAmount < 0) {
        throw WriteFailure(out ? "Bills are paid with money going out." : "Invoices are paid with money coming in.")
      }
      let balance = doc["totals"]?["balance"]?.double ?? 0
      let payment = try PmPayments.savePayment(
        ctx,
        PmPayments.createPayment(
          ctx, companyId: company.dcId,
          [
            ("direction", .string(out ? "out" : "in")), ("clientId", doc["clientId"]), ("date", line["date"]),
            ("amount", .number(amount)), ("currency", company["currency"]), ("accountId", line["accountId"]),
            ("method", "bank_transfer"), ("reference", .string(WebJS.prefix(memo, 120))),
            ("allocations", [["documentId": doc["id"] ?? .null, "amount": .number(min(amount, max(0, balance)))]]),
          ]), link: link, tr: tr)
      found = AwBanking.match(source: "payment", id: payment.dcId)
    case .expense(let accountId, let taxes, let vendorId):
      if lineAmount >= 0 { throw WriteFailure("An expense is money going out.") }
      let expense = try PmExpenses.saveExpense(
        ctx,
        PmExpenses.createExpense(
          ctx, companyId: company.dcId,
          [
            ("date", line["date"]), ("accountId", .string(accountId)),
            ("description", .string(WebJS.prefix(line.dcText("description"), 200))), ("amount", .number(amount)),
            ("taxes", taxes), ("currency", company["currency"]), ("paidFromAccountId", line["accountId"]),
            ("vendorId", vendorId.map(JSONValue.string) ?? .null), ("reference", line["reference"]),
          ]))
      found = AwBanking.match(source: "expense", id: expense.dcId)
    }
    // setMatch(id, match): matched, not ignored.
    guard let current = ctx.get("bankTransactions", line.dcId) else { throw WriteFailure("Statement line not found.") }
    ctx.put(
      "bankTransactions",
      DcJS.merge(current, [("match", found), ("ignored", .bool(false)), ("updatedAt", .string(ctx.stamp))]))
    return found
  }
}
