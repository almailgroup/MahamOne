import MahamKit
import SwiftUI

// Settings → Compliance and files (`ComplianceSettingsDialog`) and
// Settings → Taxes (`TaxSettings`), saved natively.

// MARK: Compliance and files

/// The register's extras with the purposes of documents, and the file
/// finder, saved together as the web's dialog saves them: the purposes
/// first (a name given twice stops everything), then the extras, then the
/// finder. The reminders and drivers' licences are People's settings.
struct SwComplianceSettings: View {
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var extras = false
  @State private var finder = false
  @State private var purposes: [JSONValue] = []
  @State private var base: SwComplianceValues?
  @State private var saving = false

  /// `canChange`: the roles that change Compliance (owners, admins and
  /// accountants), by the role alone as on the website. Staff and viewers
  /// only look at it, so they see the settings as words.
  private var canChange: Bool {
    SwAccess(model).edits && OwnerLimits.roleAccess(.compliance, model.business.company?.role).canEdit
  }

  var body: some View {
    if canChange {
      editor
    } else {
      switchedCard
    }
  }

  /// For those who don't change them (`ComplianceSettingsPage`): who does,
  /// and each switch as on or off.
  private var switchedCard: some View {
    let company = model.one.company
    let role = model.business.company?.role
    let finderOn = company?["fileFinder"] == .bool(true)
    let extrasOn = company?["registerExtras"] == .bool(true)
    var rows: [(label: String, on: Bool)] = [
      (label: t("Find files and papers"), on: finderOn),
      (label: t("Contracts, customers and vehicles"), on: extrasOn),
    ]
    // Kept with the People settings, which don't reach those who don't see People.
    if Roles.canSeePeople(role) {
      rows.append((label: t("Check drivers’ licences"), on: model.one.pePeopleSettings.drivingLicences))
    }
    let shown = rows
    return SwSettingsCard(
      t("Compliance and files"),
      description: t(
        "Reminders and deadlines, drivers’ licences, contracts, customers’ papers and vehicles in the register, and the Files page with files and papers in search, for Books too."
      )
    ) {
      if role == .viewer {
        Text(t("You can view this company but not change it.")).font(.web(14)).foregroundStyle(palette.slate(500))
      } else if role != nil {
        Text(t("Owners, admins and accountants change the compliance settings."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
      }
      VStack(spacing: 0) {
        ForEach(shown.indices, id: \.self) { index in
          let row = shown[index]
          HStack(spacing: 16) {
            Text(row.label).font(.web(14)).foregroundStyle(palette.slate(700))
            Spacer(minLength: 8)
            Text(row.on ? t("Switched on") : t("Switched off"))
              .font(.web(14, row.on ? .medium : .regular))
              .foregroundStyle(row.on ? palette[.emerald(700)] : palette.slate(500))
          }
          .padding(.vertical, 8)
          .overlay(alignment: .top) {
            if index > 0 { Rectangle().fill(palette.slate(100)).frame(height: 1) }
          }
        }
      }
    }
  }

  private var editor: some View {
    let company = model.one.company
    let editable = SwAccess(model).edits && SwAccess.can(.companies, .activities)
    return SwSettingsCard(
      t("Compliance and files"),
      description: t(
        "Reminders and deadlines, drivers’ licences, contracts, customers’ papers and vehicles in the register, and the Files page with files and papers in search, for Books too."
      )
    ) {
      Switch(
        t("Contracts, customers and vehicles"),
        description: t(
          "Company and customer contracts, cost sheets, what each document is for, the company’s vehicles with their papers, and confidential documents only owners, admins and accountants see."
        ), isOn: $extras)
      if extras { purposesList }
      Switch(
        t("Find files and papers"),
        description: t(
          "A Files page lists every file kept with the company’s records, and search also finds files, papers on employees’ records, expenses, fixed assets and security cheques. Staff and viewers never see employees’ files."
        ), isOn: $finder)
      if editable && dirty {
        HStack(spacing: 8) {
          Spacer(minLength: 0)
          WebButton(t("Reset"), variant: .outline) { reset(company) }
          WebButton(t("Save"), loading: saving) { save() }
        }
      }
    }
    .disabled(!editable)
    .onChange(of: company, initial: true) { _, latest in
      if !dirty || base == nil { reset(latest) }
    }
    // Changes not saved yet: the language or company switch asks first.
    .unsavedChanges(editable && dirty)
  }

  private var values: SwComplianceValues { SwComplianceValues(extras: extras, finder: finder, purposes: purposes) }
  private var dirty: Bool { base != values }

  private func reset(_ company: JSONValue?) {
    let start = SwComplianceValues(company)
    extras = start.extras
    finder = start.finder
    purposes = start.purposes
    base = start
  }

  @ViewBuilder
  private var purposesList: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(t("Purposes of documents")).font(.web(14, .medium))
      if purposes.isEmpty {
        Text(t("What documents are for, such as a tender, a site or a bank facility.")).font(.web(12))
      }
      ForEach(purposes.indices, id: \.self) { index in
        purposeRow(index)
      }
      WebButton(t("Add purpose"), icon: .plus, variant: .outline, size: .sm) {
        purposes.append(["id": .string(newId()), "name": "", "nameAr": ""])
      }
    }
  }

