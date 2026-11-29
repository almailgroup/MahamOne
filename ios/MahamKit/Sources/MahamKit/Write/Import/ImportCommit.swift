import Foundation

// Writing an import (src/db/import.ts `loadImportContext`, `commitImport`,
// `openingAccount`, `postImportedStock`, `numberContacts`): the file is
// planned again inside the action, against the company as it is then, and
// the ready rows are written. Opening balances and files with stock are
// imported only when every row is right, because a partial trial balance
// would leave the books wrong.

extension ImportWrites {
  // MARK: The company's records

  /// The company's records of a table (`where('companyId').equals(id)`), in id order.
  static func records(_ ctx: WriteContext, _ table: String) -> [JSONValue] {
    ctx.all(table).filter { $0["companyId"]?.string == ctx.companyId }
  }

  /// `openingStockValue(companyId)`: what the company's posted opening
  /// stock entries put on the inventory account, in minor units.
  static func openingStockValue(_ ctx: WriteContext, _ company: JSONValue) -> Int {
    let precision = Money.precision(company["currency"]?.string ?? "")
    let entries = Set(
      records(ctx, "stockEntries").filter { $0["kind"]?.string == "opening" && $0["status"]?.string == "posted" }
        .compactMap { $0["id"]?.string })
    if entries.isEmpty { return 0 }
    return records(ctx, "stockMovements").filter { entries.contains($0["sourceId"]?.string ?? "") }.reduce(0) {
      $0 + IwMoney.toMinor($1["value"]?.double ?? 0, precision)
    }
  }

  /// `loadImportContext(companyId, kind)`: everything a plan needs to know
  /// about the company's records; the stock only for products (or when no
  /// kind is given), the opening stock for opening balances.
  public static func loadContext(_ ctx: WriteContext, kind: ImportKind? = nil) throws -> ImportContext {
    guard let company = ctx.get("companies", ctx.companyId) else { throw WriteFailure("Company not found.") }
    var context = ImportContext(
      company: company, clients: records(ctx, "clients"), products: records(ctx, "products"),
      accounts: records(ctx, "accounts"), documents: records(ctx, "documents"), employees: records(ctx, "employees"),
      warehouses: nil, stock: nil, openingStock: nil)
    if kind == nil || kind == .opening { context.openingStock = openingStockValue(ctx, company) }
    if let kind, kind != .products { return context }
    let movements = records(ctx, "stockMovements")
    var history: [String: String] = [:]
    func since(_ productId: String, _ date: String) {
      if let first = history[productId], !first.isEmpty, !WebJS.less(date, first) { return }
      history[productId] = date
    }
    for m in movements { since(m["productId"]?.string ?? "", m["date"]?.string ?? "") }
    for entry in records(ctx, "stockEntries") {
      // A voided entry left no stock behind: it isn't history.
      if entry["status"]?.string != "posted" { continue }
      for line in entry["lines"]?.array ?? [] { since(line["productId"]?.string ?? "", entry["date"]?.string ?? "") }
    }
    // Stock already in the opening balances would be counted twice.
    let precision = Money.precision(company["currency"]?.string ?? "")
    let inventory = IwAccounts.stockAccounts(context.accounts, template: IwAccountingSettings(company).template)
      .inventory
    var inBooks = 0
    for id in company["openingBalances"]?["journalIds"]?.array ?? [] {
      guard let journal = id.string.flatMap({ ctx.get("journals", $0) }), journal["status"]?.string == "posted"
      else { continue }
      for line in journal["lines"]?.array ?? [] where line["accountId"] == inventory?["id"] {
        inBooks += IwMoney.toMinor(line["debit"]?.double ?? 0, precision)
          - IwMoney.toMinor(line["credit"]?.double ?? 0, precision)
      }
    }
    context.warehouses = records(ctx, "warehouses")
    context.stock = ImportStock(history: history, movements: movements, inBooks: inBooks)
    return context
  }

  // MARK: Item codes from the cloud

