import MahamKit
import SwiftUI

// `/reports` and `/reports/:report` (src/apps/books/pages/reports/index.tsx,
// financial.tsx and the report document of features/reports): each report
// chosen from the reports by group, with the web's period choices, read only.

/// The reports the web lists, by group (`GROUPS`).
enum AcReportList {
  static let groups: [(title: String, items: [(id: String, label: String)])] = [
    (
      "Financial statements",
      [
        ("balance-sheet", "Balance sheet"), ("profit-and-loss", "Profit and loss"),
        ("changes-in-equity", "Changes in equity"), ("cash-flow", "Cash flow"),
      ]
    ),
    (
      "Accounting",
      [
        ("trial-balance", "Trial balance"), ("general-ledger", "General ledger"),
        ("asset-schedule", "Fixed asset schedule"), ("auditor-pack", "Auditor pack"),
      ]
    ),
    (
      "Sales",
      [
        ("aging", "Receivables aging"), ("tax", "Tax summary"), ("sales", "Sales by client"),
        ("payments", "Payments received"),
      ]
    ),
    (
      "Credit control",
      [("statements", "Statements of account"), ("exposure", "Customer exposure"), ("retentions", "Retentions")]
    ),
    ("Purchases", [("payables", "Payables aging"), ("purchases", "Purchases by vendor"), ("payments-made", "Payments made")]),
    (
      "Inventory",
      [
        ("stock-on-hand", "Stock on hand"), ("stock-valuation", "Stock valuation"),
        ("stock-movements", "Stock movements"), ("low-stock", "Low stock"), ("issued-items", "Issued items"),
      ]
    ),
  ]

  static var ids: [String] { groups.flatMap { $0.items.map { $0.id } } }

  /// `SALES`: aging, totals per contact and payments, for sales and purchases, and the tax summary.
  static let sales = ["aging", "tax", "sales", "payments", "payables", "purchases", "payments-made"]

  static func label(_ id: String) -> String {
    for group in groups {
      if let item = group.items.first(where: { $0.id == id }) { return item.label }
    }
    return id
  }

  /// A report's address: its id and the query after it ("general-ledger?account=…").
  static func parse(_ name: String) -> (id: String, params: [String: String]) {
    let pieces = name.split(separator: "?", maxSplits: 1).map(String.init)
    var params: [String: String] = [:]
    if pieces.count > 1 {
      for pair in pieces[1].split(separator: "&") {
        let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
        if parts.count == 2 { params[parts[0]] = parts[1].removingPercentEncoding ?? parts[1] }
      }
    }
    return (pieces.first ?? name, params)
  }
}

/// `/reports` (`report = 'profit-and-loss'`): Profit and loss straight away,
/// with the report select above it, as the web opens it.
struct AcReportsPage: View {
  var body: some View {
    AcReportPage(name: "profit-and-loss")
  }
}

/// The reports' header: title, description and the year-end close.
struct AcReportsHeader: View {
  @Environment(ShellRouter.self) private var router

  var body: some View {
    PageHeader(t("Reports"), description: t("Financial statements, sales, purchases and stock, from your own books.")) {
      WebButton(t("Year-end close"), icon: .calendarCheck, variant: .outline) { router.push(.yearEnd) }
    }
    .padding(.bottom, -16)
  }
}

/// `/reports` and `/reports/:report`: the report chosen from a select, as on
/// a phone. A link's filters (`?account=`, `?item=`) apply to the report it
/// opened; another report chosen opens without them, as the web navigates
/// to `/reports/<id>` with no query. While the page is open the report
/// language holds from report to report (`ReportLanguageProvider`), and the
/// sales and purchases reports share their dates and currency (one
/// `SalesReports` for all of them).
struct AcReportPage: View {
  @State private var current: String
  @State private var params: [String: String]
  /// The language the reports are read, printed and exported in: English, Arabic or both.
  @State private var language = LanguageStore.shared.isArabic ? "ar" : "en"
  @Environment(AppModel.self) private var model

  init(name: String) {
    let parsed = AcReportList.parse(name)
    _current = State(initialValue: AcReportList.ids.contains(parsed.id) ? parsed.id : "profit-and-loss")
    _params = State(initialValue: parsed.params)
  }

  var body: some View {
    WebPage(spacing: 16, refresh: { [model] in await model.one.sync() }) {
      AcReportsHeader()
      AcReportPicker(selection: choice)
      // While the records are still coming (or their download failed): the progress or Try
      // again, not statements of zeros.
      if suLoading(model, empty: true) {
        SuLoadingCard()
      } else {
        AcReportContent(id: current, params: params, language: $language)
          // The sales and purchases reports are one: their dates and currency carry over.
          .id(AcReportList.sales.contains(current) ? "sales" : current)
      }
    }
  }

