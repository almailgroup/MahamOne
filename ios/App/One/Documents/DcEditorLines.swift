import MahamKit
import SwiftUI
import UIKit

// The editor's lines (`LineItemsEditor` for sales documents, the bill
// editor's lines for purchases), its totals (`TotalsPanel`) and the tax
// picker (`TaxSelect`).

/// What the lines need to know of the document and the company.
struct DcLineContext {
  let type: DocType
  let products: [ComboOption]
  let taxRates: [JSONValue]
  let showTaxes: Bool
  let showArabic: Bool
  let currency: String
  let categories: [ComboOption]
  let defaultAccount: String?
  /// The account stock items always post to (`inventoryAccount`): their lines take it and keep it.
  let inventoryAccount: String?
  let language: String
  /// Every line of the document, so lines of the same item count together in the stock hint.
  var lines: [JSONValue] = []
  /// The company's stock (`useInventory`), for the stock hint under a stock item's line.
  var stock: DcStock?
}

/// What the stock hint reads (`InventoryData`): stock items, warehouses
/// (the default first), movements and levels.
struct DcStock {
  let stockItems: [String: JSONValue]
  let warehouses: [JSONValue]
  let defaultWarehouse: JSONValue?
  let levels: [String: InvStockLevel]
  /// The company's stock movements by the document line they belong to.
  let movementsByLine: [String: [JSONValue]]
  /// Lines may use sub-warehouses (`!warehouseAccess.offered || warehouseAccess.manages`).
  let subWarehouses: Bool

  /// What comes from the records alone, worked out once while they stay as they are (the
  /// editor's lines read it at each keystroke).
  private struct Records {
    let stockItems: [String: JSONValue]
    let warehouses: [JSONValue]
    let levels: [String: InvStockLevel]
    let movementsByLine: [String: [JSONValue]]

    @MainActor
    init(_ one: OneData) {
      let companyId = one.company?.rid ?? ""
      let products = one.records(.products).filter { $0.str("companyId") == companyId }
      var items: [String: JSONValue] = [:]
      // `isStockItem`: an item whose stock is tracked.
      for product in products where product.str("kind") == "stock" { items[product.rid] = product }
      stockItems = items
      warehouses = one.records(.warehouses).filter { $0.str("companyId") == companyId }.sorted { a, b in
        let defaults = (a.flag("isDefault") ? 1 : 0, b.flag("isDefault") ? 1 : 0)
        if defaults.0 != defaults.1 { return defaults.0 > defaults.1 }
        let archived = (a.flag("archived") ? 1 : 0, b.flag("archived") ? 1 : 0)
        if archived.0 != archived.1 { return archived.0 < archived.1 }
        return localName(a).localizedCompare(localName(b)) == .orderedAscending
      }
      let movements = one.records(.stockMovements).filter { $0.str("companyId") == companyId }
      levels = InvStock.levels(movements, precision: Money.precision(one.company?.str("currency") ?? "KWD"))
      movementsByLine = Dictionary(grouping: movements) { $0.str("lineId") }
    }
  }

  @MainActor
  init(_ model: AppModel) {
    let one = model.one
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    let records = one.memo("dc.stock|\(language)") { Records(one) }
    stockItems = records.stockItems
    warehouses = records.warehouses
    defaultWarehouse = warehouses.first { $0.flag("isDefault") && !$0.flag("archived") }
    levels = records.levels
    movementsByLine = records.movementsByLine
    let link = IwSave.link(model)
    subWarehouses = !IwStockIssues.issuesOffered(link) || IwStockIssues.managesWarehouses(link)
  }

  /// `lineWarehouse(inventory, line)`: its own when it still exists, else the default one.
  func warehouse(of line: JSONValue) -> String? {
    let own = warehouses.first { $0.rid == line.str("warehouseId") && !$0.flag("archived") }
    return own?.rid ?? defaultWarehouse?.rid
  }

  /// `availableFor`: what is in the warehouse plus what this line had already taken out.
  func available(_ line: JSONValue, warehouse: String?) -> Double {
    let level = levels[line.str("productId")]
    var own = Decimal(0)
    for m in movementsByLine[line.rid] ?? []
    where m.str("productId") == line.str("productId")
      && m.text("warehouseId") == warehouse
      && (m.str("sourceType") == "invoice" || m.str("sourceType") == "vendor_credit")
    {
      own += Money.dec(m.num("quantity"))
    }
    return Money.toNumber(Money.dec(InvStock.onHand(level, warehouse: warehouse)) - own)
  }
}

