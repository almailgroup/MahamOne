import MahamKit
import SwiftUI
import UIKit

// Maham People's home (`/people`), the staff directory (`/people/directory`)
// and the employees of the companies searched (`/people/all`):
// src/apps/people/pages/overview/{index,directory,all-companies}.tsx.

// MARK: - Overview

/// `/people`: the headcount, who is away today, what comes up in the next
/// month and the departments. No salaries: those stay in Payroll.
struct PeOverviewPage: View {
  var body: some View {
    PeGate { PeOverviewView() }
  }
}

/// What the overview shows, worked out from the records.
@MainActor
private struct PeOverviewData {
  var byId: [String: PeEmployee] = [:]
  var contacts: [PeContact] = []
  var away: [PeLeaveRecord] = []
  var groups: [PeDepartmentCount] = []
  var upcoming: [PeMilestone] = []
  var joiners = 0
  var papers = 0
  var reasons: [PeLeaveReason] = []
  var lettersOn = false
  var toPrint = 0

  static func make(_ one: OneData) -> PeOverviewData {
    let today = PeDates.today
    let employees = one.peEmployees
    let people = one.pePeopleSettings
    let awayMap = PeDirectory.awayOn(one.peLeaveRecords, today)
    let byId = Dictionary(employees.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let contacts = PeDirectory.contacts(employees, away: Set(awayMap.keys), list: people.departments)
    let entries = PeCompliance.registerEntries(
      employees: employees, documents: one.records(.complianceDocuments), days: people.reminderDays,
      byType: people.reminderDaysByType)
    var papers = 0
    for entry in entries {
      guard let id = entry.employeeId, byId[id] != nil else { continue }
      if PeCompliance.expiry(entry.expiryDate, entry.reminderDays, on: today).status != .valid { papers += 1 }
    }
    var data = PeOverviewData()
    data.byId = byId
    data.contacts = contacts
    data.away = awayMap.values.filter { byId[$0.employeeId] != nil }.sorted { $0.end < $1.end }
    data.groups = PeDirectory.departments(contacts)
    data.upcoming = PeDirectory.comingUp(employees, today: today)
    data.joiners = PeDirectory.newJoiners(employees, today: today).count
    data.papers = papers
    data.reasons = one.pePayrollSettings.leaveReasons
    // Letters count as on only when the server has them too (`letters.on`), as everywhere.
    data.lettersOn = PwLetterAccess.on(one)
    data.toPrint =
      data.lettersOn
      ? one.records(.employeeLetters).filter { $0.str("status") == "issued" && $0.text("printedAt") == nil }.count : 0
    return data
  }
}

private struct PeOverviewView: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let one = model.one
    let format = one.format
    let data = PeOverviewData.make(one)
    let biggest = data.groups.first?.count ?? 0
    WebPage(refresh: { [model] in await model.one.sync() }) {
      PageHeader(t("Overview"), description: subtitle) {
        WebButton(t("Directory"), icon: .idCard, variant: .outline) { router.push(.directory) }
        if PwKinds.can(PwKinds.employee) {
          WebButton(t("Add employee"), icon: .userPlus, haptic: .press) { router.push(.newEmployee) }
        }
      }
      VStack(alignment: .leading, spacing: 20) {
        VStack(spacing: 12) {
          PePair {
            PeStat(label: t("Employees"), value: format.count(data.contacts.count), icon: .usersRound) {
              router.push(.employees)
            }
          } second: {
            PeStat(label: t("Away today"), value: format.count(data.away.count), icon: .plane) {
              router.push(.leave)
            }
          }
          PePair {
            PeStat(label: t("Joined in the last 30 days"), value: format.count(data.joiners), icon: .userPlus) {
              router.push(.employees)
            }
          } second: {
            PeStat(
              label: t("Papers to renew"), value: format.count(data.papers), icon: .fileWarning,
              tone: data.papers > 0 ? .amber(700) : nil
            ) {
              router.push(.complianceDocuments)
            }
          }
        }
        awayCard(data, format: format)
        comingUpCard(data, format: format)
        departmentsCard(data, biggest: biggest, format: format)
        VStack(spacing: 12) {
          PeShortcut(icon: .wallet, label: t("Pay runs")) { router.push(.payroll) }
          PeShortcut(icon: .calendarDays, label: t("Leave")) { router.push(.leave) }
          PeShortcut(icon: .handCoins, label: t("Staff loans")) { router.push(.loans) }
          if data.lettersOn {
            PeShortcut(icon: .mails, label: lettersLabel(data.toPrint)) { router.push(.letters) }
          }
        }
      }
    }
  }

  private var subtitle: String {
    let app = SuiteManifests.people.title(arabic: LanguageStore.shared.isArabic)
    let company = model.one.company.map { localName($0) } ?? ShellCompany.name(model)
    return company.isEmpty ? app : app + " · " + company
  }

  private func lettersLabel(_ count: Int) -> String {
    count > 0 ? tp(count, "Letters: {count} to print", "Letters: {count} to print") : t("Letters")
  }

  private func awayCard(_ data: PeOverviewData, format: CompanyFormat) -> some View {
    Card {
      CardHeader(t("Away today"))
      if data.away.isEmpty {
        PeCardNote(t("Everyone is in today."))
      } else {
        PeRows {
          ForEach(data.away) { record in
            let name = data.byId[record.employeeId]?.displayName ?? ""
            let leave = PeLeave.label(record, data.reasons)
            let until = t("Until {date}", ["date": format.date(record.end)])
            PePersonRow(name: name, detail: leave + " · " + until) {
              router.push(.employee(id: record.employeeId))
            }
          }
        }
      }
    }
  }

  private func comingUpCard(_ data: PeOverviewData, format: CompanyFormat) -> some View {
    Card {
      CardHeader(t("Coming up"), description: tp(30, "In the next {count} day", "In the next {count} days"))
      if data.upcoming.isEmpty {
        PeCardNote(t("Nothing in the next month."))
      } else {
        PeRows {
          ForEach(data.upcoming.prefix(8)) { milestone in
            let name = data.byId[milestone.employeeId]?.displayName ?? ""
            PePersonRow(name: name, detail: milestone.label + " · " + format.date(milestone.date)) {
              router.push(.employee(id: milestone.employeeId))
            }
          }
        }
      }
    }
  }

  private func departmentsCard(_ data: PeOverviewData, biggest: Int, format: CompanyFormat) -> some View {
    Card {
      CardHeader(t("Departments"))
      if data.groups.isEmpty {
        PeCardNote(t("No employees yet"))
      } else {
        VStack(spacing: 10) {
          ForEach(data.groups.prefix(8)) { group in
            PeDepartmentBar(
              name: group.displayName.isEmpty ? t("No department") : group.displayName,
              count: format.count(group.count), share: Double(group.count) / Double(max(1, biggest))
            ) {
              // `/people/directory?department=<name>`: the directory opens on that department
              // ("No department" too, and a name in Arabic, handed over as it is).
              PeDirectoryRequest.shared.department = group.name
              router.push(.directory)
            }
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
      }
    }
  }
}

/// Someone in a card's list: their initials, name and a line about them.
struct PePersonRow: View {
  let name: String
  let detail: String
  var image: UIImage?
  let action: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    Button {
      Haptics.play(.tap)
      action()
    } label: {
      HStack(spacing: 12) {
        PeAvatar(name: name, size: 36, image: image)
        VStack(alignment: .leading, spacing: 2) {
          Text(name)
            .font(.web(14, .medium))
            .foregroundStyle(palette.slate(800))
            .lineLimit(1)
          Text(detail)
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .frame(minHeight: 52)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressedFill(radius: 0, color: .slate(50)))
    .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
  }
}

/// A department with its headcount and a bar of its share of the biggest.
private struct PeDepartmentBar: View {
  let name: String
  let count: String
  let share: Double
  let action: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    Button {
      Haptics.play(.tap)
      action()
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(name)
            .font(.web(14))
            .foregroundStyle(palette.slate(700))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
          Text(count)
            .font(.web(14, tabular: true))
            .foregroundStyle(palette.slate(500))
        }
        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            Capsule().fill(palette.slate(100))
            Capsule()
              .fill(palette[.emerald(500)])
              .frame(width: proxy.size.width * max(0.04, min(1, share)))
          }
        }
        .frame(height: 6)
      }
      .frame(minHeight: 36)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