  /// `reserveImportCodes`, its first step: for a products file whose new
  /// items without an SKU get item codes (`plan.itemCodes`), in a company
  /// kept in the cloud, the counter to take on the server before importing
  /// (nil: there are none, or the company gives no codes). The web plans
  /// the file for this just before; `plan` is that plan.
  public static func itemCodesRequest(_ ctx: WriteContext, plan: ImportPlan) -> InventoryWrites.CounterRequest? {
    guard plan.kind == .products, (plan.itemCodes ?? 0) > 0, let company = ctx.get("companies", ctx.companyId),
      WebJS.truthy(company["items"]?["autoSku"])
    else { return nil }
    let taken = Set(records(ctx, "products").map { InventoryWrites.skuKey($0["sku"]) }.filter { !$0.isEmpty })
    let local = Numbering.allocateNumber(InventoryWrites.itemCodeRule(company), ctx.today) {
      taken.contains(InventoryWrites.skuKey(.string($0)))
    }
    let next = local.rule.next
    return InventoryWrites.CounterRequest(kind: "product", date: ctx.today, min: next.isFinite ? Int(next) - 1 : 0)
  }

  /// `reserveItemCodes(companyId, count)`, its second step: where the block
  /// of the file's codes ends, from the counter taken first. When it is
  /// past that counter, ask the server again with this as `min` (the
  /// counter it then gives is the block's end); pass `first` to `commit`,
  /// and after it `InventoryWrites.itemCodesCover` with the block's end.
  public static func itemCodesBlockEnd(_ ctx: WriteContext, plan: ImportPlan, first: ReservedCounter) -> Int {
    guard let company = ctx.get("companies", ctx.companyId) else { return first.counter }
    var taken = Set(records(ctx, "products").map { InventoryWrites.skuKey($0["sku"]) }.filter { !$0.isEmpty })
    let block = InventoryWrites.nextItemCodes(
      company, taken: &taken, count: plan.itemCodes ?? 0, today: ctx.today, reserved: first
    ).rule
    let next = block.next
    return block.period?.string == first.period && next.isFinite ? Int(next) - 1 : first.counter
  }

  // MARK: Committing

  /// `commitImport(companyId, kind, rows, mapping, options)`: imports the
  /// ready rows of a file: either everything is added or nothing is (on a
  /// refusal, drop the context's changes). Employees go through
  /// `importEmployees` (with `link` and `progress`). `reserved` is the item
  /// codes' counter the cloud handed out for a products file's new items
  /// without an SKU (`reserveImportCodes`), nil to number on this iPhone.
  @discardableResult
  public static func commit(
    _ ctx: WriteContext, kind: ImportKind, rows: [[String]], mapping: ColumnMapping, options: ImportOptions,
    reserved: ReservedCounter? = nil, link: PwLink? = nil, progress: ((EmployeeImportProgress) -> Void)? = nil
  ) throws -> ImportResult {
    // Employees are saved in batches, not in one transaction.
    if kind == .employees {
      return try importEmployees(ctx, rows: rows, mapping: mapping, options: options, link: link, progress: progress)
    }
    let context = try loadContext(ctx, kind: kind)
    let plan = plan(kind, rows: rows, mapping: mapping, options: options, context: context, in: ctx)
    // A partial trial balance, or stock of part of a file, would leave the books wrong.
    if (kind == .opening || plan.stock != nil) && plan.errors > 0 {
      throw WriteFailure("Fix the rows with problems first. Nothing was imported.")
    }
    if plan.ready == 0 { throw WriteFailure("There is nothing to import.") }
    let words = ImportWords(options: options)
    var result = ImportResult(
      kind: kind, added: plan.ready, updated: nil, salaries: nil, skipped: plan.skipped + plan.errors, newContacts: 0,
      documents: 0, journalNumber: nil, stockEntries: nil)
    let records = plan.rows.compactMap(\.record)
    switch kind {
    case .contacts:
      let items = records.compactMap { record -> ContactRecord? in
        if case .contacts(let item) = record { return item }
        return nil
      }
      try commitContacts(ctx, context, items, options, words, &result)
    case .products:
      let items = records.compactMap { record -> ProductRecord? in
        if case .products(let item) = record { return item }
        return nil
      }
      try commitProducts(ctx, context, items, options, reserved, words, &result)
    case .opening:
      let lines = records.compactMap { record -> OpeningRecord? in
        if case .opening(let line) = record { return line }
        return nil
      }
      try commitOpening(ctx, context, plan, lines, options, words, &result)
    case .documents:
      let items = records.compactMap { record -> DocumentRecord? in
        if case .documents(let item) = record { return item }
        return nil
      }
      commitDocuments(ctx, context, items, options, &result)
    case .employees:
      break
    }
    return result
  }