struct DcLinesCard: View {
  let type: DocType
  @Binding var doc: JSONValue
  @Binding var errors: [String: String]
  let result: DcCalcResult
  let defaultTaxes: [JSONValue]
  /// A recurring invoice's: each date placeholder with what it gives on the
  /// next invoice (`datePlaceholderExamples`), said under the title.
  var placeholders: [(token: String, example: String)] = []
  /// The items have no document language (a recurring invoice's
  /// `LineItemsEditor` without one): the Arabic name always shows, and a
  /// picked item brings its English description.
  var withoutLanguage = false
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let context = lineContext
    let rows = DcIndexed.list(doc.list("items"))
    let itemCount = rows.filter { $0.record.str("kind") != "heading" }.count
    Card {
      if placeholders.isEmpty {
        CardHeader(type.isPurchase ? t("Lines") : t("Items"), description: description)
      } else {
        DcPlaceholdersHeader(title: t("Items"), examples: placeholders)
      }
      if let error = errors["items"] {
        Text(error)
          .font(.web(14))
          .foregroundStyle(palette[.red(600)])
          .padding(.horizontal, 16)
          .padding(.top, 12)
      }
      VStack(spacing: 12) {
        ForEach(rows) { row in
          DcLineCard(
            context: context, line: $doc.dcLine(row.record.rid), index: row.index, count: rows.count,
            itemCount: itemCount, net: row.index < result.lines.count ? result.lines[row.index].net : 0,
            onChange: { errors["items"] = nil },
            onMove: { delta in move(row.index, delta) },
            onDuplicate: { duplicate(row.index) },
            onHeading: { insertHeading(row.index) },
            onRemove: { remove(row.index) })
        }
      }
      .padding(16)
      FlowLayout(spacing: 8, lineSpacing: 8) {
        if type.isPurchase {
          WebButton(t("Add line"), icon: .plus, variant: .outline, size: .sm) { addPurchaseLine(context) }
        } else {
          WebButton(t("Add item"), icon: .plus, variant: .outline, size: .sm) { addItem() }
          WebButton(t("Add section heading"), icon: .heading, variant: .ghost, size: .sm) {
            setItems(doc.list("items") + [DcDocuments.newHeading(id: MahamKit.shortId())])
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 16)
    }
    // Any change to the lines clears "Add at least one item." (the web's `onChange` of the lines).
    .onChange(of: doc.list("items")) { _, _ in errors["items"] = nil }
  }

  private var description: String {
    switch type {
    case .purchaseOrder: t("What you are ordering. The categories carry over to the bill.")
    case .bill, .vendorCredit: t("Each line goes to an expense or asset account in your books.")
    default: t("Type to search your products & services.")
    }
  }

  private var lineContext: DcLineContext {
    let one = model.one
    let company = one.company
    let items = doc.list("items")
    let lineTaxes = company?.obj("defaults")?.flag("lineTaxes") ?? false
    let contact = one.record(.clients, doc.str("clientId"))
    let language = withoutLanguage ? "" : contact?.text("language") ?? company?.str("language") ?? ""
    let arabicDocument = withoutLanguage || language.isEmpty || language == "ar" || language == "ar-en"
    let anyArabic = items.contains { !($0.text("nameAr") ?? "").isEmpty }
    let companyId = company?.rid ?? ""
    // `roleMap(accounts).expense` and the inventory account, as the bill editor finds them.
    let accounts = DcBooks.purchaseCategories(
      one.records(.accounts).filter { $0.str("companyId") == companyId }, company: company)
    let keep = items.map { $0.str("accountId") } + [accounts.inventory].compactMap { $0 }
    return DcLineContext(
      type: type, products: DcOptions.products(one, format: one.format, purchase: type.isPurchase),
      taxRates: one.records(.taxRates).filter { $0.str("companyId") == companyId },
      showTaxes: type.isPurchase || lineTaxes || items.contains { !$0.list("taxes").isEmpty },
      showArabic: type.isPurchase ? type == .purchaseOrder : (arabicDocument || anyArabic),
      currency: doc.text("currency") ?? company?.str("currency") ?? "KWD",
      categories: type.isPurchase ? DcOptions.categories(one, keep: keep) : [],
      defaultAccount: accounts.expense, inventoryAccount: accounts.inventory, language: language, lines: items,
      stock: DcStock(model))
  }

  private func setItems(_ items: [JSONValue]) {
    doc.set("items", .array(items))
    errors["items"] = nil
  }

  private func addItem() {
    let lineTaxes = model.one.company?.obj("defaults")?.flag("lineTaxes") ?? false
    setItems(doc.list("items") + [DcDocuments.newLine(id: MahamKit.shortId(), taxes: lineTaxes ? defaultTaxes : [])])
  }

  /// A new line takes the taxes and the category of the one above it
  /// (`accountId ?? defaultAccount`: a line without one, or with none, gets
  /// the expense account, "" when the chart has none).
  private func addPurchaseLine(_ context: DcLineContext) {
    let lines = doc.list("items").filter { $0.str("kind") == "item" }
    let last = lines.last
    let taxes = last?.list("taxes") ?? defaultTaxes
    var line = DcDocuments.newLine(id: MahamKit.shortId(), taxes: taxes)
    let above = last?["accountId"].flatMap { $0.isNull ? nil : $0 }
    line.set("accountId", above ?? .string(context.defaultAccount ?? ""))
    setItems(doc.list("items") + [line])
  }

  private func move(_ index: Int, _ delta: Int) {
    var items = doc.list("items")
    let target = index + delta
    guard items.indices.contains(index), items.indices.contains(target) else { return }
    items.swapAt(index, target)
    setItems(items)
  }

  private func duplicate(_ index: Int) {
    var items = doc.list("items")
    guard items.indices.contains(index) else { return }
    var copy = items[index]
    copy.set("id", .string(MahamKit.shortId()))
    items.insert(copy, at: index + 1)
    setItems(items)
  }

  private func insertHeading(_ index: Int) {
    var items = doc.list("items")
    items.insert(DcDocuments.newHeading(id: MahamKit.shortId()), at: min(index, items.count))
    setItems(items)
  }

  private func remove(_ index: Int) {
    var items = doc.list("items")
    guard items.indices.contains(index) else { return }
    items.remove(at: index)
    setItems(items)
  }
}

/// One line: a heading's name, or an item's name, product, quantity, unit,
/// price, discount, taxes and amount, with its menu.
struct DcLineCard: View {
  let context: DcLineContext
  @Binding var line: JSONValue
  let index: Int
  let count: Int
  let itemCount: Int
  let net: Double
  let onChange: () -> Void
  let onMove: (Int) -> Void
  let onDuplicate: () -> Void
  let onHeading: () -> Void
  let onRemove: () -> Void
  /// The name is being typed in: the products it matches show under it.
  @State private var naming = false
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    VStack(alignment: .leading, spacing: 12) {
      if line.str("kind") == "heading" {
        headingFields
      } else if context.type.isPurchase {
        purchaseFields
      } else {
        itemFields
      }
    }
    .padding(12)
    .background(palette.surface, in: shape)
    .overlay { shape.stroke(palette.slate(200), lineWidth: 1) }
  }

  // MARK: Parts

