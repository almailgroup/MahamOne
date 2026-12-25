import MahamKit
import SwiftUI

// Settings sections changed natively (`src/pages/settings`): each edits a
// copy of the company record and saves it as the web's `useCompanyDraft`
// does (`saveCompany`, after the page's own change), or saves at once what
// the web saves at once (taxes on or off, the AI assistant, the app
// layout, tax rates, the register's extras).

@MainActor
enum SwSettings {
  /// The sections changed here; the others show their values.
  static let native: Set<String> = [
    "company", "compliance", "documents", "numbering", "emails", "labels", "taxes", "accounting", "ai", "payments",
    "items", "approvals", "alerts", "links", "import",
  ]

  /// The section's own editor, when it has one.
  @ViewBuilder
  static func section(_ path: String) -> some View {
    switch path {
    case "company": SwProfileEditor()
    case "compliance":
      VStack(alignment: .leading, spacing: 24) {
        SwComplianceSettings()
        SwPeopleComplianceSettings()
      }
    case "documents": SwCompanyEditor(change: SwDocumentsChange.trimmed) { SwDocumentsFields(draft: $0) }
    case "numbering": SwCompanyEditor { SwNumberingFields(draft: $0) }
    case "emails": SwCompanyEditor { SwEmailFields(draft: $0) }
    case "labels": SwCompanyEditor { SwLanguageFields(draft: $0) }
    case "taxes": SwTaxSettings()
    case "accounting": SwCompanyEditor { SwAccountingFields(draft: $0) }
    case "ai": SwAiSettings()
    case "payments": SwCompanyEditor(change: SwPaymentChange.checked) { SwPaymentFields(draft: $0) }
    case "items": SwItemSettings()
    case "approvals": SwApprovalSettings()
    case "alerts": SwAlertSettings()
    case "links": SwCompanyEditor(change: SwLinkChange.checked) { SwLinkFields(draft: $0) }
    case "import": SwImportPage()
    default: EmptyView()
    }
  }

  /// Math.round(n) of JavaScript.
  static func round(_ value: Double) -> Double { (value + 0.5).rounded(.down) }
}

// MARK: The company's draft

/// A Settings section holds changes not saved yet: the section tabs ask
/// "Discard unsaved changes?" before another section opens (`useUnsavedGuard`).
@MainActor
@Observable
final class SwUnsaved {
  static let shared = SwUnsaved()
  /// The editors with changes, by id: one going away (a page pushed over it, or popped
  /// back from) never clears another's, whatever order they appear and go in.
  private(set) var editors: Set<UUID> = []
  var dirty: Bool { !editors.isEmpty }

  func set(_ editor: UUID, changed: Bool) {
    if changed { editors.insert(editor) } else { editors.remove(editor) }
  }
}

/// A copy of the company record the section's fields edit, saved with Save
/// (`useCompanyDraft`): the page's change (`change`, which may refuse with
/// the web's words), then `saveCompany`. It follows the company while
/// nothing is changed.
struct SwCompanyEditor<Fields: View>: View {
  /// The draft as it is saved, from the draft and the company as it is saved now.
  let change: (JSONValue, JSONValue?) throws -> JSONValue
  let fields: (Binding<JSONValue>) -> Fields
  /// Told the draft as it changes (see `onDraft`).
  private var draftChanged: ((JSONValue) -> Void)?
  @Environment(AppModel.self) private var model
  /// The page's save bar (`swSaveBar()`); without one, the buttons end the section.
  @Environment(SwSaveBarState.self) private var bar: SwSaveBarState?
  @State private var draft: JSONValue = .null
  @State private var base: JSONValue = .null
  @State private var saving = false
  /// This editor, to the page's save bar.
  @State private var barId = UUID()

  /// The draft as it is changed, for a page that also shows it elsewhere (the templates page's
  /// previews are made from `draft`, changes not yet saved too).
  func onDraft(_ action: @escaping (JSONValue) -> Void) -> Self {
    var copy = self
    copy.draftChanged = action
    return copy
  }

  init(
    change: @escaping (JSONValue) throws -> JSONValue = { $0 },
    @ViewBuilder fields: @escaping (Binding<JSONValue>) -> Fields
  ) {
    self.change = { draft, _ in try change(draft) }
    self.fields = fields
  }

  init(
    changeFromSaved: @escaping (JSONValue, JSONValue?) throws -> JSONValue,
    @ViewBuilder fields: @escaping (Binding<JSONValue>) -> Fields
  ) {
    self.change = changeFromSaved
    self.fields = fields
  }

  var body: some View {
    let company = model.one.company ?? .null
    let editable = SwAccess(model).edits && SwAccess.can(.companies)
    // A viewer changes the fields as on the web; Save is off, with why (`ReadOnlyNote`).
    let blocked: String? = !editable && SwAccess(model).role == .viewer ? t("View only") : nil
    let open = editable || blocked != nil
    VStack(alignment: .leading, spacing: 24) {
      if draft != .null {
        fields($draft).disabled(!open)
      }
      // No page to pin the bar to: it ends the section.
      if bar == nil && open && dirty {
        SwSaveBar(saving: saving, blocked: blocked, onDiscard: { draft = base }, onSave: { save() })
      }
    }
    .onChange(of: dirty, initial: true) { _, now in SwUnsaved.shared.set(barId, changed: open && now) }
    // A page pushed over Settings (Cheque layouts, Numbering, the chart) hides it without dropping
    // the draft: back again, the changes still count.
    .onAppear {
      SwUnsaved.shared.set(barId, changed: open && dirty)
      showBar(open && dirty, saving: saving, blocked: blocked)
    }
    .onDisappear {
      SwUnsaved.shared.set(barId, changed: false)
      bar?.hide(barId)
    }
    // The language or company switch asks first too.
    .unsavedChanges(open && dirty)
    // The page's save bar while there are changes (`SaveBar dirty={dirty}`).
    .onChange(of: SwSaveBarShown(shown: open && dirty, saving: saving, blocked: blocked), initial: true) { _, now in
      showBar(now.shown, saving: now.saving, blocked: now.blocked)
    }
    .onChange(of: draft, initial: true) { _, now in draftChanged?(now) }
    .onChange(of: company, initial: true) { _, latest in
      if !dirty || base == .null {
        base = latest
        draft = latest
      } else {
        // Saved elsewhere meanwhile (a template's Use, "Same as invoices", another device):
        // the draft takes it, keeping only what was changed here, so Save never puts back
        // what this copy still held.
        draft = Self.rebase(draft, from: base, onto: latest)
        base = latest
      }
    }
  }

