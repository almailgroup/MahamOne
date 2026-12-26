import MahamKit
import SwiftUI

// `/employees/new` and `/employees/:id/edit`: the employee form, saved with
// the port of the web's `saveEmployee` (numbers, KWD amounts to the fils,
// the drafts the company's letter templates ask for), refused when the
// record changed elsewhere after the form was opened.

/// The page that replaces the form once saved.
@MainActor
enum PwNav {
  static func replaceTop(_ router: ShellRouter, with route: Route) {
    router.replaceTop(with: route)
  }
}

struct PwEmployeeFormPage: View {
  let id: String?
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var draft = PwDraft(nil)
  @State private var loaded = false
  @State private var missing = false
  @State private var openedAt: String?
  /// Their own leave days as saved, when editing (`saved`): a change that reaches back is flagged.
  @State private var saved: PwOwnDays?
  /// The department the form opened with: one typed since is matched to the company's list on saving.
  @State private var openedDepartment = ""
  @State private var errors: [String: String] = [:]
  @State private var saving = false
  /// The form as opened: a change since asks before it is left (`useUnsavedGuard`).
  @State private var opened: [String: JSONValue] = [:]
  @State private var confirm: DcConfirm?
  /// The personnel file's changes, saved with the employee (`useDraftAttachments`).
  @State private var files = DcFileChanges()

  var body: some View {
    WebPage(spacing: 0) {
      if missing {
        PeNotFound(message: t("This employee could not be found."), back: t("Back to employees"))
      } else if loaded {
        PageHeader(title, breadcrumb: t("Employees"), onBreadcrumb: { leave() })
        PwEmployeeSections(draft: $draft, errors: errors, saved: saved, isNew: id == nil) { personnelFile }
      } else {
        Card { DataLoadingRow() }
      }
    }
    .stickyActions {
      if loaded && !missing {
        WebButton(t("Cancel"), variant: .ghost) { leave() }
        WebButton(t("Save"), loading: saving) { Task { await save() } }
      }
    }
    .onAppear(perform: load)
    // Changes not saved yet: the language or company switch asks first.
    .unsavedChanges(draft.fields != opened || files.dirty)
    .dcConfirm($confirm)
  }

  /// "Personnel file": the employee's copies (not the photo, changed on their page) and those picked now.
  private var personnelFile: some View {
    let ownerId = draft.fields["id"]?.string ?? ""
    let photo = draft.fields["photoId"]?.string
    let stored = model.one.records(.attachments).filter { file in
      file.str("ownerId") == ownerId && file.rid != photo && !files.removed.contains(file.rid)
    }
    return Card {
      CardHeader(
        t("Personnel file"),
        description: t("Keep copies of the contract, work permit and Civil ID here (Labour Law art. 80)."))
      CardBody {
        DcDraftAttachmentList(
          files: $files.added, emptyText: t("No files yet."),
          editable: OneData.canWrite(.attachments) && PwKinds.can(PwKinds.employee), stored: stored,
          onRemoveStored: { id in files.removed.append(id) })
      }
    }
  }

  /// Back, asking first when something was changed.
  private func leave() {
    guard draft.fields != opened || files.dirty else {
      router.back(or: .employees)
      return
    }
    confirm = DcConfirm(
      title: t("Discard unsaved changes?"), description: t("You have changes that have not been saved yet."),
      confirmLabel: t("Discard changes"), cancelLabel: t("Keep editing"), danger: true
    ) { [router] in router.back(or: .employees) }
  }

  private var title: String {
    guard id != nil else { return t("New employee") }
    let name = localName(draft.text("name"), draft.fields["nameAr"]?.string)
    return t("Edit {name}", ["name": name.isEmpty ? draft.text("number") : name])
  }

  private func load() {
    guard !loaded, !missing else { return }
    let one = model.one
    guard let companyId = one.companyId else { return }
    if let id {
      guard let record = one.record(.employees, id), record.str("companyId") == companyId else {
        missing = true
        return
      }
      draft = PwDraft(record)
      openedAt = record.text("updatedAt")
      saved = PwOwnDays(days: record.number("annualLeaveDays"), from: record.text("annualLeaveDaysFrom"))
    } else {
      draft = PwDraft(PwEmployees.create(companyId: companyId, today: ISODates.today()))
    }
    openedDepartment = draft.text("department")
    opened = draft.fields
    if id == nil {
      let said = NewIntent.takeFilled().name
      if !said.isEmpty { draft.fields["name"] = .string(said) }
    }
    loaded = true
  }