  /// The client's activity when it is imported.
  private static func logImported(_ ctx: WriteContext, _ client: JSONValue) {
    let id = client["id"]?.string ?? ""
    ctx.logActivity(
      entity: "client", entityId: id, action: "created",
      message: ActivityMessage(
        client["isCustomer"] == .bool(false) ? "Vendor {name} imported" : "Client {name} imported",
        vars: ["name": client["name"]?.string ?? ""], arabic: ["name": client["nameAr"]?.string]),
      refs: ActivityRefs(clientId: id))
  }

  /// `numberContacts(company, existing, fresh)`: new contacts get their
  /// numbers (C-0001…), skipping numbers already used. Returns the company with the rule moved on.
  private static func numberContacts(
    _ ctx: WriteContext, _ company: JSONValue, _ existing: [JSONValue], _ fresh: inout [JSONValue]
  ) -> JSONValue {
    var taken = Set(existing.map { ($0["number"]?.string ?? "").lowercased() })
    var rule = NumberingRule(WebJS.present(company["numbering"]?["client"]) ?? Defaults.defaultNumbering()["client"] ?? .null)
    for index in fresh.indices {
      let allocated = Numbering.allocateNumber(rule, ctx.today) { taken.contains($0.lowercased()) }
      fresh[index] = DcJS.merge(fresh[index], [("number", .string(allocated.number))])
      taken.insert(allocated.number.lowercased())
      rule = allocated.rule
    }
    var numbering = WebJS.spread(company["numbering"])
    numbering["client"] = rule.raw
    return DcJS.merge(company, [("numbering", .object(numbering))])
  }

  /// `openingAccount(company)`: the Opening balance equity account, added when the chart has none.
  @discardableResult
  static func openingAccount(_ ctx: WriteContext, _ company: JSONValue) -> JSONValue {
    let accounts = records(ctx, "accounts")
    if let found = accounts.first(where: { $0["role"]?.string == "opening_balance" && !WebJS.truthy($0["archived"]) })
      ?? accounts.first(where: { $0["role"]?.string == "opening_balance" })
    {
      return found
    }
    let codes = Set(accounts.compactMap { $0["code"]?.string })
    var code = Int(openingAccountSpec.code) ?? 3900
    while codes.contains(String(code)) { code += 1 }
    let account = AwAccounts.create(
      ctx, companyId: company["id"]?.string ?? "",
      [
        "code": .string(String(code)), "name": .string(openingAccountSpec.name),
        "nameAr": .string(openingAccountSpec.nameAr), "type": "equity", "role": "opening_balance",
      ])
    ctx.put("accounts", account)
    ctx.logActivity(
      entity: "account", entityId: account["id"]?.string ?? "", action: "created",
      message: ActivityMessage(
        "Account {code} {name} created", vars: ["code": String(code), "name": openingAccountSpec.name],
        arabic: ["name": openingAccountSpec.nameAr]))
    return account
  }

  /// The numbers of a type already used (`takenNumbers`).
  private static func takenNumbers(_ context: ImportContext, _ type: String) -> Set<String> {
    Set(context.documents.filter { $0["type"]?.string == type }.map { key($0["number"]?.string ?? "") })
  }

