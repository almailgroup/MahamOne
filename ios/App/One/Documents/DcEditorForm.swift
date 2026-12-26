import MahamKit
import SwiftUI
import UIKit

// The editor's fields, lines, totals and notes. The document stays the raw
// record the web stores; every field reads and writes it in place.

extension Binding where Value == JSONValue {
  /// A text field of the record.
  func dcString(_ key: String) -> Binding<String> {
    Binding<String>(
      get: { wrappedValue.str(key) },
      set: { text in
        var record = wrappedValue
        record.set(key, .string(text))
        wrappedValue = record
      })
  }

  /// A number field of the record (0 when missing).
  func dcDouble(_ key: String) -> Binding<Double> {
    Binding<Double>(
      get: { wrappedValue.num(key) },
      set: { number in
        var record = wrappedValue
        record.set(key, .number(number))
        wrappedValue = record
      })
  }

  /// A date field of the record: "" is null (no date).
  func dcDate(_ key: String) -> Binding<String> {
    Binding<String>(
      get: { wrappedValue.str(key) },
      set: { date in
        var record = wrappedValue
        record.set(key, date.isEmpty ? JSONValue.null : JSONValue.string(date))
        wrappedValue = record
      })
  }

  /// A yes/no field of the record.
  func dcBool(_ key: String) -> Binding<Bool> {
    Binding<Bool>(
      get: { wrappedValue.flag(key) },
      set: { on in
        var record = wrappedValue
        record.set(key, .bool(on))
        wrappedValue = record
      })
  }

  /// A line of the document, by its id.
  func dcLine(_ id: String) -> Binding<JSONValue> {
    Binding<JSONValue>(
      get: { wrappedValue.list("items").first { $0.rid == id } ?? .null },
      set: { line in
        var record = wrappedValue
        record.set("items", .array(record.list("items").map { $0.rid == id ? line : $0 }))
        wrappedValue = record
      })
  }
}

/// A row of a list with its place, for `ForEach`.
struct DcIndexed: Identifiable {
  let index: Int
  let record: JSONValue
  var id: String { record.rid.isEmpty ? "#\(index)" : record.rid }

  static func list(_ records: [JSONValue]) -> [DcIndexed] {
    records.enumerated().map { DcIndexed(index: $0.offset, record: $0.element) }
  }
}

/// The picker options the editor shows.
@MainActor
enum DcOptions {
  private static var currencyCache: [String: [SelectOption<String>]] = [:]

  /// Every currency, the common ones first (`CurrencySelect`).
  static func currencies() -> [SelectOption<String>] {
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    if let cached = currencyCache[language] { return cached }
    let options = Geo.currencyOptions(locale: language).map { SelectOption($0.value, $0.label) }
    currencyCache[language] = options
    return options
  }

  /// The same, made ready in the background: naming every currency holds the first form opened.
  static func prepare() async {
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    guard currencyCache[language] == nil else { return }
    let named = await Task.detached(priority: .utility) { Geo.currencyOptions(locale: language) }.value
    if currencyCache[language] == nil { currencyCache[language] = named.map { SelectOption($0.value, $0.label) } }
  }

  /// `contactOption`: the name in the reader's language, the other name, email and city under it.
  static func contact(_ contact: JSONValue) -> ComboOption {
    let name = localName(contact)
    let other = name == contact.str("name") ? contact.str("nameAr") : contact.str("name")
    let primary = contact.list("contacts").first { $0.flag("primary") }?.text("email")
    let email = primary ?? contact.str("email")
    let city = contact.obj("address")?.str("city") ?? ""
    return ComboOption(
      value: contact.rid, label: name,
      detail: [other, email, city].filter { !$0.isEmpty }.joined(separator: " · "),
      keywords: [contact.str("number"), contact.str("name"), contact.str("nameAr")].filter { !$0.isEmpty }
        .joined(separator: " "))
  }

