import MahamKit
import SwiftUI

// A contact's Statement and Retentions sections
// (`src/apps/books/features/statements/statement-panel.tsx`,
// `src/features/clients/retention-panel.tsx`), to read on the phone.

/// The statement of account for a period: the opening balance, each line
/// with the running balance, the closing balance, aging, retention held and
/// the cheques not cleared yet.
struct CtStatementPanel: View {
  let data: CtContactData
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var period = "this-month"
  /// A custom period's dates (`statementRange('this-month')` to start with).
  @State private var customFrom = ""
  @State private var customTo = ""
  @State private var currency = ""
  @State private var language: String?
  @State private var busy: String?

  init(data: CtContactData) {
    self.data = data
  }

  var body: some View {
    let currencies = self.currencies
    let chosen = currencies.contains(currency) ? currency : (currencies.first ?? data.companyCurrency)
    let range = currentRange
    let statement = CtStatements.build(
      side: data.copy.side, documents: data.docs, payments: data.allPayments, from: range.from, to: range.to,
      currency: chosen)
    let money = { (minor: Int64) in data.format.money(ctMajor(minor, statement.precision), chosen) }
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 12) {
        Segmented(selection: $period, options: periods, small: true)
        actions(statement, range: range, currency: chosen)
        if period == "custom" {
          HStack(alignment: .top, spacing: 12) {
            Field(t("From")) { DateField(value: customBinding(\.from), required: true) }
            Field(t("To")) { DateField(value: customBinding(\.to), required: true) }
          }
        }
        if currencies.count > 1 {
          Field(t("Currency")) {
            Select(
              selection: Binding(get: { chosen }, set: { currency = $0 }),
              options: currencies.map { SelectOption($0, $0) })
          }
        }
        Text(t("{from} to {to}", ["from": data.format.date(range.from), "to": data.format.date(range.to)]))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
      }
      CtFigureGrid {
        CtFigure(label: t("Opening balance"), value: money(statement.opening))
        CtFigure(label: t("Debits"), value: money(statement.debits))
        CtFigure(label: t("Credits"), value: money(statement.credits))
        CtFigure(
          label: statement.closing < 0 ? t("In credit") : t("Balance due"), value: money(abs(statement.closing)),
          tone: .highlight)
      }
      if !statement.otherCurrencies.isEmpty {
        CtNote(
          .warning,
          lines: [
            t(
              "Documents in {currencies} are on their own statement. Pick the currency above.",
              ["currencies": statement.otherCurrencies.joined(separator: ", ")])
          ])
      }
      lines(statement, money: money)
      CtStatementAging(statement: statement, today: data.today, format: data.format, money: money)
      if statement.retentionHeld != 0 {
        HStack(spacing: 8) {
          Text(t("Retention held, not yet due"))
          Spacer(minLength: 8)
          Text(money(statement.retentionHeld))
            .font(.web(14, .semibold, tabular: true))
            .environment(\.layoutDirection, .leftToRight)
        }
        .font(.web(14))
        .foregroundStyle(palette[.violet(900)])
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(palette[.violet(50)], in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
      }
      if !statement.cheques.isEmpty {
        chequesCard(statement, money: money)
      }
    }
  }

  /// The website's row: the statement's language (no label), Download PDF,
  /// Print, CSV and WhatsApp.
  private func actions(_ statement: CtStatement, range: CtRange, currency: String) -> some View {
    FlowLayout(spacing: 8, lineSpacing: 8) {
      Select(selection: languageBinding, options: languages)
        .fixedSize()
        .accessibilityLabel(Text(t("Statement language")))
      WebButton(t("Download PDF"), icon: .download, size: .sm, loading: busy == "pdf") {
        render("pdf", range: range, currency: currency) { made in
          if let url = try? AppFiles.write(made.data, name: made.name, type: "application/pdf", key: "statement") {
            FileViewer.show(url)
          }
        }
      }
      WebButton(t("Print"), icon: .printer, variant: .outline, size: .sm, loading: busy == "print") {
        render("print", range: range, currency: currency) { made in
          if let url = try? AppFiles.write(made.data, name: made.name, type: "application/pdf", key: "statement") {
            DcPdf.print(url)
          }
        }
      }
      WebButton(t("CSV"), icon: .fileSpreadsheet, variant: .outline, size: .sm) {
        CsvExport.share(csv(statement))
      }
      WebButton(t("WhatsApp"), icon: .messageCircle, variant: .outline, size: .sm) {
        share(statement)
      }
    }
  }

  /// `share`: WhatsApp opens at once with the statement's message, written
  /// here (no PDF is made for it).
  private func share(_ statement: CtStatement) {
    let own = data.contact.str("phone")
    let message = CtStatementMessage.text(
      statement, company: data.company, contact: data.contact, language: languageBinding.wrappedValue)
    if let url = DcSend.whatsappURL(own.isEmpty ? primaryPhone : own, message) { UIApplication.shared.open(url) }
  }

  /// `statementLanguageFor(client, company.language)`, unless another was picked.
  private var languageBinding: Binding<String> {
    Binding(
      get: {
        if let language { return language }
        let pick = data.contact.text("language") ?? data.company?.text("language") ?? ""
        return ["ar", "en", "ar-en"].contains(pick) ? pick : "ar-en"
      },
      set: { language = $0 })
  }

  private var languages: [SelectOption<String>] {
    [
      SelectOption("ar-en", t("Arabic and English")), SelectOption("ar", t("Arabic")),
      SelectOption("en", t("English")),
    ]
  }

  /// The main contact's phone, when the client has none of its own.
  private var primaryPhone: String {
    data.contact.list("contacts").first { $0.flag("primary") }?.str("phone") ?? ""
  }

  /// The statement's PDF, made by the web's own code (PDFRenderer).
  private func render(
    _ key: String, range: CtRange, currency: String,
    then: @escaping @MainActor (PDFRenderer.Made) -> Void
  ) {
    guard busy == nil else { return }
    busy = key
    let model = self.model
    let data = self.data
    let language = languageBinding.wrappedValue
    Task { @MainActor in
      defer { busy = nil }
      do {
        let result = try await PDFRenderer.shared.statement(
          side: data.copy.side == .vendor ? "vendor" : "customer", documents: data.docs, payments: data.allPayments,
          from: range.from, to: range.to, currency: currency, company: model.one.company ?? .null,
          client: data.contact, language: language)
        then(result.made)
      } catch {
        model.toast = Toast(kind: .error, message: DcPdf.message(error))
      }
    }
  }

  /// `statementCsv`: the lines with the balance brought forward and the closing balance.
  private func csv(_ statement: CtStatement) -> CsvExport {
    let p = statement.precision
    let format = data.format
    let fixed = { (minor: Int64) in String(format: "%.\(p)f", Double(minor) / pow(10, Double(p))) }
    let amount = { (minor: Int64) -> CsvValue in minor == 0 ? .text("") : .text(fixed(minor)) }
    let balance = { (minor: Int64) -> CsvValue in .text(fixed(minor)) }
    let date = { (value: String?) -> CsvValue in .text(format.date(value)) }
    let headers = [t("Date"), t("Description"), t("Reference"), t("Due date"), t("Debit"), t("Credit"), t("Balance")]
    var rows: [[CsvValue]] = [
      [date(statement.from), .text(t("Balance brought forward")), "", "", "", "", balance(statement.opening)]
    ]
    for entry in statement.entries {
      let label = "\(Self.kindLabel(entry, side: data.copy.side, format: format)) \(entry.number)"
      rows.append([
        date(entry.date), .text(label), .text(entry.reference), date(entry.dueDate), amount(entry.debit),
        amount(entry.credit), balance(entry.balance),
      ])
    }
    rows.append([
      date(statement.to), .text(t("Closing balance")), "", "", balance(statement.debits), balance(statement.credits),
      balance(statement.closing),
    ])
    let number = data.contact.str("number").filter { $0.isASCII && ($0.isLetter || $0.isNumber || "_.-".contains($0)) }
    let id = number.isEmpty ? String(data.contact.rid.prefix(8)) : number
    return CsvExport(name: "Statement \(id) \(statement.from) to \(statement.to)", headers: headers, rows: rows)
  }

  private var periods: [SegmentOption<String>] {
    [
      SegmentOption("this-month", t("This month")),
      SegmentOption("last-month", t("Last month")),
      SegmentOption("this-quarter", t("This quarter")),
      SegmentOption("this-year", t("This year")),
      SegmentOption("custom", t("Custom")),
    ]
  }

  /// `statementRange(period, today, custom)`: a custom period keeps the dates given, the earlier first.
  private var currentRange: CtRange {
    guard period == "custom" else { return CtStatements.range(period, today: data.today) }
    let month = CtStatements.range("this-month", today: data.today)
    let from = customFrom.isEmpty ? month.from : customFrom
    let to = customTo.isEmpty ? month.to : customTo
    return from <= to ? CtRange(from: from, to: to) : CtRange(from: to, to: from)
  }

  private func customBinding(_ side: KeyPath<CtRange, String>) -> Binding<String> {
    let month = CtStatements.range("this-month", today: data.today)
    let from = side == \CtRange.from
    return Binding(
      get: { from ? (customFrom.isEmpty ? month.from : customFrom) : (customTo.isEmpty ? month.to : customTo) },
      set: { value in
        // A required date: cleared, it keeps the last one.
        guard !value.isEmpty else { return }
        if from { customFrom = value } else { customTo = value }
      })
  }

  /// The contact's own currency first, then the others its documents are in.
  private var currencies: [String] {
    let own = data.contact.text("currency") ?? data.companyCurrency
    let used = Set(data.docs.filter(CtStatements.counted).map { $0.str("currency") }).filter { !$0.isEmpty && $0 != own }
    return [own] + used.sorted()
  }

  private func lines(_ statement: CtStatement, money: @escaping (Int64) -> String) -> some View {
    Card {
      CtStatementEdge(label: t("Balance brought forward"), value: money(statement.opening), strong: false)
      if statement.entries.isEmpty {
        CtEmptyText(t("No transactions in this period."), centered: true)
      } else {
        ForEach(statement.entries) { entry in
          entryRow(entry, money: money)
        }
      }
      CtStatementEdge(label: t("Closing balance"), value: money(statement.closing), strong: true)
    }
  }

  private func entryRow(_ entry: CtEntry, money: (Int64) -> String) -> some View {
    let route = self.route(of: entry)
    let reference = entry.chequeNumber.map { number in
      [number, CtCheques.bankName(entry.chequeBank ?? "")].filter { !$0.isEmpty }.joined(separator: " · ")
    } ?? entry.reference
    let muted = entry.kind == "retention" || entry.voided || entry.kind == "release_undone"
    return CtListRow(
      title: "\(CtStatementPanel.kindLabel(entry, side: data.copy.side, format: data.format)) \(entry.number)",
      subtitle: [data.format.date(entry.date), reference].filter { !$0.isEmpty }.joined(separator: " · "),
      amount: money(entry.debit != 0 ? entry.debit : -entry.credit), amountCaption: money(entry.balance),
      amountMuted: muted, amountTone: entry.amount < 0 && !muted ? .emerald(700) : nil
    ) {
      if entry.voided { Badge(t("Returned"), tone: .red) }
    } action: {
      if let route { router.push(route) }
    }
  }

  /// The payment or document a line opens.
  private func route(of entry: CtEntry) -> Route? {
    if let id = entry.paymentId { return .payment(data.copy.paymentDirection, id: id) }
    guard let id = entry.documentId, let doc = data.docs.first(where: { $0.rid == id }) else { return nil }
    return data.route(of: doc)
  }

  private func chequesCard(_ statement: CtStatement, money: @escaping (Int64) -> String) -> some View {
    CtRowsCard(
      data.kind == .vendor ? t("Cheques not yet presented") : t("Cheques not yet cleared"),
      description: t("They are in the payments above and count once the bank clears them.")
    ) {
      ForEach(statement.cheques) { cheque in
        ListRow(
          title: t("Cheque {number}", ["number": cheque.chequeNumber]),
          subtitle: [CtCheques.bankName(cheque.bank), data.format.date(cheque.date)].filter { !$0.isEmpty }
            .joined(separator: " · "),
          amount: money(cheque.amount)
        ) {
          Badge(status: StatusMeta.cheque(cheque.status))
        } action: {
          router.push(.payment(data.copy.paymentDirection, id: cheque.id))
        }
      }
    }
  }

  /// What a statement line is, without its number (`entryKindLabel`).
  static func kindLabel(_ entry: CtEntry, side: CtSide, format: CompanyFormat) -> String {
    switch entry.kind {
    case "payment":
      return side == .vendor ? t("Payment made") : t("Payment received")
    case "payment_void":
      switch entry.voidKind {
      case "returned": return t("Cheque returned")
      case "cancelled": return t("Cheque cancelled")
      default: return t("Payment voided")
      }
    case "invoice": return t("Invoice")
    case "bill": return t("Bill")
    case "opening": return t("Opening balance")
    case "credit": return t("Credit note")
    case "vendor_credit": return t("Vendor credit")
    case "retention":
      guard let percent = entry.percent, percent != 0 else { return t("Retention held") }
      return "\(t("Retention held")) (\(format.percent(percent)))"
    case "release": return t("Retention released")
    case "release_undone": return t("Retention release undone")
    default: return entry.kind
    }
  }
}

