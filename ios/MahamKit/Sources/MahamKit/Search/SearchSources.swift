import Foundation

// What search finds among a company's records, ported from the web's
// `recordEntries` and `otherCompanyEmployeeEntries`
// (`src/features/search/sources.ts`), the document finder's list of files
// (`loadFileIndex`, `src/features/files/file-index.ts`) and `isPeopleItem`
// (`src/features/search/recent.ts`). Pure: it reads raw records and
// builds entries, on any thread.

/// A company's records, as the sync engine keeps them (raw JSON).
public struct SearchRecords: Sendable {
  /// The company record: its settings say what the document finder adds.
  public var company: JSONValue
  public var clients: [JSONValue] = []
  public var products: [JSONValue] = []
  public var employees: [JSONValue] = []
  public var documents: [JSONValue] = []
  public var payments: [JSONValue] = []
  /// The documents register (`complianceDocuments`).
  public var papers: [JSONValue] = []
  public var vehicles: [JSONValue] = []
  public var expenses: [JSONValue] = []
  public var assets: [JSONValue] = []
  public var securityCheques: [JSONValue] = []
  /// For the files: the files themselves and the records only files are kept with.
  public var attachments: [JSONValue] = []
  public var renewals: [JSONValue] = []
  public var employeeLetters: [JSONValue] = []
  public var letterTemplates: [JSONValue] = []

  public init(company: JSONValue) {
    self.company = company
  }
}

/// The words and formats of the interface (`SearchFormat`, `t`). Amounts
/// are written when shown (`SearchEntry.amount`).
public struct SearchWords: Sendable {
  public let translator: I18n.Translator
  /// "30/11/2026", "" when there is no date.
  public let date: @Sendable (String?) -> String
  /// Today ("2026-11-30"), for "Overdue" and "Expired".
  public let today: String

  public init(
    translator: I18n.Translator, today: String, date: @escaping @Sendable (String?) -> String
  ) {
    self.translator = translator
    self.today = today
    self.date = date
  }

  func t(_ key: String, _ vars: [String: String] = [:]) -> String { translator.t(key, vars) }

  /// `localName(record)`: the Arabic name in Arabic when there is one.
  func name(_ record: JSONValue?, _ key: String = "name") -> String {
    guard let record, case .object = record else { return "" }
    return translator.localName(record.seStr(key), record[key + "Ar"]?.string)
  }
}

/// A file of the company with what it is kept with (`FileEntry`).
public struct SearchFile: Sendable, Equatable {
  public let id: String
  public let name: String
  /// What it is kept with ("Bill BILL-0004", an employee's name).
  public let owner: String
  /// More about that: the vendor, "Personnel file", whom a paper belongs to.
  public let detail: String
  /// The page of what it is kept with; nil when there is none.
  public let to: String?
  public let date: String?
  /// Payroll and people data, or a confidential paper's.
  public let isPrivate: Bool
  public let kind: String
  public let terms: [String]
  public let numbers: [String]
}

public enum SearchSources {
  /// The documents search finds (`SEARCHED_DOCUMENTS`): every type.
  public static let documentTypes = [
    "invoice", "quote", "credit", "proforma", "sales_order", "delivery_note", "bill", "vendor_credit",
    "purchase_order",
  ]

  /// `DOCUMENT_LABELS[type].singular`: English keys.
  public static let documentLabels: [String: String] = [
    "invoice": "Invoice", "quote": "Quote", "credit": "Credit note", "proforma": "Proforma invoice",
    "sales_order": "Sales order", "delivery_note": "Delivery note", "bill": "Bill", "vendor_credit": "Vendor credit",
    "purchase_order": "Purchase order",
  ]

  /// `DOCUMENT_ROUTES`.
  public static let documentRoutes: [String: String] = [
    "invoice": "/invoices", "quote": "/quotes", "credit": "/credits", "bill": "/bills",
    "vendor_credit": "/vendor-credits", "proforma": "/proformas", "sales_order": "/sales-orders",
    "purchase_order": "/purchase-orders", "delivery_note": "/delivery-notes",
  ]