  /// `validateEmployee`, and a number another employee has.
  private func validate() -> [String: String] {
    var found: [String: String] = [:]
    if draft.text("name").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      found["name"] = t("Enter the employee’s name.")
    }
    let iban = draft.text("iban")
    if !iban.trimmingCharacters(in: .whitespaces).isEmpty && !Kuwait.isValidIban(iban) {
      found["iban"] = t("This IBAN is not valid. Check the number.")
    }
    if draft.text("contractType") == "fixed" {
      let end = draft.text("contractEnd")
      if end.isEmpty {
        found["contractEnd"] = t("Enter the date the contract ends.")
      } else if !draft.text("hireDate").isEmpty && end < draft.text("hireDate") {
        found["contractEnd"] = t("The contract ends before the hire date.")
      }
    }
    if draft.text("status") == "left" {
      let leaving = draft.text("leavingDate")
      if !leaving.isEmpty && !draft.text("hireDate").isEmpty && leaving < draft.text("hireDate") {
        found["leavingDate"] = t("The leaving date is before the hire date.")
      }
      if draft.text("leavingReason").isEmpty { found["leavingReason"] = t("Choose the reason for leaving.") }
    }
    if let days = draft.fields["annualLeaveDays"]?.double, days > 0, days < 30 {
      found["annualLeaveDays"] = t("At least 30 days a year (art. 70).")
    }
    let number = draft.text("number").trimmingCharacters(in: .whitespaces).lowercased()
    if !number.isEmpty,
      model.one.records(.employees).contains(where: { $0.rid != draft.text("id") && $0.str("number").lowercased() == number })
    {
      found["number"] = t("Employee number {number} is already used.", ["number": draft.text("number")])
    }
    return found
  }

  /// A department typed with "Other…" and still being typed in when Save is
  /// tapped: on the web, clicking Save leaves the field first, which makes a
  /// department of the company's list (typed in English or Arabic) that
  /// department. One the form opened with is left as it is, as there.
  private func settleDepartment() {
    let typed = draft.text("department")
    guard typed != openedDepartment,
      let match = PwEmployees.listedDepartment(typed, settings: model.one.pePeopleSettings.raw), match != typed
    else { return }
    draft.fields["department"] = .string(match)
  }

  private func save() async {
    // A date still being typed is used first, as the web's click on Save leaves its field.
    DateFieldTyping.use()
    settleDepartment()
    errors = validate()
    if !errors.isEmpty {
      model.toast = Toast(kind: .error, message: t("Please fix the highlighted fields."))
      return
    }
    saving = true
    defer { saving = false }
    let input = draft.json
    let expected = id != nil ? openedAt : nil
    let link = model.one.pwLink
    let text = PwText.app
    guard
      let saved = await PwSave.run(model, { ctx in
        try PwEmployees.save(ctx, input, expectedUpdatedAt: expected, link: link, text: text)
      })
    else { return }
    // Then the personnel file, as the web's `files.commit` saves it.
    let changes = files
    files = DcFileChanges()
    let name = localName(saved.str("name"), saved.text("nameAr"))
    if changes.dirty, !(await DcDraftFiles.commit(model, changes, ownerId: saved.rid)) {
      model.toast = Toast(
        kind: .error,
        message: t(
          "{document} {number} saved, but its files were not. Attach them again on its page.",
          ["document": t("Employee"), "number": saved.str("number")]))
    } else {
      model.confirm(t("{name} saved", ["name": name]))
    }
    PwNav.replaceTop(router, with: .employee(id: saved.rid))
  }
}

// MARK: - Sections

/// An employee's own days of annual leave and the date they count from, as saved.
struct PwOwnDays: Equatable {
  let days: Double?
  let from: String?
}

/// A new employee on an iPhone: who they are, their job and their pay; their papers, bank and files
/// under one tap, or later on their page.
private struct PwEmployeeSections<Files: View>: View {
  @Binding var draft: PwDraft
  let errors: [String: String]
  let saved: PwOwnDays?
  let isNew: Bool
  @ViewBuilder let files: () -> Files

  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      PwPersonalCard(draft: $draft, errors: errors, isNew: isNew)
      PwJobCard(draft: $draft, errors: errors, saved: saved, isNew: isNew)
      PwPayCard(draft: $draft, errors: errors)
      MoreFields(
        t("Civil ID, passport, residency, bank and files"), folds: isNew,
        needs: ["iban", "leavingDate", "leavingReason"].contains { errors[$0] != nil }, spacing: 24
      ) {
        rest
      }
    }
    .padding(.bottom, 24)
  }

  private var rest: some View {
    VStack(alignment: .leading, spacing: 24) {
      PwPapersCard(draft: $draft)
      if PwEmployeeOptions.isStateless(draft) {
        PwReviewCard(draft: $draft)
      } else if draft.text("category") == "expat" || draft.text("category") == "domestic" {
        PwResidencyCard(draft: $draft)
      }
      PwBankCard(draft: $draft, errors: errors)
      PwStatusCard(draft: $draft, errors: errors)
      Card {
        CardHeader(t("Notes"))
        CardBody {
          Field(nil, hint: t("Internal, never printed.")) {
            // The web's field is labelled "Notes", the card's title here.
            TextEditor(text: $draft.text("notes")).accessibilityLabel(Text(t("Notes")))
              .frame(minHeight: 88).modifier(InputChrome(focused: false))
          }
        }
      }
      files()
    }
  }
}

