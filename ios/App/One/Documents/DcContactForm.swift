import MahamKit
import SwiftUI
import UIKit

// The client and vendor form (`src/features/clients/client-form.tsx`), as
// its own page (`/clients/new`, `/clients/:id/edit`, `/vendors/…`) and as the
// editors' quick "New client" / "New vendor" sheet. Saving goes through the
// port of the web's `saveClient`.

/// `CONTACT_COPY`: the words of each kind of contact.
struct DcContactCopy {
  let kind: ContactKind

  var title: String { kind == .vendor ? "Vendors" : "Clients" }
  var newLabel: String { kind == .vendor ? "New vendor" : "New client" }
  var saveLabel: String { kind == .vendor ? "Save vendor" : "Save client" }
  var added: String { kind == .vendor ? "Vendor {name} added" : "Client {name} added" }
  var notFound: String { kind == .vendor ? "This vendor could not be found." : "This client could not be found." }
  var back: String { kind == .vendor ? "Back to vendors" : "Back to clients" }
  var quickHint: String {
    kind == .vendor
      ? "You can add more details later from the Vendors page." : "You can add more details later from the Clients page."
  }
}

@MainActor
enum DcContacts {
  /// A new contact of the kind (`createClient` with `contactRoles(kind)`), its first person primary.
  nonisolated static func blank(_ ctx: WriteContext, company: JSONValue, kind: ContactKind, name: String) -> JSONValue {
    let country = company.obj("address")?.str("country") ?? ""
    var overrides: [String: JSONValue] = [
      "id": .string(ctx.newId()), "name": .string(name), "contacts": .array([person(primary: true)]),
      "address": Geo.emptyAddress(country),
    ]
    if kind == .vendor {
      overrides["isCustomer"] = false
      overrides["isVendor"] = true
    } else {
      overrides["isCustomer"] = true
    }
    return Defaults.createClient(companyId: company.rid, overrides, now: ctx.now)
  }

  /// `newContact(primary)`: a person at the contact.
  nonisolated static func person(primary: Bool) -> JSONValue {
    .object([
      "id": .string(MahamKit.shortId()), "name": "", "email": "", "phone": "", "primary": .bool(primary),
    ])
  }

  /// The people kept when saving: those with a name, an email or a phone.
  nonisolated static func cleaned(_ contact: JSONValue) -> JSONValue {
    let people = contact.list("contacts").filter { person in
      !person.str("name").trimmingCharacters(in: .whitespaces).isEmpty
        || !person.str("email").trimmingCharacters(in: .whitespaces).isEmpty
        || !person.str("phone").trimmingCharacters(in: .whitespaces).isEmpty
    }
    return DcDocuments.applying(contact, [("contacts", .array(people))])
  }

  /// `taxIdLabel(company)`.
  static func taxIdLabel(_ company: JSONValue?) -> String {
    let label = (company?.str("taxIdLabel") ?? "").trimmingCharacters(in: .whitespaces)
    if label.isEmpty { return t("Tax ID") }
    return ["Tax card no.", "VAT No.", "Tax ID", "Tax No."].contains(label) ? t(label) : label
  }
}

/// `/clients/new`, `/clients/:id/edit`, `/vendors/new`, `/vendors/:id/edit`.
struct DcContactFormPage: View {
  let kind: ContactKind
  let id: String?
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var contact: JSONValue?
  @State private var original: JSONValue?
  /// What the page that opened it handed over.
  @State private var handed: NewIntent.Handed?
  @State private var nameError: String?
  @State private var saving = false
  @State private var missing = false
  @State private var confirm: DcConfirm?

  init(kind: ContactKind, id: String?) {
    self.kind = kind
    self.id = id
  }

  var body: some View {
    let copy = DcContactCopy(kind: kind)
    content(copy)
      .task(id: model.one.revision) { await load() }
      // Changes not saved yet: the language or company switch asks first.
      .unsavedChanges(contact != original)
      .dcConfirm($confirm)
  }