  /// `STATUS_META[status].label`: English keys; a status a newer version saved is "Unknown status".
  static let statusLabels: [String: String] = [
    "draft": "Draft", "sent": "Sent", "partial": "Partially paid", "paid": "Paid", "void": "Void",
    "overdue": "Overdue", "accepted": "Accepted", "declined": "Declined", "invoiced": "Invoiced",
    "expired": "Expired", "applied": "Applied", "open": "Open", "converted": "Converted", "confirmed": "Confirmed",
    "partially_invoiced": "Partially invoiced", "issued": "Issued", "partially_billed": "Partially billed",
    "billed": "Billed", "delivered": "Delivered", "cancelled": "Cancelled",
  ]

  /// `DEFAULT_REMINDER_DAYS`.
  static let defaultReminderDays = [60, 30, 7]

  // MARK: Privacy

  /// `isPeopleItem(item)`: payroll or people data, an employee or a page of
  /// payroll and people (an employee's papers and files lead to their page).
  /// Staff and viewers never see these.
  public static func isPeopleItem(kind: SearchKind, to: String) -> Bool {
    if kind == .employee { return true }
    let path = to.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
    let bare = path.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
    for prefix in ["/employees", "/payroll", "/people"] where bare.hasPrefix(prefix) {
      let rest = bare.dropFirst(prefix.count)
      if rest.isEmpty || rest.hasPrefix("/") { return true }
    }
    return false
  }

  public static func isPeopleItem(_ entry: SearchEntry) -> Bool {
    isPeopleItem(kind: entry.kind, to: entry.to)
  }

  // MARK: Records

