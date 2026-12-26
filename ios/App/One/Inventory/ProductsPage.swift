import MahamKit
import SwiftUI

/// What to search for when the Items list opens (the web's `/products?q=`),
/// set by the page that links here: Settings → Cloud and sync, for an SKU
/// that items share. Taken once, as the list appears.
enum InvProductsRequest {
  @MainActor static var query: String?
}

/// `/products` (`src/apps/books/pages/products/index.tsx`) on a phone: the
/// figures (stock value, stock items, low stock), then Active / Archived,
/// the type filter and the search; each item with its code, other name,
/// description and taxes, its price per unit and what is on hand. A tap
/// opens the item, read only.
struct InvProductsPage: View {
  /// This page's own address: a link's query is taken only when it names this page.
  @Environment(\.linkPath) private var linkPath
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var scope = "active"
  @State private var kindFilter = "all"
  @State private var query = ""
  @State private var shown = 50
  @State private var opened: String?
  @State private var showing = false
  /// Items are ticked only once Select is chosen in "⋯": the list is plain rows until then.
  @State private var selecting = false
  @State private var selected: Set<String> = []
  @State private var printing = false

  var body: some View {
    let one = model.one
    let format = one.format
    let inventory = InvInventoryCache.inventory(one)
    WebPage(refresh: { [model] in await model.one.sync() }) {
      PageHeader(
        t("Products & services"),
        description: t("What you sell and buy, with prices, and stock for the goods you keep.")
      ) {
        if !inventory.products.isEmpty {
          let visible = filtered(inventory)
          DropdownMenu(alignment: .end, name: t("Print"), grouped: true, icon: .printer, loading: printing) {
            HStack(spacing: 6) {
              if printing { ProgressView().controlSize(.small) } else { IconView(.printer, size: 16) }
              Text(t("Print"))
            }
            .foregroundStyle(palette.slate(700))
            .padding(.horizontal, 12)
          } items: {
            DropdownItem(t("Product list"), icon: .printer) { printList("items", visible) }
            DropdownItem(t("Price list"), icon: .printer) { printList("prices", visible) }
            DropdownItem(t("Print labels"), icon: .qrCode) { router.push(.itemLabels(ids: [])) }
          }
          .disabled(printing)
          if !visible.isEmpty, !selecting {
            WebButton(t("Select"), icon: .listChecks, variant: .outline) { selecting = true }
          }
          if !visible.isEmpty {
            WebButton(t("Export CSV"), icon: .download, variant: .outline) {
              CsvExport.share(csv(visible, inventory: inventory))
            }
          }
        }
        WebButton(t("Import"), icon: .upload, variant: .outline) {
          SwImportRequest.kind = .products
          router.push(.settings(section: "import"))
        }
        if IwGate.items && IwGate.edits(model) {
          WebButton(t("New item"), icon: .plus, haptic: .press) { newItem("service") }
        }
      }
      InvProductFigures(inventory: inventory, format: format)
      if inventory.products.isEmpty {
        emptyCard(one)
      } else {
        listCard(inventory, format: format)
      }
    }
    .modifier(
      InvItemDialog(
        sheet: itemSheet(inventory, format: format), isPresented: $showing,
        onOpen: { route in follow(route) }))
    // Opened for a search (`params.get('q')`): it fills the search box, once.
    .onAppear {
      if let asked = InvProductsRequest.query {
        InvProductsRequest.query = nil
        query = asked
      }
      takeQuery()
    }
    .onChange(of: ListChipRequest.shared.serial) { _, _ in takeQuery() }
    .onChange(of: scope) { _, _ in shown = 50 }
    .onChange(of: kindFilter) { _, _ in shown = 50 }
    .onChange(of: query) { _, _ in shown = 50 }
  }

  // MARK: Parts

