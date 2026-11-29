import Foundation

/// The port of src/db/import.ts: bringing a business's records over from a
/// spreadsheet or another system (customers and vendors, products and
/// services with their stock, opening balances, the invoices and bills
/// still open on the day the business starts here, and employees).
///
/// `plan` checks every row without writing anything (the preview);
/// `commit` plans again in the action's `WriteContext` and writes the rows
/// that are ready, so the books never hold half an import. Ids and the
/// clock come from the context, in the web's order, so the records are the
/// web's.
public enum ImportWrites {
  /// `OPENING_ITEM`: the only line of an opening document.
  public static let openingItem = (name: "Opening balance", nameAr: "رصيد افتتاحي")
  static let openingAccountSpec = (code: "3900", name: "Opening balance equity", nameAr: "أرصدة افتتاحية")

  /// `key(text)`.
  static func key(_ text: String) -> String { ImportColumns.normalizeHeader(text) }

  /// `cellsOf(kind, row, mapping)`: the row's values by column key.
  static func cellsOf(_ kind: ImportKind, _ row: [String], _ mapping: ColumnMapping) -> [String: String] {
    var cells: [String: String] = [:]
    for column in ImportColumns.columns(kind) {
      guard let index = mapping[column.key], index >= 0, index < row.count else {
        cells[column.key] = ""
        continue
      }
      cells[column.key] = WebJS.trim(row[index])
    }
    return cells
  }

  /// The decimal places of a number as decimal.js counts them (`dec(n).decimalPlaces()`).
  static func decimalPlaces(_ value: Double) -> Int {
    let d = IwDecimal(value)
    return d.isZero ? 0 : max(0, -d.exponent)
  }

  /// `readMoney(value, currency, places)`: an amount, or what is wrong with it.
  static func readMoney(_ value: String, _ currency: String, _ words: ImportWords, places: Int? = nil) -> MoneyCell {
    guard let amount = ImportFile.parseAmount(value) else {
      return .problem(words.issue(.error, "“{value}” is not an amount.", ["value": .text(value)]))
    }
    let allowed = places ?? Money.precision(currency)
    if decimalPlaces(amount) > allowed {
      return .problem(
        words.issue(
          .error, "Amounts in {currency} have at most {places} decimals.",
          ["currency": .text(currency), "places": .number(Double(allowed))]))
    }
    return .amount(amount)
  }

  /// An amount read from a cell, or what is wrong with it.
  enum MoneyCell {
    case amount(Double)
    case problem(RowIssue)
  }

  /// `contactRole(value, fallback)`.
  static func contactRole(_ value: String, _ fallback: ImportOptions.ContactType)
    -> (customer: Bool, vendor: Bool, known: Bool)
  {
    let v = key(value)
    if v.isEmpty { return (fallback == .customer, fallback == .vendor, true) }
    if ["both", "كلاهما", "عميل ومورد", "customer and vendor", "customer vendor"].contains(v) { return (true, true, true) }
    if ["customer", "client", "عميل", "العميل", "زبون"].contains(v) { return (true, false, true) }
    if ["vendor", "supplier", "مورد", "المورد"].contains(v) { return (false, true, true) }
    return (fallback == .customer, fallback == .vendor, false)
  }

  /// `countryCode(value)`: Kuwait when empty, two letters as they are, else a country's name.
  static func countryCode(_ value: String) -> String? {
    let v = WebJS.trim(value)
    if v.isEmpty { return "KW" }
    let s = Array(v.unicodeScalars)
    if s.count == 2, s.allSatisfy({ ($0.value | 0x20) >= 0x61 && ($0.value | 0x20) <= 0x7A }) { return v.uppercased() }
    let wanted = key(v)
    return countryNames.en[wanted] ?? countryNames.ar[wanted]
  }

  /// The countries by their names in English and in Arabic, as `countryOptions(locale)` lists them (the first wins).
  private static let countryNames: (en: [String: String], ar: [String: String]) = {
    func names(_ locale: String) -> [String: String] {
      var table: [String: String] = [:]
      for option in Geo.countryOptions(locale: locale) where table[key(option.label)] == nil {
        table[key(option.label)] = option.value
      }
      return table
    }
    return (names("en"), names("ar"))
  }()

