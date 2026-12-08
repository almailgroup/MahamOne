import MahamKit
import SwiftUI

// Maham Tasks as tasks.mahamone.com shows it on a phone
// (maham-tasks/src/components/layout/app-shell.tsx, bottom-nav.tsx,
// sidebar-nav.tsx): the top bar, the floating tab bar (Today, Tasks, Home,
// My List, More) and the menu, around pages drawn as the website draws them.
// A task opens over the page, as the website's task dialog does.

/// The pages of Maham Tasks.
enum TasksPage: Hashable {
  /// `/dashboard` ("Home" on the tab bar).
  case home
  case today
  /// `/tasks?filter=&q=`: the chips' filter, and the words already in the
  /// search box (the search's "All tasks matching …").
  case tasks(TaskFilter, query: String = "")
  case myList
  case general
  case project(String)
  case calendar
  case team
  case chat
  case messages
  case reports
  case settings
  case profile
  /// A private conversation.
  case thread(String)
  /// A note of My List.
  case note(String)

  /// The tab a page belongs to, if any.
  /// The page at a tasks.mahamone.com address: "/today", "/dashboard",
  /// "/tasks?filter=overdue", "/my-list", "/general", "/projects/<id>".
  init?(path: String) {
    let parts = path.split(separator: "?", maxSplits: 1).map(String.init)
    let segments = (parts.first ?? "").split(separator: "/").map(String.init)
    let query = parts.count > 1 ? parts[1] : ""
    switch segments.first ?? "" {
    case "dashboard": self = .home
    case "today": self = .today
    case "tasks":
      var filter = TaskFilter.all
      var words = ""
      for pair in query.split(separator: "&") {
        let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
        guard kv.count == 2 else { continue }
        if kv[0] == "filter", let chosen = TaskFilter(rawValue: kv[1]) { filter = chosen }
        // `encodeURIComponent`'s, and a form's "+" for a space.
        if kv[0] == "q" { words = (kv[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? kv[1]) }
      }
      self = .tasks(filter, query: words)
    case "my-list": self = .myList
    case "general": self = .general
    case "calendar": self = .calendar
    case "team": self = .team
    case "chat": self = .chat
    case "reports": self = .reports
    case "settings": self = .settings
    case "profile": self = .profile
    case "messages": self = segments.count > 1 ? .thread(segments[1]) : .messages
    case "projects" where segments.count > 1: self = .project(segments[1])
    default: return nil
    }
  }

  /// The task an address opens over its page (`?task=<id>`).
  static func taskId(in path: String) -> String? {
    guard let query = path.split(separator: "?", maxSplits: 1).dropFirst().first else { return nil }
    for pair in query.split(separator: "&") {
      let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
      if kv.count == 2 && kv[0] == "task" && !kv[1].isEmpty { return kv[1] }
    }
    return nil
  }

  var tab: Int? {
    switch self {
    case .today: 0
    case .tasks: 1
    case .home: 2
    case .myList: 3
    default: nil
    }
  }

  /// The page shows tasks (their lists, counts or dates): a teammate's
  /// change to one is shown on it at once (`TasksLiveUpdates`). Settings a
  /// member may not see shows the dashboard in its place (`TasksPageView`).
  func showsTasks(_ can: TasksPermissions) -> Bool {
    switch self {
    case .home, .today, .tasks, .general, .project, .calendar, .reports: true
    case .settings: !can.seesSettings
    case .myList, .note, .team, .chat, .messages, .thread, .profile: false
    }
  }
}

/// Where Maham Tasks is: the page under the top bar, the pages pushed over
/// it, and the task open over them.
@MainActor
@Observable
final class TasksRouter {
  var root: TasksPage = .today

  #if DEBUG
    init() {
      // Preview mode (App/Preview): opens on the page the launch asks for.
      if PreviewMode.isOn && PreviewMode.options.department == .tasks {
        root = TasksPage(path: PreviewMode.options.route) ?? .today
      }
    }
  #endif
  var path: [TasksPage] = []
  /// The task open over the page.
  var opened: TaskItem?
  /// A new task being made, in this project (nil: the general list).
  var creating: TaskCreation?
  /// A page asked for search (the guide's "Try it").
  var wantsSearch = false
  /// A task whose due date is being picked by hand (its long-press menu's
  /// "Pick a date and time"), in a sheet over the page.
  var reschedulingDue: TaskItem?
  /// Bumped when what the pages show may have changed (a task saved, moved or deleted).
  private(set) var reloadTick = 0