  private static func commitContacts(
    _ ctx: WriteContext, _ context: ImportContext, _ items: [ContactRecord], _ options: ImportOptions,
    _ words: ImportWords, _ result: inout ImportResult
  ) throws {
    var clients = items.map(\.client)
    var company = numberContacts(ctx, context.company, context.clients, &clients)
    for client in clients { ctx.put("clients", client) }
    for client in clients { logImported(ctx, client) }
    let withBalance = zip(clients, items).filter { $0.1.openingBalance != 0 }
    if !withBalance.isEmpty {
      try AwBooks.assertUnlocked(company, [options.asOf], options.translator)
      let account = openingAccount(ctx, company)
      var docs: [JSONValue] = []
      var taken: [String: Set<String>] = [:]
      for (client, item) in withBalance {
        let customer = client["isCustomer"] != .bool(false)
        let type =
          customer
          ? (item.openingBalance > 0 ? "invoice" : "credit") : (item.openingBalance > 0 ? "bill" : "vendor_credit")
        var used = taken[type] ?? takenNumbers(context, type)
        let clientNumber = client["number"]?.string ?? ""
        var number = "OB-\(clientNumber)"
        var n = 2
        while used.contains(key(number)) {
          number = "OB-\(clientNumber)-\(n)"
          n += 1
        }
        used.insert(key(number))
        taken[type] = used
        let doc = openingDocument(
          ctx, company, type,
          OpeningInput(
            number: number, clientId: client["id"]?.string ?? "", issueDate: options.asOf, dueDate: options.asOf,
            amount: abs(item.openingBalance), reference: nil, notes: nil, fileName: options.fileName,
            accountId: account["id"]?.string),
          words)
        docs.append(DcDocuments.applyTotals(ctx, doc, paid: 0, client: client))
      }
      for doc in docs { ctx.put("documents", doc) }
      for doc in docs { logOpeningDocument(ctx, doc) }
      result.documents = docs.count
    }
    company = DcJS.merge(company, [("updatedAt", .string(ctx.stamp))])
    ctx.put("companies", company)
  }

  private static func logOpeningDocument(_ ctx: WriteContext, _ doc: JSONValue) {
    let id = doc["id"]?.string ?? ""
    ctx.logActivity(
      entity: doc["type"]?.string ?? "", entityId: id, action: "created",
      message: ActivityMessage("Opening balance {number} added", vars: ["number": doc["number"]?.string ?? ""]),
      refs: ActivityRefs(clientId: doc["clientId"]?.string, documentId: id))
  }

  private static func commitProducts(
    _ ctx: WriteContext, _ context: ImportContext, _ items: [ProductRecord], _ options: ImportOptions,
    _ reserved: ReservedCounter?, _ words: ImportWords, _ result: inout ImportResult
  ) throws {
    var company = context.company
    var fresh = items.filter { $0.source == .new }.map(\.product)
    // New items without an SKU get the next item codes, as when saved one by one.
    let uncoded =
      WebJS.truthy(company["items"]?["autoSku"])
      ? fresh.indices.filter { WebJS.trim(fresh[$0]["sku"]?.string ?? "").isEmpty } : []
    if !uncoded.isEmpty {
      var taken = Set((context.products + fresh).map { InventoryWrites.skuKey($0["sku"]) }.filter { !$0.isEmpty })
      let next = InventoryWrites.nextItemCodes(
        company, taken: &taken, count: uncoded.count, today: ctx.today, reserved: reserved)
      for (n, index) in uncoded.enumerated() {
        fresh[index] = DcJS.merge(fresh[index], [("sku", .string(next.codes[n]))])
      }
      var numbering = WebJS.spread(company["numbering"])
      numbering["product"] = next.rule.raw
      company = DcJS.merge(company, [("numbering", .object(numbering))])
      ctx.put("companies", DcJS.merge(company, [("updatedAt", .string(ctx.stamp))]))
    }
    for product in fresh { ctx.put("products", product) }
    for product in fresh {
      ctx.logActivity(
        entity: "product", entityId: product["id"]?.string ?? "", action: "created",
        message: ActivityMessage(
          "Item {name} imported", vars: ["name": product["name"]?.string ?? ""],
          arabic: ["name": product["nameAr"]?.string]))
    }
    let changed = items.filter { $0.source == .existing && $0.update }.map(\.product)
    if !changed.isEmpty {
      for product in changed { ctx.put("products", DcJS.merge(product, [("updatedAt", .string(ctx.stamp))])) }
      for product in changed {
        ctx.logActivity(
          entity: "product", entityId: product["id"]?.string ?? "", action: "updated",
          message: ActivityMessage("Item {name} updated", vars: ["name": product["name"]?.string ?? ""]))
      }
      // The cost price values sales made before any stock had a cost.
      let before = Dictionary(
        context.products.map { ($0["id"]?.string ?? "", $0) }, uniquingKeysWith: { _, last in last })
      let recosted = changed.filter { p in
        InventoryWrites.productKind(p) == "stock"
          && (before[p["id"]?.string ?? ""]?["costPrice"] ?? .null) != (p["costPrice"] ?? .null)
      }.compactMap { $0["id"]?.string }
      InventoryWrites.recost(ctx, company, recosted)
    }
    if fresh.contains(where: { InventoryWrites.productKind($0) == "stock" }) {
      IwAccounts.ensureStockAccounts(ctx, company)
      InventoryWrites.ensureDefaultWarehouse(ctx)
    }
    result.added = fresh.count
    result.updated = changed.count
    // The stock entries name the items by id: new items' codes don't change that.
    result.stockEntries = try postImportedStock(ctx, company, items, options, words)
  }

