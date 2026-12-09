import MahamKit
import Observation
import SwiftUI

/// The Maham Tasks department: your tasks, the projects, the team and your
/// notifications, kept on the iPhone between launches and refreshed from the
/// database. Every change goes through `TasksRepository`, under the same
/// rules as the website.
@MainActor
@Observable
final class TasksStore {
  private(set) var me: TasksProfile?
  /// Signed in to Maham One but not in Maham Tasks (no profile, no invite).
  private(set) var notInTasks = false
  private(set) var myTasks: [TaskItem] = []
  private(set) var projects: [TasksProject] = []
  private(set) var team: [TasksProfile] = []
  private(set) var notifications: [TaskNotification] = []
  /// Every unread notification as the server counts them (`getUnreadNotificationCount`), not
  /// only among the newest loaded; nil until asked.
  private(set) var unreadTotal: Int?
  /// The company's holidays ("2026-12-01"), for working days.
  private(set) var holidays: [TasksHoliday] = []
  /// The labels tasks can carry.
  private(set) var labels: [TasksLabel] = []
  var holidayDays: Set<String> { Set(holidays.map(\.day)) }
  private(set) var isLoading = false
  private(set) var loadedOnce = false
  /// Goes up at each sign-out, so an answer asked for before it is dropped.
  @ObservationIgnored private var generation = 0

  /// Errors the shell shows as a toast.
  var onError: (@MainActor (Error) -> Void)?
  /// Notes the shell shows as a toast (a change kept offline, kept changes sent).
  var onNotice: (@MainActor (String) -> Void)?
  /// A change kept offline that the database refused once sent: shown as an error.
  var onRefused: (@MainActor (String) -> Void)?
  /// Changes made without a connection, waiting to send (the website's `almail-outbox-v1`).
  private(set) var outbox: [TasksOutboxItem] = []
  private static let outboxKey = "almail-outbox-v1"
  private var flushing = false
  /// Today, Home and General as last read in full: everyone's work the
  /// viewer can see, not only their own. Kept with the copy on this iPhone,
  /// so that without a connection these pages show it again, as it was,
  /// rather than figures made from only the viewer's own tasks.
  private(set) var pageCopies = TasksPageCopies()
  private static let pageCopiesKey = "tasks-pages"

  private let services: AppServices?
  /// Live updates (Supabase Realtime): one socket, opened when a page first listens.
  @ObservationIgnored private var liveClient: RealtimeClient?

  init(services: AppServices?) {
    self.services = services
    loadCache()
    loadOutbox()
    pageCopies = services?.cache.load(TasksPageCopies.self, as: Self.pageCopiesKey) ?? TasksPageCopies()
    #if DEBUG
      // Preview mode never reaches the network: its sample board, the copy kept here, is everyone's work.
      if PreviewMode.isOn { pageCopies = Self.previewCopies(myTasks) }
    #endif
  }

  private var repo: TasksRepository? { services?.tasks }

  /// The realtime socket pages listen on, as the website's channels do. nil
  /// when signed out (and in preview mode, which never reaches the network):
  /// the pages then only read again on their own, as they always also do.
  func live() -> RealtimeClient? {
    if let liveClient { return liveClient }
    #if DEBUG
      if PreviewMode.isOn { return nil }
    #endif
    guard let services, me != nil, let url = RealtimeClient.socketURL(services.config) else { return nil }
    let auth = services.auth
    let client = RealtimeClient(
      url: url, token: { try? await auth.validSession().accessToken },
      connect: { URLSessionRealtimeWire(url: $0) })
    liveClient = client
    return client
  }

  // MARK: What screens read

  var plan: DayPlan { DayPlan(tasks: myTasks) }
  var unreadCount: Int { unreadTotal ?? notifications.filter(\.isUnread).count }
  var canManage: Bool { me?.role.canManage ?? false }
  /// What this person may do (a member until the profile is known).
  var can: TasksPermissions { TasksPermissions(role: me?.role ?? .member, userId: me?.id ?? "") }

  func profile(_ id: String?) -> TasksProfile? {
    guard let id else { return nil }
    return team.first { $0.id == id }
  }

  func label(_ id: String) -> TasksLabel? { labels.first { $0.id == id } }

  /// The labels a task carries, by name (`useLabelsFor`); ones since deleted are left out.
  func labels(for ids: [String]) -> [TasksLabel] {
    ids.compactMap { label($0) }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
  }

  func project(_ id: String?) -> TasksProject? {
    guard let id else { return nil }
    return projects.first { $0.id == id }
  }