  var current: TasksPage { path.last ?? root }

  /// The tab bar and the menu: the page replaces what was there.
  func go(_ page: TasksPage) {
    guard page != current else { return }
    withAnimation(WebMotion.page) {
      root = page
      path = []
    }
  }

  /// A link inside a page: pushed, with Back to return.
  func push(_ page: TasksPage) { path.append(page) }

  /// A link's page: a conversation opens over the messages list, so Back
  /// returns to it, as the bell opens one.
  func follow(_ page: TasksPage) {
    if case .thread = page {
      go(.messages)
      path = [page]
    } else {
      go(page)
    }
  }

  func open(_ task: TaskItem) { opened = task }

  /// "Pick a date and time": the sheet with the date and time, over the page.
  func pickDue(for task: TaskItem) { reschedulingDue = task }

  func create(in projectId: String?, status: TaskStatus = .todo, milestone: String? = nil, title: String = "") {
    creating = TaskCreation(projectId: projectId, status: status, milestoneId: milestone, title: title)
  }

  func reload() { reloadTick += 1 }
}

/// A new task's place: a project, or the general list.
struct TaskCreation: Identifiable {
  let id = UUID()
  let projectId: String?
  /// The column it was added from.
  var status: TaskStatus = .todo
  /// The milestone it was added under, on the timeline.
  var milestoneId: String?
  /// The title typed in a quick add before it opened the whole form.
  var title = ""
}

/// The Maham Tasks department.
struct TasksShell: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var scenePhase
  @Environment(SuiteState.self) private var suite
  @Environment(ShellChrome.self) private var chrome
  @Environment(\.palette) private var palette
  @State private var router = TasksRouter()
  @State private var drawerOpen = false
  @State private var inboxOpen = false
  @State private var searchOpen = false
  /// The account still has an admin's one-time password: one of their own first.
  @State private var mustChoosePassword = false
  /// Maham AI, and its conversation (kept while the panel is closed).
  @State private var assistantOpen = false
  @State private var assistant = TasksAssistantChat()