  /// `recordEntries(company, fmt, { people })`: contacts, items, employees,
  /// documents and payments; with the register's extras its papers; with
  /// the document finder employees' papers too, expenses, fixed assets,
  /// security cheques and files. Without `people` (staff and viewers, or a
  /// role not known yet) nothing of payroll and people is in it: no
  /// employee, no employee's paper or file, no confidential paper's file.
  public static func records(_ records: SearchRecords, words: SearchWords, people: Bool) -> [SearchEntry] {
    let company = records.company
    let extras = company["registerExtras"] == .bool(true)
    let finder = company["fileFinder"] == .bool(true)
    let withPapers = extras || finder
    let companyCurrency = company.seText("currency") ?? "KWD"
    let clients = index(records.clients)
    let employees = index(records.employees)
    let vehicles = index(records.vehicles)
    let folding = SearchFolding()
    var entries: [SearchEntry] = []
    entries.reserveCapacity(
      records.clients.count + records.products.count + records.documents.count + records.payments.count)

    // An Arabic name, when there is one.
    func ar(_ record: JSONValue?) -> String? {
      guard let text = record?["nameAr"]?.string else { return nil }
      let trimmed = JSText.trim(text)
      return trimmed.isEmpty ? nil : trimmed
    }

    for c in records.clients {
      let vendorOnly = c["isVendor"] == .bool(true) && c["isCustomer"] == .bool(false)
      let reach = c.seNonEmpty("email") ?? c.seNonEmpty("phone")
      entries.append(
        SearchEntry(
          key: "contact:\(c.rid)", kind: vendorOnly ? .vendor : .client, title: words.name(c),
          subtitle: join([vendorOnly ? words.t("Vendor") : words.t("Client"), reach]),
          to: vendorOnly ? "/vendors/\(c.rid)" : "/clients/\(c.rid)",
          names: [c.seStr("name"), ar(c)],
          terms: [c["email"]?.string] + c.seList("contacts").flatMap { [$0["name"]?.string, $0["email"]?.string] },
          numbers: [c["phone"]?.string, c["civilId"]?.string],
          boost: c.seFlag("archived") ? -5 : 2, folding: folding))
    }

    for p in records.products {
      entries.append(
        SearchEntry(
          key: "item:\(p.rid)", kind: .item, title: words.name(p), subtitle: join([words.t("Item"), p["sku"]?.string]),
          amount: SearchAmount(p.seNum("unitPrice")), to: "/products",
          names: [p.seStr("name"), ar(p)],
          // A scanner types the SKU (the label's QR code) or the barcode.
          numbers: [p["sku"]?.string, p["barcode"]?.string],
          boost: p.seFlag("archived") ? -5 : 1, folding: folding))
    }

    if people {
      for e in records.employees {
        entries.append(
          SearchEntry(
            key: "employee:\(e.rid)", kind: .employee, title: words.name(e),
            subtitle: join([words.t("Employee"), e["jobTitle"]?.string]), to: "/employees/\(e.rid)",
            names: [e.seStr("name"), ar(e)],
            terms: [e["jobTitle"]?.string, e["jobTitleAr"]?.string],
            numbers: [e["number"]?.string, e["civilId"]?.string],
            boost: 1, folding: folding))
      }
    }

    let searched = Set(documentTypes)
    for d in records.documents {
      let type = d.seStr("type")
      guard searched.contains(type), let label = documentLabels[type], let route = documentRoutes[type] else {
        continue
      }
      let client = clients[d.seStr("clientId")]
      let status = statusLabels[displayStatus(d, today: words.today)] ?? "Unknown status"
      let totals = d["totals"]
      let total = totals?["total"]?.double ?? 0
      let balance = totals?["balance"]?.double ?? 0
      let currency = d.seText("currency")
      entries.append(
        SearchEntry(
          key: "document:\(d.rid)", kind: .document,
          title: spaced(words.t(label), d.seStr("number")),
          subtitle: join([client.map { words.name($0) }, words.date(d["issueDate"]?.string), words.t(status)]),
          amount: SearchAmount(total, currency), to: "\(route)/\(d.rid)",
          names: [d["number"]?.string],
          terms: [client?.seStr("name"), ar(client), words.t(label), label, d["poNumber"]?.string],
          numbers: [d["number"]?.string, d["poNumber"]?.string, d["vendorReference"]?.string],
          amounts: total == balance ? [total] : [total, balance],
          precision: Money.precision(currency ?? companyCurrency),
          // Newer documents first when the match is as good (a fraction of a point).
          boost: SearchRank.recency(d["issueDate"]?.string), folding: folding))
    }

    if withPapers {
      let purposes = company.seList("documentPurposes")
      for paper in records.papers {
        // Confidential ones are found in the register only; an employee's
        // only by those who see people (they open with the employee).
        if paper.seFlag("archived") || paper.seFlag("confidential") { continue }
        if !people && Privacy.isPrivateRecord("complianceDocuments", paper) { continue }
        let info = SwDocTypes.info(paper.seStr("type"))
        let type = words.t(info.label)
        let owner = paperOwner(
          paper, employees: employees, company: company, clients: clients, vehicles: vehicles, words)
        let employeeId = paper.seNonEmpty("employeeId")
        let purposeId = paper.seNonEmpty("purposeId")
        let purpose = purposeId.flatMap { id in purposes.first { $0.rid == id } }
        let expiry = paper.seNonEmpty("expiryDate")
        entries.append(
          SearchEntry(
            key: "paper:\(paper.rid)", kind: .paper, title: paperTitle(paper, words),
            subtitle: join([
              paper.seStr("title").isEmpty ? nil : type, owner,
              expiry.map { words.t("Expires {date}", ["date": words.date($0)]) },
            ]),
            // An employee's paper opens with them, as People keeps it.
            to: employeeId.map { "/employees/\($0)" } ?? "/compliance/documents?doc=\(paper.rid)",
            names: [paper["title"]?.string, type],
            terms: [
              type, info.label, owner, paper["ownerName"]?.string, paper["issuer"]?.string,
              purpose.map { words.name($0) },
            ],
            numbers: [paper["number"]?.string], folding: folding))
      }
    }

    if finder && people {
      // The papers on current employees' own records (Civil ID, residency…).
      for e in records.employees where e.seStr("status") != "left" {
        for paper in employeePapers(e) {
          let type = SwDocTypes.info(paper.type).label
          entries.append(
            SearchEntry(
              key: "paper:emp:\(e.rid):\(paper.type)", kind: .paper, title: words.t(type),
              subtitle: join([
                words.name(e), paper.expiry.map { words.t("Expires {date}", ["date": words.date($0)]) },
              ]),
              to: "/employees/\(e.rid)", names: [words.t(type), type],
              terms: [e["name"]?.string, ar(e), e["number"]?.string],
              numbers: [paper.number], folding: folding))
        }
      }
    }

    if finder {
      for e in records.expenses {
        let vendor = e.seNonEmpty("vendorId").flatMap { clients[$0] }
        entries.append(
          SearchEntry(
            key: "expense:\(e.rid)", kind: .document,
            title: spaced(words.t("Expense"), e.seStr("number")),
            subtitle: join([
              e["description"]?.string, vendor.map { words.name($0) } ?? JSText.trim(e.seStr("payee")),
              words.date(e["date"]?.string),
            ]),
            amount: SearchAmount(e.seNum("amount"), e.seText("currency")), to: "/expenses?open=\(e.rid)",
            names: [e["number"]?.string, e["description"]?.string],
            // Who was paid: the vendor, or the name typed in Paid to.
            terms: [vendor?.seStr("name"), ar(vendor), e["payee"]?.string, words.t("Expense"), "Expense"],
            numbers: [e["number"]?.string, e["reference"]?.string],
            amounts: [e.seNum("amount")], precision: Money.precision(e.seText("currency") ?? companyCurrency),
            boost: SearchRank.recency(e["date"]?.string), folding: folding))
      }

      for a in records.assets {
        let name = words.name(a)
        entries.append(
          SearchEntry(
            key: "asset:\(a.rid)", kind: .document, title: name.isEmpty ? a.seStr("number") : name,
            subtitle: join([words.t("Fixed asset"), a["number"]?.string, a["location"]?.string]),
            amount: SearchAmount(a.seNum("cost")), to: "/assets/\(a.rid)",
            names: [a.seStr("name"), ar(a)],
            terms: [words.t("Fixed asset"), "Fixed asset", a["location"]?.string, a["custodian"]?.string],
            numbers: [a["number"]?.string, a["serialNumber"]?.string],
            amounts: [a.seNum("cost")], precision: Money.precision(companyCurrency),
            boost: a.seStr("status") == "active" ? 1 : -5, folding: folding))
      }

      for c in records.securityCheques {
        let client = c.seNonEmpty("clientId").flatMap { clients[$0] }
        let held = c.seStr("status") == "held"
        let number = c.seStr("number")
        entries.append(
          SearchEntry(
            key: "security:\(c.rid)", kind: .document,
            title: spaced(words.t("Security cheque"), number),
            subtitle: join([client.map { words.name($0) } ?? c["drawer"]?.string, c["purpose"]?.string]),
            amount: SearchAmount(c.seNum("amount"), c.seText("currency")),
            // The register's tab, searched for it (returned and cashed ones too).
            to: "/cheques?tab=security&q=\(encodeURIComponent(number))\(held ? "" : "&all=1")",
            names: [number],
            terms: [
              client?.seStr("name"), ar(client), c["drawer"]?.string, c["purpose"]?.string,
              words.t("Security cheque"),
            ],
            numbers: [number], amounts: [c.seNum("amount")],
            precision: Money.precision(c.seText("currency") ?? companyCurrency),
            boost: held ? 1 : -5, folding: folding))
      }

      for f in files(records, words: words, people: people) {
        // A confidential paper's files are found on the Files page only, as
        // the paper is; an employee's open with them (only for those who see people).
        if f.isPrivate && !isPeopleItem(kind: .file, to: f.to ?? "") { continue }
        if !people && (f.isPrivate || isPeopleItem(kind: .file, to: f.to ?? "")) { continue }
        entries.append(
          SearchEntry(
            key: "file:\(f.id)", kind: .file, title: f.name, subtitle: join([f.owner, f.detail]), to: f.to ?? "",
            names: [f.name, withoutExtension(f.name)],
            terms: [f.owner, f.detail] + f.terms.map { Optional($0) },
            numbers: f.numbers.map { Optional($0) },
            boost: f.date.map { SearchRank.recency($0) } ?? 0, folding: folding))
      }
    }

    for p in records.payments {
      let client = clients[p.seStr("clientId")]
      let out = p.seStr("direction") == "out"
      entries.append(
        SearchEntry(
          key: "payment:\(p.rid)", kind: .document,
          title: spaced(out ? words.t("Payment made") : words.t("Payment received"), p.seStr("number")),
          subtitle: join([client.map { words.name($0) }, words.date(p["date"]?.string)]),
          amount: SearchAmount(p.seNum("amount"), p.seText("currency")),
          to: "\(out ? "/payments-made" : "/payments")/\(p.rid)",
          names: [p["number"]?.string],
          terms: [client?.seStr("name"), ar(client)],
          numbers: [p["number"]?.string, p["reference"]?.string, p["cheque"]?["number"]?.string],
          amounts: [p.seNum("amount")], precision: Money.precision(p.seText("currency") ?? companyCurrency),
          boost: SearchRank.recency(p["date"]?.string), folding: folding))
    }

    // Whatever was built above, nothing of people for those who don't see it.
    return people ? entries : entries.filter { !isPeopleItem($0) }
  }

