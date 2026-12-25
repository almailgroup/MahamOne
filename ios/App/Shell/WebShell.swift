import Combine
import MahamKit
import SwiftUI
import UIKit

/// The app once you're in: five tabs along the bottom, as the iPhone's own
/// apps have them (Today, Sales, People, Tasks, More), each with its pages
/// over it and the iPhone's back button. Maham Tasks is a tab like the rest.
struct WebShell: View {
  @Environment(AppModel.self) private var model
  @State private var router = ShellRouter()
  @State private var suite = SuiteState()
  @State private var chrome = ShellChrome()
  /// The light behind the menu.
  @State private var glow = MenuGlow()

  var body: some View {
    ShellTabs()
    // Someone in Maham Tasks with no company of Maham One (a teammate invited
    // to Tasks only) starts in Tasks, as they would on tasks.mahamone.com,
    // not on "Create your company".
    // Decided once per sign-in: someone who then goes to Maham One (to make
    // a company) stays there after an unlock or a change of language.
    .task(id: model.business.loadedOnce) {
      guard model.business.loadedOnce, model.business.companies.isEmpty, suite.department == .one,
        let userId = model.session?.user.id
      else { return }
      let decided = "almail-start-in-tasks:\(userId)"
      guard !UserDefaults.standard.bool(forKey: decided) else { return }
      if model.tasks.me == nil && !model.tasks.loadedOnce { await model.tasks.refresh() }
      if model.tasks.me != nil && !model.tasks.notInTasks && model.business.companies.isEmpty {
        UserDefaults.standard.set(true, forKey: decided)
        suite.department = .tasks
      }
    }
    // What the first form needs, once the first screen has settled.
    .task {
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { await DcOptions.prepare() }
    }
    // The whole shell is rebuilt in the other language, as the web reloads;
    // the page on screen stays.
    .id(LanguageStore.shared.isArabic)
    .overlayHost()
    .background {
      // The screen and its safe area, read with the keyboard down (on
      // appearing and on turning), for what floats over the pages.
      // The reader keeps the safe area (one that ignores it reads zero
      // insets); the screen is its size plus the insets.
      GeometryReader { proxy in
        Color.clear
          .onAppear { measure(proxy) }
          .onChange(of: proxy.size) { _, _ in measure(proxy) }
          .onChange(of: proxy.safeAreaInsets) { _, _ in measure(proxy) }
      }
      .ignoresSafeArea(.keyboard)
    }
    .environment(router)
    .environment(suite)
    .environment(chrome)
    .environment(glow)
    // Date fields in the company's format and order (`company.dateFormat`, `fmt.locale`).
    .environment(\.dateFieldFormat, DateFieldFormat(format: model.one.format.dateFormat, locale: model.one.format.locale))
    // The shell asked to open a page over changes not saved yet (`useUnsavedGuard`).
    .modifier(ShellLeaveGuard(router: router))
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
      chrome.keyboardVisible = true
    }
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
      chrome.keyboardVisible = false
    }
    .onChange(of: model.business.company?.id, initial: true) { old, new in
      if old != nil, old != new {
        // One company's opened files don't stay for the next, nor its pages in the other tabs.
        AppFiles.clear()
        router.leaveOtherTabs()
      }
      syncRole()
      model.openCompanyData()
    }
    .onChange(of: model.business.loadedOnce) { _, _ in syncRole() }
    // A demotion while the app is open, however it is learned.
    .onChange(of: model.business.company?.role) { _, _ in syncRole() }
    .onChange(of: model.one.copyRole) { _, _ in syncRole() }
    .onChange(of: OwnerLimits.opensPeople(model)) { was, now in
      // The owner closed People to them: payslips, papers and cost sheets opened before go too.
      if was && !now && model.business.company != nil { AppFiles.clear() }
    }
    // The company's switches that show or hide the menu's entries (VAT
    // returns, Approvals, Files, Vehicles, Manpower costing), as the web's
    // sidebar; read in a view of their own, so a change to the records
    // doesn't draw the whole shell again.
    .background { NavFlagsWatcher(model: model, suite: suite) }
    // The app of the page on screen, remembered for the suite's own pages.
    .background { RememberedAppWatcher(router: router, suite: suite) }
    // The team's changes, for the bell and Updates.
    .background { ChangeFeedWatcher(model: model) }
    // The Tasks tab and the department are one thing: a link to Maham Tasks opens its tab.
    .onChange(of: suite.department, initial: true) { _, department in
      if department == .tasks { router.show(.tasks) } else if router.tab == .tasks { router.show(.today) }
    }
    .onChange(of: router.tab) { _, tab in
      let department: Department = tab == .tasks ? .tasks : .one
      if suite.department != department { suite.department = department }
    }
    .onChange(of: model.pendingLink, initial: true) { _, link in follow(link) }
    // Siri or Control Center asked for the assistant.
    .background { AssistantLinkWatcher(model: model) }
    // Recurring invoices (Books) are made as Maham One opens, once synced.
    .modifier(PmRecurringOnOpen(router: router, suite: suite))
  }

  private func measure(_ proxy: GeometryProxy) {
    let insets = proxy.safeAreaInsets
    chrome.safeArea = insets
    chrome.screenSize = CGSize(
      width: proxy.size.width + insets.leading + insets.trailing,
      height: proxy.size.height + insets.top + insets.bottom)
  }

  /// The person's role in the company on screen: until the companies are
  /// loaded it isn't known, and nothing of People shows. Of the companies
  /// list's role and the one the company's copy was last given, the one that
  /// sees less wins: whichever learns of a demotion first hides People, as the
  /// web's gate and its copy change together (`role-gates.tsx`, `sync.ts`).
  private func syncRole() {
    guard let company = model.business.company else {
      suite.role = nil
      suite.roleKnown = false
      return
    }
    // The copy itself drops what a narrower role may not see, at once.
    model.one.narrow(to: company.role, companyId: company.id)
    let copy = model.one.companyId == company.id ? model.one.copyRole : nil
    let narrower = copy.flatMap { (copied: MemberRole) -> MemberRole? in Roles.canSeePeople(copied) ? nil : copied }
    let role = narrower ?? company.role
    if suite.roleKnown, Roles.canSeePeople(suite.role), !Roles.canSeePeople(role) {
      // Payslips, papers and cost sheets opened before don't stay on the iPhone.
      AppFiles.clear()
    }
    suite.role = role
    suite.roleKnown = true
  }

  /// A widget, a reminder, Spotlight or Siri asked for something.
  private func follow(_ link: DeepLink?) {
    guard let link else { return }
    switch link {
    case .today, .newTask, .task, .project, .inbox:
      // Maham Tasks follows these itself once it is on screen (a form here with changes asks first).
      router.guarded { [suite] in suite.department = .tasks }
    case .invoice(let id):
      model.pendingLink = nil
      suite.department = .one
      router.open(.salesDocument(.invoice, id: id))
    case .client(let id):
      model.pendingLink = nil
      suite.department = .one
      router.open(.contact(.customer, id: id))
    case .report, .ask:
      // The assistant is over every tab: `AssistantLinkWatcher` opens it, where the person is.
      break
    }
  }
}