/// A shortcut to a page of Payroll (`Shortcut`).
private struct PeShortcut: View {
  let icon: Icon
  let label: String
  let action: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    Button {
      Haptics.play(.tap)
      action()
    } label: {
      Card {
        HStack(spacing: 12) {
          IconView(icon, size: 16).foregroundStyle(palette[.emerald(700)])
          Text(label)
            .font(.web(14, .medium))
            .foregroundStyle(palette.slate(700))
            .frame(maxWidth: .infinity, alignment: .leading)
          IconView(.arrowRight, size: 16).foregroundStyle(palette.slate(400))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 48)
      }
    }
    .buttonStyle(PressedScale())
  }
}

// MARK: - Directory

/// The department the directory opens on (`?department=`), handed over by the Overview's rows;
/// "" is "No department".
@MainActor
final class PeDirectoryRequest {
  static let shared = PeDirectoryRequest()
  var department: String?
}

/// `/people/directory`: who works here and how to reach them, a card per person.
struct PeDirectoryPage: View {
  var body: some View {
    PeGate { PeDirectoryView() }
  }
}

private struct PeDirectoryView: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var query = ""
  @State private var department = "*"

  var body: some View {
    let one = model.one
    // The cards and departments are worked out once while the records stay as they are: a
    // keystroke in the search only finds.
    let today = PeDates.today
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    let contacts = one.memo("pe.directory|\(today)|\(language)") {
      let away = Set(PeDirectory.awayOn(one.peLeaveRecords, today).keys)
      return PeDirectory.contacts(one.peEmployees, away: away, list: one.pePeopleSettings.departments)
    }
    let groups = one.memo("pe.directory.groups|\(today)|\(language)") { PeDirectory.departments(contacts) }
    let shown = PeDirectory.find(contacts, query: query, department: department == "*" ? nil : department)
    WebPage(refresh: { [model] in await model.one.sync() }) {
      PageHeader(t("Directory"), description: tp(contacts.count, "{count} employee", "{count} employees"))
      if contacts.isEmpty {
        Card {
          WebEmptyState(icon: .usersRound, title: t("No employees yet")) {
            if PwKinds.can(PwKinds.employee) {
              WebButton(t("Add employee"), haptic: .press) { router.push(.newEmployee) }
            }
          }
        }
      } else {
        VStack(alignment: .leading, spacing: 8) {
          TextInput(text: $query, placeholder: t("Name, job, phone…"), leadingIcon: .search)
            .accessibilityLabel(Text(t("Search the directory")))
          if groups.count > 1 {
            Select(selection: $department, options: departmentOptions(groups))
          }
        }
        .padding(.bottom, 16)
        if shown.isEmpty {
          Card { WebEmptyState(icon: .search, title: t("No one matches your search")) }
        } else {
          LazyVStack(spacing: 12) {
            ForEach(shown) { contact in
              PeContactCard(contact: contact)
            }
          }
        }
      }
    }
    // `?department=`: opened on a department (the Overview's rows).
    .onAppear {
      if let asked = PeDirectoryRequest.shared.department {
        PeDirectoryRequest.shared.department = nil
        department = asked
      }
    }
  }

  private func departmentOptions(_ groups: [PeDepartmentCount]) -> [SelectOption<String>] {
    var options = [SelectOption("*", t("All departments"))]
    for group in groups {
      let name = group.displayName.isEmpty ? t("No department") : group.displayName
      options.append(SelectOption(group.name, "\(name) (\(group.count))"))
    }
    return options
  }
}

