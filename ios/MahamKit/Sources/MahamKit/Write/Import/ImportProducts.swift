import Foundation

// Products and services (src/db/import.ts `planProducts`), with their stock
// when the quantity column is matched. Rows for items already here are
// skipped as before, unless they bring stock (taken as opening stock, or as
// a count for items with stock history) or `updateExisting` is set. A later
// row may give an item of an earlier one stock in another warehouse.

extension ImportWrites {
  /// An item or warehouse found by name: one, or more than one (which can't be told apart).
  enum Found {
    case one(JSONValue)
    case many

    var record: JSONValue? {
      if case .one(let record) = self { return record }
      return nil
    }
  }

  /// What a Type cell names (`itemKind`): blank, a kind, or not recognised.
  enum TypeCell: Equatable {
    case blank
    case kind(String)
    case unknown

    var kind: String? {
      if case .kind(let kind) = self { return kind }
      return nil
    }
  }

  /// `itemKind(value)`.
  static func itemKind(_ value: String) -> TypeCell {
    let v = key(value)
    if v.isEmpty { return .blank }
    let nonStock = [
      "non stock", "non stock item", "non inventory", "non inventory item", "غير مخزني", "غير مخزون", "صنف غير مخزني",
    ]
    if nonStock.contains(v) { return .kind("non_stock") }
    let stock = ["stock", "stock item", "inventory", "inventory item", "مخزون", "مخزني", "صنف مخزني", "صنف مخزون"]
    if stock.contains(v) { return .kind("stock") }
    if ["service", "services", "خدمه", "خدمات"].contains(v) { return .kind("service") }
    return .unknown
  }

  /// `readQuantity(value)`: a quantity from the file (at most 6 decimals), or nil when it isn't a number.
  static func readQuantity(_ value: String) -> Double? {
    var s = Array(Money.normalizeDigits(value).unicodeScalars).filter { !(WebJS.isSpace($0) || $0 == ",") }
    // /^[-+]?(\d+\.?\d*|\.\d+)$/
    var negative = false
    if let first = s.first, first == "-" || first == "+" {
      negative = first == "-"
      s.removeFirst()
    }
    guard let head = s.first else { return nil }
    let dots = s.filter { $0 == "." }.count
    guard dots <= 1, s.allSatisfy({ WebJS.isDigit($0) || $0 == "." }) else { return nil }
    if head == "." && s.count == 1 { return nil }
    guard let number = jsNumber(String(String.UnicodeScalarView(s))) else { return nil }
    return IwMoney.round(negative ? -number : number, 6)
  }

  /// Names of the warehouse `ensureDefaultWarehouse` adds.
  static let mainStore = ["Main store", "المستودع الرئيسي"].map(key)

  /// What an Update existing items row may change.
  static let updatedFields = [
    "name", "nameAr", "description", "descriptionAr", "unit", "unitId", "unitPrice", "costPrice", "reorderLevel",
    "barcode",
  ]

  /// `stockLevels(movements, precision, asAt)`, what the import reads of
  /// it: each item's quantity per warehouse at the end of the day.
  static func warehouseLevels(_ movements: [JSONValue], asAt: String) -> [String: [String: Double]] {
    var sums: [String: [String: IwDecimal]] = [:]
    for m in movements {
      if let date = m["date"]?.string, WebJS.less(asAt, date) { continue }
      let product = m["productId"]?.string ?? ""
      let warehouse = m["warehouseId"]?.string ?? ""
      let before = sums[product]?[warehouse] ?? .zero
      sums[product, default: [:]][warehouse] = before.plus(IwDecimal(m["quantity"]))
    }
    return sums.mapValues { $0.mapValues { IwMoney.round($0, 6) } }
  }