/// Follows a link to the assistant (`mahamone://report`, or Siri and Control Center asking for the microphone) once the app is in
/// front and the company's copy is open, as at a launch from Siri; read in a view of its own, so
/// the wait doesn't draw the whole shell again.
private struct AssistantLinkWatcher: View {
  let model: AppModel
  @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    Color.clear
      .accessibilityHidden(true)
      .onChange(of: wait, initial: true) { _, wait in follow(wait) }
  }

  private var wait: AssistantLinkWait {
    guard let link = model.pendingLink, link == .report || link == .ask else { return .nothing }
    if AssistantDay.hasCompany(model) {
      // The microphone opens only with the app in front and unlocked: back after five minutes away
      // the lock closes first, and the shell that comes after Face ID follows the link.
      let open = scenePhase == .active && model.phase == .ready && !model.locksOnReturn
      return open ? .ready(link) : .waiting
    }
    // The account's companies are known and none is open: the assistant has nothing to work on.
    // Offline they can't be asked for: a person found before to be in Maham Tasks only is one of them.
    if model.business.company == nil, model.business.loadedOnce || tasksOnly { return .noCompany }
    return .waiting
  }

  /// Found at an earlier launch to have no company of Maham One (`WebShell` starts them in Tasks).
  private var tasksOnly: Bool {
    guard let userId = model.session?.user.id else { return false }
    return UserDefaults.standard.bool(forKey: "almail-start-in-tasks:\(userId)")
  }

  private func follow(_ wait: AssistantLinkWait) {
    // Asked for a while ago (the lock was left closed, the company took long to open): nothing opens by
    // itself now, and the microphone least of all.
    let fresh = Date().timeIntervalSince(model.linkAsked) < 60
    switch wait {
    case .nothing, .waiting:
      break
    case .noCompany:
      // No company here (a teammate of Maham Tasks only): their day is today's tasks, as it was.
      if model.pendingLink == .report, fresh { model.open(.today) } else { model.pendingLink = nil }
    case .ready(let link):
      model.pendingLink = nil
      guard fresh else { return }
      if link == .report {
        model.ai.openReport()
      } else {
        model.ai.listen()
      }
    }
  }
}

