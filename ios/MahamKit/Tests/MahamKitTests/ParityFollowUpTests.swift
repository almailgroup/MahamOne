import Foundation
import Testing

@testable import MahamKit

/// What closed four of the parity notes' differences: employees imported 25
/// at a time (a refusal part way keeps the batches before it), the filters
/// People → All companies remembers on the device, the company types other
/// companies on the device use, and the company records of the copies kept
/// on the device they come from. All data here is invented.
@Suite("Parity: batched employee imports, remembered filters, company types from the device")
struct ParityFollowUpTests {
  // MARK: Employees saved in batches

  /// An invented company and `count` rows of invented employees, numbered E001….
  static func employeesFile(_ count: Int) -> (records: [String: [String: JSONValue]], rows: [[String]]) {
    let company: JSONValue = [
      "id": "co-test", "name": "Test Trading", "currency": "KWD", "address": ["country": "KW"],
    ]
    var rows = [["Employee Number", "Name"]]
    for i in 1...count {
      rows.append([String(format: "E%03d", i), "Test Employee \(i)"])
    }
    return (["companies": ["co-test": company]], rows)
  }

  /// A company's records kept in memory, each write a transaction of its own (as `OneData.write`):
  /// the changes of a write reach the records only when it isn't refused.
  final class Store {
    var tables: [String: [String: JSONValue]]
    var writes = 0
    /// The write (counted from 1) that is refused.
    let refuse: Int?
    var ids = 0

    init(_ tables: [String: [String: JSONValue]], refuse: Int? = nil) {
      self.tables = tables
      self.refuse = refuse
    }

    func context() -> WriteContext {
      let snapshot = tables
      return WriteContext(
        companyId: "co-test", userId: "user-test", userName: "Test User", role: .owner,
        now: Date(timeIntervalSince1970: 1_795_000_000),
        makeId: { [unowned self] in
          self.ids += 1
          return "id-\(self.ids)"
        },
        records: { snapshot[$0] ?? [:] })
    }

    func write<T>(_ body: (WriteContext) throws -> T) throws -> T {
      writes += 1
      let ctx = context()
      let result = try body(ctx)
      if writes == refuse { throw SyncWriteError.refused("You can't change payroll or people records.") }
      for change in ctx.changes {
        switch change {
        case .put(let table, let record):
          if let id = record["id"]?.string { tables[table, default: [:]][id] = record }
        case .delete(let table, let id):
          tables[table]?[id] = nil
        }
      }
      return result
    }

    var employees: [JSONValue] { (tables["employees"] ?? [:]).values.sorted { ($0["number"]?.string ?? "") < ($1["number"]?.string ?? "") } }
    var importEntries: Int { (tables["activities"] ?? [:]).values.filter { $0["action"]?.string == "imported" }.count }
  }

  static func plan(_ store: Store, _ rows: [[String]]) throws -> ImportPlan {
    let mapping = ImportColumns.guess(.employees, headers: rows[0], rows: rows)
    return try ImportWrites.planEmployees(
      store.context(), rows: rows, mapping: mapping, options: ImportOptions(asOf: "2026-12-01", today: "2026-12-01"))
  }

  @MainActor
  @Test("60 employees are saved in 3 writes of 25, 25 and 10, then the one activity entry")
  func batchesOf25() async throws {
    let file = Self.employeesFile(60)
    let store = Store(file.records)
    let plan = try Self.plan(store, file.rows)
    #expect(plan.employees?.add == 60)
    var reported: [EmployeeImportProgress] = []
    var sizes: [Int] = []
    let result = try await ImportWrites.commitEmployees(plan, progress: { reported.append($0) }) { transaction in
      let before = store.employees.count
      let tally = try store.write(transaction)
      sizes.append(store.employees.count - before)
      return tally
    }
    #expect(sizes == [25, 25, 10, 0])
    #expect(store.writes == 4)
    #expect(reported.map(\.done) == [0, 25, 50, 60])
    #expect(reported.allSatisfy { $0.total == 60 })
    #expect(result.added == 60 && result.updated == 0 && result.skipped == 0)
    #expect(store.employees.count == 60)
    #expect(store.importEntries == 1)
  }

