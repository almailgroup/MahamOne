import MahamKit
import Observation
import SwiftUI

/// The app's five places, along the bottom of the screen.
enum ShellTab: String, CaseIterable, Hashable, Sendable {
  case today, sales, people, tasks, more
}

/// The pages opened in one tab, over its first one: an object of its own, so
/// a page opened or left draws only its own tab again.
@MainActor
@Observable
final class ShellPages {
  var routes: [Route] = [] {
    didSet { GlowPause.hold() }
  }
}

/// Where the shell is: the tab on screen, and in each tab the pages opened
/// over its first one, each with the iPhone's own back button. A tab keeps
/// its pages while another is on screen. Pages read it with
/// `@Environment(ShellRouter.self)`.
@MainActor
@Observable
final class ShellRouter {
  /// The tab on screen.
  private(set) var tab: ShellTab = .today {
    didSet {
      guard tab != oldValue else { return }
      tabChanged = Date()
      GlowPause.hold()
    }
  }
  @ObservationIgnored private var tabChanged = Date.distantPast
  /// The pages opened in each tab, over its first page: every tab has its own.
  private let stacks: [ShellTab: ShellPages] = [
    .today: ShellPages(), .sales: ShellPages(), .people: ShellPages(), .tasks: ShellPages(), .more: ShellPages(),
  ]

  /// The pages over the first one, in the tab on screen.
  var path: [Route] {
    get { stacks[tab]?.routes ?? [] }
    set { stacks[tab]?.routes = newValue }
  }

  /// The page on screen; a tab's first page counts as Home.
  var current: Route { path.last ?? .home }

  /// Its web address.
  var currentPath: String { current.path }

  /// Whether the person sees Maham People: its pages open in the People tab, else (a lock card,
  /// say) in More.
  @ObservationIgnored var showsPeople: @MainActor () -> Bool = { OwnerLimits.opensPeople(AppModel.shared) }

  #if DEBUG
    private static var askedPreview = false

    init() {
      // Preview mode (App/Preview): opens on the page the launch asks for.
      if PreviewMode.isOn, PreviewMode.options.department == .one {
        let address = PreviewMode.options.route
        if address.hasPrefix("/tab/"), let tab = ShellTab(rawValue: String(address.dropFirst(5))) {
          self.tab = tab
        } else {
          place(Route(path: address))
          // A list's query too (`/cheques?filter=week`), as a link's. Once: SwiftUI makes this object
          // anew each time it draws the root view (keeping the first), and a request made while it
          // draws has it draw again, without end.
          if !Self.askedPreview {
            Self.askedPreview = true
            ListChipRequest.shared.ask(address)
          }
        }
      }
    }
  #endif

  /// The pages of one tab, for its `NavigationStack`.
  func pages(_ tab: ShellTab) -> Binding<[Route]> {
    Binding(
      get: { self.stacks[tab]?.routes ?? [] },
      set: { routes in
        // The back button and the swipe back; a page left by a button of its own has been felt.
        if routes.count < self.stacks[tab]?.routes.count ?? 0 { Haptics.play(.back) }
        self.stacks[tab]?.routes = routes
      })
  }

  /// How often the Tasks tab was tapped while on screen: its pages are its own (`TasksRouter`).
  private(set) var tasksHome = 0

  /// A tap on the tab bar; on the tab already on screen, back to its first page.
  func select(_ next: ShellTab) {
    guard next != tab else {
      // Not the same tap told twice, or the tab bar catching up with a page opened elsewhere.
      guard Date().timeIntervalSince(tabChanged) > 0.35 else { return }
      if tab == .tasks {
        tasksHome += 1
      } else if !path.isEmpty {
        guarded { [weak self] in
          Haptics.play(.selection)
          self?.path = []
        }
      }
      return
    }
    Haptics.play(.selection)
    tab = next
  }

  /// The tab changes without a tap (a link to Maham Tasks).
  func show(_ next: ShellTab) {
    if next != tab { tab = next }
  }