/// Where a link to the assistant stands.
private enum AssistantLinkWait: Equatable {
  case nothing
  case waiting
  case noCompany
  case ready(DeepLink)
}

/// Keeps the suite's menu switches as the company open has them (`NavFlags`).
private struct NavFlagsWatcher: View {
  let model: AppModel
  let suite: SuiteState

  var body: some View {
    Color.clear
      .accessibilityHidden(true)
      .onChange(of: model.one.navFlags, initial: true) { _, flags in suite.flags = flags }
      // `appsFor(company)`: Sales, Books and Inventory once the company split Books (Settings → Team);
      // until the company's copy is open, the layout this iPhone last saw for it.
      .onChange(of: layoutSeen, initial: true) { _, seen in
        suite.showLayout(of: seen.companyId, split: seen.split)
      }
  }

  /// The company on screen, and whether its data split Books: nil until
  /// its own copy is open (another company's, still open, doesn't count).
  private var layoutSeen: LayoutSeen {
    let id = model.business.company?.id
    guard let id, model.one.companyId == id, let company = model.one.company else {
      return LayoutSeen(companyId: id, split: nil)
    }
    return LayoutSeen(companyId: id, split: company["appLayout"]?.string == "split")
  }
}

private struct LayoutSeen: Equatable {
  let companyId: String?
  let split: Bool?
}

/// Remembers the app of the page on screen (`useRememberApp`) whenever the
/// page, the company's layout or the person's access to its apps changes,
/// as the web's effect runs again on each; read in a view of its own, so a
/// change of access doesn't draw the whole shell again.
private struct RememberedAppWatcher: View {
  let router: ShellRouter
  let suite: SuiteState

  var body: some View {
    Color.clear
      .accessibilityHidden(true)
      .onChange(of: suite.appToRemember(path: router.currentPath), initial: true) { _, id in
        if let id { suite.rememberApp(id) }
      }
  }
}

/// `ItemOpener` (`src/app/layout.tsx`): the dialog of an item picked in
/// search, over the items' list it opened (items have no page of their
/// own), as the list opens it on a tap; nothing when the item isn't there.
private struct ShellItemOpener: ViewModifier {
  let id: String?
  @Binding var isPresented: Bool
  let router: ShellRouter
  @Environment(AppModel.self) private var model

  func body(content: Content) -> some View {
    content.modifier(
      InvItemDialog(
        sheet: sheet, isPresented: $isPresented,
        onOpen: { route in
          isPresented = false
          router.push(route)
        }))
  }

