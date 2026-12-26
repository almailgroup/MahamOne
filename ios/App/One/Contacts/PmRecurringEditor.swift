import MahamKit
import SwiftUI
import UIKit

// The recurring invoice editor (`src/apps/books/pages/recurring/editor.tsx`)
// and the list's actions (`recurring/list.tsx`): the schedule, the invoice
// template's items and totals, its notes; pausing, resuming, issuing the next
// invoice now and deleting. Saving goes through the ports of the web's
// recurring writes (MahamKit/Write/Payments), then creates what is due, as
// the web's editor does.

/// What the recurring pages share.
@MainActor
enum PmRecurringActions {
  /// The generation under way, if any: the next one waits for it.
  private static var running: Task<[JSONValue], Never>?

  /// `generateDueInvoices(companyId)`: every invoice that is due, catching up
  /// missed periods. One run at a time, so two runs (the app opening, a
  /// schedule saved) never issue the same invoice. The invoices made.
  @discardableResult
  static func generate(_ model: AppModel) async -> [JSONValue] {
    let previous = running
    let task = Task { @MainActor () -> [JSONValue] in
      _ = await previous?.value
      return await generateNow(model)
    }
    running = task
    return await task.value
  }

  /// Each invoice saved, marked as sent and its profile moved on in a write
  /// of its own, as the web's `issueNow` does it in a transaction of its own:
  /// one the rules refuse (a locked period, a role, an approval rule) leaves
  /// nothing of itself and doesn't stop the other profiles.
  private static func generateNow(_ model: AppModel) async -> [JSONValue] {
    guard PmUI.recurring, PmUI.edits(model), let companyId = model.one.companyId,
      let found = model.one.peek({ ctx in (PmRecurring.profiles(ctx, companyId: companyId).map(\.rid), ctx.today) })
    else { return [] }
    let (ids, asOf) = found
    let tr = PmUI.words
    var created: [JSONValue] = []
    for id in ids {
      // Guard against runaway loops (a weekly profile left for years).
      var tries = 0
      while tries < 120 {
        tries += 1
        // Read again before each: the profile as the last invoice left it.
        // Not once the app is in the background: iOS may stop it there for
        // hours, and a run that carried on afterwards would work from the
        // copy as it was then. What is left is made when the app is back,
        // once it has synced (PmRecurringOnOpen.swift).
        guard model.one.companyId == companyId, UIApplication.shared.applicationState != .background,
          model.one.peek({ ctx in PmRecurring.isDue(ctx, profileId: id, asOf: asOf) }) == true,
          let invoice = try? await model.one.write({ ctx in try PmRecurring.issueNow(ctx, profileId: id, tr: tr) })
        else { break }
        created.append(invoice)
      }
    }
    return created
  }

  /// Saves the profile from the editor, then creates what is due now; the web's toast.
  static func save(_ model: AppModel, _ profile: JSONValue) async -> Bool {
    do {
      try PmRecurring.checkProfile(profile)
      let saved = try await model.one.write { ctx in try PmRecurring.saveProfile(ctx, profile) }
      let created = await generate(model).count
      let next = model.one.record(.recurring, saved.rid)?.text("nextIssueDate") ?? saved.text("nextIssueDate")
      if created > 0 {
        model.confirm(tp(created, "Saved — {count} invoice created now", "Saved — {count} invoices created now"))
      } else {
        model.confirm(t("Saved — next invoice on {date}", ["date": model.one.format.date(next)]))
      }
      return true
    } catch {
      PmUI.fail(model, error)
      return false
    }
  }

  /// The invoice the template makes, for its lines and totals (`templateDoc`).
  static func templateDoc(_ profile: JSONValue) -> JSONValue {
    let template = profile.obj("template") ?? .object([:])
    return [
      "type": "invoice", "status": "draft", "clientId": profile["clientId"] ?? "", "currency": template["currency"] ?? "KWD",
      "items": template["items"] ?? [], "discount": template["discount"] ?? 0,
      "discountType": template["discountType"] ?? "percent", "taxes": template["taxes"] ?? [],
      "charges": template["charges"] ?? [], "pricesIncludeTax": template["pricesIncludeTax"] ?? false, "deposit": 0,
      "totals": Defaults.emptyTotals(),
    ]
  }

