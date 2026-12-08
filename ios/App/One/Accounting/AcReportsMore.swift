import MahamKit
import SwiftUI

// The reports outside the statements: aging, tax, sales and payments for
// sales and purchases (src/apps/books/pages/reports/sales.tsx), credit
// control (receivables.tsx), stock (inventory.tsx) and the auditor pack.

// MARK: Sales and purchases

/// Aging, totals per contact and payments, for sales or purchases; and the tax summary.
struct AcSalesReport: View {
  let report: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var preset = "this-quarter"
  @State private var custom = AcDate.presetRange("this-quarter", AcDate.today)
  @State private var currency: String?

  private var out: Bool { report == "payables" || report == "purchases" || report == "payments-made" }

  /// `KIND`: purchase reports are the sales ones seen from the other side.
  private var kind: String {
    switch report {
    case "payables": "aging"
    case "purchases": "sales"
    case "payments-made": "payments"
    default: report
    }
  }

  var body: some View {
    let one = model.one
    let format = one.format
    let code = currency ?? format.currency
    let range = preset == "custom" ? custom : AcDate.presetRange(preset, AcDate.today)
    VStack(alignment: .leading, spacing: 16) {
      Card {
        AcToolbar {
          if kind != "aging" {
            AcRangePicker(preset: $preset, custom: $custom, options: rangeOptions)
          }
          // `CurrencySelect`: every currency, by code and name, searchable.
          Combobox(
            selection: currencyBinding(format),
            options: DcOptions.currencies().map { ComboOption(value: $0.value, label: $0.label) },
            searchPlaceholder: t("Search currencies…"))
          WebButton(t("Export CSV"), icon: .download, variant: .outline, size: .sm) {
            CsvExport.share(csv(code, range: range))
          }
        }
      }
      switch kind {
      case "aging": agingCard(code, format: format)
      case "tax": taxCards(code, range: range, format: format)
      case "sales": salesCard(code, range: range, format: format)
      default: paymentsCards(code, range: range, format: format)
      }
    }
  }

  /// `exportCurrent`: the report on screen, with its total row.
  private func csv(_ code: String, range: AcRange) -> CsvExport {
    let one = model.one
    let docs = one.records(.documents)
    let clients = one.records(.clients)
    let party = out ? t("Vendor") : t("Client")
    let stamp = "\(range.from)_\(range.to)" == "0000-01-01_9999-12-31" ? "all" : "\(range.from)_\(range.to)"
    switch kind {
    case "aging":
      let aging = AcReports.aging(docs, clients, currency: code, asOf: AcDate.today, type: out ? "bill" : "invoice")
      let rows: [[CsvValue]] =
        aging.rows.map { row in
          [.text(contactName(row.clientId, fallback: row.clientName))] + row.buckets.map(CsvValue.number)
            + [.number(row.total)]
        } + [[.text(t("Total"))] + aging.totals.map(CsvValue.number) + [.number(aging.total)]]
      return CsvExport(
        name: CsvExport.dated(out ? "payables-aging" : "receivables-aging"),
        headers: [party] + AcReports.agingBuckets.map { t($0) } + [t("Total")], rows: rows)
    case "tax":
      let tax = AcReports.tax(docs, clients, currency: code, range: range)
      let rows: [[CsvValue]] =
        tax.rows.map { [.text($0.name), .number($0.rate), .number($0.base), .number($0.tax)] }
        + [[.text(t("Total")), .empty, .number(tax.net), .number(tax.tax)]]
      return CsvExport(
        name: "tax-summary-\(stamp)", headers: [t("Tax"), t("Rate %"), t("Taxable amount"), t("Tax amount")],
        rows: rows)
    case "sales":
      let sales = AcReports.byContact(docs, clients, currency: code, range: range, type: out ? "bill" : "invoice")
      let rows: [[CsvValue]] =
        sales.rows.map { row in
          [
            .text(contactName(row.clientId, fallback: row.clientName)), .number(Double(row.invoices)),
            .number(row.invoiced), .number(row.paid), .number(row.outstanding),
          ]
        } + [
          [
            .text(t("Total")), .number(Double(sales.invoices)), .number(sales.invoiced), .number(sales.paid),
            .number(sales.outstanding),
          ]
        ]
      return CsvExport(
        name: "\(out ? "purchases-by-vendor" : "sales-by-client")-\(stamp)",
        headers: [party, out ? t("Bills") : t("Invoices"), out ? t("Billed") : t("Invoiced"), t("Amount paid"), t("Outstanding")],
        rows: rows)
    default:
      let report = AcReports.payments(one.records(.payments), currency: code, range: range, out: out)
      let rows: [[CsvValue]] = report.list.map { payment in
        [
          .text(payment.str("date")), .text(payment.str("number")), .text(CtPayments.methodLabel(payment.str("method"))),
          .text(payment.str("reference")), .number(payment.num("amount")),
        ]
      }
      return CsvExport(
        name: "\(out ? "payments-made" : "payments-received")-\(stamp)",
        headers: [t("Date"), t("Number"), t("Method"), t("Reference"), t("Amount")], rows: rows)
    }
  }

  private var rangeOptions: [(value: String, label: String)] {
    AcReports.rangePresets + [("custom", "Custom…")]
  }

  private func currencyBinding(_ format: CompanyFormat) -> Binding<String?> {
    Binding(
      get: { currency ?? format.currency },
      set: { picked in if let picked, !picked.isEmpty { currency = picked } })
  }

  private func money(_ value: Double, _ code: String, _ format: CompanyFormat) -> String {
    format.money(value, code)
  }

  private func rangeText(_ range: AcRange, _ format: CompanyFormat) -> String {
    preset == "all"
      ? t("at any time")
      : t("from {from} to {to}", ["from": format.date(range.from), "to": format.date(range.to)])
  }

  private func contactName(_ id: String, fallback: String = "—") -> String {
    let name = model.one.contactName(id)
    return name.isEmpty ? fallback : name
  }

  private func contactRoute(_ id: String) -> Route {
    .contact(out ? .vendor : .customer, id: id)
  }

  // MARK: Aging