  /// The clients (or vendors) to pick from: active ones of the kind, and the one chosen.
  static func contacts(_ one: OneData, purchase: Bool, chosen: String) -> [ComboOption] {
    // Worked out once while the records stay as they are, not at each keystroke in the form.
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    return one.memo("dc.contacts|\(purchase)|\(chosen)|\(language)") {
      one.records(.clients)
        .filter { contact in
          let kind = purchase ? contact.flag("isVendor") : contact["isCustomer"]?.bool != false
          return (kind && !contact.flag("archived")) || contact.rid == chosen
        }
        .map { contact($0) }
        .sorted { $0.label.localizedCompare($1.label) == .orderedAscending }
    }
  }

  /// The items to pick a line from: active ones, with their code and price.
  static func products(_ one: OneData, format: CompanyFormat, purchase: Bool) -> [ComboOption] {
    // Worked out once while the records stay as they are, not at each keystroke in the form.
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    return one.memo("dc.products|\(purchase)|\(language)") { productOptions(one, format: format, purchase: purchase) }
  }

  private static func productOptions(_ one: OneData, format: CompanyFormat, purchase: Bool) -> [ComboOption] {
    one.records(.products)
      .filter { !$0.flag("archived") }
      .map { product in
        let price = purchase ? product.num("costPrice") : product.num("unitPrice")
        let detail = [product.str("sku"), format.money(price)].filter { !$0.isEmpty }.joined(separator: " · ")
        return ComboOption(
          value: product.rid, label: localName(product), detail: detail,
          keywords: [
            product.str("name"), product.str("nameAr"), product.str("sku"), product.str("barcode"),
            product.str("description"),
          ].joined(separator: " "))
      }
      .sorted { $0.label.localizedCompare($1.label) == .orderedAscending }
  }

  /// The company's tax rates, not archived.
  static func taxRates(_ one: OneData) -> [JSONValue] {
    let companyId = one.companyId ?? ""
    return one.records(.taxRates).filter { $0.str("companyId") == companyId && !$0.flag("archived") }
  }

  /// The accounts a bill line, an expense or a bank line can be booked to
  /// (`categoryOptions`): every cost (direct costs and depreciation too) and
  /// things bought, never an account the app manages itself.
  static func categories(_ one: OneData, keep: [String]) -> [ComboOption] {
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    return one.memo("dc.categories|\(keep.joined(separator: ","))|\(language)") { categoryOptions(one, keep: keep) }
  }

  private static func categoryOptions(_ one: OneData, keep: [String]) -> [ComboOption] {
    one.records(.accounts)
      .filter { account in (isPurchaseCategory(account) && !account.flag("archived")) || keep.contains(account.rid) }
      .sorted { $0.str("code").localizedStandardCompare($1.str("code")) == .orderedAscending }
      .map { account in
        // Either name and the type find the account, whatever the interface language.
        let type = AcAccountTypes.label(account.str("type"))
        return ComboOption(
          value: account.rid, label: "\(account.str("code")) \(localName(account))",
          keywords: "\(account.str("code")) \(account.str("name")) \(account.str("nameAr")) \(type) \(t(type))")
      }
  }

  /// `isPurchaseCategory` (src/lib/accounting/account-types.ts).
  nonisolated static func isPurchaseCategory(_ account: JSONValue) -> Bool {
    let managed: Set<String> = [
      "receivable", "payable", "bank", "cash", "credit_card", "output_tax", "input_tax", "tax_settlement",
      "retained_earnings", "opening_balance",
    ]
    if let role = account.text("role"), managed.contains(role) { return false }
    let type = account.str("type")
    if type.hasPrefix("expense") { return true }
    return type.hasPrefix("asset") && type != "asset_cash" && type != "asset_receivable"
  }
}

struct DcEditorForm: View {
  let type: DocType
  let isNew: Bool
  @Binding var doc: JSONValue
  @Binding var errors: [String: String]
  /// A purchase's files, saved with it (`useDraftAttachments(doc.id)`).
  @Binding var files: DcFileChanges
  let numberHint: String
  let defaultTaxes: [JSONValue]
  let saving: String?
  let sendsForApproval: Bool
  let onContact: (String) -> Void
  let onNewContact: (String) -> Void
  let onCancel: () -> Void
  let onSave: (String) -> Void
  @Environment(AppModel.self) private var model
  /// Whether the cards under the lines are drawn. On a phone they are below the fold and come once
  /// the page has slid in: their text boxes would hold the tap that opened the form. Saving and its
  /// checks read the document, never the cards, and what a check points at is in the first two.
  @State private var whole = DcEditorForm.wholeAtOnce