  /// `?filter=low` (search's "Low stock") and `?q=` on opening, once.
  private func takeQuery() {
    guard let asked = ListChipRequest.shared.takeQuery(page: linkPath) else { return }
    if asked["filter"] == "low" { kindFilter = "low" }
    if let words = asked["q"] { query = words }
  }

  @ViewBuilder
  private func emptyCard(_ one: OneData) -> some View {
    Card {
      if InvText.loading(one) {
        DataLoadingRow()
      } else {
        WebEmptyState(
          icon: .package, title: t("No products or services yet"),
          description: t(
            "Add what you sell, such as delivery or printing, and the goods you keep in stock, with their prices.")
        ) {
          if IwGate.items && IwGate.edits(model) {
            FlowLayout(spacing: 8, lineSpacing: 8) {
              WebButton(t("New item"), icon: .plus) { newItem("service") }
              WebButton(t("New stock item"), icon: .boxes, variant: .outline) { newItem("stock") }
              WebButton(t("Import from a spreadsheet"), icon: .upload, variant: .outline) {
                SwImportRequest.kind = .products
                router.push(.settings(section: "import"))
              }
            }
          }
        }
      }
    }
  }

  private func listCard(_ inventory: InvInventory, format: CompanyFormat) -> some View {
    let visible = filtered(inventory)
    let shared = InvProducts.sharedSkus(model.one.company, inventory.products)
    // Only the items still shown count as picked, as on the web.
    let picked = visible.map(\.rid).filter { selected.contains($0) }
    return ListCard {
      Segmented(selection: $scope, options: viewOptions(inventory))
      Select(selection: $kindFilter, options: kindOptions(inventory, format: format))
      TextInput(text: $query, placeholder: t("Search…"), leadingIcon: .search)
        .accessibilityLabel(Text(t("Search products")))
    } rows: {
      if selecting {
        selectionBar(picked)
      } else if !visible.isEmpty {
        SwipeHint()
      }
      if visible.isEmpty {
        InvNothingMatches()
      } else {
        if selecting { selectAllRow(visible, picked: picked) }
        ForEach(visible.prefix(shown).map(Rec.init)) { record in
          HStack(spacing: 0) {
            if selecting {
              InvSelectBox(
                checked: selected.contains(record.id), label: t("Select {name}", ["name": InvText.name(record.raw)])
              ) { toggle(record.id) }
            }
            InvProductRow(
              product: record.raw, inventory: inventory, format: format, sameSku: shared.contains(record.id)
            ) {
              if selecting {
                toggle(record.id)
              } else {
                opened = record.id
                showing = true
              }
            }
          }
          .rowActions { selecting ? RowActions() : actions(record.raw) }
        }
        if visible.count > shown {
          ListShowMore(remaining: visible.count - shown) { shown += 50 }
        }
      }
    }
  }

  // MARK: Selection and printing

  /// An adjustment of its stock; its label.
  private func actions(_ item: JSONValue) -> RowActions {
    var actions = RowActions()
    if InvKind(item) == .stock, !item.flag("archived"), IwGate.entries, IwGate.edits(model) {
      actions.main = RowAction(label: t("Adjust stock"), icon: .slidersHorizontal, tint: .blue) {
        IwIntent.entry(kind: "adjustment", item: item.rid)
        router.push(.newStockAdjustment)
      }
    }
    if !item.str("sku").trimmingCharacters(in: .whitespaces).isEmpty {
      actions.others = [
        RowAction(label: t("Print label"), icon: .printer, tint: .gray) { router.push(.itemLabels(ids: [item.rid])) }
      ]
    }
    return actions
  }