/// The first and last line of a statement: slate-50, the balance at the end.
struct CtStatementEdge: View {
  let label: String
  let value: String
  let strong: Bool
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 12) {
      Text(label)
        .font(.web(14, strong ? .semibold : .medium))
        .foregroundStyle(strong ? palette.slate(900) : palette.slate(700))
      Spacer(minLength: 8)
      Text(value)
        .font(.web(14, .semibold, tabular: true))
        .foregroundStyle(palette.slate(900))
        .environment(\.layoutDirection, .leftToRight)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity)
    .background(palette.slate(50))
    .overlay(alignment: .top) {
      if strong { Rectangle().fill(palette.slate(100)).frame(height: 1) }
    }
  }
}

/// "Aging on {date}": what is still owed by days past due, and the total.
struct CtStatementAging: View {
  let statement: CtStatement
  let today: String
  let format: CompanyFormat
  let money: (Int64) -> String
  @Environment(\.palette) private var palette

  var body: some View {
    let labels = [t("Not yet due"), t("1 to 30 days"), t("31 to 60 days"), t("61 to 90 days"), t("Over 90 days")]
    Card {
      CardHeader(t("Aging on {date}", ["date": format.date(statement.to)]))
      VStack(alignment: .leading, spacing: 8) {
        LazyVGrid(
          columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], alignment: .leading,
          spacing: 8
        ) {
          ForEach(0..<5, id: \.self) { index in
            cell(labels[index], money(statement.buckets[index]), danger: index > 0 && statement.buckets[index] > 0)
          }
          cell(t("Total"), money(statement.buckets.reduce(0, +)), danger: false, highlight: true)
        }
        if statement.unapplied != 0 {
          Text(t("Less credits not yet applied: {amount}", ["amount": money(statement.unapplied)]))
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
        }
      }
      .padding(16)
    }
  }

  private func cell(_ label: String, _ value: String, danger: Bool, highlight: Bool = false) -> some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous)
    return VStack(alignment: .leading, spacing: 2) {
      Text(label)
        .font(.web(12))
        .foregroundStyle(highlight ? palette.primary(700) : palette.slate(500))
      Text(value)
        .font(.web(14, .semibold, tabular: true))
        .foregroundStyle(valueColor(danger: danger, highlight: highlight))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .environment(\.layoutDirection, .leftToRight)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(highlight ? palette.primary(50) : palette.surface, in: shape)
    .border(highlight ? palette.primary(200) : palette.slate(200), in: shape)
  }

  private func valueColor(danger: Bool, highlight: Bool) -> Color {
    if highlight { return palette.primary(800) }
    return danger ? palette[.red(600)] : palette.slate(900)
  }
}

