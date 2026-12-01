import Foundation
import Testing

@testable import MahamKit

/// The web's `src/features/search/sources.test.ts` (the papers of the
/// register, the document finder, employees of other companies), with the
/// role rules: staff and viewers never get payroll or people data.
@Suite struct SearchSourcesTests {
  private static let english = SearchWords(translator: .english, today: "2026-11-30", date: { $0 ?? "" })

  private func arabic(_ words: [String: String]) -> SearchWords {
    SearchWords(
      translator: I18n.Translator(language: .ar, table: I18n.Table(words.mapValues { .text($0) })),
      today: "2026-11-30", date: { $0 ?? "" })
  }

  private func company(_ extra: [String: JSONValue] = [:]) -> JSONValue {
    var fields: [String: JSONValue] = ["id": "co", "name": "Made-up Guarding", "currency": "KWD"]
    fields.merge(extra) { _, new in new }
    return .object(fields)
  }

  private func keys(_ entries: [SearchEntry], _ query: String) -> [String] {
    SearchRank.search(entries, query).map(\.key)
  }

  // MARK: Papers of the register

  private func register(_ company: JSONValue) -> SearchRecords {
    var records = SearchRecords(company: company)
    records.employees = [["id": "guard", "name": "Test Guard", "status": "active", "category": "expat"]]
    records.papers = [
      [
        "id": "contract", "type": "company_contract", "title": "Guarding contract, Site A", "number": "GC-2026-001",
        "ownerType": "company",
      ],
      ["id": "licence", "type": "driving_licence", "title": "", "ownerType": "employee", "employeeId": "guard"],
      ["id": "sheet", "type": "other", "title": "Guards cost sheet", "ownerType": "company", "confidential": true],
      ["id": "old", "type": "other", "title": "Old lease", "ownerType": "company", "archived": true],
    ]
    return records
  }

  @Test func papersAreFoundWithTheRegistersExtrasNeverConfidentialOnes() {
    let papers = { (entries: [SearchEntry]) in entries.filter { $0.key.hasPrefix("paper:") } }
    #expect(papers(SearchSources.records(register(company()), words: Self.english, people: true)) == [])
    let found = papers(
      SearchSources.records(register(company(["registerExtras": true])), words: Self.english, people: true))
    #expect(found.map(\.key).sorted() == ["paper:contract", "paper:licence"])
    #expect(SearchRank.search(found, "gc-2026-001").map(\.to) == ["/compliance/documents?doc=contract"])
    // An employee's paper opens with them.
    let licence = found.first { $0.key == "paper:licence" }
    #expect(licence?.to == "/employees/guard")
    #expect(licence?.title == "Driving licence")
    #expect(licence?.subtitle == "Test Guard")
    let contract = found.first { $0.key == "paper:contract" }
    #expect(contract?.subtitle == "Company contract · Made-up Guarding")
  }

  @Test func staffNeverGetAnEmployeesPaper() {
    let found = SearchSources.records(register(company(["registerExtras": true])), words: Self.english, people: false)
    #expect(found.filter { $0.key.hasPrefix("paper:") }.map(\.key) == ["paper:contract"])
    #expect(found.filter(SearchSources.isPeopleItem) == [])
  }

  // MARK: The document finder

  private func seed(_ extra: [String: JSONValue] = [:]) -> SearchRecords {
    var records = SearchRecords(company: company(extra))
    records.employees = [
      [
        "id": "ahmad", "name": "Ahmad Testing", "nameAr": "أحمد التجريبي", "nationality": "IN", "category": "expat",
        "status": "active", "number": "E-7", "residencyNumber": "18/2024/55", "residencyExpiry": "2027-03-01",
      ]
    ]
    records.expenses = [
      [
        "id": "fuel", "number": "EXP-0002", "description": "Fuel for the pickup", "amount": 12.5, "currency": "KWD",
        "date": "2026-11-01",
      ]
    ]
    records.assets = [["id": "pickup", "name": "Pickup truck", "number": "FA-0001", "cost": 4000, "status": "active"]]
    records.securityCheques = [
      [
        "id": "deposit", "number": "445566", "purpose": "Rent deposit", "amount": 500, "currency": "KWD",
        "status": "held",
      ]
    ]
    records.papers = [
      ["id": "sheet", "type": "other", "title": "Guards cost sheet", "ownerType": "company", "confidential": true]
    ]
    records.attachments = [
      ["id": "receipt", "ownerId": "fuel", "name": "Receipt 12.pdf", "type": "application/pdf"],
      ["id": "contract", "ownerId": "ahmad", "name": "Contract.pdf", "type": "application/pdf"],
      ["id": "costs", "ownerId": "sheet", "name": "Cost sheet.pdf", "type": "application/pdf"],
    ]
    return records
  }