  /// Changed from the company as it was opened (`JSON.stringify(draft) !== JSON.stringify(base)`).
  private var dirty: Bool { draft != base }

  /// The page's save bar shows this draft's changes, or no longer does.
  private func showBar(_ shown: Bool, saving: Bool, blocked: String?) {
    guard let bar else { return }
    if shown {
      bar.show(barId, saving: saving, blocked: blocked, save: { save() }, discard: { draft = base })
    } else {
      bar.hide(barId)
    }
  }

  /// `latest` with what `draft` changed from `base`, key by key, down into objects.
  nonisolated static func rebase(_ draft: JSONValue, from base: JSONValue, onto latest: JSONValue) -> JSONValue {
    if draft == base { return latest }
    guard case .object(let mine) = draft, case .object(let before) = base, case .object(let now) = latest else {
      return draft
    }
    var out: [String: JSONValue] = [:]
    for key in Set(mine.keys).union(before.keys).union(now.keys) {
      let changed = mine[key], was = before[key], newest = now[key]
      if changed == was {
        if let newest { out[key] = newest }
      } else if let changed, let was, let newest {
        out[key] = rebase(changed, from: was, onto: newest)
      } else if let changed {
        out[key] = changed
      }
    }
    return .object(out)
  }

  private func save() {
    let edited = draft
    let change = self.change
    let saved = model.one.company
    saving = true
    Task {
      let ok = await SwSave.run(model, done: t("Settings saved")) { ctx in
        let next = try change(edited, saved)
        if SwBranding.tooLarge(next, saved: saved) {
          throw WriteFailure("The logo, stamp and signature are too large to keep together. Use smaller pictures.")
        }
        SwCompany.save(ctx, next)
      }
      saving = false
      if ok, let saved = model.one.company {
        base = saved
        draft = saved
      }
    }
  }
}

/// What the page's save bar shows of an editor (`SwCompanyEditor`).
private struct SwSaveBarShown: Equatable {
  var shown: Bool
  var saving: Bool
  var blocked: String?
}

/// `brandingTooLarge(next, saved)`: new pictures (logo, stamp, signature)
/// that would make the company record heavier than the cloud keeps; only
/// pictures that make it heavier are refused.
enum SwBranding {
  /// `MAX_COMPANY_BYTES`: the cloud refuses a record over 3 MB; this leaves room for the rest.
  static let maxBytes = 2_621_440

  private static func pictures(_ company: JSONValue?) -> [JSONValue] {
    ["logo", "stamp", "signature", "signatureOriginal"].map { company?["branding"]?[$0] ?? .null }
  }

  /// `recordBytes`: the record as it is synced (JSON, UTF-8).
  private static func bytes(_ company: JSONValue?) -> Int {
    (try? company?.data())?.count ?? 0
  }

  static func tooLarge(_ next: JSONValue, saved: JSONValue?) -> Bool {
    if pictures(next) == pictures(saved) { return false }
    let size = bytes(next)
    return size > maxBytes && size > bytes(saved)
  }
}

/// A company field of the draft at `path`.
@MainActor
private func swText(_ draft: Binding<JSONValue>, _ path: String...) -> Binding<String> {
  SwBind.text(draft, path)
}

/// A card of settings: its title and description, then its fields.
struct SwSettingsCard<Content: View>: View {
  let title: String
  var description: String?
  let content: Content

  init(_ title: String, description: String? = nil, @ViewBuilder content: () -> Content) {
    self.title = title
    self.description = description
    self.content = content()
  }

  var body: some View {
    Card {
      CardHeader(title, description: description)
      CardBody { content }
    }
  }
}

// MARK: Company profile

/// The companies on this iPhone whose company types are offered and known
/// (`companyTypeOptions(companies)`, the web's `db.companies`): the open
/// company as it is saved, then the account's other companies kept here.
@MainActor
enum SwCompanyTypes {
  /// The other companies' records, read from their copies (`OneData.otherCompanies`); none signed out.
  static func others(_ model: AppModel) async -> [JSONValue] {
    guard let userId = model.session?.user.id else { return [] }
    return await model.one.otherCompanies(userId: userId, members: Set(model.business.companies.map(\.id)))
  }

  /// The open company as it is saved, then `others` (never the open one twice).
  static func companies(_ model: AppModel, others: [JSONValue]) -> [JSONValue] {
    let open = model.one.company
    return (open.map { [$0] } ?? []) + others.filter { $0.rid != open?.rid }
  }
}

/// Settings → Company: the profile, with the company types of the account's
/// other companies on this iPhone offered and known too, as on the web.
private struct SwProfileEditor: View {
  @Environment(AppModel.self) private var model
  @State private var others: [JSONValue] = []
  /// The same list, read when Save is tapped: the save bar keeps the closure it was shown with,
  /// which may be from before the other companies were read.
  @State private var known = SwKnownCompanies()

  var body: some View {
    let others = self.others
    let known = self.known
    SwCompanyEditor(changeFromSaved: { draft, saved in try SwProfileChange.tidy(draft, saved: saved, others: known.list) }) {
      SwProfileFields(draft: $0, others: others)
    }
    .task(id: model.one.companyId) {
      let list = await SwCompanyTypes.others(model)
      known.list = list
      self.others = list
    }
  }
}

/// The account's other companies on this iPhone, as last read (`SwProfileEditor`).
@MainActor
private final class SwKnownCompanies {
  var list: [JSONValue] = []
}