// MARK: Retentions

/// A contact's retentions: the rate and where it stands, what is held back,
/// the clearance certificates and what was released.
struct CtRetentionPanel: View {
  let data: CtContactData
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var sheet: CtRetentionSheet?
  @State private var confirm: AwConfirm?

  /// Releases, undoing them and the certificates change with the books.
  private var canEdit: Bool { DcWrite.documents && DcWrite.edits(model) }

  var body: some View {
    let retained = self.retained
    let held = retained.filter { CtContacts.heldRetention($0) > 0 }
    let certificates = data.contact.list("clearanceCertificates")
    let releases = self.releases(retained)
    VStack(alignment: .leading, spacing: 16) {
      settings(certificates)
      CtRowsCard(
        t("Held back"),
        description: held.isEmpty ? nil : t("Total held: {amount}", ["amount": totals(held)])
      ) {
        if canEdit && held.count > 1 {
          WebButton(t("Release all"), size: .sm) { sheet = .release(held) }
        }
      } rows: {
        if held.isEmpty {
          WebEmptyState(
            title: t("Nothing is held back"),
            description: data.kind == .vendor
              ? t("Retentions on bills show here until you release them.")
              : t("Retentions on invoices show here until they are released."))
        } else {
          ForEach(held.map(Rec.init)) { record in
            heldRow(record.raw)
          }
        }
      }
      CtRowsCard(
        t("Clearance certificates"),
        description: data.kind == .vendor
          ? t("Certificates this vendor gave you. While one is valid, new bills hold nothing back.")
          : t("Certificates you gave this client. While one is valid, new invoices hold nothing back.")
      ) {
        if canEdit {
          WebButton(t("Add"), icon: .plus, variant: .outline, size: .sm) { sheet = .certificate(nil) }
        }
      } rows: {
        if certificates.isEmpty {
          CtEmptyText(t("No certificates yet."))
        } else {
          ForEach(Array(certificates.enumerated()), id: \.offset) { _, certificate in
            certificateRow(certificate)
          }
        }
      }
      if !releases.isEmpty {
        CtRowsCard(t("Released")) {
          ForEach(releases) { release in
            releaseRow(release)
          }
        }
      }
    }
    .sheet(item: $sheet) { which in
      Group {
        switch which {
        case .certificate(let certificate):
          CtCertificateSheet(clientId: data.contact.rid, certificate: certificate) { sheet = nil }
            .presentationDetents([.large])
        case .release(let docs):
          CtReleaseSheet(client: data.contact, docs: docs) { sheet = nil }
            .presentationDetents([.medium, .large])
        }
      }
      .ownPage()
    }
    .awConfirm($confirm)
  }