  func assignees(of task: TaskItem) -> [TasksProfile] {
    task.assigneeIds.compactMap { profile($0) }
  }

  // MARK: Loading

  func refresh() async {
    guard let repo else { return }
    // An answer asked for before a sign-out is the last account's: it is
    // dropped, never shown, saved or followed by a send.
    let asked = generation
    isLoading = true
    defer {
      isLoading = false
      if asked == generation { loadedOnce = true }
    }
    do {
      let me = try await repo.me()
      guard asked == generation else { return }
      self.me = me
      notInTasks = false
      async let tasks = repo.myTasks(userId: me.id)
      async let projects = repo.projects()
      async let team = repo.team()
      async let notifications = repo.notifications()
      let fresh = try await (tasks, projects, team, notifications)
      guard asked == generation else { return }
      (myTasks, self.projects, self.team, self.notifications) = fresh
      unreadTotal = try? await repo.unreadNotificationCount()
      // Holidays only shape working days: without them, weekends still count.
      let freshHolidays = try? await repo.holidays()
      let freshLabels = try? await repo.labels()
      guard asked == generation else { return }
      holidays = freshHolidays ?? holidays
      labels = freshLabels ?? labels
      saveCache()
      await flushOutbox()
      guard asked == generation else { return }
      SystemSync.tasksChanged(myTasks, plan: plan, projects: self.projects)
      SystemSync.badge(unreadCount)
    } catch MahamError.notInTasks {
      guard asked == generation else { return }
      let was = notInTasks
      notInTasks = true
      // Taken out of Maham Tasks: their tasks leave this iPhone too (Spotlight, reminders, the
      // badge), once, even when the cached copy was already gone.
      if !was || me != nil || !myTasks.isEmpty || !notifications.isEmpty {
        me = nil
        myTasks = []
        projects = []
        team = []
        notifications = []
        unreadTotal = nil
        pageCopies = TasksPageCopies()
        services?.cache.save(pageCopies, as: Self.pageCopiesKey)
        saveCache()
        SystemSync.tasksChanged([], plan: plan, projects: [])
        SystemSync.badge(0)
      }
    } catch MahamError.offline {
      // The cached copy stays on screen.
    } catch {
      if asked == generation { onError?(error) }
    }
  }