  @ViewBuilder
  private func content(_ copy: DcContactCopy) -> some View {
    if let contact {
      WebPage(spacing: 16) {
        PageHeader(title(copy, contact), breadcrumb: t(copy.title), onBreadcrumb: { cancel() })
        Card {
          CardBody {
            DcContactFields(
              kind: kind, contact: binding(contact), nameError: nameError, compact: false, autoFocus: id == nil)
          }
        }
      }
      .stickyActions {
        WebButton(t("Cancel"), variant: .ghost) { cancel() }
        WebButton(t("Save"), loading: saving) { Task { await save(copy) } }
      }
    } else if missing {
      WebPage {
        RecordNotFoundCard(
          notFound: RecordNotFound(message: t(copy.notFound), back: t(copy.back), route: .contacts(kind)))
      }
    } else {
      WebPage { Card { DataLoadingRow() } }
    }
  }

  private func title(_ copy: DcContactCopy, _ contact: JSONValue) -> String {
    id != nil && !contact.str("name").isEmpty ? t("Edit {name}", ["name": contact.str("name")]) : t(copy.newLabel)
  }

  private func binding(_ fallback: JSONValue) -> Binding<JSONValue> {
    Binding(get: { contact ?? fallback }, set: { contact = $0 })
  }

  private func load() async {
    guard contact == nil, !missing else { return }
    let one = model.one
    if let id {
      guard let found = one.record(.clients, id) else {
        missing = one.hasData && one.phase == .ready
        return
      }
      contact = found
      original = found
    } else {
      guard let company = one.company else { return }
      let shown = kind
      let handed = self.handed ?? NewIntent.takeAll()
      self.handed = handed
      let said = handed.said.name
      let blank = try? await one.write { ctx in DcContacts.blank(ctx, company: company, kind: shown, name: "") }
      guard contact == nil else { return }
      original = blank
      contact = blank
      if !said.isEmpty { contact?.set("name", .string(said)) }
    }
  }

  private func cancel() {
    if contact != original {
      confirm = DcConfirm(
        title: t("Discard unsaved changes?"), description: t("You have changes that have not been saved yet."),
        confirmLabel: t("Discard changes"), cancelLabel: t("Keep editing"), danger: true
      ) { [router, kind] in router.back(or: .contacts(kind)) }
    } else {
      router.back(or: .contacts(kind))
    }
  }

  private func save(_ copy: DcContactCopy) async {
    guard let contact, !saving else { return }
    if contact.str("name").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      nameError = t("Please enter a name.")
      model.toast = Toast(kind: .error, message: t("Please fix the highlighted fields."))
      return
    }
    nameError = nil
    saving = true
    defer { saving = false }
    let input = DcContacts.cleaned(contact)
    do {
      let saved = try await model.one.write { ctx in try DcRecords.saveClient(ctx, input) }
      model.confirm(t("{name} saved", ["name": saved.str("name")]))
      original = self.contact
      router.leaveForm(for: Route.contact(kind, id: saved.rid))
    } catch {
      DcWrite.fail(model, error)
    }
  }
}

/// The editors' quick "New client" (or vendor): the main fields, saved at once.
struct DcContactSheet: View {
  let kind: ContactKind
  let name: String
  let onSaved: (JSONValue) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var contact: JSONValue?
  @State private var nameError: String?
  @State private var saving = false

  init(kind: ContactKind, name: String, onSaved: @escaping (JSONValue) -> Void) {
    self.kind = kind
    self.name = name
    self.onSaved = onSaved
  }

  var body: some View {
    let copy = DcContactCopy(kind: kind)
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(t(copy.quickHint)).font(.web(14)).foregroundStyle(palette.slate(500))
          if let contact {
            DcContactFields(kind: kind, contact: binding(contact), nameError: nameError, compact: true, autoFocus: true)
          } else {
            Spinner(t("Loading…"))
          }
        }
        .padding(16)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(t(copy.newLabel))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(t("Cancel")) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(t(copy.saveLabel)) { Task { await save(copy) } }
            .disabled(saving || contact == nil)
        }
      }
    }
    .task { await load() }
  }

  private func binding(_ fallback: JSONValue) -> Binding<JSONValue> {
    Binding(get: { contact ?? fallback }, set: { contact = $0 })
  }

  private func load() async {
    guard contact == nil, let company = model.one.company else { return }
    let shown = kind
    let typed = name
    contact = try? await model.one.write { ctx in DcContacts.blank(ctx, company: company, kind: shown, name: typed) }
  }

  private func save(_ copy: DcContactCopy) async {
    guard let contact, !saving else { return }
    if contact.str("name").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      nameError = t("Please enter a name.")
      return
    }
    saving = true
    defer { saving = false }
    let input = DcContacts.cleaned(contact)
    do {
      let saved = try await model.one.write { ctx in try DcRecords.saveClient(ctx, input) }
      model.confirm(t(copy.added, ["name": saved.str("name")]))
      onSaved(saved)
      dismiss()
    } catch {
      DcWrite.fail(model, error)
    }
  }
}