  private static let added = ["file:", "paper:", "expense:", "asset:", "security:"]

  @Test func addsNothingToSearchUntilItIsSwitchedOn() {
    let found = SearchSources.records(seed(), words: Self.english, people: true)
    #expect(found.filter { entry in Self.added.contains { entry.key.hasPrefix($0) } } == [])
  }

  @Test func findsFilesPapersOnEmployeesRecordsExpensesFixedAssetsAndSecurityCheques() {
    let found = SearchSources.records(seed(["fileFinder": true]), words: Self.english, people: true)
    let first = { (query: String) in SearchRank.search(found, query, limit: 5).first }

    #expect(first("receipt 12")?.key == "file:receipt")
    #expect(first("receipt 12")?.kind == .file)
    // A file is also found by what it is kept with.
    #expect(keys(found, "exp-0002").contains("file:receipt"))
    #expect(first("fuel")?.key == "expense:fuel")
    #expect(first("fuel")?.to == "/expenses?open=fuel")
    #expect(first("pickup truck")?.to == "/assets/pickup")
    #expect(first("445566")?.to == "/cheques?tab=security&q=445566")
    #expect(keys(found, "445566").contains("security:deposit"))

    // An employee's residency, by their name in any spelling or its number in any form.
    let residency = "paper:emp:ahmad:residency"
    for query in ["residency ahmad", "احمد", "أحمد", "18/2024/55", "18202455", "١٨/٢٠٢٤/٥٥"] {
      #expect(keys(found, query).contains(residency), "\(query)")
    }
    let paper = found.first { $0.key == residency }
    #expect(paper?.kind == .paper)
    #expect(paper?.to == "/employees/ahmad")
    #expect(paper?.subtitle == "Ahmad Testing · Expires 2027-03-01")
    // An employee's files and papers are People data: hidden with them.
    #expect(paper.map(SearchSources.isPeopleItem) == true)
    let file = found.first { $0.key == "file:contract" }
    #expect(file?.to == "/employees/ahmad")
    #expect(file?.subtitle == "Ahmad Testing · Personnel file")
    #expect(file.map(SearchSources.isPeopleItem) == true)
    #expect(found.first { $0.key == "file:receipt" }.map(SearchSources.isPeopleItem) == false)
  }

  @Test func showsWhatTheWebShows() {
    let found = SearchSources.records(seed(["fileFinder": true]), words: Self.english, people: true)
    let entry = { (key: String) in found.first { $0.key == key } }
    #expect(entry("expense:fuel")?.title == "Expense EXP-0002")
    #expect(entry("expense:fuel")?.subtitle == "Fuel for the pickup · 2026-11-01")
    #expect(entry("expense:fuel")?.amount == SearchAmount(12.5, "KWD"))
    #expect(entry("asset:pickup")?.title == "Pickup truck")
    #expect(entry("asset:pickup")?.subtitle == "Fixed asset · FA-0001")
    #expect(entry("security:deposit")?.title == "Security cheque 445566")
    #expect(entry("security:deposit")?.subtitle == "Rent deposit")
    #expect(entry("file:receipt")?.subtitle == "Expense EXP-0002 · Fuel for the pickup")
    #expect(SearchRank.search(found, "12.5").first?.key == "expense:fuel")
  }

  @Test func findsAnExpenseAndItsReceiptByWhomItWasPaidToWhenThatIsntAVendor() {
    var records = seed(["fileFinder": true])
    records.expenses.append(
      ["id": "sahara", "number": "EXP-0007", "description": "Fuel", "payee": "Sahara Fuel Station", "amount": 7])
    records.attachments.append(["id": "scan", "ownerId": "sahara", "name": "Pump receipt.pdf"])
    let found = SearchSources.records(records, words: Self.english, people: true)
    let hits = keys(found, "sahara")
    #expect(hits.contains("expense:sahara"))
    #expect(hits.contains("file:scan"))
    #expect(found.first { $0.key == "expense:sahara" }?.subtitle?.contains("Sahara Fuel Station") == true)
  }

  @Test func findsPapersByTheirArabicNamesInTheArabicInterface() {
    let words = arabic(["Residency": "الإقامة"])
    let found = SearchSources.records(seed(["fileFinder": true]), words: words, people: true)
    // "الإقامة" written without its hamza, and the name with one.
    #expect(keys(found, "اقامه احمد").contains("paper:emp:ahmad:residency"))
    // The English name still finds it.
    #expect(keys(found, "residency").contains("paper:emp:ahmad:residency"))
    // The Arabic name is shown.
    #expect(found.first { $0.key == "paper:emp:ahmad:residency" }?.subtitle?.hasPrefix("أحمد التجريبي") == true)
  }

