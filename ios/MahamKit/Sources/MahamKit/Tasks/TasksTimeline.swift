import Foundation

/// A date a project has promised (`project_milestones`).
public struct TasksMilestone: Decodable, Sendable, Equatable, Identifiable {
  public let id: String
  public var projectId: String
  public var title: String
  /// Its day, "2026-11-05": a date, not an instant.
  public var dueOn: String
  /// When it was marked reached, by hand.
  public var doneAt: Date?

  public init(id: String, projectId: String, title: String, dueOn: String, doneAt: Date? = nil) {
    self.id = id
    self.projectId = projectId
    self.title = title
    self.dueOn = dueOn
    self.doneAt = doneAt
  }

  enum CodingKeys: String, CodingKey {
    case id, title
    case projectId = "project_id"
    case dueOn = "due_on"
    case doneAt = "done_at"
  }
}

/// Where a milestone stands today.
public enum TasksMilestoneState: String, Sendable, Equatable {
  case reached, late, due
}

/// A project laid out against the calendar (maham-tasks/src/lib/timeline.ts).
///
/// Days are calendar days in the office ("2026-11-05"), because a milestone
/// is a date and "is it late" is asked in Kuwait. Places are fractions of
/// the range, 0 at its start and 1 at its end, so nothing here knows about
/// points or which way the page reads.
public enum TasksTimeline {
  /// The office's time zone (`COMPANY_TIME_ZONE`).
  public static let officeZone = TimeZone(identifier: "Asia/Kuwait")!
  /// Sunday (`FIRST_DAY_OF_WEEK`), as 0 to 6 from Sunday.
  static let firstDayOfWeek = 0
  /// Up to sixteen weeks reads week by week; anything longer, month by month.
  static let weeklyUpToDays = 16 * 7

  public struct Point: Sendable, Equatable {
    public let task: TaskItem
    public let day: String
    /// The centre of its day.
    public let at: Double
    public let overdue: Bool
  }

  public struct Lane: Sendable, Equatable {
    /// nil for the lane of dated work under no milestone.
    public let milestone: TasksMilestone?
    public let state: TasksMilestoneState?
    /// Days from today to the milestone: negative once it has passed.
    public let daysLeft: Int?
    /// The stretch from its earliest task to its date.
    public let from: Double
    public let to: Double
    public let points: [Point]
  }

  public struct Tick: Sendable, Equatable {
    public let day: String
    public let at: Double
  }

  public enum Grain: Sendable, Equatable { case week, month }

  public struct Layout: Sendable, Equatable {
    public let first: String
    public let last: String
    /// How many days it covers, both ends included.
    public let days: Int
    public let grain: Grain
    public let ticks: [Tick]
    public let today: Double
    public let lanes: [Lane]
  }

  private static let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()

  /// Days since 1970-01-01 for a "YYYY-MM-DD" day.
  public static func dayNumber(_ day: String) -> Int {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3,
      let date = utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    else { return 0 }
    return Int((date.timeIntervalSince1970 / 86_400).rounded())
  }