  /// `otherCompanyEmployeeEntries(employees, companies, openId)`: current
  /// employees of the other companies switched on for the search across
  /// companies, their company's name under each. Never one of the open
  /// company, nor of a company not given, whatever `employees` holds.
  public static func otherCompanyEmployees(
    _ employees: [JSONValue], companies: [JSONValue], openId: String, words: SearchWords
  ) -> [SearchEntry] {
    var byId: [String: JSONValue] = [:]
    for company in companies where company.rid != openId { byId[company.rid] = company }
    return employees.compactMap { e in
      guard let company = byId[e.seStr("companyId")], e.seStr("status") != "left" else { return nil }
      let job = words.translator.localName(e.seStr("jobTitle"), e["jobTitleAr"]?.string)
      return SearchEntry(
        key: "elsewhere:\(e.rid)", kind: .elsewhere, title: words.name(e),
        subtitle: join([words.name(company), job]), to: "/employees/\(e.rid)", companyId: company.rid,
        names: [e["name"]?.string, e["nameAr"]?.string],
        terms: [
          e["jobTitle"]?.string, e["jobTitleAr"]?.string, e["department"]?.string, company["name"]?.string,
          company["nameAr"]?.string,
        ],
        numbers: [e["number"]?.string, e["civilId"]?.string, e["phone"]?.string])
    }
  }