  /// The template with what the lines and totals changed.
  static func applying(_ doc: JSONValue, to profile: JSONValue) -> JSONValue {
    var template = profile.obj("template") ?? .object([:])
    for key in ["items", "discount", "discountType", "taxes", "charges", "pricesIncludeTax"] {
      template.set(key, doc[key])
    }
    var next = profile
    next.set("template", template)
    return next
  }
}

/// `/recurring/new`: a new recurring invoice.
struct PmRecurringEditorPage: View {
  let id: String?
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var profile: JSONValue?
  @State private var original: JSONValue?
  @State private var defaultTaxes: [JSONValue] = []
  @State private var saving = false
  @State private var confirm: DcConfirm?

  init(id: String?) {
    self.id = id
  }

  var body: some View {
    content
      .task { await load() }
      // Changes not saved yet: the language or company switch asks first.
      .unsavedChanges(profile != original)
      .dcConfirm($confirm)
  }

  @ViewBuilder
  private var content: some View {
    if let profile {
      WebPage(spacing: 16) {
        PageHeader(t("New recurring invoice"), breadcrumb: t("Recurring invoices"), onBreadcrumb: { cancel() })
        PmRecurringForm(profile: binding(profile), defaultTaxes: defaultTaxes)
      }
      .stickyActions {
        WebButton(t("Cancel"), variant: .ghost) { cancel() }
        WebButton(t("Save"), loading: saving) { Task { await save() } }
      }
    } else {
      WebPage { Card { DataLoadingRow() } }
    }
  }

  private func binding(_ fallback: JSONValue) -> Binding<JSONValue> {
    Binding(get: { profile ?? fallback }, set: { profile = $0 })
  }

  private func load() async {
    guard profile == nil, let company = model.one.company else { return }
    do {
      let made = try await model.one.write { ctx in
        (PmRecurring.newProfile(ctx, company: company), DcDocuments.defaultTaxes(ctx, company))
      }
      profile = made.0
      original = made.0
      defaultTaxes = made.1
    } catch {
      PmUI.fail(model, error)
    }
  }

  /// Cancel and the breadcrumb: back to the page under the editor, or — opened from the + menu,
  /// nothing under it — to the recurring invoices.
  private func cancel() {
    if profile != original {
      confirm = DcConfirm(
        title: t("Discard unsaved changes?"), description: t("You have changes that have not been saved yet."),
        confirmLabel: t("Discard changes"), cancelLabel: t("Keep editing"), danger: true
      ) { router.back(or: .recurring) }
    } else {
      router.back(or: .recurring)
    }
  }

  /// Saved: the recurring invoices, as the web's `navigate('/recurring')`.
  private func save() async {
    guard let profile, !saving else { return }
    saving = true
    defer { saving = false }
    if await PmRecurringActions.save(model, profile) {
      original = profile
      router.leave(to: .recurring)
    }
  }
}

/// A recurring invoice opened from its page or the list, to change.
struct PmRecurringSheet: View {
  let original: JSONValue
  /// Told once the changes are saved, before the sheet closes.
  let onSaved: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var profile: JSONValue
  @State private var defaultTaxes: [JSONValue] = []
  @State private var saving = false
  @State private var confirm: DcConfirm?