/// A person's contact card: their job and department, phone and email.
private struct PeContactCard: View {
  let contact: PeContact
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    Card {
      HStack(alignment: .top, spacing: 12) {
        PeAvatar(name: contact.displayName, size: 48)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 8) {
            Button {
              Haptics.play(.tap)
              router.push(.employee(id: contact.id))
            } label: {
              Text(contact.displayName)
                .font(.web(14, .semibold))
                .foregroundStyle(palette.slate(900))
                .lineLimit(1)
            }
            .buttonStyle(.plain)
            if contact.onLeave { Badge(t("On leave"), tone: .amber) }
          }
          Text(jobLine)
            .font(.web(14))
            .foregroundStyle(palette.slate(600))
            .lineLimit(1)
          VStack(alignment: .leading, spacing: 0) {
            if let url = PeContactLinks.phone(contact.phone) {
              PeContactLink(icon: .phone, text: contact.phone, url: url)
            }
            if let url = PeContactLinks.email(contact.email) {
              PeContactLink(icon: .mail, text: contact.email, url: url)
            }
          }
          .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(16)
    }
  }

  private var jobLine: String {
    let job = localName(contact.jobTitle, contact.jobTitleAr)
    let department = localName(contact.department, contact.departmentAr)
    let parts = [job, department].filter { !$0.isEmpty }
    return parts.isEmpty ? "—" : parts.joined(separator: " · ")
  }
}