  @ViewBuilder
  private func agingCard(_ code: String, format: CompanyFormat) -> some View {
    let one = model.one
    let aging = AcReports.aging(
      one.records(.documents), one.records(.clients), currency: code, asOf: AcDate.today, type: out ? "bill" : "invoice")
    ListCard {
      Text(
        out
          ? t("Unpaid bills by how late they are, as at {date}.", ["date": format.date(AcDate.today)])
          : t("Unpaid invoices by how late they are, as at {date}.", ["date": format.date(AcDate.today)])
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
    } rows: {
      if aging.rows.isEmpty {
        AcCardText(t("Nothing outstanding in {currency}.", ["currency": code]), centered: true)
      } else {
        ForEach(aging.rows.indices, id: \.self) { index in
          agingRow(aging.rows[index], code: code, format: format)
        }
        agingTotals(aging, code: code, format: format)
      }
    }
  }

  private func agingRow(_ row: AcAgingRow, code: String, format: CompanyFormat) -> some View {
    AcTapRow(action: { router.push(contactRoute(row.clientId)) }) {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(contactName(row.clientId, fallback: row.clientName))
            .font(.web(16, .medium))
            .foregroundStyle(palette.slate(900))
            .frame(maxWidth: .infinity, alignment: .leading)
          Text(money(row.total, code, format))
            .font(.web(14, .semibold, tabular: true))
            .foregroundStyle(palette.slate(900))
            .environment(\.layoutDirection, .leftToRight)
        }
        FlowLayout(spacing: 10, lineSpacing: 4) {
          ForEach(row.buckets.indices, id: \.self) { index in
            if row.buckets[index] != 0 {
              Text("\(t(AcReports.agingBuckets[index])) \(money(row.buckets[index], code, format))")
                .font(.web(12, index >= 3 ? .medium : .regular, tabular: true))
                .foregroundStyle(index >= 3 ? palette[.red(600)] : palette.slate(500))
            }
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
    }
  }

  private func agingTotals(_ aging: AcAging, code: String, format: CompanyFormat) -> some View {
    VStack(spacing: 0) {
      ForEach(aging.totals.indices, id: \.self) { index in
        AcLineRow(label: t(AcReports.agingBuckets[index]), value: money(aging.totals[index], code, format))
      }
      AcLineRow(label: t("Total"), value: money(aging.total, code, format), strong: true)
    }
    .background(palette.slate(50).opacity(0.6))
    .overlay(alignment: .top) { Rectangle().fill(palette.slate(200)).frame(height: 2) }
  }

  // MARK: Tax

  @ViewBuilder
  private func taxCards(_ code: String, range: AcRange, format: CompanyFormat) -> some View {
    let one = model.one
    let tax = AcReports.tax(one.records(.documents), one.records(.clients), currency: code, range: range)
    AcStat(t("Net sales"), value: money(tax.net, code, format))
    AcStat(t("Tax collected"), value: money(tax.tax, code, format))
    AcStat(t("Gross"), value: money(tax.gross, code, format))
    ListCard {
      Text(
        tp(
          tax.documents,
          "{count} invoice or credit note issued {range} (drafts and void left out; credit notes deducted).",
          "{count} invoices and credit notes issued {range} (drafts and void left out; credit notes deducted).",
          ["range": rangeText(range, format)])
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
    } rows: {
      if tax.rows.isEmpty {
        AcCardText(t("No taxed sales in this period."), centered: true)
      } else {
        ForEach(tax.rows.indices, id: \.self) { index in
          let row = tax.rows[index]
          ListRow(
            title: row.name,
            subtitle: "\(format.percent(row.rate)) · \(t("Taxable amount")) \(money(row.base, code, format))",
            amount: money(row.tax, code, format))
        }
      }
    }
  }

  // MARK: By contact

  @ViewBuilder
  private func salesCard(_ code: String, range: AcRange, format: CompanyFormat) -> some View {
    let one = model.one
    let sales = AcReports.byContact(
      one.records(.documents), one.records(.clients), currency: code, range: range, type: out ? "bill" : "invoice")
    ListCard {
      Text(
        out
          ? t("Bills received {range}.", ["range": rangeText(range, format)])
          : t("Invoices issued {range}.", ["range": rangeText(range, format)])
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
    } rows: {
      if sales.rows.isEmpty {
        AcCardText(out ? t("No bills in this period.") : t("No invoices in this period."), centered: true)
      } else {
        ForEach(sales.rows.indices, id: \.self) { index in
          let row = sales.rows[index]
          ListRow(
            title: contactName(row.clientId, fallback: row.clientName),
            subtitle: salesLine(row.invoices, paid: row.paid, outstanding: row.outstanding, code: code, format: format),
            amount: money(row.invoiced, code, format),
            action: { router.push(contactRoute(row.clientId)) })
        }
        ListCardFooter {
          Text("\(t("Total")) · \(t(out ? "Billed" : "Invoiced")) \(money(sales.invoiced, code, format))")
            .foregroundStyle(palette.slate(900))
          Text(salesLine(sales.invoices, paid: sales.paid, outstanding: sales.outstanding, code: code, format: format))
        }
      }
    }
  }

  private func salesLine(_ count: Int, paid: Double, outstanding: Double, code: String, format: CompanyFormat) -> String {
    [
      "\(t(out ? "Bills" : "Invoices")) \(format.quantity(Double(count)))",
      "\(t("Amount paid")) \(money(paid, code, format))",
      "\(t("Outstanding")) \(money(outstanding, code, format))",
    ].joined(separator: " · ")
  }

  // MARK: Payments

  @ViewBuilder
  private func paymentsCards(_ code: String, range: AcRange, format: CompanyFormat) -> some View {
    let one = model.one
    let report = AcReports.payments(one.records(.payments), currency: code, range: range, out: out)
    Card {
      VStack(alignment: .leading, spacing: 0) {
        Text(
          out
            ? t("Paid {range}", ["range": rangeText(range, format)])
            : t("Received {range}", ["range": rangeText(range, format)])
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
        Text(money(report.total, code, format))
          .font(.web(24, .semibold, tabular: true))
          .foregroundStyle(palette.slate(900))
          .environment(\.layoutDirection, .leftToRight)
          .padding(.top, 4)
          .padding(.bottom, 12)
        ForEach(report.byMethod.indices, id: \.self) { index in
          HStack {
            Text(t(AcReports.methodLabel(report.byMethod[index].method))).foregroundStyle(palette.slate(600))
            Spacer()
            Text(money(report.byMethod[index].amount, code, format))
              .fontWeight(.medium)
              .foregroundStyle(palette.slate(900))
              .environment(\.layoutDirection, .leftToRight)
          }
          .font(.web(14, tabular: true))
          .padding(.vertical, 4)
        }
      }
      .padding(20)
    }
    ListCard {
      if report.list.isEmpty {
        AcCardText(t("No payments in this period."), centered: true)
      } else {
        ForEach(report.list.map(Rec.init)) { record in
          let payment = record.raw
          ListRow(
            title: contactName(payment.str("clientId")),
            subtitle: [
              payment.str("number"), format.date(payment.text("date")), t(AcReports.methodLabel(payment.str("method"))),
            ].joined(separator: " · "),
            amount: money(payment.num("amount"), code, format),
            action: { router.push(.payment(out ? .made : .received, id: payment.rid)) })
        }
      }
    }
  }
}

// MARK: Credit control

/// Statements of account, customer exposure and retentions (`ReceivablesReports`).
struct AcReceivablesReport: View {
  let report: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var period = "last-month"
  @State private var custom = AcDate.presetRange("last-month", AcDate.today)
  @State private var side = "customer"
  /// The statements' language (`statementLanguageFor({ language: null }, company.language)`).
  @State private var language: String?
  @State private var downloading = false

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      switch report {
      case "statements": statements
      case "exposure": exposure
      default: retentions
      }
    }
  }

  /// Every contact's documents and payments.
  private func grouped() -> (documents: [String: [JSONValue]], payments: [String: [JSONValue]]) {
    var documents: [String: [JSONValue]] = [:]
    var payments: [String: [JSONValue]] = [:]
    for doc in model.one.records(.documents) { documents[doc.str("clientId"), default: []].append(doc) }
    for payment in model.one.records(.payments) { payments[payment.str("clientId"), default: []].append(payment) }
    return (documents, payments)
  }

  private func sortedClients() -> [JSONValue] {
    model.one.records(.clients).sorted { AcText.compare(localName($0), localName($1)) == .orderedAscending }
  }

  // MARK: Statements

  private var range: AcRange {
    if period == "custom" {
      return custom.from <= custom.to ? custom : AcRange(from: custom.to, to: custom.from)
    }
    return AcDate.presetRange(period, AcDate.today)
  }

  @ViewBuilder
  private var statements: some View {
    let format = model.one.format
    let range = self.range
    let rows = statementRows(range, format: format)
    Card {
      AcToolbar {
        Segmented(
          selection: $period,
          options: AcAccountStatements.periods.map { SegmentOption($0.value, t($0.label)) }, small: true)
        if period == "custom" {
          HStack(spacing: 8) {
            DateField(value: customFrom, required: true)
            DateField(value: customTo, required: true)
          }
        }
        Text(
          t(
            "Clients with a balance on {date}, with what happened from {from} to {to}.",
            ["date": format.date(range.to), "from": format.date(range.from), "to": format.date(range.to)])
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
        Select(
          selection: Binding(get: { statementLanguage }, set: { language = $0 }),
          options: [
            SelectOption("ar-en", t("Arabic and English")), SelectOption("ar", t("Arabic")),
            SelectOption("en", t("English")),
          ]
        )
        .accessibilityLabel(Text(t("Statement language")))
        // Always there, as on the web; with no client to show, nothing to make.
        FlowLayout(spacing: 8) {
          WebButton(t("Download all as one PDF"), icon: .download, size: .sm, loading: downloading) {
            Task { await downloadAll(rows, range: range) }
          }
          .disabled(rows.isEmpty)
          WebButton(t("CSV"), icon: .fileSpreadsheet, variant: .outline, size: .sm) {
            CsvExport.share(statementsCsv(rows, range: range))
          }
          .disabled(rows.isEmpty)
        }
      }
    }
    ListCard {
      if rows.isEmpty {
        WebEmptyState(
          title: t("No client has a balance"),
          description: t("Statements show here for clients who owe you or are in credit."))
      } else {
        ForEach(rows.indices, id: \.self) { index in
          statementRow(rows[index].client, rows[index].statement, format: format)
        }
      }
    }
  }

  private var statementLanguage: String {
    if let language { return language }
    let pick = model.one.company?.str("language") ?? ""
    return ["ar", "en", "ar-en"].contains(pick) ? pick : "ar-en"
  }

  /// `downloadAll`: every statement shown, in one PDF, made by the web's own code.
  private func downloadAll(_ rows: [(client: JSONValue, statement: AcStatement)], range: AcRange) async {
    guard !downloading else { return }
    downloading = true
    defer { downloading = false }
    let records = grouped()
    let format = model.one.format
    let items: [JSONValue] = rows.map { row in
      .object([
        "client": row.client, "documents": .array(records.documents[row.client.rid] ?? []),
        "payments": .array(records.payments[row.client.rid] ?? []),
        "currency": .string(row.client.text("currency") ?? format.currency),
      ])
    }
    do {
      let made = try await PDFRenderer.shared.statements(
        side: "customer", items: items, from: range.from, to: range.to, language: statementLanguage,
        company: model.one.company ?? .null)
      let url = try AppFiles.write(made.data, name: made.name, type: "application/pdf", key: "statements")
      FileViewer.show(url)
      model.toast = Toast(kind: .success, message: tp(rows.count, "{count} statement ready", "{count} statements ready"))
    } catch {
      model.toast = Toast(kind: .error, message: DcPdf.message(error))
    }
  }

  /// The statements' `exportCsv`: amounts written with the currency's decimals.
  private func statementsCsv(_ rows: [(client: JSONValue, statement: AcStatement)], range: AcRange) -> CsvExport {
    let headers = [
      t("Client"), t("Number"), t("Currency"), t("Opening balance"), t("Debits"), t("Credits"), t("Closing balance"),
      t("Overdue"), t("Retention held"),
    ]
    let lines: [[CsvValue]] = rows.map { row in
      let s = row.statement
      let amount = { (minor: Int) -> CsvValue in
        .text(String(format: "%.\(s.precision)f", Double(minor) / pow(10, Double(s.precision))))
      }
      return [
        .text(row.client.str("name")), .text(row.client.str("number")), .text(s.currency), amount(s.opening),
        amount(s.debits), amount(s.credits), amount(s.closing), amount(s.overdue), amount(s.retentionHeld),
      ]
    }
    return CsvExport(name: "Statements \(range.from) to \(range.to)", headers: headers, rows: lines)
  }

  private var customFrom: Binding<String> {
    Binding(get: { custom.from }, set: { custom = AcRange(from: $0, to: custom.to) })
  }

  private var customTo: Binding<String> {
    Binding(get: { custom.to }, set: { custom = AcRange(from: custom.from, to: $0) })
  }

  private func statementRows(_ range: AcRange, format: CompanyFormat) -> [(client: JSONValue, statement: AcStatement)] {
    let records = grouped()
    var out: [(client: JSONValue, statement: AcStatement)] = []
    for client in sortedClients() where client["isCustomer"]?.bool != false && !client.flag("archived") {
      let statement = AcAccountStatements.build(
        customer: true, documents: records.documents[client.rid] ?? [], payments: records.payments[client.rid] ?? [],
        from: range.from, to: range.to, currency: client.text("currency") ?? format.currency)
      if statement.closing != 0 { out.append((client, statement)) }
    }
    return out
  }

  private func statementRow(_ client: JSONValue, _ s: AcStatement, format: CompanyFormat) -> some View {
    func m(_ minor: Int) -> String {
      format.money(Money.toNumber(Money.fromMinor(Int64(minor), s.precision)), s.currency)
    }
    // `?tab=statement`: the customer's statement.
    return AcTapRow(action: { router.push(path: Route.contact(.customer, id: client.rid).path + "?tab=statement") }) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .firstTextBaseline) {
          VStack(alignment: .leading, spacing: 2) {
            Text(localName(client)).font(.web(16, .medium)).foregroundStyle(palette.slate(900))
            Text(client.str("number")).font(.web(12)).foregroundStyle(palette.slate(500))
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          Text(m(s.closing))
            .font(.web(14, .semibold, tabular: true))
            .foregroundStyle(palette.slate(900))
            .environment(\.layoutDirection, .leftToRight)
        }
        Text(
          [
            "\(t("Opening balance")) \(m(s.opening))", "\(t("Debits")) \(m(s.debits))",
            "\(t("Credits")) \(m(s.credits))",
          ].joined(separator: " · ")
        )
        .font(.web(12, tabular: true))
        .foregroundStyle(palette.slate(500))
        Text("\(t("Overdue")) \(m(s.overdue))")
          .font(.web(12, s.overdue > 0 ? .medium : .regular, tabular: true))
          .foregroundStyle(s.overdue > 0 ? palette[.red(600)] : palette.slate(500))
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
    }
  }

  // MARK: Exposure

  @ViewBuilder
  private var exposure: some View {
    let format = model.one.format
    let rows = exposureRows(format)
    Card {
      VStack(alignment: .leading, spacing: 12) {
        Text(t("What each client owes, plus cheques they gave that have not cleared yet."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
        WebButton(t("CSV"), icon: .fileSpreadsheet, variant: .outline, size: .sm) {
          CsvExport.share(exposureCsv(rows))
        }
        .disabled(rows.isEmpty)
      }
      .padding(16)
    }
    ListCard {
      if rows.isEmpty {
        WebEmptyState(
          title: t("No credit to watch"),
          description: t("Clients who owe you, have a credit limit or are on hold show here."))
      } else {
        ForEach(rows.indices, id: \.self) { index in
          exposureRow(rows[index].client, rows[index].position, returned: rows[index].returned, format: format)
        }
      }
    }
  }

  /// The exposure's `exportCsv`.
  private func exposureCsv(_ rows: [(client: JSONValue, position: AcExposure, returned: Int)]) -> CsvExport {
    let headers = [
      t("Client"), t("Credit limit"), t("Balance due"), t("Cheques not yet cleared"), t("Exposure"), t("Available"),
      t("Overdue"), t("Returned cheques"), t("On credit hold"),
    ]
    let lines: [[CsvValue]] = rows.map { row in
      let p = row.position
      let amount = { (minor: Int) -> CsvValue in
        .text(String(format: "%.\(p.precision)f", Double(minor) / pow(10, Double(p.precision))))
      }
      return [
        .text(row.client.str("name")), p.limit.map(amount) ?? .text(""), amount(p.balance), amount(p.uncleared),
        amount(p.exposure), p.available.map(amount) ?? .text(""), amount(p.overdue), .number(Double(row.returned)),
        .text(row.client.flag("creditHold") ? t("Yes") : ""),
      ]
    }
    return CsvExport(name: "Customer exposure \(AcDate.today)", headers: headers, rows: lines)
  }

  private func exposureRows(_ format: CompanyFormat) -> [(client: JSONValue, position: AcExposure, returned: Int)] {
    let records = grouped()
    let today = AcDate.today
    var rows: [(client: JSONValue, position: AcExposure, returned: Int)] = []
    for client in sortedClients() where client["isCustomer"]?.bool != false && !client.flag("archived") {
      let payments = records.payments[client.rid] ?? []
      let position = AcAccountStatements.exposure(
        client: client, documents: records.documents[client.rid] ?? [], payments: payments,
        companyCurrency: format.currency, today: today)
      let returned = payments.filter { $0.str("direction") != "out" && $0.obj("cheque")?.str("status") == "returned" }
        .count
      if position.exposure > 0 || position.limit != nil || client.flag("creditHold") || returned > 0 {
        rows.append((client, position, returned))
      }
    }
    func share(_ p: AcExposure) -> Double {
      if let limit = p.limit, limit != 0 { return Double(p.exposure) / Double(limit) }
      return p.exposure != 0 ? 1 : 0
    }
    return rows.enumerated().sorted { a, b in
      let x = share(a.element.position)
      let y = share(b.element.position)
      if x != y { return x > y }
      if a.element.position.exposure != b.element.position.exposure {
        return a.element.position.exposure > b.element.position.exposure
      }
      return a.offset < b.offset
    }.map { $0.element }
  }

  private func exposureRow(_ client: JSONValue, _ p: AcExposure, returned: Int, format: CompanyFormat) -> some View {
    func m(_ minor: Int) -> String { format.acMoney(minor) }
    return AcTapRow(action: { router.push(.contact(.customer, id: client.rid)) }) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .firstTextBaseline) {
          Text(localName(client)).font(.web(16, .medium)).foregroundStyle(palette.slate(900))
            .frame(maxWidth: .infinity, alignment: .leading)
          Text(m(p.exposure))
            .font(.web(14, .semibold, tabular: true))
            .foregroundStyle(palette.slate(900))
            .environment(\.layoutDirection, .leftToRight)
        }
        if client.flag("creditHold") || returned > 0 {
          HStack(spacing: 6) {
            if client.flag("creditHold") { Badge(t("On credit hold"), tone: .red) }
            if returned > 0 {
              Badge(tp(returned, "{count} returned cheque", "{count} returned cheques"), tone: .red)
            }
          }
        }
        Text(
          [
            "\(t("Balance due")) \(m(p.balance))", "\(t("Cheques not yet cleared")) \(m(p.uncleared))",
          ].joined(separator: " · ")
        )
        .font(.web(12, tabular: true))
        .foregroundStyle(palette.slate(500))
        Text(limitText(p, m))
          .font(.web(12, tabular: true))
          .foregroundStyle(palette.slate(600))
        // `CreditBar`: the exposure against the limit, amber near it and red above it.
        if let limit = p.limit {
          CtCreditBar(share: limit > 0 ? Double(p.exposure) / Double(limit) : (p.exposure > 0 ? 2 : 0))
            .padding(.vertical, 4)
        }
        Text("\(t("Overdue")) \(m(p.overdue))")
          .font(.web(12, p.overdue > 0 ? .medium : .regular, tabular: true))
          .foregroundStyle(p.overdue > 0 ? palette[.red(600)] : palette.slate(500))
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
    }
  }

  private func documentAction(_ doc: JSONValue) -> (() -> Void)? {
    guard let route = AcLinks.document(doc) else { return nil }
    return { router.push(route) }
  }

  private func limitText(_ p: AcExposure, _ m: (Int) -> String) -> String {
    guard let limit = p.limit else { return t("No credit limit") }
    if let available = p.available, available < 0 {
      return t("{amount} over the limit of {limit}", ["amount": m(-available), "limit": m(limit)])
    }
    return t("{amount} left of {limit}", ["amount": m(p.available ?? 0), "limit": m(limit)])
  }

  // MARK: Retentions

  private static let bands: [(label: String, max: Int)] = [
    ("Under 3 months", 90), ("3 to 6 months", 182), ("6 to 12 months", 365), ("Over a year", Int.max),
  ]

  @ViewBuilder
  private var retentions: some View {
    let format = model.one.format
    let rows = retentionRows()
    let own = rows.filter { $0.doc.str("currency") == format.currency }
    let total = own.reduce(0) { $0 + $1.held }
    Card {
      AcToolbar {
        Segmented(
          selection: $side,
          options: [SegmentOption("customer", t("Held by clients")), SegmentOption("vendor", t("Held from vendors"))],
          small: true)
        WebButton(t("CSV"), icon: .fileSpreadsheet, variant: .outline, size: .sm) {
          CsvExport.share(retentionsCsv(rows))
        }
        .disabled(rows.isEmpty)
      }
    }
    ForEach(Self.bands.indices, id: \.self) { index in
      AcLineRow(label: t(Self.bands[index].label), value: format.money(bandTotal(own, index)), divider: false)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
        .border(palette.slate(200), in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
    }
    AcLineRow(label: t("Total held"), value: format.money(total), strong: true, tone: .primary(800), divider: false)
      .background(palette.primary(50), in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
      .border(palette.primary(200), in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
    ListCard {
      if rows.isEmpty {
        WebEmptyState(
          title: t("Nothing is held back"),
          description: side == "vendor"
            ? t("Retentions you hold from vendors’ bills show here until you release them.")
            : t("Retentions clients hold from your invoices show here until they are released."))
      } else {
        ForEach(rows.indices, id: \.self) { index in
          retentionRow(rows[index], format: format)
        }
      }
    }
  }

  private func bandTotal(_ rows: [(client: JSONValue, doc: JSONValue, held: Double, age: Int, status: String)], _ index: Int)
    -> Double
  {
    let band = Self.bands[index]
    let lower = index == 0 ? Int.min : Self.bands[index - 1].max
    return rows.filter { $0.age <= band.max && (index == 0 || $0.age > lower) }.reduce(0) { $0 + $1.held }
  }

  private func retentionRows() -> [(client: JSONValue, doc: JSONValue, held: Double, age: Int, status: String)] {
    let records = grouped()
    let type = side == "vendor" ? "bill" : "invoice"
    let today = AcDate.today
    var out: [(client: JSONValue, doc: JSONValue, held: Double, age: Int, status: String)] = []
    for client in sortedClients() {
      let matches = side == "vendor" ? client["isVendor"]?.bool == true : client["isCustomer"]?.bool != false
      guard matches else { continue }
      let docs = (records.documents[client.rid] ?? []).filter {
        $0.str("type") == type && AcLedger.isPosted($0) && AcRetentions.held($0) > 0
      }.sorted { $0.str("issueDate") < $1.str("issueDate") }
      for doc in docs {
        let kind = doc.text("retentionKind") ?? client.text("retentionKind")
        out.append(
          (
            client, doc, AcRetentions.held(doc), AcDate.daysBetween(doc.str("issueDate"), today),
            AcRetentions.status(kind, client, today)
          ))
      }
    }
    return out
  }

  /// The retentions' `exportCsv`.
  private func retentionsCsv(_ rows: [(client: JSONValue, doc: JSONValue, held: Double, age: Int, status: String)])
    -> CsvExport
  {
    let headers = [
      side == "vendor" ? t("Vendor") : t("Client"), t("Document"), t("Date"), t("Days"), t("Kind"), t("Currency"),
      t("Retention"), t("Released"), t("Still held"), t("Status"),
    ]
    let lines: [[CsvValue]] = rows.map { row in
      let kind = row.doc.text("retentionKind") ?? row.client.text("retentionKind")
      let retention = row.doc.obj("totals")?.num("retention") ?? 0
      return [
        .text(row.client.str("name")), .text(row.doc.str("number")), .text(row.doc.str("issueDate")),
        .number(Double(row.age)), .text(t(AcRetentions.kindLabel(kind))), .text(row.doc.str("currency")),
        .number(retention), .number(retention - row.held), .number(row.held),
        .text(t(AcRetentions.statusMeta(row.status).label)),
      ]
    }
    return CsvExport(name: "Retentions \(AcDate.today)", headers: headers, rows: lines)
  }

  /// A retention held: the contact opens on its Retentions tab, the number
  /// opens the document, and Release opens the Retentions tab, where it is
  /// released (`${base}/${id}?tab=retentions`).
  private func retentionRow(
    _ row: (client: JSONValue, doc: JSONValue, held: Double, age: Int, status: String), format: CompanyFormat
  ) -> some View {
    let kind = row.doc.text("retentionKind") ?? row.client.text("retentionKind")
    var details = [format.date(row.doc.text("issueDate"))]
    if let percent = row.doc.number("retentionPercent"), percent != 0 { details.append(format.percent(percent)) }
    details.append(t(AcRetentions.kindLabel(kind)))
    let age = row.age > 0 ? tp(row.age, "{count} day", "{count} days") : t("Today")
    let retentionsTab = Route.contact(side == "vendor" ? .vendor : .customer, id: row.client.rid).path + "?tab=retentions"
    return AcTapRow(action: nil) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .firstTextBaseline) {
          rowLink(localName(row.client), font: .web(16, .medium), color: palette.slate(900)) {
            router.push(path: retentionsTab)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          Text(format.money(row.held, row.doc.text("currency")))
            .font(.web(14, .semibold, tabular: true))
            .foregroundStyle(palette.slate(900))
            .environment(\.layoutDirection, .leftToRight)
        }
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          if let open = documentAction(row.doc) {
            rowLink(row.doc.str("number"), font: .web(12, .medium), color: palette.primary(700), action: open)
          } else {
            Text(row.doc.str("number")).font(.web(12)).foregroundStyle(palette.slate(700))
          }
          Text("· \(details.joined(separator: " · "))")
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
        }
        HStack(spacing: 8) {
          Text(age).font(.web(12)).foregroundStyle(palette.slate(500))
          Badge(status: AcRetentions.statusMeta(row.status))
          Spacer(minLength: 8)
          rowLink(t("Release"), font: .web(14, .medium), color: palette.primary(700)) {
            router.push(path: retentionsTab)
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
    }
  }

  /// A link inside a row (`<Link>`): its words, opening a page.
  private func rowLink(_ text: String, font: Font, color: Color, action: @escaping () -> Void) -> some View {
    Button {
      Haptics.play(.tap)
      action()
    } label: {
      Text(text).font(font).foregroundStyle(color).multilineTextAlignment(.leading)
    }
    .buttonStyle(.plain)
  }
}

// MARK: Inventory

/// Stock on hand, valuation, an item's movements, low stock and issued items (`InventoryReports`).
struct AcInventoryReport: View {
  let report: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var asAt = AcDate.today
  @State private var itemId: String?
  @State private var warehouseId = ""
  @State private var from = ""
  @State private var to = ""
  @State private var employeeId: String?
  /// The team's names by account (`useMemberNames`), for who issued and confirmed an issue.
  @State private var names: [String: String] = [:]

  init(report: String, params: [String: String]) {
    self.report = report
    _itemId = State(initialValue: params["item"])
  }

  private var stockItems: [JSONValue] {
    model.one.records(.products).filter { $0.str("kind") == "stock" }
      .sorted { AcText.compare(localName($0), localName($1)) == .orderedAscending }
  }

  /// The default warehouse first, archived last, then by name.
  private var warehouses: [JSONValue] {
    model.one.records(.warehouses).sorted { a, b in
      if a.flag("isDefault") != b.flag("isDefault") { return a.flag("isDefault") }
      if a.flag("archived") != b.flag("archived") { return !a.flag("archived") }
      return AcText.compare(localName(a), localName(b)) == .orderedAscending
    }
  }

  private var precision: Int { Money.precision(model.one.format.currency) }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if stockItems.isEmpty {
        Card {
          WebEmptyState(
            title: t("No stock items yet"),
            description: t(
              "Mark the goods you keep as stock items. Bills bring them in, invoices take them out, and the cost of sales follows."
            )
          ) {
            if IwGate.items && IwGate.edits(model) {
              WebButton(t("New stock item")) {
                IwIntent.newItem(kind: "stock")
                router.push(.newProduct)
              }
            }
          }
        }
      } else {
        switch report {
        case "stock-on-hand": onHand
        case "stock-valuation": valuation
        case "stock-movements": movements
        case "issued-items": issued
        default: lowStock
        }
      }
    }
  }

  private func warehouseName(_ id: String) -> String {
    model.one.record(.warehouses, id).map { localName($0) } ?? ""
  }

  private func asAtPicker() -> some View {
    Card {
      AcToolbar {
        Field(t("As at")) { DateField(value: $asAt, required: true) }
      }
    }
  }

  // MARK: Stock on hand

  @ViewBuilder
  private var onHand: some View {
    let format = model.one.format
    let levels = AcStock.levels(model.one.records(.stockMovements), precision, asAt: asAt)
    let houses = warehouses.filter { house in
      !house.flag("archived") || levels.values.contains { ($0.byWarehouse[house.rid] ?? 0) != 0 }
    }
    let items = stockItems.filter { !$0.flag("archived") || (levels[$0.rid]?.quantity ?? 0) != 0 }
    let total = items.reduce(0) { $0 + AcLedger.minor(levels[$1.rid]?.value ?? 0, precision) }
    asAtPicker()
    ListCard {
      Text(t("Quantity of each stock item by warehouse, at the end of {date}.", ["date": format.date(asAt)]))
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
      WebButton(t("Export CSV"), icon: .download, variant: .outline, size: .sm) {
        let headers = [t("SKU"), t("Item")] + houses.map { localName($0) } + [t("Total"), t("Value")]
        let rows: [[CsvValue]] = items.map { item in
          let level = levels[item.rid]
          return [.text(item.str("sku")), .text(localName(item))]
            + houses.map { CsvValue.number(level?.byWarehouse[$0.rid] ?? 0) }
            + [.number(level?.quantity ?? 0), .number(level?.value ?? 0)]
        }
        CsvExport.share(CsvExport(name: "stock-on-hand-\(asAt)", headers: headers, rows: rows))
      }
    } rows: {
      ForEach(items.map(Rec.init)) { record in
        let level = levels[record.id]
        AcTapRow(action: { router.push(.report("stock-movements?item=\(record.id)")) }) {
          VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
              Text(localName(record.raw)).font(.web(16, .medium)).foregroundStyle(palette.slate(900))
              if let sku = record.raw.text("sku") { Text(sku).font(.web(12)).foregroundStyle(palette.slate(500)) }
              Spacer()
              Text(format.money(level?.value ?? 0))
                .font(.web(14, .semibold, tabular: true))
                .environment(\.layoutDirection, .leftToRight)
            }
            Text(quantities(level, houses, format))
              .font(.web(12, tabular: true))
              .foregroundStyle((level?.quantity ?? 0) < 0 ? palette[.red(600)] : palette.slate(500))
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
        }
      }
      ListCardFooter {
        Text("\(t("Total")) \(format.acMoney(total))").foregroundStyle(palette.slate(900)).fontWeight(.semibold)
      }
    }
  }

  private func quantities(_ level: AcStockLevel?, _ houses: [JSONValue], _ format: CompanyFormat) -> String {
    var parts: [String] = []
    if houses.count > 1 {
      for house in houses { parts.append("\(localName(house)) \(format.quantity(level?.byWarehouse[house.rid] ?? 0))") }
      parts.append("\(t("Total")) \(format.quantity(level?.quantity ?? 0))")
    } else {
      parts.append(format.quantity(level?.quantity ?? 0))
    }
    return parts.joined(separator: " · ")
  }

  // MARK: Valuation

  @ViewBuilder
  private var valuation: some View {
    let one = model.one
    let format = one.format
    let books = one.acBooks
    let levels = AcStock.levels(one.records(.stockMovements), precision, asAt: asAt)
    let items = stockItems.filter { (levels[$0.rid]?.quantity ?? 0) != 0 || (levels[$0.rid]?.value ?? 0) != 0 }
    let total = items.reduce(0) { $0 + AcLedger.minor(levels[$1.rid]?.value ?? 0, precision) }
    let account = AcSpec.inventory.find(books.accounts, template: books.settings.template)
    asAtPicker()
    ListCard {
      Text(t("Stock valued at weighted average cost (IAS 2), at the end of {date}.", ["date": format.date(asAt)]))
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
      WebButton(t("Export CSV"), icon: .download, variant: .outline, size: .sm) {
        let rows: [[CsvValue]] = items.map { item in
          let level = levels[item.rid]
          return [
            .text(item.str("sku")), .text(localName(item)), .number(level?.quantity ?? 0),
            .number(level?.unitCost ?? 0), .number(level?.value ?? 0),
          ]
        }
        CsvExport.share(
          CsvExport(
            name: "stock-valuation-\(asAt)",
            headers: [t("SKU"), t("Item"), t("Quantity"), t("Average cost"), t("Value")], rows: rows))
      }
    } rows: {
      if items.isEmpty {
        AcCardText(t("No stock on that date."), centered: true)
      } else {
        ForEach(items.map(Rec.init)) { record in
          let level = levels[record.id]
          let unit = record.raw.text("unit").map { " \($0)" } ?? ""
          ListRow(
            title: localName(record.raw),
            subtitle:
              "\(format.quantity(level?.quantity ?? 0))\(unit) · \(t("Average cost")) \(Format.unitPrice(level?.unitCost ?? 0, currency: format.currency, locale: format.locale, display: format.display))",
            amount: format.money(level?.value ?? 0))
        }
        ListCardFooter {
          Text("\(t("Total")) \(format.acMoney(total))").foregroundStyle(palette.slate(900)).fontWeight(.semibold)
        }
      }
    }
    if let account {
      let inBooks = books.lines.reduce(0) { $1.accountId == account.id && $1.date <= asAt ? $0 + $1.amount : $0 }
      Card {
        VStack(alignment: .leading, spacing: 8) {
          Text(
            t(
              "Balance of {account} in the books: {amount}",
              ["account": "\(account.code) \(localName(account.raw))", "amount": format.acMoney(inBooks)])
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(600))
          if inBooks == total {
            Badge(t("Agrees with the books"), tone: .green)
          } else {
            Badge(t("Difference of {amount}", ["amount": format.acMoney(inBooks - total)]), tone: .amber)
          }
        }
        .padding(16)
      }
    }
  }

  // MARK: Movements

  private var movementItem: String? {
    if let itemId, !itemId.isEmpty { return itemId }
    return stockItems.first?.rid
  }

  @ViewBuilder
  private var movements: some View {
    let format = model.one.format
    let item = movementItem.flatMap { model.one.record(.products, $0) }
    let rows = movementRows(item?.rid ?? "")
    let unit = item?.text("unit").map { " \($0)" } ?? ""
    Card {
      AcToolbar {
        Field(t("Item")) {
          Combobox(
            selection: $itemId,
            options: stockItems.map { ComboOption(value: $0.rid, label: localName($0), detail: $0.text("sku")) },
            placeholder: t("Choose an item…"), searchPlaceholder: t("Search items…"))
        }
        if warehouses.count > 1 { warehouseSelect }
        dateRange
      }
    }
    ListCard {
      Text(
        warehouseId.isEmpty
          ? t(
            "Every movement of {item}, with the quantity and value after each one.",
            ["item": item.map { localName($0) } ?? "—"])
          : t(
            "Every movement of {item} in {warehouse}.",
            ["item": item.map { localName($0) } ?? "—", "warehouse": warehouseName(warehouseId)])
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
      // Once an item is chosen (`onExport={item ? exportCsv : undefined}`).
      if let item {
        WebButton(t("Export CSV"), icon: .download, variant: .outline, size: .sm) {
          CsvExport.share(movementsCsv(item, rows: rows.shown))
        }
      }
    } rows: {
      if rows.shown.isEmpty, rows.opening == nil {
        AcCardText(t("No movements in this period."), centered: true)
      } else {
        if let opening = rows.opening {
          // The quantity on hand before the period, and its value for all warehouses.
          ListRow(
            title: t("Balance before"),
            subtitle: warehouseId.isEmpty
              ? "\(format.date(from)) · \(t("Stock value")) \(format.acMoney(opening.value))" : format.date(from),
            amount: "\(format.quantity(opening.quantity))\(unit)")
        }
        ForEach(rows.shown.indices, id: \.self) { index in
          movementRow(rows.shown[index], unit: unit, format: format)
        }
      }
    }
  }

  private var warehouseSelect: some View {
    Field(t("Warehouse")) {
      Select(selection: $warehouseId, options: [SelectOption("", t("All warehouses"))] + warehouseOptions)
    }
  }

  private var warehouseOptions: [SelectOption<String>] {
    warehouses.map { SelectOption($0.rid, localName($0)) }
  }

  private var dateRange: some View {
    HStack(spacing: 8) {
      Field(t("From")) { DateField(value: $from) }
      Field(t("To")) { DateField(value: $to) }
    }
  }

  /// The movements' `exportCsv`: the value after each one only for all warehouses.
  private func movementsCsv(_ item: JSONValue, rows: [(movement: JSONValue, quantity: Double, value: Int)]) -> CsvExport {
    let scale = pow(10, Double(precision))
    let headers = [
      t("Date"), t("Type"), t("Number"), t("Warehouse"), t("In"), t("Out"), t("Unit cost"), t("Value"),
      t("Quantity after"), t("Value after"),
    ]
    let lines: [[CsvValue]] = rows.map { row in
      let m = row.movement
      let quantity = m.num("quantity")
      return [
        .text(m.str("date")), .text(t(AcStock.movementLabel(m.str("sourceType")))), .text(m.str("number")),
        .text(warehouseName(m.str("warehouseId"))), quantity > 0 ? .number(quantity) : .text(""),
        quantity < 0 ? .number(-quantity) : .text(""), .number(m.num("unitCost")), .number(m.num("value")),
        .number(row.quantity), warehouseId.isEmpty ? .number(Double(row.value) / scale) : .text(""),
      ]
    }
    let sku = item.str("sku")
    let name = item.str("name")
    let label = !sku.isEmpty ? sku : (!name.isEmpty ? name : item.rid)
    return CsvExport(name: "stock-movements-\(label)", headers: headers, rows: lines)
  }

  private func movementRows(_ item: String)
    -> (shown: [(movement: JSONValue, quantity: Double, value: Int)], opening: (quantity: Double, value: Int)?)
  {
    let all = model.one.records(.stockMovements)
      .filter { $0.str("productId") == item && (warehouseId.isEmpty || $0.str("warehouseId") == warehouseId) }
      .sorted(by: AcStock.inOrder)
    var quantity = Decimal(0)
    var value = 0
    var opening: (quantity: Double, value: Int)?
    var shown: [(movement: JSONValue, quantity: Double, value: Int)] = []
    for movement in all {
      if !to.isEmpty, movement.str("date") > to { break }
      if !from.isEmpty, movement.str("date") < from {
        quantity += Money.dec(movement.num("quantity"))
        value += AcLedger.minor(movement.num("value"), precision)
        continue
      }
      if !from.isEmpty, opening == nil { opening = (Money.toNumber(quantity), value) }
      quantity += Money.dec(movement.num("quantity"))
      value += AcLedger.minor(movement.num("value"), precision)
      shown.append((movement, Money.toNumber(quantity), value))
    }
    if !from.isEmpty, opening == nil { opening = (Money.toNumber(quantity), value) }
    return (shown, opening)
  }

  private func movementRow(
    _ row: (movement: JSONValue, quantity: Double, value: Int), unit: String, format: CompanyFormat
  ) -> some View {
    let m = row.movement
    let q = m.num("quantity")
    var details = [format.date(m.text("date"))]
    if warehouses.count > 1, warehouseId.isEmpty { details.append(warehouseName(m.str("warehouseId"))) }
    details.append(
      "\(q > 0 ? t("In") : t("Out")) \(format.quantity(abs(q))) × \(Format.unitPrice(m.num("unitCost"), currency: format.currency, locale: format.locale, display: format.display))"
    )
    var after = "\(t("On hand")) \(format.quantity(row.quantity))\(unit)"
    if warehouseId.isEmpty {
      after += " · \(t("Stock value")) \(format.acMoney(row.value))"
    }
    return ListRow(
      title: "\(t(AcStock.movementLabel(m.str("sourceType")))) \(m.str("number"))",
      subtitle: (details + [after]).joined(separator: " · "), amount: format.money(m.num("value")),
      action: { movementLink(m) })
  }

  /// `movementLink`: the page of what a movement came from. A landed cost
  /// opens itself, not the bill with its charges (its `documentId`).
  private func movementLink(_ m: JSONValue) {
    if m.str("sourceType") == "landed_cost" {
      router.push(.landedCost(id: m.str("sourceId")))
    } else if let doc = m.text("documentId").flatMap({ model.one.record(.documents, $0) }), let route = AcLinks.document(doc) {
      router.push(route)
    } else if m.str("sourceType") == "issue" {
      router.push(.stockIssue(id: m.str("sourceId")))
    } else if m.str("sourceType") == "opening" || m.str("sourceType") == "adjustment" || m.str("sourceType") == "transfer" {
      router.push(.stockEntry(id: m.str("sourceId")))
    }
  }

  // MARK: Low stock

  @ViewBuilder
  private var lowStock: some View {
    let one = model.one
    let format = one.format
    let levels = AcStock.levels(one.records(.stockMovements), precision)
    let live = stockItems.filter { !$0.flag("archived") }
    let tracked = live.filter { $0.number("reorderLevel") != nil }
    let low = tracked.filter { (levels[$0.rid]?.quantity ?? 0) <= ($0.number("reorderLevel") ?? 0) }
    let groups = lowGroups(low)
    Card {
      VStack(alignment: .leading, spacing: 12) {
        Text(
          t(
            "Stock items at or below their reorder level. The suggested order brings them to twice the reorder level."
          )
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
        if !low.isEmpty {
          WebButton(t("Export CSV"), icon: .download, variant: .outline, size: .sm) {
            let rows: [[CsvValue]] = low.map { item in
              let onHand = levels[item.rid]?.quantity ?? 0
              let vendor = item.text("preferredVendorId").map { vendorName($0) } ?? ""
              return [
                .text(item.str("sku")), .text(localName(item)), .number(onHand),
                item.number("reorderLevel").map(CsvValue.number) ?? .text(""), .number(suggested(item, onHand)),
                .text(vendor),
              ]
            }
            CsvExport.share(
              CsvExport(
                name: CsvExport.dated("low-stock"),
                headers: [t("SKU"), t("Item"), t("On hand"), t("Reorder level"), t("Suggested order"), t("Vendor")],
                rows: rows))
          }
        }
      }
      .padding(16)
    }
    if low.isEmpty {
      Card {
        AcCardText(
          tracked.isEmpty
            ? t("Set a reorder level on your stock items to see what to reorder.")
            : t("Nothing is at or below its reorder level."), centered: true)
      }
    } else {
      ForEach(groups.indices, id: \.self) { index in
        ListCard {
          HStack(spacing: 8) {
            Text(vendorName(groups[index].vendor)).font(.web(16, .semibold)).foregroundStyle(palette.slate(900))
            Spacer(minLength: 0)
            if DcWrite.documents && DcWrite.edits(model) {
              WebButton(t("Create purchase order"), icon: .shoppingCart, variant: .outline, size: .sm) {
                let group = groups[index]
                NewIntent.start(
                  vendor: group.vendor.isEmpty ? nil : group.vendor,
                  items: group.items.map { ($0.rid, suggested($0, levels[$0.rid]?.quantity ?? 0)) })
                router.push(.newPurchaseDocument(.purchaseOrder))
              }
            }
          }
        } rows: {
          ForEach(groups[index].items.map(Rec.init)) { record in
            let onHand = levels[record.id]?.quantity ?? 0
            let unit = record.raw.text("unit").map { " \($0)" } ?? ""
            ListRow(
              title: localName(record.raw),
              subtitle:
                "\(t("On hand")) \(format.quantity(onHand)) · \(t("Reorder level")) \(format.quantity(record.raw.num("reorderLevel")))",
              amount: "\(format.quantity(suggested(record.raw, onHand)))\(unit)",
              action: { router.push(.report("stock-movements?item=\(record.id)")) })
          }
        }
      }
    }
  }

  private func suggested(_ item: JSONValue, _ onHand: Double) -> Double {
    let value = Money.dec(item.num("reorderLevel")) * 2 - Money.dec(onHand)
    return max(0, Money.toNumber(Money.round(value, 6)))
  }

  private func lowGroups(_ low: [JSONValue]) -> [(vendor: String, items: [JSONValue])] {
    var order: [String] = []
    var byVendor: [String: [JSONValue]] = [:]
    for item in low {
      let key = item.text("preferredVendorId") ?? ""
      if byVendor[key] == nil { order.append(key) }
      byVendor[key, default: []].append(item)
    }
    return order.map { (vendor: $0, items: byVendor[$0] ?? []) }
  }

  private func vendorName(_ id: String) -> String {
    if id.isEmpty { return t("No preferred vendor") }
    let name = model.one.contactName(id)
    return name.isEmpty ? t("Unknown vendor") : name
  }

  // MARK: Issued items

  @ViewBuilder
  private var issued: some View {
    let format = model.one.format
    let kept = model.one.records(.stockIssues).filter { $0.str("status") == "posted" }
    let rows = issuedRows(kept)
    let total = rows.reduce(Decimal(0)) { $0 + Money.dec($1.line.num("quantity")) }
    Card {
      AcToolbar {
        Field(t("Employee")) {
          Combobox(
            selection: $employeeId, options: employeeOptions(kept), placeholder: t("All employees"),
            searchPlaceholder: t("Search employees…"))
        }
        Field(t("Item")) {
          Combobox(
            selection: $itemId, options: itemOptions(kept), placeholder: t("All items"),
            searchPlaceholder: t("Search items…"))
        }
        if warehouses.count > 1 { warehouseSelect }
        dateRange
      }
    }
    // Who issued and confirmed each, by their account when no name was kept;
    // asked only when there are issues.
    .task(id: "\(model.one.companyId ?? "")/\(model.one.records(.stockIssues).isEmpty)") {
      guard !model.one.records(.stockIssues).isEmpty else { return }
      names = await SuMemberNames.names(model)
    }
    ListCard {
      if rows.isEmpty {
        WebEmptyState(
          title: t("No items issued"), description: t("Items issued to employees and confirmed show here, line by line."))
      } else {
        ForEach(rows.indices, id: \.self) { index in
          issuedRow(rows[index].issue, rows[index].line, format: format)
        }
        ListCardFooter {
          Text("\(t("Total")) \(format.quantity(Money.toNumber(total)))").foregroundStyle(palette.slate(900))
          Spacer(minLength: 8)
          WebButton(t("Export CSV"), icon: .download, variant: .outline, size: .sm) {
            CsvExport.share(issuedCsv(rows))
          }
        }
      }
    }
  }

  /// The issued items' `exportCsv`: names in Arabic when the app is.
  private func issuedCsv(_ rows: [(issue: JSONValue, line: JSONValue)]) -> CsvExport {
    let arabic = LanguageStore.shared.isArabic
    let pick = { (record: JSONValue?, key: String) -> String in
      let ar = record?.str("\(key)Ar") ?? ""
      return arabic && !ar.isEmpty ? ar : (record?.str(key) ?? "")
    }
    let headers = [
      t("Date"), t("Number"), t("Employee number"), t("Employee"), t("Job title"), t("Item"), t("Quantity"), t("Unit"),
      t("Warehouse"), t("Issued by"), t("Confirmed by"),
    ]
    let lines: [[CsvValue]] = rows.map { row in
      let recipient = row.issue.obj("recipient")
      return [
        .text(row.issue.str("date")), .text(row.issue.str("number")), .text(recipient?.str("number") ?? ""),
        .text(pick(recipient, "name")), .text(pick(recipient, "jobTitle")), .text(pick(row.line, "name")),
        .number(row.line.num("quantity")), .text(row.line.str("unit")),
        .text(warehouseName(row.issue.str("warehouseId"))), .text(issuer(row.issue)), .text(approver(row.issue)),
      ]
    }
    return CsvExport(name: "issued-items", headers: headers, rows: lines)
  }

  /// `issuer`: the name kept on the issue, else the team member's for the account.
  private func issuer(_ issue: JSONValue) -> String {
    memberName(kept: issue.text("issuedByName"), id: issue.text("issuedBy"))
  }

  /// `approver`: who confirmed the issue, the same way.
  private func approver(_ issue: JSONValue) -> String {
    memberName(kept: issue.text("approvedByName"), id: issue.text("approvedBy"))
  }

  private func memberName(kept: String?, id: String?) -> String {
    if let kept { return kept }
    guard let id else { return "" }
    return names[id] ?? ""
  }

  private func issuedRows(_ kept: [JSONValue]) -> [(issue: JSONValue, line: JSONValue)] {
    let employee = employeeId ?? ""
    let item = itemId ?? ""
    let issues = kept.filter { issue in
      (warehouseId.isEmpty || issue.str("warehouseId") == warehouseId)
        && (employee.isEmpty || issue.obj("recipient")?.str("employeeId") == employee)
        && (from.isEmpty || issue.str("date") >= from) && (to.isEmpty || issue.str("date") <= to)
    }.sorted { a, b in
      a.str("date") != b.str("date")
        ? a.str("date") > b.str("date") : AcText.compare(a.str("number"), b.str("number")) == .orderedDescending
    }
    var out: [(issue: JSONValue, line: JSONValue)] = []
    for issue in issues {
      for line in issue.list("lines") where item.isEmpty || line.str("productId") == item { out.append((issue, line)) }
    }
    return out
  }

  private func person(_ recipient: JSONValue?) -> String {
    guard let recipient else { return "" }
    let arabic = LanguageStore.shared.isArabic
    let name = (arabic ? recipient.text("nameAr") : nil) ?? recipient.str("name")
    let title = (arabic ? recipient.text("jobTitleAr") : nil) ?? recipient.str("jobTitle")
    return title.isEmpty ? name : "\(name) (\(title))"
  }

  /// The employees of the issues themselves (`people`: the latest record of
  /// each), by name.
  private func employeeOptions(_ kept: [JSONValue]) -> [ComboOption] {
    var order: [String] = []
    var people: [String: JSONValue] = [:]
    for issue in kept {
      guard let recipient = issue.obj("recipient") else { continue }
      let id = recipient.str("employeeId")
      if people[id] == nil { order.append(id) }
      people[id] = recipient
    }
    let sorted = order.compactMap { people[$0] }
      .sorted { AcText.compare($0.str("name"), $1.str("name")) == .orderedAscending }
    return [ComboOption(value: "", label: t("All employees"))]
      + sorted.map { recipient in
        ComboOption(
          value: recipient.str("employeeId"), label: person(recipient), detail: recipient.text("number"),
          keywords: "\(recipient.str("name")) \(recipient.str("nameAr")) \(recipient.str("number"))")
      }
  }

  /// The items of the issues themselves (`things`: the latest line of each), by name.
  private func itemOptions(_ kept: [JSONValue]) -> [ComboOption] {
    var order: [String] = []
    var things: [String: JSONValue] = [:]
    for issue in kept {
      for line in issue.list("lines") {
        let id = line.str("productId")
        if things[id] == nil { order.append(id) }
        things[id] = line
      }
    }
    let arabic = LanguageStore.shared.isArabic
    let sorted = order.compactMap { things[$0] }
      .sorted { AcText.compare($0.str("name"), $1.str("name")) == .orderedAscending }
    return [ComboOption(value: "", label: t("All items"))]
      + sorted.map { line in
        ComboOption(value: line.str("productId"), label: (arabic ? line.text("nameAr") : nil) ?? line.str("name"))
      }
  }

  private func issuedRow(_ issue: JSONValue, _ line: JSONValue, format: CompanyFormat) -> some View {
    let arabic = LanguageStore.shared.isArabic
    let name = (arabic ? line.text("nameAr") : nil) ?? line.str("name")
    var details = [format.date(issue.text("date")), issue.str("number"), warehouseName(issue.str("warehouseId"))]
    let issuedBy = issuer(issue)
    if !issuedBy.isEmpty { details.append(issuedBy) }
    return ListRow(
      title: person(issue.obj("recipient")),
      subtitle: "\(name) · " + details.filter { !$0.isEmpty }.joined(separator: " · "),
      amount: "\(format.quantity(line.num("quantity"))) \(line.str("unit"))",
      action: { router.push(.stockIssue(id: issue.rid)) })
  }
}

// MARK: Auditor pack

/// `AuditorPack`: what the year's pack holds and whether the year is closed.
struct AcAuditorPack: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var chosen: String?
  /// The pack's language (`ReportLanguageToggle`): English, Arabic or both,
  /// the page's (`ReportLanguageProvider`).
  @Binding var language: String
  @State private var busy = false

  /// `PRINTED`: the statements Print financial statements prints.
  private static let printed: [AcStatementId] = [
    .balanceSheet, .profitAndLoss, .changesInEquity, .cashFlow, .assetSchedule,
  ]

  private static let files: [(name: String, label: String)] = [
    ("statement-of-financial-position.csv", "Statement of financial position"),
    ("statement-of-profit-or-loss.csv", "Statement of profit or loss"),
    ("statement-of-changes-in-equity.csv", "Statement of changes in equity"),
    ("statement-of-cash-flows.csv", "Statement of cash flows"),
    ("trial-balance.csv", "Trial balance"),
    ("fixed-asset-schedule.csv", "Fixed asset schedule"),
    ("general-ledger.csv", "General ledger"),
    ("receivables-aging.csv", "Receivables aging"),
    ("payables-aging.csv", "Payables aging"),
    ("fixed-asset-register.csv", "Fixed asset register"),
    ("chart-of-accounts.csv", "Chart of accounts"),
  ]

  var body: some View {
    let one = model.one
    let books = one.acBooks
    let today = AcDate.today
    let years = AcFiscal.years(books.lines.first?.date, books.fiscalYearEnd, today)
    let year = pick(years, today: today)
    let label = AcFiscal.label(year.from, year.to)
    let closed = one.records(.yearEnds).contains { $0.str("status") == "closed" && $0.str("yearEnd") == year.to }
    let locked = (books.settings.lockDate ?? "") >= year.to
    Card {
      AcToolbar {
        Field(t("Financial year")) {
          Select(
            selection: Binding(get: { chosen ?? year.to }, set: { chosen = $0 }),
            options: years.map { SelectOption($0.to, AcFiscal.label($0.from, $0.to)) })
        }
        Segmented(
          selection: $language,
          options: [SegmentOption("en", "English"), SegmentOption("ar", "العربية"), SegmentOption("both", t("Both"))],
          small: true
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(t("Report language")))
      }
      VStack(alignment: .leading, spacing: 16) {
        HStack(alignment: .top, spacing: 12) {
          IconView(.folderDown, size: 20)
            .foregroundStyle(palette.primary(600))
            .frame(width: 40, height: 40)
            .background(palette.primary(50), in: Circle())
          VStack(alignment: .leading, spacing: 2) {
            Text(t("Auditor pack for {year}", ["year": label])).font(.web(16, .semibold)).foregroundStyle(palette.slate(900))
            Text(
              t(
                "The financial statements with last year’s figures, the trial balance, the general ledger, aging and the fixed asset register, as spreadsheet files in one ZIP."
              )
            )
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
          }
        }
        if closed, locked {
          AcNotice(t("This year is closed and locked, so the figures will not change."), icon: .lock, tone: .green)
        } else {
          AcNotice(
            t("This year is still open, so the figures can change."), link: t("Close the year"),
            onLink: { router.push(.yearEnd) })
        }
        VStack(spacing: 8) {
          ForEach(Self.files.indices, id: \.self) { index in
            fileRow(Self.files[index].label, Self.files[index].name)
          }
        }
        FlowLayout(spacing: 8, lineSpacing: 8) {
          WebButton(t("Download auditor pack"), icon: .folderDown, loading: busy) { download(year, label: label) }
          PrintPageButton(
            title: t("Print financial statements"), variant: .outline, size: .md, page: .report, path: "/print/report",
            name: "financial-statements-\(year.to.prefix(4))",
            extra: { [language] in
              .object(["models": .array(statements(year).map(\.webModel)), "language": .string(language)])
            })
        }
        HStack(spacing: 8) {
          IconView(.circleCheck, size: 14)
          Text(t("File names stay in English; the contents follow the report language."))
        }
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
      }
      .padding(20)
    }
  }

  /// The statements as printed: the year with last year's figures, accounts not shown.
  private func statements(_ year: AcRange) -> [AcReportModel] {
    let one = model.one
    return Self.printed.map { id in
      AcReportModels.build(
        id, books: one.acBooks, assets: one.records(.assets), runs: one.records(.depreciationRuns), range: year,
        asOf: year.to, compare: id != .assetSchedule, detail: false)
    }
  }

  /// `download`: the pack's files in one ZIP, shared from the iPhone.
  private func download(_ year: AcRange, label: String) {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    let one = model.one
    let files = AcAuditorPackFiles.build(one, year: year, language: language)
    let slug = FileNames.slug(one.company?.str("name") ?? "")
    let name = "auditor-pack-\(slug.isEmpty ? "company" : slug)-\(year.to.prefix(4)).zip"
    do {
      let url = try AppFiles.write(
        AcAuditorPackFiles.zip(files), name: FileNames.downloadName(name), type: "application/zip",
        key: "auditor-pack-\(year.to)-\(language)")
      Presenter.share(url, text: "") { _ in }
      model.confirm(t("Auditor pack for {year} downloaded", ["year": label]))
    } catch {
      model.toast = Toast(kind: .error, message: t("Could not make the auditor pack."))
    }
  }

  private func pick(_ years: [AcRange], today: String) -> AcRange {
    if let chosen, let found = years.first(where: { $0.to == chosen }) { return found }
    if let ended = years.first(where: { $0.to < today }) { return ended }
    return years.first ?? AcRange(from: today, to: today)
  }

  private func fileRow(_ label: String, _ name: String) -> some View {
    HStack(spacing: 12) {
      IconView(.fileSpreadsheet, size: 16).foregroundStyle(palette[.emerald(600)])
      VStack(alignment: .leading, spacing: 1) {
        Text(t(label)).font(.web(14, .medium)).foregroundStyle(palette.slate(800))
        Text(verbatim: name).font(.web(12)).foregroundStyle(palette.slate(500)).environment(\.layoutDirection, .leftToRight)
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .border(palette.slate(200), in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
  }
}