  init(profile: JSONValue, onSaved: @escaping () -> Void = {}) {
    original = profile
    self.onSaved = onSaved
    _profile = State(initialValue: profile)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          PmRecurringForm(profile: $profile, defaultTaxes: defaultTaxes)
        }
        .padding(16)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(t("Edit {name}", ["name": original.text("name") ?? t("recurring invoice")]))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(t("Cancel")) { cancel() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(t("Save")) {
            // A date still being typed is used first (`DateFieldTyping`).
            DateFieldTyping.use()
            Task { await save() }
          }
          .disabled(saving)
        }
      }
    }
    // Changes aren't swiped away: Cancel asks first, as the web's unsaved-changes guard.
    .interactiveDismissDisabled(profile != original)
    // Changes not saved yet: the language or company switch asks first.
    .unsavedChanges(profile != original)
    .dcConfirm($confirm)
    .task { await loadTaxes() }
  }

  private func cancel() {
    if profile != original {
      confirm = DcConfirm(
        title: t("Discard unsaved changes?"), description: t("You have changes that have not been saved yet."),
        confirmLabel: t("Discard changes"), cancelLabel: t("Keep editing"), danger: true
      ) { dismiss() }
    } else {
      dismiss()
    }
  }

  private func loadTaxes() async {
    guard let company = model.one.company else { return }
    defaultTaxes = (try? await model.one.write { ctx in DcDocuments.defaultTaxes(ctx, company) }) ?? []
  }

  private func save() async {
    guard !saving else { return }
    saving = true
    defer { saving = false }
    if await PmRecurringActions.save(model, profile) {
      onSaved()
      dismiss()
    }
  }
}

extension View {
  /// The edit sheet while `editing` is set (Edit on a recurring invoice's page and in the list).
  func pmRecurringEditing(_ editing: Binding<Rec?>) -> some View {
    modifier(PmRecurringEditing(editing: editing))
  }
}

/// The edit sheet; once a change is saved and the sheet has closed, the recurring invoices,
/// as the web's editor returns to them (`navigate('/recurring')`).
private struct PmRecurringEditing: ViewModifier {
  @Binding var editing: Rec?
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var saved = false

  func body(content: Content) -> some View {
    content.sheet(item: $editing, onDismiss: { closed() }) { record in
  Group {
        PmRecurringSheet(profile: model.one.record(.recurring, record.id) ?? record.raw, onSaved: { saved = true })
          .environment(model)
          .environment(router)
          .webTheme()
  }
  .ownPage()
}
  }

  private func closed() {
    guard saved else { return }
    saved = false
    if router.current != .recurring { router.leave(to: .recurring) }
  }
}

/// The editor's cards: the schedule, the items, the totals, the notes.
struct PmRecurringForm: View {
  @Binding var profile: JSONValue
  let defaultTaxes: [JSONValue]
  @Environment(AppModel.self) private var model

  var body: some View {
    let one = model.one
    let doc = PmRecurringActions.templateDoc(profile)
    let client = one.record(.clients, profile.str("clientId"))
    let exempt = client?.flag("taxExempt") ?? false
    let result = DcCalc.computeDocument(doc, paid: 0, taxExempt: exempt)
    PmScheduleCard(profile: $profile)
    DcLinesCard(
      type: .quote, doc: docBinding(doc), errors: .constant([:]), result: result, defaultTaxes: defaultTaxes,
      placeholders: placeholders(client), withoutLanguage: true)
    DcTotalsCard(
      type: .quote, doc: docBinding(doc), result: result, defaultTaxes: defaultTaxes, contact: client, exempt: exempt)
    Card {
      CardHeader(t("Notes & terms"))
      CardBody {
        Field(t("Notes")) { DcTextArea(text: templateText("notes"), lines: 3) }
        Field(t("Terms & conditions")) { DcTextArea(text: templateText("terms"), lines: 3) }
        Field(t("PO / reference"), optional: true) { DcTextField(text: templateText("poNumber")) }
      }
    }
    PmNextInvoiceButton(profile: profile)
  }

  private func docBinding(_ doc: JSONValue) -> Binding<JSONValue> {
    Binding<JSONValue>(
      get: { doc },
      set: { changed in profile = PmRecurringActions.applying(changed, to: profile) })
  }