/// A phone number or an email address that opens.
struct PeContactLink: View {
  let icon: Icon
  let text: String
  let url: URL
  @Environment(\.palette) private var palette

  var body: some View {
    Link(destination: url) {
      HStack(spacing: 6) {
        IconView(icon, size: 14)
        Text(verbatim: text)
          .font(.web(14))
          .lineLimit(1)
          .environment(\.layoutDirection, .leftToRight)
      }
      .foregroundStyle(palette.primary(700))
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
  }
}

// MARK: - All companies

/// `/people/all`: the employees of the companies searched, found from one
/// place. Only the company open on this iPhone has its records here; no
/// pay, IBAN or Civil ID shows.
struct PeAllCompaniesPage: View {
  var body: some View {
    // Employees of several companies: each company's own role decides, not the open one's.
    PeAnyCompanyGate { PeAllCompaniesView() }
  }
}

/// `AnyCompanyPeopleGate`: the page is for anyone who sees employees in a
/// company on this iPhone. With the open company's People, as every People
/// page (`PeGate`); without, when their role in another company sees them
/// (that company's limits are read from the cloud as the page loads, and the
/// open company's employees are left out). While the open company's People
/// is shut only until the owner's limits on the person are known, the
/// spinner, not a lock card on a guess.
struct PeAnyCompanyGate<Content: View>: View {
  @Environment(SuiteState.self) private var suite
  @Environment(AppModel.self) private var model
  private let content: () -> Content

  init(@ViewBuilder content: @escaping () -> Content) {
    self.content = content
  }

  var body: some View {
    if !suite.roleKnown {
      PeLoadingPage()
    } else if suite.access(.people).canOpen {
      PeGate(content: content)
    } else if PeAnyCompany.seesPeopleElsewhere(model) {
      content()
    } else if Roles.canSeePeople(suite.role), !suite.limitsKnown() {
      PeLoadingPage()
    } else {
      PeLockedPage(role: suite.role)
    }
  }
}

@MainActor
enum PeAnyCompany {
  /// A company other than the open one where the person's role sees employees.
  static func seesPeopleElsewhere(_ model: AppModel) -> Bool {
    model.business.companies.contains { $0.id != model.one.companyId && $0.role.seesPeople }
  }
}

private struct PeAllCompaniesView: View {
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var view = "current"
  @State private var query = ""
  @State private var category = ""
  @State private var department = ""
  /// The company and the company type chosen ("" for all), as the web's filters.
  @State private var companyId = ""
  @State private var typeId = ""
  @State private var shownCount = 50
  /// The other companies where the person sees employees, as the cloud has them.
  @State private var others: [PeGroupCompany] = []
  /// The other companies the cloud couldn't be asked about the last time (offline, a timeout).
  @State private var failed: [String] = []
  @State private var loading = true

  /// Opens on the filters last used on this iPhone (`loadFilters`), never on what was typed.
  init() {
    let saved = PwAllCompaniesFilters.read(
      UserDefaults.standard.string(forKey: PwAllCompaniesFilters.key), categories: PePeople.categoryFilters)
    _view = State(initialValue: saved.view ?? "current")
    _category = State(initialValue: saved.category ?? "")
    _department = State(initialValue: saved.department ?? "")
    _companyId = State(initialValue: saved.companyId ?? "")
    _typeId = State(initialValue: saved.typeId ?? "")
  }