  /// Another company opened: the pages of the one left go, in the tabs not on screen too.
  func leaveOtherTabs() {
    closePages(but: tab)
  }

  /// Every tab back to its first page, but the one kept.
  private func closePages(but kept: ShellTab? = nil) {
    for (tab, pages) in stacks where tab != kept && !pages.routes.isEmpty { pages.routes = [] }
  }

  /// Back to Today, with nothing open anywhere.
  func reset() {
    closePages()
    tab = .today
  }

  /// Whether `route` is the page on screen (Home is Today with nothing over it).
  private func isShown(_ route: Route) -> Bool {
    route == .home ? tab == .today && path.isEmpty : path.last == route
  }

  /// A link inside a page: pushed (sliding in, as iOS does), with Back to return.
  func push(_ route: Route) {
    if route == .home {
      go(.home)
    } else {
      path.append(route)
    }
  }

  /// A web address followed from a page ("/invoices/abc"); a list's
  /// `?status=` opens it on that chip, a new record's `?client=` fills it in (`LinkIntents`).
  func push(path: String) {
    // Another company's page replaces those of the company left, once any
    // changes on screen are kept or let go (a company switch drops them).
    if otherCompany(of: path) != nil {
      guarded { [weak self] in self?.go(path: path) }
      return
    }
    ListChipRequest.shared.ask(path)
    LinkIntents.hand(path)
    push(Route(path: path))
  }

  /// `?company=` (`CompanyOfLink`: a pay run's approval email, an email of Updates): that company
  /// opens first when this iPhone has it, as the web's `openInCompany`; else the page opens in the
  /// company on screen. Whether another company opened.
  @discardableResult
  private func showCompany(of path: String) -> Bool {
    guard let company = otherCompany(of: path) else { return false }
    let model = AppModel.shared
    model.business.select(company)
    model.confirm(t("{company} is open now.", ["company": ShellCompany.displayName(of: company, profile: nil)]))
    return true
  }

  /// The company a link's `?company=` names, when it is another one this iPhone has.
  private func otherCompany(of path: String) -> Company? {
    let model = AppModel.shared
    guard let wanted = Route.queryItems(Route.pageAddress(path))["company"], wanted != model.business.company?.id
    else { return nil }
    return model.business.companies.first(where: { $0.id == wanted })
  }

  /// A page opened from outside the pages (a notification, a widget, a link
  /// of another tab): its own tab comes up with the page in it, over the
  /// list it belongs to, so Back leads there.
  func go(_ route: Route) {
    guard !isShown(route) else { return }
    place(route)
  }

  private func place(_ route: Route) {
    guard route != .home else {
      tab = .today
      path = []
      return
    }
    let place = ShellPlaces.place(of: route, people: showsPeople())
    // The same form, left empty in that tab, starts again with what it is given now.
    if route.isForm, stacks[place.tab]?.routes.last == route, !UnsavedChanges.shared.any { generation += 1 }
    tab = place.tab
    path = place.parents + [route]
  }

  func go(path address: String) {
    let switched = showCompany(of: address)
    ListChipRequest.shared.ask(address)
    let route = Route(path: address)
    // Only a page that opens afresh takes what its address hands it.
    if switched || !isShown(route) { LinkIntents.hand(address) }
    guard switched else {
      go(route)
      return
    }
    // In the other company the page opens afresh, even the one on screen:
    // nothing of the company left (a form's draft) stays.
    generation += 1
    closePages()
    place(route)
  }

  /// Something asked for from outside the page (a notification, search, a company link, another
  /// company) while a form holds changes not saved yet: "Discard unsaved changes?" first, as the
  /// web's `useUnsavedGuard` blocks any navigation. Set while the question is up; what was asked
  /// for waits in `pending`.
  private(set) var asking: UUID?
  @ObservationIgnored private var pending: (() -> Void)?
  /// Bumped when "Discard changes" reopens the page already on screen, so it is drawn afresh
  /// (its form's changes really go).
  private(set) var generation = 0
  @ObservationIgnored private var discarding = false