  /// `contactKeys(c)`: all the names a contact is known by.
  static func contactKeys(_ c: JSONValue) -> [String] {
    [c["name"]?.string ?? "", c["nameAr"]?.string ?? "", c["number"]?.string ?? ""].map(key).filter { !$0.isEmpty }
  }

  /// `isValidEmail(value)` (src/lib/email.ts).
  static func isValidEmail(_ value: String) -> Bool {
    let s = Array(WebJS.trim(value).unicodeScalars)
    guard !s.contains(where: WebJS.isSpace), s.filter({ $0 == "@" }).count == 1, let at = s.firstIndex(of: "@"),
      at > 0
    else { return false }
    let domain = Array(s[(at + 1)...])
    guard domain.count >= 3 else { return false }
    return domain[1..<(domain.count - 1)].contains(".")
  }

  /// `statusOf(issues)`.
  static func statusOf(_ issues: [RowIssue]) -> RowStatus {
    if issues.contains(where: { $0.level == .error }) { return .error }
    if issues.contains(where: { $0.level == .skip }) { return .skipped }
    return .ready
  }

  /// `createClient(companyId, overrides)` with the action's next id.
  static func newClient(_ ctx: WriteContext, _ companyId: String, _ overrides: [String: JSONValue]) -> JSONValue {
    var fields = WebJS.spread(Defaults.createClient(companyId: companyId, overrides, now: ctx.now))
    fields["id"] = .string(ctx.newId())
    return .object(fields)
  }

  /// The lock date and its message.
  struct Lock {
    let date: String?
    let words: ImportWords

    init(_ company: JSONValue, _ words: ImportWords) {
      date = IwAccountingSettings(company).lockDate
      self.words = words
    }

    func locks(_ day: String) -> Bool {
      guard let date else { return false }
      return !WebJS.less(date, day)
    }

    var issue: RowIssue {
      words.issue(.error, "This is on or before the lock date ({date}).", ["date": .date(date ?? "")])
    }
  }

  // MARK: Planning

  /// `planImport(kind, rows, mapping, options, ctx)`: checks every row of a
  /// file (the first row holds the column names) and prepares the records
  /// to add. Nothing is written; the records take their ids from `ctx`.
  public static func plan(
    _ kind: ImportKind, rows: [[String]], mapping: ColumnMapping, options: ImportOptions, context: ImportContext,
    in ctx: WriteContext
  ) -> ImportPlan {
    var plan = ImportPlan(kind: kind)
    let body = Array(rows.dropFirst())
    if !ImportColumns.missing(kind, mapping).isEmpty || body.isEmpty { return plan }
    let words = ImportWords(options: options)
    switch kind {
    case .employees:
      planEmployees(&plan, body, mapping, options, context, headers: rows.first ?? [], words, ctx)
    case .contacts:
      planContacts(&plan, body, mapping, options, context, words, ctx)
    case .products:
      planProducts(&plan, body, mapping, options, context, words, ctx)
    case .opening:
      planOpening(&plan, body, mapping, options, context, words)
    case .documents:
      planDocuments(&plan, body, mapping, options, context, words, ctx)
    }
    plan.finish()
    return plan
  }