  /// "{count} selected", with Print labels and Cancel.
  private func selectionBar(_ picked: [String]) -> some View {
    HStack(spacing: 8) {
      Text(tp(picked.count, "{count} selected", "{count} selected"))
        .font(.web(14, .medium))
        .foregroundStyle(palette.slate(700))
        .frame(maxWidth: .infinity, alignment: .leading)
      WebButton(t("Print labels"), icon: .qrCode, size: .sm) { router.push(.itemLabels(ids: picked)) }
        .disabled(picked.isEmpty)
      WebButton(t("Cancel"), variant: .outline, size: .sm) {
        selecting = false
        selected = []
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background(palette.primary(50).opacity(0.6))
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(t("Selected items")))
  }

  /// The list's header box (the web's "Select all"): ticked once every item
  /// shown is, it picks them all, the ones further down too; unticked, it
  /// clears the selection.
  private func selectAllRow(_ visible: [JSONValue], picked: [String]) -> some View {
    let all = picked.count == visible.count
    let toggleAll = { selected = all ? [] : Set(visible.map(\.rid)) }
    return HStack(spacing: 0) {
      InvSelectBox(checked: all, label: t("Select all"), toggle: toggleAll)
      Text(t("Select all"))
        .font(.web(12, .medium))
        .foregroundStyle(palette.slate(500))
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
          Haptics.play(.selection)
          toggleAll()
        }
        .accessibilityHidden(true)
    }
    .background(palette.slate(50).opacity(0.6))
    .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
  }

  private func toggle(_ id: String) {
    if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
  }

  /// `printList`: the items shown as the web prints them (`ItemListPrint`), the product list or the price list.
  private func printList(_ kind: String, _ items: [JSONValue]) {
    guard !printing else { return }
    printing = true
    Task { @MainActor in
      defer { printing = false }
      do {
        let name = kind == "items" ? t("Product list") : t("Price list")
        let url = try await PrintRenderer.shared.pdf(
          model, page: .itemList, path: "/print/items", name: FileNames.fileName([name], "pdf", fallback: "print"),
          key: "print-items-\(kind)",
          extra: .object(["kind": .string(kind), "ids": .array(items.map { .string($0.rid) })]))
        FileViewer.show(url)
      } catch {
        model.toast = Toast(kind: .error, message: DcPdf.message(error))
      }
    }
  }

  // MARK: Filters

  private func viewOptions(_ inventory: InvInventory) -> [SegmentOption<String>] {
    let archived = inventory.products.filter { $0.flag("archived") }.count
    return [
      SegmentOption("active", t("Active"), count: inventory.products.count - archived),
      SegmentOption("archived", t("Archived"), count: archived),
    ]
  }

  /// "All types", each type with how many there are, and "Low stock".
  private func kindOptions(_ inventory: InvInventory, format: CompanyFormat) -> [SelectOption<String>] {
    let live = inventory.products.filter { !$0.flag("archived") }
    var options = [SelectOption("all", t("All types"))]
    for kind in InvKind.allCases {
      let count = live.filter { InvKind($0) == kind }.count
      options.append(SelectOption(kind.rawValue, "\(kind.plural) (\(format.quantity(Double(count))))"))
    }
    let low = InvProducts.lowStock(live, inventory: inventory).count
    options.append(SelectOption("low", "\(t("Low stock")) (\(format.quantity(Double(low))))"))
    return options
  }