  private func undo(_ item: CtRelease) {
    let docId = item.doc.rid
    let releaseId = item.release.rid
    let number = item.doc.str("number")
    confirm = AwConfirm(
      title: t("Undo this release?"),
      description: t("A reversing entry holds the amount back again. The release stays in the history."),
      confirmLabel: t("Undo release")
    ) {
      Task {
        let words = Localization.translator
        do {
          try await model.one.write { ctx in
            try DcRetention.undo(ctx, documentId: docId, releaseId: releaseId, tr: words)
          }
          model.toast = Toast(kind: .success, message: t("Retention release on {number} undone", ["number": number]))
        } catch {
          DcWrite.fail(model, error)
        }
      }
    }
  }

  private func remove(_ certificate: JSONValue) {
    let clientId = data.contact.rid
    let id = certificate.rid
    let number = certificate.str("number")
    confirm = AwConfirm(
      title: t("Remove certificate {number}?", ["number": number]),
      description: t("Releases made with it keep its number."), confirmLabel: t("Remove"), danger: true
    ) {
      Task {
        do {
          try await model.one.write { ctx in DcRetention.removeCertificate(ctx, clientId: clientId, certificateId: id) }
          model.toast = Toast(kind: .success, message: t("Clearance certificate {number} removed", ["number": number]))
        } catch {
          DcWrite.fail(model, error)
        }
      }
    }
  }