  /// Kept once the dialog closes (until another item is opened), so it doesn't empty as it fades.
  private var sheet: InvItemSheet? {
    guard let id else { return nil }
    let one = model.one
    let inventory = InvInventoryCache.inventory(one)
    guard let product = inventory.product(id) else { return nil }
    return InvItemSheets.make(product, inventory: inventory, one: one, format: one.format)
  }
}

/// Asks for the team's changes (`useChangeFeedStatus`) of the company open,
/// every two minutes while the app is in view (the web's timer asks only
/// while the page is visible), when the app comes back (the loop starts
/// again, asking first) and after each sync. The bell shows only once the
/// cloud says the changes are on.
private struct ChangeFeedWatcher: View {
  let model: AppModel
  @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    Color.clear
      .accessibilityHidden(true)
      .task(id: feedKey) {
        guard scenePhase == .active else { return }
        while !Task.isCancelled {
          await model.changes.refresh(model.one)
          try? await Task.sleep(for: ChangeFeedStore.recheck)
        }
      }
      .onChange(of: model.one.syncing) { _, now in
        if !now { Task { await model.changes.refresh(model.one) } }
      }
  }

  /// Whose changes are asked for (another company or person starts again),
  /// and whether the app is in view.
  private var feedKey: String {
    "\(model.changes.access(model.one)?.key ?? "") \(scenePhase == .active)"
  }
}

/// The five tabs, and what opens over them: search, Ask AI and an item's dialog.
private struct ShellTabs: View {
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite
  @Environment(ShellChrome.self) private var chrome
  @Environment(MenuGlow.self) private var glow
  @Environment(\.scenePhase) private var scenePhase
  /// When the app was last left, for the light to rise again after a while away.
  @State private var left: Date?
  /// An item picked in search, and whether its dialog is open (`ItemOpener`).
  @State private var openedItem: String?
  @State private var itemShown = false

  var body: some View {
    ZStack {
      TabView(selection: selection) {
        Tab(t("Today"), systemImage: "house", value: ShellTab.today) {
          ShellStack(tab: .today) { TodayPage() }
        }
        Tab(t("Sales"), systemImage: "doc.text", value: ShellTab.sales) {
          ShellStack(tab: .sales) { SalesHub() }
        }
        // Only for those Maham People is open to (their role, the owner's limits on them).
        if suite.opensPeople || router.tab == .people {
          Tab(Self.peopleName, systemImage: "person.2", value: ShellTab.people) {
            ShellStack(tab: .people) { PeopleHub() }
          }
        }
        Tab(t("Tasks"), systemImage: "checklist", value: ShellTab.tasks) {
          TasksDepartment().environment(\.hasMenuGlow, router.tab == .tasks)
        }
        Tab(t("More"), systemImage: "ellipsis", value: ShellTab.more) {
          ShellStack(tab: .more) { MoreHub() }
        }
      }
      .modifier(AssistantAccessory())

      if chrome.searchOpen {
        SearchScreen(
          onClose: { withAnimation(WebMotion.fade) { chrome.searchOpen = false } },
          onOpenItem: { id in
            openedItem = id
            itemShown = true
          })
          .transition(.opacity)
          .zIndex(5)
      }
    }
    .animation(WebMotion.fade, value: chrome.searchOpen)
    // The light rises behind the menu once the first screen is up, and after a while away.
    .task {
      try? await Task.sleep(for: .milliseconds(450))
      if !Task.isCancelled { glow.rise() }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .background { left = Date() }
      if phase == .active, let left {
        if Date().timeIntervalSince(left) > 120 { glow.rise() }
        self.left = nil
      }
    }
    .modifier(AIAssistantHost())
    .modifier(ShellItemOpener(id: openedItem, isPresented: $itemShown, router: router))
    .onChange(of: chrome.itemToOpen) { _, id in
      guard let id else { return }
      chrome.itemToOpen = nil
      openedItem = id
      itemShown = true
    }
    #if DEBUG
      // Preview mode (App/Preview): opens the overlay the launch asks for.
      .previewOverlay(search: { chrome.searchOpen = true })
      .previewTour(router, chrome)
    #endif
  }

