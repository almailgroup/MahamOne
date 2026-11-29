import Foundation
import Testing

@testable import MahamKit

/// The import ports (MahamKit/Write/Import) against the web's own outputs
/// (Fixtures/writes-import.json, written by
/// ios/scripts/web-fixtures/writes-import.gen.ts): the file read into the
/// same rows, the same columns guessed, the same plan (rows, statuses,
/// messages, records), and the same records written by the import, or the
/// same refusal.
@Suite("Import: files planned and imported as the web does")
struct WriteImportTests {
  /// The import scenarios (every one but the pure cases).
  static func imports() throws -> [WriteScenario] {
    try WriteParity.scenarios("import").filter { $0.input["action"]?.string != "cases" }
  }

  @Test func filesAreReadAndColumnsGuessedAsTheWebDoes() throws {
    for scenario in try Self.imports() {
      let input = scenario.input
      let kind = try #require(ImportKind(rawValue: input["kind"]?.string ?? ""))
      let rows = ImportScenario.rows(input["rows"])
      if let csv = input["csv"]?.string {
        #expect(ImportFile.parseCsvRows(csv) == rows, "\(scenario.name): rows")
      }
      let guessed = ImportColumns.guess(kind, headers: rows.first ?? [], rows: rows)
      #expect(guessed == ImportScenario.mapping(input["guessed"]), "\(scenario.name): guessed columns")
      let missing = ImportColumns.missing(kind, ImportScenario.mapping(input["mapping"])).map(\.key)
      #expect(missing == (input["missing"]?.array ?? []).compactMap(\.string), "\(scenario.name): missing")
    }
  }

  @Test func everyPlanMatchesTheWeb() throws {
    let scenarios = try Self.imports()
    #expect(scenarios.count > 10)
    for scenario in scenarios {
      let input = scenario.input
      let kind = try #require(ImportKind(rawValue: input["kind"]?.string ?? ""))
      // The plan was made before the action, with the ids from `planIdStart`.
      let planning = WriteScenario(
        name: scenario.name, now: scenario.now, today: scenario.today, userId: scenario.userId,
        userName: scenario.userName, role: scenario.role, input: input, idStart: input["planIdStart"]?.int ?? 0,
        before: scenario.before, after: scenario.before, error: nil)
      let ctx = planning.context()
      let context = try ImportWrites.loadContext(ctx, kind: kind)
      let plan = ImportWrites.plan(
        kind, rows: ImportScenario.rows(input["rows"]), mapping: ImportScenario.mapping(input["mapping"]),
        options: ImportScenario.options(input["options"]), context: context, in: ctx)
      let mine = ImportScenario.json(plan)
      let web = input["plan"] ?? .null
      if !mine.sameData(web) {
        Issue.record("\(scenario.name): the plan differs at \(WriteParity.difference(mine, web))")
      }
      #expect(ctx.changes.isEmpty, "\(scenario.name): planning writes nothing")
    }
  }