  /// A label just made (from a task's form): known at once, in name order.
  func adopt(_ label: TasksLabel) {
    guard !labels.contains(where: { $0.id == label.id }) else { return }
    labels.append(label)
    labels.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  /// Labels as Settings just changed them (`revalidatePath("/", "layout")`): every page has them at once.
  func labelsChanged(_ fresh: [TasksLabel]) {
    labels = fresh
  }

  /// The holidays again: Settings reads them fresh on each visit, and after changing them.
  func reloadHolidays() async {
    let asked = generation
    guard let repo, let fresh = try? await repo.holidays(), asked == generation else { return }
    holidays = fresh
  }

  /// The bell's list again (a notification arrived live).
  func refreshNotifications() async {
    let asked = generation
    guard let repo, me != nil, let fresh = try? await repo.notifications(), asked == generation else { return }
    notifications = fresh
    unreadTotal = try? await repo.unreadNotificationCount()
    saveCache()
    if asked == generation { SystemSync.badge(unreadCount) }
  }

  func reset() {
    generation &+= 1
    if let liveClient { Task { await liveClient.stop() } }
    liveClient = nil
    me = nil
    notInTasks = false
    myTasks = []
    projects = []
    team = []
    notifications = []
    unreadTotal = nil
    holidays = []
    labels = []
    pageCopies = TasksPageCopies()
    loadedOnce = false
  }

  /// The repository for pages that read their own lists.
  var repository: TasksRepository? { repo }

  // MARK: Reading on demand

  func projectTasks(_ projectId: String) async throws -> [TaskItem] {
    guard let repo else { return [] }
    return try await repo.tasks(projectId: projectId)
  }

  func generalTasks() async throws -> [TaskItem] {
    guard let repo else { return [] }
    return try await repo.generalTasks()
  }

  /// The task as the server has it now (a save sends every field back, so a
  /// stale copy would undo changes made elsewhere); the kept copy offline.
  func task(_ id: String) async throws -> TaskItem? {
    let local = myTasks.first(where: { $0.id == id })
    guard let repo else { return local }
    do {
      return try await repo.task(id: id)
    } catch MahamError.offline {
      return local
    }
  }

  func search(_ term: String) async throws -> [TaskItem] {
    try await repo?.search(term) ?? []
  }

  func comments(_ taskId: String) async throws -> [TaskComment] {
    try await repo?.comments(taskId: taskId) ?? []
  }

  func checklist(_ taskId: String) async throws -> [ChecklistItem] {
    try await repo?.checklist(taskId: taskId) ?? []
  }

  // MARK: Changing

  @discardableResult
  func create(_ draft: TaskDraft) async throws -> TaskItem {
    guard let repo, let me else { throw MahamError.notInTasks }
    let task = try await repo.createTask(draft, by: me.id)
    if task.assigneeIds.contains(me.id) { upsert(task) }
    changed()
    return task
  }

  @discardableResult
  func update(_ id: String, with draft: TaskDraft) async throws -> TaskItem {
    guard let repo else { throw MahamError.notSignedIn }
    let task = try await repo.updateTask(id, with: draft)
    upsert(task)
    changed()
    return task
  }

  @discardableResult
  func setStatus(_ task: TaskItem, to status: TaskStatus) async throws -> TaskItem {
    guard let repo else { throw MahamError.notSignedIn }
    do {
      let updated = try await repo.setStatus(task.id, to: status)
      upsert(updated)
      changed()
      return updated
    } catch MahamError.offline {
      var kept = task
      kept.status = status
      keep(.status(taskId: task.id, status: status, title: task.title), showing: kept)
      return kept
    }
  }

  /// Done: a manager's or an admin's to give (the database's review gate).
  /// A member's swipe or tap moves their task on instead (`TasksPermissions.forward`).
  @discardableResult
  func complete(_ task: TaskItem) async throws -> TaskItem {
    guard can.canComplete else {
      throw MahamError.permission(tt("kanban.doneGate"))
    }
    return try await setStatus(task, to: .done)
  }

  @discardableResult
  func move(_ task: TaskItem, to status: TaskStatus, position: Double) async throws -> TaskItem {
    guard let repo else { throw MahamError.notSignedIn }
    do {
      let moved = try await repo.move(task.id, to: status, position: position)
      upsert(moved)
      changed()
      return moved
    } catch MahamError.offline {
      var kept = task
      kept.status = status
      kept.position = position
      keep(.move(taskId: task.id, status: status, position: position, title: task.title), showing: kept)
      return kept
    }
  }

  @discardableResult
  func reschedule(_ task: TaskItem, to date: Date?) async throws -> TaskItem {
    guard let repo else { throw MahamError.notSignedIn }
    do {
      let updated = try await repo.reschedule(task.id, dueAt: date)
      upsert(updated)
      changed()
      return updated
    } catch MahamError.offline {
      var kept = task
      kept.dueAt = date
      keep(.reschedule(taskId: task.id, dueAt: date, title: task.title), showing: kept)
      return kept
    }
  }

  func trash(_ task: TaskItem) async throws {
    guard let repo else { throw MahamError.notSignedIn }
    try await repo.trash(task.id)
    myTasks.removeAll { $0.id == task.id }
    changed()
  }

  /// A comment on a task: the one posted, or nil when there was no connection.
  /// Then it is kept to send later (comment-thread.tsx's "kept"), and is not
  /// in the thread yet: it waits under it, marked, until it goes (`unsentComments`).
  func postComment(_ taskId: String, _ text: String) async throws -> TaskComment? {
    guard let repo, let me else { throw MahamError.notInTasks }
    do {
      return try await repo.addComment(taskId: taskId, content: text, by: me.id)
    } catch MahamError.offline {
      keep(.comment(taskId: taskId, content: text.trimmingCharacters(in: .whitespacesAndNewlines)), showing: nil)
      return nil
    }
  }

  /// As `postComment`, with one kept offline handed back as if posted (for a
  /// thread that does not show the kept ones apart).
  @discardableResult
  func addComment(_ taskId: String, _ text: String) async throws -> TaskComment {
    guard let me else { throw MahamError.notInTasks }
    if let posted = try await postComment(taskId, text) { return posted }
    let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return TaskComment(id: "outbox-\(UUID().uuidString)", taskId: taskId, userId: me.id, content: words, createdAt: Date())
  }

  @discardableResult
  func addStep(_ taskId: String, _ text: String) async throws -> ChecklistItem {
    guard let repo, let me else { throw MahamError.notInTasks }
    return try await repo.addStep(taskId: taskId, content: text, by: me.id)
  }

  @discardableResult
  func setStep(_ item: ChecklistItem, done: Bool) async throws -> ChecklistItem {
    guard let repo else { throw MahamError.notSignedIn }
    do {
      return try await repo.setStep(item.id, done: done)
    } catch MahamError.offline {
      keep(.checklist(taskId: item.taskId, itemId: item.id, done: done), showing: nil)
      var kept = item
      kept.done = done
      return kept
    }
  }

  // MARK: Changes made offline

  /// Keeps a change to send later, shows it on the copy kept here, and says so.
  private func keep(_ change: TasksOutboxItem.Change, showing task: TaskItem?) {
    guard let me else { return }
    outbox = TasksOutbox.keep(TasksOutboxItem(owner: me.id, change: change), in: outbox)
    saveOutbox()
    if let task {
      upsert(task)
      changed()
    }
    onNotice?(tt("outbox.kept"))
  }

  /// The tasks with a change waiting to send (`outbox.waiting`).
  var waitingToSend: Set<String> { TasksOutbox.waiting(outbox) }

  /// A comment written with no connection, on its way once there is one.
  struct UnsentComment: Identifiable, Equatable {
    let id: String
    let content: String
  }

  /// This person's comments on a task still waiting to send, oldest first
  /// (comment-thread.tsx's `unsent`). Kept with the outbox, so they are still
  /// there when the task is opened again, until they are sent.
  func unsentComments(on taskId: String) -> [UnsentComment] {
    guard let me else { return [] }
    return TasksOutbox.changes(for: me.id, in: outbox).compactMap { item in
      guard case .comment(let id, let content) = item.change, id == taskId else { return nil }
      return UnsentComment(id: item.id, content: content)
    }
  }

  /// Sends the kept changes, oldest first: one the database refuses is said
  /// and dropped; with no connection still, the rest wait.
  func flushOutbox() async {
    guard let repo, let me, !flushing else { return }
    let mine = TasksOutbox.changes(for: me.id, in: outbox)
    guard !mine.isEmpty else { return }
    flushing = true
    defer { flushing = false }
    let asked = generation
    var sent = 0
    var refused: String?
    for item in mine {
      // Signed out meanwhile: the rest wait for this account's next sign-in.
      guard asked == generation else { break }
      do {
        switch item.change {
        case .move(let id, let status, let position, _): _ = try await repo.move(id, to: status, position: position)
        case .status(let id, let status, _): _ = try await repo.setStatus(id, to: status)
        case .reschedule(let id, let due, _): _ = try await repo.reschedule(id, dueAt: due)
        case .checklist(_, let itemId, let done): _ = try await repo.setStep(itemId, done: done)
        case .comment(let id, let content): try await repo.addComment(taskId: id, content: content, by: me.id)
        }
        sent += 1
      } catch MahamError.offline {
        break
      } catch MahamError.notSignedIn, MahamError.sessionExpired {
        // Not the database's refusal: kept, to be sent once signed in again.
        break
      } catch {
        let what: String =
          switch item.change {
          case .move(_, _, _, let title), .status(_, _, let title), .reschedule(_, _, let title): title
          case .checklist: tt("outbox.aStep")
          case .comment: tt("outbox.aComment")
          }
        // In the person's language, as the database's own words are put on the website.
        let reason: String =
          if let refusal = error as? TasksActionError { tt(refusal.key) } else if let key = TasksRaised.key(for: error) {
            tt(key)
          } else { AppModel.words(for: error) }
        refused = tt("outbox.refused", ["what": what, "reason": reason])
      }
      outbox.removeAll { $0.id == item.id }
      saveOutbox()
    }
    // A refusal is an error, and isn't covered by the note of what went through.
    if let refused {
      onRefused?(refused)
    } else if sent > 0 {
      onNotice?(ttn("outbox.sent", sent))
    }
  }

  /// Preview mode keeps none between launches: each screenshot starts from
  /// the made-up board, not from what the last one changed.
  private static var keepsOutbox: Bool {
    #if DEBUG
      return !PreviewMode.isOn
    #else
      return true
    #endif
  }

  private func saveOutbox() {
    guard Self.keepsOutbox else { return }
    if let data = try? JSONEncoder().encode(outbox) { UserDefaults.standard.set(data, forKey: Self.outboxKey) }
  }

  private func loadOutbox() {
    guard Self.keepsOutbox, let data = UserDefaults.standard.data(forKey: Self.outboxKey),
      let items = try? JSONDecoder().decode([TasksOutboxItem].self, from: data)
    else { return }
    outbox = items
  }

  func markRead(_ notification: TaskNotification) async {
    guard notification.isUnread, let repo else { return }
    if let index = notifications.firstIndex(where: { $0.id == notification.id }) {
      notifications[index].readAt = Date()
    }
    if let total = unreadTotal { unreadTotal = max(0, total - 1) }
    try? await repo.markRead(notification.id)
    SystemSync.badge(unreadCount)
  }

  func markAllRead() async {
    guard let repo, let me else { return }
    for index in notifications.indices where notifications[index].isUnread {
      notifications[index].readAt = Date()
    }
    unreadTotal = 0
    do {
      try await repo.markAllRead(userId: me.id)
    } catch {
      onError?(error)
      // Refused or offline: the list and count as the server has them again, as the website reloads.
      await refreshNotifications()
    }
    SystemSync.badge(unreadCount)
  }

  // MARK: The pages' last full read

  /// Today as just read in full.
  func remember(today: TasksPageCopies.Today) {
    guard me != nil else { return }
    pageCopies.today = today
    savePageCopies()
  }

  /// Home as just read in full.
  func remember(home: TasksPageCopies.Home) {
    guard me != nil else { return }
    pageCopies.home = home
    savePageCopies()
  }

  /// General's tasks and follow-ups as just read in full.
  func remember(general: TasksPageCopies.General) {
    guard me != nil else { return }
    pageCopies.general = general
    savePageCopies()
  }

  private func savePageCopies() {
    services?.cache.save(pageCopies, as: Self.pageCopiesKey)
  }

  #if DEBUG
    /// Preview mode's pages, made from its sample board as each page reads them.
    private static func previewCopies(_ kept: [TaskItem], now: Date = Date()) -> TasksPageCopies {
      let follow = kept.filter { $0.status != .done && $0.followUpAt != nil }
        .sorted { ($0.followUpAt ?? .distantFuture) < ($1.followUpAt ?? .distantFuture) }
      let today = TasksPageCopies.Today(
        open: TaskFilter.pending.apply(kept, now: now, zone: .current),
        doneToday: kept.filter {
          $0.status == .done && ($0.updatedAt.map { TasksWorkWeek.gregorian.isDate($0, inSameDayAs: now) } ?? false)
        },
        followUps: follow)
      let home = TasksPageCopies.Home(
        counts: TaskCounts(tasks: kept, now: now, zone: .current),
        mine: Array(TaskFilter.pending.apply(kept, now: now, zone: .current).prefix(6)),
        late: Array(TaskFilter.overdue.apply(kept, now: now, zone: .current).prefix(6)), workload: [])
      let general = TasksPageCopies.General(
        tasks: kept.filter { $0.projectId == nil }, followUps: follow.filter { $0.projectId == nil })
      return TasksPageCopies(today: today, home: home, general: general)
    }
  #endif

  // MARK: Keeping the copy

  private func upsert(_ task: TaskItem) {
    guard let me else { return }
    if let index = myTasks.firstIndex(where: { $0.id == task.id }) {
      if task.assigneeIds.contains(me.id) {
        myTasks[index] = task
      } else {
        myTasks.remove(at: index)
      }
    } else if task.assigneeIds.contains(me.id) {
      myTasks.append(task)
    }
  }

  private func changed() {
    saveCache()
    SystemSync.tasksChanged(myTasks, plan: plan, projects: projects)
  }

  private struct Cached: Codable {
    var me: TasksProfile?
    var myTasks: [TaskItem]
    var projects: [TasksProject]
    var team: [TasksProfile]
    var notifications: [TaskNotification]
  }

  private func saveCache() {
    services?.cache.save(
      Cached(me: me, myTasks: myTasks, projects: projects, team: team, notifications: notifications),
      as: "tasks")
  }

  private func loadCache() {
    guard let cached = services?.cache.load(Cached.self, as: "tasks") else { return }
    me = cached.me
    myTasks = cached.myTasks
    projects = cached.projects
    team = cached.team
    notifications = cached.notifications
  }
}

/// Today, Home and General as last read in full (`TasksStore.pageCopies`):
/// what each page read, everyone's work the viewer can see.
struct TasksPageCopies: Codable, Sendable {
  struct Today: Codable, Sendable {
    var open: [TaskItem]
    var doneToday: [TaskItem]
    var followUps: [TaskItem]
  }

  struct Home: Codable, Sendable {
    var counts: TaskCounts
    var mine: [TaskItem]
    var late: [TaskItem]
    var workload: [TasksWorkload]
  }

  struct General: Codable, Sendable {
    var tasks: [TaskItem]
    var followUps: [TaskItem]
  }

  var today: Today?
  var home: Home?
  var general: General?
}