  /// Short enough for a tab in Arabic too ("Employees" there).
  static var peopleName: String { LanguageStore.shared.isArabic ? t("Employees") : t("People") }

  private var selection: Binding<ShellTab> {
    Binding(
      get: { router.tab },
      set: { next in
        if next != router.tab { glow.tap(at: place(of: next)) }
        router.select(next)
      })
  }

  /// Where a tab's button is along the bottom, from the left.
  private func place(of tab: ShellTab) -> Double {
    var tabs: [ShellTab] = [.today, .sales, .tasks, .more]
    if suite.opensPeople || router.tab == .people { tabs.insert(.people, at: 2) }
    guard let index = tabs.firstIndex(of: tab) else { return 0.5 }
    let place = 0.08 + 0.84 * (Double(index) + 0.5) / Double(tabs.count)
    return LanguageStore.shared.isArabic ? 1 - place : place
  }
}

/// The assistant's bar, in the iPhone's own place for one over the tab bar.
/// Whether it shows is read here, not by the tabs: a page opened or left
/// doesn't draw all five of them again.
private struct AssistantAccessory: ViewModifier {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite
  @Environment(ShellChrome.self) private var chrome

  func body(content: Content) -> some View {
    if #available(iOS 26.1, *) {
      content.tabViewBottomAccessory(isEnabled: shown) { bar }
    } else {
      // iOS 26.0 can't put it away: always there, empty until a company is open.
      content.tabViewBottomAccessory { bar }
    }
  }

  /// With a company open, but not over a form.
  private var shown: Bool {
    AssistantDay.hasCompany(model) && (router.tab == .tasks || router.path.last?.isForm != true)
  }

  @ViewBuilder
  private var bar: some View {
    if AssistantDay.hasCompany(model) {
      AssistantBar(brain: AssistantBrain(model: model, router: router, suite: suite, chrome: chrome))
    }
  }
}

/// One tab: its first page, and the pages opened over it.
private struct ShellStack<Root: View>: View {
  let tab: ShellTab
  @ViewBuilder let root: () -> Root
  @Environment(ShellRouter.self) private var router

  var body: some View {
    NavigationStack(path: router.pages(tab)) {
      root()
        .environment(\.pagePath, Route.home.path)
        .environment(\.hasMenuGlow, router.tab == tab && router.pages(tab).wrappedValue.isEmpty)
        .background(BackSwipeLock(locked: UnsavedChanges.shared.any))
        .navigationDestination(for: Route.self) { route in
          RouteView(route: route)
            .modifier(LinkedPage(tab: tab, route: route))
            .id(router.generation)
        }
    }
    // A form's page has no tab bar under it, from its first moment. Asked for on the whole tab, by
    // the page on top, so it holds when the tabs are drawn anew (the People tab coming in).
    .toolbarVisibility(router.pages(tab).wrappedValue.last?.isForm == true ? .hidden : .automatic, for: .tabBar)
  }
}

/// Tells a page whether it is the one in front (`linkPath`), as tabs and pages change.
private struct LinkedPage: ViewModifier {
  let tab: ShellTab
  let route: Route
  @Environment(ShellRouter.self) private var router

  func body(content: Content) -> some View {
    let inFront = router.tab == tab && router.path.last == route
    content.environment(\.linkPath, inFront ? route.path : "")
      // A form has no menu under it.
      .environment(\.hasMenuGlow, inFront && !route.isForm)
  }
}

/// "Discard unsaved changes?" before the shell opens another page, or switches department or
/// company, over a form with changes (`ShellRouter.guarded`).
private struct ShellLeaveGuard: ViewModifier {
  let router: ShellRouter
  @State private var confirm: AwConfirm?

  func body(content: Content) -> some View {
    content
      .onChange(of: router.asking) { _, now in
        confirm = now == nil ? nil : AwUnsaved.confirm { [router] in router.discardAndContinue() }
      }
      .onChange(of: confirm == nil) { _, closed in
        if closed, router.asking != nil { router.keepEditing() }
      }
      .awConfirm($confirm)
  }
}