  @Test func everyImportMatchesTheWeb() throws {
    for scenario in try Self.imports() {
      let input = scenario.input
      let kind = try #require(ImportKind(rawValue: input["kind"]?.string ?? ""))
      let ctx = scenario.context()
      var reported: [EmployeeImportProgress] = []
      let rows = ImportScenario.rows(input["rows"])
      let mapping = ImportScenario.mapping(input["mapping"])
      let options = ImportScenario.options(input["options"])
      // Item codes from the cloud: the web plans the file first, then asks the counter.
      var reserved: ReservedCounter?
      if let counter = input["reserved"]?["counter"]?.int {
        let first = ReservedCounter(counter: counter, period: input["reserved"]?["period"]?.string ?? "")
        let context = try ImportWrites.loadContext(ctx, kind: kind)
        let plan = ImportWrites.plan(kind, rows: rows, mapping: mapping, options: options, context: context, in: ctx)
        let requests = input["requests"]?.array ?? []
        let asked = ImportWrites.itemCodesRequest(ctx, plan: plan)
        #expect(asked?.min == requests.first?["min"]?.int, "\(scenario.name): the counter asked for")
        #expect(asked?.date == requests.first?["date"]?.string, "\(scenario.name)")
        let end = ImportWrites.itemCodesBlockEnd(ctx, plan: plan, first: first)
        #expect(end == requests.dropFirst().first?["min"]?.int, "\(scenario.name): the block's end")
        reserved = first
      }
      do {
        let result = try ImportWrites.commit(
          ctx, kind: kind, rows: rows, mapping: mapping, options: options, reserved: reserved,
          link: ImportScenario.link(input["link"]), progress: { reported.append($0) })
        if let first = reserved {
          // The server's counter is moved past the last code given (`coverItemCodes`).
          let cover = InventoryWrites.itemCodesCover(ctx, period: first.period, last: first.counter)
          #expect(cover?.min == input["requests"]?[2]?["min"]?.int, "\(scenario.name): the counter covered")
        }
        if let error = scenario.error {
          Issue.record("\(scenario.name): the web refused (\(error)); the port didn't")
          continue
        }
        WriteParity.assertMatches(scenario.applying(ctx.changes), scenario.after, scenario: scenario.name)
        let mine = ImportScenario.json(result)
        let web = input["result"] ?? .null
        if !mine.sameData(web) {
          Issue.record("\(scenario.name): the result differs at \(WriteParity.difference(mine, web))")
        }
        if kind == .employees {
          #expect(reported.first?.done == 0, "\(scenario.name): progress starts at 0")
          #expect(reported.last.map { $0.done == $0.total } == true, "\(scenario.name): progress ends done")
        }
      } catch {
        let message = (error as? WriteFailure)?.description ?? String(describing: error)
        guard let expected = scenario.error else {
          Issue.record("\(scenario.name): the port refused (\(message)); the web didn't")
          continue
        }
        #expect(message == expected, "\(scenario.name)")
        WriteParity.assertMatches(scenario.before, scenario.after, scenario: scenario.name + " (refused)")
      }
    }
  }

  // MARK: The pure functions

  static func cases() throws -> JSONValue {
    let scenario = try #require(try WriteParity.scenarios("import").first { $0.input["action"]?.string == "cases" })
    return scenario.input["cases"] ?? .null
  }

  @Test func csvTextAndFilesAreReadAsTheWebReadsThem() throws {
    let cases = try Self.cases()
    for item in cases["csv"]?.array ?? [] {
      let text = item["text"]?.string ?? ""
      #expect(ImportFile.parseCsvRows(text) == ImportScenario.rows(item["rows"]), "csv \(text.debugDescription)")
    }
    for item in cases["decode"]?.array ?? [] {
      let bytes = [UInt8](Data(base64Encoded: item["base64"]?.string ?? "") ?? Data())
      #expect(ImportFile.decodeCsv(bytes) == item["text"]?.string, "decode \(bytes.prefix(6))")
    }
    for (index, item) in (cases["files"]?.array ?? []).enumerated() {
      let data = Data(base64Encoded: item["base64"]?.string ?? "") ?? Data()
      let name = item["name"]?.string ?? ""
      do {
        let rows = try ImportFile.read(data, name: name)
        #expect(item["error"] == nil, "file \(index) \(name): the web refused it")
        #expect(rows == ImportScenario.rows(item["rows"]), "file \(index) \(name)")
      } catch {
        #expect((error as? WriteFailure)?.description == item["error"]?.string, "file \(index) \(name)")
      }
    }
  }

  @Test func workbooksAreReadAsTheWebReadsThem() throws {
    let cases = try Self.cases()
    let books = cases["xlsx"]?.array ?? []
    #expect(books.count >= 5)
    for (index, item) in books.enumerated() {
      let bytes = [UInt8](Data(base64Encoded: item["base64"]?.string ?? "") ?? Data())
      #expect(ImportFile.spreadsheetKind(bytes).rawValue == item["kind"]?.string, "workbook \(index): kind")
      do {
        let rows = try ImportXlsx.read(bytes)
        #expect(item["error"] == nil, "workbook \(index): the web refused it (\(item["error"]?.string ?? ""))")
        #expect(rows == ImportScenario.rows(item["rows"]), "workbook \(index)")
      } catch {
        #expect((error as? WriteFailure)?.description == item["error"]?.string, "workbook \(index)")
      }
    }
  }