  private static func planContacts(
    _ plan: inout ImportPlan, _ body: [[String]], _ mapping: ColumnMapping, _ options: ImportOptions,
    _ context: ImportContext, _ words: ImportWords, _ ctx: WriteContext
  ) {
    let company = context.company
    let currency = company["currency"]?.string ?? ""
    let lock = Lock(company, words)
    var seen = Set(context.clients.flatMap(contactKeys))
    for (i, row) in body.enumerated() {
      let cells = cellsOf(.contacts, row, mapping)
      let cell = { (key: String) in cells[key] ?? "" }
      var issues: [RowIssue] = []
      let name = cell("name").isEmpty ? cell("nameAr") : cell("name")
      if name.isEmpty { issues.append(words.issue(.error, "Enter a name.")) }
      let names = [cell("name"), cell("nameAr")].map(key).filter { !$0.isEmpty }
      if !name.isEmpty && names.contains(where: seen.contains) {
        issues.append(words.issue(.skip, "{name} is already in your contacts.", ["name": .text(name)]))
      }
      let role = contactRole(cell("type"), options.contactType)
      if !role.known {
        issues.append(
          words.issue(
            .warning, "Type “{value}” not recognised; imported as set above.", ["value": .text(cell("type"))]))
      }
      let country = countryCode(cell("country"))
      if country == nil {
        issues.append(
          words.issue(
            .warning, "Country “{value}” not recognised; Kuwait is used.", ["value": .text(cell("country"))]))
      }
      var phone = Money.normalizeDigits(cell("phone"))
      if !phone.isEmpty && (country ?? "KW") == "KW" {
        if let normalized = Kuwait.normalizeKuwaitPhone(phone) {
          phone = normalized
        } else {
          issues.append(words.issue(.warning, "Phone number kept as written."))
        }
      }
      if !cell("email").isEmpty && !isValidEmail(cell("email")) {
        issues.append(words.issue(.warning, "The email address looks wrong."))
      }
      let civilId = WebJS.removing(Money.normalizeDigits(cell("civilId")), where: WebJS.isSpace)
      if !civilId.isEmpty && !Kuwait.isValidCivilId(civilId) {
        issues.append(words.issue(.warning, "The Civil ID looks wrong."))
      }
      let governorate = cell("governorate").isEmpty ? nil : Kuwait.findGovernorate(cell("governorate"))
      let area = cell("area").isEmpty ? nil : Kuwait.findArea(cell("area"))
      var openingBalance = 0.0
      if !cell("openingBalance").isEmpty {
        switch readMoney(cell("openingBalance"), currency, words) {
        case .problem(let problem): issues.append(problem)
        case .amount(let amount): openingBalance = amount
        }
      }
      if openingBalance != 0 && lock.locks(options.asOf) { issues.append(lock.issue) }
      var paymentTermsDays: JSONValue = .null
      if !cell("paymentTerms").isEmpty {
        let kept = Money.normalizeDigits(cell("paymentTerms")).unicodeScalars.filter { WebJS.isDigit($0) || $0 == "." }
        let text = String(String.UnicodeScalarView(kept))
        let days = jsNumber(text)
        if let days, days.rounded(.towardZero) == days, days >= 0, days <= 3650 {
          paymentTermsDays = .number(days)
        } else {
          issues.append(words.issue(.warning, "Payment terms should be a number of days."))
        }
      }
      let status = statusOf(issues)
      var record: ImportRecord?
      if status == .ready {
        for n in names { seen.insert(n) }
        var address = WebJS.spread(Geo.emptyAddress(country ?? "KW"))
        address["line1"] = .string(cell("line1"))
        address["city"] = .string(area?.en ?? cell("area"))
        address["state"] = .string(governorate?.name.en ?? cell("governorate"))
        address["postalCode"] = .string(cell("postalCode"))
        for part in ["block", "street", "avenue", "building", "floor", "unit", "paci"] where !cell(part).isEmpty {
          address[part] = .string(cell(part))
        }
        let notes = [cell("crNumber").isEmpty ? "" : "\(words.t("CR No.")): \(cell("crNumber"))", cell("notes")]
          .filter { !$0.isEmpty }
        let email = WebJS.trim(cell("email"))
        var contacts: [JSONValue] = []
        if !cell("contactPerson").isEmpty || !email.isEmpty {
          let person = [cell("contactPerson"), cell("name"), cell("nameAr")].first { !$0.isEmpty } ?? ""
          contacts.append([
            "id": .string(ctx.shortId()), "name": .string(person), "email": .string(email), "phone": .string(phone),
            "primary": true,
          ])
        }
        var overrides: [String: JSONValue] = [
          "name": .string(WebJS.trim(name)), "email": .string(email), "phone": .string(phone),
          "taxId": .string(cell("taxId")), "address": .object(address), "contacts": .array(contacts),
          "paymentTermsDays": paymentTermsDays, "notes": .string(notes.joined(separator: "\n")),
          "isCustomer": .bool(role.customer), "isVendor": .bool(role.vendor),
        ]
        if !cell("nameAr").isEmpty { overrides["nameAr"] = .string(WebJS.trim(cell("nameAr"))) }
        if !civilId.isEmpty { overrides["civilId"] = .string(civilId) }
        let client = newClient(ctx, company["id"]?.string ?? "", overrides)
        record = .contacts(ContactRecord(client: client, openingBalance: openingBalance))
      }
      plan.rows.append(PlannedRow(line: i + 2, status: status, issues: issues, cells: cells, record: record))
    }
  }