  /// The items shown: active or archived, of the type chosen, matching the
  /// search, by name.
  /// `exportCsv`: the items shown, with stock on hand and its value.
  private func csv(_ items: [JSONValue], inventory: InvInventory) -> CsvExport {
    let rates = Dictionary(
      model.one.records(.taxRates).map { ($0.rid, $0) }, uniquingKeysWith: { first, _ in first })
    let headers = [
      t("SKU"), t("Name"), t("Arabic name"), t("Type"), t("Description"), t("Selling price"), t("Cost price"),
      t("Unit"), t("On hand"), t("Stock value"), t("Reorder level"), t("Barcode"), t("HS code"), t("Taxes"),
      t("Archived"),
    ]
    let rows: [[CsvValue]] = items.map { item in
      let kind = InvKind(item)
      let stock = kind == .stock
      let level = inventory.level(item.rid)
      let taxes = item.list("taxRateIds").compactMap { $0.string.flatMap { rates[$0] } }
        .map { "\($0.str("name")) \(Money.jsString($0.num("rate")))%" }
      return [
        .text(item.str("sku")), .text(item.str("name")), .text(item.str("nameAr")), .text(kind.label),
        .text(item.str("description")), .number(item.num("unitPrice")),
        item.number("costPrice").map(CsvValue.number) ?? .empty, .text(item.str("unit")),
        stock ? .number(level?.quantity ?? 0) : .empty, stock ? .number(level?.value ?? 0) : .empty,
        item.number("reorderLevel").map(CsvValue.number) ?? .empty, .text(item.str("barcode")),
        .text(item.str("hsCode")), .text(taxes.joined(separator: ", ")),
        .text(item.flag("archived") ? t("Yes") : t("No")),
      ]
    }
    return CsvExport(name: CsvExport.dated("products"), headers: headers, rows: rows)
  }

  private func filtered(_ inventory: InvInventory) -> [JSONValue] {
    let archived = scope == "archived"
    let chosen = kindFilter
    let text = query
    // In name order once while the records stay as they are: a keystroke only filters.
    let language = InvText.arabic ? "ar" : "en"
    let byName = model.one.memo("inv.products.byName|\(language)") { inventory.products.sorted { InvText.byName($0, $1) } }
    return byName
      .filter { $0.flag("archived") == archived }
      .filter { product in
        switch chosen {
        case "all": true
        case "low": InvKind(product) == .stock && InvStock.isLow(product, inventory.level(product.rid))
        default: InvKind(product).rawValue == chosen
        }
      }
      .filter { product in
        InvText.found(
          text,
          in: [
            product.str("name"), product.str("nameAr"), product.str("sku"), product.str("barcode"),
            product.str("description"),
          ])
      }
  }

  // MARK: The dialog

  private func itemSheet(_ inventory: InvInventory, format: CompanyFormat) -> InvItemSheet? {
    guard let opened, let product = inventory.product(opened) else { return nil }
    return InvItemSheets.make(product, inventory: inventory, one: model.one, format: format)
  }

  private func follow(_ route: Route) {
    showing = false
    router.push(route)
  }

  /// `/products?new=1&kind=…`: the item form, of that kind.
  private func newItem(_ kind: String) {
    IwIntent.newItem(kind: kind)
    router.push(.newProduct)
  }
}

/// The figures above the items, once there are stock items: their value at
/// the weighted average cost, how many, and how many are low.
struct InvProductFigures: View {
  let inventory: InvInventory
  let format: CompanyFormat
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let live = inventory.products.filter { !$0.flag("archived") }
    let stock = live.filter { InvKind($0) == .stock }
    let low = InvProducts.lowStock(live, inventory: inventory).count
    if !stock.isEmpty {
      InvStats {
        InvStat(
          label: t("Stock value"),
          value: InvText.money(InvStock.amount(valueMinor(stock), precision: inventory.precision), format),
          hint: t("At weighted average cost"))
        InvStat(label: t("Stock items"), value: format.quantity(Double(stock.count)))
        if low > 0 {
          InvStat(
            label: t("Low stock"), value: format.quantity(Double(low)), hint: t("See what to reorder"), danger: true,
            onHint: { router.push(.report("low-stock")) })
        } else {
          InvStat(label: t("Low stock"), value: format.quantity(0), hint: t("Nothing to reorder"))
        }
      }
    }
  }

  private func valueMinor(_ items: [JSONValue]) -> Int64 {
    var sum: Int64 = 0
    for item in items {
      sum += inventory.level(item.rid)?.valueMinor ?? 0
    }
    return sum
  }
}

