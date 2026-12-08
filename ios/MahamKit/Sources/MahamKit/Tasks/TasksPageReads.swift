import Foundation

/// A list read with a cap (`TASK_PAGE_SIZE`): the rows and how many there are in all.
public struct TaskPage: Sendable, Equatable {
  public var tasks: [TaskItem]
  public var total: Int

  public init(tasks: [TaskItem], total: Int) {
    self.tasks = tasks
    self.total = total
  }

  /// More match than were read (`truncated`).
  public var truncated: Bool { total > tasks.count }
}

/// `task_counts(tz)`: the tiles of the dashboard and the chips of the Tasks page.
/// Encodable too, so Home's last full read is kept on the iPhone for offline.
public struct TaskCounts: Codable, Sendable, Equatable {
  public var total = 0
  public var done = 0
  public var todo = 0
  public var inProgress = 0
  public var inReview = 0
  public var overdue = 0
  public var dueToday = 0

  public init() {}

  enum CodingKeys: String, CodingKey {
    case total, done, todo, overdue
    case inProgress = "in_progress"
    case inReview = "in_review"
    case dueToday = "due_today"
  }

  /// Open work: everything not done (`pending`).
  public var pending: Int { max(0, total - done) }

  /// The count shown on a filter's chip.
  public func count(_ filter: TaskFilter) -> Int {
    switch filter {
    case .todo: todo
    case .pending: pending
    case .inProgress: inProgress
    case .inReview: inReview
    case .done: done
    case .dueToday: dueToday
    case .overdue: overdue
    case .all: total
    }
  }
}

/// `workload_counts()`: each person's open, finished and late work (kept
/// with Home's last full read, so Encodable too).
public struct TasksWorkload: Codable, Sendable, Equatable {
  public var userId: String
  public var open: Int
  public var done: Int
  public var overdue: Int

  enum CodingKeys: String, CodingKey {
    case open, done, overdue
    case userId = "user_id"
  }
}

/// `project_health()`: a live project's latest status update and its open and late work.
public struct TasksProjectHealth: Decodable, Sendable, Equatable {
  public var projectId: String
  public var name: String
  public var latestStatus: String?
  public var latestBody: String?
  public var latestAt: Date?
  public var latestAuthor: String?
  public var openTasks: Int
  public var overdueTasks: Int

  enum CodingKeys: String, CodingKey {
    case name
    case projectId = "project_id"
    case latestStatus = "latest_status"
    case latestBody = "latest_body"
    case latestAt = "latest_at"
    case latestAuthor = "latest_author"
    case openTasks = "open_tasks"
    case overdueTasks = "overdue_tasks"
  }
}

/// A company holiday (`company_holidays`): its day ("2026-12-01") and name.
public struct TasksHoliday: Decodable, Sendable, Equatable, Hashable {
  public var day: String
  public var name: String
}

/// The Tasks page's chips (`TASK_FILTERS`, maham-tasks/src/lib/task-filters.ts), in order.
public enum TaskFilter: String, CaseIterable, Sendable, Identifiable {
  case todo, pending
  case inProgress = "in_progress"
  case inReview = "in_review"
  case done
  case dueToday = "due_today"
  case overdue, all

  public var id: String { rawValue }

  /// The chip's words (`filter.*` keys of the website's dictionary).
  public var key: String {
    switch self {
    case .todo: "status.todo"
    case .pending: "filter.pending"
    case .inProgress: "status.in_progress"
    case .inReview: "status.in_review"
    case .done: "filter.done"
    case .dueToday: "filter.dueToday"
    case .overdue: "meta.overdue"
    case .all: "filter.all"
    }
  }

  /// The line under the page's title for the filter (`filter.*.blurb`).
  public var blurbKey: String { "filter.\(rawValue == "due_today" ? "dueToday" : rawValue).blurb" }
}

extension TaskFilter {
  /// The filter as `getTasksForFilter` asks the database, for a list kept on
  /// the iPhone (offline, or preview mode).
  public func matches(_ task: TaskItem, now: Date, zone: TimeZone) -> Bool {
    let day = TasksDays.bounds(now, in: zone)
    switch self {
    case .todo, .inProgress, .inReview, .done: return task.status.rawValue == rawValue
    case .pending: return task.status != .done
    case .dueToday:
      guard task.status != .done, let due = task.dueAt else { return false }
      return due >= day.start && due < day.end
    case .overdue:
      guard task.status != .done, let due = task.dueAt else { return false }
      return due < now
    case .all: return true
    }
  }

  /// The tasks the filter keeps, the soonest due first and the undated last
  /// (`order("due_at")`, nulls last).
  public func apply(_ tasks: [TaskItem], now: Date, zone: TimeZone) -> [TaskItem] {
    tasks.filter { matches($0, now: now, zone: zone) }.sorted(by: TasksOrder.dueFirst)
  }
}

extension TaskCounts {
  /// `task_counts(tz)` counted over a list kept on the iPhone.
  public init(tasks: [TaskItem], now: Date, zone: TimeZone) {
    self.init()
    total = tasks.count
    done = tasks.filter { $0.status == .done }.count
    todo = tasks.filter { $0.status == .todo }.count
    inProgress = tasks.filter { $0.status == .inProgress }.count
    inReview = tasks.filter { $0.status == .inReview }.count
    overdue = tasks.filter { TaskFilter.overdue.matches($0, now: now, zone: zone) }.count
    dueToday = tasks.filter { TaskFilter.dueToday.matches($0, now: now, zone: zone) }.count
  }
}

