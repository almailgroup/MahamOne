import Foundation

/// A label on tasks (`labels`): a name and one of six colours.
public struct TasksLabel: Codable, Sendable, Equatable, Identifiable, Hashable {
  public let id: String
  public var name: String
  public var colour: String

  /// `LABEL_COLOURS`, in order.
  public static let colours = ["slate", "blue", "green", "violet", "pink", "teal"]
  public static let maxName = 30
}

/// A task template (`task_templates`).
public struct TasksTemplate: Decodable, Sendable, Equatable, Identifiable {
  public let id: String
  public var name: String
  public var title: String
  public var description: String?
  public var priority: TaskPriority
  public var steps: [String]
  public var labelIds: [String]
  public var dueInWorkingDays: Int?

  enum CodingKeys: String, CodingKey {
    case id, name, title, description, priority, steps
    case labelIds = "label_ids"
    case dueInWorkingDays = "due_in_working_days"
  }
}

/// A run of holiday days with the same name (the Settings list).
public struct TasksHolidayRun: Sendable, Equatable, Identifiable {
  public var name: String
  public var from: String
  public var to: String
  public var days: Int
  public var id: String { from }
}

public enum TasksHolidays {
  /// `MAX_DAYS`.
  public static let maxDays = 14

  /// The days from `from` to `to`, at most 15 (enough to say "too long").
  public static func days(from: String, to: String) -> [String] {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    guard let start = parse(from, calendar), let end = parse(to, calendar) else { return [] }
    var days: [String] = []
    var cursor = start
    while cursor <= end && days.count <= maxDays {
      days.append(TasksWorkWeek.isoDay(cursor, calendar: calendar))
      cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? end.addingTimeInterval(1)
    }
    return days
  }

  /// Why a holiday can't be saved: the key of the words, or nil.
  public static func problem(name: String, from: String, to: String) -> String? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return "holiday.nameRequired" }
    if trimmed.utf16.count > 80 { return "holiday.nameTooLong" }
    if !ISODates.isISODate(from) || !ISODates.isISODate(to) { return "holiday.badDate" }
    if to < from { return "holiday.endBeforeStart" }
    if days(from: from, to: to).count > maxDays { return "holiday.tooLong" }
    return nil
  }

  /// Consecutive days with the same name that end on or after today, in order.
  public static func upcomingRuns(_ holidays: [TasksHoliday], today: String) -> [TasksHolidayRun] {
    var runs: [TasksHolidayRun] = []
    for holiday in holidays.sorted(by: { $0.day < $1.day }) {
      if var last = runs.last, last.name == holiday.name, days(from: last.to, to: holiday.day).count == 2 {
        last.to = holiday.day
        last.days += 1
        runs[runs.count - 1] = last
      } else {
        runs.append(TasksHolidayRun(name: holiday.name, from: holiday.day, to: holiday.day, days: 1))
      }
    }
    return runs.filter { $0.to >= today }
  }

  /// The year "Add the fixed national days" fills: this one until 26 February, else the next.
  public static func fixedYear(today: String) -> Int {
    let year = Int(today.prefix(4)) ?? 2026
    return String(today.dropFirst(5)) <= "02-26" ? year : year + 1
  }

  private static func parse(_ text: String, _ calendar: Calendar) -> Date? {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
  }
}

extension TasksRepository {
  // MARK: Holidays

  /// `addHoliday`: one row per day, replacing those days' names.
  public func addHoliday(name: String, from: String, to: String?) async throws -> Int {
    let last = (to?.isEmpty == false ? to! : from)
    if let problem = TasksHolidays.problem(name: name, from: from, to: last) { throw TasksActionError(problem) }
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let rows = TasksHolidays.days(from: from, to: last).map { ["day": $0, "name": trimmed] }
    try await db.upsert("company_holidays", schema: .tasks, rows, onConflict: "day")
    return rows.count
  }

  /// `removeHoliday`: every day of the run.
  public func removeHoliday(from: String, to: String) async throws {
    try await db.delete("company_holidays", schema: .tasks, where: [.gte("day", from), .lte("day", to)])
  }

