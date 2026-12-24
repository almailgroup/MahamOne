import MahamKit
import SwiftUI

// What search finds (`src/features/search/sources.ts` and the palette's
// own entries in `command-palette.tsx`): the apps, pages, reports and
// settings pages, what can be created and the shortcuts (`SearchCatalog`,
// built here on the main actor: a few hundred entries); the company's
// records (`SearchRecordIndex`, built off the main thread by MahamKit's
// `SearchSources.records` and kept until the records change); and the
// employees of the other companies switched on for the search across
// companies (`SearchElsewhere`). Matching and ordering are MahamKit's
// `SearchRank`, the web's `rank.ts`.

// MARK: Who is searching

/// What the person may open and see in the company on screen, as the
/// palette asks it (`useAppAccess`, `useRoleView`): `SuiteState.access`
/// is their role's access lowered by the owner's limits on them, and
/// nothing of People until the role is known.
@MainActor
struct SearchAccess {
  let suite: SuiteState
  /// The role the company's copy on this iPhone was last given.
  let copyRole: MemberRole?

  init(suite: SuiteState, model: AppModel) {
    self.suite = suite
    copyRole = model.one.copyRole
  }

  /// Payroll and people data may be found: employees, their papers and
  /// files, payroll pages. Never for staff and viewers, nor for anyone the
  /// owner closed People to, nor before the role is known; and never while
  /// the copy on this iPhone was given a role that doesn't see them.
  var people: Bool {
    suite.roleKnown && suite.access(.people).canOpen && Roles.canSeePeople(suite.role)
      && (copyRole.map { Roles.canSeePeople($0) } ?? true)
  }

  /// The apps the person may open, in the layout's order.
  var apps: [SuiteApp] { suite.visibleApps }

  func canOpen(_ id: SuiteAppID) -> Bool { suite.access(id).canOpen }

  /// Nothing to create for those who only look (the same rule as the New menus).
  var create: Bool { !suite.readOnly }
}

// MARK: Pages and actions

/// The pages and actions search finds (`staticEntries`): each app the
/// person may open (the current one first) with its pages, each under the
/// app that owns it, and its footer links; the reports and settings pages;
/// what they may create; and the shortcuts that open a page with a filter.
struct SearchCatalog {
  private(set) var entries: [SearchEntry] = []
  /// Each page's and action's own icon (`iconsFor(apps)`).
  private(set) var icons: [String: Icon] = [:]
  /// The app an app's entry opens.
  private(set) var apps: [String: SuiteAppID] = [:]
  private(set) var byKey: [String: SearchEntry] = [:]

  /// A page by address, its words and how it ranks.
  private struct Page {
    let to: String
    let label: String
    let icon: Icon?
    let boost: Double
    var keywords: String?
    var group: String?
  }

  /// Reports and settings pages, so they can be reached in two keystrokes (`SUB_PAGES`).
  private static let subPages:
    [(label: String, to: String, keywords: String?, app: SuiteAppID?, chequePrinting: Bool)] = [
      ("Balance sheet", "/reports/balance-sheet", nil, nil, false),
      ("Profit and loss", "/reports/profit-and-loss", "income statement", nil, false),
      ("Cash flow", "/reports/cash-flow", nil, nil, false),
      ("Trial balance", "/reports/trial-balance", nil, nil, false),
      ("General ledger", "/reports/general-ledger", nil, nil, false),
      ("Receivables aging", "/reports/aging", "who owes", nil, false),
      ("Payables aging", "/reports/payables", nil, nil, false),
      ("Sales by client", "/reports/sales", nil, nil, false),
      ("Stock valuation", "/reports/stock-valuation", nil, nil, false),
      ("Auditor pack", "/reports/auditor-pack", nil, nil, false),
      ("Company profile", "/settings/company", "logo stamp address", nil, false),
      ("Payment details", "/settings/payments", "bank iban", nil, false),
      ("Numbering", "/settings/numbering", nil, nil, false),
      ("Items and units", "/settings/items", "sku codes units", nil, false),
      // Found while the switches are off: this is where they are.
      (
        "Compliance and files", "/settings/compliance",
        "find files papers attachments scans contracts vehicles reminders licences", nil, false
      ),
      ("Cheque layouts", "/cheques/layouts", "print cheque burgan kfh", nil, true),
      ("Email templates", "/settings/emails", nil, nil, false),
      ("Import data", "/settings/import", "csv excel", nil, false),
      ("Backup & data", "/settings/data", "export restore", nil, false),
      ("Payroll settings", "/payroll/settings", nil, .people, false),
      ("Leave reasons", "/payroll/leave-reasons", "emergency compensatory", .people, false),
      ("Your account", "/settings/account", "profile password sign out", nil, false),
      ("Team", "/settings/team", "members invite users roles", nil, false),
      ("Approval settings", "/settings/approvals", "approve approval void delete super admin owner", nil, false),
      ("Cloud and sync", "/settings/cloud", "sync status offline cloud devices", nil, false),
    ]

