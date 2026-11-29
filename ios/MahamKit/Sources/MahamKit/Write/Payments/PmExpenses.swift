import Foundation

/// The port of the web's expense writes (src/db/purchases.ts): saving
/// (numbered from the company's rule), deleting with their receipts.
public enum PmExpenses {
  /// `isVendor(contact)`.
  public static func isVendor(_ contact: JSONValue) -> Bool { contact["isVendor"] == .bool(true) }

  /// `createExpense(companyId, overrides)`: takes the next id.
  public static func createExpense(_ ctx: WriteContext, companyId: String, _ overrides: DcPatch = []) -> JSONValue {
    let stamp = JSONValue.string(ctx.stamp)
    var fields: [String: JSONValue] = [
      "id": .string(ctx.newId()), "companyId": .string(companyId), "number": "", "date": .string(ctx.today),
      "vendorId": .null, "accountId": "", "description": "", "amount": 0, "taxes": [], "currency": "",
      "paidFromAccountId": .null, "reference": "", "notes": "", "createdAt": stamp, "updatedAt": stamp,
    ]
    DcJS.apply(&fields, overrides)
    return .object(fields)
  }

  /// `saveExpense(input)`: needs an amount and a category of the company;
  /// numbered when it has no number. Returns it as stored.
  @discardableResult
  public static func saveExpense(_ ctx: WriteContext, _ input: JSONValue) throws -> JSONValue {
    guard let company = ctx.get("companies", input.dcText("companyId")) else { throw WriteFailure("Company not found") }
    let existing = ctx.get("expenses", input.dcId)
    try DcBooks.assertUnlocked(company, input["date"]?.string, existing?["date"]?.string)
    let currency = WebJS.truthy(input["currency"]) ? input.dcText("currency") : company.dcText("currency")
    let amount = DcJS.round(DcJS.dec(input["amount"]), Money.precision(currency))
    if !(amount > 0) { throw WriteFailure("Enter the amount paid.") }
    let account = input.dcNonEmpty("accountId").flatMap { ctx.get("accounts", $0) }
    guard let account, account["companyId"] == company["id"] else { throw WriteFailure("Choose a category.") }
    _ = account

    var expense = WebJS.spread(input)
    expense["currency"] = .string(currency)
    expense["amount"] = .number(amount)
    expense["number"] = .string(WebJS.trim(input.dcText("number")))
    expense["updatedAt"] = .string(ctx.stamp)
    // Who was paid, when it isn't a vendor: kept only with a name, never beside a vendor.
    let payee = input["payee"]?.string.map(WebJS.trim) ?? ""
    if !payee.isEmpty && !WebJS.truthy(input["vendorId"]) {
      expense["payee"] = .string(payee)
    } else {
      expense.removeValue(forKey: "payee")
    }
    if (expense["number"]?.string ?? "").isEmpty {
      let companyId = company.dcId
      let id = input.dcId
      let taken = Set(
        ctx.all("expenses") { $0["companyId"] == .string(companyId) && $0.dcId != id }.map { $0.dcText("number").lowercased() })
      let allocated = Numbering.allocateNumber(DcRules.rule(company, "expense"), expense["date"]?.string ?? "") {
        taken.contains($0.lowercased())
      }
      expense["number"] = .string(allocated.number)
      var numbering = WebJS.spread(company["numbering"])
      numbering["expense"] = allocated.rule.raw
      ctx.put("companies", DcJS.merge(company, [("numbering", .object(numbering))]))
    }
    if existing == nil { expense["createdAt"] = expense["updatedAt"] }
    let saved = JSONValue.object(expense)
    ctx.put("expenses", saved)
    let number = saved.dcText("number")
    ctx.logActivity(
      entity: "expense", entityId: saved.dcId, action: existing != nil ? "updated" : "created",
      message: ActivityMessage(
        existing != nil ? "Expense {number} of {amount} updated" : "Expense {number} of {amount} recorded",
        vars: ["number": number, "amount": AwBooks.activityMoney(amount, currency, company["locale"]?.string)],
        money: ["amount": (amount: amount, currency: currency)]))
    return saved
  }

  /// `deleteExpense(id)`: with its receipts, in an open period.
  public static func deleteExpense(_ ctx: WriteContext, id: String) throws {
    guard let expense = ctx.get("expenses", id) else { return }
    if let company = ctx.get("companies", expense.dcText("companyId")) {
      try DcBooks.assertUnlocked(company, expense["date"]?.string)
    }
    for file in ctx.all("attachments", where: { $0["ownerId"] == .string(id) }) { ctx.delete("attachments", file.dcId) }
    ctx.delete("expenses", id)
    ctx.logActivity(
      entity: "expense", entityId: id, action: "deleted",
      message: ActivityMessage("Expense {number} deleted", vars: ["number": expense.dcText("number")]))
  }
}
