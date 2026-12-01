import Foundation

/// The read-only lines of Settings → Accounting (src/pages/settings/accounting.tsx).
public enum AccountingSettings {
  /// `ROLE_LABELS`: the automatic postings listed under Chart of accounts,
  /// in the website's order, with its words for each.
  public static let postingRoles: [(role: String, label: String)] = [
    ("receivable", "Money owed by clients"),
    ("payable", "Money owed to vendors"),
    ("bank", "Payments in and out (default)"),
    ("cash", "Cash payments"),
    ("credit_card", "Company card"),
    ("sales", "Sales (unless a product says otherwise)"),
    ("charges", "Delivery and other charges"),
    ("expense", "Purchases (unless a bill line says otherwise)"),
    ("output_tax", "Tax charged on sales"),
    ("input_tax", "Tax paid on purchases"),
    ("tax_settlement", "VAT owed to (or due from) the tax office"),
    ("fx", "Exchange gains and losses"),
    ("capital", "Owner or share capital"),
    ("retained_earnings", "Retained earnings"),
  ]

  /// Each automatic posting with the account it uses (`roleMap(accounts)`,
  /// active accounts first); nil where no account has the role.
  public static func postingAccounts(_ accounts: [JSONValue]) -> [(label: String, account: JSONValue?)] {
    let roles = DcBooks.roleMap(accounts)
    var byId: [String: JSONValue] = [:]
    for account in accounts where byId[account.dcId] == nil { byId[account.dcId] = account }
    return postingRoles.map { posting in (posting.label, roles[posting.role].flatMap { byId[$0] }) }
  }

  /// "Current financial year: {from} – {to}": the financial year `date` is in.
  public static func currentYear(_ date: String, _ end: FiscalYearEnd) -> (from: String, to: String) {
    (BooksOverview.fiscalYearStart(date, end), BooksOverview.fiscalYearEnd(date, end))
  }
}
