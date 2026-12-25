import MahamKit
import SwiftUI

// The Tasks tab: Maham Tasks. Its first page is a plain list of everything
// in it (today's work, the projects, the team), each opening over it with
// the iPhone's back button. A task opens over the page, as the website's
// task dialog does.

/// The pages of Maham Tasks.
enum TasksPage: Hashable {
  /// `/dashboard`.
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

/// Where Maham Tasks is: the pages opened over its list, and the task open over them.
@MainActor
@Observable
final class TasksRouter {
  /// The pages over the list, the last one on screen.
  var path: [TasksPage] = []

  #if DEBUG
    init() {
      // Preview mode (App/Preview): opens on the page the launch asks for.
      if PreviewMode.isOn && PreviewMode.options.department == .tasks {
        path = TasksPage(path: PreviewMode.options.route).map { [$0] } ?? []
      }
    }
  #endif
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

  /// The page on screen; nil on the list itself.
  var current: TasksPage? { path.last }

  /// A page opened from the list, or from outside (a notification, search): over the list, so Back leads there.
  func go(_ page: TasksPage) {
    guard page != current else { return }
    path = [page]
  }

  /// A link inside a page: pushed, with Back to return.
  func push(_ page: TasksPage) { path.append(page) }

  /// A link's page: a conversation opens over the messages list, so Back
  /// returns to it, as the bell opens one.
  func follow(_ page: TasksPage) {
    if case .thread = page {
      path = [.messages, page]
    } else {
      go(page)
    }
  }

  func open(_ task: TaskItem) { opened = task }

  /// "Pick a date and time": the sheet with the date and time, over the page.
  func pickDue(for task: TaskItem) { reschedulingDue = task }

  func create(
    in projectId: String?, status: TaskStatus = .todo, milestone: String? = nil, title: String = "", due: Date? = nil
  ) {
    creating = TaskCreation(projectId: projectId, status: status, milestoneId: milestone, title: title, due: due)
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
  var due: Date?
}

/// The Tasks tab.
struct TasksShell: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var scenePhase
  @Environment(SuiteState.self) private var suite
  @Environment(ShellChrome.self) private var chrome
  @State private var router = TasksRouter()
  @Environment(ShellRouter.self) private var shell: ShellRouter?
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
        Group {
          if model.tasks.notInTasks {
            TasksNotInPage()
          } else {
            TasksHub(
              onInbox: { inboxOpen = true }, onSearch: { searchOpen = true }, onAssistant: { assistantOpen = true })
          }
        }
        .navigationDestination(for: TasksPage.self) { page in
          TasksPageView(page: page)
        }
      }
      // The Tasks tab tapped while it is on screen: back to its first page.
      .onChange(of: shell?.tasksHome) { _, _ in
        guard !router.path.isEmpty else { return }
        Haptics.play(.selection)
        router.path = []
      }

      if searchOpen {
        TasksSearchScreen(onClose: { withAnimation(WebMotion.fade) { searchOpen = false } })
          .toolbarVisibility(.hidden, for: .tabBar)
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
        title: creation.title, due: creation.due)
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
    // Followed once this tab is on screen (the shell brings it up first).
    .onChange(of: LinkToFollow(link: model.pendingLink, here: suite.department == .tasks), initial: true) { _, now in
      if now.here { follow(now.link) }
    }
    // A Maham Tasks address from a company link.
    .onChange(of: suite.tasksLink, initial: true) { _, path in
      guard let path else { return }
      suite.tasksLink = nil
      if let page = TasksPage(path: path) { router.follow(page) }
      if let id = TasksPage.taskId(in: path) { open(task: id) }
    }
    // A new task said to the assistant.
    .onChange(of: suite.newTask, initial: true) { _, said in
      guard let said else { return }
      suite.newTask = nil
      guard model.tasks.can.canCreate else { return }
      // Due at the end of that working day, as a day alone means.
      let due = said.due.flatMap { day in
        ISO8601DateFormatter().date(from: "\(day)T17:00:00+03:00")
      }
      router.create(in: nil, title: said.note, due: due)
    }
    #if DEBUG
      .modifier(TasksPreviewOverlay(router: router))
    #endif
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
    case .invoice, .client, .report, .ask:
      // Maham One's pages and the assistant: the shell follows these.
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

/// A link waiting, and whether the Tasks tab is on screen to follow it.
private struct LinkToFollow: Equatable {
  let link: DeepLink?
  let here: Bool
}

// MARK: The first page

/// The tab's first page: your work, the projects (newest first) and the
/// team, in groups; the bell and "+" at the top.
private struct TasksHub: View {
  let onInbox: () -> Void
  let onSearch: () -> Void
  let onAssistant: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var unreadMessages = 0
  @State private var newProject = false