  /// `datePlaceholderExamples(nextDate, locale)`: on the next invoice
  /// (`nextIssueDate ?? startDate`), in its document language: the client's,
  /// else the company's (`placeholderLocale`).
  private func placeholders(_ client: JSONValue?) -> [(token: String, example: String)] {
    let company = model.one.company
    let next = profile["nextIssueDate"].flatMap { $0.isNull ? nil : $0.string } ?? profile.str("startDate")
    let own = client?["language"].flatMap { $0.isNull ? nil : $0.string }
    let locale = PmPlaceholders.locale(
      own ?? company?["language"]?.string, companyLocale: company?["locale"]?.string ?? "en-KW")
    return PmPlaceholders.examples(date: next, locale: locale)
  }

  private func templateText(_ key: String) -> Binding<String> {
    Binding<String>(
      get: { profile.obj("template")?.str(key) ?? "" },
      set: { text in
        var template = profile.obj("template") ?? .object([:])
        template.set(key, .string(text))
        profile.set("template", template)
      })
  }
}

/// The schedule: name, client, how often, from when, until when, terms, currency, and whether new invoices are sent.
struct PmScheduleCard: View {
  @Binding var profile: JSONValue
  @Environment(AppModel.self) private var model
  /// "New client" from the picker (`ContactPicker`'s create).
  @State private var newContact: DcNewContact?

  var body: some View {
    let one = model.one
    let format = one.format
    let companyCurrency = one.company?.str("currency") ?? "KWD"
    let currency = profile.obj("template")?.str("currency") ?? companyCurrency
    let next = format.date(profile.text("nextIssueDate"))
    Card {
      CardHeader(
        t("Schedule"),
        description: "\(CtRecurring.frequencyLabel(profile.str("frequency"))) · \(t("Next invoice {date}", ["date": next.isEmpty ? "—" : next]))"
      )
      CardBody {
        Field(t("Name"), hint: t("Only for you, e.g. “Monthly retainer”.")) {
          DcTextField(text: $profile.dcString("name"))
        }
        Field(t("Client")) {
          Combobox(
            selection: clientBinding, options: PmUI.parties(one, out: false, chosen: profile.str("clientId")),
            placeholder: t("Choose a client…"), searchPlaceholder: t("Search clients…"),
            createLabel: DcWrite.contacts ? t("New client") : nil,
            onCreate: DcWrite.contacts ? { name in newContact = DcNewContact(name: name, kind: .customer) } : nil,
            recent: { RecentChoices.contacts(model.one, purchase: false) })
        }
        Field(t("Frequency")) {
          Select(selection: frequencyBinding, options: frequencies)
        }
        Field(t("First invoice date")) {
          DateField(value: startBinding, required: true)
        }
        Field(t("Ends")) {
          VStack(alignment: .leading, spacing: 8) {
            Select(selection: endsBinding, options: [SelectOption("never", t("Never")), SelectOption("after", t("After"))])
            if profile.number("remainingCycles") != nil {
              HStack(spacing: 8) {
                DcAmountField(value: cyclesBinding).frame(width: 100)
                  .environment(\.fieldLabel, t("Number of invoices left"))
                Text(t("more invoices")).font(.web(14))
              }
            }
          }
        }
        Field(t("Payment due (days after issue)")) {
          DcAmountField(value: dueBinding)
        }
        Field(t("Currency")) {
          Select(selection: currencyBinding, options: DcOptions.currencies())
        }
        if currency != companyCurrency {
          Field(t("Exchange rate"), hint: rateHint(currency, base: companyCurrency)) {
            DcAmountField(value: rateBinding)
          }
        }
        // The design of the invoices it makes (`template.templateId`).
        Field(t("Template")) {
          Select(
            selection: Binding(
              get: { profile.obj("template")?.text("templateId") ?? "" },
              set: { setTemplate("templateId", $0.isEmpty ? .null : .string($0)) }),
            options: [SelectOption("", t("Company default"))] + SuTemplate.all.map { SelectOption($0.id, t($0.name)) })
        }
        Switch(
          t("Mark new invoices as sent"), description: t("Otherwise they are created as drafts for you to review and send."),
          isOn: $profile.dcBool("markSent"))
        if profile.str("status") != "completed" {
          Switch(
            t("Active"), description: t("Pause to stop creating invoices without deleting the schedule."),
            isOn: activeBinding)
        }
      }
    }
    .sheet(item: $newContact) { request in
      Group {
        DcContactSheet(kind: request.kind, name: request.name) { saved in
          clientBinding.wrappedValue = saved.rid
        }
        .environment(model)
        .webTheme()
      }
      .ownPage()
    }
  }