  private var headingFields: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 8) {
        TextInput(text: $line.dcString("name"), placeholder: t("Section heading, e.g. “Print production”"))
        menu
      }
      if context.showArabic {
        DcTextField(text: $line.dcString("nameAr"), placeholder: t("Heading in Arabic"))
      }
      DcTextField(text: $line.dcString("description"), placeholder: t("Optional note"))
    }
  }

  private var itemFields: some View {
    let priced = context.type.priced
    return VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 8) {
        nameInput
        menu
      }
      if naming { nameSuggestions }
      if !context.products.isEmpty {
        Combobox(
          selection: productBinding, options: context.products, placeholder: t("Products & services"),
          searchPlaceholder: t("Item name or search products…"),
          recent: { RecentChoices.products(model.one, purchase: context.type.isPurchase) })
      }
      stockHint(use: context.type == .credit ? "receive" : "sell")
      if context.showArabic {
        DcTextField(text: $line.dcString("nameAr"), placeholder: t("Name in Arabic (optional)"))
      }
      DcTextArea(text: $line.dcString("description"), placeholder: t("Description (optional)"), lines: 1)
      // Goods sold: their condition and serial number; a delivery note always takes the serial number.
      if !priced {
        miniField(t("Serial no.")) { serialInput }
        if line["condition"] != nil { miniField(t("Condition")) { conditionSelect } }
      } else if hasGoodsDetails {
        HStack(alignment: .top, spacing: 8) {
          miniField(t("Condition")) { conditionSelect }
          miniField(t("Serial no.")) { serialInput }
        }
      }
      HStack(alignment: .top, spacing: 8) {
        miniField(t("Qty")) { DcAmountField(value: quantityBinding, minusKey: true) }
        miniField(t("Unit")) { DcTextField(text: unitBinding, placeholder: t("pcs, hrs…")) }
      }
      if priced {
        HStack(alignment: .top, spacing: 8) {
          miniField(t("Price")) { DcAmountField(value: priceBinding, minusKey: true) }
          miniField(t("Discount")) { discountField }
        }
        if context.showTaxes {
          miniField(t("Tax")) { DcTaxPicker(taxes: $line.dcTaxes, rates: context.taxRates) }
        }
        amountRow
      }
    }
  }

  private var purchaseFields: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 8) {
        miniField(t("Category")) {
          // Stock items always post to inventory: their category is shown and can't be changed.
          Combobox(
            selection: accountBinding, options: context.categories, placeholder: t("Choose a category…"),
            searchPlaceholder: t("Search accounts…"), recent: { RecentChoices.categories(model.one) })
          .disabled(isStock(line.str("productId")))
        }
        WebButton(icon: .trash2, label: t("Remove line {number}", ["number": String(index + 1)])) { onRemove() }
          .disabled(itemCount <= 1)
      }
      miniField(t("Description")) { nameInput }
      if naming { nameSuggestions }
      if !context.products.isEmpty {
        Combobox(
          selection: productBinding, options: context.products, placeholder: t("Products & services"),
          searchPlaceholder: t("Item name or search products…"),
          recent: { RecentChoices.products(model.one, purchase: context.type.isPurchase) })
      }
      if context.showArabic {
        DcTextField(text: $line.dcString("nameAr"), placeholder: t("Name in Arabic (optional)"))
      }
      stockHint(use: context.type == .bill ? "receive" : "sell")
      HStack(alignment: .top, spacing: 8) {
        miniField(t("Qty")) { DcAmountField(value: quantityBinding, minusKey: true) }
        miniField(t("Price")) { DcAmountField(value: priceBinding, minusKey: true) }
      }
      miniField(t("Tax")) { DcTaxPicker(taxes: $line.dcTaxes, rates: context.taxRates) }
      amountRow
    }
  }

  /// `StockLineHint`: stock on hand under a stock item's line, the warehouse it
  /// uses ("from" when selling, "into" when receiving), and a warning when short.
  @ViewBuilder
  private func stockHint(use: String) -> some View {
    if let stock = context.stock, stock.stockItems[line.str("productId")] != nil {
      let product = stock.stockItems[line.str("productId")]
      let warehouse = stock.warehouse(of: line)
      let choices = stock.warehouses.filter {
        !$0.flag("archived") && (stock.subWarehouses || $0.text("parentId") == nil || $0.rid == warehouse)
      }
      let available = stock.available(line, warehouse: warehouse)
      let requested = context.lines
        .filter {
          $0.str("kind") == "item" && $0.str("productId") == line.str("productId") && stock.warehouse(of: $0) == warehouse
        }
        .reduce(Decimal(0)) { $0 + Money.dec($1.num("quantity")) }
      let short = use == "sell" && Money.toNumber(requested) > available
      let unit = product?.str("unit") ?? ""
      let quantity = model.one.format.quantity(available) + (unit.isEmpty ? "" : " \(unit)")
      FlowLayout(spacing: 8, lineSpacing: 4) {
        HStack(spacing: 4) {
          IconView(short ? .triangleAlert : .boxes, size: 14)
          Text(short ? t("Only {quantity} in stock", ["quantity": quantity]) : t("{quantity} in stock", ["quantity": quantity]))
        }
        .font(.web(12, short ? .medium : .regular))
        .foregroundStyle(short ? palette[.amber(700)] : palette.slate(500))
        if choices.count > 1 {
          HStack(spacing: 4) {
            Text(use == "sell" ? t("from") : t("into")).font(.web(12)).foregroundStyle(palette.slate(500))
            Menu {
              Picker(t("Warehouse"), selection: Binding(
                get: { warehouse ?? "" },
                set: { chosen in
                  Haptics.play(.selection)
                  line.set("warehouseId", chosen == stock.defaultWarehouse?.rid ? .null : .string(chosen))
                })
              ) {
                ForEach(choices.map(Rec.init)) { record in
                  Text(localName(record.raw)).tag(record.raw.rid)
                }
              }
            } label: {
              HStack(spacing: 2) {
                Text(choices.first { $0.rid == warehouse }.map { localName($0) } ?? "")
                  .font(.web(12, .medium))
                  .foregroundStyle(palette.slate(700))
                IconView(.chevronDown, size: 12).foregroundStyle(palette.slate(500))
              }
              .frame(minHeight: 32)
            }
            .accessibilityLabel(Text(t("Warehouse")))
          }
        }
      }
    }
  }

  private var amountRow: some View {
    HStack {
      Text(t("Amount")).font(.web(12, .medium)).foregroundStyle(palette.slate(500))
      Spacer(minLength: 8)
      Text(model.one.format.money(net, context.currency))
        .font(.web(14, .semibold, tabular: true))
        .foregroundStyle(palette.slate(900))
        .environment(\.layoutDirection, .leftToRight)
    }
  }

  private func miniField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label).font(.web(12, .medium)).foregroundStyle(palette.slate(500))
      // Names the control for VoiceOver, as a `Field`'s label does.
      content().environment(\.fieldLabel, label)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var discountField: some View {
    let percent = line.str("discountType") != "amount"
    let symbol = Format.currencySymbol(context.currency, locale: model.one.format.locale)
    return HStack(spacing: 4) {
      DcAmountField(value: $line.dcDouble("discount"), allowNegative: false)
      Button {
        Haptics.play(.selection)
        line.set("discountType", .string(percent ? "amount" : "percent"))
      } label: {
        Text(percent ? "%" : symbol)
          .font(.web(12, .semibold))
          .foregroundStyle(palette.slate(600))
          .frame(minWidth: 44, minHeight: 44)
          .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(percent ? t("Switch to a fixed amount") : t("Switch to a percentage")))
    }
  }

  private var menu: some View {
    DropdownMenu(name: t("Line {number} actions", ["number": String(index + 1)])) {
      IconView(.moreHorizontal, size: 16).foregroundStyle(palette.slate(600))
    } items: {
      DropdownItem(t("Move up"), icon: .arrowUp) {
        Haptics.play(.drop)
        onMove(-1)
      }
        .disabled(index == 0)
      DropdownItem(t("Move down"), icon: .arrowDown) {
        Haptics.play(.drop)
        onMove(1)
      }
        .disabled(index >= count - 1)
      DropdownItem(t("Duplicate"), icon: .copy) { onDuplicate() }
      DropdownItem(t("Insert heading above"), icon: .heading) { onHeading() }
      if line.str("kind") != "heading" && !context.type.isPurchase {
        DropdownItem(goodsDetailsLabel, icon: .listPlus) { toggleGoodsDetails() }
      }
      DropdownSeparator()
      DropdownItem(t("Remove"), icon: .trash2, danger: true) { onRemove() }
    }
  }

  // MARK: Bindings

  // MARK: Item suggestions (`ItemNameInput`)

  private var nameInput: some View {
    TextInput(
      text: nameBinding, placeholder: t("Item name or search products…"),
      onSubmit: pickScanned, onFocusChange: { naming = $0 })
  }

  /// The products the typed name matches, as the web's list under the name.
  private var suggestions: [JSONValue] {
    // A picked product's line shows none until its name is typed over.
    guard line.str("productId").isEmpty else { return [] }
    return DcItemSuggestions.matches(model.one.records(.products), typed: line.str("name"))
  }

  @ViewBuilder
  private var nameSuggestions: some View {
    let matches = suggestions
    if !matches.isEmpty {
      let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
      VStack(alignment: .leading, spacing: 0) {
        Text(t("Products & services"))
          .font(.web(12, .medium))
          .foregroundStyle(palette.slate(500))
          .padding(.horizontal, 10)
          .padding(.top, 6)
          .padding(.bottom, 4)
        ForEach(matches, id: \.rid) { product in
          Button {
            productBinding.wrappedValue = product.rid
          } label: {
            DcItemSuggestionRow(product: product, price: suggestionPrice(product), stock: suggestionStock(product))
          }
          .buttonStyle(.plain)
        }
      }
      .padding(4)
      .background(palette.surface, in: shape)
      .overlay { shape.stroke(palette.slate(200), lineWidth: 1) }
      .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
    }
  }

  /// The price shown: bills show the cost price.
  private func suggestionPrice(_ product: JSONValue) -> String {
    let format = model.one.format
    let amount = context.type.isPurchase ? product.num("costPrice") : product.num("unitPrice")
    return Format.isolateAmount(
      // `formatUnitPrice(amount, doc.currency, locale)`: in the document's currency, as a code.
      Format.unitPrice(amount, currency: context.currency, locale: format.locale),
      locale: format.locale)
  }

  /// `StockSuggestion`: "12 pcs in stock" under a stock item, when the company keeps stock.
  private func suggestionStock(_ product: JSONValue) -> (text: String, inStock: Bool)? {
    guard let stock = context.stock, product.str("kind") == "stock" else { return nil }
    let quantity = stock.levels[product.rid]?.quantity ?? 0
    let unit = product.str("unit")
    let shown = model.one.format.quantity(quantity) + (unit.isEmpty ? "" : " \(unit)")
    return (t("{quantity} in stock", ["quantity": shown]), quantity > 0)
  }

  /// Return after a scanner types a code in: the item whose code or barcode
  /// it is, as the web's Enter picks the first suggestion (those come first).
  private func pickScanned() {
    let typed = SwText.trim(line.str("name")).lowercased()
    guard !typed.isEmpty, let first = suggestions.first, DcItemSuggestions.isCode(first, typed) else { return }
    productBinding.wrappedValue = first.rid
  }

  /// A unit typed over is the list's only when it names one of them
  /// (`matchUnit`), so the document prints that unit's name in its language.
  private var unitBinding: Binding<String> {
    Binding<String>(
      get: { line.str("unit") },
      set: { unit in
        var next = line
        next.set("unit", .string(unit))
        let company = model.one.company
        let listed = company?["items"]?["units"]?.bool == true ? Units.matchUnit(unit, company) : nil
        next.set("unitId", listed.map(JSONValue.string))
        line = next
        onChange()
      })
  }

  /// Typed over a product: the line is a plain one again (over a stock item
  /// on a bill: a plain expense, `accountId: defaultAccount`).
  private var nameBinding: Binding<String> {
    Binding<String>(
      get: { line.str("name") },
      set: { name in
        var next = line
        next.set("name", .string(name))
        if next.str("productId") != "" {
          next.set("productId", .null)
          next.set("sku", nil)
          if context.type.isPurchase, isStock(line.str("productId")) {
            next.set("accountId", .string(context.defaultAccount ?? ""))
          }
        }
        line = next
        onChange()
      })
  }

  // MARK: Condition and serial number

  /// `hasGoodsDetails`: lines selling goods can carry their condition and serial number.
  private var hasGoodsDetails: Bool {
    line["condition"] != nil || (context.type.priced && line["serialNumber"] != nil)
  }

  private var goodsDetailsLabel: String {
    context.type.priced
      ? (hasGoodsDetails ? t("Remove condition and serial no.") : t("Add condition and serial no."))
      : (hasGoodsDetails ? t("Remove condition") : t("Add condition"))
  }

  private func toggleGoodsDetails() {
    if hasGoodsDetails {
      line.set("condition", nil)
      if context.type.priced { line.set("serialNumber", nil) }
    } else {
      line.set("condition", .null)
      line.set("serialNumber", .string(line.str("serialNumber")))
    }
    onChange()
  }

  private var serialInput: some View {
    TextInput(text: $line.dcString("serialNumber"), placeholder: t("Serial or IMEI number"))
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityLabel(Text(t("Item {number} serial number", ["number": String(index + 1)])))
  }

  private var conditionSelect: some View {
    Select(
      selection: Binding(
        get: { line["condition"]?.string ?? "" },
        set: { line.set("condition", $0.isEmpty ? .null : .string($0)) }),
      options: [SelectOption("", t("Not shown")), SelectOption("new", t("New")), SelectOption("used", t("Used"))])
    .accessibilityLabel(Text(t("Item {number} condition", ["number": String(index + 1)])))
  }

  private var quantityBinding: Binding<Double> {
    Binding<Double>(get: { line.num("quantity") }, set: { line.set("quantity", .number($0)) })
  }

  private var priceBinding: Binding<Double> {
    Binding<Double>(
      get: { line.num("unitPrice") },
      set: { price in
        line.set("unitPrice", .number(price))
        onChange()
      })
  }

  /// `(stockItem ? inventoryAccount : accountId) || defaultAccount`: a stock
  /// item's line shows the inventory account whatever it holds.
  private var accountBinding: Binding<String?> {
    Binding<String?>(
      get: {
        let own = isStock(line.str("productId")) ? context.inventoryAccount : line.text("accountId")
        return [own, context.defaultAccount].compactMap { $0 }.first { !$0.isEmpty }
      },
      set: { account in
        if let account { line.set("accountId", .string(account)) }
      })
  }

  private var productBinding: Binding<String?> {
    Binding<String?>(
      get: { line.text("productId") },
      set: { productId in
        guard let productId, let product = model.one.record(.products, productId) else { return }
        line = context.type.isPurchase ? pickedForPurchase(product) : picked(product)
        onChange()
      })
  }

  private func isStock(_ productId: String) -> Bool {
    model.one.record(.products, productId)?.str("kind") == "stock"
  }

  /// `pickProduct`: the item's names, description, price, unit, code and taxes.
  private func picked(_ product: JSONValue) -> JSONValue {
    let rateIds = product.list("taxRateIds").compactMap(\.string)
    let taxes = rateIds.compactMap { id in context.taxRates.first { $0.rid == id } }.map { DcCalc.taxLineOf($0) }
    let arabic = context.language == "ar" && !(product.text("descriptionAr") ?? "").isEmpty
    let sku = product.str("sku").trimmingCharacters(in: .whitespacesAndNewlines)
    var lineTaxes = JSONValue.array([])
    if context.showTaxes { lineTaxes = rateIds.isEmpty ? (line["taxes"] ?? JSONValue.array([])) : JSONValue.array(taxes) }
    return DcDocuments.applying(
      line,
      [
        ("productId", .string(product.rid)),
        ("name", product["name"]),
        ("nameAr", .string(product.str("nameAr"))),
        ("description", arabic ? product["descriptionAr"] : product["description"]),
        ("unitPrice", product["unitPrice"]),
        ("unit", product["unit"]),
        ("unitId", product["unitId"]),
        ("sku", sku.isEmpty ? Optional<JSONValue>.none : JSONValue.string(sku)),
        ("taxes", lineTaxes),
      ])
  }

  /// The bill editor's pick: the cost price, and the inventory account for
  /// stock items (`accountId: stock ? inventoryAccount : item.accountId`,
  /// null when the chart has none); other items keep the line's category.
  private func pickedForPurchase(_ product: JSONValue) -> JSONValue {
    let sku = product.str("sku").trimmingCharacters(in: .whitespacesAndNewlines)
    let cost = product.num("costPrice")
    let stock = product.str("kind") == "stock"
    let account: JSONValue? = stock ? (context.inventoryAccount.map(JSONValue.string) ?? .null) : line["accountId"]
    return DcDocuments.applying(
      line,
      [
        ("productId", .string(product.rid)),
        ("name", product["name"]),
        ("nameAr", .string(product.str("nameAr"))),
        ("unit", product["unit"]),
        ("unitId", product["unitId"]),
        ("sku", sku.isEmpty ? Optional<JSONValue>.none : JSONValue.string(sku)),
        ("unitPrice", cost != 0 ? JSONValue.number(cost) : line["unitPrice"]),
        ("accountId", account),
      ])
  }
}