  /// An iPad has room for more of the form as it opens: no card comes in under the eye there.
  private static var wholeAtOnce: Bool {
    #if DEBUG
      // Preview mode's screenshots of what is below the fold.
      if PreviewMode.isOn, PreviewMode.options.scroll != nil { return true }
    #endif
    return UIDevice.current.userInterfaceIdiom != .phone
  }

  var body: some View {
    let one = model.one
    let contact = one.record(.clients, doc.str("clientId"))
    let exempt = DcCalc.documentTaxExempt(doc, contact: contact)
    let result = DcCalc.computeDocument(doc, paid: doc.obj("totals")?.num("paid") ?? 0, taxExempt: exempt)
    WebPage(spacing: 16) {
      PageHeader(title, breadcrumb: t(type.plural), onBreadcrumb: onCancel)
      DcHeaderCard(
        type: type, isNew: isNew, doc: $doc, errors: $errors, numberHint: numberHint, onContact: onContact,
        onNewContact: onNewContact)
      DcLinesCard(type: type, doc: $doc, errors: $errors, result: result, defaultTaxes: defaultTaxes)
      if whole {
        if type.priced {
          DcTotalsCard(
            type: type, doc: $doc, result: result, defaultTaxes: defaultTaxes, contact: contact, exempt: exempt)
        }
        if type.isPurchase {
          DcPurchaseFilesCard(type: type, ownerId: doc.rid, files: $files)
        }
        DcNotesCard(type: type, isNew: isNew, doc: $doc)
        if !type.isPurchase {
          DcDesignCard(type: type, isNew: isNew, doc: $doc)
        }
      }
    }
    .stickyActions { actions }
    .task {
      guard !whole else { return }
      try? await Task.sleep(for: .milliseconds(400))
      whole = true
    }
  }

  private var title: String {
    isNew
      ? t(type.newLabel)
      : t("Edit {document} {number}", ["document": DcWrite.noun(type), "number": doc.str("number")])
  }

  /// Sales orders are confirmed rather than sent; delivery notes are marked as delivered from their page.
  private var sendLabel: String? {
    switch type {
    case .salesOrder: t("Save and confirm")
    case .deliveryNote: nil
    default: t("Save and mark as sent")
    }
  }

  @ViewBuilder
  private var actions: some View {
    WebButton(t("Cancel"), variant: .ghost) { onCancel() }
    if sendsForApproval {
      WebButton(t("Send for approval"), icon: .send, loading: saving == "save") { onSave("save") }
    } else if type.isPurchase {
      if doc.str("status") == "draft" {
        WebButton(t("Save as draft"), variant: .outline, loading: saving == "draft") { onSave("draft") }
      }
      WebButton(t("Save"), loading: saving == "open") { onSave("open") }
    } else {
      if doc.str("status") == "draft", let label = sendLabel {
        WebButton(label, variant: .outline, loading: saving == "sent") { onSave("sent") }
      }
      WebButton(t("Save and download PDF"), icon: .fileText, variant: .outline, loading: saving == "download") {
        onSave("download")
      }
      WebButton(t("Save"), icon: .save, loading: saving == "save") { onSave("save") }
    }
  }
}

// MARK: The design

/// This document's own template and colour (the editor's `templateSelect` and
/// `accentPicker`), over its type's design (Templates) or the company's.
/// The bill editor's Attachments card: the bill's files and those picked
/// now, kept until the document saves.
struct DcPurchaseFilesCard: View {
  let type: DocType
  let ownerId: String
  @Binding var files: DcFileChanges
  @Environment(AppModel.self) private var model