  var body: some View {
    let can = model.tasks.can
    WebPage(spacing: 24, refresh: { [model] in await model.tasks.refresh() }) {
      SearchFieldButton(prompt: tt("shell.search"), action: onSearch)
      GroupedSection {
        row(tt("nav.today"), .sunrise, .amber, .today)
        row(tt("nav.tasks"), .listFilter, .primary, .tasks(.all))
        row(tt("nav.myList"), .listChecks, .green, .myList)
        row(tt("nav.calendar"), .calendarDays, .red, .calendar)
      }
      projects(can)
      GroupedSection(tt("nav.team")) {
        row(tt("nav.chat"), .messagesSquare, .teal, .chat)
        row(tt("nav.messages"), .send, .blue, .messages, badge: unreadMessages)
        row(tt("nav.team"), .users, .green, .team)
      }
      GroupedSection(t("More")) {
        row(tt("nav.dashboard"), .layoutDashboard, .gray, .home)
        if can.seesReports { row(tt("nav.reports"), .chartColumn, .blue, .reports) }
        GroupedRow(
          tt("nav.assistant"), subtitle: tt("nav.assistantHint"), icon: .sparkles, tint: .violet, accessory: .none,
          action: onAssistant)
        if can.seesSettings { row(tt("nav.settings"), .settings, .gray, .settings) }
        profile
      }
      GroupedCard {
        TasksSidebarClock().padding(.horizontal, 4).padding(.vertical, 6)
      }
    }
    .pageTitle(t("Tasks"), large: true)
    .toolbar {
      ToolbarItemGroup(placement: .topBarTrailing) {
        TasksBell(onOpen: onInbox)
        if can.canCreate {
          Button {
            Haptics.play(.press)
            router.create(in: nil)
          } label: {
            Image(systemName: "plus")
          }
          .accessibilityLabel(Text(tt("palette.newTask")))
        }
      }
    }
    .sheet(isPresented: $newProject) {
      TasksProjectSheet(project: nil).environment(model).environment(router)
    }
    // Counted again each time the list comes back on screen (a conversation read).
    .task(id: "\(router.path.isEmpty) \(router.reloadTick)") {
      guard router.path.isEmpty else { return }
      unreadMessages = (try? await model.tasks.repository?.unreadDirectCount()) ?? unreadMessages
    }
  }

  private func row(_ label: String, _ icon: Icon, _ tint: RowTint, _ page: TasksPage, badge: Int = 0) -> some View {
    GroupedRow(label, icon: icon, tint: tint, badge: badge) { router.go(page) }
  }

  /// `nav.projects`: General, then the live projects, newest first; New project for a manager.
  @ViewBuilder
  private func projects(_ can: TasksPermissions) -> some View {
    let list = model.tasks.projects.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    GroupedSection(
      tt("nav.projects"),
      note: list.isEmpty ? (can.canCreateProject ? tt("nav.createFirstProject") : tt("nav.noProjects")) : nil
    ) {
      row(tt("nav.general"), .clipboardList, .gray, .general)
      ForEach(list) { project in
        row(project.name, .hash, .primary, .project(project.id))
      }
      if can.canCreateProject {
        GroupedRow(tt("nav.newProject"), icon: .plus, tint: .green, accessory: .none) { newProject = true }
      }
    }
  }

  /// The signed-in person's page in Maham Tasks (signing out is in More).
  @ViewBuilder
  private var profile: some View {
    let me = model.tasks.me
    GroupedRow(
      tt("shell.profile"), subtitle: me.map { me in "\(me.displayName) · \(tt("role.\(me.role.rawValue)"))" },
      icon: .userRound, tint: .gray
    ) { router.go(.profile) }
  }
}

/// The bell (`NotificationBell`): a red dot while there are notifications not read.
private struct TasksBell: View {
  let onOpen: () -> Void
  @Environment(AppModel.self) private var model

  var body: some View {
    let unread = model.tasks.unreadCount
    Button {
      Haptics.play(.open)
      onOpen()
    } label: {
      Image(systemName: unread > 0 ? "bell.badge" : "bell")
        .symbolRenderingMode(unread > 0 ? .multicolor : .monochrome)
    }
    .accessibilityLabel(Text(unread > 0 ? tt("bell.labelUnread", ["n": String(unread)]) : tt("bell.label")))
  }
}

/// Signed in to Maham One but not in Maham Tasks: who can add you, and Check again.
struct TasksNotInPage: View {
  @Environment(AppModel.self) private var model
  @State private var checking = false

  var body: some View {
    WebPage {
      WebEmptyState(
        icon: .userRoundSearch, title: t("You're not in Maham Tasks yet"),
        description: tt("auth.notInTasks")
      ) {
        VStack(spacing: 8) {
          WebButton(t("Check again"), icon: .refreshCw, loading: checking) {
            Task {
              checking = true
              await model.tasks.refresh()
              checking = false
            }
          }
        }
      }
      .padding(.top, 40)
    }
    .pageTitle(t("Tasks"), large: true)
  }
}

#if DEBUG
  /// Preview mode: a route with `?task=<id>` opens that task.
  private struct TasksPreviewOverlay: ViewModifier {
    // The router is the shell's own (set in the environment below this).
    let router: TasksRouter
    @Environment(AppModel.self) private var model
    @MainActor private static var opened = false

    func body(content: Content) -> some View {
      content.task {
        guard PreviewMode.isOn, !Self.opened else { return }
        Self.opened = true
        try? await Task.sleep(for: .milliseconds(500))
        if let id = TasksPage.taskId(in: PreviewMode.options.route), let task = try? await model.tasks.task(id) {
          router.open(task)
        }
      }
    }
  }
#endif