  private func purposeRow(_ index: Int) -> some View {
    let archived = purposes[index].flag("archived")
    return HStack(spacing: 8) {
      TextInput(text: field(index, "name"), placeholder: t("Name (English)")).disabled(archived)
      TextInput(text: field(index, "nameAr"), placeholder: t("Name (Arabic)")).disabled(archived)
      WebButton(
        icon: archived ? .archiveRestore : .archive,
        label: archived
          ? t("Restore {name}", ["name": purposes[index].str("name")])
          : t("Archive {name}", ["name": purposes[index].str("name")]), variant: .ghost, size: .iconSmall
      ) {
        purposes[index].set("archived", .bool(!archived))
      }
    }
  }

  private func field(_ index: Int, _ key: String) -> Binding<String> {
    Binding(
      get: { purposes.indices.contains(index) ? purposes[index].str(key) : "" },
      set: { value in
        guard purposes.indices.contains(index) else { return }
        purposes[index].set(key, .string(value))
      })
  }

  private func save() {
    let wanted = values
    saving = true
    Task {
      let ok = await SwSave.run(model, done: t("Settings saved")) { ctx in
        if wanted.extras { try SwCompliance.savePurposes(ctx, wanted.purposes) }
        SwCompliance.setRegisterExtras(ctx, on: wanted.extras)
        SwCompliance.setFileFinder(ctx, on: wanted.finder)
      }
      saving = false
      if ok { reset(model.one.company) }
    }
  }
}

/// What the compliance settings hold.
private struct SwComplianceValues: Equatable {
  var extras: Bool
  var finder: Bool
  var purposes: [JSONValue]

  init(extras: Bool, finder: Bool, purposes: [JSONValue]) {
    self.extras = extras
    self.finder = finder
    self.purposes = purposes
  }

  init(_ company: JSONValue?) {
    extras = company?["registerExtras"] == .bool(true)
    finder = company?["fileFinder"] == .bool(true)
    purposes = company?.list("documentPurposes") ?? []
  }
}

// MARK: Taxes

/// The kinds of tax rate, in the web's order (`TAX_KINDS`, `KIND_TEXT`).
private enum SwTaxKinds {
  static let all: [(value: String, label: String)] = [
    ("standard", "Standard"), ("reduced", "Reduced"), ("zero", "Zero-rated"), ("exempt", "Exempt"),
    ("reverse_charge", "Reverse charge"), ("out_of_scope", "Outside the scope"),
  ]

  /// `taxKind(rate)`: its own kind, else standard above 0%, exempt when named so, else zero-rated.
  static func of(_ rate: JSONValue) -> String {
    if let kind = rate.text("kind") { return kind }
    if rate.num("rate") > 0 { return "standard" }
    return rate.str("name").range(of: "exempt", options: .caseInsensitive) != nil ? "exempt" : "zero"
  }

  static func order(_ kind: String) -> Int {
    all.firstIndex { $0.value == kind } ?? -1
  }
}

/// Settings → Taxes: taxes on or off (at once), the rates (each saved as it
/// changes), and how taxes are applied with the default rates (saved with Save).
struct SwTaxSettings: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    SwCompanyEditor { draft in
      SwTaxFields(draft: draft)
    }
  }
}

