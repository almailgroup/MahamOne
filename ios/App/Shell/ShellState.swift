import MahamKit
import Observation
import SwiftUI

/// Where the shell is, as the web's address bar: the page opened from the
/// tab bar, the drawer, the launcher or search (`root`), and the pages
/// pushed over it from links inside pages (`path`). Pages read it with
/// `@Environment(ShellRouter.self)`.
@MainActor
@Observable
final class ShellRouter {
  /// The page opened from the shell; Home at first.
  private(set) var root: Route = .home
  /// The pages pushed over `root`, each with Back to return.
  var path: [Route] = []

  /// The page on screen.
  var current: Route { path.last ?? root }

  /// Its web address, for the tab bar and the drawer.
  var currentPath: String { current.path }

  #if DEBUG
    init() {
      // Preview mode (App/Preview): opens on the page the launch asks for.
      if PreviewMode.isOn {
        root = Route(path: PreviewMode.options.route)
        // A list's query too (`/cheques?filter=week`), as a link's.
        ListChipRequest.shared.ask(PreviewMode.options.route)
      }
    }
  #endif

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

  /// The tab bar, the drawer, the launcher and search: the page replaces
  /// what was there, as the web's links do, cross-fading into place
  /// (`WebMotion.page`); pages pushed over the old one go with it.
  func go(_ route: Route) {
    guard route != current else { return }
    withAnimation(WebMotion.page) {
      root = route
      path = []
    }
  }

  func go(path address: String) {
    let switched = showCompany(of: address)
    ListChipRequest.shared.ask(address)
    let route = Route(path: address)
    // Only a page that opens afresh takes what its address hands it.
    if route != current || switched { LinkIntents.hand(address) }
    guard switched else {
      go(route)
      return
    }
    // In the other company the page opens afresh, even the one on screen:
    // nothing of the company left (a form's draft) stays.
    rootGeneration += 1
    withAnimation(WebMotion.page) {
      root = route
      path = []
    }
  }

  /// Something asked for from the shell itself (the tab bar, the menu, search, the logo, the bell,
  /// the app switcher, a company link, a notification) while a form holds changes not saved yet:
  /// "Discard unsaved changes?" first, as the web's `useUnsavedGuard` blocks any navigation.
  /// Set while the question is up; what was asked for waits in `pending`.
  private(set) var asking: UUID?
  @ObservationIgnored private var pending: (() -> Void)?
  /// Bumped when "Discard changes" reopens the page already at the root, so it is drawn afresh
  /// (its form's changes really go).
  private(set) var rootGeneration = 0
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

  /// The shell's way to another page: asks first over changes not saved yet.
  func open(_ route: Route) {
    guard route != current else { return }
    guarded { [weak self] in self?.goFresh(route, path: nil) }
  }

  /// The same, for a web address (a list's `?status=` opens it on that chip).
  func open(path: String, then next: (() -> Void)? = nil) {
    let route = Route(path: path)
    if route == current, path == currentPath {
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

  /// A page opened after "Discard changes" that is already the root is drawn again from the
  /// start, so the changes thrown away don't stay on screen.
  private func goFresh(_ route: Route, path: String?) {
    if discarding, route == root { rootGeneration += 1 }
    if let path { go(path: path) } else { go(route) }
  }

  func back() {
    if !path.isEmpty { path.removeLast() }
  }

  /// Leaving a form (Cancel, its breadcrumb, after saving): back to the page it was opened
  /// from, or — opened from the + menu, so nothing is under it — to `list`, as the web's
  /// `navigate(list)`.
  func back(or list: Route) {
    if path.isEmpty { go(list) } else { path.removeLast() }
  }

  /// A form saved: its record's page takes its place (pushed over the page it was opened from;
  /// opened from the + menu, in its place, so the saved form doesn't stay underneath).
  func leaveForm(for page: Route) {
    if path.isEmpty {
      go(page)
    } else {
      path.removeLast()
      if current != page { push(page) }
    }
  }

  /// After a record is deleted (`navigate(base)`): its list, never the
  /// page it was on, nor a "not found" one when it was opened on its own.
  func leave(to list: Route) {
    if path.isEmpty {
      go(list)
    } else {
      back()
      if current != list { push(list) }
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
  /// is native (an area answers its route; each form checks it may save).
  static func hasNativeForm(_ action: CreateAction) -> Bool {
    AreaPages.page(for: Route(path: action.to)) != nil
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