  /// Another report: opened without the filters of the link this page was opened with.
  private var choice: Binding<String> {
    Binding(
      get: { current },
      set: { picked in
        guard picked != current else { return }
        params = [:]
        current = picked
      })
  }
}

/// The report select (`<Select>` with an `<optgroup>` per group): the
/// reports under their group's heading, the chosen one checked.
struct AcReportPicker: View {
  @Binding var selection: String
  @Environment(\.palette) private var palette

  var body: some View {
    Menu {
      ForEach(AcReportList.groups.indices, id: \.self) { index in
        let group = AcReportList.groups[index]
        Section(t(group.title)) {
          ForEach(group.items.indices, id: \.self) { item in
            option(group.items[item].id, label: t(group.items[item].label))
          }
        }
      }
    } label: {
      HStack(spacing: 8) {
        Text(t(AcReportList.label(selection)))
          .foregroundStyle(palette.slate(900))
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        IconView(.chevronDown, size: 16).foregroundStyle(palette.slate(400))
      }
      .padding(.horizontal, 12)
      .modifier(InputChrome(focused: false))
      .contentShape(Rectangle())
    }
    .menuIndicator(.hidden)
    .menuStyle(.button)
    .buttonStyle(.plain)
    .accessibilityLabel(Text(t("Report")))
  }

  /// One report: checked when it is the one shown; a new choice plays the selection haptic.
  private func option(_ id: String, label: String) -> some View {
    Toggle(
      label,
      isOn: Binding(
        get: { selection == id },
        set: { on in
          guard on, selection != id else { return }
          Haptics.play(.selection)
          selection = id
        }))
  }
}

/// The report itself.
struct AcReportContent: View {
  let id: String
  let params: [String: String]
  /// The page's report language (`ReportLanguageProvider`).
  @Binding var language: String

  var body: some View {
    if let statement = AcStatementId(rawValue: id) {
      AcPayrollNote()
      AcStatementReport(id: statement, language: $language)
    } else if id == "general-ledger" {
      AcPayrollNote()
      AcGeneralLedgerReport(params: params, language: $language)
    } else if id == "auditor-pack" {
      AcPayrollNote()
      AcAuditorPack(language: $language)
    } else if AcReportList.sales.contains(id) {
      AcSalesReport(report: id)
    } else if ["statements", "exposure", "retentions"].contains(id) {
      AcReceivablesReport(report: id)
    } else {
      AcInventoryReport(report: id, params: params)
    }
  }
}

// MARK: Statements

/// The IFRS statements, the trial balance and the fixed asset schedule
/// (`StatementReport`): the period, the comparative and the accounts.
struct AcStatementReport: View {
  let id: AcStatementId
  @Environment(AppModel.self) private var model
  @State private var preset = "this-year"
  @State private var custom = AcDate.presetRange("this-quarter", AcDate.today)
  @State private var asOfPreset = "today"
  @State private var asOfCustom = AcDate.today
  @State private var compare = true
  @State private var detail = false
  /// The language the report prints in (`ReportLanguageToggle`): English, Arabic or
  /// both, the page's (`ReportLanguageProvider`).
  @Binding var language: String