enum SwProfileChange {
  /// The profile as `CompanySettings` saves it: a name needed, a Kuwaiti
  /// phone that was changed written the Kuwaiti way (as the field does on
  /// leaving it; an untouched phone is saved as stored), then
  /// `withTidyProfile` with the types known here (`others`: the account's
  /// other companies on this iPhone).
  static func tidy(_ draft: JSONValue, saved: JSONValue?, others: [JSONValue] = []) throws -> JSONValue {
    if SwText.trim(draft["name"]?.string).isEmpty { throw WriteFailure("Enter the name of your business.") }
    var company = draft
    let phone = draft["phone"]?.string ?? ""
    if inKuwait(draft), !SwText.trim(phone).isEmpty, phone != (saved?["phone"]?.string ?? ""),
      let normalized = Kuwait.normalizeKuwaitPhone(Money.normalizeDigits(phone)), normalized != phone
    {
      company.set("phone", .string(normalized))
    }
    // The email field keeps no spaces (`value.trim()` as it is typed).
    if let email = draft["email"]?.string, email != SwText.trim(email) {
      company.set("email", .string(SwText.trim(email)))
    }
    // A new type named like a known one becomes that one: known from the
    // saved company, the other companies here and the built-in types, never
    // the draft's own new type.
    let companies = (saved.map { [$0] } ?? []) + others.filter { $0["id"] != saved?["id"] }
    return SwCompany.withTidyProfile(company, known: SwCompany.typeOptions(companies))
  }

  /// `(draft.address.country || 'KW').toUpperCase() === 'KW'`.
  static func inKuwait(_ company: JSONValue) -> Bool {
    let country = company["address"]?["country"]?.string ?? ""
    return (country.isEmpty ? "KW" : country).uppercased() == "KW"
  }
}

private struct SwProfileFields: View {
  @Binding var draft: JSONValue
  /// The account's other companies on this iPhone, for the company types offered.
  let others: [JSONValue]
  @Environment(AppModel.self) private var model

  /// `useTaxesEnabled()`: the saved company charges tax (its switch, else
  /// whether it has tax rates).
  private var taxesOn: Bool {
    let company = model.one.company
    let rates = model.one.records(.taxRates).filter { $0.str("companyId") == (company?.rid ?? draft.rid) }
    return SwCompany.taxesEnabled(company, rates: rates.count)
  }

  var body: some View {
    SwSettingsCard(t("Business"), description: t("Your names are printed at the top of every document.")) {
      Field(t("Company name")) { TextInput(text: swText($draft, "name")) }
      Field(t("Arabic name"), hint: t("Printed on Arabic invoices."), optional: true) {
        TextInput(text: swText($draft, "nameAr"))
      }
      Field(t("Legal name"), optional: true) { TextInput(text: swText($draft, "legalName")) }
      Field(t("Legal form")) {
        Select(selection: profile("legalForm"), options: legalForms)
      }
      SwCompanyTypeField(draft: $draft, others: others)
      if KuwaitRules.kuwaitProfile(draft)["legalForm"]?.string == "other" {
        Field(
          t("Describe the legal form"), hint: t("Kept for your records. Taxes follow the legal form chosen above.")
        ) {
          TextInput(text: profile("legalFormOther"))
        }
      }
      Field(t("Business activity"), hint: activityHint) {
        Select(selection: profile("activity"), options: activities)
      }
      Field(
        t("Paid-up capital ({currency})", ["currency": draft.str("currency")]),
        hint: t("The statutory reserve stops at half of it."), optional: true
      ) {
        SwNumberField(value: profileNumber("capital"), blankZero: true)
      }
      Field(
        t("Foreign ownership (%)"), hint: t("Share owned by shareholders from outside the GCC."), optional: true
      ) {
        SwNumberField(value: profileNumber("foreignOwnershipPercent", range: 0...100), blankZero: true)
      }
    }
    AfterOpening { below }
  }

  /// Everything under Business.
  @ViewBuilder private var below: some View {
    SwSettingsCard(
      t("Registration"), description: t("Your CR number is printed on documents. The others are kept for your records.")
    ) {
      if SwProfileChange.inKuwait(draft) {
        Field(t("CR No."), hint: t("Commercial registration number")) {
          TextInput(text: swText($draft, "registrationNumber"))
        }
        ForEach(Self.kuwaitIds.indices, id: \.self) { index in
          let item = Self.kuwaitIds[index]
          Field(t(item.label), hint: item.hint.map { t($0) }) { TextInput(text: profile(item.key)) }
        }
      } else {
        Field(t("Registration label"), hint: t("e.g. Company No., CR, Trade licence")) {
          TextInput(text: swText($draft, "registrationLabel"))
        }
        Field(t("Registration number")) { TextInput(text: swText($draft, "registrationNumber")) }
      }
      // A tax number when the business charges tax, or outside Kuwait.
      if taxesOn || !SwProfileChange.inKuwait(draft) {
        Field(t("Tax number label"), hint: t("e.g. VAT No., TRN, Tax ID")) { TextInput(text: swText($draft, "taxIdLabel")) }
        Field(t("Tax number")) { TextInput(text: swText($draft, "taxId")) }
      }
    }
    SwSettingsCard(t("Contact details")) {
      Field(t("Phone")) { TextInput(text: swText($draft, "phone"), keyboard: .phonePad) }
      Field(t("Email")) { TextInput(text: swText($draft, "email"), keyboard: .emailAddress) }
      Field(t("Website"), optional: true) { TextInput(text: swText($draft, "website"), keyboard: .URL) }
    }
    SwSettingsCard(t("Address")) {
      DcAddressFields(
        title: nil,
        address: Binding(get: { draft["address"] ?? .object([:]) }, set: { draft.set("address", $0) }))
    }
    SwBrandingFields(draft: $draft)
    SwSettingsCard(
      t("Regional settings"), description: t("How amounts and dates are written, your working week and public holidays.")
    ) {
      Field(t("Show amounts as")) {
        Segmented(
          selection: Binding(
            get: { draft["currencyDisplay"]?.string ?? "local" }, set: { draft.set("currencyDisplay", .string($0)) }),
          options: [SegmentOption("local", sample(.local)), SegmentOption("code", sample(.code))])
      }
      Field(t("Date format")) {
        Select(selection: swText($draft, "dateFormat"), options: dateFormats)
      }
      Field(t("Number format"), hint: t("Used in English. The Arabic interface keeps Western digits.")) {
        Select(selection: swText($draft, "locale"), options: locales)
      }
      VStack(alignment: .leading, spacing: 4) {
        Text(t("Weekend")).font(.web(14, .medium))
        Text(t("Friday and Saturday, as in Kuwait.")).font(.web(14)).foregroundStyle(Color.secondary)
      }
      Divider()
      VStack(alignment: .leading, spacing: 4) {
        Text(t("Public holidays")).font(.web(14, .semibold))
        Text(t("Used for due dates, leave and payroll. Change them when the official dates are announced."))
          .font(.web(14))
          .foregroundStyle(Color.secondary)
      }
      SwHolidaysEditor(draft: $draft)
    }
  }