  public static func day(fromNumber n: Int) -> String {
    let parts = utc.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(n) * 86_400))
    return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
  }

  /// The office's calendar day for an instant (`officeDay`).
  public static func officeDay(_ date: Date, zone: TimeZone = officeZone) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
  }

  /// A "YYYY-MM-DD" day as noon UTC, for showing it in any zone without it slipping.
  public static func noon(_ day: String) -> Date {
    Date(timeIntervalSince1970: Double(dayNumber(day)) * 86_400 + 12 * 3600)
  }

  /// Where a milestone stands today, and how many days away it is (`milestoneState`).
  public static func state(of milestone: TasksMilestone, today: String) -> (state: TasksMilestoneState, daysLeft: Int) {
    let daysLeft = dayNumber(milestone.dueOn) - dayNumber(today)
    if milestone.doneAt != nil { return (.reached, daysLeft) }
    return (daysLeft < 0 ? .late : .due, daysLeft)
  }

  /// In the order they fall due; the same day, by name (`sortMilestones`).
  public static func sorted(_ milestones: [TasksMilestone]) -> [TasksMilestone] {
    milestones.sorted { a, b in a.dueOn != b.dueOn ? a.dueOn < b.dueOn : a.title < b.title }
  }

  /// How much of a milestone's work is done, from every task under it (`milestoneProgress`).
  public static func progress(_ milestoneId: String, tasks: [TaskItem]) -> (done: Int, total: Int) {
    let under = tasks.filter { $0.milestoneId == milestoneId }
    return (under.filter { $0.status == .done }.count, under.count)
  }

  /// Open work under no milestone of the project (the "Not under a milestone" box).
  public static func loose(_ tasks: [TaskItem], milestones: [TasksMilestone]) -> [TaskItem] {
    let known = Set(milestones.map(\.id))
    return tasks.filter { $0.status != .done && !($0.milestoneId.map(known.contains) ?? false) }
  }

  /// A milestone's tasks, open first, then by when they are due.
  public static func ordered(_ tasks: [TaskItem]) -> [TaskItem] {
    tasks.sorted { a, b in
      let x = a.status == .done, y = b.status == .done
      if x != y { return !x }
      return (a.dueAt ?? .distantFuture) < (b.dueAt ?? .distantFuture)
    }
  }

  /// `layoutTimeline`: the range runs from the week of the earliest thing on
  /// it (today included) to the end of the week of the latest, and at least
  /// a fortnight past today. Done work outside every milestone is history,
  /// not plan, and is left off.
  public static func layout(
    milestones: [TasksMilestone], tasks: [TaskItem], now: Date = Date(), zone: TimeZone = officeZone
  ) -> Layout {
    let today = officeDay(now, zone: zone)
    let known = Set(milestones.map(\.id))
    let dated: [(task: TaskItem, day: String)] = tasks.compactMap { task in
      task.dueAt.map { (task, officeDay($0, zone: zone)) }
    }
    func underKnown(_ task: TaskItem) -> Bool { task.milestoneId.map(known.contains) ?? false }

    let todayNumber = dayNumber(today)
    var days = [todayNumber, todayNumber + 13]
    days += milestones.map { dayNumber($0.dueOn) }
    days += dated.filter { underKnown($0.task) || $0.task.status != .done }.map { dayNumber($0.day) }

    // 1970-01-01 was a Thursday.
    func weekday(_ n: Int) -> Int { ((n + 4) % 7 + 7) % 7 }
    let lowest = days.min() ?? todayNumber
    let highest = days.max() ?? todayNumber
    let start = lowest - ((weekday(lowest) - firstDayOfWeek + 7) % 7)
    let end = highest + ((firstDayOfWeek + 6 - weekday(highest) + 7) % 7)
    let span = end - start + 1
    func at(_ day: String) -> Double { (Double(dayNumber(day) - start) + 0.5) / Double(span) }

    let grain: Grain = span <= weeklyUpToDays ? .week : .month
    var ticks: [Tick] = []
    for n in start...end {
      let day = day(fromNumber: n)
      if grain == .week ? weekday(n) == firstDayOfWeek : day.hasSuffix("-01") {
        ticks.append(Tick(day: day, at: Double(n - start) / Double(span)))
      }
    }

    func point(_ item: (task: TaskItem, day: String)) -> Point {
      Point(
        task: item.task, day: item.day, at: at(item.day),
        overdue: item.task.status != .done && (item.task.dueAt ?? .distantFuture) < now)
    }

    var lanes: [Lane] = sorted(milestones).map { milestone in
      let points = dated.filter { $0.task.milestoneId == milestone.id }.map(point).sorted { $0.at < $1.at }
      let to = at(milestone.dueOn)
      let (state, daysLeft) = state(of: milestone, today: today)
      return Lane(
        milestone: milestone, state: state, daysLeft: daysLeft,
        from: min(to, points.map(\.at).min() ?? to), to: to, points: points)
    }
    let loose = dated.filter { !underKnown($0.task) && $0.task.status != .done }.map(point).sorted { $0.at < $1.at }
    if let first = loose.first, let last = loose.last {
      lanes.append(Lane(milestone: nil, state: nil, daysLeft: nil, from: first.at, to: last.at, points: loose))
    }

    return Layout(
      first: day(fromNumber: start), last: day(fromNumber: end), days: span, grain: grain, ticks: ticks,
      today: at(today), lanes: lanes)
  }

  /// `milestoneSchema`: a name of 1 to 120 characters and a real day.
  public static func checked(title: String, dueOn: String) throws -> (title: String, dueOn: String) {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if name.isEmpty { throw TasksActionError("milestone.titleNeeded") }
    if name.utf16.count > 120 { throw TasksActionError("milestone.titleTooLong") }
    let parts = dueOn.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
      parts.allSatisfy({ $0.allSatisfy(\.isASCII) && Int($0) != nil }),
      day(fromNumber: dayNumber(dueOn)) == dueOn
    else { throw TasksActionError("milestone.dateNeeded") }
    return (name, dueOn)
  }
}