  /// The filters as they are remembered on this iPhone (`saveFilters`), "all" left out; a company,
  /// type or department no longer listed stays remembered, as on the web.
  private var remembered: PwAllCompaniesFilters {
    func chosen(_ value: String) -> String? { value.isEmpty ? nil : value }
    return PwAllCompaniesFilters(
      companyId: chosen(companyId), typeId: chosen(typeId), department: chosen(department), category: chosen(category),
      view: view)
  }

  /// A filter as the web's `active` shows it: a choice no longer listed is "all" ("").
  private func listed(_ choice: Binding<String>, in values: [String]) -> Binding<String> {
    Binding(get: { values.contains(choice.wrappedValue) ? choice.wrappedValue : "" }, set: { choice.wrappedValue = $0 })
  }

  /// The person sees the open company's employees (`seesPeopleIn`).
  private var seesHere: Bool { PeGroupSearch.seesPeopleHere(model, suite: suite) }

  /// The open company (when its employees are the person's to see), and the
  /// others switched on for the search (`included`).
  private var included: [PeGroupCompany] {
    var list: [PeGroupCompany] = []
    if let company = model.one.company, seesHere, PeGroupSearch.onHere(model) {
      list.append(PeGroupCompany(id: company.rid, record: company, on: true, employees: model.one.peEmployees))
    }
    return list + others.filter(\.on)
  }

  var body: some View {
    let companies = included
    let employees = companies.flatMap { group in group.employees.map { (company: group, employee: $0) } }
    let current = employees.filter(\.employee.isCurrent).count
    let departments = Array(Set(employees.map(\.employee.department).filter { !$0.isEmpty })).sorted {
      $0.localizedCompare($1) == .orderedAscending
    }
    let shown = filtered(employees, among: companies)
    WebPage(refresh: { await refresh() }) {
      PageHeader(
        t("All companies"),
        description: companies.isEmpty
          ? t("Employees of the companies on this device")
          : tp(
            companies.count, "Employees of {count} company on this device",
            "Employees of {count} companies on this device")
      ) {
        if !shown.isEmpty {
          WebButton(t("Export CSV"), icon: .download, variant: .outline) { CsvExport.share(csv(shown)) }
        }
      }
      if loading {
        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
      } else if !failed.isEmpty && employees.isEmpty {
        // A company couldn't be read: not taken for one the person doesn't see
        // or one without employees.
        readFailed
      } else if !seesHere && others.isEmpty {
        // No company on this iPhone where the person sees employees after all.
        Card {
          WebEmptyState(
            icon: .lock, title: t("Payroll and people are private"),
            description: t(
              "Your role doesn’t show employees in any company on this device. Ask the owner if you need them."))
        }
      } else if companies.isEmpty {
        Card {
          WebEmptyState(
            icon: .building2, title: t("No company is switched on yet"),
            description: t("Switch on below the companies whose employees you want to find from one place."))
        }
      } else {
        // The employees of the companies read, under what couldn't be.
        if !failed.isEmpty { readFailed }
        ListCard {
          Segmented(
            selection: $view,
            options: [
              SegmentOption("current", t("Current employees"), count: current),
              SegmentOption("left", t("Left"), count: employees.count - current),
              SegmentOption("all", t("All"), count: employees.count),
            ])
          TextInput(text: $query, placeholder: t("Search employees…"), leadingIcon: .search)
          Select(selection: $category, options: categoryOptions)
          // `companies` and `companyTypes`: narrowed to one company, or one type of company.
          Select(selection: listed($companyId, in: companies.map(\.id)), options: companyOptions(companies))
          let types = typeOptions(companies)
          if types.count > 1 {
            Select(selection: listed($typeId, in: types.map(\.value)), options: types)
          }
          if !departments.isEmpty {
            Select(selection: listed($department, in: departments), options: departmentOptions(departments))
          }
        } rows: {
          if shown.isEmpty {
            PeCardNote(employees.isEmpty ? t("No employees yet") : t("No employees match."), centered: true)
          } else {
            ForEach(shown.prefix(shownCount), id: \.employee.id) { item in
              let e = item.employee
              PeLineRow(
                title: e.displayName, detail: [e.number, e.job].filter { !$0.isEmpty }.joined(separator: " · ")
              ) {
                PeAvatar(name: e.displayName, size: 40)
              } trailing: {
                Text(localName(item.company.record))
                  .font(.web(14))
                  .foregroundStyle(palette.slate(600))
                  .lineLimit(1)
                // The company's type under its name, as the web's row.
                let type = PeGroupSearch.typeName(item.company.record)
                if !type.isEmpty {
                  Text(type).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
                }
                if e.status != "active" {
                  Badge(PePeople.statusLabel(e.status), tone: e.status == "left" ? .slate : .blue)
                }
              } action: {
                open(e, in: item.company)
              }
            }
            if shown.count > shownCount {
              ListShowMore(remaining: shown.count - shownCount) { shownCount += 50 }
            }
          }
        }
      }
      if seesHere || !others.isEmpty {
        switches
      }
    }
    .task { await load() }
    .onChange(of: query) { _, _ in shownCount = 50 }
    .onChange(of: view) { _, _ in shownCount = 50 }
    .onChange(of: remembered) { _, now in UserDefaults.standard.set(now.json, forKey: PwAllCompaniesFilters.key) }
  }