  var body: some View {
    let stored = model.one.records(.attachments).filter { file in
      file.str("ownerId") == ownerId && !files.removed.contains(file.rid)
    }
    Card {
      CardHeader(
        t("Attachments"),
        description: type == .bill
          ? t("A photo or PDF of the bill you received.")
          : type == .vendorCredit
            ? t("A photo or PDF of the credit note you received.") : t("Quotes or other files for this order."))
      CardBody {
        DcDraftAttachmentList(
          files: $files.added, editable: OneData.canWrite(.attachments) && DcWrite.edits(model), stored: stored,
          onRemoveStored: { id in files.removed.append(id) })
      }
    }
  }
}

struct DcDesignCard: View {
  let type: DocType
  var isNew = false
  @Binding var doc: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var previewing = false

  var body: some View {
    let branding = model.one.company?.obj("branding")
    // `typeDesign`, `typeTemplate`, `typeAccent` (src/pdf/template-resolve.ts).
    let own = branding?.obj("byType")?.obj(type.rawValue)
    let typeTemplate = own?.text("templateId") ?? branding?.text("templateId") ?? SuTemplate.defaultId
    let typeAccent = own?.text("accentColor") ?? branding?.text("accentColor") ?? ""
    let defaultName = SuTemplate.all.first { $0.id == typeTemplate }?.name ?? SuTemplate.all[0].name
    let accent = doc.text("accentColor") ?? typeAccent
    Card {
      CardBody {
        // The web's live preview beside the editor: on a phone, the document as it stands, on demand.
        WebButton(t("Preview"), icon: .eye, variant: .outline, loading: previewing) { Task { await preview() } }
        MoreFields(t("Template and colour"), folds: isNew) {
          Field(t("Template")) {
            Select(
              selection: Binding(
                get: { doc.text("templateId") ?? "" },
                set: { doc.set("templateId", $0.isEmpty ? .null : .string($0)) }),
              options: [SelectOption("", t("Default ({name})", ["name": t(defaultName)]))]
                + SuTemplate.all.map { SelectOption($0.id, t($0.name)) })
          }
          Field(t("Colour of this document")) {
            HStack(spacing: 8) {
              ColorPicker(
                selection: Binding(
                  get: { Color(uiColor: SwImages.color(accent) ?? .systemIndigo) },
                  set: { doc.set("accentColor", .string(SwImages.hex(UIColor($0)))) }),
                supportsOpacity: false
              ) {
                Text(accent.uppercased())
                  .font(.web(14))
                  .foregroundStyle(palette.slate(700))
                  .environment(\.layoutDirection, .leftToRight)
              }
              .modifier(SwColourAccessibility(hex: accent))
              if doc.text("accentColor") != nil {
                WebButton(
                  icon: .rotateCcw, label: t("Use the default colour"), variant: .ghost, size: .iconSmall
                ) { doc.set("accentColor", nil) }
              }
            }
          }
        }
      }
    }
  }

  private func preview() async {
    guard !previewing else { return }
    previewing = true
    defer { previewing = false }
    do {
      FileViewer.show(try await DcPdf.make(model, type: type, doc: doc))
    } catch {
      model.toast = Toast(kind: .error, message: DcPdf.message(error))
    }
  }
}

// MARK: The header

private let paymentTerms = [0, 7, 14, 15, 30, 45, 60, 90]
private let quoteValidity = [7, 14, 30, 45, 60, 90]

struct DcHeaderCard: View {
  let type: DocType
  let isNew: Bool
  @Binding var doc: JSONValue
  @Binding var errors: [String: String]
  let numberHint: String
  let onContact: (String) -> Void
  let onNewContact: (String) -> Void
  @Environment(AppModel.self) private var model