  /// Runs `action` now, or once the person agrees to lose changes not saved yet.
  func guarded(_ action: @escaping () -> Void) {
    if UnsavedChanges.shared.any {
      pending = action
      asking = UUID()
    } else {
      action()
    }
  }

  /// A form's own Cancel: asks only over that form's changes, never those of another one left open
  /// under it or in another tab, which going back doesn't lose.
  func guarded(if dirty: Bool, _ action: @escaping () -> Void) {
    if dirty { guarded(action) } else { action() }
  }

  /// Search, a menu's "+": the page over the one on screen, so Back leads back to it; asks first
  /// over changes not saved yet.
  func openHere(path: String, then next: (() -> Void)? = nil) {
    if path == currentPath, isShown(Route(path: path)) {
      next?()
      return
    }
    guarded { [weak self] in
      guard let self else { return }
      if tab == .tasks { go(path: path) } else { push(path: path) }
      next?()
    }
  }

  /// The shell's way to another page: asks first over changes not saved yet.
  func open(_ route: Route) {
    guard !isShown(route) else { return }
    guarded { [weak self] in self?.goFresh(route, path: nil) }
  }

  /// The same, for a web address (a list's `?status=` opens it on that chip).
  func open(path: String, then next: (() -> Void)? = nil) {
    let route = Route(path: path)
    if isShown(route), path == currentPath {
      next?()
      return
    }
    guarded { [weak self] in
      self?.goFresh(route, path: path)
      next?()
    }
  }

  /// "Discard changes": the forms' changes go and what was asked for happens.
  func discardAndContinue() {
    let action = pending
    pending = nil
    asking = nil
    UnsavedChanges.shared.discardAll()
    discarding = true
    action?()
    discarding = false
  }

  /// "Keep editing": nothing happens.
  func keepEditing() {
    pending = nil
    asking = nil
  }

  /// A page opened after "Discard changes" that is already on screen is drawn again from the
  /// start, so the changes thrown away don't stay on it.
  private func goFresh(_ route: Route, path: String?) {
    if discarding, isShown(route) { generation += 1 }
    if let path { go(path: path) } else { go(route) }
  }

  func back() {
    if !path.isEmpty { path.removeLast() }
  }

  /// Another page in the place of the one on screen, without sliding: a tab of the same subject
  /// (Payroll's), or a form's saved page.
  func replaceTop(with route: Route) {
    guard !path.isEmpty else {
      go(route)
      return
    }
    var still = Transaction()
    still.disablesAnimations = true
    withTransaction(still) { path[path.count - 1] = route }
  }

  /// Leaving a form (Cancel, after saving): back to the page it was opened
  /// from, or, with nothing under it, to `list`, as the web's `navigate(list)`.
  func back(or list: Route) {
    if path.isEmpty { go(list) } else { path.removeLast() }
  }

  /// A form saved: its record's page takes its place, over the page the form was opened from.
  func leaveForm(for page: Route) {
    if path.isEmpty {
      go(page)
    } else {
      var next = path
      next.removeLast()
      if next.last != page { next.append(page) }
      path = next
    }
  }

  /// After a record is deleted (`navigate(base)`): its list, never the
  /// page it was on, nor a "not found" one when it was opened on its own.
  func leave(to list: Route) {
    if path.isEmpty {
      go(list)
    } else if let index = path.lastIndex(of: list), index < path.count - 1 {
      path = Array(path.prefix(index + 1))
    } else {
      var next = path
      next.removeLast()
      if next.last != list { next.append(list) }
      path = next
    }
  }
}

/// The native app's two departments: Maham One (the web's shell) and Maham Tasks.
enum Department: String, Sendable {
  case one, tasks
}

/// The suite around the pages: which department and which app are open,
/// what the person may do in each app, and the company's settings that
/// show or hide parts of the navigation (`src/suite/current-app.ts`).
@MainActor
@Observable
final class SuiteState {
  // Old storage names stay, as on the web (src/lib/brand.ts).
  private static let lastAppKey = "almailbooks.suite.app"
  private static let departmentKey = "maham.department"