  @Test func amountsAndDatesAreReadAsTheWebReadsThem() throws {
    let cases = try Self.cases()
    for item in cases["amounts"]?.array ?? [] {
      let text = item["text"]?.string ?? ""
      #expect(ImportFile.parseAmount(text) == item["value"]?.double, "amount \(text.debugDescription)")
    }
    for item in cases["dates"]?.array ?? [] {
      let text = item["text"]?.string ?? ""
      for format in ImportFile.DateFormat.allCases {
        #expect(
          ImportFile.parseDate(text, format) == item["values"]?[format.rawValue]?.string,
          "date \(text.debugDescription) as \(format.rawValue)")
        #expect(
          ImportFile.readFileDate(text, format) == item["file"]?[format.rawValue]?.string,
          "file date \(text.debugDescription) as \(format.rawValue)")
      }
    }
    for item in cases["detect"]?.array ?? [] {
      let values = (item["values"]?.array ?? []).compactMap(\.string)
      let found = ImportFile.detectDateFormats(values, preferDayFirst: item["dayFirst"]?.bool ?? true)
      #expect(found.map(\.rawValue) == (item["formats"]?.array ?? []).compactMap(\.string), "detect \(values)")
    }
  }

  @Test func columnsAreGuessedAsTheWebGuessesThem() throws {
    let cases = try Self.cases()
    for item in cases["headers"]?.array ?? [] {
      let kind = try #require(ImportKind(rawValue: item["kind"]?.string ?? ""))
      let headers = (item["headers"]?.array ?? []).compactMap(\.string)
      let rows = ImportScenario.rows(item["rows"])
      #expect(
        ImportColumns.guess(kind, headers: headers, rows: rows) == ImportScenario.mapping(item["mapping"]),
        "\(kind) \(headers)")
      #expect(headers.map(ImportColumns.normalizeHeader) == (item["normalized"]?.array ?? []).compactMap(\.string))
    }
    for item in cases["missing"]?.array ?? [] {
      let kind = try #require(ImportKind(rawValue: item["kind"]?.string ?? ""))
      let keys = ImportColumns.missing(kind, ImportScenario.mapping(item["mapping"])).map(\.key)
      #expect(keys == (item["keys"]?.array ?? []).compactMap(\.string), "missing \(kind)")
    }
    // The columns themselves, field for field.
    for kind in ImportKind.allCases {
      let web = cases["columns"]?[kind.rawValue]?.array ?? []
      let mine = ImportColumns.columns(kind)
      #expect(mine.count == web.count, "\(kind) columns")
      for (column, expected) in zip(mine, web) {
        #expect(column.key == expected["key"]?.string)
        #expect(column.label == expected["label"]?.string, "\(kind).\(column.key)")
        #expect(column.required == (expected["required"]?.bool ?? false), "\(kind).\(column.key)")
        #expect(column.aliases == (expected["aliases"]?.array ?? []).compactMap(\.string), "\(kind).\(column.key)")
        #expect(column.exact == (expected["exact"]?.array ?? []).compactMap(\.string), "\(kind).\(column.key)")
      }
    }
  }

  @Test func templatesAreTheWebs() throws {
    let cases = try Self.cases()
    let templates = cases["templates"]?.array ?? []
    #expect(templates.count == 7)
    for item in templates {
      let kind = try #require(ImportKind(rawValue: item["kind"]?.string ?? ""))
      let type = ImportOptions.DocumentType(rawValue: item["documentType"]?.string ?? "") ?? .invoice
      let template = ImportColumns.template(kind, documentType: type, stockAllowed: item["stockAllowed"]?.bool ?? true)
      #expect(template.fileName == item["name"]?.string)
      #expect(template.csv == item["csv"]?.string, "\(template.fileName)")
      #expect(template.data.prefix(3) == Data([0xEF, 0xBB, 0xBF]))
    }
  }

  @Test func employeesCellsAreReadAsTheWebReadsThem() throws {
    let cases = try Self.cases()
    for item in cases["fileNames"]?.array ?? [] {
      let text = item["text"]?.string ?? ""
      let found = ImportColumns.arabicNameFromFileName(text)
      #expect(found?.name == item["value"]?["name"]?.string, "file name \(text)")
      #expect(found?.number == item["value"]?["number"]?.string, "file name number \(text)")
    }
    for item in cases["nationalities"]?.array ?? [] {
      let text = item["text"]?.string ?? ""
      #expect(ImportPeople.nationalityCode(text) == item["code"]?.string, "nationality \(text)")
      #expect(ImportPeople.isStatelessText(text) == item["stateless"]?.bool, "stateless \(text)")
    }
    for item in cases["jobTitles"]?.array ?? [] {
      let text = item["text"]?.string ?? ""
      #expect(ImportPeople.arabicJobTitle(text) == item["ar"]?.string, "job title \(text)")
      #expect(ImportPeople.englishJobTitle(text) == item["en"]?.string, "job title \(text)")
    }
    for item in cases["phones"]?.array ?? [] {
      let text = item["text"]?.string ?? ""
      let phone = ImportPeople.readPhone(text)
      #expect(phone?.phone == item["value"]?["phone"]?.string, "phone \(text)")
      #expect(phone?.kind.rawValue == item["value"]?["kind"]?.string, "phone kind \(text)")
    }
    for item in cases["genders"]?.array ?? [] {
      #expect(ImportPeople.readGender(item["text"]?.string ?? "") == item["value"]?.string)
    }
    for item in cases["bloods"]?.array ?? [] {
      #expect(ImportPeople.readBloodGroup(item["text"]?.string ?? "") == item["value"]?.string)
    }
    for item in cases["numberKeys"]?.array ?? [] {
      #expect(ImportPeople.employeeNumberKey(item["text"]?.string ?? "") == item["value"]?.string)
    }
  }

  @Test func messagesCanBeShownInAnotherLanguage() {
    let options = ImportOptions(asOf: "2026-09-30", formatDate: { "on \($0)" })
    let issue = ImportWords(options: options).issue(
      .info, "{documents} expire on {date}.", ["documents": .labels(["Civil ID", "Residency"]), "date": .date("2026-11-15")])
    #expect(issue.text == "Civil ID and Residency expire on on 2026-11-15.")
    #expect(issue.key == "{documents} expire on {date}.")
    #expect(RowIssue.listOf(["أ", "ب", "ج"], arabic: true) == "أ وب وج")
    #expect(RowIssue.listOf(["A", "B", "C"], arabic: false) == "A, B, and C")
    #expect(ImportOptions.defaultAsOf(today: "2026-03-15") == "2026-02-28")
  }
}

