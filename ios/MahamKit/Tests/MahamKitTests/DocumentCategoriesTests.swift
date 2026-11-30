import Foundation
import Testing

@testable import MahamKit

/// The bill editor's categories (src/apps/books/pages/purchases/bill-editor.tsx):
/// a line's default category is `roleMap(accounts).expense`, and a stock
/// item's line goes to `stockAccounts(accounts, template).inventory`
/// (`findSpecAccount`, src/lib/accounting/charts.ts).
@Suite("Documents: the bill editor's categories")
struct DocumentCategoriesTests {
  private func account(
    _ id: String, code: String, name: String, type: String, role: String? = nil, archived: Bool = false,
    nameAr: String? = nil
  ) -> JSONValue {
    var record: JSONValue = [
      "id": .string(id), "companyId": "c1", "code": .string(code), "name": .string(name), "type": .string(type),
      "role": role.map(JSONValue.string) ?? .null, "archived": .bool(archived),
    ]
    if let nameAr { record.set("nameAr", .string(nameAr)) }
    return record
  }

  private let kuwait: JSONValue = ["id": "c1", "currency": "KWD", "address": ["country": "KW"]]
  private let generic: JSONValue = ["id": "c1", "currency": "USD", "accounting": ["template": "generic"]]

  @Test func kuwaitChartsFindTheInventoryAccountByItsCode() {
    let accounts = [
      account("a3", code: "1300", name: "Inventory", type: "asset_current"),
      account("a2", code: "1200", name: "Goods for resale", type: "asset_current"),
    ]
    // Without accounting settings the country gives the chart: Kuwait's, by code.
    #expect(DcBooks.purchaseCategories(accounts, company: kuwait).inventory == "a2")
    // Other charts go by name.
    #expect(DcBooks.purchaseCategories(accounts, company: generic).inventory == "a3")
  }

  @Test func accountsWithARoleOrAnotherTypeAreNeverTheInventoryAccount() {
    let accounts = [
      account("a1", code: "1200", name: "Inventory", type: "asset_current", role: "bank"),
      account("a2", code: "1200", name: "Inventory", type: "asset_fixed"),
    ]
    #expect(DcBooks.purchaseCategories(accounts, company: kuwait).inventory == nil)
  }

  @Test func theInventoryAccountIsFoundByArabicNameThenByWords() {
    let arabic = [
      account("a1", code: "1410", name: "Merchandise", type: "asset_current", nameAr: "المخزون"),
      account("a2", code: "1420", name: "Stock in transit", type: "asset_current"),
    ]
    #expect(DcBooks.purchaseCategories(arabic, company: generic).inventory == "a1")
    let words = [
      account("a1", code: "1100", name: "Prepaid rent", type: "asset_current"),
      account("a2", code: "1420", name: "Stock in transit", type: "asset_current"),
    ]
    #expect(DcBooks.purchaseCategories(words, company: generic).inventory == "a2")
  }

  @Test func activeAccountsComeFirstThenTheWebsOrderOfIds() {
    // Read in the order of their ids, whatever order they come in.
    let accounts = [
      account("e3", code: "6000", name: "General expenses", type: "expense", role: "expense"),
      account("e1", code: "6001", name: "Old expenses", type: "expense", role: "expense", archived: true),
      account("e2", code: "6002", name: "Expenses", type: "expense", role: "expense"),
      account("i2", code: "1200", name: "Inventory", type: "asset_current"),
      account("i1", code: "1200", name: "Inventory (old)", type: "asset_current", archived: true),
    ]
    let found = DcBooks.purchaseCategories(accounts, company: kuwait)
    #expect(found.expense == "e2")
    #expect(found.inventory == "i2")
    #expect(DcBooks.purchaseCategories([], company: nil) == DcBooks.PurchaseCategories(expense: nil, inventory: nil))
  }
}