  /// `Number(text)` for text of digits and dots: "" is 0, more than one dot (or a dot alone) isn't a number.
  static func jsNumber(_ text: String) -> Double? {
    if text.isEmpty { return 0 }
    if text == "." || text.filter({ $0 == "." }).count > 1 { return nil }
    var t = text
    if t.hasPrefix(".") { t = "0" + t }
    if t.hasSuffix(".") { t += "0" }
    return Double(t)
  }

  private static func planOpening(
    _ plan: inout ImportPlan, _ body: [[String]], _ mapping: ColumnMapping, _ options: ImportOptions,
    _ context: ImportContext, _ words: ImportWords
  ) {
    let company = context.company
    let currency = company["currency"]?.string ?? ""
    let precision = Money.precision(currency)
    let lock = Lock(company, words)
    var byCode: [String: JSONValue] = [:]
    for a in context.accounts { byCode[key(a["code"]?.string ?? "")] = a }
    // Two accounts with the same name can't be told apart (nil).
    var byName: [String: JSONValue?] = [:]
    for a in context.accounts {
      for n in [a["name"]?.string ?? "", a["nameAr"]?.string ?? ""].map(key) where !n.isEmpty {
        byName[n] = byName[n] != nil ? .some(nil) : .some(a)
      }
    }
    if lock.locks(options.asOf) {
      plan.rows = body.enumerated().map { i, row in
        PlannedRow(line: i + 2, status: .error, issues: [lock.issue], cells: cellsOf(.opening, row, mapping), record: nil)
      }
      return
    }
    var debits = 0
    var credits = 0
    for (i, row) in body.enumerated() {
      var cells = cellsOf(.opening, row, mapping)
      let cell = { (key: String) in cells[key] ?? "" }
      var issues: [RowIssue] = []
      let account: JSONValue? =
        !cell("code").isEmpty
        ? byCode[key(cell("code"))]
        : !cell("account").isEmpty ? (byName[key(cell("account"))] ?? nil) : nil
      if cell("code").isEmpty && cell("account").isEmpty {
        issues.append(words.issue(.error, "Enter the account code."))
      } else if account == nil {
        issues.append(
          !cell("code").isEmpty
            ? words.issue(.error, "No account has the code {code}.", ["code": .text(cell("code"))])
            : words.issue(.error, "No account is called {name}.", ["name": .text(cell("account"))]))
      } else if let role = account?["role"]?.string, role == "receivable" || role == "payable" {
        issues.append(
          role == "receivable"
            ? words.issue(.error, "Receivables come from open invoices. Import them as open invoices instead.")
            : words.issue(.error, "Payables come from open bills. Import them as open bills instead."))
      }
      var debit = 0.0
      var credit = 0.0
      let read = { (value: String) -> Double in
        if value.isEmpty { return 0 }
        switch readMoney(value, currency, words) {
        case .problem(let problem):
          issues.append(problem)
          return 0
        case .amount(let amount):
          return amount
        }
      }
      if !cell("debit").isEmpty || !cell("credit").isEmpty {
        debit = read(cell("debit"))
        credit = read(cell("credit"))
        // A negative debit is a credit and the other way round.
        if debit < 0 { (credit, debit) = (credit - debit, 0) }
        if credit < 0 { (debit, credit) = (debit - credit, 0) }
        if debit != 0 && credit != 0 {
          issues.append(words.issue(.error, "Give a debit or a credit on each row, not both."))
        }
      } else if !cell("balance").isEmpty {
        let balance = read(cell("balance"))
        if balance > 0 { debit = balance } else { credit = -balance }
      }
      if issues.isEmpty && debit == 0 && credit == 0 { issues.append(words.issue(.skip, "No amount.")) }
      let status = statusOf(issues)
      var record: ImportRecord?
      if status == .ready, let account {
        debits += IwMoney.toMinor(debit, precision)
        credits += IwMoney.toMinor(credit, precision)
        record = .opening(
          OpeningRecord(
            accountId: account["id"]?.string ?? "", debit: debit, credit: credit,
            description: account["name"]?.string ?? ""))
        cells["matched"] = words.options.translator.localName(account["name"]?.string ?? "", account["nameAr"]?.string)
      }
      plan.rows.append(PlannedRow(line: i + 2, status: status, issues: issues, cells: cells, record: record))
    }
    plan.totals = (debits, credits, debits - credits)
    // Stock imported with the items is in the books already.
    let inventory = IwAccounts.stockAccounts(context.accounts, template: IwAccountingSettings(company).template)
      .inventory
    let onInventory = plan.rows.contains { row in
      guard case .opening(let line)? = row.record else { return false }
      return line.accountId == inventory?["id"]?.string && line.debit > 0
    }
    if onInventory, let stock = context.openingStock, stock != 0 { plan.openingStock = stock }
  }