private enum PwEmployeeOptions {
  /// Stateless staff are expatriates with the flag, and no country (`isStateless`).
  static let categories = ["kuwaiti", "gcc", "expat", "stateless", "domestic"]

  static func isStateless(_ draft: PwDraft) -> Bool {
    draft.flag("stateless") && draft.text("category") == "expat"
      && draft.text("nationality").trimmingCharacters(in: .whitespaces).isEmpty
  }

  /// `CATEGORY_HINTS`.
  static func categoryHint(_ category: String) -> String {
    switch category {
    case "kuwaiti": t("Insured with PIFSS. No residency needed.")
    case "gcc": t("Insured with PIFSS under the GCC scheme. No residency needed.")
    case "expat": t("Needs an Article 18 residency and a work permit.")
    case "stateless":
      t(
        "Not insured with PIFSS. No residency needed: they hold a Central Agency review card. A work permit is optional.")
    default: t("Covered by the domestic workers law (68/2015), not the Labour Law.")
    }
  }
  static let statuses = ["active", "on_leave", "left"]
  static let payBases = ["monthly", "daily", "hourly", "piece"]
  static let articles = ["18", "17", "19", "20", "22", "24", "other"]

  @MainActor
  static func countries() -> [ComboOption] { CountryChoices.options() }

  /// `insuredWithPifss(category)`.
  static func insured(_ draft: PwDraft) -> Bool { ["kuwaiti", "gcc"].contains(draft.text("category")) }

  /// "Monthly pay" and "Wage for end of service", for the form as it is.
  @MainActor
  static func pay(_ draft: PwDraft, _ one: OneData) -> (monthly: Double, eosWage: Double) {
    PwEmployees.payFigures(draft.json, currency: one.format.currency)
  }
}

private struct PwPersonalCard: View {
  @Binding var draft: PwDraft
  let errors: [String: String]
  let isNew: Bool

  var body: some View {
    Card {
      CardHeader(t("Personal details"))
      CardBody {
        VStack(alignment: .leading, spacing: 16) {
          Field(t("Name (English)"), error: errors["name"]) { TextInput(text: $draft.text("name")) }
          Field(t("Nationality")) {
            Combobox(
              selection: nationality, options: PwEmployeeOptions.countries(), placeholder: t("Select a country"),
              searchPlaceholder: t("Search countries…"))
          }
          Field(t("Category"), hint: PwEmployeeOptions.categoryHint(category.wrappedValue)) {
            Select(
              selection: category,
              options: PwEmployeeOptions.categories.map { SelectOption($0, PePeople.categoryLabel($0)) })
          }
          PwWarnField(t("Mobile"), warning: phoneWarning, optional: true) {
            TextInput(text: $draft.text("phone"), placeholder: "+965 5000 0000", keyboard: .phonePad)
          }
          MoreFields(
            t("Arabic name, number, date of birth and email"), folds: isNew, needs: errors["number"] != nil
          ) {
            Field(t("Name (Arabic)"), optional: true) { TextInput(text: $draft.text("nameAr")) }
            Field(t("Employee number"), hint: t("Left empty, the next number is given."), error: errors["number"]) {
              TextInput(text: $draft.text("number"), placeholder: t("Automatic"))
            }
            Field(t("Date of birth"), optional: true) {
              DateField(value: $draft.day("birthDate"), max: PeDates.today)
            }
            Field(t("Gender"), optional: true) {
              Select(
                selection: $draft.text("gender"),
                options: [
                  SelectOption("", t("Not set")), SelectOption("male", t("Male")), SelectOption("female", t("Female")),
                ])
            }
            Field(t("Email"), optional: true) { TextInput(text: $draft.text("email"), keyboard: .emailAddress) }
          }
        }
      }
    }
  }

  /// Not a Kuwaiti number (`normalizeKuwaitPhone`): worth checking, saved as typed.
  private var phoneWarning: String? {
    let phone = draft.text("phone")
    guard !phone.trimmingCharacters(in: .whitespaces).isEmpty, Kuwait.normalizeKuwaitPhone(phone) == nil else {
      return nil
    }
    return t("Not a Kuwaiti number. Check it if it should be one.")
  }