  var body: some View {
    @Bindable var router = router
    ZStack {
      NavigationStack(path: $router.path) {
        ZStack {
          if model.tasks.notInTasks {
            TasksNotInPage()
          } else {
            TasksPageView(page: router.root)
              .id(router.root)
              .pageSwap()
          }
        }
        .navigationDestination(for: TasksPage.self) { page in
          TasksPageView(page: page)
        }
      }
      .overlay(alignment: .top) {
        TasksTopBar(onInbox: { inboxOpen = true }, onSearch: { searchOpen = true })
      }
      .background(palette.page.ignoresSafeArea())

      if chrome.showsTabBar && !model.tasks.notInTasks {
        VStack(spacing: 0) {
          Spacer(minLength: 0)
          TasksTabBar(onMore: { open(drawer: true) })
        }
        .zIndex(2)
      }

      if drawerOpen {
        palette.overlay.opacity(0.4)
          .ignoresSafeArea()
          .onTapGesture {
            Haptics.play(.close)
            open(drawer: false)
          }
          .transition(.opacity)
          .zIndex(3)
          .accessibilityLabel(Text(t("Close")))
          .accessibilityAddTraits(.isButton)
        HStack(spacing: 0) {
          TasksDrawer(
            onClose: { open(drawer: false) },
            onAssistant: {
              open(drawer: false)
              assistantOpen = true
            })
          Spacer(minLength: 0)
        }
        .ignoresSafeArea(edges: .vertical)
        .transition(.move(edge: .leading))
        .zIndex(4)
      }

      if searchOpen {
        TasksSearchScreen(onClose: { withAnimation(WebMotion.fade) { searchOpen = false } })
          .transition(.opacity)
          .zIndex(5)
      }
    }
    .animation(WebMotion.fade, value: searchOpen)
    .onChange(of: router.wantsSearch) { _, wants in
      if wants {
        router.wantsSearch = false
        searchOpen = true
      }
    }
    .environment(router)
    .sheet(item: $router.opened, onDismiss: { router.reload() }) { task in
      TasksTaskPage(task: task)
        .environment(model)
        .environment(router)
    }
    .sheet(item: $router.creating, onDismiss: { router.reload() }) { creation in
      TasksTaskPage(
        task: nil, projectId: creation.projectId, status: creation.status, milestoneId: creation.milestoneId,
        title: creation.title)
        .environment(model)
        .environment(router)
    }
    .sheet(item: $router.reschedulingDue) { task in
      TasksDueDateSheet(task: task)
        .environment(model)
        .environment(router)
    }
    .sheet(isPresented: $inboxOpen) {
      TasksBellSheet()
        .environment(model)
        .environment(router)
    }
    .sheet(isPresented: $assistantOpen) {
      TasksAssistantPanel(chat: assistant)
        .environment(model)
        .environment(router)
        .presentationDragIndicator(.visible)
    }
    .task {
      if !model.tasks.loadedOnce { await model.tasks.refresh() }
    }
    // Tasks changed by teammates and new notifications, as they happen.
    .modifier(TasksLiveUpdates(router: router))
    .task(id: model.tasks.me?.id) {
      guard model.tasks.me != nil, let auth = model.services?.auth else { return }
      mustChoosePassword = (try? await auth.mustChangePassword()) ?? false
    }
    .fullScreenCover(isPresented: $mustChoosePassword) {
      TasksSetPasswordCover { mustChoosePassword = false }.environment(model)
    }
    // Back in the app: changes kept offline go now.
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { Task { await model.tasks.flushOutbox() } }
    }
    .onChange(of: model.pendingLink, initial: true) { _, link in follow(link) }
    // A Maham Tasks address from a company link.
    .onChange(of: suite.tasksLink, initial: true) { _, path in
      guard let path else { return }
      suite.tasksLink = nil
      if let page = TasksPage(path: path) { router.follow(page) }
      if let id = TasksPage.taskId(in: path) { open(task: id) }
    }
    #if DEBUG
      .modifier(TasksPreviewOverlay(router: router, openDrawer: { open(drawer: true) }))
    #endif
  }

  private func open(drawer: Bool) {
    withAnimation(WebMotion.drawer) { drawerOpen = drawer }
  }

  /// A task by its id, over the page.
  private func open(task id: String) {
    Task {
      if let task = try? await model.tasks.task(id) { router.open(task) }
    }
  }

  /// A widget, a reminder, Spotlight or Siri asked for something here.
  private func follow(_ link: DeepLink?) {
    guard let link else { return }
    switch link {
    case .today:
      model.pendingLink = nil
      router.go(.today)
    case .newTask:
      model.pendingLink = nil
      if model.tasks.can.canCreate { router.create(in: nil) }
    case .task(let id):
      model.pendingLink = nil
      Task {
        if let task = try? await model.tasks.task(id) { router.open(task) }
      }
    case .project(let id):
      model.pendingLink = nil
      router.go(.project(id))
    case .inbox:
      model.pendingLink = nil
      inboxOpen = true
    default:
      break
    }
  }
}

/// A page of Maham Tasks.
struct TasksPageView: View {
  let page: TasksPage
  @Environment(AppModel.self) private var model

  var body: some View {
    // A member who follows a link to Settings or Reports lands on the
    // dashboard, as the website sends them (the database refuses their writes).
    switch page {
    case .reports where !model.tasks.can.seesReports, .settings where !model.tasks.can.seesSettings:
      TasksHomePage()
    case .home: TasksHomePage()
    case .today: TasksTodayPage()
    case .tasks(let filter, let query): TasksBrowserPage(filter: filter, initialQuery: query)
    case .myList: TasksMyListPage()
    case .general: TasksListPage(projectId: nil)
    case .project(let id): TasksListPage(projectId: id)
    case .note(let id): TasksNotePage(id: id)
    case .calendar: TasksCalendarPage()
    case .team: TasksTeamPage()
    case .chat: TasksChatPage()
    case .messages: TasksMessagesPage()
    case .thread(let id): TasksThreadPage(id: id)
    case .reports: TasksReportsPage()
    case .settings: TasksSettingsPage()
    case .profile: TasksProfilePage()
    }
  }
}

// MARK: The top bar