  private var storedDepartment: Department
  private(set) var lastApp: SuiteAppID? = nil

  /// The person's role in the company on screen; nil until it is known.
  var role: MemberRole? = nil
  var roleKnown = false
  var layout: SuiteLayout = .classic
  var flags = NavFlags()
  /// A Maham Tasks address to open there ("/tasks?filter=overdue"), from a link.
  var tasksLink: String?
  /// A task to make there, its form filled in (the assistant).
  var newTask: AssistantDraft?

  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    storedDepartment = defaults.string(forKey: Self.departmentKey).flatMap(Department.init(rawValue:)) ?? .one
    lastApp = defaults.string(forKey: Self.lastAppKey).flatMap(SuiteAppID.init(rawValue:))
    #if DEBUG
      // Preview mode (App/Preview): the department the launch asks for, and
      // no app remembered from an earlier launch.
      if PreviewMode.isOn {
        storedDepartment = PreviewMode.options.department
        lastApp = nil
      }
    #endif
  }

  /// The department on screen, remembered.
  var department: Department {
    get { storedDepartment }
    set {
      storedDepartment = newValue
      defaults.set(newValue.rawValue, forKey: Self.departmentKey)
    }
  }

  /// The apps of the company's layout.
  var apps: [SuiteApp] { SuiteManifests.apps(layout) }

  /// An app of the layout; one it doesn't have is Books (which holds its pages).
  func app(_ id: SuiteAppID) -> SuiteApp {
    apps.first { $0.id == id } ?? apps.first { $0.id == .books } ?? SuiteManifests.books
  }

  /// The owner's limits on the person in the company on screen
  /// (`link.permissions`), as its copy on this iPhone keeps them
  /// (`OwnerLimits.limits`): with Maham People shut until the copy has been
  /// told them. Read when asked, so the shell follows the copy.
  @ObservationIgnored var readLimits: @MainActor () -> Roles.Permissions = {
    OwnerLimits.limits(AppModel.shared)
  }

  /// Whether the copy has been told the owner's limits on the person
  /// (`OwnerLimits.known`); the owner has none to wait for.
  @ObservationIgnored var limitsKnown: @MainActor () -> Bool = {
    OwnerLimits.known(AppModel.shared)
  }

  /// What the person may do in an app (`appAccess`, `OwnerLimits`): their
  /// role's access lowered by the owner's limits on them, in every app the
  /// owner can limit (Sales and Inventory follow Books'; CRM is never more
  /// open than Books). Until the role is known nothing of People shows and
  /// the rest is only looked at; nor does People show until the owner's
  /// limits on the person are known (`readLimits`). Books (and Sales and
  /// Inventory, its pages) is never hidden.
  func access(_ id: SuiteAppID) -> SuiteAccess {
    guard apps.contains(where: { $0.id == id }) else { return .hidden }
    if !roleKnown { return id == .people ? .hidden : .view }
    return OwnerLimits.access(id, role: role, limits: readLimits())
  }

  /// Whether the person is shown payroll and people data
  /// (`access.people !== 'none'`): Maham People, employees' papers and
  /// confidential ones. Their role sees them, the owner's limits on them are
  /// known, and the owner didn't turn People off for them.
  var opensPeople: Bool { roleKnown && access(.people).canOpen }

  /// What an app's pages say before them (`Limited` of `AppGate`): the
  /// view-only banner or the app shut; nothing until the role is known, and
  /// nothing of People while it is shut only until the limits are known.
  func notice(_ id: SuiteAppID) -> Roles.AppNotice? {
    guard roleKnown, apps.contains(where: { $0.id == id }) else { return nil }
    if id == .people, Roles.canSeePeople(role), !limitsKnown() { return nil }
    return OwnerLimits.notice(id, role: role, limits: readLimits())
  }

  /// The apps the person may open, in the layout's order.
  var visibleApps: [SuiteApp] { apps.filter { access($0.id).canOpen } }

  /// Viewers make nothing: the create menu says so and offers search.
  var readOnly: Bool { role == .viewer }

  /// The app a page belongs to; nil for the suite's own pages (Home, Settings).
  func appFor(path: String, last: SuiteAppID?) -> SuiteAppID? {
    let segment = PathMatch.firstSegment(path)
    if let last, apps.first(where: { $0.id == last })?.shares.contains(segment) == true { return last }
    return apps.first { $0.owns.contains(segment) }?.id
  }

  /// The app the shell shows for a page: the one the page belongs to, or
  /// the last one on the suite's own pages; never one the person may not open.
  func currentApp(path: String) -> SuiteApp {
    let candidates = [appFor(path: path, last: lastApp), lastApp, appFor(path: path, last: nil)]
    let id = candidates.compactMap { $0 }.first { access($0).canOpen }
    return app(id ?? .books)
  }

  /// The app to remember for the page being visited, for the suite's own
  /// pages (`useRememberApp`): the one it belongs to, or its owner when the
  /// app that shares it can't be opened; nil on the suite's own pages. It
  /// follows the page, the layout and the person's access, as the web's
  /// effect is run again whenever any of them changes (`WebShell`).
  func appToRemember(path: String) -> SuiteAppID? {
    let candidates = [appFor(path: path, last: lastApp), appFor(path: path, last: nil)]
    return candidates.compactMap { $0 }.first { access($0).canOpen }
  }

  func rememberApp(_ id: SuiteAppID) {
    guard id != lastApp else { return }
    lastApp = id
    defaults.set(id.rawValue, forKey: Self.lastAppKey)
  }

  /// Where each company's layout is remembered on this iPhone, by its id.
  private static let layoutKey = "maham.suite.layout:"

  /// The layout of the company on screen (`appsFor(company)`): its data's
  /// (`split`, nil until its copy is open), remembered on this iPhone for
  /// the next time it opens; until its data is in, the one this iPhone last
  /// saw for it, so a split company never shows the classic menu while its
  /// copy opens. The web reads the company kept in the browser, which is
  /// there from the start.
  func showLayout(of companyId: String?, split: Bool?) {
    var next = SuiteLayout.classic
    if let companyId {
      let key = Self.layoutKey + companyId
      if let split {
        next = split ? .split : .classic
        if split {
          defaults.set("split", forKey: key)
        } else {
          defaults.removeObject(forKey: key)
        }
      } else if defaults.string(forKey: key) == "split" {
        next = .split
      }
    }
    if layout != next { layout = next }
  }

  /// The app opens nothing of the web: an action is offered once its form
  /// is native (each form checks it may save). Told from its address alone:
  /// a form made only to see that it is there would take what waits for the
  /// next one (`NewIntent`, `IwIntent`).
  static func hasNativeForm(_ action: CreateAction) -> Bool {
    let route = Route(path: action.to)
    // A new costing is a form too, though not one with the screen to itself (`isForm`).
    return route.isForm || route == .newCosting
  }

  /// What the create menu offers (`createGroups`): the current app's groups
  /// first, then those of the other apps the person works in, each action
  /// once and each group (by its name) once.
  func createGroups(current: SuiteAppID) -> [CreateGroup] {
    if readOnly { return [] }
    let first = app(current)
    let order = [first] + apps.filter { $0.id != first.id }
    var seen = Set<String>()
    var groups: [CreateGroup] = []
    for app in order where access(app.id).canEdit {
      for group in app.create {
        let actions = group.actions.filter {
          !seen.contains($0.id) && (flags.costingOn || !$0.costingOnly) && Self.hasNativeForm($0)
        }
        actions.forEach { seen.insert($0.id) }
        if actions.isEmpty { continue }
        if let index = groups.firstIndex(where: { $0.label == group.label }) {
          groups[index].actions += actions
        } else {
          groups.append(CreateGroup(label: group.label, actions: actions))
        }
      }
    }
    return groups
  }
}