  /// Shortcuts that open a page with a filter, found by what people ask for (`SHORTCUTS`).
  private static let shortcuts: [(key: String, label: String, to: String, keywords: String?, app: SuiteAppID?)] = [
    ("cheques-week", "Cheques due this week", "/cheques?filter=week", "pdc maturing", nil),
    ("cheques-issued-week", "Issued cheques due this week", "/cheques?tab=issued&filter=week", nil, nil),
    ("overdue-invoices", "Overdue invoices", "/invoices?status=overdue", nil, nil),
    ("low-stock", "Low stock", "/products?filter=low", "reorder", nil),
    ("expiring", "Expiring documents", "/compliance/documents", nil, .compliance),
    ("payroll-leave", "Leave", "/payroll/leave", nil, .people),
    ("payroll-loans", "Staff loans", "/payroll/loans", nil, .people),
    ("stock-count", "Stock count", "/inventory/count", nil, nil),
  ]

  /// Shown before anything is typed (`QUICK_ACTIONS`).
  static let quickActions = [
    "action:invoice", "action:payment_in", "action:expense", "action:bill", "action:cheques-week",
    "action:overdue-invoices",
  ]

  /// The catalog for the person, in the interface language. `flags` are
  /// the company's switches that show or hide pages.
  @MainActor
  static func make(
    _ access: SearchAccess, current: SuiteAppID, flags: NavFlags, chequePrinting: Bool
  ) -> SearchCatalog {
    var catalog = SearchCatalog()
    let suite = access.suite
    let arabic = LanguageStore.shared.isArabic
    var seen = Set<String>()

    func add(_ entry: SearchEntry, icon: Icon?) {
      catalog.entries.append(entry)
      if catalog.byKey[entry.key] == nil { catalog.byKey[entry.key] = entry }
      if let icon, catalog.icons[entry.key] == nil { catalog.icons[entry.key] = icon }
    }

    func page(_ page: Page) {
      let key = "page:\(page.to)"
      guard seen.insert(key).inserted else { return }
      add(
        SearchEntry(
          key: key, kind: .page, title: t(page.label), subtitle: page.group, to: page.to,
          names: [t(page.label), page.label], terms: [page.keywords, page.group], boost: page.boost),
        icon: page.icon)
    }

    // The open app's pages first, so a shared page shows under it.
    let openApps = access.apps
    let ordered = openApps.filter { $0.id == current } + openApps.filter { $0.id != current }
    let openIds = Set(openApps.map(\.id))
    // Then each page under the app that owns it, before another app that
    // shares it (in the split layout, Inventory's stock before Books').
    var deferred: [Page] = []
    func listed(_ app: SuiteApp, _ entry: Page) {
      let owner = suite.appFor(path: entry.to, last: nil)
      if app.id != current, let owner, owner != app.id, openIds.contains(owner) {
        deferred.append(entry)
      } else {
        page(entry)
      }
    }

    for app in ordered {
      let name = app.title(arabic: arabic)
      // The app itself: "people" opens Maham People. Its own entry, so the
      // page at the same address (Books' Dashboard) is still found by its name.
      let key = "app:\(app.id.rawValue)"
      add(
        SearchEntry(
          key: key, kind: .page, title: name, subtitle: t(app.description), to: app.home,
          names: [name, app.name, app.nameAr], terms: [t(app.description)], boost: 35),
        icon: app.icon)
      catalog.apps[key] = app.id
      for entry in app.visibleNav(flags) {
        switch entry {
        case .link(let link):
          listed(
            app,
            Page(
              to: link.to, label: link.label, icon: link.icon, boost: 30, keywords: link.keywords,
              group: app.id == .books ? nil : name))
        case .group(let group):
          let place = app.id == .books ? t(group.label) : "\(name) · \(t(group.label))"
          for child in group.children {
            listed(
              app,
              Page(
                to: child.to, label: child.label, icon: group.icon, boost: 30, keywords: child.keywords, group: place)
            )
          }
        }
      }
      for link in app.footer {
        listed(app, Page(to: link.to, label: link.label, icon: link.icon, boost: 20))
      }
    }
    deferred.forEach(page)

    for sub in subPages {
      if let app = sub.app, !access.canOpen(app) { continue }
      if sub.chequePrinting && !chequePrinting { continue }
      guard hasPage(sub.to) else { continue }
      page(Page(to: sub.to, label: sub.label, icon: nil, boost: 10, keywords: sub.keywords))
    }

    // `createGroups`: the person's role and the owner's limits, the forms this app has.
    for group in access.create ? suite.createGroups(current: current) : [] {
      for action in group.actions {
        add(
          SearchEntry(
            key: "action:\(action.id)", kind: .action, title: t(action.command), to: action.to,
            names: [t(action.command), action.command],
            terms: [t(action.label), action.label, action.keywords, "new create add"], boost: 25),
          icon: action.icon)
      }
    }

    for shortcut in shortcuts {
      if let app = shortcut.app, !access.canOpen(app) { continue }
      guard hasPage(shortcut.to) else { continue }
      add(
        SearchEntry(
          key: "action:\(shortcut.key)", kind: .action, title: t(shortcut.label), to: shortcut.to,
          names: [t(shortcut.label), shortcut.label], terms: [shortcut.keywords], boost: 20),
        icon: nil)
    }
    return catalog
  }