  /// `setNationality`: the category goes with the country chosen (a domestic
  /// worker stays one), and a country chosen is no longer stateless.
  private var nationality: Binding<String?> {
    Binding<String?>(
      get: { draft.text("nationality") },
      set: { picked in
        let code = picked ?? ""
        let category = PwEmployees.category(choosing: code, current: draft.text("category"))
        draft.fields["nationality"] = .string(code)
        draft.fields["category"] = .string(category)
        if !code.isEmpty, draft.flag("stateless") { draft.fields["stateless"] = .bool(false) }
      })
  }

  /// Stateless staff are expatriates with the flag, and no country.
  private var category: Binding<String> {
    Binding<String>(
      get: { PwEmployeeOptions.isStateless(draft) ? "stateless" : draft.text("category") },
      set: { next in
        if next == "stateless" {
          draft.fields["category"] = .string("expat")
          draft.fields["stateless"] = .bool(true)
          draft.fields["nationality"] = .string("")
        } else {
          draft.fields["category"] = .string(next)
          if draft.flag("stateless") { draft.fields["stateless"] = .bool(false) }
        }
      })
  }
}

private struct PwPapersCard: View {
  @Binding var draft: PwDraft

  var body: some View {
    Card {
      CardHeader(t("Civil ID and passport"), description: t("Expiry dates appear in Compliance with reminders."))
      CardBody {
        VStack(alignment: .leading, spacing: 16) {
          PwWarnField(t("Civil ID number"), warning: civilIdWarning, optional: true) {
            TextInput(text: $draft.text("civilId"), keyboard: .numberPad)
          }
          Field(t("Civil ID expiry"), optional: true) { DateField(value: $draft.day("civilIdExpiry")) }
          Field(t("Passport number"), optional: true) { TextInput(text: $draft.text("passportNumber")) }
          Field(t("Passport expiry"), optional: true) { DateField(value: $draft.day("passportExpiry")) }
          if PwEmployeeOptions.insured(draft) {
            Field(t("PIFSS number"), hint: t("Social security registration with PIFSS."), optional: true) {
              TextInput(text: $draft.text("pifssNumber"))
            }
          }
        }
      }
    }
  }

  /// The check digit of the 12 (`isValidCivilId`): worth checking, saved as typed.
  private var civilIdWarning: String? {
    let civilId = draft.text("civilId")
    guard !civilId.trimmingCharacters(in: .whitespaces).isEmpty, !Kuwait.isValidCivilId(civilId) else { return nil }
    return t("This does not look like a valid Civil ID. Check the 12 digits.")
  }
}

private struct PwResidencyCard: View {
  @Binding var draft: PwDraft
  @Environment(AppModel.self) private var model

  /// `needsWorkPermit`: expatriates work under a PAM work permit; domestic workers hold only a residency.
  private var permit: Bool { draft.text("category") == "expat" }

  var body: some View {
    Card {
      CardHeader(permit ? t("Residency and work permit") : t("Residency"))
      CardBody {
        VStack(alignment: .leading, spacing: 16) {
          Field(t("Residency article")) {
            Select(
              selection: $draft.text("residencyArticle"),
              options: PwEmployeeOptions.articles.map { SelectOption($0, PePeople.residencyArticleLabel($0)) })
          }
          Field(t("Residency number"), optional: true) { TextInput(text: $draft.text("residencyNumber")) }
          Field(t("Residency expiry")) { DateField(value: $draft.day("residencyExpiry")) }
          if permit {
            Field(t("Work permit number"), optional: true) { TextInput(text: $draft.text("workPermitNumber")) }
            Field(t("Work permit expiry"), optional: true) { DateField(value: $draft.day("workPermitExpiry")) }
            Field(t("Job title on the work permit"), hint: t("As registered with PAM."), optional: true) {
              TextInput(text: $draft.text("pamJobTitle"))
            }
            PwWarnField(t("Salary on the work permit"), warning: permitWarning, optional: true) {
              PwNumberField(value: $draft.number("permitSalary"))
            }
          }
        }
      }
    }
  }

  /// The monthly pay is lower than the salary on the work permit.
  private var permitWarning: String? {
    let permitSalary = draft.number("permitSalary")
    guard permitSalary > 0, PwEmployeeOptions.pay(draft, model.one).monthly < permitSalary else { return nil }
    return t("The monthly pay is lower than the salary on the work permit.")
  }
}

private struct PwJobCard: View {
  @Binding var draft: PwDraft
  let errors: [String: String]
  let saved: PwOwnDays?
  let isNew: Bool
  @Environment(AppModel.self) private var model