/// The top bar (`app-shell.tsx`, which has no menu button: More on the tab
/// bar opens the menu): Maham Tasks' name (a link to Home), the language,
/// the notifications and the app switcher (back to Maham One).
struct TasksTopBar: View {
  let onInbox: () -> Void
  let onSearch: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(ShellChrome.self) private var chrome
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 8) {
      Button {
        Haptics.play(.tap)
        router.go(.home)
      } label: {
        HStack(spacing: 8) {
          // The mark beside the name (the web's `alt=""`): not read as "SuiteMark".
          Image(decorative: "SuiteMark")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: 28, height: 28)
          Rectangle().fill(palette.slate(200)).frame(width: 1, height: 20)
          Text(tt("shell.brand"))
            .font(.web(14, .semibold))
            .foregroundStyle(palette.slate(900))
            .lineLimit(1)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .layoutPriority(-1)
      Spacer(minLength: 0)
      if !model.tasks.notInTasks {
        WebButton(icon: .search, label: tt("shell.search"), variant: .ghost, haptic: .open, action: onSearch)
      }
      LanguageSwitch()
      if !model.tasks.notInTasks { TasksBell(onOpen: onInbox) }
      AppSwitcherButton()
    }
    .padding(.horizontal, 12)
    .frame(height: 56)
    .frame(maxWidth: .infinity)
    .background {
      ZStack {
        Rectangle().fill(.ultraThinMaterial)
        palette.surface.opacity(0.85)
      }
      .ignoresSafeArea(edges: .top)
    }
    .boxShadow(chrome.scrolled ? WebShadow.topBar : [], in: Rectangle())
    .animation(.easeInOut(duration: 0.2), value: chrome.scrolled)
  }
}

/// The bell (`NotificationBell`): the unread count, "9+" past nine.
private struct TasksBell: View {
  let onOpen: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let unread = model.tasks.unreadCount
    WebButton(
      icon: .bell, label: unread > 0 ? tt("bell.labelUnread", ["n": String(unread)]) : tt("bell.label"),
      variant: .ghost, action: onOpen
    )
    .overlay(alignment: .topTrailing) {
      if unread > 0 {
        Text(verbatim: unread > 9 ? "9+" : String(unread))
          .font(.web(10, .semibold, tabular: true))
          .foregroundStyle(.white)
          .padding(.horizontal, 4)
          .frame(minWidth: 16, minHeight: 16)
          .background(palette.redSolid, in: Capsule())
          .offset(x: -4, y: 6)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
  }
}

// MARK: The tab bar

/// The tab bar (`BottomNav`): Today, Tasks, Home in the middle, My List, and
/// More (the menu, never active); in Liquid Glass like Maham One's.
struct TasksTabBar: View {
  let onMore: () -> Void
  @Environment(TasksRouter.self) private var router
  @Environment(ShellChrome.self) private var chrome
  @Environment(\.palette) private var palette

  private static let tabs: [(page: TasksPage, icon: Icon, key: String)] = [
    (.today, .sunrise, "nav.today"), (.tasks(.all), .listFilter, "nav.tasks"), (.home, .layoutDashboard, "nav.home"),
    (.myList, .listChecks, "nav.myList"),
  ]

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    let active = router.path.isEmpty ? router.root.tab : nil
    HStack(spacing: 0) {
      ForEach(Array(Self.tabs.enumerated()), id: \.offset) { index, tab in
        Button {
          Haptics.play(.selection)
          router.go(tab.page)
        } label: {
          TabItem(icon: tab.icon, label: tt(tab.key))
            .foregroundStyle(active == index ? palette.primary(700) : palette.slate(600))
            .offset(y: active == index ? -2 : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: active)
        }
        .buttonStyle(TabItemStyle())
        .accessibilityAddTraits(active == index ? .isSelected : [])
      }
      Button {
        Haptics.play(.open)
        onMore()
      } label: {
        TabItem(icon: .menu, label: tt("shell.more"))
          .foregroundStyle(palette.slate(600))
      }
      .buttonStyle(TabItemStyle())
      .accessibilityLabel(Text(tt("shell.moreLabel")))
    }
    .padding(.horizontal, 6)
    .frame(height: 64)
    .frame(maxWidth: 512)
    .glassEffect(.regular, in: shape)
    .padding(.horizontal, 12)
    .padding(.bottom, max(0, 12 - chrome.safeArea.bottom))
    .frame(maxWidth: .infinity)
  }
}

// MARK: The menu