  @MainActor
  @Test("a batch refused part way keeps the batches before it, saves nothing after it and logs nothing")
  func refusalKeepsEarlierBatches() async throws {
    let file = Self.employeesFile(60)
    let store = Store(file.records, refuse: 2)
    let plan = try Self.plan(store, file.rows)
    var reported: [Int] = []
    await #expect(throws: SyncWriteError.refused("You can't change payroll or people records.")) {
      try await ImportWrites.commitEmployees(plan, progress: { reported.append($0.done) }) { transaction in
        try store.write(transaction)
      }
    }
    // The first 25 stay; the second batch was refused whole, the third never tried.
    #expect(store.writes == 2)
    #expect(store.employees.map { $0["number"]?.string ?? "" } == (1...25).map { String(format: "E%03d", $0) })
    #expect(reported == [0, 25])
    #expect(store.importEntries == 0)
    // Planned again, as the page does: the 25 saved are already here, the other 35 are added.
    let again = try Self.plan(store, file.rows)
    #expect(again.employees?.existing == 25)
    #expect(again.employees?.add == 35)
  }

  @Test("the import in one transaction saves the same as the batches")
  func oneTransactionMatchesBatches() throws {
    let file = Self.employeesFile(30)
    let store = Store(file.records)
    let ctx = store.context()
    let plan = try ImportWrites.planEmployees(
      ctx, rows: file.rows, mapping: ImportColumns.guess(.employees, headers: file.rows[0], rows: file.rows),
      options: ImportOptions(asOf: "2026-12-01", today: "2026-12-01"))
    var reported: [Int] = []
    let result = try ImportWrites.commitEmployees(ctx, plan, progress: { reported.append($0.done) })
    #expect(result.added == 30)
    #expect(reported == [0, 25, 30])
    #expect(ctx.changes.filter { if case .put("activities", _) = $0 { true } else { false } }.count == 1)
  }

  @MainActor
  @Test("staff, and a file with nothing ready, are refused before anything is saved")
  func refusedBeforeSaving() async throws {
    let file = Self.employeesFile(3)
    let store = Store(file.records)
    let plan = try Self.plan(store, file.rows)
    await #expect(throws: WriteFailure("Only owners, admins and accountants can import employees.")) {
      try await ImportWrites.commitEmployees(plan, link: PwLink(userId: "user-test", role: .staff, removed: false)) {
        try store.write($0)
      }
    }
    let empty = try Self.plan(store, [file.rows[0]])
    await #expect(throws: WriteFailure("There is nothing to import.")) {
      try await ImportWrites.commitEmployees(empty) { try store.write($0) }
    }
    #expect(store.writes == 0)
  }

  /// The file's employees saved in one go, as a first import.
  static func importAll(_ store: Store, _ rows: [[String]]) throws {
    _ = try store.write { ctx in
      let plan = try ImportWrites.planEmployees(
        ctx, rows: rows, mapping: ImportColumns.guess(.employees, headers: rows[0], rows: rows),
        options: ImportOptions(asOf: "2026-12-01", today: "2026-12-01"))
      return try ImportWrites.commitEmployees(ctx, plan)
    }
  }

  static func updatePlan(_ store: Store, _ rows: [[String]]) throws -> ImportPlan {
    try ImportWrites.planEmployees(
      store.context(), rows: rows, mapping: ImportColumns.guess(.employees, headers: rows[0], rows: rows),
      options: ImportOptions(asOf: "2026-12-01", updateExisting: true, today: "2026-12-01"))
  }

  @MainActor
  @Test("an employee changed elsewhere during the import stops it there; one deleted meanwhile isn't brought back")
  func changedElsewhereStops() async throws {
    let file = Self.employeesFile(60)
    let store = Store(file.records)
    try Self.importAll(store, file.rows)
    var renamed = [file.rows[0]]
    for row in file.rows.dropFirst() { renamed.append([row[0], row[1].replacingOccurrences(of: "Test", with: "Renamed")]) }
    let plan = try Self.updatePlan(store, renamed)
    #expect(plan.employees?.update == 60)
    func id(_ number: String) -> String { store.employees.first { $0["number"]?.string == number }?["id"]?.string ?? "" }
    let gone = id("E005")
    let changed = id("E030")
    // Deleted on another device after the plan was made.
    store.tables["employees"]?[gone] = nil
    var reported: [Int] = []
    await #expect(
      throws: WriteFailure(
        "{name} was changed somewhere else during the import, so it stopped there. The employees before them are saved; check the file and import it again.",
        ["name": "Changed Elsewhere"])
    ) {
      try await ImportWrites.commitEmployees(plan, progress: { reported.append($0.done) }) { transaction in
        let tally = try store.write(transaction)
        // Another device renames E030 once the first batch is saved.
        if case .object(var fields)? = store.tables["employees"]?[changed], fields["name"] != .string("Changed Elsewhere") {
          fields["name"] = .string("Changed Elsewhere")
          fields["updatedAt"] = .string("2026-12-08T10:00:00.000Z")
          store.tables["employees"]?[changed] = .object(fields)
        }
        return tally
      }
    }
    #expect(reported == [0, 25])
    #expect(store.employees.count == 59)
    #expect(store.tables["employees"]?[gone] == nil)
    #expect(store.tables["employees"]?[changed]?["name"]?.string == "Changed Elsewhere")
    #expect(store.employees.first { $0["number"]?.string == "E001" }?["name"]?.string == "Renamed Employee 1")
    #expect(store.employees.first { $0["number"]?.string == "E026" }?["name"]?.string == "Test Employee 26")
    #expect(store.importEntries == 1)
  }

  @MainActor
  @Test("two rows naming the same employee (by number, then by Civil ID) both save")
  func sameEmployeeTwice() async throws {
    let header = ["Employee Number", "Name", "Civil ID"]
    let store = Store(Self.employeesFile(1).records)
    try Self.importAll(store, [header, ["E001", "Test Employee 1", "285010112345"]])
    let plan = try Self.updatePlan(store, [header, ["E001", "Renamed Once", ""], ["", "Renamed Twice", "285010112345"]])
    #expect(plan.employees?.update == 2)
    let result = try await ImportWrites.commitEmployees(plan) { try store.write($0) }
    #expect(result.updated == 2)
    #expect(store.employees.count == 1)
  }

  // MARK: All companies' filters

  static let categories = ["kuwaiti", "gcc", "expat", "stateless", "domestic"]

  @Test("the filters are read back as the web's loadFilters reads them")
  func filtersRead() {
    let saved = PwAllCompaniesFilters(
      companyId: "co-2", typeId: "security", department: "Operations", category: "gcc", view: "left")
    #expect(saved.json == #"{"companyId":"co-2","typeId":"security","department":"Operations","category":"gcc","view":"left"}"#)
    #expect(PwAllCompaniesFilters.read(saved.json, categories: Self.categories) == saved)
    // Values not chosen are left out.
    #expect(PwAllCompaniesFilters(view: "current").json == #"{"view":"current"}"#)
    #expect(PwAllCompaniesFilters().json == "{}")
    // Nothing saved, or not an object of them: none.
    for raw in [nil, "", "not json", "[1,2]", "null", "\"text\"", "{}"] as [String?] {
      #expect(PwAllCompaniesFilters.read(raw, categories: Self.categories) == PwAllCompaniesFilters(), "\(raw ?? "nil")")
    }
    // Each value only when it can be one.
    let odd = #"{"companyId":"","typeId":7,"department":"Sales","category":"martian","view":"everyone"}"#
    #expect(PwAllCompaniesFilters.read(odd, categories: Self.categories) == PwAllCompaniesFilters(department: "Sales"))
    #expect(PwAllCompaniesFilters.key == "almailbooks.people.all-companies")
  }

  // MARK: Company types from the companies on the device

  @Test("the types offered are the built-in ones, then every company's own, once each and by name")
  func typesOfEveryCompany() {
    let companies: [JSONValue] = [
      ["id": "co-1", "companyType": ["id": "security", "name": "Security services"]],
      ["id": "co-2", "companyType": ["name": "Yacht chartering"]],
      ["id": "co-3", "companyType": ["name": "Facility management", "nameAr": "إدارة المرافق"]],
      // The same type, named in English only here: its Arabic name stays.
      ["id": "co-4", "companyType": ["name": "Facility management"]],
      ["id": "co-5"],
    ]
    let options = SwCompany.typeOptions(companies)
    let names = options.map { $0["name"]?.string ?? "" }
    #expect(Array(names.prefix(5)) == SwCompany.builtInTypes.map { $0["name"]?.string ?? "" })
    #expect(Array(names.dropFirst(5)) == ["Facility management", "Yacht chartering"])
    #expect(options[5]["nameAr"] == "إدارة المرافق")
    // In Arabic, by the Arabic name where there is one (`companyTypeName(type, 'ar')`).
    let two: [JSONValue] = [
      ["companyType": ["name": "Alpha trading", "nameAr": "تجارة ألفا"]],
      ["companyType": ["name": "Zinc works", "nameAr": "أعمال الزنك"]],
    ]
    #expect(SwCompany.typeOptions(two).dropFirst(5).map { $0["name"]?.string ?? "" } == ["Alpha trading", "Zinc works"])
    let arabic = SwCompany.typeOptions(two, arabic: true)
    #expect(arabic.dropFirst(5).map { $0["name"]?.string ?? "" } == ["Zinc works", "Alpha trading"])
    // A type typed again as another company's is that one (`resolveCompanyType`).
    let typed = SwCompany.resolveType(["name": "", "nameAr": "إدارة المرافق"], known: options)
    #expect(typed?["id"] == options[5]["id"])
  }

  @Test("the company records of the account's copies on the device, and nothing of a copy it may not read")
  func companyRecordsOfCopies() throws {
    let root = temporaryDirectory()
    let legacy = temporaryDirectory()
    func copy(
      _ root: URL, user: String = OWNER, company: String, status: SyncState.Status = .ready, type: String? = "Yacht chartering"
    ) throws -> Mirror {
      let folder = MirrorFolders.folder(root: root, userId: user, companyId: company)
      var state = SyncState(companyId: company, userId: user, role: .owner, status: .ready, name: "Test \(company)")
      state.status = status
      var fields: [String: JSONValue] = ["id": .string(company), "name": .string("Test \(company)")]
      if let type { fields["companyType"] = ["name": .string(type)] }
      return try Mirror.seeded(
        directory: folder, state: state,
        records: [
          "companies": [.object(fields)],
          "employees": [record("e1", ["name": "Test Employee", "basicSalary": 450], company: company)],
        ])
    }
    let first = try copy(root, company: "co-a")
    // A change after the snapshot (in the journal) is read too.
    try first.write { tx in
      tx.put("companies", "co-a", ["id": "co-a", "name": "Test co-a", "companyType": ["name": "Bakery"]])
    }
    _ = try copy(legacy, company: "co-b", type: nil)
    _ = try copy(root, company: "co-removed", status: .removed)
    _ = try copy(root, company: "co-left")
    _ = try copy(root, user: STAFF, company: "co-other")
    // A copy put aside is never read, nor one that can't be read.
    let aside = try copy(root, company: "co-aside")
    #expect(MirrorFolders.setAside(aside.directory) != nil)
    let broken = try copy(root, company: "co-broken")
    try Data("?".utf8).write(to: broken.directory.appendingPathComponent("CURRENT"))
    // Still downloading: no company record yet.
    let downloading = MirrorFolders.folder(root: root, userId: OWNER, companyId: "co-new")
    _ = try Mirror.create(
      directory: downloading,
      state: SyncState(companyId: "co-new", userId: OWNER, role: .owner, status: .downloading, name: "Test co-new"))

    let journal = first.directory.appendingPathComponent("g1/journal.log")
    let before = try Data(contentsOf: journal)
    let members: Set<String> = ["co-a", "co-b", "co-removed", "co-other", "co-aside", "co-broken", "co-new"]
    let records = MirrorFolders.companyRecords(userId: OWNER, companies: members, roots: [root, legacy])
    #expect(records.map { $0["id"]?.string ?? "" } == ["co-a", "co-b"])
    #expect(records.first?["companyType"]?["name"] == "Bakery")
    // Only the company record: nothing else of the copy comes with it, and nothing on disk changes.
    #expect(records.allSatisfy { $0["basicSalary"] == nil })
    #expect(try Data(contentsOf: journal) == before)
    let peeked = try Mirror.peek(directory: first.directory, table: "companies")
    #expect(peeked.state.userId == OWNER)
    #expect(peeked.records.keys.sorted() == ["co-a"])
    #expect(try Mirror.peek(directory: first.directory, table: "invoices").records.isEmpty)
    #expect(throws: MirrorError.missing) { try Mirror.peek(directory: temporaryDirectory(), table: "companies") }
    // Another account's copies are never read for this one.
    #expect(MirrorFolders.companyRecords(userId: STAFF, companies: ["co-a"], roots: [root]).isEmpty)
  }
}