public enum TasksOrder {
  /// Due soonest first; undated last; then by title.
  public static func dueFirst(_ a: TaskItem, _ b: TaskItem) -> Bool {
    switch (a.dueAt, b.dueAt) {
    case let (x?, y?) where x != y: return x < y
    case (.some, .none): return true
    case (.none, .some): return false
    default: return a.title.localizedCompare(b.title) == .orderedAscending
    }
  }
}

/// The first and last instants of a day in the reader's time zone (`dayBoundsIn`).
public enum TasksDays {
  public static func bounds(_ now: Date, in zone: TimeZone) -> (start: Date, end: Date) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let start = calendar.startOfDay(for: now)
    let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
    return (start, end)
  }

  /// The instant as PostgREST reads it ("2026-11-29T21:00:00.000Z").
  public static func stamp(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    formatter.timeZone = TimeZone(identifier: "UTC")
    return formatter.string(from: date)
  }
}

extension TasksRepository {
  /// `TASK_PAGE_SIZE`.
  public static let pageSize = 500

  private func page(_ filters: [Query], order: [Query]) async throws -> TaskPage {
    try await withLabels { columns in
      let query = [.select(columns), .isNull("deleted_at")] + filters + order + [.limit(Self.pageSize)]
      let (rows, total): ([TaskItem], Int?) = try await db.selectCounted("tasks", schema: .tasks, query)
      return TaskPage(tasks: rows, total: total ?? rows.count)
    }
  }

  /// `getOpenTasks`: every open task the person can see (the whole team's for
  /// a manager, their own for a member), the soonest due first.
  public func openTasks() async throws -> TaskPage {
    try await page([.neq("status", TaskStatus.done.rawValue)], order: [.order("due_at")])
  }

  /// `getTasksForFilter(filter, tz)`.
  public func tasks(filter: TaskFilter, zone: TimeZone, now: Date = Date()) async throws -> TaskPage {
    let day = TasksDays.bounds(now, in: zone)
    let notDone = Query.neq("status", TaskStatus.done.rawValue)
    let filters: [Query] =
      switch filter {
      case .todo, .inProgress, .inReview, .done: [.eq("status", filter.rawValue)]
      case .pending: [notDone]
      case .dueToday: [notDone, .gte("due_at", TasksDays.stamp(day.start)), .lt("due_at", TasksDays.stamp(day.end))]
      case .overdue: [notDone, .lt("due_at", TasksDays.stamp(now))]
      case .all: []
      }
    return try await page(filters, order: [.order("due_at")])
  }

  /// `getDoneToday(tz)`: finished today, the latest first.
  public func doneToday(zone: TimeZone, now: Date = Date()) async throws -> [TaskItem] {
    let day = TasksDays.bounds(now, in: zone)
    return try await page(
      [
        .eq("status", TaskStatus.done.rawValue), .gte("updated_at", TasksDays.stamp(day.start)),
        .lt("updated_at", TasksDays.stamp(day.end)),
      ], order: [.order("updated_at", ascending: false)]
    ).tasks
  }

  /// `getFollowUps`: open tasks with a follow-up, the soonest first (the general list's alone when asked).
  public func followUps(generalOnly: Bool = false) async throws -> [TaskItem] {
    var filters: [Query] = [.notNull("follow_up_at"), .neq("status", TaskStatus.done.rawValue)]
    if generalOnly { filters.append(.isNull("project_id")) }
    return try await page(filters, order: [.order("follow_up_at")]).tasks
  }

  /// `getMyOpenTasks(limit)`: open tasks assigned to the person, the soonest due first.
  public func myOpenTasks(userId: String, limit: Int = 6) async throws -> [TaskItem] {
    try await db.select(
      "tasks", schema: .tasks,
      [
        .select(Self.taskColumns + ",mine:task_assignments!inner()"), .eq("mine.user_id", userId),
        .isNull("deleted_at"), .neq("status", TaskStatus.done.rawValue), .order("due_at"), .limit(limit),
      ])
  }

  /// `getOverdueTasks(limit)`: open and past their due time, the longest late first.
  public func overdueTasks(limit: Int = 6, now: Date = Date()) async throws -> [TaskItem] {
    try await db.select(
      "tasks", schema: .tasks,
      [
        .select(Self.taskColumns), .isNull("deleted_at"), .neq("status", TaskStatus.done.rawValue),
        .lt("due_at", TasksDays.stamp(now)), .order("due_at"), .limit(limit),
      ])
  }

  /// `task_counts(tz)` in the reader's time zone.
  public func counts(zone: TimeZone) async throws -> TaskCounts {
    struct Params: Encodable { let tz: String }
    let rows: [TaskCounts] = try await db.rpc("task_counts", schema: .tasks, Params(tz: zone.identifier))
    return rows.first ?? TaskCounts()
  }

  /// `workload_counts()`.
  public func workload() async throws -> [TasksWorkload] {
    try await db.rpc("workload_counts", schema: .tasks, NoParams())
  }

  /// `getHolidays`: the company's holidays from a month ago to a little over a year ahead, by day.
  public func holidays(now: Date = Date(), calendar: Calendar = TasksWorkWeek.gregorian) async throws -> [TasksHoliday] {
    let from = calendar.date(byAdding: .day, value: -31, to: now) ?? now
    let to = calendar.date(byAdding: .day, value: 400, to: now) ?? now
    return try await db.select(
      "company_holidays", schema: .tasks,
      [
        .select("day,name"), .gte("day", TasksWorkWeek.isoDay(from, calendar: calendar)),
        .lte("day", TasksWorkWeek.isoDay(to, calendar: calendar)), .order("day"),
      ])
  }

  /// `project_health()`.
  public func projectHealth() async throws -> [TasksProjectHealth] {
    try await db.rpc("project_health", schema: .tasks, NoParams())
  }
}