/// Reads a scenario's input and writes the port's plan and result as the web's JSON.
enum ImportScenario {
  static func rows(_ value: JSONValue?) -> [[String]] {
    (value?.array ?? []).map { ($0.array ?? []).map { $0.string ?? "" } }
  }

  /// A mapping as the web keeps it (fields not in the file are null).
  static func mapping(_ value: JSONValue?) -> ColumnMapping {
    (value?.object ?? [:]).compactMapValues(\.int)
  }

  static func options(_ value: JSONValue?) -> ImportOptions {
    ImportOptions(
      contactType: ImportOptions.ContactType(rawValue: value?["contactType"]?.string ?? "") ?? .customer,
      documentType: ImportOptions.DocumentType(rawValue: value?["documentType"]?.string ?? "") ?? .invoice,
      asOf: value?["asOf"]?.string ?? "",
      dateFormat: ImportFile.DateFormat(rawValue: value?["dateFormat"]?.string ?? "") ?? .dayFirst,
      fileName: value?["fileName"]?.string ?? "", updateExisting: value?["updateExisting"]?.bool ?? false,
      warehouseId: value?["warehouseId"]?.string, today: value?["today"]?.string)
  }

  static func link(_ value: JSONValue?) -> PwLink? {
    guard let value, value.object != nil, let role = MemberRole(rawValue: value["role"]?.string ?? "") else {
      return nil
    }
    return PwLink(userId: value["userId"]?.string ?? "", role: role, removed: value["status"]?.string == "removed")
  }

  static func json(_ result: ImportResult) -> JSONValue {
    var fields: [String: JSONValue] = [
      "kind": .string(result.kind.rawValue), "added": .number(Double(result.added)),
      "skipped": .number(Double(result.skipped)), "newContacts": .number(Double(result.newContacts)),
      "documents": .number(Double(result.documents)), "journalNumber": result.journalNumber.map(JSONValue.string) ?? .null,
    ]
    if let updated = result.updated { fields["updated"] = .number(Double(updated)) }
    if let salaries = result.salaries { fields["salaries"] = .bool(salaries) }
    if let entries = result.stockEntries {
      fields["stockEntries"] = .array(
        entries.map { ["id": .string($0.id), "number": .string($0.number), "kind": .string($0.kind)] })
    }
    return .object(fields)
  }

