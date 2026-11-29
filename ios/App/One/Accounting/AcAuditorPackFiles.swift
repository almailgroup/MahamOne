import Foundation
import MahamKit

// The auditor pack (src/apps/books/features/reports/pack.ts): the financial
// statements, trial balance, general ledger, receivables and payables aging,
// fixed asset schedule and register, and the chart of accounts for one
// financial year, as CSV files in a ZIP. Words are in the chosen language
// (or both); file names are always English.

@MainActor
enum AcAuditorPackFiles {
  struct File {
    let name: String
    let label: String
    let data: Data
  }

  private static let statements: [(id: AcStatementId, label: String)] = [
    (.balanceSheet, "Statement of financial position"), (.profitAndLoss, "Statement of profit or loss"),
    (.changesInEquity, "Statement of changes in equity"), (.cashFlow, "Statement of cash flows"),
    (.trialBalance, "Trial balance"), (.assetSchedule, "Fixed asset schedule"),
  ]

  private static let agingBuckets = ["Current", "1–30 days", "31–60 days", "61–90 days", "Over 90 days"]

  /// `buildAuditorPack(data, year, language)`.
  static func build(_ one: OneData, year: AcRange, language: String) -> [File] {
    let books = one.acBooks
    let (primary, secondary) = AcReportLang.pair(language, company: one.company)
    let texts = [primary] + (secondary.map { [$0] } ?? [])
    let p = books.precision
    let scale = pow(10, Double(p))
    let major = { (minor: Int) -> CsvValue in .number(Double(minor) / scale) }
    /// Headings in one language, or "English / Arabic" for both.
    let heading = { (key: String) -> String in texts.map { $0.t(key) }.joined(separator: " / ") }
    let names = { (name: String, nameAr: String?) -> [CsvValue] in
      texts.map { lang in
        .text(lang.isArabic && !(nameAr ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? nameAr! : name)
      }
    }
    var files: [File] = []

    for statement in statements {
      let model = AcReportModels.build(
        statement.id, books: books, assets: one.records(.assets), runs: one.records(.depreciationRuns), range: year,
        asOf: year.to, compare: statement.id != .trialBalance && statement.id != .assetSchedule, detail: true)
      let table = AcReportCsv.table(model, primary: primary, secondary: secondary, precision: p)
      files.append(file("\(model.file).csv", statement.label, table.headers, table.rows))
    }

    // General ledger: every account's movements in the year, with balances.
    let activity = AcStatements.generalLedger(books.lines, books.accounts, year, books.fiscalYearEnd)
    // Wording the ledger wrote follows the pack's language; people's own text stays as typed.
    let describe = { (line: AcLine) -> String in
      guard let label = line.label else { return line.description }
      return texts.map { label.translated(in: $0) }.joined(separator: " / ")
    }
    var ledger: [[CsvValue]] = []
    for item in activity {
      let account: [CsvValue] = [.text(item.account.code)] + names(item.account.name, item.account.nameAr)
      ledger.append(account + [.text(year.from), "", .text(heading("Opening balance")), "", "", major(item.opening)])
      for (line, balance) in item.lines {
        ledger.append(
          account + [
            .text(line.date), .text(line.number), .text(describe(line)), line.amount > 0 ? major(line.amount) : "",
            line.amount < 0 ? major(-line.amount) : "", major(balance),
          ])
      }
      ledger.append(
        account + [
          .text(year.to), "", .text(heading("Closing balance")), major(item.debit), major(item.credit),
          major(item.closing),
        ])
    }
    files.append(
      file(
        "general-ledger.csv", "General ledger",
        [heading("Code")] + texts.map { $0.t("Account") } + ["Date", "Number", "Description", "Debit", "Credit", "Balance"]
          .map(heading), ledger))

    // Receivables and payables at the year end.
    let clients = one.records(.clients)
    let contacts = Dictionary(clients.map { ($0.rid, $0) }, uniquingKeysWith: { first, _ in first })
    for (type, name, label, party) in [
      ("invoice", "receivables-aging.csv", "Receivables aging", "Client"),
      ("bill", "payables-aging.csv", "Payables aging", "Vendor"),
    ] {
      let aging = agingAt(one, books: books, asOf: year.to, type: type)
      var rows: [[CsvValue]] = aging.rows.map { row in
        let contact = contacts[row.clientId]
        return names(contact?.str("name") ?? row.clientName, contact?.text("nameAr")) + row.buckets.map(major)
          + [major(row.total)]
      }
      // Payments and credit notes not applied yet, so the total is the books' figure.
      if aging.unapplied != 0 {
        rows.append(
          texts.map { .text($0.t("Payments and credits not applied")) } + agingBuckets.map { _ in "" }
            + [major(aging.unapplied)])
      }
      rows.append(texts.map { .text($0.t("Total")) } + aging.totals.map(major) + [major(aging.total)])
      files.append(
        file(
          name, label, texts.map { $0.t(party) } + agingBuckets.map(heading) + [heading("Total")], rows))
    }

    // Fixed asset register at the year end.
    let register = one.records(.assets)
      .filter { $0.str("status") != "void" && $0.str("purchaseDate") <= year.to }
      .sorted { $0.str("number").compare($1.str("number"), options: .numeric) == .orderedAscending }
    let assetRows: [[CsvValue]] = register.map { asset in
      let disposalDate = asset.obj("disposal")?.text("date")
      let disposed = disposalDate.map { $0 <= year.to } ?? false
      let accumulated =
        disposed
        ? 0
        : min(
          AcDepreciation.accumulatedAt(AcDepreciationTerms(asset), year.to, p),
          Int(Money.toMinor(Money.dec(asset.num("cost")) - Money.dec(asset.num("salvageValue")), p)))
      let category = books.accountsById[asset.str("assetAccountId")]
      let cost = Int(Money.toMinor(Money.dec(asset.num("cost")), p))
      return [.text(asset.str("number"))] + names(asset.str("name"), asset.text("nameAr"))
        + (category.map { names($0.name, $0.nameAr) } ?? texts.map { _ in "" })
        + [
          .text(asset.str("purchaseDate")), value(asset["cost"]), value(asset["salvageValue"]),
          value(asset["usefulLifeMonths"]),
          .text(heading(asset.str("method") == "straight_line" ? "Straight line" : "Declining balance")),
          major(accumulated), disposed ? .number(0) : major(cost - accumulated), .of(asset.text("location")),
          .of(asset.text("custodian")), .of(asset.text("serialNumber")),
          .text(heading(disposed ? "Disposed of" : "In use")),
        ]
    }
    files.append(
      file(
        "fixed-asset-register.csv", "Fixed asset register",
        [heading("Number")] + texts.map { $0.t("Name") } + texts.map { $0.t("Category") }
          + [
            "Purchase date", "Cost", "Salvage value", "Useful life (months)", "Depreciation method",
            "Accumulated depreciation", "Book value", "Location", "Custodian", "Serial number", "Status",
          ].map(heading), assetRows))

    // Chart of accounts with the balance at the year end: the mapping auditors start from.
    var balances: [String: Int] = [:]
    for line in books.lines where line.date <= year.to { balances[line.accountId, default: 0] += line.amount }
    let chart = books.accounts
      .sorted { $0.code.compare($1.code, options: .numeric) == .orderedAscending }
      .map { account -> [CsvValue] in
        [
          .text(account.code), .text(account.name), .text(account.nameAr ?? ""),
          .text(heading(AcAccountTypes.label(account.type))), major(balances[account.id] ?? 0),
        ]
      }
    files.append(
      file(
        "chart-of-accounts.csv", "Chart of accounts",
        [heading("Code"), primary.t("Name in English"), primary.t("Name in Arabic"), heading("Type"),
         heading("Balance (debit positive)")], chart))
    return files
  }

  /// The pack as a ZIP (`auditorPackZip`).
  static func zip(_ files: [File]) -> Data {
    Zip.create(files.map { Zip.Entry(name: $0.name, data: $0.data) })
  }

  /// CSV with a byte-order mark, so spreadsheet apps read Arabic correctly.
  private static func file(_ name: String, _ label: String, _ headers: [String], _ rows: [[CsvValue]]) -> File {
    File(name: name, label: label, data: Csv.fileData(headers: headers, rows: rows))
  }

  /// A number as the record keeps it (`asset.cost`), or nothing.
  private static func value(_ json: JSONValue?) -> CsvValue {
    if let number = json?.double { return .number(number) }
    if let text = json?.string { return .text(text) }
    return .empty
  }

  struct Aging {
    var rows: [AcAgingRowMinor]
    var totals: [Int]
    var unapplied: Int
    var total: Int
  }

  struct AcAgingRowMinor {
    let clientId: String
    let clientName: String
    let buckets: [Int]
    let total: Int
  }

  /// `agingAt(docs, payments, clients, asOf, type, currency, ledger)`: what
  /// was owed on a date, in minor units of the company's currency, and what
  /// the books held on trade receivables (payables) then.
  static func agingAt(_ one: OneData, books: AcBooks, asOf: String, type: String) -> Aging {
    let p = books.precision
    let currency = books.currency
    var names: [String: String] = [:]
    for client in one.records(.clients) { names[client.rid] = client.str("name") }
    var applied: [String: Decimal] = [:]
    for payment in one.records(.payments) where (type == "bill") == (payment.str("direction") == "out") {
      if payment.str("date") > asOf { continue }
      // Voided on the day the cheque came back (or was cancelled), not before.
      let voidedOn = payment.text("voidedOn") ?? payment.obj("cheque")?.text("returnedOn") ?? payment.str("date")
      if payment.flag("voided") && voidedOn <= asOf { continue }
      for allocation in payment.list("allocations") {
        let id = allocation.str("documentId")
        applied[id] = (applied[id] ?? 0) + Money.dec(allocation.num("amount"))
      }
    }
    var order: [String] = []
    var byClient: [String: [Int]] = [:]
    for doc in one.records(.documents) where doc.str("type") == type && AcReports.counts(doc) {
      if doc.str("issueDate") > asOf { continue }
      // A retention still held on that date is not owed yet.
      var released: Decimal = 0
      for release in doc.list("retentionReleases") where release.str("date") <= asOf {
        if let reversed = release.text("reversedOn"), reversed <= asOf { continue }
        released += Money.dec(release.num("amount"))
      }
      let totals = doc.obj("totals")
      let owed =
        Money.dec(totals?.num("total") ?? 0) - Money.dec(totals?.num("retention") ?? 0) + released
        - (applied[doc.rid] ?? 0)
      if owed <= 0 { continue }
      let rateValue = doc.num("exchangeRate")
      let rate: Decimal = doc.str("currency") == currency ? 1 : (rateValue != 0 ? Money.dec(rateValue) : 1)
      let minor = Int(Money.toMinor(owed * rate, p))
      let index = AcReports.bucket(doc.text("dueDate"), asOf)
      let client = doc.str("clientId")
      if byClient[client] == nil { order.append(client) }
      var row = byClient[client] ?? [0, 0, 0, 0, 0]
      row[index] += minor
      byClient[client] = row
    }
    var unsorted: [AcAgingRowMinor] = []
    for id in order {
      let buckets: [Int] = byClient[id] ?? [0, 0, 0, 0, 0]
      var total = 0
      for value in buckets { total += value }
      unsorted.append(AcAgingRowMinor(clientId: id, clientName: names[id] ?? "—", buckets: buckets, total: total))
    }
    // Largest first; a tie keeps the order they came in.
    let rows: [AcAgingRowMinor] = unsorted.indices
      .sorted { (a: Int, b: Int) -> Bool in
        let x = unsorted[a].total
        let y = unsorted[b].total
        return x == y ? a < b : x > y
      }
      .map { unsorted[$0] }
    var totals: [Int] = [0, 0, 0, 0, 0]
    for row in rows {
      for i in 0..<5 { totals[i] += row.buckets[i] }
    }
    var aged = 0
    for value in totals { aged += value }
    let accountType = type == "invoice" ? "asset_receivable" : "liability_payable"
    var trade = Set<String>()
    for account in books.accounts where account.type == accountType { trade.insert(account.id) }
    var balance = 0
    for line in books.lines where line.date <= asOf && trade.contains(line.accountId) { balance += line.amount }
    let owedInBooks = type == "invoice" ? balance : -balance
    return Aging(rows: rows, totals: totals, unapplied: owedInBooks - aged, total: owedInBooks)
  }
}

/// `modelToCsv(model, precision, primary, secondary)`: a report's rows in its
/// language (English and Arabic side by side in both), amounts as plain
/// numbers in the currency.
@MainActor
enum AcReportCsv {
  static func table(_ report: AcReportModel, primary: AcReportLang, secondary: AcReportLang?, precision: Int)
    -> (headers: [String], rows: [[CsvValue]])
  {
    let scale = pow(10, Double(precision))
    let hasCode = report.rows.contains { !($0.record?.code ?? "").isEmpty }
    let headers =
      (hasCode ? [primary.t("Code")] : []) + [primary.t("Description")]
      + (secondary.map { [$0.t("Description")] } ?? [])
      + report.columns.map { AcReportText.heading($0, format: primary.format, in: primary) }
    let rows: [[CsvValue]] = report.rows.map { row in
      let code: [CsvValue] = hasCode ? [.text(row.record?.code ?? "")] : []
      let values: [CsvValue] = report.columns.indices.map { index in
        guard index < row.values.count, let value = row.values[index] else { return .empty }
        return .number(Double(value) / scale)
      }
      let labels: [CsvValue] =
        [.text(AcReportText.label(row, format: primary.format, in: primary))]
        + (secondary.map { [.text(AcReportText.label(row, format: $0.format, in: $0))] } ?? [])
      return code + labels + values
    }
    return (headers, rows)
  }
}