/// `ClientForm`: names, people, address, tax and Civil ID, phone; with
/// `compact` off also the website, currency, terms, language, tax exemption,
/// roles, credit control, retention and notes.
struct DcContactFields: View {
  let kind: ContactKind
  @Binding var contact: JSONValue
  let nameError: String?
  let compact: Bool
  /// A new contact: the form opens with the name typed in (the web's `autoFocus`), the rest folded.
  var autoFocus = false
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  /// The row shown when the contact has no people (`[newContact(true)]`),
  /// kept only once something is typed in it.
  @State private var blank = DcContacts.person(primary: true)
  /// "Different shipping address", as chosen here; at first, on when one is filled in.
  @State private var showShipping: Bool?

  var body: some View {
    let company = model.one.company
    let customer = contact["isCustomer"]?.bool != false
    let vendor = contact.flag("isVendor")
    VStack(alignment: .leading, spacing: 16) {
      Field(
        kind == .vendor ? t("Vendor name") : t("Client name"),
        hint: kind == .vendor ? t("Company or person you buy from.") : t("Company or person you are billing."),
        error: nameError
      ) {
        DcNameInput(text: $contact.dcString("name"), autoFocus: autoFocus)
      }
      Field(t("Phone (main)"), optional: true) {
        DcTextField(text: $contact.dcString("phone"), keyboard: .phonePad, leftToRight: true)
      }
      people
      MoreFields(
        compact ? t("Arabic name, address, tax and Civil ID") : t("Arabic name, address, currency, payment terms and more"),
        folds: autoFocus, needs: civilIdError != nil
      ) {
        Field(t("Arabic name"), hint: t("Printed on Arabic and bilingual documents."), optional: true) {
          TextInput(text: $contact.dcString("nameAr"))
            .environment(\.layoutDirection, .rightToLeft)
        }
        DcAddressFields(title: customer ? t("Billing address") : t("Address"), address: $contact.dcObject("address"))
        if customer { shipping }
        Field(DcContacts.taxIdLabel(company), optional: true) {
          TextInput(text: $contact.dcString("taxId"))
        }
        Field(
          t("Civil ID"), hint: t("For individual customers and cheque drawers."), error: civilIdError, optional: true
        ) {
          DcTextField(text: civilIdBinding, keyboard: .numberPad, leftToRight: true)
        }
        if !compact {
          more(company: company, customer: customer, vendor: vendor)
        }
      }
    }
  }

  /// At most 14 characters (`maxLength={14}`).
  private var civilIdBinding: Binding<String> {
    Binding<String>(
      get: { contact.str("civilId") },
      set: { typed in contact.set("civilId", .string(String(typed.prefix(14)))) })
  }

  private var civilIdError: String? {
    let civilId = contact.str("civilId").trimmingCharacters(in: .whitespaces)
    return !civilId.isEmpty && !Kuwait.isValidCivilId(civilId)
      ? t("This Civil ID does not look right. Check the 12 digits.") : nil
  }

  /// `value.contacts.length ? value.contacts : [newContact(true)]`.
  private var shownPeople: [JSONValue] {
    let stored = contact.list("contacts")
    return stored.isEmpty ? [blank] : stored
  }