  var body: some View {
    let one = model.one
    let companyDays = PeLeave.annualDaysOn(PeDates.today, policy: one.pePayrollSettings.leavePolicy)
    let ownDays = (draft.fields["annualLeaveDays"]?.double ?? 0) > 0
    Card {
      CardHeader(t("Job and contract"))
      CardBody {
        VStack(alignment: .leading, spacing: 16) {
          Field(t("Job title (English)"), optional: true) { TextInput(text: $draft.text("jobTitle")) }
          Field(t("Department"), optional: true) {
            PwDepartmentField(department: $draft.text("department"))
          }
          Field(t("Hire date")) { DateField(value: $draft.day("hireDate")) }
          MoreFields(
            t("Probation, contract and annual leave"), folds: isNew,
            needs: errors["contractEnd"] != nil || errors["annualLeaveDays"] != nil
          ) {
            Field(t("Job title (Arabic)"), optional: true) { TextInput(text: $draft.text("jobTitleAr")) }
            if one.pePeopleSettings.drivingLicences {
              Field(t("Drives for work"), hint: drivesHint) {
                Select(
                  selection: drives,
                  options: [
                    SelectOption("auto", t("Automatic (from the job title)")), SelectOption("yes", t("Yes")),
                    SelectOption("no", t("No")),
                  ])
              }
            }
            PwWarnField(t("Probation ends"), hint: probationHint, warning: probationWarning, optional: true) {
              DateField(value: $draft.day("probationEnd"), min: draft.fields["hireDate"]?.string)
            }
            Field(t("Contract")) {
              Select(
                selection: $draft.text("contractType"),
                options: [SelectOption("unlimited", t("Unlimited")), SelectOption("fixed", t("Fixed term"))])
            }
            if draft.text("contractType") == "fixed" {
              PwWarnField(t("Contract ends"), warning: contractWarning, error: errors["contractEnd"]) {
                DateField(value: $draft.day("contractEnd"))
              }
            }
            if one.pePayrollSettings.raw?["leavePolicy"]?.object != nil || ownDays || (saved?.days ?? 0) > 0 {
              PwWarnField(
                t("Annual leave days"),
                hint: t(
                  "Days a year in their contract, in place of the company’s {days}.",
                  ["days": one.format.quantity(companyDays)]),
                warning: backdated && !ownDays ? backdatedText : nil, error: errors["annualLeaveDays"], optional: true
              ) {
                PwOptionalNumberField(value: ownDaysBinding, placeholder: one.format.quantity(companyDays))
              }
            }
            if ownDays {
              PwWarnField(
                t("Annual leave days from"),
                hint: t(
                  "Their balance is counted at these days from this date, at the company’s before it. Leave it empty to count them from the hire date or opening balance."
                ),
                warning: backdated ? backdatedText : nil, optional: true
              ) {
                DateField(value: $draft.day("annualLeaveDaysFrom"))
              }
            }
          }
        }
      }
    }
  }

  private var backdatedText: String {
    t(
      "This date has passed: balances from it change, and the next approved pay run’s leave provision takes in the difference."
    )
  }

  /// `probationLimit(hireDate)`: the 100th working day.
  private var limit: String? {
    let hire = draft.text("hireDate")
    return hire.isEmpty ? nil : PwEmployees.probationLimit(hire)
  }

  private var probationHint: String? {
    guard let limit else { return nil }
    return t("At most 100 working days: {date} at the latest.", ["date": model.one.format.date(limit)])
  }

  private var probationWarning: String? {
    let end = draft.text("probationEnd")
    guard let limit, !end.isEmpty, end > limit else { return nil }
    return t(
      "Longer than 100 working days (Labour Law art. 32). The latest is {date}.", ["date": model.one.format.date(limit)])
  }

  /// A fixed-term contract over 5 years from the hire date (art. 30).
  private var contractWarning: String? {
    let hire = draft.text("hireDate")
    let end = draft.text("contractEnd")
    guard !hire.isEmpty, !end.isEmpty, end > PeDates.addMonths(hire, 60) else { return nil }
    return t("A fixed-term contract can run for at most 5 years (art. 30).")
  }

  /// Their own days, saved or changed, count from their date (or from the hire
  /// date): a change from a date that has passed changes their balance from it.
  private var backdated: Bool {
    guard let saved else { return false }
    let hire = draft.text("hireDate")
    func from(_ days: Double?, _ date: String?) -> String? {
      guard let days, days != 0 else { return nil }
      if let date, !date.isEmpty { return date }
      return hire
    }
    let days = draft.fields["annualLeaveDays"]?.double
    let date = draft.fields["annualLeaveDaysFrom"]?.string
    let before = from(saved.days, saved.from)
    let now = from(days, date)
    let changed = saved.days != days || before != now
    let today = PeDates.today
    return changed && [before, now].contains { $0.map { $0 <= today } ?? false }
  }