  /// `addFixedNationalHolidays`.
  public func addFixedHolidays(year: Int, newYear: String, national: String, liberation: String) async throws {
    let rows = [
      ["day": "\(year)-01-01", "name": newYear], ["day": "\(year)-02-25", "name": national],
      ["day": "\(year)-02-26", "name": liberation],
    ]
    try await db.upsert("company_holidays", schema: .tasks, rows, onConflict: "day")
  }

  // MARK: Labels

  public func labels() async throws -> [TasksLabel] {
    try await db.select("labels", schema: .tasks, [.select("id,name,colour"), .order("name")])
  }

  public func addLabel(name: String, colour: String) async throws -> TasksLabel {
    let trimmed = try Self.labelName(name)
    do {
      let rows: [TasksLabel] = try await db.insert(
        "labels", schema: .tasks, ["name": trimmed, "colour": colour], returning: "id,name,colour")
      guard let label = rows.first else { throw TasksActionError("label.notAllowed") }
      return label
    } catch MahamError.server(_, let code, _) where code == "23505" {
      throw TasksActionError("label.exists")
    }
  }

  public func updateLabel(_ id: String, name: String, colour: String) async throws {
    let trimmed = try Self.labelName(name)
    struct Row: Decodable { let id: String }
    do {
      let rows: [Row] = try await db.update(
        "labels", schema: .tasks, ["name": trimmed, "colour": colour], where: [.eq("id", id)], returning: "id")
      if rows.isEmpty { throw TasksActionError("label.notAllowed") }
    } catch MahamError.server(_, let code, _) where code == "23505" {
      throw TasksActionError("label.exists")
    }
  }

  public func deleteLabel(_ id: String) async throws {
    let gone = try await db.deleteCounting("labels", schema: .tasks, where: [.eq("id", id)])
    if gone == 0 { throw TasksActionError("label.notAllowed") }
  }

  static func labelName(_ name: String) throws -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { throw TasksActionError("label.nameRequired") }
    if trimmed.utf16.count > TasksLabel.maxName { throw TasksActionError("label.nameTooLong") }
    return trimmed
  }

  // MARK: Templates

  /// `listTemplates`: by name; none when the table isn't there yet.
  public func templates() async throws -> [TasksTemplate] {
    do {
      return try await db.select("task_templates", schema: .tasks, [.select("*"), .order("name")])
    } catch MahamError.server(_, let code, _) where code == "PGRST205" || code == "42P01" {
      return []
    }
  }

  /// `updateTemplate`: its name (≤80) and how many working days after creation it falls due.
  public func updateTemplate(_ id: String, name: String, dueInWorkingDays: Int?) async throws {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { throw TasksActionError("template.nameRequired") }
    if trimmed.utf16.count > 80 { throw TasksActionError("template.nameTooLong") }
    struct Patch: Encodable {
      let name: String
      let due_in_working_days: Int?
      func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(due_in_working_days, forKey: .due_in_working_days)
      }
      enum CodingKeys: String, CodingKey { case name, due_in_working_days }
    }
    struct Row: Decodable { let id: String }
    let days = dueInWorkingDays.map { min(365, max(0, $0)) }
    let rows: [Row] = try await db.update(
      "task_templates", schema: .tasks, Patch(name: trimmed, due_in_working_days: days), where: [.eq("id", id)],
      returning: "id")
    if rows.isEmpty { throw TasksActionError("template.notAllowed") }
  }

  public func deleteTemplate(_ id: String) async throws {
    let gone = try await db.deleteCounting("task_templates", schema: .tasks, where: [.eq("id", id)])
    if gone == 0 { throw TasksActionError("template.notAllowed") }
  }

  /// `saveAsTemplate`: the task's title (the name, up to 80), description,
  /// priority and steps (up to 50, in order).
  public func saveAsTemplate(_ task: TaskItem, steps: [String], labelIds: [String] = []) async throws -> String {
    struct New: Encodable {
      let name: String
      let title: String
      let description: String?
      let priority: TaskPriority
      let steps: [String]
      let label_ids: [String]
    }
    let name = String(task.title.prefix(80))
    try await db.insert(
      "task_templates", schema: .tasks,
      New(
        name: name, title: task.title, description: task.description, priority: task.priority,
        steps: Array(steps.prefix(50)), label_ids: labelIds))
    return name
  }
}