  private var people: some View {
    let list = shownPeople
    return VStack(alignment: .leading, spacing: 12) {
      Text(t("Contacts")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
      ForEach(DcIndexed.list(list)) { row in
        DcPersonRow(
          person: personBinding(row.record.rid), canRemove: list.count > 1,
          onPrimary: { makePrimary(row.record.rid) },
          onRemove: { contact.set("contacts", .array(shownPeople.filter { $0.rid != row.record.rid })) })
      }
      WebButton(t("Add contact"), icon: .plus, variant: .ghost, size: .sm) {
        contact.set("contacts", .array(shownPeople + [DcContacts.person(primary: false)]))
      }
    }
  }

  private func personBinding(_ id: String) -> Binding<JSONValue> {
    Binding<JSONValue>(
      get: { shownPeople.first { $0.rid == id } ?? .null },
      set: { person in
        contact.set("contacts", .array(shownPeople.map { $0.rid == id ? person : $0 }))
      })
  }

  private func makePrimary(_ id: String) {
    let people = shownPeople.map { DcDocuments.applying($0, [("primary", .bool($0.rid == id))]) }
    contact.set("contacts", .array(people))
  }

  @ViewBuilder
  private var shipping: some View {
    Switch(t("Different shipping address"), isOn: shippingBinding)
    if shippingBinding.wrappedValue {
      DcAddressFields(title: nil, address: $contact.dcObject("shippingAddress"))
    }
  }

  private var shippingBinding: Binding<Bool> {
    Binding<Bool>(
      get: { showShipping ?? !Geo.isAddressEmpty(contact["shippingAddress"]) },
      set: { on in
        showShipping = on
        let country = contact.obj("address")?.str("country") ?? ""
        if on {
          if contact.obj("shippingAddress") == nil { contact.set("shippingAddress", Geo.emptyAddress(country)) }
        } else {
          contact.set("shippingAddress", JSONValue.null)
        }
      })
  }

  @ViewBuilder
  private func more(company: JSONValue?, customer: Bool, vendor: Bool) -> some View {
    let companyCurrency = company?.str("currency") ?? "KWD"
    let termsDefault = (company?.obj("defaults")?.num("paymentTermsDays") ?? 30).wholeCount
    Field(t("Website"), optional: true) {
      DcTextField(text: $contact.dcString("website"), keyboard: .URL, leftToRight: true)
    }
    Field(t("Currency"), hint: t("Leave as default to use {currency}.", ["currency": companyCurrency])) {
      HStack(spacing: 8) {
        Select(selection: currencyBinding(companyCurrency), options: DcOptions.currencies())
        if contact.text("currency") != nil {
          WebButton(t("Default"), variant: .ghost, size: .sm) { contact.set("currency", .null) }
        }
      }
    }
    Field(t("Payment terms (days)"), hint: tp(termsDefault, "Default: {count} day", "Default: {count} days")) {
      HStack(spacing: 8) {
        DcAmountField(value: termsBinding(Double(termsDefault)), allowNegative: false)
        if contact["paymentTermsDays"]?.double != nil {
          WebButton(t("Default"), variant: .ghost, size: .sm) { contact.set("paymentTermsDays", .null) }
        }
      }
    }
    if customer {
      Field(t("Document language")) {
        Select(selection: languageBinding, options: languageOptions)
      }
    }
    Switch(
      t("Tax exempt"),
      description: vendor && !customer
        ? t("Not registered for tax: their bills never include tax.") : t("Taxes are never applied to their documents."),
      isOn: $contact.dcBool("taxExempt"))
    Switch(t("Client"), description: t("You send them quotes and invoices."), isOn: roleBinding("isCustomer"))
      .disabled(customer && !vendor)
    Switch(t("Vendor"), description: t("You record their bills and pay them."), isOn: roleBinding("isVendor"))
      .disabled(vendor && !customer)
    if customer { creditControl(companyCurrency) }
    retention(customer: customer, vendor: vendor)
    Field(t("Internal notes"), hint: t("Only visible to you.")) {
      DcTextArea(text: $contact.dcString("notes"), lines: 3)
    }
  }

  private func currencyBinding(_ companyCurrency: String) -> Binding<String> {
    Binding<String>(
      get: { contact.text("currency") ?? companyCurrency },
      set: { currency in
        contact.set("currency", currency == companyCurrency ? JSONValue.null : JSONValue.string(currency))
      })
  }

  private func termsBinding(_ fallback: Double) -> Binding<Double> {
    Binding<Double>(
      get: { contact["paymentTermsDays"]?.double ?? fallback },
      set: { days in contact.set("paymentTermsDays", .number(max(0, days.rounded()))) })
  }

  private var languageOptions: [SelectOption<String>] {
    let languages: [(String, String)] = [
      ("ar-en", "Arabic and English"), ("ar", "Arabic"), ("en", "English"), ("fr", "French"), ("es", "Spanish"),
      ("de", "German"), ("pt", "Portuguese"), ("it", "Italian"), ("nl", "Dutch"),
    ]
    return [SelectOption("", t("Company default"))] + languages.map { SelectOption($0.0, t($0.1)) }
  }

  private var languageBinding: Binding<String> {
    Binding<String>(
      get: { contact.text("language") ?? "" },
      set: { language in contact.set("language", language.isEmpty ? JSONValue.null : JSONValue.string(language)) })
  }

  /// A contact always keeps at least one role.
  private func roleBinding(_ key: String) -> Binding<Bool> {
    Binding<Bool>(
      get: { key == "isCustomer" ? contact["isCustomer"]?.bool != false : contact.flag("isVendor") },
      set: { on in contact.set(key, .bool(on)) })
  }

  @ViewBuilder
  private func creditControl(_ companyCurrency: String) -> some View {
    let limited = contact["creditLimit"]?.double != nil
    VStack(alignment: .leading, spacing: 12) {
      Text(t("Credit control")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
      Switch(
        t("Set a credit limit"), description: t("You are warned before an invoice or sales order takes them over it."),
        isOn: limitBinding)
      if limited {
        Field(
          t("Credit limit"),
          hint: t("Open balance plus cheques not yet cleared, in {currency}.", ["currency": companyCurrency])
        ) {
          DcAmountField(value: $contact.dcDouble("creditLimit"), allowNegative: false)
        }
      }
      Switch(
        t("Credit hold"), description: t("New invoices and sales orders need an override."),
        isOn: $contact.dcBool("creditHold"))
    }
  }

  private var limitBinding: Binding<Bool> {
    Binding<Bool>(
      get: { contact["creditLimit"]?.double != nil },
      set: { on in
        contact.set("creditLimit", on ? JSONValue.number(contact["creditLimit"]?.double ?? 0) : JSONValue.null)
      })
  }

  @ViewBuilder
  private func retention(customer: Bool, vendor: Bool) -> some View {
    let held = DcRules.contactRetention(contact) > 0
    let kindKey = contact.text("retentionKind") ?? "tax"
    VStack(alignment: .leading, spacing: 12) {
      Text(t("Retention")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
      Switch(
        customer && !vendor
          ? t("This client holds back a retention")
          : vendor && !customer ? t("You hold back a retention from this vendor") : t("Hold back a retention"),
        description: t("A share of each invoice or bill is held until a clearance certificate or the handover."),
        isOn: retentionBinding)
      if held {
        Field(t("Retention (%)")) {
          DcAmountField(value: retentionPercent)
        }
        Field(
          t("Held until"),
          hint: kindKey == "contract"
            ? t("Held until handover of the work.") : t("Held until the Ministry of Finance clearance certificate is shown.")
        ) {
          Select(
            selection: $contact.dcString("retentionKind"),
            options: [SelectOption("tax", t("Tax retention")), SelectOption("contract", t("Contract retention"))])
        }
      }
    }
  }

  private var retentionBinding: Binding<Bool> {
    Binding<Bool>(
      get: { DcRules.contactRetention(contact) > 0 },
      set: { on in
        if on {
          contact.set("retentionPercent", .number(5))
          contact.set("retentionKind", .string(contact.text("retentionKind") ?? "tax"))
        } else {
          contact.set("retentionPercent", .null)
        }
      })
  }

  private var retentionPercent: Binding<Double> {
    Binding<Double>(
      get: { contact.num("retentionPercent") },
      set: { percent in contact.set("retentionPercent", .number(min(max(percent, 0), 100))) })
  }
}

/// The contact's name field: a new contact's has the keyboard up as the
/// form opens (`autoFocus`).
private struct DcNameInput: View {
  @Binding var text: String
  let autoFocus: Bool
  @FocusState private var focused: Bool

  var body: some View {
    TextField("", text: $text)
      .fieldAccessibilityLabel()
      .focused($focused)
      .padding(.horizontal, 12)
      .modifier(InputChrome(focused: focused))
      .contentShape(Rectangle())
      .onTapGesture { focused = true }
      .task { if autoFocus { focused = true } }
  }
}

/// A person at the contact: name, email, phone, the primary star and remove.
struct DcPersonRow: View {
  @Binding var person: JSONValue
  let canRemove: Bool
  let onPrimary: () -> Void
  let onRemove: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    VStack(alignment: .leading, spacing: 10) {
      Field(t("Name")) { TextInput(text: $person.dcString("name")) }
      Field(t("Email")) {
        DcTextField(text: $person.dcString("email"), keyboard: .emailAddress, leftToRight: true)
      }
      Field(t("Phone")) {
        DcTextField(text: $person.dcString("phone"), keyboard: .phonePad, leftToRight: true)
      }
      HStack(spacing: 4) {
        WebButton(
          icon: .star, label: person.flag("primary") ? t("Primary contact") : t("Make primary contact")
        ) { onPrimary() }
        .foregroundStyle(person.flag("primary") ? palette[.amber(500)] : palette.slate(500))
        if canRemove {
          WebButton(icon: .trash2, label: t("Remove contact")) { onRemove() }
        }
      }
    }
    .padding(12)
    .overlay { shape.stroke(palette.slate(200), lineWidth: 1) }
  }
}

/// `AddressFields`: in Kuwait (the country, or none yet) the Kuwaiti
/// address (`KuwaitAddressFields`); elsewhere two lines, city, state, postal
/// code and country.
struct DcAddressFields: View {
  let title: String?
  @Binding var address: JSONValue
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let title {
        Text(title).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
      }
      if address.str("country").isEmpty || address.str("country").uppercased() == "KW" {
        DcKuwaitAddressFields(address: $address)
      } else {
        otherFields
      }
    }
  }