/// The messages Maham Tasks' database raises itself, each with its words
/// (`RAISED_BY_SQL`), so they read in the person's language.
public enum TasksRaised {
  public static let keys: [String: String] = [
    "Only a manager or admin can mark a task done. Move it to In Review instead.": "kanban.doneGate",
    "Only a manager or admin can reopen a completed task.": "kanban.reopenGate",
    "Cannot remove the last admin. Promote another member first.": "db.lastAdmin",
    "Only an admin can change a profile role": "db.roleAdminOnly",
    "Only an admin can change a job position": "db.positionAdminOnly",
    "Only a manager or admin can change task details. You can update the status and add comments or files.":
      "db.detailsManagerOnly",
    "That milestone belongs to another project.": "milestone.otherProject",
    "A milestone stays in its project.": "milestone.staysInProject",
  ]

  /// The words for a message the database raised, if it is one of these.
  public static func key(for error: Error) -> String? {
    guard case .server(_, _, let message) = error as? MahamError else { return nil }
    return keys[message]
  }
}

extension TasksRepository {
  /// A project's milestones in the order they fall due; nil when the
  /// database has none yet (`listMilestones`).
  public func milestones(projectId: String) async throws -> [TasksMilestone]? {
    do {
      let rows: [TasksMilestone] = try await db.select(
        "project_milestones", schema: .tasks,
        [.select("id,project_id,title,due_on,done_at"), .eq("project_id", projectId), .order("due_on")])
      return rows
    } catch MahamError.server(_, let code, _) where code == "PGRST205" || code == "42P01" {
      return nil
    }
  }

  /// `createMilestone`.
  @discardableResult
  public func createMilestone(projectId: String, title: String, dueOn: String) async throws -> TasksMilestone {
    let checked = try TasksTimeline.checked(title: title, dueOn: dueOn)
    let rows: [TasksMilestone] = try await db.insert(
      "project_milestones", schema: .tasks,
      [["project_id": projectId, "title": checked.title, "due_on": checked.dueOn]],
      returning: "id,project_id,title,due_on,done_at")
    guard let made = rows.first else { throw TasksActionError("db.noPermission") }
    return made
  }

  /// `updateMilestone`: its name and date. Nothing changed means refused.
  public func updateMilestone(_ id: String, title: String, dueOn: String) async throws {
    let checked = try TasksTimeline.checked(title: title, dueOn: dueOn)
    let rows: [TasksMilestone] = try await db.update(
      "project_milestones", schema: .tasks, ["title": checked.title, "due_on": checked.dueOn],
      where: [.eq("id", id)], returning: "id,project_id,title,due_on,done_at")
    if rows.isEmpty { throw TasksActionError("db.noPermission") }
  }

  /// `setMilestoneReached`.
  public func setMilestoneReached(_ id: String, reached: Bool, now: Date = Date()) async throws {
    struct Change: Encodable {
      let done_at: Date?
      func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(done_at, forKey: .done_at)
      }
      enum Key: String, CodingKey { case done_at }
    }
    let rows: [TasksMilestone] = try await db.update(
      "project_milestones", schema: .tasks, Change(done_at: reached ? now : nil),
      where: [.eq("id", id)], returning: "id,project_id,title,due_on,done_at")
    if rows.isEmpty { throw TasksActionError("db.noPermission") }
  }

  /// `deleteMilestone`: its tasks stay, under no milestone.
  public func deleteMilestone(_ id: String) async throws {
    let gone = try await db.deleteCounting("project_milestones", schema: .tasks, where: [.eq("id", id)])
    if gone == 0 { throw TasksActionError("db.noPermission") }
  }
}