  private var ownDaysBinding: Binding<Double?> {
    Binding<Double?>(
      get: { draft.fields["annualLeaveDays"]?.double },
      set: { draft.fields["annualLeaveDays"] = $0.flatMap { $0 > 0 ? JSONValue.number($0) : nil } ?? .null })
  }
}

/// `DepartmentSelect` with the company's list of departments (its English
/// name is kept, or a name typed with "Other…"); without a list, a name typed
/// with the departments in use offered. Also the bulk Department sheet's.
struct PwDepartmentField: View {
  @Binding var department: String
  @Environment(AppModel.self) private var model
  /// "Other…" chosen: a name typed instead.
  @State private var typing: Bool?
  /// The name typed with "Other…" is being typed in.
  @FocusState private var typingName: Bool

  private static let other = "\u{0}other"

  var body: some View {
    let list = model.one.pePeopleSettings.departments
    if !list.isEmpty {
      listed(list)
    } else {
      VStack(alignment: .leading, spacing: 8) {
        TextInput(text: $department)
        let inUse = suggestions
        if !inUse.isEmpty {
          FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(inUse, id: \.self) { name in
              WebButton(name, variant: .outline, size: .xs) { department = name }
            }
          }
        }
      }
    }
  }

  private func listed(_ list: [PeDepartment]) -> some View {
    let found = PePeople.findDepartment(list, department)
    let current = found.flatMap { $0.name == department.trimmingCharacters(in: .whitespaces) ? $0 : nil }
    let isTyping = typing ?? (!department.trimmingCharacters(in: .whitespaces).isEmpty && current == nil)
    let choices = list.filter { !$0.archived }.sorted {
      $0.displayName.localizedCompare($1.displayName) == .orderedAscending
    }
    var options = [SelectOption("", t("No department"))]
    if let current, current.archived { options.append(SelectOption(current.name, current.displayName)) }
    for choice in choices { options.append(SelectOption(choice.name, choice.displayName)) }
    options.append(SelectOption(Self.other, t("Other…")))
    return VStack(alignment: .leading, spacing: 8) {
      Select(
        selection: Binding(
          get: { isTyping ? Self.other : (current?.name ?? "") },
          set: { value in
            if value == Self.other {
              typing = true
            } else {
              typing = false
              department = value
            }
          }),
        options: options)
      if isTyping {
        TextInput(text: $department, placeholder: t("Department name"), onSubmit: { settle() })
          .focused($typingName)
          // Left for another field, as the web's `onBlur`.
          .onChange(of: typingName) { _, now in
            if !now { settle() }
          }
      }
    }
  }

  /// A department of the list, typed in English or Arabic, is that department.
  private func settle() {
    guard let match = PwEmployees.listedDepartment(department, settings: model.one.pePeopleSettings.raw) else { return }
    department = match
    typing = false
  }

  /// Departments the company's employees have, suggested when there is no list.
  private var suggestions: [String] {
    let typed = department.trimmingCharacters(in: .whitespaces).lowercased()
    let names = Set(model.one.peEmployees.map { $0.department.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    return names.filter { typed.isEmpty || ($0.lowercased().hasPrefix(typed) && $0.lowercased() != typed) }
      .sorted { $0.localizedCompare($1) == .orderedAscending }
      .prefix(8).map { $0 }
  }
}

private struct PwPayCard: View {
  @Binding var draft: PwDraft
  let errors: [String: String]
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let one = model.one
    let pay = PwEmployeeOptions.pay(draft, one)
    let monthly = draft.text("payBasis") == "monthly"
    Card {
      CardHeader(t("Pay"), description: t("Amounts per month in {currency}.", ["currency": one.format.currency]))
      CardBody {
        VStack(alignment: .leading, spacing: 16) {
          Field(
            t("Pay basis"),
            hint: monthly
              ? t("End of service: 15 days a year for 5 years, then a month a year.")
              : t("End of service: 10 days a year for 5 years, then 15 days a year.")
          ) {
            Select(
              selection: $draft.text("payBasis"),
              options: PwEmployeeOptions.payBases.map { SelectOption($0, PePeople.payBasisLabel($0)) })
          }
          Field(t("Basic salary"), hint: monthly ? nil : t("The average monthly wage.")) {
            PwNumberField(value: $draft.number("basicSalary"))
          }
          PwAllowancesEditor(draft: $draft)
          VStack(spacing: 12) {
            PeFigureLine(label: t("Monthly pay"), value: one.format.money(pay.monthly))
            PeFigureLine(label: t("Wage for end of service"), value: one.format.money(pay.eosWage))
          }
          .padding(16)
          .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
        }
      }
    }
  }
}