  @ViewBuilder private var otherFields: some View {
    VStack(alignment: .leading, spacing: 12) {
      Field(t("Address line 1")) { TextInput(text: $address.dcString("line1")) }
      Field(t("Address line 2"), optional: true) { TextInput(text: $address.dcString("line2")) }
      Field(t("City")) { TextInput(text: $address.dcString("city")) }
      Field(t("State / region"), optional: true) { TextInput(text: $address.dcString("state")) }
      Field(t("Postal code")) { DcTextField(text: $address.dcString("postalCode"), leftToRight: true) }
      Field(t("Country")) { CountryField(country: $address.dcString("country")) }
    }
  }
}

/// `CountrySelect` (src/components/fields.tsx): Kuwait first, then the
/// other GCC countries, then the rest; an Arabic name found by its code and
/// English name too.
@MainActor
enum CountryChoices {
  private static var cache: [String: [ComboOption]] = [:]

  static func options() -> [ComboOption] {
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    if let cached = cache[language] { return cached }
    let first = ["KW", "SA", "AE", "BH", "QA", "OM"]
    let english = Dictionary(
      Geo.countryOptions(locale: "en").map { ($0.value, $0.label) }, uniquingKeysWith: { a, _ in a })
    let all = Geo.countryOptions(locale: language).map { option in
      ComboOption(value: option.value, label: option.label, keywords: "\(option.value) \(english[option.value] ?? "")")
    }
    let options = first.compactMap { code in all.first { $0.value == code } } + all.filter { !first.contains($0.value) }
    cache[language] = options
    return options
  }
}