  var body: some View {
    let one = model.one
    let books = one.acBooks
    let range = AcFiscal.periodRange(preset, books.fiscalYearEnd, custom: custom, today: AcDate.today)
    let asOf = AcFiscal.asOfDate(asOfPreset, books.fiscalYearEnd, custom: asOfCustom, today: AcDate.today)
    // Kept per report, period and options while the records stay as they are (a toggle, the
    // language or a sync's tick draws the page again).
    let comparing = compare && id.comparable
    let detailed = detail || !id.detailed
    // The model holds English labels, translated as they are drawn: the language isn't part of it.
    let report = one.memo(
      "ac.report|\(String(describing: id))|\(String(describing: range))|\(String(describing: asOf))|\(comparing)|\(detailed)"
    ) {
      AcReportModels.build(
        id, books: books, assets: one.records(.assets), runs: one.records(.depreciationRuns), range: range,
        asOf: asOf, compare: comparing, detail: detailed)
    }
    Card {
      AcToolbar {
        if id.asOf {
          AcAsOfPicker(preset: $asOfPreset, custom: $asOfCustom)
        } else {
          AcRangePicker(preset: $preset, custom: $custom, options: AcPeriods.statement)
        }
        if id.comparable { Switch(t("Compare with last year"), isOn: $compare) }
        if id.detailed { Switch(t("Show accounts"), isOn: $detail) }
        statusBadge(report)
        AcReportLanguagePicker(language: $language)
        WebButton(t("Export CSV"), icon: .download, variant: .outline, size: .sm) {
          CsvExport.share(csv(report, stamp: id.asOf ? asOf : "\(range.from)_\(range.to)"))
        }
        // `print(<ReportDocument model={model} mode="print" />)`, in the report's language.
        PrintPageButton(
          title: t("Print"), page: .report, path: "/print/report",
          name: "\(report.file)-\(id.asOf ? asOf : "\(range.from)_\(range.to)")",
          extra: { [language] in
            .object(["model": report.webModel, "language": .string(language)])
          })
      }
      AcProblemsNotice(problems: books.problems)
      AcReportDocumentView(report: report, linkRange: linkRange(range, asOf, books), language: language)
      if id == .assetSchedule, report.rows.count <= 1 {
        AcAssetScheduleEmpty()
      }
      Color.clear.frame(height: 16)
    }
  }

  /// `modelToCsv`: the report's rows in the report's language (English and
  /// Arabic side by side in both), amounts as plain numbers in dinars.
  private func csv(_ report: AcReportModel, stamp: String) -> CsvExport {
    let (primary, secondary) = AcReportLang.pair(language, company: model.one.company)
    let (headers, rows) = AcReportCsv.table(
      report, primary: primary, secondary: secondary, precision: Money.precision(primary.format.currency))
    return CsvExport(name: "\(report.file)-\(stamp)", headers: headers, rows: rows)
  }

  private func linkRange(_ range: AcRange, _ asOf: String, _ books: AcBooks) -> AcRange {
    guard id.asOf else { return range }
    return AcRange(
      from: id == .trialBalance ? AcFiscal.start(asOf, books.fiscalYearEnd) : "0000-01-01", to: asOf)
  }

  @ViewBuilder
  private func statusBadge(_ report: AcReportModel) -> some View {
    let format = model.one.format
    switch id {
    case .balanceSheet:
      let difference = report.value("total-assets") - report.value("total-equity-and-liabilities")
      if difference == 0 {
        Badge(t("Balanced"), tone: .green)
      } else {
        Badge(t("Out of balance by {amount}", ["amount": format.acFigure(difference, ledger: true)]), tone: .red)
      }
    case .cashFlow:
      let difference =
        report.value("operating-total") + report.value("investing-total") + report.value("financing-total")
        - report.value("net-change")
      if difference == 0 {
        Badge(t("Agrees with cash and bank"), tone: .green)
      } else {
        Badge(t("Does not agree with cash and bank"), tone: .red)
      }
    case .trialBalance:
      let totals = report.rows.last?.values ?? []
      if totals.count == 2, totals[0] == totals[1] { Badge(t("Balanced"), tone: .green) }
    default:
      EmptyView()
    }
  }
}

/// "No fixed assets in this period." with the link to the register.
struct AcAssetScheduleEmpty: View {
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(spacing: 6) {
      Text(t("No fixed assets in this period.")).font(.web(14)).foregroundStyle(palette.slate(500))
      Button {
        Haptics.play(.tap)
        router.push(.assets)
      } label: {
        Text(t("Open the fixed asset register")).font(.web(14, .medium)).foregroundStyle(palette.primary(700))
      }
      .buttonStyle(.plain)
    }
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 20)
    .padding(.vertical, 24)
  }
}

/// "Some transactions need attention", with the first eight problems.
struct AcProblemsNotice: View {
  let problems: [AcProblem]
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    if !problems.isEmpty {
      let shape = RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          IconView(.triangleAlert, size: 16)
          Text(t("Some transactions need attention")).font(.web(14, .medium))
        }
        ForEach(problems.prefix(8).indices, id: \.self) { index in
          problemRow(problems[index])
        }
      }
      .foregroundStyle(palette[.amber(900)])
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(12)
      .background(palette[.amber(50)], in: shape)
      .border(palette[.amber(200)], in: shape)
      .padding(.horizontal, 20)
      .padding(.top, 16)
    }
  }

  private func problemRow(_ problem: AcProblem) -> some View {
    Button {
      Haptics.play(.tap)
      AcLinks.open(problem.source, problem.sourceId, one: model.one, router: router)
    } label: {
      Text(verbatim: problem.number + ": " + problem.text)
        .font(.web(14))
        .multilineTextAlignment(.leading)
    }
    .buttonStyle(.plain)
  }
}