  private static func planDocuments(
    _ plan: inout ImportPlan, _ body: [[String]], _ mapping: ColumnMapping, _ options: ImportOptions,
    _ context: ImportContext, _ words: ImportWords, _ ctx: WriteContext
  ) {
    let company = context.company
    let currency = company["currency"]?.string ?? ""
    let lock = Lock(company, words)
    let type = options.documentType.rawValue
    let sales = options.documentType == .invoice
    var taken = Set(context.documents.filter { $0["type"]?.string == type }.map { key($0["number"]?.string ?? "") })
    var contacts: [String: JSONValue] = [:]
    for c in context.clients {
      for k in contactKeys(c) where contacts[k] == nil { contacts[k] = c }
    }
    var created: [String: JSONValue] = [:]
    var promoted = Set<String>()
    for (i, row) in body.enumerated() {
      let cells = cellsOf(.documents, row, mapping)
      let cell = { (key: String) in cells[key] ?? "" }
      var issues: [RowIssue] = []
      if cell("number").isEmpty {
        issues.append(words.issue(.error, "Enter the document number."))
      } else if taken.contains(key(cell("number"))) {
        issues.append(words.issue(.skip, "Number {number} is already used.", ["number": .text(cell("number"))]))
      }
      if cell("contact").isEmpty {
        issues.append(words.issue(.error, sales ? "Enter the customer." : "Enter the vendor."))
      }
      let date = cell("date").isEmpty ? nil : ImportFile.readFileDate(cell("date"), options.dateFormat)
      if cell("date").isEmpty {
        issues.append(words.issue(.error, "Enter the date."))
      } else if let date {
        if lock.locks(date) { issues.append(lock.issue) }
      } else {
        issues.append(words.issue(.error, "“{value}” is not a date.", ["value": .text(cell("date"))]))
      }
      var dueDate: String?
      if !cell("dueDate").isEmpty {
        dueDate = ImportFile.readFileDate(cell("dueDate"), options.dateFormat)
        if dueDate == nil {
          issues.append(words.issue(.error, "“{value}” is not a date.", ["value": .text(cell("dueDate"))]))
        } else if let date, let due = dueDate, WebJS.less(due, date) {
          issues.append(words.issue(.error, "The due date is before the date."))
        }
      }
      var amount = 0.0
      if cell("amount").isEmpty {
        issues.append(words.issue(.error, "Enter the amount due."))
      } else {
        switch readMoney(cell("amount"), currency, words) {
        case .problem(let problem): issues.append(problem)
        case .amount(let value):
          if value <= 0 {
            issues.append(words.issue(.error, "The amount due must be more than zero."))
          } else {
            amount = value
          }
        }
      }
      let contactKey = key(cell("contact"))
      let existing = contactKey.isEmpty ? nil : contacts[contactKey]
      let status = statusOf(issues)
      var record: ImportRecord?
      if status == .ready, let date {
        taken.insert(key(cell("number")))
        var contact = existing ?? created[contactKey]
        var newContact: JSONValue?
        var promote: JSONValue?
        if contact == nil {
          let fresh = newClient(
            ctx, company["id"]?.string ?? "",
            [
              "name": .string(cell("contact")), "address": Geo.emptyAddress("KW"), "isCustomer": .bool(sales),
              "isVendor": .bool(!sales),
            ])
          newContact = fresh
          created[contactKey] = fresh
          contact = fresh
          issues.append(
            words.issue(
              .info, sales ? "New customer {name} will be added." : "New vendor {name} will be added.",
              ["name": .text(cell("contact"))]))
        } else if let existing, let id = existing["id"]?.string, !promoted.contains(id) {
          let missingRole = sales ? existing["isCustomer"] == .bool(false) : !WebJS.truthy(existing["isVendor"])
          if missingRole {
            promote = existing
            promoted.insert(id)
          }
        }
        let terms = DcJS.orElse(contact?["paymentTermsDays"], company["defaults"]?["paymentTermsDays"])
        let doc = openingDocument(
          ctx, company, type,
          OpeningInput(
            number: cell("number"), clientId: contact?["id"]?.string ?? "", issueDate: date,
            dueDate: dueDate ?? ISODates.addDays(date, DcDocuments.days(terms)), amount: amount,
            reference: cell("reference"), notes: cell("notes"), fileName: options.fileName, accountId: nil),
          words)
        record = .documents(DocumentRecord(doc: doc, newContact: newContact, promote: promote))
      }
      plan.rows.append(PlannedRow(line: i + 2, status: status, issues: issues, cells: cells, record: record))
    }
    plan.newContacts = created.count
  }