/// An address's country, in `CountryChoices`' order, from the iPhone's own list.
struct CountryField: View {
  @Binding var country: String

  var body: some View {
    let choices = CountryChoices.options().map { SelectOption($0.value, $0.label) }
    Select(selection: $country, options: country.isEmpty ? [SelectOption("", t("Select a country"))] + choices : choices)
  }
}

/// `KuwaitAddressFields` (src/components/fields.tsx): governorate, area,
/// block, street, avenue, building, floor, office or flat, a landmark, the
/// PACI number, P.O. Box, postal code and country. The governorate is kept
/// in `state` by its English name, the area in `city` (a known area by its
/// English name, whichever language it was typed in), the landmark in
/// `line1` and the P.O. Box in `line2`.
struct DcKuwaitAddressFields: View {
  @Binding var address: JSONValue
  @Environment(\.palette) private var palette

  var body: some View {
    let language: Bilingual.Language = LanguageStore.shared.isArabic ? .ar : .en
    let state = address.str("state")
    let governorate = Kuwait.findGovernorate(state)
    VStack(alignment: .leading, spacing: 12) {
      Field(t("Governorate")) {
        Select(
          selection: Binding(
            get: { governorate?.name.en ?? state },
            set: { address.set("state", .string($0)) }),
          options: governorates(state: state, known: governorate != nil, language: language))
      }
      Field(t("Area")) {
        VStack(alignment: .leading, spacing: 6) {
          TextInput(text: area)
          suggestions(governorate, language: language)
        }
      }
      pair(short("block", t("Block")), short("street", t("Street")))
      pair(short("avenue", t("Avenue"), optional: true), short("building", t("Building")))
      pair(short("floor", t("Floor"), optional: true), short("unit", t("Office / flat"), optional: true))
      Field(t("Building name or landmark"), optional: true) { TextInput(text: $address.dcString("line1")) }
      Field(t("PACI number"), hint: t("On the Civil ID address sticker"), optional: true) {
        DcTextField(text: $address.dcString("paci"), keyboard: .numberPad, leftToRight: true)
      }
      pair(
        Field(t("P.O. Box"), optional: true) { TextInput(text: $address.dcString("line2")) },
        Field(t("Postal code"), optional: true) {
          DcTextField(text: $address.dcString("postalCode"), keyboard: .numberPad, leftToRight: true)
        })
      Field(t("Country")) {
        CountryField(
          country: Binding(
            get: { address.str("country").isEmpty ? "KW" : address.str("country") },
            set: { address.set("country", .string($0)) }))
      }
    }
  }