private struct SwTaxFields: View {
  @Binding var draft: JSONValue
  @Environment(AppModel.self) private var model
  @State private var busy = false
  @State private var deleting: JSONValue?

  private var rates: [JSONValue] {
    model.one.records(.taxRates).filter { $0.str("companyId") == draft.rid }
  }

  private var editable: Bool { SwAccess(model).edits && SwAccess.can(.companies, .taxRates) }

  var body: some View {
    let enabled = SwCompany.taxesEnabled(draft, rates: rates.count)
    SwSettingsCard(t("Tax"), description: t("Kuwait has no VAT today, so most businesses leave this off.")) {
      Switch(
        t("This business charges tax"),
        description: enabled
          ? t("Invoices and bills can carry tax, and tax returns are available.")
          : t("Invoices and bills have no tax lines, and tax returns are hidden."),
        isOn: Binding(get: { enabled }, set: { switchTaxes($0) })
      )
      .disabled(!editable || busy)
    }
    if enabled {
      ratesCard
      SwSettingsCard(t("How taxes are applied")) {
        Switch(
          t("Tax per line item"), description: t("Choose taxes for each line, needed when items have different rates."),
          isOn: SwBind.flag($draft, ["defaults", "lineTaxes"]))
        Switch(
          t("Tax on the invoice total"), description: t("Apply one or more taxes to the whole invoice."),
          isOn: SwBind.flag($draft, ["defaults", "documentTaxes"]))
        Switch(
          t("Prices include tax"), description: t("Enter prices with tax included; the tax is shown as “includes”."),
          isOn: SwBind.flag($draft, ["defaults", "pricesIncludeTax"]))
      }
    }
  }

  private var sorted: [JSONValue] {
    rates.sorted { a, b in
      if a.str("createdAt") != b.str("createdAt") { return a.str("createdAt") < b.str("createdAt") }
      let (ka, kb) = (SwTaxKinds.order(SwTaxKinds.of(a)), SwTaxKinds.order(SwTaxKinds.of(b)))
      if ka != kb { return ka < kb }
      return a.num("rate") > b.num("rate")
    }
  }

  private var ratesCard: some View {
    Card {
      CardHeader(
        t("Tax rates"),
        description: t(
          "Rates you can pick on invoices and bills. Starred rates are applied to new items. The kind decides where each rate goes on your tax return."
        )
      ) {
        if editable {
          WebButton(t("Add rate"), icon: .plus, variant: .outline, size: .sm) { addRate() }
        }
      }
      CardBody {
        if rates.isEmpty {
          Text(t("No tax rates yet. Add the rates you charge.")).font(.web(14))
        }
        ForEach(sorted.map(Rec.init)) { rate in
          SwTaxRateRow(
            rate: rate.raw, isDefault: defaults.contains(.string(rate.id)), editable: editable,
            onToggleDefault: { toggleDefault(rate.id) }, onDelete: { deleting = rate.raw })
        }
      }
    }
    .webDialog(
      isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
      title: t(
        "Delete {name} {rate}%?",
        ["name": deleting?.str("name") ?? "", "rate": Money.jsString(deleting?.num("rate") ?? 0)]),
      description: t("Existing documents keep their taxes. It will no longer be offered on new items.")
    ) {
      EmptyView()
    } footer: {
      SwConfirmFooter(label: t("Delete"), danger: true, onCancel: { deleting = nil }) { deleteRate() }
    }
  }

  private var defaults: [JSONValue] { draft["defaults"]?["defaultTaxRateIds"]?.array ?? [] }

  private func toggleDefault(_ id: String) {
    let list = defaults
    let next = list.contains(.string(id)) ? list.filter { $0 != .string(id) } : list + [.string(id)]
    draft = SwBind.set(draft, ["defaults", "defaultTaxRateIds"], .array(next))
  }