extension Binding where Value == JSONValue {
  /// A record's `taxes` list.
  var dcTaxes: Binding<[JSONValue]> {
    Binding<[JSONValue]>(
      get: { wrappedValue.list("taxes") },
      set: { taxes in
        var record = wrappedValue
        record.set("taxes", .array(taxes))
        wrappedValue = record
      })
  }
}

/// `TaxSelect`: the rates of a line, the document or a charge, several at once.
struct DcTaxPicker: View {
  @Binding var taxes: [JSONValue]
  let rates: [JSONValue]
  var placeholder: String?
  @State private var open = false
  @Environment(\.palette) private var palette

  init(taxes: Binding<[JSONValue]>, rates: [JSONValue], placeholder: String? = nil) {
    _taxes = taxes
    self.rates = rates
    self.placeholder = placeholder
  }

  var body: some View {
    Button {
      Haptics.play(.tap)
      open = true
    } label: {
      HStack(spacing: 8) {
        Text(summary)
          .foregroundStyle(taxes.isEmpty ? palette.slate(500) : palette.slate(900))
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        IconView(.chevronDown, size: 16).foregroundStyle(palette.slate(400))
      }
      .padding(.horizontal, 12)
      .modifier(InputChrome(focused: open))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .fieldAccessibilityValue(summary)
    .dropdownPanel(isPresented: $open, alignment: .end, width: 240) {
      if options.isEmpty {
        Text(t("No tax rates yet. Add them in Settings → Taxes."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .padding(12)
      }
      ForEach(DcIndexed.list(options)) { row in
        DropdownItem(label(row.record), icon: chosen(row.record) ? Icon.check : nil, reservesIcon: true) {
          toggle(row.record)
        }
      }
      if !taxes.isEmpty {
        DropdownSeparator()
        DropdownItem(t("Clear")) { taxes = [] }
      }
    }
  }

  /// The configured rates, and those still on the record that are no longer configured.
  private var options: [JSONValue] {
    var list = rates.filter { !$0.flag("archived") }.map { DcCalc.taxLineOf($0) }
    for tax in taxes where !list.contains(where: { DcCalc.taxKey($0) == DcCalc.taxKey(tax) }) {
      list.append(tax)
    }
    return list
  }

  private func chosen(_ tax: JSONValue) -> Bool {
    taxes.contains { DcCalc.taxKey($0) == DcCalc.taxKey(tax) }
  }

  private func toggle(_ tax: JSONValue) {
    let key = DcCalc.taxKey(tax)
    taxes = chosen(tax) ? taxes.filter { DcCalc.taxKey($0) != key } : taxes + [tax]
  }

  private static func rateText(_ tax: JSONValue) -> String {
    let rate = (tax.num("rate") * 10_000).rounded() / 10_000
    return "\(Money.jsString(rate))%"
  }

  private func label(_ tax: JSONValue) -> String {
    let base = "\(tax.str("name")) \(DcTaxPicker.rateText(tax))"
    return tax.str("kind") == "reverse_charge" ? "\(base) (\(t("Reverse charge")))" : base
  }

  private var summary: String {
    if taxes.isEmpty { return placeholder ?? t("No tax") }
    return taxes.map { tax in
      let rate = DcTaxPicker.rateText(tax)
      return tax.str("kind") == "reverse_charge" ? t("{rate} RC", ["rate": rate]) : rate
    }.joined(separator: " + ")
  }
}

// MARK: Totals

struct DcTotalsCard: View {
  let type: DocType
  @Binding var doc: JSONValue
  let result: DcCalcResult
  let defaultTaxes: [JSONValue]
  let contact: JSONValue?
  let exempt: Bool
  @State private var addRetention = false
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  init(
    type: DocType, doc: Binding<JSONValue>, result: DcCalcResult, defaultTaxes: [JSONValue], contact: JSONValue?,
    exempt: Bool
  ) {
    self.type = type
    _doc = doc
    self.result = result
    self.defaultTaxes = defaultTaxes
    self.contact = contact
    self.exempt = exempt
  }

  var body: some View {
    let one = model.one
    let company = one.company
    let rates = DcOptions.taxRates(one)
    let showDocumentTaxes = !type.isPurchase && (company?.obj("defaults")?.flag("documentTaxes") ?? false)
    Card {
      CardHeader(t("Totals"))
      CardBody {
        row(t("Subtotal"), money(result.subtotal))
        HStack(spacing: 8) {
          Text(t("Discount")).font(.web(14)).foregroundStyle(palette.slate(600))
          Spacer(minLength: 8)
          discountField.frame(width: 150)
          Text(result.discount != 0 ? money(-result.discount) : "—")
            .font(.web(14, tabular: true))
            .foregroundStyle(palette.slate(600))
            .environment(\.layoutDirection, .leftToRight)
        }
        if showDocumentTaxes || !doc.list("taxes").isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            Text(t("Tax on total")).font(.web(14)).foregroundStyle(palette.slate(600))
            DcTaxPicker(taxes: $doc.dcTaxes, rates: rates, placeholder: t("None"))
          }
        }
        charges(rates)
        if DcCalc.takesRetention(type.rawValue) { retention }
        totals
        Switch(
          t("Prices include tax"), description: t("Tax is calculated backwards from the entered prices."),
          isOn: $doc.dcBool("pricesIncludeTax"))
        if type == .invoice || type == .proforma { deposit }
      }
    }
  }

  private func money(_ amount: Double) -> String {
    model.one.format.money(amount, doc.text("currency"))
  }

  private func row(_ label: String, _ value: String, strong: Bool = false) -> some View {
    HStack {
      Text(label)
      Spacer(minLength: 8)
      Text(value).environment(\.layoutDirection, .leftToRight)
    }
    .font(.web(strong ? 16 : 14, strong ? .semibold : .regular, tabular: true))
    .foregroundStyle(strong ? palette.slate(900) : palette.slate(600))
  }

  private var discountField: some View {
    let percent = doc.str("discountType") != "amount"
    let symbol = Format.currencySymbol(doc.text("currency") ?? "KWD", locale: model.one.format.locale)
    return HStack(spacing: 4) {
      DcAmountField(value: $doc.dcDouble("discount"), allowNegative: false)
      Button {
        Haptics.play(.selection)
        doc.set("discountType", .string(percent ? "amount" : "percent"))
      } label: {
        Text(percent ? "%" : symbol)
          .font(.web(12, .semibold))
          .foregroundStyle(palette.slate(600))
          .frame(minWidth: 44, minHeight: 44)
          .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(percent ? t("Switch to a fixed amount") : t("Switch to a percentage")))
    }
  }

  @ViewBuilder
  private func charges(_ rates: [JSONValue]) -> some View {
    let lineTaxes = model.one.company?.obj("defaults")?.flag("lineTaxes") ?? false
    let hasLineTaxes = doc.list("items").contains { !$0.list("taxes").isEmpty }
    VStack(alignment: .leading, spacing: 8) {
      ForEach(DcIndexed.list(doc.list("charges"))) { row in
        DcChargeRow(charge: chargeBinding(row.record.rid), rates: rates) {
          doc.set("charges", .array(doc.list("charges").filter { $0.rid != row.record.rid }))
        }
      }
      WebButton(t("Add charge (shipping, handling…)"), icon: .plus, variant: .ghost, size: .sm) {
        let charge: JSONValue = .object([
          "id": .string(MahamKit.shortId()), "label": .string(t("Shipping")), "amount": 0,
          "taxes": .array(type.isPurchase || lineTaxes || hasLineTaxes ? defaultTaxes : doc.list("taxes")),
        ])
        doc.set("charges", .array(doc.list("charges") + [charge]))
      }
    }
  }

  private func chargeBinding(_ id: String) -> Binding<JSONValue> {
    Binding<JSONValue>(
      get: { doc.list("charges").first { $0.rid == id } ?? .null },
      set: { charge in doc.set("charges", .array(doc.list("charges").map { $0.rid == id ? charge : $0 })) })
  }

  @ViewBuilder
  private var retention: some View {
    let usual = DcRules.contactRetention(contact)
    let percent = doc.num("retentionPercent")
    let shown = addRetention || percent > 0 || usual > 0
    let format = model.one.format
    if shown {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          Text(t("Retention")).font(.web(14)).foregroundStyle(palette.slate(600))
          Spacer(minLength: 8)
          HStack(spacing: 4) {
            DcAmountField(value: retentionBinding, allowNegative: false).frame(width: 90)
            Text("%").font(.web(14)).foregroundStyle(palette.slate(500))
          }
          Text(result.retention != 0 ? money(-result.retention) : "—")
            .font(.web(14, tabular: true))
            .foregroundStyle(palette.slate(600))
            .environment(\.layoutDirection, .leftToRight)
        }
        Text(retentionHint(usual: usual, percent: percent, format: format))
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
      }
    } else {
      WebButton(t("Add retention"), icon: .plus, variant: .ghost, size: .sm) { addRetention = true }
    }
  }

  private func retentionHint(usual: Double, percent: Double, format: CompanyFormat) -> String {
    let kind = contact?.text("retentionKind") ?? "tax"
    if usual > 0, kind == "tax", let certificate = DcRules.validCertificate(contact, doc.str("issueDate")) {
      return t(
        "Clearance certificate {number} is valid on this date: nothing needs to be held.",
        ["number": certificate.str("number")])
    }
    if usual > 0 && usual != percent {
      return t("Usually {percent} for this contact.", ["percent": format.percent(usual)])
    }
    return t("Held back until released; not part of the balance due.")
  }

  private var retentionBinding: Binding<Double> {
    Binding<Double>(
      get: { doc.num("retentionPercent") },
      set: { value in
        let kind = doc["retentionKind"]?.string ?? contact?.text("retentionKind") ?? "tax"
        doc.set("retentionPercent", .number(min(max(value, 0), 100)))
        doc.set("retentionKind", .string(kind))
      })
  }

  @ViewBuilder
  private var totals: some View {
    let format = model.one.format
    let inclusive = doc.flag("pricesIncludeTax")
    let charged = result.taxes.filter { $0.kind != "reverse_charge" }
    let reverse = result.taxes.filter { $0.kind == "reverse_charge" }
    let isCredit = type == .credit || type == .vendorCredit
    VStack(spacing: 2) {
      Rectangle().fill(palette.slate(100)).frame(height: 1).padding(.bottom, 8)
      if !inclusive {
        ForEach(charged) { tax in row("\(tax.name) \(format.percent(tax.rate))", money(tax.amount)) }
      }
      row(t("Total"), money(result.total), strong: true)
      if inclusive {
        ForEach(charged) { tax in
          row(t("Includes {tax}", ["tax": "\(tax.name) \(format.percent(tax.rate))"]), money(tax.amount))
        }
      }
      ForEach(reverse) { tax in
        row(reverseLabel("\(tax.name) \(format.percent(tax.rate))"), money(tax.amount))
      }
      if result.retentionHeld != 0 {
        row(t("Retention held"), money(-result.retentionHeld))
      }
      if DcRules.postsToLedger(type.rawValue) && (result.paid != 0 || result.retentionHeld != 0) {
        if result.paid != 0 { row(isCredit ? t("Applied") : t("Paid"), money(-result.paid)) }
        row(isCredit ? t("Remaining credit") : t("Balance due"), money(result.balance), strong: true)
      }
      if exempt {
        Text(
          type.isPurchase
            ? t("This vendor is not registered for tax — taxes are not applied.")
            : t("This client is tax exempt — taxes are not applied.")
        )
        .font(.web(12))
        .foregroundStyle(palette[.amber(800)])
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette[.amber(50)], in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
        .padding(.top, 8)
      }
    }
  }

  private func reverseLabel(_ tax: String) -> String {
    type.isPurchase
      ? t("Reverse charge {tax} · you account for it", ["tax": tax])
      : t("Reverse charge {tax} · the client accounts for it", ["tax": tax])
  }

  @ViewBuilder
  private var deposit: some View {
    let on = doc.num("deposit") > 0
    Switch(
      t("Request a deposit"), description: t("Shows a deposit amount due before the full balance."),
      isOn: depositBinding)
    if on {
      HStack(alignment: .top, spacing: 8) {
        Field(t("Deposit amount")) { DcAmountField(value: $doc.dcDouble("deposit"), allowNegative: false) }
        Field(t("Deposit due")) { DateField(value: $doc.dcDate("depositDueDate")) }
      }
    }
  }

  private var depositBinding: Binding<Bool> {
    Binding<Bool>(
      get: { doc.num("deposit") > 0 },
      set: { on in
        if on {
          let p = Money.precision(doc.text("currency") ?? "KWD")
          doc.set("deposit", .number(Money.toNumber(Money.round(result.total * 0.5, p))))
          doc.set("depositDueDate", .string(doc.str("issueDate")))
        } else {
          doc.set("deposit", .number(0))
          doc.set("depositDueDate", .null)
        }
      })
  }
}