// MARK: The report document

/// A report laid out as a financial statement (`ReportDocument`): the
/// company, title and period, then the rows; account rows open the ledger.
struct AcReportDocumentView: View {
  let report: AcReportModel
  let linkRange: AcRange?
  /// "en", "ar" or "both" (`ReportLanguageToggle`); nil: the interface language.
  var language: String? = nil
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  private var wide: Bool { report.columns.count > 3 }
  private var valueWidth: CGFloat { wide ? 100 : report.columns.count == 1 ? 120 : 104 }

  var body: some View {
    let format = model.one.format
    let texts: (primary: AcReportLang, secondary: AcReportLang?) =
      language.map { AcReportLang.pair($0, company: model.one.company) } ?? (AcReportLang(interface: format), nil)
    VStack(alignment: .leading, spacing: 0) {
      header(texts.primary, texts.secondary)
      if wide {
        ScrollView(.horizontal, showsIndicators: true) {
          table(texts.primary, texts.secondary).frame(
            width: 200 + CGFloat(report.columns.count) * (valueWidth + 8) + 32)
        }
      } else {
        table(texts.primary, texts.secondary)
      }
    }
    // In the bilingual layout English is first; Arabic alone reads right to left.
    .environment(\.layoutDirection, texts.secondary == nil && texts.primary.isArabic ? .rightToLeft : .leftToRight)
  }

  private func header(_ primary: AcReportLang, _ secondary: AcReportLang?) -> some View {
    let company = model.one.company
    let texts = [primary] + (secondary.map { [$0] } ?? [])
    let companyName = { (lang: AcReportLang) in
      company.map { lang.isArabic ? ($0.text("nameAr") ?? $0.str("name")) : $0.str("name") } ?? ""
    }
    return VStack(spacing: 2) {
      ForEach(texts.indices, id: \.self) { index in
        let lang = texts[index]
        VStack(spacing: 2) {
          if company != nil, index == 0 || companyName(lang) != companyName(primary) {
            Text(companyName(lang)).font(.web(14)).foregroundStyle(palette.slate(500))
          }
          Text(lang.t(report.title)).font(.web(20, .semibold)).foregroundStyle(palette.slate(900))
          Text(AcReportText.subtitle(report.subtitle, format: lang.format, in: lang))
            .font(.web(14))
            .foregroundStyle(palette.slate(600))
        }
        .environment(\.layoutDirection, lang.isArabic ? .rightToLeft : .leftToRight)
      }
      Text(
        texts.map { $0.t("Amounts in {currency}", ["currency": AcReportText.currencyName(primary.format.currency, in: $0)]) }
          .joined(separator: " · ")
      )
      .font(.web(12))
      .foregroundStyle(palette.slate(500))
      .padding(.top, 4)
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 20)
    .padding(.top, 24)
    .padding(.bottom, 16)
  }

  private func table(_ primary: AcReportLang, _ secondary: AcReportLang?) -> some View {
    VStack(spacing: 0) {
      HStack(alignment: .bottom, spacing: 8) {
        Spacer(minLength: 0)
        ForEach(report.columns.indices, id: \.self) { index in
          let column = report.columns[index]
          VStack(alignment: .trailing, spacing: 0) {
            Text(AcReportText.heading(column, format: primary.format, in: primary))
            if let secondary, case .label = column {
              Text(AcReportText.heading(column, format: secondary.format, in: secondary))
                .environment(\.layoutDirection, .rightToLeft)
            }
          }
          .multilineTextAlignment(.trailing)
          .frame(width: valueWidth, alignment: .trailing)
        }
      }
      .font(.web(12, .medium))
      .foregroundStyle(palette.slate(500))
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .overlay(alignment: .top) { Rectangle().fill(palette.slate(200)).frame(height: 1) }
      .overlay(alignment: .bottom) { Rectangle().fill(palette.slate(200)).frame(height: 1) }
      ForEach(report.rows) { row in
        AcReportRowView(
          row: row, report: report, format: primary.format, valueWidth: valueWidth, action: action(row),
          primary: primary, secondary: secondary)
      }
    }
  }

  private func action(_ row: AcReportRow) -> (() -> Void)? {
    guard let accountId = row.accountId else { return nil }
    let range = linkRange
    return { router.push(AcLinks.ledger(accountId, range)) }
  }
}