/// An item in the list: its name (and "Same SKU as another item"), its
/// code, other name, description and taxes, or its type; its price per
/// unit and what is on hand; "Low stock" when it is.
struct InvProductRow: View {
  let product: JSONValue
  let inventory: InvInventory
  let format: CompanyFormat
  let sameSku: Bool
  let action: () -> Void
  @Environment(AppModel.self) private var model

  var body: some View {
    let kind = InvKind(product)
    let low = kind == .stock && InvStock.isLow(product, inventory.level(product.rid))
    InvRow(title: InvText.name(product), subtitle: subtitle(kind), detail: detail(kind)) {
      if sameSku { Badge(t("Same SKU as another item"), tone: .amber) }
      if low { Badge(t("Low stock"), tone: .red) }
    } action: {
      action()
    }
  }

  /// `[sku, the other name, description, taxes].join(' · ')`, or the type.
  private func subtitle(_ kind: InvKind) -> String {
    let name = localName(product)
    let other = name == product.str("name") ? product.str("nameAr") : product.str("name")
    let line = InvText.joined([
      product.str("sku"), other, product.str("description"), InvItemSheets.taxLabel(product, one: model.one),
    ])
    return line.isEmpty ? kind.label : line
  }

  /// "KD 1.500 / pcs · 12 pcs on hand".
  private func detail(_ kind: InvKind) -> String {
    let unit = InvText.unit(product, company: model.one.company)
    let price = InvText.unitAmount(product.num("unitPrice"), format)
    var parts = [unit.isEmpty ? price : "\(price) / \(unit)"]
    if kind == .stock {
      let quantity = InvText.quantity(inventory.level(product.rid)?.quantity ?? 0, unit: unit, format)
      parts.append(t("{quantity} on hand", ["quantity": quantity]))
    }
    return parts.joined(separator: " · ")
  }
}

/// A row's checkbox, 44pt square around the web's 16pt box.
private struct InvSelectBox: View {
  let checked: Bool
  /// What it reads out: "Select {name}", or "Select all".
  let label: String
  let toggle: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
    Button {
      Haptics.play(.selection)
      toggle()
    } label: {
      ZStack {
        shape.fill(checked ? palette.primarySolid : palette.surface)
        shape.strokeBorder(checked ? palette.primarySolid : palette.slate(300), lineWidth: 1)
        if checked { IconView(.check, size: 12).foregroundStyle(Color.white) }
      }
      .frame(width: 16, height: 16)
      .frame(width: 44, height: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.leading, 4)
    .accessibilityLabel(Text(label))
    .accessibilityAddTraits(checked ? .isSelected : [])
  }
}

/// The products page's rules.
@MainActor
enum InvProducts {
  /// Stock items at or below their reorder level.
  static func lowStock(_ items: [JSONValue], inventory: InvInventory) -> [JSONValue] {
    items.filter { InvKind($0) == .stock && InvStock.isLow($0, inventory.level($0.rid)) }
  }

  /// `sharedItemCodes`: items sharing a code the company gives (another
  /// device gave the same code offline), once codes are given; groups of
  /// archived items only are left out. The ids of every item in a group.
  static func sharedSkus(_ company: JSONValue?, _ products: [JSONValue]) -> Set<String> {
    guard SyncJSON.truthy(company?["items"]?["autoSku"]) else { return [] }
    let stored = company?["numbering"]?["product"]
    let fallback = Numbering.defaultRules()["product"] ?? NumberingRule(pattern: "SKU-{counter}", padding: 5)
    let rule = stored.flatMap { $0.isNull ? nil : NumberingRule($0) } ?? fallback
    var groups: [String: [JSONValue]] = [:]
    for product in products {
      let key = product.str("sku").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if key.isEmpty || !Numbering.writtenBy(rule, key) { continue }
      groups[key, default: []].append(product)
    }
    var ids = Set<String>()
    for group in groups.values where group.count > 1 && group.contains(where: { !$0.flag("archived") }) {
      ids.formUnion(group.map(\.rid))
    }
    return ids
  }
}