/// The menu (`SidebarNav` in the drawer): the apps, Maham Tasks' pages and
/// its projects, newest first; the signed-in person at the bottom.
struct TasksDrawer: View {
  let onClose: () -> Void
  /// Maham AI, from the foot of the menu as on the website.
  var onAssistant: () -> Void = {}
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(SuiteState.self) private var suite
  @Environment(ShellChrome.self) private var chrome
  @Environment(\.palette) private var palette
  @Environment(\.layoutDirection) private var direction
  @State private var signingOut = false
  @State private var iPhoneSettings = false
  @State private var unreadMessages = 0
  @State private var newProject = false
  /// How many projects there were when New project opened: one more means it was made.
  @State private var projectsBefore = 0

  var body: some View {
    let shape = CornerShape.sides(topEnd: WebRadius.xxl, bottomEnd: WebRadius.xxl, direction: direction)
    let current = router.current
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Button {
          Haptics.play(.tap)
          go(.home)
        } label: {
          SuiteLogo(height: 26).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressedScale())
        .frame(maxWidth: .infinity, alignment: .leading)
        // "All appearance settings" is in Maham One's settings.
        ThemeMenuButton(onNavigate: {
          onClose()
          suite.department = .one
        })
        GlassIconButton(.x, label: t("Close menu"), haptic: .close, action: onClose)
      }
      .padding(.leading, 20)
      .padding(.trailing, 12)
      .padding(.top, chrome.safeArea.top + 4)
      .padding(.bottom, 12)

      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          DrawerCaption(t("Apps"))
          AppTiles(onNavigate: onClose)
            .padding(.bottom, 24)

          DrawerCaption(tt("shell.brand"), bottom: 8)
          VStack(spacing: 2) {
            row(.layoutDashboard, tt("nav.dashboard"), .home, current)
            row(.sunrise, tt("nav.today"), .today, current)
            row(.calendarDays, tt("nav.calendar"), .calendar, current)
            row(.listFilter, tt("nav.tasks"), .tasks(.all), current)
            row(.listChecks, tt("nav.myList"), .myList, current)
            row(.clipboardList, tt("nav.general"), .general, current)
            row(.users, tt("nav.team"), .team, current)
            row(.messagesSquare, tt("nav.chat"), .chat, current)
            DrawerRow(
              icon: .send, label: tt("nav.messages"),
              active: Self.inMessages(current)
            ) {
              if unreadMessages > 0 {
                Text(unreadMessages > 99 ? "99+" : String(unreadMessages))
                  .font(.web(11, .semibold, tabular: true))
                  .foregroundStyle(.white)
                  .padding(.horizontal, 6)
                  .frame(minWidth: 20, minHeight: 20)
                  .background(palette.primarySolid, in: Capsule())
              }
            } action: {
              Haptics.play(.selection)
              go(.messages)
            }
            if model.tasks.can.seesReports {
              row(.chartColumn, tt("nav.reports"), .reports, current)
            }
            if model.tasks.can.seesSettings {
              row(.settings, tt("nav.settings"), .settings, current)
            }
          }

          projects(current)