  // MARK: Files

  /// `loadFileIndex(company, { people })`: every file kept with a record of
  /// the company, newest record first. Without `people`, files of payroll
  /// and people data and of confidential papers are left out, and so are
  /// files whose record isn't here (they can't be told apart). Pictures of
  /// employees and items are not files: they are shown with them.
  public static func files(_ records: SearchRecords, words: SearchWords, people: Bool) -> [SearchFile] {
    let keyed = records.attachments.filter { $0["ownerId"]?.string != nil && $0["name"]?.string != nil }
    guard !keyed.isEmpty else { return [] }
    let documents = index(records.documents)
    let expenses = index(records.expenses)
    let payments = index(records.payments)
    let assets = index(records.assets)
    let papers = index(records.papers)
    let renewals = index(records.renewals)
    let employees = index(records.employees)
    let letters = index(records.employeeLetters)
    let templates = index(records.letterTemplates)
    let products = index(records.products)
    let clients = index(records.clients)
    var certificates: [String: (client: JSONValue, certificate: JSONValue)] = [:]
    for client in records.clients {
      for certificate in client.seList("clearanceCertificates") where certificates[certificate.rid] == nil {
        certificates[certificate.rid] = (client, certificate)
      }
    }
    let tables = [
      "employees": employees, "letterTemplates": templates, "employeeLetters": letters, "complianceDocuments": papers,
      "renewals": renewals,
    ]
    let lookup: Privacy.Lookup = { table, id in tables[table]?[id] }
    let company = records.company

    struct Described {
      var kind: String
      var owner: String
      var detail: String
      var to: String?
      var date: String?
      var terms: [String]
      var numbers: [String]
    }

    func paper(_ doc: JSONValue) -> Described {
      let type = SwDocTypes.info(doc.seStr("type")).label
      let employee = doc.seNonEmpty("employeeId").flatMap { employees[$0] }
      let client = doc.seNonEmpty("clientId").flatMap { clients[$0] }
      return Described(
        kind: "paper", owner: paperTitle(doc, words),
        detail: paperOwner(doc, employees: employees, company: company, clients: clients, vehicles: [:], words),
        // An employee's paper is kept on their page, as People keeps it.
        to: doc.seNonEmpty("employeeId").map { "/employees/\($0)" } ?? "/compliance/documents?doc=\(doc.rid)",
        date: doc.seNonEmpty("expiryDate") ?? doc.seNonEmpty("issueDate"),
        terms: present([
          doc["title"]?.string, words.t(type), type, doc["ownerName"]?.string, doc["issuer"]?.string,
          employee?["name"]?.string, employee?["nameAr"]?.string, client?["name"]?.string, client?["nameAr"]?.string,
        ]),
        numbers: present([doc["number"]?.string]))
    }

    func describe(_ ownerId: String) -> Described {
      if let document = documents[ownerId] {
        let type = document.seStr("type")
        let label = documentLabels[type] ?? "Document"
        let client = clients[document.seStr("clientId")]
        return Described(
          kind: "document", owner: spaced(words.t(label), document.seStr("number")),
          detail: words.name(client), to: documentRoutes[type].map { "\($0)/\(document.rid)" },
          date: document["issueDate"]?.string,
          terms: present([words.t(label), label, client?["name"]?.string, client?["nameAr"]?.string]),
          numbers: present([
            document["number"]?.string, document["poNumber"]?.string, document["vendorReference"]?.string,
          ]))
      }
      if let expense = expenses[ownerId] {
        let vendor = expense.seNonEmpty("vendorId").flatMap { clients[$0] }
        let detail =
          [expense.seStr("description"), words.name(vendor), JSText.trim(expense.seStr("payee"))]
          .first { !$0.isEmpty } ?? ""
        return Described(
          kind: "expense", owner: spaced(words.t("Expense"), expense.seStr("number")), detail: detail,
          to: "/expenses?open=\(expense.rid)", date: expense["date"]?.string,
          terms: present([
            expense["description"]?.string, vendor?["name"]?.string, vendor?["nameAr"]?.string,
            expense["payee"]?.string,
          ]),
          numbers: present([expense["number"]?.string, expense["reference"]?.string]))
      }
      if let payment = payments[ownerId] {
        let out = payment.seStr("direction") == "out"
        let client = clients[payment.seStr("clientId")]
        return Described(
          kind: "payment",
          owner: spaced(out ? words.t("Payment made") : words.t("Payment received"), payment.seStr("number")),
          detail: words.name(client), to: "\(out ? "/payments-made" : "/payments")/\(payment.rid)",
          date: payment["date"]?.string, terms: present([client?["name"]?.string, client?["nameAr"]?.string]),
          numbers: present([
            payment["number"]?.string, payment["reference"]?.string, payment["cheque"]?["number"]?.string,
          ]))
      }
      if let asset = assets[ownerId] {
        let name = words.name(asset)
        return Described(
          kind: "asset", owner: name.isEmpty ? asset.seStr("number") : name,
          detail: join([words.t("Fixed asset"), asset.seNonEmpty("number")]), to: "/assets/\(asset.rid)",
          date: asset["purchaseDate"]?.string,
          terms: present([
            asset["name"]?.string, asset["nameAr"]?.string, asset["location"]?.string, asset["custodian"]?.string,
          ]),
          numbers: present([asset["number"]?.string, asset["serialNumber"]?.string]))
      }
      if let doc = papers[ownerId] { return paper(doc) }
      if let renewal = renewals[ownerId] {
        if let of = Privacy.renewedDocumentId(renewal).flatMap({ papers[$0] }) {
          var described = paper(of)
          described.detail = [words.t("Renewal"), described.detail].joined(separator: " · ")
          return described
        }
        let employeeId = renewal.seNonEmpty("employeeId")
        let employee = employeeId.flatMap { employees[$0] }
        return Described(
          kind: "paper", owner: words.t(SwDocTypes.info(renewal.seStr("type")).label),
          detail: join([words.t("Renewal"), words.name(employee)]), to: employeeId.map { "/employees/\($0)" },
          date: renewal["renewedOn"]?.string,
          terms: present([employee?["name"]?.string, employee?["nameAr"]?.string]),
          numbers: present([renewal["number"]?.string]))
      }
      if let employee = employees[ownerId] {
        return Described(
          kind: "employee", owner: words.name(employee), detail: words.t("Personnel file"),
          to: "/employees/\(employee.rid)", date: nil,
          terms: present([
            employee["name"]?.string, employee["nameAr"]?.string, employee["jobTitle"]?.string,
            employee["jobTitleAr"]?.string,
          ]),
          numbers: present([employee["number"]?.string]))
      }
      if let letter = letters[ownerId] {
        let person = employees[letter.seStr("employeeId")]
        let name = words.name(person)
        return Described(
          kind: "letter", owner: name.isEmpty ? words.t("Letter") : name,
          detail: join([words.t("Letter"), letter.seNonEmpty("number")]),
          to: "/employees/\(letter.seStr("employeeId"))",
          date: letter["issuedOn"]?.string,
          terms: present([person?["name"]?.string, person?["nameAr"]?.string, letter["subject"]?.string]),
          numbers: present([letter["number"]?.string]))
      }
      if let template = templates[ownerId] {
        let name = words.name(template)
        return Described(
          kind: "letter", owner: name.isEmpty ? words.t("Letter template") : name,
          detail: words.t("Letter template"), to: nil, date: nil,
          terms: present([template["name"]?.string, template["nameAr"]?.string]), numbers: [])
      }
      if let held = certificates[ownerId] {
        return Described(
          kind: "certificate",
          owner: spaced(words.t("Clearance certificate"), held.certificate.seStr("number")),
          detail: words.name(held.client), to: "/clients/\(held.client.rid)",
          date: held.certificate["issueDate"]?.string,
          terms: present([held.client["name"]?.string, held.client["nameAr"]?.string]),
          numbers: present([held.certificate["number"]?.string]))
      }
      return Described(kind: "other", owner: words.t("Other"), detail: "", to: nil, date: nil, terms: [], numbers: [])
    }

    var described: [String: Described] = [:]
    var out: [SearchFile] = []
    for file in keyed {
      let ownerId = file.seStr("ownerId")
      // An employee's photo is shown as their photo, an item's pictures with the item.
      if let owner = employees[ownerId], owner["photoId"]?.string == file.rid { continue }
      if products[ownerId] != nil { continue }
      let info = described[ownerId] ?? describe(ownerId)
      described[ownerId] = info
      let isPrivate = Privacy.isPrivateRecord("attachments", .object(["ownerId": .string(ownerId)]), lookup: lookup)
      if !people && (isPrivate || info.kind == "other") { continue }
      out.append(
        SearchFile(
          id: file.rid, name: file.seStr("name"), owner: info.owner, detail: info.detail, to: info.to, date: info.date,
          isPrivate: isPrivate, kind: info.kind, terms: info.terms, numbers: info.numbers))
    }
    return out.sorted { a, b in
      let (da, db) = (a.date ?? "", b.date ?? "")
      if da != db { return da > db }
      let owner = SearchRank.compareTitles(a.owner, b.owner)
      if owner != .orderedSame { return owner == .orderedAscending }
      return SearchRank.compareTitles(a.name, b.name) == .orderedAscending
    }
  }

