import MahamKit
import SwiftUI
import UniformTypeIdentifiers

// Settings → Import data (src/pages/settings/import.tsx): customers and
// vendors, products and services (with their stock), opening balances, open
// invoices and bills, and employees, from a CSV or Excel file read on this
// iPhone and never uploaded. The columns are matched as the web matches
// them, every row is checked before anything is saved, and the import is
// all or nothing — MahamKit's `ImportWrites`, the port of the web's own.

/// What to import when the page opens (the web's `?kind=`), set by the page that links here.
@MainActor
enum SwImportRequest {
  static var kind: ImportKind?
}

struct SwImportPage: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var kind: ImportKind = SwImportRequest.kind ?? .contacts
  @State private var contactType: ImportOptions.ContactType = .customer
  @State private var documentType: ImportOptions.DocumentType = .invoice
  @State private var asOf = ImportOptions.defaultAsOf(today: ISODates.today())
  @State private var dateFormat: ImportFile.DateFormat = .dayFirst
  @State private var file: (name: String, rows: [[String]])?
  @State private var mapping: ColumnMapping?
  @State private var allColumns = false
  @State private var updateExisting = false
  @State private var warehouseId = ""
  @State private var filter = "all"
  @State private var context: ImportContext?
  @State private var plan: ImportPlan?
  @State private var result: ImportResult?
  @State private var importing = false
  @State private var busy = false
  @State private var confirming: SwImportConfirm?
  /// Each file read, so the same file chosen again (corrected) is planned again.
  @State private var fileRevision = 0

  private struct Inputs: Hashable {
    let kind: ImportKind
    let contactType: String
    let documentType: String
    let asOf: String
    let dateFormat: String
    let fileName: String
    let rows: Int
    let mapping: ColumnMapping?
    let updateExisting: Bool
    let warehouseId: String
    let revision: Int
    let fileRevision: Int
    /// Not planned again while this page imports (each batch changes the copy); once when it ends.
    let busy: Bool
  }

  /// Employees saved so far, while an employees file is imported (`EmployeeImportProgress`), from
  /// this page or one left meanwhile.
  private var progress: EmployeeImportProgress? { model.employeeImport }

  private static let kinds: [(kind: ImportKind, title: String, text: String, icon: Icon)] = [
    (.contacts, "Customers and vendors", "Names in English and Arabic, contact details, addresses and what they owe.", .users),
    (.products, "Products and services", "Names in English and Arabic, codes, units, prices and opening stock.", .boxes),
    (.opening, "Opening balances", "Account balances on the day you start, from your trial balance.", .scale),
    (.documents, "Open invoices and bills", "Invoices your customers have not paid yet, and bills you have not paid.", .fileText),
    (.employees, "Employees", "Your staff from Zoho People or a spreadsheet, with Civil IDs and papers.", .idCard),
  ]

  private var role: SuRole { SuRole(model) }
  /// Opening stock posts to the books: only owners, admins and accountants bring quantities.
  private var stockAllowed: Bool {
    let role = role
    return [.owner, .admin, .accountant].contains(role.role) && !role.readOnly
  }
  /// Payroll and people data: only owners, admins and accountants import employees.
  private var employeesBlocked: Bool { !stockAllowed }

  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      kindCard
      fileCard
      if let mapping, file != nil {
        columnsCard(mapping)
      }
      if let result {
        doneCard(result)
      } else if let plan, file != nil, let mapping {
        if kind == .employees {
          SwEmployeeImportPreview(
            plan: plan, updateExisting: $updateExisting, busy: busy || progress != nil, progress: progress,
            residencyColumn: mapping["residencyExpiry"].flatMap { index in
              let headers = file?.rows.first ?? []
              return index < headers.count ? headers[index] : nil
            },
            blocked: ImportColumns.missing(kind, mapping).isEmpty ? nil : t("Choose the column with the names or the employee numbers.")
          ) { Task { await run() } }
        } else {
          previewCard(plan, mapping: mapping)
        }
      }
    }
    .task(id: inputs) { replan() }
    .onAppear { SwImportRequest.kind = nil }
    .fileImporter(isPresented: $importing, allowedContentTypes: Self.types, allowsMultipleSelection: false) { picked in
      if case .success(let urls) = picked, let url = urls.first { read(url) }
    }
    .pwConfirm(
      Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), title: confirming?.title ?? "",
      description: confirming?.text ?? "", confirmLabel: confirming?.label ?? "", danger: confirming?.danger ?? false
    ) {
      let next = confirming
      confirming = nil
      Task { await commit(after: next) }
    }
  }

  private static let types: [UTType] = {
    var list: [UTType] = [.commaSeparatedText, .tabSeparatedText, .plainText, .spreadsheet]
    if let xlsx = UTType(filenameExtension: "xlsx") { list.append(xlsx) }
    if let xls = UTType(filenameExtension: "xls") { list.append(xls) }
    return list
  }()

  private var inputs: Inputs {
    Inputs(
      kind: kind, contactType: contactType.rawValue, documentType: documentType.rawValue, asOf: asOf,
      dateFormat: dateFormat.rawValue, fileName: file?.name ?? "", rows: file?.rows.count ?? 0,
      mapping: used, updateExisting: updateExisting, warehouseId: warehouseId, revision: model.one.revision,
      fileRevision: fileRevision, busy: busy)
  }

  /// Staff and viewers: the stock columns are never read.
  private var used: ColumnMapping? {
    guard let mapping else { return nil }
    return kind == .products && !stockAllowed ? ImportColumns.withoutStock(mapping) : mapping
  }

  private var options: ImportOptions {
    let format = model.one.format
    let locale = format.locale
    let dates = format.dateFormat
    return ImportOptions(
      contactType: contactType, documentType: documentType, asOf: ISODates.isISODate(asOf) ? asOf : ISODates.today(),
      dateFormat: dateFormat, fileName: file?.name ?? "", updateExisting: updateExisting,
      warehouseId: warehouseId.isEmpty ? nil : warehouseId,
      formatDate: { Format.date($0, format: dates, locale: locale) }, translator: Localization.translator)
  }

  // MARK: What to import

  private var kindCard: some View {
    SwSettingsCard(
      t("Import data"),
      description: t(
        "Bring your records over from a spreadsheet or another accounting system. Files are read on this iPhone and never uploaded."
      )
    ) {
      VStack(spacing: 8) {
        ForEach(Self.kinds, id: \.kind) { item in
          let off = item.kind == .employees && employeesBlocked
          Button {
            Haptics.play(.selection)
            choose(item.kind)
          } label: {
            HStack(alignment: .top, spacing: 12) {
              EmojiIcon(item.icon, size: 19)
                .foregroundStyle(kind == item.kind ? palette.primary(700) : palette.slate(500))
                .frame(width: 36, height: 36)
                .background(kind == item.kind ? palette.primary(50) : palette.slate(100), in: RoundedRectangle(cornerRadius: 8))
              VStack(alignment: .leading, spacing: 2) {
                Text(t(item.title)).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
                Text(off ? t("Only owners, admins and accountants can import employees.") : t(item.text))
                  .font(.web(12))
                  .foregroundStyle(palette.slate(500))
                  .multilineTextAlignment(.leading)
              }
              Spacer(minLength: 0)
            }
            .padding(12)
            .overlay(
              RoundedRectangle(cornerRadius: 12).stroke(
                kind == item.kind ? palette.primary(500) : palette.slate(200), lineWidth: kind == item.kind ? 2 : 1)
            )
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(off || busy)
          .opacity(off ? 0.6 : 1)
          .accessibilityAddTraits(kind == item.kind ? .isSelected : [])
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel(Text(t("What to import")))
    }
  }

  private func choose(_ next: ImportKind) {
    kind = next
    result = nil
    filter = "all"
    updateExisting = false
    context = nil
    if let file {
      let map = ImportColumns.guess(next, headers: file.rows.first ?? [], rows: file.rows, translator: Localization.translator)
      mapping = map
      guessDateFormat(file.rows, map, next)
    }
  }

  // MARK: The file

  private var fileCard: some View {
    let format = model.one.format
    let warehouses = (context?.warehouses ?? []).filter { !$0.flag("archived") }
    return SwSettingsCard(
      t("Your file"), description: t("A CSV or Excel file with one row per record and the column names in the first row.")
    ) {
      WebButton(t("Download template"), icon: .download, variant: .outline, size: .sm) { template() }
      if kind == .contacts {
        Field(t("Rows without a type are")) {
          Segmented(
            selection: $contactType,
            options: [SegmentOption(.customer, t("Customers")), SegmentOption(.vendor, t("Vendors"))])
        }
      }
      if kind == .documents {
        Field(t("These are")) {
          Segmented(
            selection: $documentType,
            options: [
              SegmentOption(.invoice, t("Invoices to customers")), SegmentOption(.bill, t("Bills from vendors")),
            ])
        }
      }
      if kind == .contacts || kind == .opening {
        Field(t("Balances as at"), hint: t("Usually the last day before you start using Maham Books.")) {
          DateField(value: $asOf, max: ISODates.today())
        }
      }
      if kind == .products && plan?.stock != nil {
        Field(t("Stock as at"), hint: t("Opening stock and counts are dated this day: usually the last day of last month.")) {
          DateField(value: $asOf, max: ISODates.today())
        }
        Field(t("Warehouse"), hint: t("For rows that name no warehouse.")) {
          Select(
            selection: $warehouseId,
            options: warehouses.isEmpty
              ? [SelectOption("", t("Main store"))]
              : warehouses.map { SelectOption($0.flag("isDefault") ? "" : $0.rid, localName($0)) })
        }
      }
      if let file, let mapping, ImportColumns.asksDateFormat(kind, file.rows, mapping) {
        Field(t("Dates in the file look like")) {
          Select(
            selection: $dateFormat,
            options: ImportFile.DateFormat.choices.map { choice in
              SelectOption(choice.format, choice.label.contains(where: \.isLetter) ? t(choice.label) : choice.label)
            })
        }
      }
      if kind == .opening, let opened = model.one.company?["openingBalances"], case .object = opened {
        note(
          t(
            "Opening balances were already imported as at {date}. Importing again adds to them.",
            ["date": format.date(opened.str("date"))]), warn: true)
      }
      if kind == .opening, let twice = plan?.openingStock, twice != 0 {
        note(
          t(
            "Opening stock already put {amount} on the inventory account. The inventory in this file adds to it, so it would be counted twice.",
            ["amount": format.money(Double(twice) / pow(10, Double(Money.precision(format.currency))))])
            + " " + t("Leave the inventory account out of this file: the opening stock is already imported."),
          warn: true)
      }
      if kind == .documents {
        note(
          t(
            "Each document is booked against opening balance equity, so sales and costs from before are not counted twice. Record payments on them as usual."
          ))
      }
      if kind == .products {
        note(
          stockAllowed
            ? t(
              "With a quantity column, stock items get their opening stock at the cost price, booked against opening balance equity. Items with stock history are counted instead. Nothing is posted until you confirm."
            )
            : t("Only owners, admins and accountants bring in stock quantities."))
      }
      if kind == .products, plan?.stock != nil, (plan?.stock?.opening ?? 0) > 0, let inBooks = context?.stock?.inBooks,
        inBooks != 0
      {
        note(
          stockInBooks(inBooks, format) + " " + t("Keep stock out of the opening balances and import it here."),
          warn: true)
      }
      if let file {
        HStack(spacing: 10) {
          IconView(.fileSpreadsheet, size: 20).foregroundStyle(palette[.emerald(600)])
          VStack(alignment: .leading, spacing: 0) {
            Text(file.name).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
            Text(tp(file.rows.count - 1, "{count} row", "{count} rows")).font(.web(12)).foregroundStyle(palette.slate(500))
          }
          Spacer(minLength: 0)
          WebButton(t("Choose another file"), variant: .outline, size: .sm) { importing = true }
          WebButton(icon: .x, label: t("Remove file"), variant: .ghost, size: .iconSmall) { clear() }
        }
      } else {
        Button {
          Haptics.play(.tap)
          importing = true
        } label: {
          VStack(spacing: 6) {
            IconView(.fileUp, size: 20).foregroundStyle(palette.primary(600))
            Text(t("Choose a CSV or Excel file")).font(.web(16, .medium)).foregroundStyle(palette.slate(900))
            Text(t("Excel files (.xlsx) are read from their first sheet. Arabic column names and text are fine."))
              .font(.web(14))
              .foregroundStyle(palette.slate(500))
              .multilineTextAlignment(.center)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 24)
          .overlay(
            RoundedRectangle(cornerRadius: 12).strokeBorder(palette.slate(300), style: StrokeStyle(lineWidth: 2, dash: [6]))
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(kind == .employees && employeesBlocked)
      }
    }
  }

  private func note(_ text: String, warn: Bool = false) -> some View {
    Text(text)
      .font(.web(14))
      .foregroundStyle(warn ? palette[.amber(900)] : palette.slate(600))
      .fixedSize(horizontal: false, vertical: true)
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(warn ? palette[.amber(50)] : palette.slate(50), in: RoundedRectangle(cornerRadius: 8))
  }

  private func stockInBooks(_ minor: Int, _ format: CompanyFormat) -> String {
    let p = Money.precision(format.currency)
    return t(
      "Your opening balances already put {amount} on the inventory account. Stock imported here adds to it, so it would be counted twice.",
      ["amount": format.money(Double(minor) / pow(10, Double(p)))])
  }

  private func template() {
    let made = ImportColumns.template(
      kind, documentType: documentType, stockAllowed: stockAllowed, translator: Localization.translator)
    do {
      let url = try AppFiles.write(made.data, name: made.fileName, type: "text/csv", key: "import-template-\(made.fileName)")
      Presenter.share(url, text: "") { _ in }
    } catch {
      model.toast = Toast(kind: .error, message: t("Something went wrong."))
    }
  }

  private func read(_ url: URL) {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? Data(contentsOf: url) else {
      model.toast = Toast(kind: .error, message: t("Could not read the file."))
      return
    }
    if data.count > ImportFile.maxBytes {
      model.toast = Toast(kind: .error, message: t("Please choose a file smaller than 5 MB."))
      return
    }
    let rows: [[String]]
    do {
      rows = try ImportFile.read(data, name: url.lastPathComponent)
      try ImportFile.checkRows(rows)
    } catch {
      model.toast = Toast(kind: .error, message: message(error, fallback: "Could not read the file."))
      return
    }
    let map = ImportColumns.guess(kind, headers: rows.first ?? [], rows: rows, translator: Localization.translator)
    file = (url.lastPathComponent, rows)
    fileRevision += 1
    allColumns = false
    mapping = map
    result = nil
    filter = "all"
    updateExisting = false
    guessDateFormat(rows, map, kind)
  }

  private func guessDateFormat(_ rows: [[String]], _ map: ColumnMapping, _ of: ImportKind) {
    let dayFirst = !model.one.format.locale.identifier.hasSuffix("US")
    if let found = ImportColumns.guessDateFormat(rows, map, of, preferDayFirst: dayFirst) { dateFormat = found }
  }

  private func clear() {
    file = nil
    mapping = nil
    result = nil
    plan = nil
  }

  // MARK: Columns

  private func columnsCard(_ mapping: ColumnMapping) -> some View {
    let headers = file?.rows.first ?? []
    let columns = ImportColumns.offered(kind, stockAllowed: stockAllowed)
    let missing = Set(ImportColumns.missing(kind, mapping).map(\.key))
    let shown = allColumns ? columns : columns.filter { $0.required || missing.contains($0.key) || mapping[$0.key] != nil }
    let hidden = columns.count - shown.count
    let matched = columns.filter { mapping[$0.key] != nil }.count
    return SwSettingsCard(
      t("Match the columns"), description: t("We matched what we could. Check the fields marked as required.")
    ) {
      Text(tp(matched, "{count} column matched", "{count} columns matched"))
        .font(.web(14))
        .foregroundStyle(palette.slate(600))
      ForEach(shown, id: \.key) { column in
        let needed = column.required || missing.contains(column.key)
        Field(
          t(column.label) + (needed ? " *" : ""),
          error: (column.required && mapping[column.key] == nil) || missing.contains(column.key) ? t("Choose a column") : nil
        ) {
          Select(
            selection: Binding(
              get: { mapping[column.key] ?? -1 },
              set: { index in
                var next = self.mapping ?? [:]
                next[column.key] = index < 0 ? nil : index
                self.mapping = next
              }),
            options: [SelectOption(-1, t("Not in the file"))]
              + headers.indices.map { index in
                SelectOption(index, headers[index].isEmpty ? t("Column {number}", ["number": String(index + 1)]) : headers[index])
              })
        }
      }
      if hidden > 0 || allColumns {
        WebButton(
          allColumns ? t("Show only the columns in the file") : tp(hidden, "Show {count} more field", "Show {count} more fields"),
          variant: .ghost, size: .sm
        ) { allColumns.toggle() }
      }
    }
  }

  // MARK: Checking

  private func replan() {
    if busy { return }
    guard let file, let used else {
      plan = nil
      return
    }
    let one = model.one
    let kind = self.kind
    let options = self.options
    // Read again each time: records may have changed meanwhile (a sync, another import).
    context = one.peek { ctx in try? ImportWrites.loadContext(ctx, kind: kind) } ?? nil
    guard let context else {
      plan = nil
      return
    }
    plan = one.peek { ctx in
      ImportWrites.plan(kind, rows: file.rows, mapping: used, options: options, context: context, in: ctx)
    }
  }

  private func previewCard(_ plan: ImportPlan, mapping: ColumnMapping) -> some View {
    let format = model.one.format
    let p = Money.precision(format.currency)
    let minor = { (value: Int) in format.money(Double(value) / pow(10, Double(p))) }
    let missing = !ImportColumns.missing(kind, mapping).isEmpty
    let visible = plan.rows.filter { row in
      filter == "ready" ? row.status == .ready : filter == "problems" ? row.status != .ready : true
    }
    return SwSettingsCard(
      t("Check before importing"),
      description: missing
        ? t("Match the required columns to see the rows.")
        : t("Rows with problems are left out. Nothing is saved until you import.")
    ) {
      FlowLayout(spacing: 12, lineSpacing: 6) {
        dot(readyText(plan.ready), .emerald(500), .emerald(700))
        if plan.skipped > 0 { dot(tp(plan.skipped, "{count} skipped", "{count} skipped"), .slate(400), .slate(600)) }
        if plan.errors > 0 { dot(tp(plan.errors, "{count} with problems", "{count} with problems"), .red(500), .red(700)) }
        if plan.newContacts > 0 {
          dot(tp(plan.newContacts, "{count} new contact", "{count} new contacts"), .sky(500), .sky(700))
        }
      }
      if kind == .products, (plan.existing ?? 0) > 0 {
        Switch(
          t("Update existing items"),
          description: t(
            "Items already here (same SKU, or same name when the file has no SKU) get the prices and details in the file."
          ), isOn: $updateExisting)
      }
      if kind == .products, let codes = plan.itemCodes, codes > 0 {
        Text(
          tp(
            codes, "{count} new item without an SKU gets the next item code.",
            "{count} new items without an SKU get the next item codes.")
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(600))
      }
      if let stock = plan.stock, stock.opening > 0 || stock.counted > 0 {
        VStack(spacing: 0) {
          if stock.opening > 0 {
            AcLineRow(
              label: t("Opening stock") + " · " + tp(stock.opening, "{count} item", "{count} items") + " · "
                + tp(stock.warehouses, "{count} warehouse", "{count} warehouses"),
              value: minor(stock.value))
            AcLineRow(label: t("To opening balance equity"), value: t("Credit") + " " + minor(stock.value))
          }
          if stock.counted > 0 {
            AcLineRow(
              label: t("Counted") + " · " + tp(stock.counted, "{count} item", "{count} items"),
              value: tp(stock.differences, "{count} difference", "{count} differences") + " · " + t("Stock adjustment"))
          }
        }
      }
      if kind == .opening && plan.ready > 0 {
        VStack(spacing: 0) {
          AcLineRow(label: t("Debits"), value: minor(plan.totals.debit))
          AcLineRow(label: t("Credits"), value: minor(plan.totals.credit))
          AcLineRow(
            label: t("To opening balance equity"),
            value: plan.totals.difference == 0
              ? t("Nothing, the file balances")
              : plan.totals.difference > 0
                ? t("Credit") + " " + minor(plan.totals.difference) : t("Debit") + " " + minor(-plan.totals.difference),
            strong: true, divider: false)
        }
      }
      if !missing {
        Segmented(
          selection: $filter,
          options: [
            SegmentOption("all", t("All"), count: plan.rows.count), SegmentOption("ready", t("Ready"), count: plan.ready),
            SegmentOption("problems", t("Left out"), count: plan.skipped + plan.errors),
          ], small: true)
        VStack(spacing: 8) {
          ForEach(Array(visible.prefix(200).enumerated()), id: \.offset) { _, row in
            SwImportRow(kind: kind, row: row, warehouses: context?.warehouses ?? [])
          }
        }
        if visible.count > 200 {
          Text(t("Showing the first {shown} of {total} rows.", ["shown": "200", "total": String(visible.count)]))
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
        }
      }
      Text(
        kind == .opening
          ? t("Opening balances are imported only when every row is right.")
          : plan.stock != nil
            ? t("Files with stock are imported only when every row is right.")
            : t("Everything is added in one step, or nothing if something goes wrong.")
      )
      .font(.web(12))
      .foregroundStyle(palette.slate(500))
      WebButton(importLabel(plan.ready), icon: .fileUp, loading: busy) { Task { await run() } }
        .disabled(plan.blocked || missing || busy)
    }
  }

  private func dot(_ text: String, _ fill: Token, _ ink: Token) -> some View {
    HStack(spacing: 6) {
      Circle().fill(palette[fill]).frame(width: 8, height: 8)
      Text(text).font(.web(14, .medium)).foregroundStyle(palette[ink])
    }
  }

  private func readyText(_ count: Int) -> String {
    switch kind {
    case .employees: tp(count, "{count} employee ready", "{count} employees ready")
    case .contacts: tp(count, "{count} contact ready", "{count} contacts ready")
    case .products: tp(count, "{count} item ready", "{count} items ready")
    case .opening: tp(count, "{count} balance ready", "{count} balances ready")
    case .documents:
      documentType == .invoice
        ? tp(count, "{count} invoice ready", "{count} invoices ready") : tp(count, "{count} bill ready", "{count} bills ready")
    }
  }

  private func importLabel(_ count: Int) -> String {
    switch kind {
    case .employees: tp(count, "Import {count} employee", "Import {count} employees")
    case .contacts: tp(count, "Import {count} contact", "Import {count} contacts")
    case .products: tp(count, "Import {count} item", "Import {count} items")
    case .opening: t("Post opening balances")
    case .documents:
      documentType == .invoice
        ? tp(count, "Import {count} invoice", "Import {count} invoices") : tp(count, "Import {count} bill", "Import {count} bills")
    }
  }

  // MARK: Importing

  /// `run`: what needs saying first, then the import.
  private func run() async {
    guard let plan else { return }
    let format = model.one.format
    let p = Money.precision(format.currency)
    let money = { (minor: Int) in format.money(Double(minor) / pow(10, Double(p))) }
    if kind == .opening, let twice = plan.openingStock, twice != 0 {
      confirming = SwImportConfirm(
        title: t("Import the opening balances?"),
        text: t(
          "Opening stock already put {amount} on the inventory account. The inventory in this file adds to it, so it would be counted twice.",
          ["amount": money(twice)]), label: t("Import"), danger: true)
      return
    }
    if kind == .products, let stock = plan.stock, stock.opening > 0 || stock.differences > 0 {
      var lines: [String] = []
      if stock.opening > 0 {
        lines.append(
          t(
            "Opening stock worth {amount} goes to opening balance equity, dated {date}.",
            ["amount": money(stock.value), "date": format.date(options.asOf)]))
      }
      if stock.differences > 0 {
        lines.append(
          tp(
            stock.differences,
            "{count} item with stock history is counted: the difference posts as a stock adjustment.",
            "{count} items with stock history are counted: the differences post as a stock adjustment."))
      }
      let inBooks = context?.stock?.inBooks ?? 0
      if inBooks != 0 && stock.opening > 0 { lines.append(stockInBooks(inBooks, format)) }
      confirming = SwImportConfirm(
        title: t("Post the stock in this file?"), text: lines.joined(separator: "\n\n"),
        label: t("Import and post stock"), danger: inBooks != 0 && stock.opening > 0)
      return
    }
    await commit(after: nil)
  }

  private func commit(after _: SwImportConfirm?) async {
    guard let file, let used, let plan else { return }
    let one = model.one
    let kind = self.kind
    let options = self.options
    // One employees import at a time, even from a page opened again meanwhile.
    if kind == .employees && model.employeeImport != nil { return }
    busy = true
    defer {
      busy = false
      if kind == .employees { model.employeeImport = nil }
    }
    do {
      if kind == .employees {
        finished(try await saveEmployees(rows: file.rows, mapping: used, options: options))
        return
      }
      // New items without an SKU: their codes, from the cloud's counter.
      var first: ReservedCounter?
      var last: Int?
      if kind == .products, let request = one.peek({ ctx in ImportWrites.itemCodesRequest(ctx, plan: plan) }) ?? nil {
        first = await one.reserveNumber(DcCounterRequest(kind: request.kind, date: request.date, min: request.min))
        if let taken = first {
          last = taken.counter
          let end = one.peek { ctx in ImportWrites.itemCodesBlockEnd(ctx, plan: plan, first: taken) } ?? taken.counter
          if end > taken.counter {
            last = await one.reserveNumber(DcCounterRequest(kind: "product", date: request.date, min: end))?.counter ?? end
          }
        }
      }
      let reserved = first
      let link = one.pwLink
      let done = try await one.write { ctx in
        // `prepareInventory`: a company with no warehouse at all gets its main store; otherwise the
        // import marks or adds one only when stock items or quantities need it (as the web's).
        if kind == .products, ctx.all("warehouses", where: { $0["companyId"]?.string == ctx.companyId }).isEmpty {
          _ = InventoryWrites.ensureDefaultWarehouse(ctx)
        }
        return try ImportWrites.commit(
          ctx, kind: kind, rows: file.rows, mapping: used, options: options, reserved: reserved, link: link)
      }
      if let reserved, let last,
        let cover = one.peek({ ctx in InventoryWrites.itemCodesCover(ctx, period: reserved.period, last: last) }) ?? nil
      {
        _ = await one.reserveNumber(DcCounterRequest(kind: cover.kind, date: cover.date, min: cover.min))
      }
      finished(done)
    } catch {
      // A refusal part way through an employees file: the batches saved before it stay, the file
      // stays to try again (planned again, they show as already here), as on the web.
      model.toast = Toast(kind: .error, message: message(error, fallback: "Could not import the file."))
    }
  }

  /// `importEmployees`: the file planned against the company as it is now, then its employees saved
  /// 25 at a time, each batch in a write of its own, with progress after each
  /// (`commitEmployeeImport`). A refused batch is thrown as it came; the ones before it stay saved.
  private func saveEmployees(rows: [[String]], mapping: ColumnMapping, options: ImportOptions) async throws
    -> ImportResult
  {
    let one = model.one
    let planned = one.peek { ctx in
      Result(catching: { try ImportWrites.planEmployees(ctx, rows: rows, mapping: mapping, options: options) })
    }
    guard let planned else {
      throw SyncWriteError.refused("This company is still being downloaded. Try again in a moment.")
    }
    let plan = try planned.get()
    // Each batch goes to the company the import started in: another company opened meanwhile stops it.
    let companyId = one.companyId
    let model = self.model
    return try await ImportWrites.commitEmployees(plan, link: one.pwLink, progress: { model.employeeImport = $0 }) {
      transaction in
      guard one.companyId == companyId else {
        throw SyncWriteError.refused(
          "Another company was opened, so the import stopped. The employees saved before it stay saved.")
      }
      return try await one.write(transaction)
    }
  }

  /// The import done: what it did, and the file let go of.
  private func finished(_ done: ImportResult) {
    result = done
    file = nil
    mapping = nil
    plan = nil
    context = nil
    model.confirm(doneText(done))
  }

  private func doneText(_ result: ImportResult) -> String {
    let n = result.added
    if result.kind == .products && n == 0 {
      if let updated = result.updated, updated > 0 { return tp(updated, "{count} item updated", "{count} items updated") }
      if !(result.stockEntries ?? []).isEmpty { return t("Stock recorded") }
    }
    switch result.kind {
    case .employees:
      if n == 0, let updated = result.updated, updated > 0 {
        return tp(updated, "{count} employee updated", "{count} employees updated")
      }
      return tp(n, "{count} employee imported", "{count} employees imported")
    case .contacts: return tp(n, "{count} contact imported", "{count} contacts imported")
    case .products: return tp(n, "{count} item imported", "{count} items imported")
    case .opening: return t("Opening balances posted in journal {number}", ["number": result.journalNumber ?? ""])
    case .documents:
      return documentType == .invoice
        ? tp(n, "{count} invoice imported", "{count} invoices imported") : tp(n, "{count} bill imported", "{count} bills imported")
    }
  }

  private func doneCard(_ result: ImportResult) -> some View {
    var parts: [String] = []
    if result.skipped > 0 { parts.append(tp(result.skipped, "{count} row left out", "{count} rows left out")) }
    if result.newContacts > 0 {
      parts.append(tp(result.newContacts, "{count} new contact added", "{count} new contacts added"))
    }
    if result.kind == .contacts && result.documents > 0 {
      parts.append(tp(result.documents, "{count} opening balance recorded", "{count} opening balances recorded"))
    }
    if result.kind == .employees && result.added > 0, let updated = result.updated, updated > 0 {
      parts.append(tp(updated, "{count} employee updated", "{count} employees updated"))
    }
    if result.kind == .products && result.added > 0, let updated = result.updated, updated > 0 {
      parts.append(tp(updated, "{count} item updated", "{count} items updated"))
    }
    if result.kind == .products, let entries = result.stockEntries, !entries.isEmpty {
      parts.append(t("Stock entries {numbers}", ["numbers": entries.map(\.number).joined(separator: ", ")]))
    }
    if result.kind == .employees && result.documents > 0 {
      parts.append(
        tp(
          result.documents, "{count} driving licence in the documents register",
          "{count} driving licences in the documents register"))
    }
    return SwSettingsCard(t("Import finished")) {
      VStack(spacing: 10) {
        IconView(.circleCheck, size: 24)
          .foregroundStyle(palette[.emerald(600)])
          .frame(width: 48, height: 48)
          .background(palette[.emerald(50)], in: Circle())
        Text(doneText(result)).font(.web(16, .semibold)).foregroundStyle(palette.slate(900)).multilineTextAlignment(.center)
        if !parts.isEmpty {
          Text(parts.joined(separator: " · ")).font(.web(14)).foregroundStyle(palette.slate(500))
            .multilineTextAlignment(.center)
        }
        if result.kind == .employees && result.added > 0 && result.salaries != true {
          Text(t("Salaries are not in the file: add them before running payroll."))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
            .multilineTextAlignment(.center)
        }
        FlowLayout(spacing: 8, lineSpacing: 8) {
          WebButton(t("View them")) { router.push(path: viewLink(result.kind)) }
          if result.kind == .products, !(result.stockEntries ?? []).isEmpty {
            WebButton(t("View the stock entries"), icon: .packageCheck, variant: .outline) {
              router.push(path: "/inventory?tab=history")
            }
          }
          WebButton(t("Import another file"), variant: .outline) {
            self.result = nil
            clear()
          }
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 8)
    }
  }

  private func viewLink(_ kind: ImportKind) -> String {
    switch kind {
    case .employees: "/employees"
    case .contacts: contactType == .vendor ? "/vendors" : "/clients"
    case .products: "/products"
    case .opening: "/journals"
    case .documents: documentType == .invoice ? "/invoices" : "/bills"
    }
  }

  private func message(_ error: Error, fallback: String) -> String {
    if let failure = error as? WriteFailure { return t(failure.message, failure.vars) }
    if let refused = error as? SyncWriteError {
      switch refused {
      case .refused(let reason), .invalid(let reason): return t(reason)
      case .notWritable: return t("Could not save the changes.")
      }
    }
    return t(fallback)
  }
}

/// A confirmation the import asks for first.
struct SwImportConfirm: Equatable {
  let title: String
  let text: String
  let label: String
  let danger: Bool
}

/// One row of the check: its line, what it is, its status and its notes (`rowSummary`).
private struct SwImportRow: View {
  let kind: ImportKind
  let row: PlannedRow
  let warehouses: [JSONValue]
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let summary = self.summary
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(verbatim: String(row.line)).font(.web(12, tabular: true)).foregroundStyle(palette.slate(400))
        Text(summary.title.isEmpty ? "—" : summary.title).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
          .lineLimit(2)
        Spacer(minLength: 4)
        if !summary.amount.isEmpty {
          Text(summary.amount).font(.web(14, tabular: true)).foregroundStyle(palette.slate(700)).lineLimit(1)
        }
        badge
      }
      let details = summary.details.filter { !$0.isEmpty }
      if !details.isEmpty {
        Text(details.joined(separator: " · ")).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(2)
      }
      ForEach(Array(row.issues.enumerated()), id: \.offset) { _, issue in
        Text(issue.text(Localization.translator, formatDate: { model.one.format.date($0) }))
          .font(.web(12))
          .foregroundStyle(tone(issue.level))
      }
    }
    .padding(10)
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.slate(200), lineWidth: 1))
  }

  @ViewBuilder
  private var badge: some View {
    switch row.status {
    case .error: Badge(t("Problem"), tone: .red)
    case .skipped: Badge(t("Skipped"), tone: .gray)
    case .ready: Badge(t("Ready"), tone: .green)
    }
  }

  private func tone(_ level: RowIssue.Level) -> Color {
    switch level {
    case .error: palette[.red(700)]
    case .skip: palette.slate(500)
    case .warning: palette[.amber(700)]
    case .info: palette[.sky(700)]
    }
  }

  private var summary: (title: String, details: [String], amount: String) {
    let format = model.one.format
    let cells = row.cells
    let cell = { (key: String) in cells[key] ?? "" }
    let name = cell("name").isEmpty ? cell("nameAr") : cell("name")
    switch kind {
    case .contacts:
      var balance = 0.0
      var recorded = false
      if case .contacts(let record) = row.record {
        balance = record.openingBalance
        recorded = true
      }
      return (
        name, [cell("name").isEmpty ? "" : cell("nameAr"), cell("phone"), cell("email"), cell("area")],
        balance != 0 ? format.money(balance) : recorded ? "" : cell("openingBalance")
      )
    case .products:
      var stock = cell("quantity")
      if case .products(let record) = row.record, let held = record.stock {
        let store = warehouses.first { $0.rid == held.warehouseId } ?? warehouses.first { $0.flag("isDefault") }
        stock = t(
          "{quantity} in {warehouse}",
          ["quantity": format.quantity(held.quantity), "warehouse": store.map { localName($0) } ?? t("Main store")])
      }
      return (name, [cell("name").isEmpty ? "" : cell("nameAr"), cell("sku"), cell("unit"), stock], cell("price"))
    case .opening:
      let title = [cell("code"), cell("account")].filter { !$0.isEmpty }.joined(separator: " · ")
      let matched = cell("matched")
      var amount = [cell("debit"), cell("credit"), cell("balance")].filter { !$0.isEmpty }.joined(separator: " / ")
      if case .opening(let line) = row.record {
        amount = line.debit != 0 ? t("Debit") + " " + format.money(line.debit) : t("Credit") + " " + format.money(line.credit)
      }
      return (title, [!matched.isEmpty && matched != cell("account") ? matched : ""], amount)
    case .documents:
      if case .documents(let record) = row.record {
        let doc = record.doc
        // `d MMM yyyy`, whatever the company's format: a day and month read the wrong way round
        // show before anything is imported ("3 May 2026", not "03/05/2026").
        let date = { (value: String?) in Format.date(value, format: .dayMonthNameYear, locale: format.locale) }
        let due = doc.text("dueDate").map { "→ " + date($0) } ?? ""
        let price = doc["items"]?.array?.first?["unitPrice"]?.double ?? 0
        return (cell("number"), [cell("contact"), date(doc.str("issueDate")), due], format.money(price))
      }
      return (
        cell("number"), [cell("contact"), cell("date"), cell("dueDate").isEmpty ? "" : "→ " + cell("dueDate")],
        cell("amount")
      )
    case .employees:
      return (name, [cell("number")], "")
    }
  }
}

