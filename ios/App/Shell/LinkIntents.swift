import Foundation
import MahamKit

/// What a page opened by its web address starts with, as the web's page reads
/// its address when it opens: a new document's `?client=`, a payment's
/// `?client=` and `?method=`, an expense's `?vendor=` (and the app's own
/// `?method=`, as said to the assistant), an item's `?kind=`, a stock
/// entry's `?kind=`, `?from=`, `?to=` and `?item=`, items issued's
/// `?warehouse=` and `?employee=`, landed costs' `?bill=`, a fixed asset's
/// `?source=bill`, a letter's `?employee=`; and the type, department or kind
/// a page opens on (`/templates?type=`, `/people/directory?department=`,
/// `/settings/import?kind=`). The app's own pages hand these over themselves
/// (`NewIntent`, `IwIntent`, …) before they open one; a link followed by its
/// address hands them over here, as its page opens (`ShellRouter`).
@MainActor
enum LinkIntents {
  static func hand(_ given: String) {
    // What an earlier link handed over and no form took (its page was locked
    // or off) must not fill the next new record opened some other way.
    NewIntent.clear()
    IwIntent.clear()
    AwAssetDraft.source = nil
    SuTemplatesPage.opening = nil
    PeDirectoryRequest.shared.department = nil
    SwImportRequest.kind = nil
    let path = Route.pageAddress(given)
    let asked = Route.queryItems(path)
    switch Route(path: path) {
    case .newSalesDocument, .newPurchaseDocument:
      if let client = asked["client"] { NewIntent.start(client: client) }
    case .newPayment:
      if asked["client"] != nil || asked["method"] != nil {
        NewIntent.start(client: asked["client"], method: asked["method"])
      }
    case .newExpense:
      if asked["vendor"] != nil || asked["method"] != nil {
        NewIntent.start(client: asked["vendor"], method: asked["method"])
      }
    case .newProduct:
      // `kind === 'stock' || kind === 'non_stock' ? kind : 'service'`.
      if let kind = asked["kind"], kind == "stock" || kind == "non_stock" { IwIntent.newItem(kind: kind) }
    case .newStockAdjustment:
      if asked["kind"] != nil || asked["from"] != nil || asked["to"] != nil || asked["item"] != nil {
        let kind = asked["kind"].flatMap { IwEntryFormPage.kinds.contains($0) ? $0 : nil } ?? "adjustment"
        IwIntent.entry(kind: kind, from: asked["from"], to: asked["to"], item: asked["item"])
      }
    case .newStockIssue:
      if let warehouse = asked["warehouse"] { IwIntent.issue(warehouse: warehouse) }
      if let employee = asked["employee"] { NewIntent.start(employee: employee) }
    case .newLandedCost:
      if let bill = asked["bill"] { IwIntent.landedCost(bill: bill) }
    case .newAsset:
      if asked["source"] == "bill" { AwAssetDraft.source = "bill" }
    case .newLetter:
      if let employee = asked["employee"] { NewIntent.start(employee: employee) }
    case .templates:
      if let type = asked["type"], ["invoice", "quote", "credit"].contains(type) { SuTemplatesPage.opening = type }
    case .directory:
      // `?department=` with nothing after it is "No department".
      let items = URLComponents(string: Route.query(path))?.queryItems ?? []
      if let department = items.first(where: { $0.name == "department" }) {
        PeDirectoryRequest.shared.department = department.value ?? ""
      }
    case .settings(section: "import"?):
      if let kind = asked["kind"].flatMap(ImportKind.init(rawValue:)) { SwImportRequest.kind = kind }
    default:
      break
    }
  }
}