  // MARK: Rules of the web's records

  /// `displayStatus(doc, today)`: "overdue", "expired" and "open" as the web shows them.
  static func displayStatus(_ doc: JSONValue, today: String) -> String {
    let type = doc.seStr("type")
    let status = doc.seStr("status")
    let due = doc.seNonEmpty("dueDate")
    let balance = doc["totals"]?["balance"]?.double ?? 0
    if type == "invoice" || type == "bill", status == "sent" || status == "partial", let due, due < today, balance > 0 {
      return "overdue"
    }
    if type == "quote" || type == "proforma", status == "sent", let due, due < today { return "expired" }
    if type == "bill" || type == "vendor_credit", status == "sent" { return "open" }
    return status
  }

  /// `entryTitle(entry)`: a paper's own title, or its type's name.
  static func paperTitle(_ paper: JSONValue, _ words: SearchWords) -> String {
    let own = JSText.trim(paper.seStr("title"))
    return own.isEmpty ? words.t(SwDocTypes.info(paper.seStr("type")).label) : own
  }

  /// `entryOwner(entry, employees, company, names)`: whom a paper belongs
  /// to, in the interface language: an employee, the company, a customer
  /// by their name now, the name on the paper, a vehicle's plate.
  static func paperOwner(
    _ paper: JSONValue, employees: [String: JSONValue], company: JSONValue, clients: [String: JSONValue],
    vehicles: [String: JSONValue], _ words: SearchWords
  ) -> String {
    let ownerType = paper.seStr("ownerType")
    if ownerType == "employee" {
      let name = words.name(employees[paper.seStr("employeeId")])
      return name.isEmpty ? words.t("Employee") : name
    }
    if ownerType == "company" { return words.name(company) }
    if let client = paper.seNonEmpty("clientId").flatMap({ clients[$0] }) { return words.name(client) }
    if let name = paper["ownerName"]?.string, !name.isEmpty { return name }
    if let plate = paper.seNonEmpty("vehicleId").flatMap({ vehicles[$0] })?["plate"]?.string, !plate.isEmpty {
      return plate
    }
    return words.t(ownerLabel(ownerType))
  }