  static func json(_ plan: ImportPlan) -> JSONValue {
    var fields: [String: JSONValue] = [
      "kind": .string(plan.kind.rawValue), "rows": .array(plan.rows.map(json)),
      "ready": .number(Double(plan.ready)), "skipped": .number(Double(plan.skipped)),
      "errors": .number(Double(plan.errors)), "newContacts": .number(Double(plan.newContacts)),
      "totals": [
        "debit": .number(Double(plan.totals.debit)), "credit": .number(Double(plan.totals.credit)),
        "difference": .number(Double(plan.totals.difference)),
      ],
    ]
    if let summary = plan.employees { fields["employees"] = json(summary) }
    if let stock = plan.stock {
      fields["stock"] = [
        "value": .number(Double(stock.value)), "opening": .number(Double(stock.opening)),
        "warehouses": .number(Double(stock.warehouses)), "counted": .number(Double(stock.counted)),
        "differences": .number(Double(stock.differences)),
      ]
    }
    if let codes = plan.itemCodes { fields["itemCodes"] = .number(Double(codes)) }
    if let existing = plan.existing { fields["existing"] = .number(Double(existing)) }
    if let stock = plan.openingStock { fields["openingStock"] = .number(Double(stock)) }
    return .object(fields)
  }

  static func json(_ row: PlannedRow) -> JSONValue {
    [
      "line": .number(Double(row.line)), "status": .string(row.status.rawValue),
      "issues": .array(row.issues.map { ["level": .string($0.level.rawValue), "text": .string($0.text)] }),
      "cells": .object(row.cells.mapValues(JSONValue.string)), "record": row.record.map(json) ?? .null,
    ]
  }

  static func json(_ record: ImportRecord) -> JSONValue {
    switch record {
    case .contacts(let value):
      return ["kind": "contacts", "value": ["client": value.client, "openingBalance": .number(value.openingBalance)]]
    case .products(let value):
      let stock: JSONValue =
        value.stock.map {
          [
            "warehouseId": .string($0.warehouseId), "quantity": .number($0.quantity), "unitCost": .number($0.unitCost),
            "as": .string($0.kind.rawValue), "onRecord": .number($0.onRecord),
          ]
        } ?? .null
      return [
        "kind": "products",
        "value": [
          "product": value.product, "source": .string(value.source.rawValue), "update": .bool(value.update),
          "stock": stock,
        ],
      ]
    case .opening(let value):
      return [
        "kind": "opening",
        "value": [
          "accountId": .string(value.accountId), "debit": .number(value.debit), "credit": .number(value.credit),
          "description": .string(value.description),
        ],
      ]
    case .documents(let value):
      return [
        "kind": "documents",
        "value": ["doc": value.doc, "newContact": value.newContact ?? .null, "promote": value.promote ?? .null],
      ]
    case .employees(let value):
      return [
        "kind": "employees",
        "value": [
          "employee": value.employee, "existing": value.existing ?? .null,
          "drivingLicence": value.drivingLicence.map {
            ["number": .string($0.number), "expiryDate": $0.expiryDate.map(JSONValue.string) ?? .null]
          } ?? .null,
          "leaveOpening": value.leaveOpening.map { ["date": .string($0.date), "days": .number($0.days)] } ?? .null,
        ],
      ]
    }
  }

  static func json(_ s: EmployeeImportSummary) -> JSONValue {
    let n = { (value: Int) in JSONValue.number(Double(value)) }
    return [
      "add": n(s.add), "update": n(s.update), "existing": n(s.existing), "empty": n(s.empty), "notes": n(s.notes),
      "rowsWithNotes": n(s.rowsWithNotes), "arabicNamesFromFiles": n(s.arabicNamesFromFiles),
      "arabicJobTitles": n(s.arabicJobTitles),
      "nationalities": [
        "mapped": n(s.nationalities.mapped), "unknown": n(s.nationalities.unknown),
        "missing": n(s.nationalities.missing), "stateless": n(s.nationalities.stateless),
      ],
      "phones": ["kuwaiti": n(s.phones.kuwaiti), "international": n(s.phones.international), "kept": n(s.phones.kept)],
      "accountNumbers": n(s.accountNumbers), "ibans": n(s.ibans), "drivingLicences": n(s.drivingLicences),
      "civilIdsToCheck": n(s.civilIdsToCheck), "expired": n(s.expired), "expiring": n(s.expiring),
      "futureHireDates": n(s.futureHireDates), "missingHireDates": n(s.missingHireDates),
      "documentExpiry": s.documentExpiry.map { ["total": n($0.total), "sameAsCivilId": n($0.sameAsCivilId)] } ?? .null,
      "salaries": .bool(s.salaries), "leaveBalanceColumn": .bool(s.leaveBalanceColumn),
      "leaveBalances": n(s.leaveBalances),
    ]
  }
}