  private var legalForms: [SelectOption<String>] {
    let arabic = LanguageStore.shared.isArabic
    return KuwaitRules.legalForms.map { SelectOption($0.value, arabic ? $0.labelAr : $0.label) }
  }

  private var activities: [SelectOption<String>] {
    KuwaitRules.activities.compactMap { key in KuwaitRules.cashRules[key].map { SelectOption(key, t($0.label)) } }
  }

  private var activityHint: String {
    let limit = KuwaitRules.cashLimit(KuwaitRules.kuwaitProfile(draft)["activity"]?.string)
    if limit == 0 { return t("This activity may not take payments in cash.") }
    if let limit {
      return t(
        "Cash payments are limited to {amount} each for this activity.",
        ["amount": Format.money(limit, currency: "KWD", locale: FormatLocale(draft.str("locale")), display: .local)])
    }
    return t("Some activities have limits on cash payments.")
  }

  private var locales: [SelectOption<String>] {
    let current = draft.str("locale")
    let known = Geo.localeOptions.map { SelectOption($0.value, $0.label) }
    return Geo.localeOptions.contains { $0.value == current } || current.isEmpty
      ? known : [SelectOption(current, current)] + known
  }

  /// "KD 1,234.500" or "KWD 1,234.500", as it will look in the current language.
  private func sample(_ display: Format.CurrencyDisplay) -> String {
    let locale = LanguageStore.shared.isArabic ? "ar-KW" : (draft.text("locale") ?? "en-KW")
    return Format.money(1234.5, currency: draft.str("currency"), locale: FormatLocale(locale), display: display)
  }

  /// A number of the Kuwaiti profile, kept within `range`.
  private func profileNumber(_ key: String, range: ClosedRange<Double>? = nil) -> Binding<Double> {
    Binding(
      get: { KuwaitRules.kuwaitProfile(draft)[key]?.double ?? 0 },
      set: { value in
        var kuwait = KuwaitRules.kuwaitProfile(draft).object ?? [:]
        kuwait[key] = .number(range.map { min($0.upperBound, max($0.lowerBound, value)) } ?? value)
        draft.set("kuwait", .object(kuwait))
      })
  }

  private static let kuwaitIds: [(key: String, label: String, hint: String?)] = [
    ("licenceNumber", "Commercial licence no.", nil), ("mofTaxCardNumber", "MOF tax card no.", nil),
    ("pamFileNumber", "PAM file no.", "Public Authority for Manpower"),
    ("pifssEmployerNumber", "PIFSS employer no.", "Social security registration"),
    ("kcciNumber", "KCCI membership no.", "Kuwait Chamber of Commerce and Industry"),
    ("digitalCommerceNumber", "Digital commerce registration no.", "For businesses that sell online"),
  ]

  private var dateFormats: [SelectOption<String>] {
    Format.dateFormats.map { SelectOption($0.value.rawValue, t($0.label)) }
  }

  /// A field of the Kuwaiti profile (`setProfile`: the profile with its defaults, then the change).
  private func profile(_ key: String) -> Binding<String> {
    Binding(
      get: { KuwaitRules.kuwaitProfile(draft)[key]?.string ?? "" },
      set: { value in
        var kuwait = KuwaitRules.kuwaitProfile(draft).object ?? [:]
        kuwait[key] = .string(value)
        draft.set("kuwait", .object(kuwait))
      })
  }
}

// MARK: Invoice defaults

enum SwDocumentsChange {
  /// `withVouchers(c, { lines: trimmed })` when the vouchers have signature lines.
  static func trimmed(_ draft: JSONValue) throws -> JSONValue {
    guard case .some(.object(var vouchers)) = draft["vouchers"], let lines = vouchers["lines"], !lines.isNull else {
      return draft
    }
    func trim(_ list: JSONValue?) -> JSONValue {
      let trimmed = (list?.array ?? []).map { line -> JSONValue in
        let fields: [String: JSONValue] = [
          "en": .string(SwText.trim(line["en"]?.string)), "ar": .string(SwText.trim(line["ar"]?.string)),
        ]
        return .object(fields)
      }
      return .array(trimmed)
    }
    let both: [String: JSONValue] = ["in": trim(lines["in"]), "out": trim(lines["out"])]
    vouchers["lines"] = .object(both)
    var company = draft
    company.set("vouchers", .object(vouchers))
    return company
  }
}

private struct SwDocumentsFields: View {
  @Binding var draft: JSONValue
  @Environment(ShellRouter.self) private var router