  /// `ownerLabel(owner)`.
  static func ownerLabel(_ owner: String) -> String {
    switch owner {
    case "company": "Company"
    case "employee": "Employee"
    case "vehicle": "Vehicle"
    default: "Other"
    }
  }

  /// A paper on an employee's own record.
  struct EmployeePaper {
    let type: String
    let number: String
    let expiry: String?
  }

  /// `employeeDocuments(employee)`: the papers on an employee's record,
  /// those with a number or an expiry date.
  static func employeePapers(_ e: JSONValue) -> [EmployeePaper] {
    var out: [EmployeePaper] = []
    func add(_ type: String, _ numberKey: String?, _ expiryKey: String) {
      let number = numberKey.map { e.seStr($0) } ?? ""
      let expiry = e.seNonEmpty(expiryKey)
      guard !JSText.trim(number).isEmpty || expiry != nil else { return }
      out.append(EmployeePaper(type: type, number: number, expiry: expiry))
    }
    let category = e.seStr("category")
    let stateless =
      e["stateless"] == .bool(true) && category == "expat" && JSText.trim(e.seStr("nationality")).isEmpty
    add("civil_id", "civilId", "civilIdExpiry")
    add("passport", "passportNumber", "passportExpiry")
    if !stateless && (category == "expat" || category == "domestic") {
      add("residency", "residencyNumber", "residencyExpiry")
    }
    if category == "expat" { add("work_permit", "workPermitNumber", "workPermitExpiry") }
    if stateless { add("central_agency_card", "centralCardNumber", "centralCardExpiry") }
    if e.seStr("contractType") == "fixed", e.seNonEmpty("contractEnd") != nil {
      out.append(EmployeePaper(type: "employment_contract", number: "", expiry: e.seNonEmpty("contractEnd")))
    }
    return out
  }