/// One row of a report, styled by its kind.
struct AcReportRowView: View {
  let row: AcReportRow
  let report: AcReportModel
  let format: CompanyFormat
  let valueWidth: CGFloat
  let action: (() -> Void)?
  var primary: AcReportLang? = nil
  /// The Arabic of the bilingual layout, under the English.
  var secondary: AcReportLang? = nil
  @Environment(\.palette) private var palette

  var body: some View {
    Group {
      if let action {
        Button {
          Haptics.play(.tap)
          action()
        } label: {
          content.contentShape(Rectangle())
        }
        .buttonStyle(PressedFill(radius: 0, color: .slate(100)))
      } else {
        content
      }
    }
  }

  private var content: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      label
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, row.kind == .detail ? 16 : 0)
      ForEach(report.columns.indices, id: \.self) { index in
        Text(format.acFigure(index < row.values.count ? row.values[index] : nil, ledger: report.isLedger))
          .font(.web(row.kind == .detail ? 13 : 14, weight, tabular: true))
          .lineLimit(1)
          .minimumScaleFactor(0.6)
          .frame(width: valueWidth, alignment: .trailing)
          .environment(\.layoutDirection, .leftToRight)
      }
    }
    .foregroundStyle(textColor)
    .padding(.horizontal, 16)
    .padding(.top, topPadding)
    .padding(.bottom, bottomPadding)
    .background(row.kind == .grand ? palette.slate(50) : Color.clear)
    .overlay(alignment: .top) {
      if let border { Rectangle().fill(palette.slate(border)).frame(height: row.kind == .grand ? 2 : 1) }
    }
    .overlay(alignment: .bottom) {
      if row.kind == .grand { Rectangle().fill(palette.slate(300)).frame(height: 2) }
    }
  }

  @ViewBuilder
  private var label: some View {
    VStack(alignment: .leading, spacing: 2) {
      labelLine(primary)
      if let secondary {
        labelLine(secondary, code: false)
          .frame(maxWidth: .infinity, alignment: .leading)
          .environment(\.layoutDirection, .rightToLeft)
      }
    }
  }

  @ViewBuilder
  private func labelLine(_ lang: AcReportLang?, code showsCode: Bool = true) -> some View {
    if row.kind == .heading {
      Text(AcReportText.label(row, format: format, in: lang).uppercased())
        .font(.web(12, .semibold))
        .tracking(0.3)
    } else {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        if showsCode, let code = row.record?.code, !code.isEmpty {
          Text(code).font(.web(row.kind == .detail ? 13 : 14, tabular: true)).foregroundStyle(palette.slate(500))
        }
        Text(AcReportText.label(row, format: format, in: lang))
          .font(.web(row.kind == .detail ? 13 : 14, weight))
          .multilineTextAlignment(.leading)
      }
    }
  }

  private var weight: FontWeight {
    switch row.kind {
    case .section, .total, .grand: .semibold
    case .subtotal: .medium
    default: .regular
    }
  }

  private var textColor: Color {
    switch row.kind {
    case .heading: palette.slate(500)
    case .detail: palette.slate(600)
    case .caption: palette.slate(800)
    default: palette.slate(900)
    }
  }

  private var border: Int? {
    switch row.kind {
    case .subtotal: 200
    case .total, .grand: 300
    default: nil
    }
  }

  private var topPadding: CGFloat {
    switch row.kind {
    case .heading: 24
    case .section: 16
    case .detail: 4
    case .caption: 6
    case .grand: 10
    default: 8
    }
  }

  private var bottomPadding: CGFloat {
    switch row.kind {
    case .heading, .section, .detail: 4
    case .caption: 6
    case .grand: 10
    default: 8
    }
  }
}

/// `ReportLanguageToggle`: the language a report is read, printed and
/// exported in, English, Arabic or both ("en", "ar", "both").
struct AcReportLanguagePicker: View {
  @Binding var language: String

  var body: some View {
    Segmented(
      selection: $language,
      options: [SegmentOption("en", "English"), SegmentOption("ar", "العربية"), SegmentOption("both", t("Both"))],
      small: true
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(t("Report language")))
  }
}

/// The words and formats of one report language (`ReportText`): reports are
/// read, printed and exported in English, Arabic or both, whatever language
/// the rest of the app is in.
struct AcReportLang {
  let language: Language
  let format: CompanyFormat
  private let translator: I18n.Translator

  @MainActor
  init(_ language: Language, company: JSONValue?) {
    self.language = language
    format = CompanyFormat(company: company, language: language)
    translator = Localization.translator(for: language)
  }