  /// "Select…", the one kept when it isn't a governorate, then the six.
  private func governorates(state: String, known: Bool, language: Bilingual.Language) -> [SelectOption<String>] {
    var options = [SelectOption("", t("Select…"))]
    if !known && !state.isEmpty { options.append(SelectOption(state, state)) }
    options += Kuwait.governorates.map { SelectOption($0.name.en, $0.name[language]) }
    return options
  }

  /// The area as typed; a known one is kept by its English name.
  private var area: Binding<String> {
    Binding(
      get: { address.str("city") },
      set: { typed in
        let known = Self.areas(Kuwait.findGovernorate(address.str("state"))).first { $0.ar == typed || $0.en == typed }
        address.set("city", .string(known?.en ?? typed))
      })
  }

  private static func areas(_ governorate: Kuwait.Governorate?) -> [Bilingual] {
    governorate?.areas ?? Kuwait.governorates.flatMap(\.areas)
  }

  /// The web's list of areas under the field: up to five matching what is
  /// typed (in the governorate chosen), gone once a known area is in.
  @ViewBuilder
  private func suggestions(_ governorate: Kuwait.Governorate?, language: Bilingual.Language) -> some View {
    let typed = address.str("city").trimmingCharacters(in: .whitespaces)
    let areas = Self.areas(governorate)
    let known = areas.contains { $0.en == typed || $0.ar == typed }
    let matches =
      typed.isEmpty || known
      ? []
      : Array(areas.filter { $0.en.localizedCaseInsensitiveContains(typed) || $0.ar.contains(typed) }.prefix(5))
    if !matches.isEmpty {
      FlowLayout(spacing: 6, lineSpacing: 6) {
        ForEach(matches, id: \.en) { match in
          Button {
            Haptics.play(.tap)
            address.set("city", .string(match.en))
          } label: {
            Text(match[language])
              .font(.web(13, .medium))
              .foregroundStyle(palette.slate(700))
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(palette.slate(100), in: Capsule())
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  private func short(_ key: String, _ label: String, optional: Bool = false) -> some View {
    Field(label, optional: optional) { TextInput(text: $address.dcString(key)) }
  }

  /// Two short fields side by side.
  private func pair(_ first: some View, _ second: some View) -> some View {
    HStack(alignment: .top, spacing: 12) {
      first.frame(maxWidth: .infinity, alignment: .leading)
      second.frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

extension Binding where Value == JSONValue {
  /// A nested object of the record (an address); empty when missing.
  func dcObject(_ key: String) -> Binding<JSONValue> {
    Binding<JSONValue>(
      get: {
        if let value = wrappedValue[key], value.object != nil { return value }
        return .object([:])
      },
      set: { value in
        var record = wrappedValue
        record.set(key, value)
        wrappedValue = record
      })
  }
}