  // MARK: Helpers

  /// `[...].filter(Boolean).join(' · ')`.
  static func join(_ parts: [String?]) -> String {
    parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
  }

  /// `` `${a} ${b}`.trim() ``.
  static func spaced(_ a: String, _ b: String) -> String {
    let text = b.isEmpty ? a : "\(a) \(b)"
    guard let first = text.unicodeScalars.first, let last = text.unicodeScalars.last else { return text }
    return JSText.isWhitespace(first) || JSText.isWhitespace(last) ? JSText.trim(text) : text
  }

  /// `words(...)`: the values that aren't blank.
  static func present(_ list: [String?]) -> [String] {
    list.compactMap { $0 }.filter { !SearchEntry.isBlank($0) }
  }

  /// `name.replace(/\.[a-z0-9]{1,5}$/i, '')`.
  static func withoutExtension(_ name: String) -> String {
    let bytes = Array(name.utf8)
    var index = bytes.count - 1
    var length = 0
    while index >= 0, length <= 5 {
      let byte = bytes[index]
      if byte == 0x2E {
        guard length >= 1 else { return name }
        return String(decoding: bytes[..<index], as: UTF8.self)
      }
      let alphanumeric =
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
      guard alphanumeric else { return name }
      length += 1
      index -= 1
    }
    return name
  }

  /// `encodeURIComponent(text)`.
  static func encodeURIComponent(_ text: String) -> String {
    var out = ""
    for byte in text.utf8 {
      let kept =
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
        || "-_.!~*'()".utf8.contains(byte)
      if kept {
        out.append(Character(Unicode.Scalar(byte)))
      } else {
        out += String(format: "%%%02X", byte)
      }
    }
    return out
  }

  /// Records by id.
  static func index(_ list: [JSONValue]) -> [String: JSONValue] {
    var out: [String: JSONValue] = [:]
    out.reserveCapacity(list.count)
    for record in list where out[record.rid] == nil { out[record.rid] = record }
    return out
  }
}

// MARK: Reading records

extension JSONValue {
  /// The record's id ("" when missing).
  fileprivate var rid: String { self["id"]?.string ?? "" }
  /// A text field ("" when missing).
  fileprivate func seStr(_ key: String) -> String { self[key]?.string ?? "" }
  /// A text field, nil when missing or blank.
  fileprivate func seText(_ key: String) -> String? {
    guard let value = self[key]?.string, !JSText.trim(value).isEmpty else { return nil }
    return value
  }
  /// A text field, nil when missing or empty (JavaScript's truthiness).
  fileprivate func seNonEmpty(_ key: String) -> String? {
    guard let value = self[key]?.string, !value.isEmpty else { return nil }
    return value
  }
  /// A number field (0 when missing).
  fileprivate func seNum(_ key: String) -> Double { self[key]?.double ?? 0 }
  /// A yes/no field (false when missing).
  fileprivate func seFlag(_ key: String) -> Bool { self[key]?.bool ?? false }
  /// A list field (empty when missing).
  fileprivate func seList(_ key: String) -> [JSONValue] { self[key]?.array ?? [] }
}