  var body: some View {
    let one = model.one
    let company = one.company
    let unnumbered = DcRules.waitsForNumber(company: company, doc)
    let companyCurrency = company?.str("currency") ?? "KWD"
    let paid = doc.obj("totals")?.num("paid") ?? 0
    Card {
      CardBody {
        Field(t(type.contactLabel), error: errors["client"]) {
          Combobox(
            selection: contactBinding,
            options: DcOptions.contacts(one, purchase: type.isPurchase, chosen: doc.str("clientId")),
            placeholder: type.isPurchase ? t("Choose a vendor…") : t("Choose a client…"),
            searchPlaceholder: type.isPurchase ? t("Search vendors…") : t("Search clients…"),
            createLabel: type.isPurchase ? t("New vendor") : t("New client"), onCreate: onNewContact,
            recent: { RecentChoices.contacts(model.one, purchase: type.isPurchase) })
        }
        if type.isPurchase {
          Field(referenceLabel, optional: true) {
            DcTextField(text: $doc.dcString("vendorReference"), placeholder: t("As printed on their document"))
          }
        }
        Field(dateLabel) {
          DateField(value: issueDateBinding, required: true)
        }
        if type.dated {
          dueField
        }
        // Where and when it goes is what these two are about.
        if delivers { delivery }
        if type == .deliveryNote && doc.str("status") == "delivered" {
          Field(t("Received by")) {
            DcTextField(text: $doc.dcString("receiverName"))
          }
          Field(t("Civil ID number"), optional: true) {
            DcTextField(text: $doc.dcString("receiverCivilId"), keyboard: .numberPad, leftToRight: true)
          }
        }
        MoreFields(
          moreAbout, folds: isNew,
          needs: !doc.str("number").isEmpty || doc.str("currency") != companyCurrency, wrong: errors["number"] != nil
        ) {
          Field(t(type.numberLabel), hint: numberFieldHint(unnumbered), error: errors["number"]) {
            TextInput(text: numberBinding, placeholder: unnumbered ? "" : numberHint)
          }
          if type != .purchaseOrder {
            Field(t("PO / reference"), optional: true) {
              DcTextField(text: $doc.dcString("poNumber"))
            }
          }
          if !delivers, !type.isPurchase, type != .credit { delivery }
          if type.priced {
            Field(
              t("Currency"),
              hint: paid != 0 ? t("Payments or credits are recorded on it, so its currency stays.") : nil
            ) {
              Select(selection: $doc.dcString("currency"), options: DcOptions.currencies())
                .disabled(paid != 0)
            }
          }
          if doc.str("currency") != companyCurrency && showsRate {
            Field(t("Exchange rate"), hint: rateHint(companyCurrency)) {
              DcAmountField(value: $doc.dcDouble("exchangeRate"), allowNegative: false)
            }
          }
        }
      }
    }
  }

  /// A delivery note and a purchase order are about a delivery; the others may mention one.
  private var delivers: Bool { type == .deliveryNote || type == .purchaseOrder }

  private var moreAbout: String {
    if type == .deliveryNote { return t("Number and reference") }
    return delivers || type.isPurchase || type == .credit ? t("Number, reference and currency") : t("Number, reference, delivery and currency")
  }

  @ViewBuilder private var delivery: some View {
    Field(t("Delivery date"), optional: type != .deliveryNote) {
      DateField(value: $doc.dcDate("deliveryDate"))
    }
    Field(delivers ? t("Deliver to") : t("Delivery place"), optional: true) {
      DcTextField(text: $doc.dcString("deliveryPlace"), placeholder: t("Site, warehouse or address"))
    }
  }

  private var showsRate: Bool {
    type.isPurchase ? type != .purchaseOrder : DcRules.postsToLedger(type.rawValue)
  }

  private func rateHint(_ base: String) -> String {
    let rate = doc.number("exchangeRate").flatMap { $0 == 0 ? nil : Money.jsString($0) } ?? "?"
    return t(
      "1 {currency} = {rate} {base}, used for your books",
      ["currency": doc.str("currency"), "rate": rate, "base": base])
  }

  /// The vendor's own number for this document.
  private var referenceLabel: String {
    switch type {
    case .bill: t("Vendor's invoice number")
    case .vendorCredit: t("Vendor's credit note number")
    default: t("Vendor's quote number")
    }
  }

  private var dateLabel: String {
    switch type {
    case .bill: t("Bill date")
    case .purchaseOrder: t("Order date")
    case .vendorCredit: t("Date")
    default: t("Issue date")
    }
  }