  /// `Companies searched`: the open company is switched here; the others in their own Settings.
  private var switches: some View {
    Card {
      CardHeader(
        t("Companies searched"),
        description: t(
          "For everyone in each company who sees employees: switch on the companies whose employees can be found here and in search."
        ))
      CardBody {
        // The open company's switch only where the person sees its employees.
        PeGroupSearchSwitches(here: seesHere, others: others) { await load() }
      }
    }
  }

  /// Some other company couldn't be read from the cloud (offline, a timeout):
  /// said so, with Try again, and nothing of it shown.
  private var readFailed: some View {
    Card {
      WebEmptyState(
        icon: .cloudOff, title: t("Some companies could not be read"),
        description: t("Their employees aren’t shown until the cloud can be reached. Try again in a moment.")
      ) {
        WebButton(t("Try again"), icon: .rotateCcw, variant: .outline) {
          loading = true
          Task { await load() }
        }
      }
    }
    .padding(.bottom, 16)
  }

  /// Pulled down: the open company synced, and the others read again (they
  /// come from the cloud, not from the sync).
  private func refresh() async {
    await model.one.sync()
    await load()
  }

  /// The other companies where the person sees employees: their record, their
  /// switch and, when it is on, their employees (no pay, IBAN or Civil ID is
  /// shown), and those that couldn't be read.
  private func load() async {
    defer { loading = false }
    guard model.one.teamAPI != nil else { return }
    let read = await PeGroupSearch.read(model, employees: true)
    others = read.companies
    failed = read.failed
  }

  /// Opens the employee in their company (`openInCompany`).
  private func open(_ employee: PeEmployee, in company: PeGroupCompany) {
    guard company.id != model.one.companyId, let listed = model.business.companies.first(where: { $0.id == company.id })
    else {
      router.push(.employee(id: employee.id))
      return
    }
    // Another company's: a form with changes in another tab asks first.
    router.guarded { [model, router] in
      model.business.select(listed)
      router.push(.employee(id: employee.id))
    }
  }

  /// `employeesCsv`: no pay, IBAN or Civil ID.
  private func csv(_ shown: [(company: PeGroupCompany, employee: PeEmployee)]) -> CsvExport {
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    let headers = [
      t("Company"), t("Company type"), t("Number"), t("Name (English)"), t("Name (Arabic)"), t("Nationality"),
      t("Category"), t("Job title"), t("Department"), t("Hire date"), t("Phone"), t("Email"), t("Status"),
    ]
    let rows: [[CsvValue]] = shown.map { item in
      let e = item.employee
      let type = SwCompany.normalizeType(item.company.record["companyType"])
      let typeName = type.map { localName($0["name"]?.string ?? "", $0["nameAr"]?.string) } ?? ""
      return [
        .text(localName(item.company.record)), .text(typeName), .text(e.number), .text(e.name),
        .text(e.nameAr ?? ""), .text(Geo.countryName(e.nationality, locale: language)),
        .text(PePeople.categoryLabel(e)), .text(localName(e.jobTitle, e.jobTitleAr)), .text(e.department),
        .text(e.hireDate ?? ""), .text(e.phone), .text(e.email), .text(PePeople.statusLabel(e.status)),
      ]
    }
    return CsvExport(name: "employees-all-companies-\(PeDates.today)", headers: headers, rows: rows)
  }