  private var frequencies: [SelectOption<String>] {
    ISODates.Frequency.allCases.map { SelectOption($0.rawValue, t($0.label)) }
  }

  private func rateHint(_ currency: String, base: String) -> String {
    let rate = profile.obj("template")?.number("exchangeRate").flatMap { $0 == 0 ? nil : Money.jsString($0) } ?? "?"
    return t(
      "1 {currency} = {rate} {base}, used for your books", ["currency": currency, "rate": rate, "base": base])
  }

  private func setTemplate(_ key: String, _ value: JSONValue) {
    var template = profile.obj("template") ?? .object([:])
    template.set(key, value)
    profile.set("template", template)
  }

  /// A client picked: their currency for the template.
  private var clientBinding: Binding<String?> {
    let one = model.one
    return Binding<String?>(
      get: { profile.text("clientId") },
      set: { picked in
        guard let picked else { return }
        profile.set("clientId", .string(picked))
        if let client = one.record(.clients, picked) {
          let currency = client.text("currency") ?? one.company?.str("currency") ?? "KWD"
          setTemplate("currency", .string(currency))
        }
      })
  }

  private var frequencyBinding: Binding<String> {
    Binding<String>(
      get: { profile.str("frequency") },
      set: { value in
        profile.set("frequency", .string(value))
        profile = PmRecurring.rescheduled(profile)
      })
  }

  private var startBinding: Binding<String> {
    Binding<String>(
      get: { profile.str("startDate") },
      set: { value in
        guard !value.isEmpty else { return }
        profile.set("startDate", .string(value))
        profile = PmRecurring.rescheduled(profile)
      })
  }

  private var endsBinding: Binding<String> {
    Binding<String>(
      get: { profile.number("remainingCycles") == nil ? "never" : "after" },
      set: { value in
        if value == "never" {
          profile.set("remainingCycles", .null)
        } else {
          let left = profile.number("remainingCycles") ?? 12
          profile.set("remainingCycles", .number(max(1, left)))
        }
      })
  }

  private var cyclesBinding: Binding<Double> {
    Binding<Double>(
      get: { profile.number("remainingCycles") ?? 1 },
      set: { value in
        let count = max(0, value.rounded())
        profile.set("remainingCycles", .number(count))
        if count > 0 && profile.str("status") == "completed" { profile.set("status", "active") }
      })
  }

  private var dueBinding: Binding<Double> {
    Binding<Double>(
      get: { profile.num("dueDays") },
      set: { value in profile.set("dueDays", .number(max(0, value.rounded()))) })
  }

  private var currencyBinding: Binding<String> {
    Binding<String>(
      get: { profile.obj("template")?.str("currency") ?? "KWD" },
      set: { setTemplate("currency", .string($0)) })
  }

  private var rateBinding: Binding<Double> {
    Binding<Double>(
      get: { profile.obj("template")?.num("exchangeRate") ?? 0 },
      set: { setTemplate("exchangeRate", .number($0)) })
  }

  private var activeBinding: Binding<Bool> {
    Binding<Bool>(
      get: { profile.str("status") == "active" },
      set: { on in profile.set("status", .string(on ? "active" : "paused")) })
  }
}