  /// `saveWith((current) => withTaxes(current, on))`: the draft as it is, with taxes switched.
  private func switchTaxes(_ on: Bool) {
    let next = SwCompany.withTaxes(draft, enabled: on)
    busy = true
    Task {
      let ok = await SwSave.run(model, done: on ? t("Taxes turned on") : t("Taxes turned off")) { ctx in
        SwCompany.save(ctx, next)
      }
      busy = false
      if ok, let saved = model.one.company { draft = saved }
    }
  }

  private func addRate() {
    let name = t("Tax")
    Task {
      await SwSave.run(model) { ctx in SwCompany.addTaxRate(ctx, name: name) }
    }
  }

  private func deleteRate() {
    guard let rate = deleting else { return }
    deleting = nil
    let id = rate.rid
    Task {
      await SwSave.run(model, done: t("Tax rate deleted")) { ctx in SwCompany.deleteTaxRate(ctx, id: id) }
    }
  }
}

/// A tax rate: its name and rate (saved once changed, with the check), its
/// kind (saved at once), whether new items get it, and Delete.
private struct SwTaxRateRow: View {
  let rate: JSONValue
  let isDefault: Bool
  let editable: Bool
  let onToggleDefault: () -> Void
  let onDelete: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var name = ""
  @State private var value: Double = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        // Saved on leaving the field (`onBlur`), as on the website; the check saves it at once.
        TextInput(text: $name, placeholder: t("Tax name"), onFocusChange: { if !$0 && changed { commit() } })
        SwNumberField(value: $value, blankZero: false).frame(width: 100)
        Text(verbatim: "%").font(.web(14)).foregroundStyle(palette.slate(500))
      }
      HStack(spacing: 8) {
        Select(selection: kindBinding, options: SwTaxKinds.all.map { SelectOption($0.value, t($0.label)) })
        WebButton(
          icon: .star, label: isDefault ? t("Remove as default") : t("Make default"),
          variant: isDefault ? .subtle : .ghost, size: .iconSmall
        ) { onToggleDefault() }
        WebButton(icon: .trash2, label: t("Delete {name}", ["name": rate.str("name")]), size: .iconSmall) {
          onDelete()
        }
        if changed {
          WebButton(icon: .check, label: t("Save"), variant: .primary, size: .iconSmall) { commit() }
        }
      }
    }
    .padding(.vertical, 6)
    .disabled(!editable)
    // Leaving the page keeps what was typed, as leaving a field does on the website.
    .onDisappear {
      // Not a rate just deleted: it would come back.
      if editable && changed && model.one.record(.taxRates, rate.rid) != nil { commit() }
    }
    .onChange(of: rate, initial: true) { _, latest in
      name = latest.str("name")
      value = latest.num("rate")
    }
  }

  /// The name is saved only when it has one (`name.trim() && name !== rate.name`).
  private var changed: Bool {
    (!SwText.trim(name).isEmpty && name != rate.str("name")) || value != rate.num("rate")
  }

  private var kindBinding: Binding<String> {
    // The name and rate typed so far go with the kind, never lost to it.
    Binding(
      get: { SwTaxKinds.of(rate) },
      set: {
        var patch = pending
        patch["kind"] = .string($0)
        save(patch)
      })
  }

  /// The name and rate changed here, not saved yet.
  private var pending: [String: JSONValue] {
    var patch: [String: JSONValue] = [:]
    if !SwText.trim(name).isEmpty && name != rate.str("name") { patch["name"] = .string(name) }
    if value != rate.num("rate") { patch["rate"] = .number(value) }
    return patch
  }

  private func commit() {
    save(pending)
  }

  /// `saveTaxRate({ ...rate, ...patch })`.
  private func save(_ patch: [String: JSONValue]) {
    var fields = rate.object ?? [:]
    for (key, field) in patch { fields[key] = field }
    let next = JSONValue.object(fields)
    Task {
      await SwSave.run(model) { ctx in SwCompany.saveTaxRate(ctx, next) }
    }
  }
}

// MARK: People's compliance settings

/// The reminders, statutory deadlines and end-of-service settings, the
/// expiry reminders and the drivers' licence check
/// (`ComplianceSettingsDialog`'s People settings, `savePeopleSettings`).
/// Staff and viewers never have People's settings.
struct SwPeopleComplianceSettings: View {
  @Environment(AppModel.self) private var model
  @State private var days = ""
  @State private var auditMonths = 0.0
  @State private var pifssDay = 0.0
  @State private var divisor = 0.0
  @State private var target = 0.0
  @State private var licences = false
  /// The expiry reminders (#18): People's settings, off until turned on.
  @State private var expiry = SwExpiryDraft()
  @State private var loadedFrom: JSONValue??
  @State private var saving = false