  var body: some View {
    Card {
      CardHeader(t("Currency and paper"), description: t("Date and number formats are in the company profile.")) {
        // `/settings/company?section=regional`.
        WebButton(t("Regional settings"), variant: .ghost, size: .sm) { router.push(.settings(section: "company")) }
      }
      CardBody {
        Field(
          t("Default currency"), hint: t("Clients can have their own. Change it only before you record transactions.")
        ) {
          Select(selection: swText($draft, "currency"), options: DcOptions.currencies())
        }
        Field(t("Paper size")) {
          Select(
            selection: swText($draft, "defaults", "pageSize"),
            options: [
              SelectOption("A4", t("A4 (210 × 297 mm)")), SelectOption("LETTER", t("US Letter (8.5 × 11 in)")),
            ])
        }
      }
    }
    SwSettingsCard(t("Due dates")) {
      Field(
        t("Invoice payment terms (days)"),
        hint: t("Due date is the issue date plus this many days. 0 means due on receipt.")
      ) {
        SwNumberField(value: days("paymentTermsDays"), blankZero: false)
      }
      Field(t("Quotes valid for (days)")) { SwNumberField(value: days("quoteValidDays"), blankZero: false) }
    }
    SwSettingsCard(
      t("Default text"), description: t("Filled in on new documents; you can still change it on each one.")
    ) {
      area("invoiceNotes", t("Invoice notes"))
      area("invoiceTerms", t("Invoice terms"))
      Field(
        t("Quote introduction"), hint: t("Printed above the items of new quotes, e.g. “Further to your request…”.")
      ) {
        SwTextArea(text: swText($draft, "defaults", "quoteIntro"), lines: 2)
      }
      area("quoteNotes", t("Quote notes"))
      area("quoteTerms", t("Quote terms"))
      area("creditNotes", t("Credit note notes"))
      area("creditTerms", t("Credit note terms"))
      Field(t("Footer"), hint: t("Small print at the bottom of every page, e.g. your registered office.")) {
        TextInput(text: swText($draft, "defaults", "footer"))
      }
    }
    SwVoucherFields(draft: $draft)
  }

  private func area(_ key: String, _ label: String) -> some View {
    Field(label) { SwTextArea(text: swText($draft, "defaults", key)) }
  }

  /// Whole days, never below 0.
  private func days(_ key: String) -> Binding<Double> {
    Binding(
      get: { draft["defaults"]?[key]?.double ?? 0 },
      set: { draft = SwBind.set(draft, ["defaults", key], .number(max(0, SwSettings.round($0)))) })
  }
}

// MARK: Numbering

private struct SwNumberingFields: View {
  @Binding var draft: JSONValue
  @Environment(AppModel.self) private var model

  private static let kinds: [(key: String, label: String)] = SuSettings.numbered

  var body: some View {
    let ready = model.one.cloud?.has("approvals") ?? true
    let onNow = model.one.company?["defaults"]?["numberOnIssue"] == .bool(true)
    SwSettingsCard(
      t("When invoices get their number"),
      description: t(
        "Numbers are never given twice: a void invoice keeps its number, and an invoice issued in place of one gets a new number that says which it replaces."
      )
    ) {
      if !ready {
        Text(
          t("The cloud needs the latest database script first. Ask the owner of the company to run it.")
            + (onNow
              ? " "
                + t(
                  "Until it has run, turn this off: a device still on an older version could issue a draft without its number."
                ) : ""))
      }
      Switch(
        t("Number invoices and credit notes when they are issued"),
        description: t(
          "Drafts have no number until they are sent, so a draft that is deleted never uses one up. In a company kept in the cloud, update every device first."
        ),
        isOn: SwBind.flag($draft, ["defaults", "numberOnIssue"])
      )
      .disabled(!ready && !onNow)
    }
    SwSettingsCard(t("Number formats"), description: t("How new numbers are built. Numbers already used are skipped.")) {
      SwNumberPlaceholders()
      ForEach(Self.kinds.indices, id: \.self) { index in
        rule(Self.kinds[index].key, label: t(Self.kinds[index].label))
      }
    }
  }

  private func ruleOf(_ key: String) -> JSONValue {
    swPresent(draft["numbering"]?[key]) ?? Defaults.defaultNumbering()[key] ?? .object([:])
  }

  private func setRule(_ key: String, _ patch: [String: JSONValue]) {
    var rule = ruleOf(key).object ?? [:]
    for (field, value) in patch { rule[field] = value }
    draft = SwBind.set(draft, ["numbering", key], .object(rule))
  }

  private func rule(_ key: String, label: String) -> some View {
    let current = NumberingRule(ruleOf(key))
    let preview = Numbering.previewNumber(current, ISODates.today())
    return VStack(alignment: .leading, spacing: 8) {
      Text(label).font(.web(14, .semibold))
      Text("\(t("Next:")) \(preview)").font(.web(12, tabular: true))
      // A pattern without `{counter}` (`/\{counter\}/i`) gets it at the end.
      Field(
        t("Pattern"),
        error: current.pattern.range(of: "{counter}", options: .caseInsensitive) == nil
          ? t("{counter} will be added at the end") : nil
      ) {
        TextInput(
          text: Binding(get: { current.pattern }, set: { setRule(key, ["pattern": .string($0)]) }))
          .environment(\.layoutDirection, .leftToRight)
      }
      HStack(spacing: 8) {
        Field(t("Digits")) {
          SwNumberField(
            value: Binding(
              get: { current.padding },
              set: { setRule(key, ["padding": .number(min(10, max(0, SwSettings.round($0))))]) }),
            blankZero: false)
        }
        Field(t("Next counter")) {
          SwNumberField(
            value: Binding(get: { current.next }, set: { setRule(key, ["next": .number(max(1, SwSettings.round($0)))]) }),
            blankZero: false)
        }
      }
      Field(t("Restart counter")) {
        Select(
          selection: Binding(get: { current.reset }, set: { setRule(key, ["reset": .string($0), "period": ""]) }),
          options: [
            SelectOption("never", t("Never")), SelectOption("yearly", t("Every year")),
            SelectOption("monthly", t("Every month")),
          ])
      }
    }
    .padding(.bottom, 8)
  }
}

