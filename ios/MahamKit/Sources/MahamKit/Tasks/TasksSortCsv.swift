import Foundation

/// A list's sort (task-filters.ts `TaskSort`): a field, ascending or descending.
public struct TasksSort: Sendable, Equatable {
  public enum Key: String, CaseIterable, Sendable {
    case title, status, priority, due, project
    /// "sort.title".
    public var labelKey: String { "sort.\(rawValue)" }
  }

  public var key: Key
  public var ascending: Bool

  public init(_ key: Key, ascending: Bool = true) {
    self.key = key
    self.ascending = ascending
  }

  /// `nextSort`: a new field ascending, then descending, then none (board order).
  public static func next(_ current: TasksSort?, _ key: Key) -> TasksSort? {
    guard let current, current.key == key else { return TasksSort(key) }
    return current.ascending ? TasksSort(key, ascending: false) : nil
  }

  /// `sortTasks`: undated rows stay at the bottom whichever way the dated ones go.
  public func apply(_ tasks: [TaskItem], projectName: (String?) -> String = { _ in "" }) -> [TaskItem] {
    let status = Dictionary(uniqueKeysWithValues: TaskStatus.allCases.enumerated().map { ($1, $0) })
    let weight: [TaskPriority: Int] = [.low: 1, .medium: 2, .high: 3, .urgent: 4]
    func compare(_ a: TaskItem, _ b: TaskItem) -> Int {
      switch key {
      case .title:
        switch a.title.compare(b.title, options: [.caseInsensitive, .diacriticInsensitive]) {
        case .orderedAscending: return -1
        case .orderedDescending: return 1
        case .orderedSame: return 0
        }
      case .status: return (status[a.status] ?? 0) - (status[b.status] ?? 0)
      case .priority: return (weight[a.priority] ?? 0) - (weight[b.priority] ?? 0)
      case .project:
        switch projectName(a.projectId).localizedCompare(projectName(b.projectId)) {
        case .orderedAscending: return -1
        case .orderedDescending: return 1
        case .orderedSame: return 0
        }
      case .due:
        switch (a.dueAt, b.dueAt) {
        case (nil, nil): return 0
        case (nil, _): return 1
        case (_, nil): return -1
        case let (x?, y?): return x < y ? -1 : x > y ? 1 : 0
        }
      }
    }
    // A stable sort: equal rows keep their order.
    return tasks.enumerated().sorted { first, second in
      let a = first.element, b = second.element
      var order = compare(a, b)
      if !(key == .due && (a.dueAt == nil || b.dueAt == nil)) && !ascending { order = -order }
      return order != 0 ? order < 0 : first.offset < second.offset
    }.map(\.element)
  }
}

/// A list as a spreadsheet (maham-tasks/src/lib/csv.ts): a byte-order mark
/// for Excel, CRLF line ends, and cells quoted only where they must be.
public enum TasksCsv {
  /// `csvCell`.
  public static func cell(_ value: String) -> String {
    value.unicodeScalars.contains(where: { $0 == "\"" || $0 == "," || $0 == "\r" || $0 == "\n" })
      ? "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\"" : value
  }

  /// `tasksToCsv`: the header's words, then a row per task; the project
  /// column only when `projectName` is given.
  public static func tasks(
    _ tasks: [TaskItem], header: [String: String], status: (TaskStatus) -> String,
    priority: (TaskPriority) -> String, assignees: (TaskItem) -> [String], projectName: ((String?) -> String)?
  ) -> String {
    func stamp(_ date: Date?) -> String { date.map(TasksDays.stamp) ?? "" }
    let head =
      [header["title"] ?? "Title"] + (projectName == nil ? [] : [header["project"] ?? "Project"])
      + ["status", "priority", "due", "assignees", "created", "description"].map { header[$0] ?? $0 }
    let rows = tasks.map { task in
      [task.title] + (projectName.map { [$0(task.projectId)] } ?? [])
        + [
          status(task.status), priority(task.priority), stamp(task.dueAt), assignees(task).joined(separator: "; "),
          stamp(task.createdAt), task.description ?? "",
        ]
    }
    return "\u{FEFF}" + ([head] + rows).map { $0.map(cell).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
  }

  /// `csvFilename`: "overdue-tasks-2026-11-29.csv".
  public static func filename(_ scope: String, now: Date = Date()) -> String {
    let lowered = scope.lowercased()
    var slug = ""
    var dash = false
    for char in lowered {
      if char.isASCII && (char.isLetter || char.isNumber) {
        slug.append(char)
        dash = false
      } else if !dash && !slug.isEmpty {
        slug.append("-")
        dash = true
      }
    }
    while slug.hasSuffix("-") { slug.removeLast() }
    return "\(slug.isEmpty ? "tasks" : slug)-\(String(TasksDays.stamp(now).prefix(10))).csv"
  }
}

/// The filter bar of a project's or the General list (`TaskListFilters`,
/// `matchesFilters` in task-filters.ts): status, priority, who it is
/// assigned to (or nobody), a label, and words in the title or description.
public struct TasksListFilters: Sendable, Equatable {
  /// What "nobody" is in `assignee`.
  public static let unassigned = "unassigned"

  public var query = ""
  public var status: TaskStatus?
  public var priority: TaskPriority?
  /// A person's id, `unassigned`, or nil for anyone.
  public var assignee: String?
  public var label: String?

  public init(
    query: String = "", status: TaskStatus? = nil, priority: TaskPriority? = nil, assignee: String? = nil,
    label: String? = nil
  ) {
    self.query = query
    self.status = status
    self.priority = priority
    self.assignee = assignee
    self.label = label
  }

  /// `filtersActive`.
  public var isActive: Bool {
    !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || status != nil || priority != nil
      || assignee != nil || label != nil
  }

  /// `matchesFilters`.
  public func matches(_ task: TaskItem) -> Bool {
    if let status, task.status != status { return false }
    if let priority, task.priority != priority { return false }
    if assignee == Self.unassigned {
      if !task.assigneeIds.isEmpty { return false }
    } else if let assignee, !task.assigneeIds.contains(assignee) {
      return false
    }
    if let label, !task.labelIds.contains(label) { return false }
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if !needle.isEmpty {
      let haystack = "\(task.title) \(task.description ?? "")".lowercased()
      if !haystack.contains(needle) { return false }
    }
    return true
  }
}