  /// `postImportedStock(company, items, options)`: one opening stock entry
  /// per warehouse for items without stock history, then one count
  /// adjustment per warehouse for the differences of items with history.
  private static func postImportedStock(
    _ ctx: WriteContext, _ company: JSONValue, _ items: [ProductRecord], _ options: ImportOptions,
    _ words: ImportWords
  ) throws -> [ImportedStockEntry] {
    let stocked = items.compactMap { item in item.stock.map { (item.product["id"]?.string ?? "", $0) } }
    let opening = stocked.filter { $0.1.kind == .opening && $0.1.quantity > 0 }
    let counts = stocked.filter {
      $0.1.kind == .count && IwDecimal.compare(IwDecimal($0.1.quantity), IwDecimal($0.1.onRecord)) != 0
    }
    if opening.isEmpty && counts.isEmpty { return [] }
    let main =
      stocked.contains { $0.1.warehouseId.isEmpty }
      ? (InventoryWrites.ensureDefaultWarehouse(ctx)["id"]?.string ?? "") : ""
    // Opening stock is booked against opening balance equity.
    if !opening.isEmpty { openingAccount(ctx, company) }
    let current = ctx.get("companies", company["id"]?.string ?? "") ?? company
    func byWarehouse(_ rows: [(String, ProductStock)]) -> [(String, [(String, ProductStock)])] {
      var order: [String] = []
      var groups: [String: [(String, ProductStock)]] = [:]
      for row in rows {
        let id = row.1.warehouseId.isEmpty ? main : row.1.warehouseId
        if groups[id] == nil { order.append(id) }
        groups[id, default: []].append(row)
      }
      return order.map { ($0, groups[$0] ?? []) }
    }
    let reference = options.fileName
    let notes = words.t("Imported from {file}.", ["file": options.fileName.isEmpty ? "CSV" : options.fileName])
    var entries: [JSONValue] = []
    for (warehouseId, rows) in byWarehouse(opening) {
      let input = InventoryWrites.StockEntryInput(
        kind: "opening", date: options.asOf, warehouseId: warehouseId, reference: reference, notes: notes,
        lines: rows.map { .init(productId: $0.0, quantity: $0.1.quantity, unitCost: $0.1.unitCost) })
      entries.append(try InventoryWrites.addStockEntry(ctx, current, input))
    }
    for (warehouseId, rows) in byWarehouse(counts) {
      let input = InventoryWrites.StockEntryInput(
        kind: "adjustment", date: options.asOf, warehouseId: warehouseId, reason: "count", reference: reference,
        notes: notes,
        lines: rows.map {
          .init(productId: $0.0, quantity: IwDecimal($0.1.quantity).minus(IwDecimal($0.1.onRecord)).toNumber())
        })
      entries.append(try InventoryWrites.addStockEntry(ctx, current, input))
    }
    return entries.map {
      ImportedStockEntry(
        id: $0["id"]?.string ?? "", number: $0["number"]?.string ?? "", kind: $0["kind"]?.string ?? "")
    }
  }