/// A charge: its label, amount and taxes.
struct DcChargeRow: View {
  @Binding var charge: JSONValue
  let rates: [JSONValue]
  let onRemove: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        TextInput(text: $charge.dcString("label"), placeholder: t("e.g. Shipping"))
        DcAmountField(value: $charge.dcDouble("amount"), minusKey: true).frame(width: 110)
        WebButton(icon: .trash2, label: t("Remove charge")) { onRemove() }
      }
      DcTaxPicker(taxes: $charge.dcTaxes, rates: rates)
    }
  }
}

/// The recurring editor's Items title: "Placeholders in the text fill in
/// the invoice’s period. On the next invoice:", then ":MONTH → November 2026"
/// for each placeholder offered.
struct DcPlaceholdersHeader: View {
  let title: String
  let examples: [(token: String, example: String)]
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).webText(.cardTitle)
      Text(t("Placeholders in the text fill in the invoice’s period. On the next invoice:"))
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
      FlowLayout(spacing: 16, lineSpacing: 4) {
        ForEach(Array(examples.enumerated()), id: \.offset) { _, example in
          HStack(spacing: 4) {
            Text(verbatim: example.token)
              .font(.system(size: 12, design: .monospaced))
              .foregroundStyle(palette.slate(700))
              .padding(.horizontal, 4)
              .background(palette.slate(100), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
              .environment(\.layoutDirection, .leftToRight)
            IconView(.arrowRight, size: 12)
              .foregroundStyle(palette.slate(400))
              .accessibilityHidden(true)
            Text(verbatim: example.example)
              .font(.web(14))
              .foregroundStyle(palette.slate(500))
          }
          .accessibilityElement(children: .combine)
        }
      }
      .padding(.top, 4)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 16)
    .padding(.vertical, 16)
    .overlay(alignment: .bottom) {
      Rectangle().fill(palette.slate(100)).frame(height: 1)
    }
  }
}