  /// Invoices (or bills) that held a retention back, oldest first.
  private var retained: [JSONValue] {
    data.docs
      .filter { doc in
        doc.str("type") == data.copy.docType && CtContacts.isPosted(doc) && (doc.obj("totals")?.num("retention") ?? 0) > 0
      }
      .sorted { $0.str("issueDate") < $1.str("issueDate") }
  }

  private func releases(_ docs: [JSONValue]) -> [CtRelease] {
    var found: [CtRelease] = []
    for doc in docs {
      for release in doc.list("retentionReleases") {
        found.append(CtRelease(doc: doc, release: release))
      }
    }
    return found.sorted { $0.release.str("date") > $1.release.str("date") }
  }

  /// What is held, per currency: "KD 120.000 + USD 40.00".
  private func totals(_ held: [JSONValue]) -> String {
    var sums: [String: Double] = [:]
    var order: [String] = []
    for doc in held {
      let currency = doc.text("currency") ?? data.companyCurrency
      if sums[currency] == nil { order.append(currency) }
      sums[currency, default: 0] += CtContacts.heldRetention(doc)
    }
    return order.map { data.format.money(sums[$0] ?? 0, $0) }.joined(separator: " + ")
  }

  private func settings(_ certificates: [JSONValue]) -> some View {
    let percent = data.retention
    let kind = data.contact.text("retentionKind")
    let title =
      percent > 0
      ? t("{kind} of {percent}", ["kind": CtContacts.retentionKindLabel(kind), "percent": data.format.percent(percent)])
      : (data.kind == .vendor ? t("You hold nothing back from this vendor.") : t("This client holds nothing back."))
    let hint =
      percent > 0
      ? (kind == "contract"
        ? t("Held until handover of the work.") : t("Held until the Ministry of Finance clearance certificate is shown."))
      : t("Set a retention when the contract or the law asks for one.")
    let status = statusMeta(kind: kind, certificates: certificates)
    return Card {
      HStack(alignment: .top, spacing: 12) {
        IconView(.shieldCheck, size: 20)
          .foregroundStyle(palette[.violet(600)])
          .padding(.top, 1)
        VStack(alignment: .leading, spacing: 4) {
          Text(title)
            .font(.web(14, .medium))
            .foregroundStyle(palette.slate(900))
          Text(hint)
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
          if percent > 0 {
            Badge(status: status).padding(.top, 4)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if canEdit {
          WebButton(t("Edit"), icon: .pencil, variant: .outline, size: .sm) {
            router.push(.editContact(data.kind, id: data.contact.rid))
          }
        }
      }
      .padding(16)
    }
  }

  /// Where a retention stands (`retentionStatus`).
  private func statusMeta(kind: String?, certificates: [JSONValue]) -> StatusMeta {
    if kind == "contract" { return StatusMeta(label: "Waiting for handover", tone: .blue) }
    if certificates.contains(where: { CtRetentionPanel.validOn($0, data.today) }) {
      return StatusMeta(label: "Certificate on file", tone: .green)
    }
    return certificates.isEmpty
      ? StatusMeta(label: "Waiting for certificate", tone: .amber) : StatusMeta(label: "Certificate expired", tone: .red)
  }

  /// A certificate covers a date: issued on or before it and not expired.
  static func validOn(_ certificate: JSONValue, _ date: String) -> Bool {
    guard let issued = certificate.text("issueDate"), issued <= date else { return false }
    guard let expiry = certificate.text("expiryDate") else { return true }
    return expiry >= date
  }

  private func heldRow(_ doc: JSONValue) -> some View {
    let days = ISODates.daysBetween(doc.str("issueDate"), data.today) ?? 0
    // `doc.retentionPercent ? fmt.percent(…) : ''`: none at 0%.
    let rate = doc.number("retentionPercent") ?? 0
    let percent = rate != 0 && !rate.isNaN ? data.format.percent(rate) : ""
    let kind = CtContacts.retentionKindLabel(doc.text("retentionKind") ?? data.contact.text("retentionKind"))
    let age = days > 0 ? tp(days, "{count} day", "{count} days") : t("Today")
    let route = data.route(of: doc)
    return VStack(alignment: .leading, spacing: 0) {
      ListRow(
        title: doc.str("number"),
        subtitle: [data.format.date(doc.text("issueDate")), age, percent, kind].filter { !$0.isEmpty }
          .joined(separator: " · "),
        amount: data.format.money(CtContacts.heldRetention(doc), doc.text("currency")),
        action: {
          if let route { router.push(route) }
        })
      if canEdit {
        WebButton(t("Release"), variant: .outline, size: .sm) { sheet = .release([doc]) }
          .padding(.horizontal, 16)
          .padding(.bottom, 12)
          .frame(maxWidth: .infinity, alignment: .trailing)
      }
    }
  }

  private func certificateRow(_ certificate: JSONValue) -> some View {
    let valid = CtRetentionPanel.validOn(certificate, data.today)
    let notYet = certificate.str("issueDate") > data.today
    let dates =
      certificate.text("expiryDate").map { expiry in
        t("{from} to {to}", ["from": data.format.date(certificate.text("issueDate")), "to": data.format.date(expiry)])
      } ?? t("Issued {date}", ["date": data.format.date(certificate.text("issueDate"))])
    let line = [dates, certificate.str("notes")].filter { !$0.isEmpty }.joined(separator: " · ")
    let scan = model.one.records(.attachments).first { $0.str("ownerId") == certificate.rid }
    return VStack(alignment: .leading, spacing: 0) {
      CtListRow(
        title: certificate.str("number"), subtitle: line,
        badges: {
          if valid {
            Badge(t("Valid"), tone: .green)
          } else if notYet {
            Badge(t("Not valid yet"), tone: .amber)
          } else {
            Badge(t("Expired"), tone: .red)
          }
        })
      if scan != nil || canEdit {
        HStack(spacing: 4) {
          if let scan {
            WebButton(t("Scan"), icon: .paperclip, variant: .ghost, size: .sm) { model.openFile(scan) }
          }
          Spacer(minLength: 0)
          if canEdit {
            WebButton(
              icon: .pencil, label: t("Edit certificate {number}", ["number": certificate.str("number")]),
              variant: .ghost, size: .iconSmall
            ) { sheet = .certificate(certificate) }
            WebButton(
              icon: .trash2, label: t("Remove certificate {number}", ["number": certificate.str("number")]),
              variant: .ghost, size: .iconSmall
            ) { remove(certificate) }
          }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
      }
    }
  }

  private func releaseRow(_ item: CtRelease) -> some View {
    let release = item.release
    let reference = release.str("reference")
    let basis =
      release.str("basis") == "certificate"
      ? t("Certificate {number}", ["number": reference]) : (reference.isEmpty ? t("Handover") : reference)
    let undone = release.text("reversedOn")
    return VStack(alignment: .leading, spacing: 0) {
      CtListRow(
        title: item.doc.str("number"),
        subtitle: [data.format.date(release.text("date")), basis].joined(separator: " · "),
        amount: data.format.money(release.num("amount"), item.doc.text("currency")), amountMuted: undone != nil,
        amountStruck: undone != nil,
        badges: {
          if let undone { Badge(t("Undone {date}", ["date": data.format.date(undone)]), tone: .slate) }
        })
      if undone == nil && canEdit {
        WebButton(t("Undo"), variant: .ghost, size: .sm) { undo(item) }
          .padding(.horizontal, 12)
          .padding(.bottom, 8)
          .frame(maxWidth: .infinity, alignment: .trailing)
      }
    }
  }
}

/// A retention released on one of the documents.
struct CtRelease: Identifiable {
  let doc: JSONValue
  let release: JSONValue
  var id: String { "\(doc.rid)-\(release.rid)" }
}

/// The WhatsApp message of a statement (`statementMessage` of
/// statements/export.ts): in Arabic, English or both, the company and the
/// contact, the period, what is due (or in credit), retention held, cheques
/// not yet cleared and the note asking them to check it.
enum CtStatementMessage {
  /// The words of `STATEMENT_WORDS` the message uses.
  private struct Words: Sendable {
    let title: String
    let period: String
    let balanceDue: String
    let inCredit: String
    let retentionHeld: String
    let cheques: String
    let note: String
  }

  private static let englishWords = Words(
    title: "Statement of account", period: "Period", balanceDue: "Balance due", inCredit: "In credit",
    retentionHeld: "Retention held, not yet due", cheques: "Cheques not yet cleared",
    note:
      "Please check this statement and tell us of any difference within 15 days; otherwise the balance is taken as agreed."
  )

  private static let arabicWords = Words(
    title: "كشف حساب", period: "الفترة", balanceDue: "الرصيد المستحق", inCredit: "رصيد دائن",
    retentionHeld: "محتجزات غير مستحقة بعد", cheques: "شيكات لم تُحصَّل بعد",
    note: "يرجى مراجعة هذا الكشف وإبلاغنا بأي ملاحظات خلال 15 يوماً من تاريخه، وإلا اعتُبر الرصيد صحيحاً."
  )

  /// `language`: "ar", "en", or both ("ar-en"), the Arabic first.
  static func text(_ statement: CtStatement, company: JSONValue?, contact: JSONValue, language: String) -> String {
    if language == "ar" { return part(statement, company: company, contact: contact, arabic: true) }
    if language == "en" { return part(statement, company: company, contact: contact, arabic: false) }
    let ar = part(statement, company: company, contact: contact, arabic: true)
    let en = part(statement, company: company, contact: contact, arabic: false)
    return "\(ar)\n\n\(en)"
  }

  private static func part(_ statement: CtStatement, company: JSONValue?, contact: JSONValue, arabic: Bool) -> String {
    let words = arabic ? arabicWords : englishWords
    let companyLocale = company?.str("locale") ?? ""
    let locale = arabic ? FormatLocale.arabicKuwait : FormatLocale(companyLocale.isEmpty ? "en-KW" : companyLocale)
    let display = Format.CurrencyDisplay(rawValue: company?.str("currencyDisplay") ?? "") ?? .local
    let dateFormat = Format.DateFormat(company?.text("dateFormat") ?? "dd/MM/yyyy")
    let money = { (minor: Int64) in
      Format.money(
        Money.fromMinor(minor, statement.precision), currency: statement.currency, locale: locale, display: display)
    }
    let date = { (value: String) in Format.date(value, format: dateFormat, locale: locale) }
    let companyName = name(company ?? .null, arabic: arabic)
    let due = statement.closing < 0 ? words.inCredit : words.balanceDue
    let lines: [String] = [
      "\(words.title) – \(companyName)",
      name(contact, arabic: arabic),
      "\(words.period): \(date(statement.from)) – \(date(statement.to))",
      "\(due): \(money(abs(statement.closing)))",
      statement.retentionHeld != 0 ? "\(words.retentionHeld): \(money(statement.retentionHeld))" : "",
      statement.chequesTotal != 0 ? "\(words.cheques): \(money(statement.chequesTotal))" : "",
      words.note,
    ]
    return lines.filter { !$0.isEmpty }.joined(separator: "\n")
  }

  /// The Arabic name in Arabic when there is one, else the name.
  private static func name(_ record: JSONValue, arabic: Bool) -> String {
    arabic && record.text("nameAr") != nil ? record.str("nameAr") : record.str("name")
  }
}