  @Test func neverOffersAConfidentialPapersFilesNorPeoplesFilesToThoseWhoDontSeeThem() {
    let records = seed(["fileFinder": true])
    let owner = SearchSources.records(records, words: Self.english, people: true).map(\.key)
    #expect(owner.contains("file:contract"))
    #expect(!owner.contains("file:costs"))
    let staff = SearchSources.records(records, words: Self.english, people: false).map(\.key)
    #expect(staff.contains("file:receipt"))
    #expect(!staff.contains("file:contract"))
    #expect(!staff.contains("file:costs"))
  }

  @Test func staffAndViewersGetNoEmployeeNorAnythingOfTheirs() {
    var records = seed(["fileFinder": true, "registerExtras": true])
    records.papers.append(["id": "visa", "type": "health_insurance", "ownerType": "employee", "employeeId": "ahmad"])
    records.employeeLetters = [["id": "letter", "employeeId": "ahmad", "number": "L-1", "subject": "Salary"]]
    records.attachments.append(["id": "signed", "ownerId": "letter", "name": "Salary letter.pdf"])
    let owner = SearchSources.records(records, words: Self.english, people: true)
    #expect(owner.contains { $0.key == "employee:ahmad" })
    #expect(owner.contains { $0.key == "paper:visa" })
    #expect(owner.contains { $0.key == "file:signed" })
    let staff = SearchSources.records(records, words: Self.english, people: false)
    #expect(staff.filter(SearchSources.isPeopleItem) == [])
    #expect(!staff.contains { $0.kind == .employee })
    for query in ["ahmad", "احمد", "E-7", "18/2024/55", "salary", "contract", "residency", "visa"] {
      #expect(keys(staff, query).allSatisfy { !$0.contains("ahmad") && !$0.contains("visa") && !$0.contains("signed") })
    }
    // Everything else is still found.
    #expect(keys(staff, "fuel").first == "expense:fuel")
  }

  // MARK: Records

  @Test func contactsDocumentsAndPaymentsAsTheWebShowsThem() {
    var records = SearchRecords(company: company())
    records.clients = [
      ["id": "noor", "name": "Al Noor Trading", "nameAr": "شركة النور", "email": "a@noor.example", "phone": "2222"],
      ["id": "gulf", "name": "Gulf Supplies", "isCustomer": false, "isVendor": true, "phone": "+965 1234"],
      ["id": "both", "name": "Both Ways", "isVendor": true, "archived": true],
    ]
    records.products = [["id": "p1", "name": "Delivery", "sku": "DLV-1", "barcode": "6281000", "unitPrice": 5]]
    records.documents = [
      [
        "id": "inv1", "type": "invoice", "number": "INV-0001", "clientId": "noor", "issueDate": "2026-10-01",
        "dueDate": "2026-10-31", "status": "sent", "currency": "KWD", "totals": ["total": 1250.75, "balance": 250],
      ],
      [
        "id": "bill1", "type": "bill", "number": "BILL-0004", "clientId": "gulf", "issueDate": "2026-11-20",
        "status": "sent", "currency": "KWD", "vendorReference": "GS/889", "totals": ["total": 80, "balance": 80],
      ],
      ["id": "x", "type": "something_new", "number": "X-1", "totals": ["total": 1, "balance": 1]],
    ]
    records.payments = [
      [
        "id": "pay1", "number": "PAY-0003", "clientId": "noor", "date": "2026-10-15", "amount": 1000.75,
        "currency": "KWD", "direction": "in", "reference": "TRX-55",
      ],
      [
        "id": "pay2", "number": "PM-0001", "clientId": "gulf", "date": "2026-11-21", "amount": 80, "direction": "out",
        "cheque": ["number": "000123"],
      ],
    ]
    let found = SearchSources.records(records, words: Self.english, people: true)
    let entry = { (key: String) in found.first { $0.key == key } }

    #expect(entry("contact:noor")?.kind == .client)
    #expect(entry("contact:noor")?.subtitle == "Client · a@noor.example")
    #expect(entry("contact:noor")?.to == "/clients/noor")
    #expect(entry("contact:gulf")?.kind == .vendor)
    #expect(entry("contact:gulf")?.subtitle == "Vendor · +965 1234")
    #expect(entry("contact:gulf")?.to == "/vendors/gulf")
    // A vendor that is still a customer is a client; an archived one comes last.
    #expect(entry("contact:both")?.kind == .client)
    #expect(entry("contact:both")?.boost == -5)
    #expect(entry("item:p1")?.subtitle == "Item · DLV-1")
    #expect(entry("item:p1")?.to == "/products")
    #expect(entry("item:p1")?.amount == SearchAmount(5))
    #expect(entry("document:inv1")?.amount == SearchAmount(1250.75, "KWD"))
    #expect(entry("payment:pay2")?.amount == SearchAmount(80))

    #expect(entry("document:inv1")?.title == "Invoice INV-0001")
    #expect(entry("document:inv1")?.subtitle == "Al Noor Trading · 2026-10-01 · Overdue")
    #expect(entry("document:inv1")?.to == "/invoices/inv1")
    #expect(entry("document:inv1")?.amounts == ["1250.750", "250.000"])
    #expect(entry("document:bill1")?.subtitle == "Gulf Supplies · 2026-11-20 · Open")
    #expect(entry("document:bill1")?.to == "/bills/bill1")
    #expect(entry("document:x") == nil)
    #expect(entry("payment:pay1")?.title == "Payment received PAY-0003")
    #expect(entry("payment:pay1")?.to == "/payments/pay1")
    #expect(entry("payment:pay2")?.title == "Payment made PM-0001")
    #expect(entry("payment:pay2")?.to == "/payments-made/pay2")

    #expect(keys(found, "6281000").first == "item:p1")
    #expect(keys(found, "gs889").first == "document:bill1")
    #expect(keys(found, "000123").first == "payment:pay2")
    #expect(keys(found, "trx-55").first == "payment:pay1")
    // An invoice by what is still owed, and by its customer's Arabic name.
    #expect(keys(found, "250").first == "document:inv1")
    #expect(keys(found, "النور").first == "contact:noor")
    #expect(keys(found, "النور").contains("document:inv1"))
    #expect(keys(found, "1,000.750").first == "payment:pay1")
  }