  var body: some View {
    let settings = model.one.pePeopleSettings
    if Roles.canSeePeople(model.business.company?.role) && PwKinds.can(PwKinds.peopleSettings) {
      SwSettingsCard(t("Compliance settings")) {
        Field(
          t("Remind me (days before expiry)"), hint: t("For example 60, 30, 7. Documents can have their own.")
        ) {
          TextInput(text: $days, keyboard: .numbersAndPunctuation).environment(\.layoutDirection, .leftToRight)
        }
        Field(t("Audited statements due"), hint: t("Months after the year end. Check with your auditor.")) {
          SwNumberField(value: $auditMonths, blankZero: false)
        }
        Field(t("PIFSS payment day"), hint: t("Day of the following month. Check with PIFSS.")) {
          SwNumberField(value: $pifssDay, blankZero: false)
        }
        Field(
          t("Working days in a month"),
          hint: t("Turns a monthly wage into a daily wage for end of service (usually 26).")
        ) {
          SwNumberField(value: $divisor, blankZero: false)
        }
        Field(t("Kuwaiti staff target (%)"), hint: t("The Kuwaitization share set for your sector."), optional: true) {
          SwNumberField(value: $target, blankZero: true)
        }
        // The company is in the cloud and its server has the reminders in Updates.
        SwExpiryReminderFields(draft: $expiry, updatesAvailable: model.one.cloud?.has("document_alerts") == true)
        Switch(
          t("Check drivers’ licences"),
          description: t(
            "Employees who drive for work, by their job title or as set on their page, are flagged when they hold no valid driving licence."
          ), isOn: $licences)
        HStack(spacing: 8) {
          Spacer(minLength: 0)
          WebButton(t("Reset"), variant: .outline) { load(settings.raw) }
          WebButton(t("Save"), loading: saving) { Task { await save(settings.raw) } }
        }
      }
      .onChange(of: settings.raw, initial: true) { _, latest in
        if loadedFrom == nil { load(latest) }
      }
    }
  }

  private func load(_ raw: JSONValue?) {
    let settings = PePeopleSettings(raw: raw)
    days = settings.reminderDays.map(String.init).joined(separator: ", ")
    auditMonths = raw?.number("auditFilingMonths") ?? 3
    pifssDay = Double(settings.pifssDueDay)
    divisor = settings.eosDailyDivisor
    target = settings.kuwaitizationTarget ?? 0
    licences = settings.drivingLicences
    expiry = SwExpiryReminders.draft(raw)
    loadedFrom = .some(raw)
  }

  private func save(_ raw: JSONValue?) async {
    guard let companyId = model.one.companyId else { return }
    saving = true
    defer { saving = false }
    // `normalizeReminderDays(normalizeDigits(days).split(/[^\d]+/).map(Number).filter(n => n > 0))`.
    let numbers = Money.normalizeDigits(days).split { !$0.isNumber }.compactMap { Int($0) }.filter { $0 > 0 }
    let reminderDays = PeCompliance.normalizeReminderDays(.array(numbers.map { .number(Double($0)) }))
    var input = raw ?? .object(["companyId": .string(companyId)])
    input.set("companyId", .string(companyId))
    input.set("reminderDays", .array(reminderDays.map { .number(Double($0)) }))
    input.set("auditFilingMonths", .number(auditMonths))
    input.set("pifssDueDay", .number(pifssDay))
    input.set("eosDailyDivisor", .number(divisor))
    input.set("kuwaitizationTarget", target > 0 ? .number(target) : .null)
    input.set("drivingLicences", .bool(licences))
    // `...expirySettings(expiry)`: whatever is off is left out, so nothing changes from before.
    let given = SwExpiryReminders.applying(expiry, to: input)
    if await PwSave.run(model, success: t("Settings saved"), { ctx in try PwSettings.savePeopleSettings(ctx, given) })
      != nil
    {
      loadedFrom = nil
    }
  }
}