/// `EmployeeImportPreview`: what will happen, the import, and the rows with their notes.
private struct SwEmployeeImportPreview: View {
  let plan: ImportPlan
  @Binding var updateExisting: Bool
  let busy: Bool
  /// Employees saved so far, while importing.
  let progress: EmployeeImportProgress?
  /// The file's column read as the residency expiry.
  let residencyColumn: String?
  let blocked: String?
  let onImport: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    if let blocked, plan.employees == nil {
      SwSettingsCard(t("Check before importing"), description: blocked) { EmptyView() }
    } else if let summary = plan.employees {
      let total = summary.add + summary.update
      let parts = [
        summary.add > 0 || summary.update == 0
          ? tp(summary.add, "{count} employee will be added", "{count} employees will be added") : "",
        summary.update > 0
          ? tp(summary.update, "{count} employee will be updated", "{count} employees will be updated") : "",
        summary.existing > 0 && !updateExisting
          ? tp(summary.existing, "{count} already in your employees, skipped", "{count} already in your employees, skipped")
          : "",
        summary.empty > 0
          ? tp(
            summary.empty, "{count} row without a name or number, skipped",
            "{count} rows without a name or number, skipped") : "",
        summary.notes > 0 ? tp(summary.notes, "{count} note", "{count} notes") : "",
      ].filter { !$0.isEmpty }
      SwSettingsCard(t("Check before importing")) {
        Text(parts.joined(separator: " · ")).font(.web(16, .medium)).foregroundStyle(palette.slate(900))
        if !summary.salaries && total > 0 {
          Text(t("Salaries are not in the file: add them before running payroll."))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
        }
        if summary.expired > 0 || summary.expiring > 0 {
          Text(
            t(
              "Documents already expired: {expired}. Expiring within 60 days: {expiring}.",
              ["expired": String(summary.expired), "expiring": String(summary.expiring)])
          )
          .font(.web(14))
          .foregroundStyle(palette[.amber(800)])
        }
        if summary.existing > 0 {
          Switch(
            t("Update existing employees"),
            description: t("Employees already here (same employee number or Civil ID) get the details in the file."),
            isOn: $updateExisting)
          .disabled(busy)
        }
        if let blocked {
          Text(blocked).font(.web(14)).foregroundStyle(palette.slate(500))
        }
        if let progress {
          // The web's progress bar, with "{done} of {total}" after each batch of 25.
          HStack(spacing: 12) {
            ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
              .accessibilityLabel(Text(t("Importing employees")))
            Text(t("{done} of {total}", ["done": String(progress.done), "total": String(progress.total)]))
              .font(.web(14, tabular: true))
              .foregroundStyle(palette.slate(600))
          }
        } else if busy {
          HStack(spacing: 8) {
            ProgressView()
            Text(t("Importing employees")).font(.web(14)).foregroundStyle(palette.slate(600))
          }
        }
        WebButton(tp(total, "Import {count} employee", "Import {count} employees"), loading: busy, action: onImport)
          .disabled(total == 0 || blocked != nil || busy)
        let points = details(summary)
        if !points.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            Text(t("Details")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
              HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "•").foregroundStyle(palette.slate(400))
                Text(point).fixedSize(horizontal: false, vertical: true)
              }
              .font(.web(14))
              .foregroundStyle(palette.slate(700))
            }
          }
        }
        // Notes: every row with any, wherever it is in the file (up to 300), as the web's.
        let withNotes = plan.rows.filter { !$0.issues.isEmpty }
        if !withNotes.isEmpty {
          VStack(alignment: .leading, spacing: 8) {
            Text(t("Notes")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
            ForEach(Array(withNotes.prefix(300).enumerated()), id: \.offset) { _, row in
              employeeNotes(row)
            }
            if withNotes.count > 300 {
              Text(t("Showing the first {shown} of {total} rows.", ["shown": "300", "total": String(withNotes.count)]))
                .font(.web(12))
                .foregroundStyle(palette.slate(500))
            }
          }
        }
        // Rows: the first 50, with what was read for each.
        VStack(alignment: .leading, spacing: 8) {
          Text(t("Rows")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
          ForEach(Array(plan.rows.prefix(50).enumerated()), id: \.offset) { _, row in
            employeeRow(row)
          }
        }
        if plan.rows.count > 50 {
          Text(t("Showing the first {shown} of {total} rows.", ["shown": "50", "total": String(plan.rows.count)]))
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
        }
      }
    }
  }

  /// The Details list (`EmployeeImportPreview`, src/features/people/import-preview.tsx).
  private func details(_ summary: EmployeeImportSummary) -> [String] {
    var points: [String] = []
    if summary.arabicNamesFromFiles > 0 {
      points.append(
        tp(
          summary.arabicNamesFromFiles, "Arabic name taken from the document file name for {count} employee.",
          "Arabic names taken from the document file names for {count} employees."))
    }
    if summary.arabicJobTitles > 0 {
      points.append(
        tp(
          summary.arabicJobTitles, "Arabic job title filled in for {count} employee.",
          "Arabic job titles filled in for {count} employees."))
    }
    if let expiry = summary.documentExpiry, expiry.total > 0 {
      points.append(
        t(
          "“{column}” is read as the residency expiry, which is normally the Civil ID’s: they are the same for {same} of {total} employees.",
          ["column": residencyColumn ?? "", "same": String(expiry.sameAsCivilId), "total": String(expiry.total)]))
    }
    if summary.nationalities.mapped > 0 {
      points.append(
        tp(
          summary.nationalities.mapped, "Nationality recognised for {count} employee.",
          "Nationalities recognised for {count} employees."))
    }
    if summary.nationalities.stateless > 0 {
      points.append(
        tp(
          summary.nationalities.stateless, "{count} stateless (Bedoon) employee: a review card instead of a residency.",
          "{count} stateless (Bedoon) employees: a review card instead of a residency."))
    }
    let phones = summary.phones.kuwaiti + summary.phones.international
    if phones > 0 {
      points.append(
        tp(phones, "{count} mobile number written the standard way.", "{count} mobile numbers written the standard way."))
    }
    if summary.accountNumbers > 0 {
      points.append(
        tp(
          summary.accountNumbers, "{count} salary card or account number.", "{count} salary card or account numbers."))
    }
    if summary.drivingLicences > 0 {
      points.append(
        tp(
          summary.drivingLicences, "{count} driving licence will be added to the documents register.",
          "{count} driving licences will be added to the documents register."))
    }
    if summary.leaveBalances > 0 {
      points.append(
        tp(
          summary.leaveBalances, "Leave balance of {count} employee brought forward on the import date, confirmed.",
          "Leave balances of {count} employees brought forward on the import date, confirmed."))
    } else if !summary.leaveBalanceColumn && summary.add > 0 {
      points.append(
        t(
          "Leave balances are not in the file: new employees start with 0 days on the import date until you set them in Payroll → Leave."
        ))
    }
    if !summary.salaries {
      points.append(t("Imported employees are active, with a basic salary of 0 until you add their salaries."))
    }
    return points
  }

  /// What a row reads as (`viewOf`): the employee planned, or the cells when it is left out.
  private func employeeView(_ row: PlannedRow) -> (
    number: String, name: String, nameAr: String, nationality: String, job: String, civilId: String, state: String
  ) {
    let cells = row.cells
    let fallbackName =
      (cells["name"] ?? "").isEmpty
      ? [cells["firstName"], cells["middleName"], cells["lastName"]].compactMap { $0 }.filter { !$0.isEmpty }
        .joined(separator: " ")
      : cells["name"] ?? ""
    guard case .employees(let record) = row.record else {
      return (
        cells["number"] ?? "", fallbackName, cells["nameAr"] ?? "", cells["nationality"] ?? "", cells["jobTitle"] ?? "",
        cells["civilId"] ?? "", "skipped"
      )
    }
    let e = record.employee
    let nationality =
      SuCompliance.isStateless(e)
      ? t("Stateless (Bedoon)")
      : Geo.countryName(e.str("nationality"), locale: LanguageStore.shared.isArabic ? "ar" : "en")
    return (
      e.str("number").isEmpty ? cells["number"] ?? "" : e.str("number"), e.str("name"), e.str("nameAr"), nationality,
      localName(e, key: "jobTitle"), e.str("civilId"), record.existing != nil ? "update" : "new"
    )
  }

  /// A row of the Rows list: the name, "number · Arabic name · nationality · job", the Civil ID
  /// masked and whether it is added, updated or left out.
  private func employeeRow(_ row: PlannedRow) -> some View {
    let v = employeeView(row)
    let title = v.name.isEmpty ? (v.nameAr.isEmpty ? "—" : v.nameAr) : v.name
    let subtitle = [v.number, !v.nameAr.isEmpty && !v.name.isEmpty ? v.nameAr : "", v.nationality, v.job]
      .filter { !$0.isEmpty }.joined(separator: " · ")
    return HStack(alignment: .top, spacing: 8) {
      Text(verbatim: String(row.line)).font(.web(12, tabular: true)).foregroundStyle(palette.slate(400))
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.web(14, .medium))
          .foregroundStyle(v.state == "skipped" ? palette.slate(500) : palette.slate(900))
          .lineLimit(1)
        if !subtitle.isEmpty {
          Text(subtitle).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(2)
        }
      }
      Spacer(minLength: 4)
      VStack(alignment: .trailing, spacing: 4) {
        switch v.state {
        case "update": Badge(t("Update"), tone: .blue)
        case "new": Badge(t("New"), tone: .green)
        default: Badge(t("Skipped"), tone: .gray)
        }
        if !v.civilId.isEmpty {
          Text(Format.maskNumber(v.civilId))
            .font(.web(12, tabular: true))
            .foregroundStyle(palette.slate(500))
            .environment(\.layoutDirection, .leftToRight)
        }
      }
    }
    .padding(10)
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.slate(200), lineWidth: 1))
  }

  /// A row of the Notes list: its line, "number · name" and each note in its level's colour.
  private func employeeNotes(_ row: PlannedRow) -> some View {
    let v = employeeView(row)
    let heading = [v.number, v.name].filter { !$0.isEmpty }.joined(separator: " · ")
    return HStack(alignment: .top, spacing: 8) {
      Text(verbatim: String(row.line)).font(.web(12, tabular: true)).foregroundStyle(palette.slate(500))
      VStack(alignment: .leading, spacing: 2) {
        Text(heading.isEmpty ? "—" : heading)
          .font(.web(14, .medium))
          .foregroundStyle(palette.slate(900))
          .lineLimit(1)
        ForEach(Array(row.issues.enumerated()), id: \.offset) { _, issue in
          Text(issue.text)
            .font(.web(12))
            .foregroundStyle(issueColor(issue.level))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(10)
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.slate(200), lineWidth: 1))
  }

  /// `ISSUE_TONE`: errors red, left out slate, warnings amber.
  private func issueColor(_ level: RowIssue.Level) -> Color {
    switch level {
    case .error: palette[.red(700)]
    case .skip: palette.slate(500)
    case .warning: palette[.amber(700)]
    case .info: palette.slate(600)
    }
  }
}