/// "Bank account": where the salary is paid. An IBAN typed sets the bank it is of.
private struct PwBankCard: View {
  @Binding var draft: PwDraft
  let errors: [String: String]

  var body: some View {
    let bank = Kuwait.bankFromIban(draft.text("iban"))
    let hasIban = !draft.text("iban").trimmingCharacters(in: .whitespaces).isEmpty
    let hasAccount = !draft.text("accountNumber").trimmingCharacters(in: .whitespaces).isEmpty
    Card {
      CardHeader(t("Bank account"), description: t("Where the salary is paid."))
      CardBody {
        VStack(alignment: .leading, spacing: 16) {
          Field(
            t("IBAN"),
            hint: bank.map { t("{bank} account", ["bank": Localization.language == .ar ? $0.name.ar : $0.name.en]) },
            error: errors["iban"], optional: true
          ) {
            TextInput(text: iban, placeholder: "KW00 XXXX 0000 0000 0000 0000 0000 00")
              .environment(\.layoutDirection, .leftToRight)
          }
          Field(
            t("Account or salary card number"),
            hint: hasAccount && hasIban
              ? t("The IBAN is used for salaries while there is one.")
              : t("For salaries paid to a salary card or an account without an IBAN."), optional: true
          ) {
            TextInput(text: $draft.text("accountNumber"), keyboard: .numberPad)
          }
          Field(t("Bank"), optional: true) {
            Select(selection: $draft.text("bank"), options: bankOptions)
          }
        }
      }
    }
  }

  /// The IBAN in capitals; its bank chosen with it.
  private var iban: Binding<String> {
    Binding<String>(
      get: { draft.text("iban") },
      set: { typed in
        let value = typed.uppercased()
        draft.fields["iban"] = .string(value)
        if let found = Kuwait.bankFromIban(value) { draft.fields["bank"] = .string(found.code) }
      })
  }

  private var bankOptions: [SelectOption<String>] {
    var options = [SelectOption("", t("Choose a bank…"))]
    let bank = draft.text("bank")
    if !bank.isEmpty && !Kuwait.banks.contains(where: { $0.code == bank }) { options.append(SelectOption(bank, bank)) }
    for b in Kuwait.banks { options.append(SelectOption(b.code, Localization.language == .ar ? b.name.ar : b.name.en)) }
    return options
  }
}

private struct PwAllowancesEditor: View {
  @Binding var draft: PwDraft

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(t("Allowances")).font(.web(14, .medium))
      // Each allowance known by its own id, as the web keys them (`key={a.id}`): an
      // amount being typed stays with its allowance when another one is removed.
      ForEach(Array(PwRows.keys(allowances).enumerated()), id: \.element) { row in
        PwAllowanceRow(allowance: binding(row.offset)) { remove(row.offset) }
      }
      WebButton(t("Add allowance"), icon: .plus, variant: .outline, size: .sm) {
        draft.fields["allowances"] = .array(allowances + [PwEmployees.newAllowance()])
      }
    }
  }

  private var allowances: [JSONValue] { draft.fields["allowances"]?.array ?? [] }

  private func binding(_ index: Int) -> Binding<PwDraft> {
    Binding<PwDraft>(
      get: { PwDraft(allowances.indices.contains(index) ? allowances[index] : nil) },
      set: { changed in
        var list = allowances
        guard list.indices.contains(index) else { return }
        list[index] = changed.json
        draft.fields["allowances"] = .array(list)
      })
  }

  private func remove(_ index: Int) {
    var list = allowances
    guard list.indices.contains(index) else { return }
    list.remove(at: index)
    draft.fields["allowances"] = .array(list)
  }
}