  /// The interface language's, with the formats given.
  @MainActor
  init(interface format: CompanyFormat) {
    language = LanguageStore.shared.isArabic ? .ar : .en
    self.format = format
    translator = Localization.translator
  }

  /// `useReportText`: the primary words (English in the bilingual layout) and the Arabic beside them.
  @MainActor
  static func pair(_ choice: String, company: JSONValue?) -> (primary: AcReportLang, secondary: AcReportLang?) {
    (AcReportLang(choice == "ar" ? .ar : .en, company: company), choice == "both" ? AcReportLang(.ar, company: company) : nil)
  }

  var isArabic: Bool { language == .ar }

  func t(_ key: String, _ vars: [String: String] = [:]) -> String { translator.t(key, vars) }

  /// `isolate(date)`: a date kept in one piece inside Arabic text.
  func date(_ value: String) -> String {
    let text = format.date(value)
    return isArabic && !text.isEmpty ? "\u{2068}\(text)\u{2069}" : text
  }
}

/// A report's words in a report language (`rowLabel`, `columnHeading`, `subtitleText`).
@MainActor
enum AcReportText {
  static func label(_ row: AcReportRow, format: CompanyFormat, in lang: AcReportLang? = nil) -> String {
    let lang = lang ?? AcReportLang(interface: format)
    if let record = row.record, row.label == nil { return name(record, in: lang) }
    guard let label = row.label else { return "" }
    var vars = row.vars
    for (key, value) in vars where ISODates.isISODate(value) { vars[key] = lang.date(value) }
    if let record = row.record, vars["name"] != nil { vars["name"] = name(record, in: lang) }
    return lang.t(label, vars)
  }

  static func name(_ record: AcRecordName, in lang: AcReportLang? = nil) -> String {
    let arabic = lang.map(\.isArabic) ?? LanguageStore.shared.isArabic
    if arabic, let nameAr = arabicName(record.nameAr) { return nameAr }
    return record.name
  }