  private var categoryOptions: [SelectOption<String>] {
    var options = [SelectOption("", t("All categories"))]
    for filter in PePeople.categoryFilters {
      options.append(SelectOption(filter, PePeople.categoryLabel(filter)))
    }
    return options
  }

  private func departmentOptions(_ names: [String]) -> [SelectOption<String>] {
    var options = [SelectOption("", t("All departments"))]
    for name in names { options.append(SelectOption(name, name)) }
    return options
  }

  private func companyOptions(_ companies: [PeGroupCompany]) -> [SelectOption<String>] {
    [SelectOption("", t("All companies"))] + companies.map { SelectOption($0.id, localName($0.record)) }
  }

  /// `companyTypes`: the types the companies have, once each.
  private func typeOptions(_ companies: [PeGroupCompany]) -> [SelectOption<String>] {
    var options = [SelectOption("", t("All types"))]
    var seen: Set<String> = []
    for company in companies {
      guard let id = Self.typeId(company), !seen.contains(id) else { continue }
      seen.insert(id)
      options.append(SelectOption(id, PeGroupSearch.typeName(company.record)))
    }
    return options
  }

  private static func typeId(_ company: PeGroupCompany) -> String? {
    SwCompany.normalizeType(company.record["companyType"])?["id"]?.string
  }

  /// `findEmployees`: the view, category and department chosen, and every word typed.
  private func filtered(
    _ employees: [(company: PeGroupCompany, employee: PeEmployee)], among companies: [PeGroupCompany]
  ) -> [(company: PeGroupCompany, employee: PeEmployee)] {
    // A company, type or department chosen that is no longer listed (switched off since, or remembered
    // from an earlier visit) is "all", as the web's.
    let companyId = companies.contains { $0.id == self.companyId } ? self.companyId : ""
    let types = Set(companies.compactMap(Self.typeId))
    let typeId = types.contains(self.typeId) ? self.typeId : ""
    let department = employees.contains { $0.employee.department == self.department } ? self.department : ""
    // `normalizeSearch`: Arabic letters in any form, as the website finds them.
    let words = SearchNormalize.normalize(query).split(separator: " ").map(String.init)
    return employees.filter { item in
      let e = item.employee
      if !companyId.isEmpty && item.company.id != companyId { return false }
      if !typeId.isEmpty && Self.typeId(item.company) != typeId { return false }
      if !department.isEmpty && e.department != department { return false }
      if !category.isEmpty && !PePeople.inCategory(e, category) { return false }
      if view == "current" && !e.isCurrent { return false }
      if view == "left" && e.isCurrent { return false }
      if words.isEmpty { return true }
      let text = SearchNormalize.normalize(
        [e.name, e.nameAr ?? "", e.number, e.jobTitle, e.jobTitleAr ?? "", e.department, e.email]
          .filter { !$0.isEmpty }.joined(separator: " "))
      let numbers = [SearchNormalize.compact(e.phone), SearchNormalize.compact(e.civilId)].filter { !$0.isEmpty }
      return words.allSatisfy { word in
        if text.contains(word) { return true }
        let typed = SearchNormalize.compact(word)
        return !typed.isEmpty && numbers.contains { $0.contains(typed) }
      }
    }
    // By name, then by company name, as the web's.
    .sorted { a, b in
      let byName = a.employee.displayName.localizedCompare(b.employee.displayName)
      if byName != .orderedSame { return byName == .orderedAscending }
      return localName(a.company.record).localizedCompare(localName(b.company.record)) == .orderedAscending
    }
  }
}

/// A company of the search across companies, with its employees once it is switched on.
struct PeGroupCompany: Identifiable {
  let id: String
  let record: JSONValue
  let on: Bool
  let employees: [PeEmployee]
}

/// The other companies of the search across companies as they were read
/// (`PeGroupSearch.read`), and the ids of those that couldn't be read now.
struct PeGroupRead {
  var companies: [PeGroupCompany] = []
  var failed: [String] = []
}