  struct OpeningInput {
    var number: String
    var clientId: String
    var issueDate: String
    var dueDate: String?
    var amount: Double
    var reference: String?
    var notes: String?
    var fileName: String
    var accountId: String?
  }

  /// `openingDocument(company, type, input)`: an issued document for money
  /// owed before the books start here, its only line the opening balance.
  static func openingDocument(
    _ ctx: WriteContext, _ company: JSONValue, _ type: String, _ input: OpeningInput, _ words: ImportWords
  ) -> JSONValue {
    let item: JSONValue = [
      "id": .string(ctx.shortId()), "kind": "item", "productId": .null, "name": .string(openingItem.name),
      "nameAr": .string(openingItem.nameAr), "description": "", "quantity": 1, "unit": "",
      "unitPrice": .number(input.amount), "discount": 0, "discountType": "percent", "taxes": [],
      "accountId": input.accountId.map(JSONValue.string) ?? .null,
    ]
    let purchase = type == "bill" || type == "vendor_credit"
    let privateNotes = [
      words.t("Opening balance imported from {file}.", ["file": input.fileName.isEmpty ? "CSV" : input.fileName]),
      input.notes ?? "",
    ].filter { !$0.isEmpty }.joined(separator: "\n")
    var patch: DcPatch = [
      ("number", .string(input.number)), ("status", "sent"), ("clientId", .string(input.clientId)),
      ("issueDate", .string(input.issueDate)),
      ("dueDate", type == "invoice" || type == "bill" ? (input.dueDate.map(JSONValue.string) ?? .null) : .null),
      ("currency", company["currency"] ?? .null), ("items", .array([item])), ("pricesIncludeTax", false),
    ]
    patch.append(purchase ? ("vendorReference", .string(input.reference ?? "")) : ("poNumber", .string(input.reference ?? "")))
    patch += [("privateNotes", .string(privateNotes)), ("sentAt", .string(ctx.stamp))]
    return DcDocuments.createDocument(ctx, companyId: company["id"]?.string ?? "", type: type, patch)
  }
}