          DrawerCaption(t("This iPhone"), bottom: 8)
            .padding(.top, 20)
          // Reminders, the lock, Spotlight and Siri: kept on this iPhone.
          DrawerRow(icon: .smartphone, label: t("Settings on this iPhone")) {
            Haptics.play(.open)
            iPhoneSettings = true
          }

        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 16)
      }
      .scrollBounceBehavior(.basedOnSize)

      VStack(spacing: 4) {
        TasksAssistantLauncher(action: onAssistant)
        TasksSidebarClock()
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)

      account
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, max(12, chrome.safeArea.bottom))
        .overlay(alignment: .top) { Rectangle().fill(palette.slate(200)).frame(height: 1) }
    }
    .frame(width: min(320, chrome.screenSize.width - 48))
    .frame(maxHeight: .infinity, alignment: .top)
    .background(palette.shell, in: shape)
    .boxShadow(WebShadow.xxl, in: shape)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(t("Menu")))
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape) {
      Haptics.play(.close)
      onClose()
    }
    .sheet(isPresented: $iPhoneSettings) {
      SettingsView().systemDesign().environment(model)
    }
    .sheet(isPresented: $newProject, onDismiss: { if model.tasks.projects.count > projectsBefore { onClose() } }) {
      TasksProjectSheet(project: nil).environment(model).environment(router)
    }
    .task {
      unreadMessages = (try? await model.tasks.repository?.unreadDirectCount()) ?? unreadMessages
    }
  }

  /// Messages, or a conversation from it.
  private static func inMessages(_ page: TasksPage) -> Bool {
    switch page {
    case .messages, .thread: true
    default: false
    }
  }

  private func row(_ icon: Icon, _ label: String, _ page: TasksPage, _ current: TasksPage) -> some View {
    let active: Bool =
      switch (page, current) {
      case (.tasks, .tasks): true
      default: page == current
      }
    return DrawerRow(icon: icon, label: label, active: active) {
      Haptics.play(.selection)
      go(page)
    }
  }

  /// `nav.projects`, with + for a manager; the live projects, newest first.
  @ViewBuilder
  private func projects(_ current: TasksPage) -> some View {
    let can = model.tasks.can
    let list = model.tasks.projects.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    HStack(spacing: 8) {
      DrawerCaption(tt("nav.projects"), bottom: 0)
      Spacer(minLength: 0)
      if can.canCreateProject {
        WebButton(icon: .plus, label: tt("nav.newProject"), variant: .ghost, size: .iconSmall) {
          projectsBefore = model.tasks.projects.count
          newProject = true
        }
      }
    }
    .padding(.top, 20)
    .padding(.bottom, 8)
    if list.isEmpty {
      Text(can.canCreateProject ? tt("nav.createFirstProject") : tt("nav.noProjects"))
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
        .padding(.horizontal, 12)
    } else {
      VStack(spacing: 2) {
        ForEach(list) { project in
          row(.hash, project.name, .project(project.id), current)
        }
      }
    }
  }

  /// The signed-in person, and Sign out (asked first).
  private var account: some View {
    let me = model.tasks.me
    return HStack(spacing: 10) {
      Button {
        Haptics.play(.selection)
        go(.profile)
      } label: {
        HStack(spacing: 10) {
          if let me {
            AvatarView(profile: me, size: 32)
          }
          VStack(alignment: .leading, spacing: 0) {
            Text(me?.displayName ?? model.session?.user.email ?? "")
              .font(.web(14, .medium))
              .foregroundStyle(palette.slate(900))
              .lineLimit(1)
            if let role = me?.role {
              Text(tt("role.\(role.rawValue)"))
                .font(.web(12))
                .foregroundStyle(palette.slate(500))
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(tt("shell.profile")))
      WebButton(icon: .logOut, label: tt("shell.signOut"), variant: .ghost) { signingOut = true }
    }
    // "Sign out?" with the changes not sent yet pointed out (`SignOutDialog`), as everywhere.
    .signOutDialog(isPresented: $signingOut)
  }

  private func go(_ page: TasksPage) {
    onClose()
    router.go(page)
  }
}

/// Signed in to Maham One but not in Maham Tasks: who can add you, Check
/// again, and the way back to Maham One.
struct TasksNotInPage: View {
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite
  @State private var checking = false

  var body: some View {
    WebPage {
      WebEmptyState(
        icon: .userRoundSearch, title: t("You're not in Maham Tasks yet"),
        description: t("Your Maham One account isn't part of Maham Tasks yet. Ask an admin to add you from Team, and your tasks will show here.")
      ) {
        VStack(spacing: 8) {
          WebButton(t("Check again"), icon: .refreshCw, loading: checking) {
            Task {
              checking = true
              await model.tasks.refresh()
              checking = false
            }
          }
          WebButton(t("Back to Maham One"), variant: .outline) {
            Haptics.play(.tap)
            suite.department = .one
          }
        }
      }
      .padding(.top, 40)
    }
  }
}

#if DEBUG
  /// Preview mode: `-MahamOverlay drawer` opens the menu once, and a route
  /// with `?task=<id>` opens that task.
  private struct TasksPreviewOverlay: ViewModifier {
    // The router is the shell's own (set in the environment below this).
    let router: TasksRouter
    let openDrawer: () -> Void
    @Environment(AppModel.self) private var model
    @MainActor private static var opened = false

    func body(content: Content) -> some View {
      content.task {
        guard PreviewMode.isOn, !Self.opened else { return }
        Self.opened = true
        try? await Task.sleep(for: .milliseconds(500))
        if PreviewMode.options.overlay == .drawer { openDrawer() }
        if let id = TasksPage.taskId(in: PreviewMode.options.route), let task = try? await model.tasks.task(id) {
          router.open(task)
        }
      }
    }
  }
#endif