/// A recurring invoice's actions (`recurring/list.tsx`): on its page, Edit and the `…` menu;
/// in the list, the `…` menu with Edit first.
struct PmRecurringMenu: View {
  let profile: JSONValue
  let onEdit: () -> Void
  @Binding var confirm: DcConfirm?
  /// A row of the list: Edit is in the menu, and deleting stays on the list.
  var inList = false
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    if PmUI.recurring && PmUI.edits(model) {
      if !inList {
        WebButton(t("Edit"), icon: .pencil, variant: .outline, size: .sm) { onEdit() }
      }
      menu
    }
  }

  private var menu: some View {
    DropdownMenu(name: t("Actions for {name}", ["name": CtRecurring.title(profile, one: model.one)])) {
      IconView(.moreHorizontal, size: 16).foregroundStyle(palette.slate(600))
    } items: {
      if inList {
        DropdownItem(t("Edit"), icon: .pencil) { onEdit() }
      }
      let status = profile.str("status")
      if status != "completed" {
        DropdownItem(t("Create next invoice now"), icon: .send) { issue() }
      }
      if status == "active" {
        DropdownItem(t("Pause"), icon: .pause) { setStatus("paused") }
      } else if status == "paused" {
        DropdownItem(t("Resume"), icon: .play) { setStatus("active") }
      }
      DropdownSeparator()
      DropdownItem(t("Delete"), icon: .trash2, danger: true) { remove() }
    }
  }

  private func issue() {
    let id = profile.rid
    let tr = PmUI.words
    Task { @MainActor in
      do {
        let invoice = try await model.one.write { ctx in try PmRecurring.issueNow(ctx, profileId: id, tr: tr) }
        if let invoice {
          model.confirm(t("Invoice {number} created", ["number": invoice.str("number")]))
          router.push(DocType.invoice.route(invoice.rid))
        }
      } catch {
        PmUI.fail(model, error)
      }
    }
  }

  private func setStatus(_ status: String) {
    let id = profile.rid
    Task { @MainActor in
      do {
        try await model.one.write { ctx in PmRecurring.setStatus(ctx, id: id, status: status) }
        model.confirm(status == "paused" ? t("Paused") : t("Resumed"))
      } catch {
        PmUI.fail(model, error)
      }
    }
  }

  private func remove() {
    let id = profile.rid
    let name = profile.text("name") ?? t("recurring invoice")
    confirm = DcConfirm(
      title: t("Delete “{name}”?", ["name": name]), description: t("Invoices already created are kept."),
      confirmLabel: t("Delete"), danger: true
    ) {
      Task { @MainActor in
        do {
          try await model.one.write { ctx in PmRecurring.deleteProfile(ctx, id: id) }
          model.confirm(t("Deleted"), haptic: .delete)
          // From its page: the list (the list's own row stays where it is).
          if !inList { router.leave(to: .recurring) }
        } catch {
          PmUI.fail(model, error)
        }
      }
    }
  }
}

/// The invoice the schedule makes next, with its placeholders filled in and printed as it
/// will be issued (the editor's live preview, `invoiceFromProfile` numbered "Next").
struct PmNextInvoiceButton: View {
  let profile: JSONValue
  @Environment(AppModel.self) private var model
  @State private var busy = false

  var body: some View {
    WebButton(t("Preview"), icon: .eye, variant: .outline, loading: busy) { Task { await show() } }
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func show() async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    let one = model.one
    let client = one.record(.clients, profile.str("clientId"))
    let company = one.company
    let date = profile.text("nextIssueDate") ?? profile.str("startDate")
    // Month names follow the document language: the client's, else the company's.
    let locale = PmPlaceholders.locale(
      client?.text("language") ?? company?.text("language"), companyLocale: company?.text("locale") ?? "en-KW")
    let input = profile
    do {
      var invoice = try await one.write { ctx in
        PmRecurring.invoiceFromProfile(ctx, input, issueDate: date, locale: locale, client: client)
      }
      invoice.set("number", .string(t("Next")))
      if profile.flag("markSent") { invoice.set("status", "sent") }
      if let template = profile.obj("template")?.text("templateId") { invoice.set("templateId", .string(template)) }
      FileViewer.show(try await DcPdf.make(model, type: .invoice, doc: invoice))
    } catch {
      model.toast = Toast(kind: .error, message: DcPdf.message(error))
    }
  }
}