/// Compliance settings → expiry reminders (`ExpiryReminderSettings`, #18):
/// lead times by document type, reminders again after expiry, the new copy
/// asked for after a renewal, and the reminders in Updates. Each starts
/// off; off, nothing differs from before.
private struct SwExpiryReminderFields: View {
  @Binding var draft: SwExpiryDraft
  /// The company is in the cloud and its server has the reminders in Updates.
  let updatesAvailable: Bool
  @Environment(\.palette) private var palette
  /// The type chosen to add.
  @State private var adding = ""

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 2) {
        Text(t("Expiry reminders")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
        Text(
          t(
            "For the morning email alerts and the register. Each is off until you turn it on; while off, reminders work as before."
          )
        )
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
      }
      Switch(
        t("Reminders by document type"),
        description: t(
          "Some papers take longer to renew. A type listed here is reminded of on its own days; the others on the days above, and a document’s own days come first."
        ), isOn: Binding(get: { draft.byType }, set: { draft.setByType($0) }))
      if draft.byType { typeList }
      Switch(
        t("Remind again after expiry"),
        description: t(
          "An expired paper is in the next email again every few days until it is renewed, instead of only in Sunday’s summary."
        ), isOn: $draft.remindAgain)
      if draft.remindAgain {
        Field(t("Remind every (days) after expiry")) {
          SwNumberField(value: $draft.repeatDays, blankZero: false).frame(width: 128)
        }
      }
      Switch(
        t("Ask for the new copy after a renewal"),
        description: t(
          "A paper renewed with Renew from today on is marked “New copy missing” until a file is added as its new copy, valid until the new expiry, and the email reminds you of it."
        ), isOn: $draft.newCopy)
      if draft.newCopy {
        Field(t("Ask for the new copy within (days)")) {
          SwNumberField(value: $draft.graceDays, blankZero: false).frame(width: 128)
        }
      }
      if updatesAvailable {
        Switch(
          t("Show the reminders in Updates"),
          description: t(
            "The owner and the approvers who get the changes of the team also find them under the bell, each morning. Employees’ papers show there without names."
          ), isOn: $draft.updates)
      }
    }
    .padding(16)
    .border(palette.slate(200), in: shape)
  }

  /// Each type listed with its days, and a type to add.
  private var typeList: some View {
    let free = draft.freeTypes
    return VStack(alignment: .leading, spacing: 8) {
      ForEach(draft.rows) { row in
        typeRow(row)
      }
      if !free.isEmpty {
        HStack(spacing: 8) {
          Select(
            selection: $adding,
            options: [SelectOption("", t("Choose a document type…"))]
              + free.map { SelectOption($0, t(SwDocTypes.info($0).label)) }
          )
          .accessibilityLabel(Text(t("Document type")))
          WebButton(t("Add type"), icon: .plus, variant: .outline, size: .sm) {
            draft.addType(adding)
            adding = ""
          }
          .disabled(adding.isEmpty)
        }
      }
      Text(t("For example 90, 60, 30, 7. Up to five reminders a type."))
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
    }
  }

  private func typeRow(_ row: SwExpiryRow) -> some View {
    let label = t(SwDocTypes.info(row.type).label)
    return HStack(spacing: 8) {
      Text(label)
        .font(.web(14))
        .foregroundStyle(palette.slate(800))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
      TextInput(text: days(row.type), keyboard: .numbersAndPunctuation)
        .environment(\.layoutDirection, .leftToRight)
        .frame(width: 140)
        .accessibilityLabel(Text(t("Days before expiry for {type}", ["type": label])))
      WebButton(icon: .x, label: t("Remove {name}", ["name": label]), variant: .ghost, size: .iconSmall) {
        draft.rows.removeAll { $0.type == row.type }
      }
    }
  }

  /// A listed type's days as typed (each type is listed once).
  private func days(_ type: String) -> Binding<String> {
    Binding(
      get: { draft.rows.first { $0.type == type }?.days ?? "" },
      set: { value in
        guard let index = draft.rows.firstIndex(where: { $0.type == type }) else { return }
        draft.rows[index].days = value
      })
  }
}
