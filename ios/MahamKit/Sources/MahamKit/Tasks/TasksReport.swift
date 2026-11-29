import Foundation

/// The Reports page (maham-tasks/src/lib/report.ts and `work_report`).
public enum TasksReportPeriod: String, CaseIterable, Sendable, Identifiable {
  case fourWeeks = "4w"
  case twelveWeeks = "12w"
  case year

  public var id: String { rawValue }
  /// "reports.period.4w".
  public var key: String { "reports.period.\(rawValue)" }
}

/// The days a report covers, in the office's time zone (Kuwait).
public struct TasksReportRange: Sendable, Equatable {
  public var period: TasksReportPeriod
  public var first: String
  public var last: String
  /// "week" or "month".
  public var grain: String

  /// `reportRange`: the last 4 or 12 weeks (28 or 84 days) by week, or this year by month.
  public init(_ period: TasksReportPeriod, now: Date = Date()) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Kuwait")!
    let today = TasksWorkWeek.isoDay(now, calendar: calendar)
    func before(_ days: Int) -> String {
      TasksWorkWeek.isoDay(calendar.date(byAdding: .day, value: -days, to: now) ?? now, calendar: calendar)
    }
    self.period = period
    last = today
    switch period {
    case .fourWeeks:
      first = before(27)
      grain = "week"
    case .twelveWeeks:
      first = before(83)
      grain = "week"
    case .year:
      first = "\(today.prefix(4))-01-01"
      grain = "month"
    }
  }
}

/// `WorkReport`: what `work_report` answers.
public struct TasksWorkReport: Decodable, Sendable, Equatable {
  public struct Bucket: Decodable, Sendable, Equatable {
    public var starts: String
    public var added: Int
    public var finished: Int
  }

  public struct Person: Decodable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var open: Int
    public var overdue: Int
  }

  public struct Project: Decodable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var total: Int
    public var done: Int
    public var overdue: Int
  }

  public var finished: Int
  public var finishedBefore: Int
  public var added: Int
  public var addedBefore: Int
  public var onTime: Int
  public var withDue: Int
  public var onTimeBefore: Int
  public var withDueBefore: Int
  public var overdueNow: Int
  public var buckets: [Bucket]
  public var people: [Person]
  public var projects: [Project]

  /// `onTimeRate`: a whole percentage, or nil with nothing that had a due date.
  public static func onTimeRate(_ onTime: Int, _ withDue: Int) -> Int? {
    withDue == 0 ? nil : Int((Double(onTime) / Double(withDue) * 100).rounded())
  }

  /// `niceMax`: an axis topped at a clean number.
  public static func niceMax(_ value: Double) -> Double {
    if value <= 4 { return 4 }
    let power = pow(10, floor(log10(value)))
    for step in [1, 2, 2.5, 5, 10] where step * power >= value { return step * power }
    return 10 * power
  }
}

extension TasksRepository {
  /// `getWorkReport`: nil when the database doesn't have the report yet.
  public func workReport(_ range: TasksReportRange) async throws -> TasksWorkReport? {
    struct Params: Encodable {
      let first_day: String
      let last_day: String
      let grain: String
    }
    do {
      return try await db.rpc(
        "work_report", schema: .tasks, Params(first_day: range.first, last_day: range.last, grain: range.grain))
    } catch MahamError.server(_, let code, _) where code == "PGRST202" || code == "42883" {
      return nil
    }
  }
}