  /// The app has a page at this address (a report it knows, a settings section…).
  @MainActor
  private static func hasPage(_ to: String) -> Bool {
    let route = Route(path: to)
    switch route {
    case .notFound: return false
    // The documents' lists and pages are the shell's own (`RouteView`).
    case .home, .setup, .salesDocuments, .salesDocument, .purchaseDocuments, .purchaseDocument: return true
    case .report(let name): if !AcReportList.ids.contains(AcReportList.parse(name).id) { return false }
    default: break
    }
    return AreaPages.page(for: route) != nil
  }
}

// MARK: The company's records

/// The company's records as search entries (`recordEntries`), built off the
/// main thread when search first needs them and again when the records
/// change (the last build is used meanwhile). An index built for another
/// company, role or language is never shown: it is dropped at once.
@MainActor
@Observable
final class SearchRecordIndex {
  static let shared = SearchRecordIndex()

  /// Nil until the first build for this company and role is done.
  private(set) var entries: [SearchEntry]?
  /// Moves each time `entries` change.
  private(set) var version = 0
  @ObservationIgnored private(set) var byKey: [String: SearchEntry] = [:]

  /// What the index is wanted for (company, people, language, day), what
  /// `entries` were built for, and from which version of the records.
  @ObservationIgnored private var wanted: String?
  @ObservationIgnored private var builtFor: String?
  @ObservationIgnored private var builtRevision: Int?
  @ObservationIgnored private var building = false
  @ObservationIgnored private var again: (model: AppModel, people: Bool)?

  /// The index has the records as they were at `revision`, or newer.
  func covers(_ revision: Int) -> Bool { entries != nil && (builtRevision ?? -1) >= revision }

  /// Builds the index if the records, the company, the role or the
  /// language changed since the last build.
  func refresh(_ model: AppModel, people: Bool) {
    let one = model.one
    guard let companyId = one.companyId, let company = one.company, one.hasData else {
      drop()
      wanted = nil
      return
    }
    let today = ISODates.today()
    let scope = "\(companyId)|\(people)|\(LanguageStore.shared.isArabic)|\(today)"
    if scope == builtFor, one.revision == builtRevision { return }
    if scope != builtFor { drop() }
    wanted = scope
    if building {
      again = (model, people)
      return
    }
    building = true
    let revision = one.revision
    var records = SearchRecords(company: company)
    records.clients = one.records(.clients)
    records.products = one.records(.products)
    // Staff and viewers: their copy has none, and none are even read here.
    records.employees = people ? one.records(.employees) : []
    records.documents = one.records(.documents)
    records.payments = one.records(.payments)
    records.papers = one.records(.complianceDocuments)
    records.vehicles = one.records(.vehicles)
    records.expenses = one.records(.expenses)
    records.assets = one.records(.assets)
    records.securityCheques = one.records(.securityCheques)
    records.attachments = one.records(.attachments)
    records.renewals = one.records(.renewals)
    records.employeeLetters = people ? one.records(.employeeLetters) : []
    records.letterTemplates = people ? one.records(.letterTemplates) : []
    let input = records
    let format = one.format
    let words = SearchWords(translator: Localization.translator, today: today, date: { format.date($0) })
    Task { [weak self] in
      let built = await Task.detached(priority: .userInitiated) {
        let entries = SearchSources.records(input, words: words, people: people)
        var byKey: [String: SearchEntry] = [:]
        byKey.reserveCapacity(entries.count)
        for entry in entries where byKey[entry.key] == nil { byKey[entry.key] = entry }
        return (entries: entries, byKey: byKey)
      }.value
      guard let self else { return }
      self.building = false
      // Still wanted for the same company, role and language (newer records come next).
      if self.wanted == scope {
        self.entries = built.entries
        self.byKey = built.byKey
        self.builtFor = scope
        self.builtRevision = revision
        self.version &+= 1
      }
      if let next = self.again {
        self.again = nil
        self.refresh(next.model, people: next.people)
      }
    }
  }