  static func planProducts(
    _ plan: inout ImportPlan, _ body: [[String]], _ mapping: ColumnMapping, _ options: ImportOptions,
    _ context: ImportContext, _ words: ImportWords, _ ctx: WriteContext
  ) {
    let company = context.company
    let currency = company["currency"]?.string ?? ""
    let precision = Money.precision(currency)
    let lock = Lock(company, words)
    let stockLocked = lock.locks(options.asOf)
    let units = WebJS.truthy(company["items"]?["units"])
    let autoSku = WebJS.truthy(company["items"]?["autoSku"])
    let quantityAt = mapping["quantity"]
    let stockFile =
      quantityAt.map { at in body.contains { row in at < row.count && !WebJS.trim(row[at]).isEmpty } } ?? false

    let live = (context.warehouses ?? []).filter { !WebJS.truthy($0["archived"]) }
    let main =
      live.first { options.warehouseId != nil && $0["id"]?.string == options.warehouseId }
      ?? live.first { WebJS.truthy($0["isDefault"]) } ?? live.first
    var warehouses: [String: Found] = [:]
    for w in live {
      for n in [w["name"]?.string ?? "", w["nameAr"]?.string ?? ""].map(key) where !n.isEmpty {
        let other = warehouses[n]
        warehouses[n] = other != nil && other?.record?["id"] != w["id"] ? .many : .one(w)
      }
    }
    let levels = warehouseLevels(stockFile ? (context.stock?.movements ?? []) : [], asAt: options.asOf)
    // History after the stock date doesn't count: the file brings the stock it started from.
    let history = context.stock?.history ?? [:]
    let countedAt = { (id: String) -> Bool in
      guard let first = history[id] else { return false }
      return !WebJS.less(options.asOf, first)
    }

    // Items already here, by SKU and by name (`.many`: more than one has
    // it). Archived items apart: they take no stock or changes from a file,
    // and their SKUs and names stay taken.
    var bySku: [String: JSONValue] = [:]
    var english: [String: Found] = [:]
    var arabic: [String: Found] = [:]
    var archivedSku: [String: JSONValue] = [:]
    var archivedEnglish: [String: Found] = [:]
    var archivedArabic: [String: Found] = [:]
    func note(_ map: inout [String: Found], _ text: String?, _ p: JSONValue) {
      let k = key(text ?? "")
      if k.isEmpty { return }
      let other = map[k]
      map[k] = other != nil && other?.record?["id"] != p["id"] ? .many : .one(p)
    }
    for p in context.products {
      let k = key(p["sku"]?.string ?? "")
      let archived = WebJS.truthy(p["archived"])
      if !k.isEmpty {
        if archived {
          if archivedSku[k] == nil { archivedSku[k] = p }
        } else if bySku[k] == nil {
          bySku[k] = p
        }
      }
      if archived {
        note(&archivedEnglish, p["name"]?.string, p)
        note(&archivedArabic, p["nameAr"]?.string, p)
      } else {
        note(&english, p["name"]?.string, p)
        note(&arabic, p["nameAr"]?.string, p)
      }
    }
    // Rows planned so far, by item; and the SKUs and names of the items they add.
    var planned: [String: ProductRecord] = [:]
    var fileSkus: [String: String] = [:]
    var fileNames: [String: String] = [:]
    var stocked = Set<String>()
    var summary = StockImportSummary()
    var openingWarehouses = Set<String>()
    var itemCodes = 0
    var existingRows = 0

    for (i, row) in body.enumerated() {
      let cells = cellsOf(.products, row, mapping)
      let cell = { (key: String) in cells[key] ?? "" }
      var issues: [RowIssue] = []
      let error = { (key: String, vars: [String: ImportVar]) in issues.append(words.issue(.error, key, vars)) }
      let name = WebJS.trim(cell("name").isEmpty ? cell("nameAr") : cell("name"))
      if name.isEmpty { error("Enter a name.", [:]) }
      let wantsStock = stockFile && !cell("quantity").isEmpty

      // The item: one an earlier row has, one already here, or a new one.
      let codeKey = key(cell("sku"))
      let nameKey = key(name)
      var earlier: ProductRecord?
      var existing: JSONValue?
      // The archived item the row is of (only when no item in use is): nil, `.many` or one.
      var archived: Found?
      var ambiguous = false
      var nameTaken = false
      if !codeKey.isEmpty {
        earlier = planned[fileSkus[codeKey] ?? ""]
        existing = earlier == nil ? bySku[codeKey] : nil
        if earlier == nil && existing == nil { archived = archivedSku[codeKey].map(Found.one) }
        // A new SKU with a name another item has.
        let taken = { (live: [String: Found], ar: [String: Found]) in
          live[nameKey] != nil || (cell("name").isEmpty && ar[nameKey] != nil)
        }
        nameTaken =
          earlier == nil && existing == nil && archived == nil && !nameKey.isEmpty
          && (fileNames[nameKey] != nil || taken(english, arabic) || taken(archivedEnglish, archivedArabic))
      } else if !nameKey.isEmpty {
        earlier = planned[fileNames[nameKey] ?? ""]
        if earlier == nil {
          // `a ?? b`: an ambiguous English name (null) gives way to the Arabic one.
          let either = { (a: Found?, b: Found?) -> Found? in a?.record != nil ? a : b }
          let found = cell("name").isEmpty ? either(english[nameKey], arabic[nameKey]) : english[nameKey]
          switch found {
          case .many?: ambiguous = true
          case .one(let product)?: existing = product
          case nil:
            archived =
              cell("name").isEmpty
              ? either(archivedEnglish[nameKey], archivedArabic[nameKey]) : archivedEnglish[nameKey]
            // Two archived items called so: not taken for either.
            if case .many? = archived { nameTaken = true }
          }
        }
      }
      if let item = existing, let id = item["id"]?.string, let record = planned[id] {
        earlier = record
        existing = nil
      }
      if existing != nil || earlier?.source == .existing { existingRows += 1 }
      let takenIssue = { (level: RowIssue.Level) -> RowIssue in
        !codeKey.isEmpty && (earlier != nil || existing != nil)
          ? words.issue(level, "SKU {sku} is already used.", ["sku": .text(cell("sku"))])
          : words.issue(level, "{name} is already in your items.", ["name": .text(name)])
      }

      // Values, checked whatever the row turns out to be.
      var price: Double?
      if !cell("price").isEmpty {
        // Unit prices may be finer than the currency (e.g. 0.0375 a piece).
        switch readMoney(cell("price"), currency, words, places: 6) {
        case .problem(let problem): issues.append(problem)
        case .amount(let amount):
          if amount < 0 { error("The price cannot be negative.", [:]) } else { price = amount }
        }
      }
      var cost: Double?
      if !cell("cost").isEmpty {
        switch readMoney(cell("cost"), currency, words, places: 6) {
        case .problem(let problem): issues.append(problem)
        case .amount(let amount):
          if amount < 0 { error("The cost can’t be negative.", [:]) } else { cost = amount }
        }
      }
      var reorderLevel: Double?
      if !cell("reorderLevel").isEmpty {
        if let level = readQuantity(cell("reorderLevel")) {
          if level < 0 { error("The reorder level can’t be negative.", [:]) } else { reorderLevel = level }
        } else {
          error("“{value}” is not a number.", ["value": .text(cell("reorderLevel"))])
        }
      }
      var unit = cell("unit")
      var unitId: String?
      if units && !cell("unit").isEmpty {
        // Units come from the list (Settings → Items and units).
        if let found = Units.findUnit(company, Units.matchUnit(cell("unit"), company)) {
          unit = found.name
          unitId = found.id
        } else {
          issues.append(
            words.issue(
              .info, "The unit {unit} is not in the list of units; it is kept as written.",
              ["unit": .text(cell("unit"))]))
        }
      }
      let typed = itemKind(cell("type"))
      var quantity = 0.0
      var warehouse = main
      if wantsStock {
        if let read = readQuantity(cell("quantity")) {
          if read < 0 { error("The quantity can’t be negative.", [:]) } else { quantity = read }
        } else {
          error("“{value}” is not a quantity.", ["value": .text(cell("quantity"))])
        }
        if !cell("warehouse").isEmpty {
          if let found = warehouses[key(cell("warehouse"))]?.record {
            warehouse = found
          } else if !(live.isEmpty && mainStore.contains(key(cell("warehouse")))) {
            // The main store is added on import when the company has no warehouse yet.
            error("No warehouse is called {name}.", ["name": .text(cell("warehouse"))])
          }
        }
        if stockLocked { issues.append(lock.issue) }
      }

      // The item with the file's values (Update existing items); nil when nothing changes.
      let updated = { (before: JSONValue) -> JSONValue? in
        if !options.updateExisting { return nil }
        var next = WebJS.spread(before)
        // Matched by its SKU: the file's name is the item's name.
        if !codeKey.isEmpty && !cell("name").isEmpty { next["name"] = .string(WebJS.trim(cell("name"))) }
        if !cell("nameAr").isEmpty { next["nameAr"] = .string(WebJS.trim(cell("nameAr"))) }
        if !cell("description").isEmpty { next["description"] = .string(cell("description")) }
        if !cell("descriptionAr").isEmpty { next["descriptionAr"] = .string(cell("descriptionAr")) }
        if !cell("unit").isEmpty {
          next["unit"] = .string(unit)
          if let unitId { next["unitId"] = .string(unitId) } else { next["unitId"] = nil }
        }
        if let price { next["unitPrice"] = .number(price) }
        if let cost { next["costPrice"] = .number(cost) }
        if let reorderLevel, InventoryWrites.productKind(before) == "stock" {
          next["reorderLevel"] = .number(reorderLevel)
        }
        if !cell("barcode").isEmpty { next["barcode"] = .string(cell("barcode")) }
        let changed = updatedFields.contains { f in (next[f] ?? .null) != (before[f] ?? .null) }
        return changed ? .object(next) : nil
      }

      var source = ProductRecord.Source.new
      var product: JSONValue?
      var update = false
      if case .one(let item)? = archived {
        // Stock or changes for it would be on an item no list shows and nothing sells.
        let brings = (wantsStock && quantity != 0) || updated(item) != nil
        let itemName = item["name"]?.string ?? ""
        issues.append(
          words.issue(
            brings ? .error : .skip, "{name} is archived. Restore it in Products & services first.",
            ["name": .text(itemName.isEmpty ? name : itemName)]))
      } else if let earlier {
        if !wantsStock { issues.append(takenIssue(.skip)) }
        source = .repeat
        product = earlier.product
      } else if let before = existing {
        source = .existing
        product = before
        if let next = updated(before) {
          update = true
          product = next
          issues.append(words.issue(.info, "Updates the item already in your items."))
        }
        if !wantsStock && !update {
          issues.append(options.updateExisting ? words.issue(.skip, "Nothing to change.") : takenIssue(.skip))
        } else if !update {
          issues.append(words.issue(.info, "Already in your items: only its stock is taken."))
        }
        if let kind = typed.kind, kind != InventoryWrites.productKind(before), wantsStock || update {
          issues.append(
            words.issue(.warning, "The type of an item already in your items is not changed by an import."))
        }
      } else if ambiguous || nameTaken {
        let level: RowIssue.Level = wantsStock || (ambiguous && options.updateExisting) ? .error : .skip
        issues.append(
          ambiguous
            ? words.issue(level, "More than one item is called {name}. Add the SKU to say which.", ["name": .text(name)])
            : words.issue(level, "{name} is already in your items.", ["name": .text(name)]))
      } else if !name.isEmpty {
        if typed == .unknown {
          issues.append(
            words.issue(
              .warning,
              wantsStock
                ? "Type “{value}” not recognised; imported as a stock item, as it has a quantity."
                : "Type “{value}” not recognised; imported as a service.", ["value": .text(cell("type"))]))
        }
        // Without a type, a row with a quantity is a stock item; others are services as before.
        let kind = typed.kind ?? (wantsStock ? "stock" : nil)
        var overrides: [String: JSONValue] = [
          "name": .string(name), "sku": .string(cell("sku")), "unit": .string(unit),
          "unitPrice": .number(price ?? 0), "description": .string(cell("description")),
          "taxRateIds": company["defaults"]?["defaultTaxRateIds"] ?? [],
        ]
        if !cell("nameAr").isEmpty { overrides["nameAr"] = .string(WebJS.trim(cell("nameAr"))) }
        if let unitId { overrides["unitId"] = .string(unitId) }
        if !cell("descriptionAr").isEmpty { overrides["descriptionAr"] = .string(cell("descriptionAr")) }
        if let kind { overrides["kind"] = .string(kind) }
        if let cost { overrides["costPrice"] = .number(cost) }
        if kind == "stock" { overrides["reorderLevel"] = reorderLevel.map(JSONValue.number) ?? .null }
        if !cell("barcode").isEmpty { overrides["barcode"] = .string(cell("barcode")) }
        var fields = WebJS.spread(Defaults.createProduct(companyId: company["id"]?.string ?? "", overrides, now: ctx.now))
        fields["id"] = .string(ctx.newId())
        product = .object(fields)
      }

      var stock: ProductStock?
      if wantsStock, let item = product {
        let id = item["id"]?.string ?? ""
        let warehouseId = warehouse?["id"]?.string ?? ""
        if InventoryWrites.productKind(item) != "stock" {
          error("{name} is not a stock item, so it can’t have a quantity.", ["name": .text(name)])
        } else if stocked.contains("\(id)|\(warehouseId)") {
          error("{name} already has a quantity for this warehouse on another row.", ["name": .text(name)])
        }
        let counted = source != .new && countedAt(id)
        let onRecord = counted ? (levels[id]?[warehouseId] ?? 0) : 0
        let unitCost = cost ?? item["costPrice"]?.double ?? 0
        stock = ProductStock(
          warehouseId: warehouseId, quantity: quantity, unitCost: unitCost, kind: counted ? .count : .opening,
          onRecord: onRecord)
        if counted {
          issues.append(
            words.issue(
              .info, "It has stock history, so the quantity is a count: {quantity} on record.",
              ["quantity": .number(onRecord)]))
        } else if quantity > 0 && unitCost == 0 {
          issues.append(words.issue(.warning, "No cost price: this stock is valued at nothing."))
        }
      }

      let status = statusOf(issues)
      var record: ImportRecord?
      if status == .ready, let item = product {
        let id = item["id"]?.string ?? ""
        let value = ProductRecord(product: item, source: source, update: update, stock: stock)
        record = .products(value)
        if source != .repeat { planned[id] = value }
        if source == .new {
          if !codeKey.isEmpty { fileSkus[codeKey] = id }
          fileNames[nameKey] = id
          if autoSku && WebJS.trim(item["sku"]?.string ?? "").isEmpty { itemCodes += 1 }
        }
        if let stock {
          stocked.insert("\(id)|\(stock.warehouseId)")
          if stock.kind == .count {
            summary.counted += 1
            if IwDecimal.compare(IwDecimal(stock.quantity), IwDecimal(stock.onRecord)) != 0 { summary.differences += 1 }
          } else if stock.quantity > 0 {
            summary.opening += 1
            openingWarehouses.insert(stock.warehouseId)
            let worth = IwMoney.round(IwDecimal(stock.quantity).times(IwDecimal(stock.unitCost)), precision)
            summary.value += IwMoney.toMinor(worth, precision)
          }
        }
      }
      plan.rows.append(PlannedRow(line: i + 2, status: status, issues: issues, cells: cells, record: record))
    }
    summary.warehouses = openingWarehouses.count
    if stockFile { plan.stock = summary }
    plan.itemCodes = itemCodes
    plan.existing = existingRows
  }
}