  private func numberFieldHint(_ unnumbered: Bool) -> String? {
    guard doc.str("number").isEmpty else { return nil }
    if unnumbered { return t("Given when it is issued, so a draft that is deleted uses up no number.") }
    if isNew { return type.isPurchase ? t("Your own number, assigned when saved.") : t("Assigned automatically when saved.") }
    return nil
  }

  private var contactBinding: Binding<String?> {
    Binding<String?>(
      get: { doc.str("clientId").isEmpty ? nil : doc.str("clientId") },
      set: { picked in
        if let picked { onContact(picked) }
      })
  }

  private var numberBinding: Binding<String> {
    Binding<String>(
      get: { doc.str("number") },
      set: { number in
        doc.set("number", .string(number))
        errors["number"] = nil
      })
  }

  /// Days from the issue date to the due date, when there is one.
  private var termsDays: Int? {
    guard let due = doc.text("dueDate") else { return nil }
    return ISODates.daysBetween(doc.str("issueDate"), due)
  }

  private var issueDateBinding: Binding<String> {
    Binding<String>(
      get: { doc.str("issueDate") },
      set: { date in
        guard !date.isEmpty else { return }
        let days = termsDays
        doc.set("issueDate", .string(date))
        if let days, doc.text("dueDate") != nil { doc.set("dueDate", .string(ISODates.addDays(date, days))) }
      })
  }

  private var termsOptions: [SelectOption<String>] {
    let days = type.validity ? quoteValidity : paymentTerms
    var options = [SelectOption("none", type.validity ? t("No end date") : t("No due date"))]
    for day in days {
      let label: String
      if type.validity {
        label = tp(day, "{count} day", "{count} days")
      } else {
        label = day == 0 ? t("Due on receipt") : t("Net {days}", ["days": String(day)])
      }
      options.append(SelectOption(String(day), label))
    }
    options.append(SelectOption("custom", t("Custom")))
    return options
  }

  private var termsBinding: Binding<String> {
    Binding<String>(
      get: {
        guard let days = termsDays else { return "none" }
        let known = type.validity ? quoteValidity : paymentTerms
        return known.contains(days) ? String(days) : "custom"
      },
      set: { value in
        if value == "none" {
          doc.set("dueDate", .null)
        } else if let days = Int(value) {
          doc.set("dueDate", .string(ISODates.addDays(doc.str("issueDate"), days)))
        }
      })
  }

  private var dueField: some View {
    Field(type.validity ? t("Valid until") : t("Due date")) {
      VStack(spacing: 8) {
        // The web's terms select has a name of its own; the date takes the field's.
        Select(selection: termsBinding, options: termsOptions)
          .environment(\.fieldLabel, type.validity ? t("Validity") : t("Payment terms"))
        DateField(value: $doc.dcDate("dueDate"))
      }
    }
  }
}

// MARK: The notes

struct DcNotesCard: View {
  let type: DocType
  var isNew = false
  @Binding var doc: JSONValue

  var body: some View {
    Card {
      CardHeader(type == .bill || type == .vendorCredit ? t("Notes") : t("Notes & terms"))
      CardBody {
        if type == .bill || type == .vendorCredit {
          Field(t("Notes"), hint: t("Only visible to you.")) {
            DcTextArea(text: $doc.dcString("privateNotes"), lines: 2)
          }
        } else {
          if type == .quote {
            Field(t("Introduction"), hint: t("Printed above the items.")) {
              DcTextArea(text: $doc.dcString("intro"), lines: 2)
            }
          }
          Field(t("Notes"), hint: t("Shown on the document.")) {
            DcTextArea(text: $doc.dcString("notes"), lines: 3)
          }
          MoreFields(
            type == .purchaseOrder ? t("Terms and private notes") : t("Terms, footer and private notes"), folds: isNew
          ) {
            Field(t("Terms & conditions")) {
              DcTextArea(text: $doc.dcString("terms"), lines: 3)
            }
            if type != .purchaseOrder {
              Field(t("Footer")) {
                DcTextField(text: $doc.dcString("footer"))
              }
            }
            Field(t("Private notes"), hint: t("Only visible to you, never printed.")) {
              DcTextArea(text: $doc.dcString("privateNotes"), lines: 2)
            }
          }
        }
      }
    }
  }
}