  /// `localName`'s Arabic: `nameAr.trim()`, nil when there is none.
  static func arabicName(_ nameAr: String?) -> String? {
    let trimmed = (nameAr ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  static func heading(_ column: AcReportColumn, format: CompanyFormat, in lang: AcReportLang? = nil) -> String {
    let lang = lang ?? AcReportLang(interface: format)
    switch column {
    case .date(let date): return lang.date(date)
    case .period(let range, let year):
      return year ? AcFiscal.label(range.from, range.to) : "\(lang.date(range.from)) – \(lang.date(range.to))"
    case .label(let label): return lang.t(label)
    }
  }

  static func subtitle(_ subtitle: AcReportSubtitle, format: CompanyFormat, in lang: AcReportLang? = nil) -> String {
    let lang = lang ?? AcReportLang(interface: format)
    switch subtitle {
    case .asOf(let date): return lang.t("As at {date}", ["date": lang.date(date)])
    case .period(let range, let year):
      return year
        ? lang.t("For the year ended {date}", ["date": lang.date(range.to)])
        : lang.t(
          "For the period from {from} to {to}", ["from": lang.date(range.from), "to": lang.date(range.to)])
    }
  }

  /// "Kuwaiti Dinar" in the report language (`Intl.DisplayNames`).
  static func currencyName(_ code: String, in lang: AcReportLang? = nil) -> String {
    let arabic = lang.map(\.isArabic) ?? LanguageStore.shared.isArabic
    let locale = Locale(identifier: arabic ? "ar" : "en")
    return locale.localizedString(forCurrencyCode: code) ?? code
  }
}

// MARK: General ledger

/// `GeneralLedgerReport`: every account's movements over a period, or one
/// account's, read and exported in the report's language (English, Arabic
/// or both, `ReportLanguageToggle`): its words, dates, descriptions and
/// account names ("Cash · النقد" in both).
struct AcGeneralLedgerReport: View {
  typealias Texts = (primary: AcReportLang, secondary: AcReportLang?)

  @State private var accountId: String?
  @State private var preset: String
  @State private var custom: AcRange
  @State private var limit = 200
  /// The language the report is read and exported in: English, Arabic or
  /// both, the page's (`ReportLanguageProvider`).
  @Binding private var language: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  init(params: [String: String], language: Binding<String>) {
    _language = language
    _accountId = State(initialValue: params["account"])
    if let from = params["from"], let to = params["to"] {
      _preset = State(initialValue: "custom")
      _custom = State(initialValue: AcRange(from: from, to: to))
    } else {
      _preset = State(initialValue: "this-year")
      _custom = State(initialValue: AcDate.presetRange("this-quarter", AcDate.today))
    }
  }

  var body: some View {
    let one = model.one
    let books = one.acBooks
    let texts: Texts = AcReportLang.pair(language, company: one.company)
    let primary = texts.primary
    let range = AcFiscal.periodRange(preset, books.fiscalYearEnd, custom: custom, today: AcDate.today)
    let shown = range.from == "0000-01-01" ? AcRange(from: firstLineDate(books), to: range.to) : range
    // Kept per period and account while the records stay as they are: "Show more" and the
    // language only draw more of it.
    let account = accountId?.isEmpty == false ? accountId : nil
    let activity = one.memo("ac.generalLedger|\(shown.from)|\(shown.to)|\(account ?? "")") {
      AcStatements.generalLedger(books.lines, books.accounts, shown, books.fiscalYearEnd, accountId: account)
    }
    // In the bilingual layout English is first; Arabic alone reads right to left.
    let direction: LayoutDirection = texts.secondary == nil && primary.isArabic ? .rightToLeft : .leftToRight
    Card {
      AcToolbar {
        Combobox(
          selection: $accountId, options: accountOptions(books, primary), placeholder: t("All accounts"),
          searchPlaceholder: t("Search accounts…"))
        AcRangePicker(preset: $preset, custom: $custom, options: AcPeriods.statement)
        AcReportLanguagePicker(language: $language)
        // Always there, as the web's `ExportButton`: with no movements, the headings alone.
        WebButton(t("Export CSV"), icon: .download, variant: .outline, size: .sm) {
          CsvExport.share(ledgerCsv(activity, shown: shown, texts: texts))
        }
      }
      AcProblemsNotice(problems: books.problems)
      VStack(spacing: 2) {
        Text(primary.t("General ledger")).font(.web(20, .semibold)).foregroundStyle(palette.slate(900))
        Text(
          primary.t(
            "For the period from {from} to {to}", ["from": primary.date(shown.from), "to": primary.date(shown.to)])
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 20)
      .padding(.top, 24)
      .padding(.bottom, 12)
      .environment(\.layoutDirection, direction)
      if activity.isEmpty {
        AcCardText(t("No transactions in this period."), centered: true)
      } else {
        let blocks = visible(activity)
        let left = remaining(activity, blocks)
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(blocks.indices, id: \.self) { index in
            accountBlock(blocks[index], texts: texts)
          }
        }
        .environment(\.layoutDirection, direction)
        if left > 0 {
          ListShowMore(remaining: left) { limit += 200 }
        }
      }
      Color.clear.frame(height: 8)
    }
  }

  /// `accountName`: in the report's language, both names in the bilingual one.
  private func accountName(_ account: AcAccount, _ texts: Texts) -> String {
    let record = AcRecordName(code: account.code, name: account.name, nameAr: account.nameAr)
    let first = AcReportText.name(record, in: texts.primary)
    guard let secondary = texts.secondary else { return first }
    return "\(first) · \(AcReportText.name(record, in: secondary))"
  }

  /// `lineDescription(line, primary.t)`: generated wording in the report's language.
  private func lineText(_ line: AcLine, _ primary: AcReportLang) -> String {
    line.label?.translated(in: primary) ?? line.description
  }

  /// The general ledger's `exportCsv`: each account's opening balance, then
  /// its lines, in the report's language.
  private func ledgerCsv(_ activity: [AcAccountActivity], shown: AcRange, texts: Texts) -> CsvExport {
    let primary = texts.primary
    let scale = pow(10, Double(Money.precision(primary.format.currency)))
    let major = { (minor: Int) -> CsvValue in .number(Double(minor) / scale) }
    let headers = [
      primary.t("Account"), primary.t("Date"), primary.t("Number"), primary.t("Description"), primary.t("Debit"),
      primary.t("Credit"), primary.t("Balance"),
    ]
    var rows: [[CsvValue]] = []
    for item in activity {
      rows.append([
        .text("\(item.account.code) \(accountName(item.account, texts))"), .text(shown.from), .empty,
        .text(primary.t("Opening balance")), .empty, .empty, major(item.opening),
      ])
      for entry in item.lines {
        let line = entry.line
        rows.append([
          .empty, .text(line.date), .text(line.number), .text(lineText(line, primary)),
          line.amount > 0 ? major(line.amount) : .empty, line.amount < 0 ? major(-line.amount) : .empty,
          major(entry.balance),
        ])
      }
    }
    return CsvExport(name: "general-ledger-\(shown.from)_\(shown.to)", headers: headers, rows: rows)
  }

  /// The accounts to choose from, named in the report's language (`primary.name`).
  private func accountOptions(_ books: AcBooks, _ primary: AcReportLang) -> [ComboOption] {
    var options = [ComboOption(value: "", label: t("All accounts"))]
    for account in AcSort.sortedByCode(books.accounts) {
      let record = AcRecordName(code: account.code, name: account.name, nameAr: account.nameAr)
      options.append(
        ComboOption(
          value: account.id, label: "\(account.code) \(AcReportText.name(record, in: primary))",
          keywords: "\(account.name) \(account.nameAr ?? "")"))
    }
    return options
  }

  /// "From the beginning": the start of the month of the first line.
  private func firstLineDate(_ books: AcBooks) -> String {
    guard let first = books.lines.first?.date else { return AcDate.today }
    return String(first.prefix(8)) + "01"
  }

  /// The accounts shown, cut to `limit` lines in all.
  private func visible(_ activity: [AcAccountActivity]) -> [(activity: AcAccountActivity, count: Int)] {
    var left = limit
    var out: [(activity: AcAccountActivity, count: Int)] = []
    for item in activity {
      if left <= 0 { break }
      let count = min(left, item.lines.count)
      out.append((item, count))
      left -= max(count, 1)
    }
    return out
  }

  private func remaining(
    _ activity: [AcAccountActivity], _ blocks: [(activity: AcAccountActivity, count: Int)]
  ) -> Int {
    // An account with only an opening balance counts as one line.
    let total = activity.reduce(0) { $0 + max($1.lines.count, 1) }
    let shown = blocks.reduce(0) { $0 + max($1.count, 1) }
    return max(0, total - shown)
  }

  @ViewBuilder
  private func accountBlock(_ item: (activity: AcAccountActivity, count: Int), texts: Texts) -> some View {
    let activity = item.activity
    let primary = texts.primary
    let format = primary.format
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(activity.account.code).font(.web(14, tabular: true)).foregroundStyle(palette.slate(500))
      Text(accountName(activity.account, texts)).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
        .frame(maxWidth: .infinity, alignment: .leading)
      Text(format.acMoney(activity.opening))
        .font(.web(14, tabular: true))
        .foregroundStyle(palette.slate(500))
        .environment(\.layoutDirection, .leftToRight)
    }
    .padding(.horizontal, 16)
    .padding(.top, 12)
    .padding(.bottom, 6)
    .background(palette.slate(50).opacity(0.4))
    .overlay(alignment: .top) { Rectangle().fill(palette.slate(200)).frame(height: 1) }
    ForEach(0..<item.count, id: \.self) { index in
      lineRow(activity.lines[index].line, balance: activity.lines[index].balance, primary: primary)
    }
    // Every account shown in full ends with its closing balance, as on the
    // web; only the one the page of lines cuts waits for "Show more", just
    // below it, so the closing never comes before lines not yet shown.
    if item.count == activity.lines.count {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(primary.t("Closing balance")).font(.web(14, .medium))
          .frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: .trailing, spacing: 2) {
          Text(format.acMoney(activity.closing)).font(.web(14, .semibold, tabular: true))
          let debit = "\(primary.t("Debit")) \(format.acMoney(activity.debit))"
          Text("\(debit) · \(primary.t("Credit")) \(format.acMoney(activity.credit))")
            .font(.web(12, tabular: true))
            .foregroundStyle(palette.slate(500))
        }
        .environment(\.layoutDirection, .leftToRight)
      }
      .foregroundStyle(palette.slate(900))
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
    }
  }

  private func lineRow(_ line: AcLine, balance: Int, primary: AcReportLang) -> some View {
    let format = primary.format
    return AcTapRow(action: { AcLinks.open(line.source, line.sourceId, one: model.one, router: router) }) {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(line.number).font(.web(14, .medium)).foregroundStyle(palette.primary(700))
            Text(primary.date(line.date)).font(.web(12)).foregroundStyle(palette.slate(500))
          }
          Text(lineText(line, primary)).font(.web(13)).foregroundStyle(palette.slate(700)).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: .trailing, spacing: 2) {
          Text(format.acMoney(abs(line.amount)))
            .font(.web(14, tabular: true))
            .foregroundStyle(palette.slate(900))
          Text("\(line.amount > 0 ? primary.t("Debit") : primary.t("Credit")) · \(format.acMoney(balance))")
            .font(.web(12, tabular: true))
            .foregroundStyle(palette.slate(500))
        }
        .environment(\.layoutDirection, .leftToRight)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
    }
  }
}
