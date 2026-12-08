import Combine
import MahamKit
import SwiftUI
import UIKit

/// The app once you're in: Maham One as the web shows it on a phone
/// (`src/app/layout.tsx`), or Maham Tasks, the second department, chosen
/// from the app switcher.
struct WebShell: View {
  @Environment(AppModel.self) private var model
  @State private var router = ShellRouter()
  @State private var suite = SuiteState()
  @State private var chrome = ShellChrome()

  var body: some View {
    ZStack {
      switch suite.department {
      case .one:
        OneShell()
          .transition(.opacity)
      case .tasks:
        TasksDepartment()
          .transition(.opacity)
      }
    }
    .animation(WebMotion.department, value: suite.department)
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
    // The whole shell is rebuilt in the other language, as the web reloads;
    // the page on screen stays.
    .id(LanguageStore.shared.isArabic)
    .overlayHost()
    .background {
      // The screen and its safe area, read with the keyboard down (on
      // appearing and on turning), for the bars that float over the pages.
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
      // One company's opened files don't stay for the next.
      if old != nil, old != new { AppFiles.clear() }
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
    .onChange(of: model.pendingLink, initial: true) { _, link in follow(link) }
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
    }
  }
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

/// The Maham One department: the pages under the top bar, the floating tab
/// bar (whose + opens the create menu in place), and over them the drawer
/// and search.
private struct OneShell: View {
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite
  @Environment(ShellChrome.self) private var chrome
  @Environment(\.palette) private var palette
  @State private var drawerOpen = false
  @State private var createOpen = false
  @State private var searchOpen = false
  /// An item picked in search, and whether its dialog is open (`ItemOpener`).
  @State private var openedItem: String?
  @State private var itemShown = false

  var body: some View {
    @Bindable var router = router
    let app = suite.currentApp(path: router.currentPath)
    let groups = suite.createGroups(current: app.id)
    ZStack {
      NavigationStack(path: $router.path) {
        // The page opened from the shell cross-fades into place; pages
        // opened from links slide in over it.
        ZStack {
          RouteView(route: router.root)
            .id(ShellRootKey(route: router.root, generation: router.rootGeneration))
            .pageSwap()
        }
        .background(BackSwipeLock(locked: UnsavedChanges.shared.any))
        .navigationDestination(for: Route.self) { route in
          RouteView(route: route)
        }
      }
      // The bars float over the pages, as on the web (a sticky header and a
      // fixed tab bar): the pages scroll under them, and leave room for them
      // with their own margins (WebPage, ShellMetrics). A safe-area inset
      // around the NavigationStack doesn't reach its pages.
      .overlay(alignment: .top) {
        TopBar(onMenu: { open(drawer: true) }, onSearch: { searchOpen = true })
      }
      .background(palette.page.ignoresSafeArea())

      // The create menu dims the page (and the top bar) but not the tab
      // bar it grows from.
      if createOpen && !groups.isEmpty {
        backdrop(z: 1) {
          Haptics.play(.close)
          withAnimation(WebMotion.collapse) { createOpen = false }
        }
      }

      // Ask AI, above the tab bar on the end side, or above an editor's action bar (10rem up, as
      // the web lifts it); out of the way while typing.
      if !chrome.keyboardVisible {
        VStack(spacing: 0) {
          Spacer(minLength: 0)
          HStack(spacing: 0) {
            Spacer(minLength: 0)
            AskAIButton()
          }
          .padding(.trailing, 16)
          .padding(.bottom, chrome.showsTabBar ? ShellMetrics.bottomRoom + 12 : 160)
        }
        .zIndex(1.5)
      }

      if chrome.showsTabBar {
        VStack(spacing: 0) {
          Spacer(minLength: 0)
          TabBar(
            app: app, groups: groups, createOpen: $createOpen,
            onChoose: { action in router.open(path: action.to) },
            onSearch: { searchOpen = true }, onMore: { open(drawer: true) })
        }
        .zIndex(2)
      }

      if drawerOpen {
        backdrop(z: 3) { close(drawer: true) }
        HStack(spacing: 0) {
          Drawer(onClose: { close(drawer: true) })
          Spacer(minLength: 0)
        }
        .ignoresSafeArea(edges: .vertical)
        .transition(.move(edge: .leading))
        .zIndex(4)
      }

      if searchOpen {
        SearchScreen(
          onClose: { withAnimation(WebMotion.fade) { searchOpen = false } },
          onOpenItem: { id in
            openedItem = id
            itemShown = true
          })
          .transition(.opacity)
          .zIndex(5)
      }
    }
    .animation(WebMotion.fade, value: searchOpen)
    .modifier(AIAssistantHost())
    .modifier(ShellItemOpener(id: openedItem, isPresented: $itemShown, router: router))
    // Leaving the page, or the keyboard coming up, folds the menu away.
    .onChange(of: router.currentPath) { _, _ in createOpen = false }
    .onChange(of: chrome.showsTabBar) { _, shows in
      if !shows { createOpen = false }
    }
    // Nothing left to create (made view only): search is in the +'s place, and the menu goes.
    .onChange(of: groups.isEmpty) { _, empty in
      if empty { createOpen = false }
    }
    #if DEBUG
      // Preview mode (App/Preview): opens the overlay the launch asks for.
      .previewOverlay(drawer: { open(drawer: true) }, create: { open(create: true) }, search: { searchOpen = true })
    #endif
  }

  /// `overlay` at 40%, fading in, at `z`; a tap closes what is over it.
  private func backdrop(z: Double, _ onTap: @escaping () -> Void) -> some View {
    palette.overlay.opacity(0.4)
      .ignoresSafeArea()
      .onTapGesture(perform: onTap)
      .transition(.opacity)
      .zIndex(z)
      .accessibilityLabel(Text(t("Close")))
      .accessibilityAddTraits(.isButton)
  }

  private func open(drawer: Bool = false, create: Bool = false) {
    if drawer { withAnimation(WebMotion.drawer) { drawerOpen = true } }
    if create { withAnimation(WebMotion.expand) { createOpen = true } }
  }

  private func close(drawer: Bool = false) {
    if drawer { withAnimation(WebMotion.drawer) { drawerOpen = false } }
  }
}

/// The root page's identity: its route, and a count bumped when "Discard changes" reopens it.
struct ShellRootKey: Hashable {
  let route: Route
  let generation: Int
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