  private func drop() {
    guard entries != nil || builtFor != nil else { return }
    entries = nil
    byKey = [:]
    builtFor = nil
    builtRevision = nil
    version &+= 1
  }
}

// MARK: Employees of other companies

/// Current employees of the other companies switched on for the search
/// across companies (`useEmployeesEverywhere`, `otherCompanyEmployeeEntries`):
/// each company judged by the person's own role there and the owner's
/// limits on them (`PeGroupSearch.others`), whatever their role in the
/// company open. The web reads them from the browser; here they come from
/// the cloud, read again at most every five minutes while search is used.
@MainActor
@Observable
final class SearchElsewhere {
  static let shared = SearchElsewhere()

  private(set) var entries: [SearchEntry] = []
  /// Moves each time `entries` change.
  private(set) var version = 0
  @ObservationIgnored private var scope: String?
  @ObservationIgnored private var loadedAt: Date?
  @ObservationIgnored private var loading: Task<Void, Never>?

  func refresh(_ model: AppModel) {
    guard let openId = model.one.companyId, let userId = model.one.userId, model.one.teamAPI != nil else {
      clear()
      return
    }
    // Only where the person's role sees people (the owner's limits are asked there).
    let candidates = model.business.companies.filter { $0.id != openId && $0.role.seesPeople }
    guard !candidates.isEmpty else {
      clear()
      return
    }
    let scope =
      ([userId, openId, "\(LanguageStore.shared.isArabic)"] + candidates.map { "\($0.id):\($0.role.rawValue)" })
      .joined(separator: "|")
    if scope == self.scope, let loadedAt, Date().timeIntervalSince(loadedAt) < 300 { return }
    if scope != self.scope { set([]) }
    self.scope = scope
    loadedAt = Date()
    loading?.cancel()
    let words = SearchWords(translator: Localization.translator, today: ISODates.today(), date: { $0 ?? "" })
    loading = Task { [weak self] in
      let groups = await PeGroupSearch.others(model, employees: true).filter(\.on)
      guard !Task.isCancelled else { return }
      let companies = groups.map(\.record)
      let employees = groups.flatMap { group in
        group.employees.map { employee -> JSONValue in
          guard case .object(var fields) = employee.raw else { return employee.raw }
          fields["companyId"] = .string(group.id)
          return .object(fields)
        }
      }
      let built = await Task.detached(priority: .userInitiated) {
        SearchSources.otherCompanyEmployees(employees, companies: companies, openId: openId, words: words)
      }.value
      guard let self, !Task.isCancelled, self.scope == scope else { return }
      self.set(built)
    }
  }

  private func set(_ list: [SearchEntry]) {
    if list.isEmpty && entries.isEmpty { return }
    entries = list
    version &+= 1
  }

  private func clear() {
    loading?.cancel()
    loading = nil
    scope = nil
    loadedAt = nil
    set([])
  }
}

// MARK: How results look

enum SearchLook {
  /// `SECTION_LABELS`.
  static func label(_ kind: SearchKind) -> String {
    switch kind {
    case .recent: t("Recent")
    case .action: t("Actions")
    case .page: t("Pages")
    case .client: t("Clients")
    case .vendor: t("Vendors")
    case .item: t("Products & services")
    case .employee: t("Employees")
    case .elsewhere: t("Employees in other companies")
    case .document: t("Documents")
    case .paper: t("Papers")
    case .file: t("Files")
    }
  }

  /// `KIND_ICONS`.
  static func icon(_ kind: SearchKind) -> Icon {
    switch kind {
    case .recent: .clock
    case .action: .zap
    case .page: .arrowRight
    case .client: .users
    case .vendor: .truck
    case .item: .package
    case .employee: .idCard
    case .elsewhere: .building2
    case .document: .fileText
    case .paper: .folderCheck
    case .file: .paperclip
    }
  }

  /// Results by kind, the kinds in the order of their best result.
  static func sections(_ found: [SearchEntry]) -> [SearchSection] {
    var order: [SearchKind] = []
    var byKind: [SearchKind: [SearchEntry]] = [:]
    for entry in found {
      if byKind[entry.kind] == nil { order.append(entry.kind) }
      byKind[entry.kind, default: []].append(entry)
    }
    return order.map { SearchSection(id: $0.rawValue, label: label($0), entries: byKind[$0] ?? []) }
  }
}

/// The web's search normalisation (`normalizeSearch`), for the launcher's
/// own filtering: MahamKit's port.
enum SearchText {
  static func normalize(_ text: String) -> String { SearchNormalize.normalize(text) }
}