private struct PwAllowanceRow: View {
  @Binding var allowance: PwDraft
  let onRemove: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Field(t("Allowance (English)")) { TextInput(text: english) }
      Field(t("Allowance (Arabic)"), optional: true) {
        TextInput(text: arabic).environment(\.layoutDirection, .rightToLeft)
      }
      if allowance.text("name").isEmpty && allowance.text("nameAr").isEmpty {
        // `ALLOWANCE_SUGGESTIONS`, in the language on screen.
        FlowLayout(spacing: 6, lineSpacing: 6) {
          ForEach(0..<PwEmployees.allowanceSuggestions.count, id: \.self) { index in
            let suggestion = PwEmployees.allowanceSuggestions[index]
            WebButton(Localization.language == .ar ? suggestion.ar : t(suggestion.en), variant: .outline, size: .xs) {
              allowance = PwDraft(
                Localization.language == .ar
                  ? PwEmployees.namingAllowance(allowance.json, arabic: suggestion.ar)
                  : PwEmployees.namingAllowance(allowance.json, english: t(suggestion.en)))
            }
          }
        }
      }
      Field(t("Amount")) { PwNumberField(value: $allowance.number("amount")) }
      Switch(t("Counts toward the end-of-service wage"), isOn: $allowance.flag("countsForEos"))
      WebButton(t("Remove allowance"), icon: .trash2, variant: .ghost, size: .sm, action: onRemove)
    }
    .padding(12)
    .modifier(InputChrome(focused: false))
  }

  /// The English name; a suggestion's Arabic one filled in when none was typed.
  private var english: Binding<String> {
    Binding<String>(
      get: { allowance.text("name") },
      set: { allowance = PwDraft(PwEmployees.namingAllowance(allowance.json, english: $0)) })
  }

  /// The Arabic name; a suggestion's English one filled in when none was typed.
  private var arabic: Binding<String> {
    Binding<String>(
      get: { allowance.text("nameAr") },
      set: { allowance = PwDraft(PwEmployees.namingAllowance(allowance.json, arabic: $0)) })
  }
}

private struct PwStatusCard: View {
  @Binding var draft: PwDraft
  let errors: [String: String]

  var body: some View {
    Card {
      CardHeader(t("Employment status"))
      CardBody {
        VStack(alignment: .leading, spacing: 16) {
          Field(t("Status")) {
            Select(
              selection: $draft.text("status"),
              options: PwEmployeeOptions.statuses.map { SelectOption($0, PePeople.statusLabel($0)) })
          }
          if draft.text("status") == "left" {
            Field(t("Leaving date"), error: errors["leavingDate"]) { DateField(value: $draft.day("leavingDate")) }
            Field(t("Reason for leaving"), error: errors["leavingReason"]) {
              Select(
                selection: $draft.text("leavingReason"),
                options: [SelectOption("", t("Choose a reason"))]
                  + PePeople.leavingReasons.map { SelectOption($0, PePeople.leavingReasonLabel($0)) })
            }
          }
        }
      }
    }
  }
}

/// `drivingLicenceRequired`: from the job title, or set for the employee.
extension PwJobCard {
  var drives: Binding<String> {
    Binding<String>(
      get: {
        switch draft.fields["drivingLicenceRequired"] {
        case .bool(true)?: "yes"
        case .bool(false)?: "no"
        default: "auto"
        }
      },
      set: { value in draft.fields["drivingLicenceRequired"] = value == "auto" ? .null : .bool(value == "yes") })
  }

  var drivesHint: String {
    switch drives.wrappedValue {
    case "yes": t("A valid driving licence is needed.")
    case "no": t("No driving licence is needed, whatever the job title.")
    default:
      SuCompliance.isDriverTitle(.object(draft.fields))
        ? t("A driver by the job title: a valid driving licence is needed.") : t("Not a driver by the job title.")
    }
  }
}

/// `Central Agency review card`: stateless staff hold one instead of a residency; the work permit is optional.
private struct PwReviewCard: View {
  @Binding var draft: PwDraft
  @Environment(AppModel.self) private var model

  var body: some View {
    Card {
      CardHeader(
        t("Central Agency review card"),
        description: t("Stateless staff hold a review card instead of a residency. The work permit is optional."))
      CardBody {
        VStack(alignment: .leading, spacing: 16) {
          Field(t("Review card number"), optional: true) {
            TextInput(text: $draft.text("centralCardNumber")).environment(\.layoutDirection, .leftToRight)
          }
          Field(t("Review card expiry"), optional: true) { DateField(value: $draft.day("centralCardExpiry")) }
          Field(t("Work permit number"), optional: true) { TextInput(text: $draft.text("workPermitNumber")) }
          Field(t("Work permit expiry"), optional: true) { DateField(value: $draft.day("workPermitExpiry")) }
          Field(t("Job title on the work permit"), hint: t("As registered with PAM."), optional: true) {
            TextInput(text: $draft.text("pamJobTitle"))
          }
          PwWarnField(t("Salary on the work permit"), warning: permitWarning, optional: true) {
            PwNumberField(value: $draft.number("permitSalary"))
          }
        }
      }
    }
  }

  private var permitWarning: String? {
    let permitSalary = draft.number("permitSalary")
    guard permitSalary > 0, PwEmployeeOptions.pay(draft, model.one).monthly < permitSalary else { return nil }
    return t("The monthly pay is lower than the salary on the work permit.")
  }
}