  private static func commitOpening(
    _ ctx: WriteContext, _ context: ImportContext, _ plan: ImportPlan, _ lines: [OpeningRecord],
    _ options: ImportOptions, _ words: ImportWords, _ result: inout ImportResult
  ) throws {
    let company = context.company
    let precision = Money.precision(company["currency"]?.string ?? "")
    let account = openingAccount(ctx, company)
    var journalLines = lines.map { line in
      AwJournals.newLine(
        ctx,
        [
          "accountId": .string(line.accountId), "description": .string(line.description),
          "debit": .number(line.debit), "credit": .number(line.credit),
        ])
    }
    let difference = plan.totals.difference
    if difference != 0 {
      journalLines.append(
        AwJournals.newLine(
          ctx,
          [
            "accountId": account["id"] ?? .null, "description": .string(openingAccountSpec.name),
            "debit": .number(difference < 0 ? IwMoney.fromMinor(-difference, precision) : 0),
            "credit": .number(difference > 0 ? IwMoney.fromMinor(difference, precision) : 0),
          ]))
    }
    // One account against itself: nothing moves.
    if journalLines.count < 2 { throw WriteFailure("There is nothing to import.") }
    let draft = AwJournals.create(
      ctx, companyId: company["id"]?.string ?? "",
      [
        "date": .string(options.asOf), "reference": .string(words.t("Opening balances")),
        "notes": .string(words.t("Imported from {file}.", ["file": options.fileName.isEmpty ? "CSV" : options.fileName])),
        "lines": .array(journalLines),
      ])
    let journal = try AwJournals.save(ctx, draft, tr: options.translator)
    // saveJournal may have advanced the journal numbering.
    let current = ctx.get("companies", company["id"]?.string ?? "") ?? company
    let before = current["openingBalances"]?["journalIds"]?.array ?? []
    ctx.put(
      "companies",
      DcJS.merge(
        current,
        [
          (
            "openingBalances",
            .object(["date": .string(options.asOf), "journalIds": .array(before + [journal["id"] ?? .null])])
          ),
          ("updatedAt", .string(ctx.stamp)),
        ]))
    result.journalNumber = journal["number"]?.string
  }

  private static func commitDocuments(
    _ ctx: WriteContext, _ context: ImportContext, _ items: [DocumentRecord], _ options: ImportOptions,
    _ result: inout ImportResult
  ) {
    var company = context.company
    var fresh = items.compactMap(\.newContact)
    if !fresh.isEmpty {
      company = numberContacts(ctx, company, context.clients, &fresh)
      for client in fresh { ctx.put("clients", client) }
      ctx.put("companies", DcJS.merge(company, [("updatedAt", .string(ctx.stamp))]))
      for client in fresh { logImported(ctx, client) }
    }
    for item in items {
      guard let promote = item.promote, let id = promote["id"]?.string, let current = ctx.get("clients", id) else {
        continue
      }
      let role = options.documentType == .invoice ? "isCustomer" : "isVendor"
      ctx.put("clients", DcJS.merge(current, [(role, .bool(true)), ("updatedAt", .string(ctx.stamp))]))
    }
    let account = openingAccount(ctx, company)
    let clients = Dictionary(
      (context.clients + fresh).map { ($0["id"]?.string ?? "", $0) }, uniquingKeysWith: { _, last in last })
    let docs = items.map { item -> JSONValue in
      let lines = (item.doc["items"]?.array ?? []).map { DcJS.merge($0, [("accountId", account["id"] ?? .null)]) }
      let doc = DcJS.merge(item.doc, [("items", .array(lines))])
      return DcDocuments.applyTotals(ctx, doc, paid: 0, client: clients[doc["clientId"]?.string ?? ""])
    }
    for doc in docs { ctx.put("documents", doc) }
    for doc in docs { logOpeningDocument(ctx, doc) }
    result.newContacts = fresh.count
    result.documents = docs.count
  }
}