  @Test func namesAreShownInArabicInTheArabicInterface() {
    var records = SearchRecords(company: company())
    records.clients = [["id": "noor", "name": "Al Noor Trading", "nameAr": " شركة النور "]]
    let words = arabic(["Client": "عميل"])
    let found = SearchSources.records(records, words: words, people: true)
    #expect(found.first?.title == "شركة النور")
    #expect(found.first?.subtitle == "عميل")
  }

  // MARK: Employees of other companies

  @Test func employeesOfOtherCompaniesComeOnlyFromTheCompaniesGiven() {
    let owned: JSONValue = ["id": "owned", "name": "Made-up Owned Co"]
    let open: JSONValue = ["id": "open", "name": "Made-up Open Co"]
    let employees: [JSONValue] = [
      ["id": "e-open", "companyId": "open", "name": "Test Person Open", "status": "active"],
      ["id": "e-owned", "companyId": "owned", "name": "Test Person Owned", "jobTitle": "Guard", "status": "active"],
      ["id": "e-left", "companyId": "owned", "name": "Test Person Left", "status": "left"],
      ["id": "e-staffed", "companyId": "staffed", "name": "Test Person Staffed", "status": "active"],
    ]
    let entries = SearchSources.otherCompanyEmployees(
      employees, companies: [open, owned], openId: "open", words: Self.english)
    #expect(entries.map(\.key) == ["elsewhere:e-owned"])
    #expect(entries.first?.kind == .elsewhere)
    #expect(entries.first?.companyId == "owned")
    #expect(entries.first?.to == "/employees/e-owned")
    #expect(entries.first?.subtitle == "Made-up Owned Co · Guard")
    #expect(keys(entries, "test person") == ["elsewhere:e-owned"])
    // Found by the company's name too.
    #expect(keys(entries, "owned co") == ["elsewhere:e-owned"])
    #expect(SearchSources.otherCompanyEmployees(employees, companies: [], openId: "open", words: Self.english) == [])
  }

  // MARK: isPeopleItem

  @Test func peopleItemsAreEmployeesAndPagesOfPayrollAndPeople() {
    #expect(SearchSources.isPeopleItem(kind: .employee, to: "/clients/1"))
    for to in ["/employees", "/employees/1", "/payroll?x=1", "/payroll/leave", "/people", "/people/all#a"] {
      #expect(SearchSources.isPeopleItem(kind: .page, to: to), "\(to)")
    }
    for to in ["/", "/peoples", "/employee", "/invoices?to=/employees", "", "/settings/team"] {
      #expect(!SearchSources.isPeopleItem(kind: .page, to: to), "\(to)")
    }
  }

  @Test func helpersFollowTheWeb() {
    #expect(SearchSources.withoutExtension("Receipt 12.pdf") == "Receipt 12")
    #expect(SearchSources.withoutExtension("archive.tar.gz") == "archive.tar")
    #expect(SearchSources.withoutExtension("no extension") == "no extension")
    #expect(SearchSources.withoutExtension("long.abcdef") == "long.abcdef")
    #expect(SearchSources.withoutExtension("trailing.") == "trailing.")
    #expect(SearchSources.encodeURIComponent("CHQ 12/3") == "CHQ%2012%2F3")
    #expect(SearchSources.encodeURIComponent("٤٤") == "%D9%A4%D9%A4")
    #expect(SearchSources.encodeURIComponent("a-b_c.d!~*'()") == "a-b_c.d!~*'()")
  }
}