/// "Placeholders": what a pattern may hold (`NUMBER_PLACEHOLDERS`), each
/// token as typed (never translated) with what it stands for.
private struct SwNumberPlaceholders: View {
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
    VStack(alignment: .leading, spacing: 8) {
      Text(t("Placeholders")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
      VStack(alignment: .leading, spacing: 4) {
        ForEach(Numbering.placeholders.indices, id: \.self) { index in
          let placeholder = Numbering.placeholders[index]
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: placeholder.token)
              .font(.system(size: 12, design: .monospaced))
              .foregroundStyle(palette.primary(700))
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(palette.surface, in: shape)
              .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
              .environment(\.layoutDirection, .leftToRight)
            // `PLACEHOLDER_TEXT`: the same words as the placeholders' descriptions.
            Text(t(placeholder.description))
              .font(.web(14))
              .foregroundStyle(palette.slate(600))
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.slate(50), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }
}

/// A present value (neither missing nor null).
func swPresent(_ value: JSONValue?) -> JSONValue? {
  guard let value, !value.isNull else { return nil }
  return value
}

// MARK: Email templates

private struct SwEmailFields: View {
  @Binding var draft: JSONValue
  @State private var kind = "invoice"
  @Environment(\.palette) private var palette

  var body: some View {
    SwSettingsCard(
      t("Email templates"),
      description: t("Used when you send documents from the app. Your email program opens with the message ready.")
    ) {
      Segmented(
        selection: $kind,
        options: [
          SegmentOption("invoice", t("Invoice")), SegmentOption("quote", t("Quote")),
          SegmentOption("credit", t("Credit note")), SegmentOption("reminder", t("Reminder")),
          SegmentOption("payment", t("Receipt")),
        ])
      Field(t("Subject")) { TextInput(text: swText($draft, "emailTemplates", kind, "subject")) }
      Field(t("Message")) { SwTextArea(text: swText($draft, "emailTemplates", kind, "body"), lines: 8) }
      placeholders
      // "Restore default": the English or the Arabic text of this kind.
      Menu {
        Button(t("English text")) { restore(MahamKit.Defaults.defaultEmailTemplates()) }
        Button(t("Arabic text")) { restore(MahamKit.Defaults.defaultEmailTemplatesAr()) }
      } label: {
        HStack(spacing: 6) {
          IconView(.rotateCcw, size: 16)
          Text(t("Restore default"))
          IconView(.chevronDown, size: 14)
        }
        .font(.web(14, .medium))
        .foregroundStyle(palette.slate(700))
        .frame(height: 36)
      }
    }
  }

  /// "Placeholders:" and each of them, as they are typed in.
  private var placeholders: some View {
    FlowLayout(spacing: 6, lineSpacing: 6) {
      Text(t("Placeholders:")).font(.web(14)).foregroundStyle(palette.slate(500))
      ForEach(MahamKit.Defaults.emailPlaceholders, id: \.self) { token in
        Text(verbatim: token)
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(palette.slate(700))
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(palette.slate(100), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
          .environment(\.layoutDirection, .leftToRight)
      }
    }
  }

  private func restore(_ defaults: JSONValue) {
    var templates = draft["emailTemplates"]?.object ?? [:]
    templates[kind] = defaults[kind] ?? .null
    draft.set("emailTemplates", .object(templates))
  }
}

// Language & wording: SwLanguageSettings.swift.

// MARK: Accounting

private struct SwAccountingFields: View {
  @Binding var draft: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  /// `accountingSettings(company)`: the company's, or the defaults of its country.
  private var settings: [String: JSONValue] {
    if let own = swPresent(draft["accounting"])?.object { return own }
    let country = draft["address"]?["country"]?.string ?? ""
    let template: String
    switch country {
    case "GB": template = "uk"
    case "AE": template = "ae"
    case "KW", "": template = "kw"
    default: template = "generic"
    }
    return ["template": .string(template), "fiscalYearEnd": ["month": 12, "day": 31], "lockDate": .null]
  }

  private func setSettings(_ patch: [String: JSONValue]) {
    var next = settings
    for (key, value) in patch { next[key] = value }
    draft.set("accounting", .object(next))
  }

  private var month: Int { settings["fiscalYearEnd"]?["month"]?.int ?? 12 }
  private var day: Int { settings["fiscalYearEnd"]?["day"]?.int ?? 31 }

  var body: some View {
    SwSettingsCard(
      t("Financial year"),
      description: t("Reports use it for “this year”, and income and expenses start again at zero each year.")
    ) {
      Field(t("Year ends on (month)")) {
        Select(selection: monthBinding, options: (1...12).map { SelectOption($0, monthName($0)) })
      }
      Field(t("Day")) {
        // `fmt.quantity(d)`: in the company's number style.
        let format = model.one.format
        Select(
          selection: dayBinding,
          options: (1...SuDates.daysIn(year: 2023, month: month)).map { SelectOption($0, format.quantity(Double($0))) })
      }
      let year = AccountingSettings.currentYear(ISODates.today(), FiscalYearEnd(month: month, day: day))
      Text(
        t(
          "Current financial year: {from} – {to}",
          ["from": model.one.format.date(year.from), "to": model.one.format.date(year.to)])
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
    }
    // The web's order: the dashboard, then the lock date.
    SwBooksDashboardCard(draft: $draft)
    SwSettingsCard(
      t("Lock date"),
      description: t(
        "Once a period is reported or filed, lock it so nothing dated on or before the lock date can be added, changed or deleted."
      )
    ) {
      Field(t("Lock transactions up to and including")) {
        DateField(
          value: Binding(
            get: { settings["lockDate"]?.string ?? "" },
            set: { setSettings(["lockDate": $0.isEmpty ? .null : .string($0)]) }))
      }
      if settings["lockDate"]?.string != nil {
        WebButton(t("Remove lock"), variant: .outline, size: .sm) { setSettings(["lockDate": .null]) }
      }
      Text(
        t(
          "Drafts and quotes stay editable. Issued invoices, bills, credit notes, payments, expenses and journals in the locked period are protected."
        )
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
      .fixedSize(horizontal: false, vertical: true)
    }
    SwLevyRatesCard(settings: settings) { setSettings($0) }
    SwVatSettingsCard(draft: draft, settings: settings) { setSettings($0) }
    chartCard
  }

  /// The chart the company started from, and the account each automatic
  /// posting uses, with the way to the chart of accounts.
  private var chartCard: some View {
    let template = settings["template"]?.string ?? "generic"
    let postings = AccountingSettings.postingAccounts(model.one.records(.accounts))
    return SwSettingsCard(
      t("Chart of accounts"),
      description: t(
        "Started from the {chart} chart. Rename accounts or add new ones in the chart of accounts.",
        ["chart": t(SuSettings.chartName(template))])
    ) {
      SuLink(t("Open chart of accounts")) { router.push(.accounts) }
      VStack(spacing: 0) {
        ForEach(Array(postings.enumerated()), id: \.offset) { index, posting in
          HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(t(posting.label))
              .font(.web(14))
              .foregroundStyle(palette.slate(600))
            Spacer(minLength: 8)
            if let account = posting.account {
              (Text(account.str("code")).foregroundStyle(palette.slate(500)).font(.web(14, tabular: true))
                + Text(" ") + Text(localName(account)).foregroundStyle(palette.slate(900)).font(.web(14, .medium)))
                .multilineTextAlignment(.trailing)
            } else {
              Text("—").font(.web(14)).foregroundStyle(palette.slate(500))
            }
          }
          .padding(.vertical, 8)
          .overlay(alignment: .top) {
            if index > 0 { Rectangle().fill(palette.slate(100)).frame(height: 1) }
          }
        }
      }
    }
  }

  private func monthName(_ month: Int) -> String {
    let pattern: Format.DateFormat = "MMMM"
    return Format.date(SuDates.iso(2023, month, 1), format: pattern, locale: model.one.format.locale)
  }

  private var monthBinding: Binding<Int> {
    Binding(
      get: { month },
      set: { m in
        let fixed = min(day, SuDates.daysIn(year: 2023, month: m))
        setSettings(["fiscalYearEnd": ["month": .number(Double(m)), "day": .number(Double(fixed))]])
      })
  }

  private var dayBinding: Binding<Int> {
    Binding(
      get: { day },
      set: { d in setSettings(["fiscalYearEnd": ["month": .number(Double(month)), "day": .number(Double(d))]]) })
  }
}

// MARK: AI assistant

/// Settings → AI assistant (src/pages/settings/ai.tsx): the company's
/// switch for Ask AI on every page, saved at once by the owner or an admin;
/// what the assistant is sent; and a test of the connection to the service.
private struct SwAiSettings: View {
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var busy = false

  var body: some View {
    let one = model.one
    let on = one.company?["ai"]?["on"] == .bool(true)
    let name = one.company.map { localName($0) } ?? ""
    let link = one.syncState
    let signedIn = link.map { $0.userId == one.userId && one.userId != nil } ?? false
    let removed = link?.status == .removed
    let manager = SwAccess(model).switchesApps
    VStack(alignment: .leading, spacing: 24) {
      SwSettingsCard(
        t("AI assistant"),
        description: t(
          "Answers questions about using Maham One, on every page, for everyone in {company}.", ["company": name])
      ) {
        Switch(
          t("Use the AI assistant"),
          description: t(
            "Everyone in {company} sees an Ask AI button at the bottom of every page (Ctrl J or ⌘J opens it too), on each device once it syncs. It explains how to do things in the app; it doesn’t do them.",
            ["company": name]),
          isOn: Binding(get: { on }, set: { change($0) })
        )
        .disabled(!manager || !signedIn || removed || !SwAccess.can(.companies) || busy)
        if !signedIn {
          Text(t("Sign in to use the AI assistant.")).font(.web(14)).foregroundStyle(palette.slate(600))
        } else if !manager {
          Text(t("Only the owner or an admin turns the AI assistant on or off."))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
        }
      }
      SwAiWhatIsSent()
      SwAiConnectionTest()
    }
  }

  private func change(_ on: Bool) {
    guard let company = model.one.company else { return }
    busy = true
    Task {
      await SwSave.run(model, done: on ? t("AI assistant turned on") : t("AI assistant turned off")) { ctx in
        SwCompany.save(ctx, SwCompany.withAiSwitch(company, on: on))
      }
      busy = false
    }
  }
}

/// "What the AI assistant sees", in plain words.
private struct SwAiWhatIsSent: View {
  @Environment(\.palette) private var palette

  var body: some View {
    SwSettingsCard(
      t("What the AI assistant sees"), description: t("Kept short on purpose, for this first version.")
    ) {
      VStack(alignment: .leading, spacing: 10) {
        point(
          t(
            "Only what you type in the chat, with the name of the app and page you are on, your role and the app’s language. It doesn’t see your records, documents or what is in a form."
          ))
        point(
          t(
            "Questions go through Maham One’s own AI service to Google Gemini, under Google’s paid-tier terms: Google doesn’t use them to improve its products."
          ))
        point(
          t(
            "The conversation stays on this iPhone only while the app is open: it is gone when the app is closed or New chat is pressed, and it is never synced."
          ))
      }
      Text(
        t("Don’t paste Civil IDs, IBANs, salaries or other personal details into the chat. Describe the case instead.")
      )
      .font(.web(14))
      .foregroundStyle(palette[.amber(900)])
      .fixedSize(horizontal: false, vertical: true)
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette[.amber(50)], in: RoundedRectangle(cornerRadius: 8))
    }
  }

  private func point(_ text: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
      IconView(.shieldCheck, size: 16).foregroundStyle(palette[.emerald(600)]).padding(.top, 2)
      Text(text).font(.web(14)).foregroundStyle(palette.slate(700)).fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// "Connection": GET /health of the AI service, from this iPhone.
private struct SwAiConnectionTest: View {
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var testing = false
  @State private var result: (ok: Bool, text: String)?

  var body: some View {
    SwSettingsCard(t("Connection"), description: t("Checks that this device reaches the AI service.")) {
      WebButton(t("Test the connection"), variant: .outline, loading: testing) { Task { await test() } }
      if let result {
        HStack(spacing: 8) {
          IconView(result.ok ? .circleCheck : .xCircle, size: 16)
          Text(result.text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.web(14))
        .foregroundStyle(result.ok ? palette[.emerald(800)] : palette[.red(700)])
      } else {
        Text(t("Nothing is asked of the AI: this only checks the service answers."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
      }
    }
  }

  private func test() async {
    testing = true
    result = nil
    defer { testing = false }
    do {
      let model = try await withThrowingTaskGroup(of: String?.self) { group in
        group.addTask { [ai = self.model.ai] in try await ai.health() }
        group.addTask {
          try await Task.sleep(for: .seconds(15))
          throw AIError(.network)
        }
        let first = try await group.next() ?? nil
        group.cancelAll()
        return first
      }
      result = (
        true,
        model.map { t("Connected. The AI service answers with {model}.", ["model": $0]) }
          ?? t("Connected. The AI service answers.")
      )
    } catch {
      result = (false, AIAssistant.message(error))
    }
  }
}

/// Settings → Team: whether Maham Books is one app or three, for everyone (`AppLayoutSection`).
struct SwAppLayoutCard: View {
  @Environment(AppModel.self) private var model
  @State private var busy = false
  @State private var confirming = false

  var body: some View {
    let split = model.one.company?["appLayout"] == .string("split")
    let name = model.one.company.map { localName($0) } ?? ""
    SwSettingsCard(t("App layout"), description: t("The apps everyone in {company} sees.", ["company": name])) {
      Switch(
        t("Maham Sales and Maham Inventory as their own apps"),
        description: t(
          "Maham Sales has quotes, orders, invoices, payments received and customers; Maham Inventory has items and stock. Maham Books keeps purchases, cheques, banking, accounting and reports, with invoices under Receivables. Pages, addresses and records stay as they are."
        ), isOn: Binding(get: { split }, set: { asked($0) })
      )
      .disabled(!SwAccess(model).switchesApps || !SwAccess.can(.companies) || busy)
      if !SwAccess(model).switchesApps {
        Text(t("Only the owner or an admin changes the app layout.")).font(.web(14))
      }
    }
    .webDialog(isPresented: $confirming, title: t("Give Sales and Inventory their own apps?")) {
      Text(
        t(
          "Everyone in {company} sees Maham Sales, Maham Books and Maham Inventory in place of Maham Books, on each device once it syncs. Pages, addresses and records stay as they are. You can switch back at any time.",
          ["company": name]))
    } footer: {
      SwConfirmFooter(label: t("Switch on"), onCancel: { confirming = false }) {
        confirming = false
        change(true)
      }
    }
  }

  private func asked(_ on: Bool) {
    if on {
      confirming = true
    } else {
      change(false)
    }
  }

  private func change(_ split: Bool) {
    guard let company = model.one.company else { return }
    busy = true
    Task {
      await SwSave.run(model, done: t("App layout saved")) { ctx in
        SwCompany.save(ctx, SwCompany.withAppLayout(company, split: split))
      }
      busy = false
    }
  }
}

/// `CompanyTypeField`: the line of business, a label next to the company's
/// name: a built-in type, one this or another company on this iPhone uses,
/// or a new one named here.
private struct SwCompanyTypeField: View {
  @Binding var draft: JSONValue
  /// The account's other companies on this iPhone (`SwCompanyTypes.others`).
  let others: [JSONValue]
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var adding = false
  @State private var name = ""
  @State private var nameAr = ""
  /// The type this field set last: another (Reset, a save) closes "New type…".
  @State private var setHere: JSONValue?

  private static let new = "__new__"

  var body: some View {
    Group { content }
      .onChange(of: draft["companyType"]) { _, now in
        if adding && now != setHere {
          adding = false
          name = ""
          nameAr = ""
        }
      }
  }

  @ViewBuilder private var content: some View {
    let current = SwCompany.normalizeType(draft["companyType"])
    // `companyTypeOptions(adding ? companies : [...companies, { companyType: value }], language)`.
    let companies = SwCompanyTypes.companies(model, others: others)
    let options = SwCompany.typeOptions(adding ? companies : companies + [draft], arabic: LanguageStore.shared.isArabic)
    Field(
      t("Company type"), hint: t("Your line of business. Taxes and deadlines don’t change with it."), optional: true
    ) {
      Select(
        selection: Binding(
          get: { adding ? Self.new : (current?["id"]?.string ?? "") },
          set: { choose($0, options) }),
        options: [SelectOption("", t("Not set"))]
          + options.map { SelectOption($0["id"]?.string ?? "", typeName($0)) }
          + [SelectOption(Self.new, t("New type…"))])
    }
    if adding {
      VStack(alignment: .leading, spacing: 12) {
        Field(t("Type name in English")) {
          TextInput(text: Binding(get: { name }, set: { typed(name: $0, nameAr: nameAr) }), placeholder: t("e.g. Facility management"))
        }
        Field(t("Type name in Arabic"), optional: true) {
          TextInput(text: Binding(get: { nameAr }, set: { typed(name: name, nameAr: $0) }), placeholder: "إدارة المرافق")
            .environment(\.layoutDirection, .rightToLeft)
        }
      }
      .padding(16)
      .background(palette.slate(50), in: RoundedRectangle(cornerRadius: 8))
    }
  }

  /// `companyTypeName(type)`: built-in types always use their own names.
  private func typeName(_ type: JSONValue) -> String {
    let id = type["id"]?.string ?? ""
    let own = SwCompany.builtInTypes.first { $0["id"]?.string == id } ?? type
    return localName(own["name"]?.string ?? "", own["nameAr"]?.string)
  }

  private func choose(_ id: String, _ options: [JSONValue]) {
    if id == Self.new {
      adding = true
      let type = SwCompany.newType(name: name, nameAr: nameAr)
      setHere = type
      draft.set("companyType", type)
      return
    }
    adding = false
    draft.set("companyType", options.first { $0["id"]?.string == id })
  }

  private func typed(name: String, nameAr: String) {
    self.name = name
    self.nameAr = nameAr
    let type = SwCompany.newType(name: name, nameAr: nameAr)
    setHere = type
    draft.set("companyType", type)
  }
}