/// `ItemNameInput`'s matches: with nothing typed, the first 8 active
/// products; else those whose name, Arabic name, code, barcode or
/// description holds the text, not the one already named so, a product
/// whose code or barcode it is first (a scanner's), 8 at most.
enum DcItemSuggestions {
  static func matches(_ products: [JSONValue], typed: String) -> [JSONValue] {
    let q = SwText.trim(typed).lowercased()
    let live = products.filter { !$0.flag("archived") }
    if q.isEmpty { return Array(live.prefix(8)) }
    let found = live.filter { p in
      [p.str("name"), p.str("nameAr"), p.str("sku"), p.str("barcode"), p.str("description")]
        .joined(separator: " ").lowercased().contains(q) && p.str("name").lowercased() != q
    }
    // A stable sort: the codes first, the rest in their order.
    let codes = found.filter { isCode($0, q) }
    let rest = found.filter { !isCode($0, q) }
    return Array((codes + rest).prefix(8))
  }

  /// The text (in lower case) is the product's code or barcode.
  static func isCode(_ product: JSONValue, _ q: String) -> Bool {
    SwText.trim(product.str("sku")).lowercased() == q || SwText.trim(product.str("barcode")).lowercased() == q
  }
}

/// One suggestion: the item's picture (with pictures on) or a box, its
/// names, code and description, its stock, and its price per unit.
private struct DcItemSuggestionRow: View {
  let product: JSONValue
  let price: String
  let stock: (text: String, inStock: Bool)?
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let codeAndDescription = [product.str("sku"), product.str("description")].filter { !$0.isEmpty }
    HStack(alignment: .center, spacing: 12) {
      if model.one.company?["items"]?["images"]?.bool == true {
        DcItemPicture(id: product["imageIds"]?.array?.first?.string)
      } else {
        IconView(.`package`, size: 16).foregroundStyle(palette.slate(400))
      }
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 8) {
          Text(product.str("name")).foregroundStyle(palette.slate(900))
          if !product.str("nameAr").isEmpty {
            Text(product.str("nameAr")).foregroundStyle(palette.slate(500))
              .environment(\.layoutDirection, .rightToLeft)
          }
        }
        .font(.web(14))
        .lineLimit(1)
        if !codeAndDescription.isEmpty {
          Text(codeAndDescription.joined(separator: " · "))
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
            .lineLimit(1)
        }
        if let stock {
          Text(stock.text)
            .font(.web(12))
            .foregroundStyle(stock.inStock ? palette[.emerald(700)] : palette[.amber(700)])
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 0) {
        Text(price).foregroundStyle(palette.slate(600))
        if !product.str("unit").isEmpty {
          Text(" / \(product.str("unit"))").foregroundStyle(palette.slate(500))
        }
      }
      .font(.web(14, tabular: true))
      .lineLimit(1)
      .fixedSize()
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .contentShape(Rectangle())
  }
}

/// An item's main picture, small (`ItemPicture` size "xs").
private struct DcItemPicture: View {
  let id: String?
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var loaded: UIImage?

  var body: some View {
    let image = id.flatMap { AttachmentImages.local(model.one.record(.attachments, $0)) } ?? loaded
    ZStack {
      palette.slate(100)
      if let image {
        Image(uiImage: image).resizable().scaledToFill()
      } else {
        IconView(.`package`, size: 14).foregroundStyle(palette.slate(400))
      }
    }
    .frame(width: 24, height: 24)
    .clipShape(RoundedRectangle(cornerRadius: WebRadius.sm, style: .continuous))
    // Beside the item's name (the web's `alt=""`).
    .accessibilityHidden(true)
    .task(id: id) {
      if let id { loaded = await AttachmentImages.load(model, id: id) }
    }
  }
}
