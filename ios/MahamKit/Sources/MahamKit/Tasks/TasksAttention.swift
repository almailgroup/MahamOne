import Foundation

/// Which projects somebody should look at, and why
/// (maham-tasks/src/lib/project-health.ts `needsAttention`): off track or at
/// risk by its owner's word, late work even when the owner says on track,
/// and open work with no update in two weeks, or ever. Everything else is
/// left out.
public struct TasksAttentionItem: Sendable, Equatable, Identifiable {
  public enum Reason: Sendable, Equatable {
    /// "off_track" or "at_risk".
    case status(String)
    case overdue(Int)
    /// Silent since the latest update (nil: never had one).
    case silent(since: Date?)
  }

  public var projectId: String
  public var name: String
  public var reasons: [Reason]
  public var latestStatus: String?
  public var latestBody: String?
  public var latestAt: Date?
  public var latestAuthor: String?
  public var openTasks: Int
  public var overdueTasks: Int

  public var id: String { projectId }

  /// Worst first: off track 3, at risk 2, late 1.
  var severity: Int {
    switch latestStatus {
    case "off_track": 3
    case "at_risk": 2
    default: overdueTasks > 0 ? 1 : 0
    }
  }
}

public enum TasksAttention {
  /// `STALE_AFTER_DAYS`.
  public static let staleAfterDays = 14

  public static func items(_ rows: [TasksProjectHealth], now: Date, staleDays: Int = staleAfterDays) -> [TasksAttentionItem] {
    var items: [TasksAttentionItem] = []
    for row in rows {
      var reasons: [TasksAttentionItem.Reason] = []
      if let status = row.latestStatus, status == "off_track" || status == "at_risk" {
        reasons.append(.status(status))
      }
      if row.overdueTasks > 0 { reasons.append(.overdue(row.overdueTasks)) }
      // Nothing open: nothing to report, however long it has been quiet.
      let quiet = row.latestAt.map { now.timeIntervalSince($0) > Double(staleDays) * 86_400 } ?? true
      if row.openTasks > 0 && quiet { reasons.append(.silent(since: row.latestAt)) }
      guard !reasons.isEmpty else { continue }
      items.append(
        TasksAttentionItem(
          projectId: row.projectId, name: row.name, reasons: reasons, latestStatus: row.latestStatus,
          latestBody: row.latestBody, latestAt: row.latestAt, latestAuthor: row.latestAuthor,
          openTasks: row.openTasks, overdueTasks: row.overdueTasks))
    }
    return items.sorted { a, b in
      if a.severity != b.severity { return a.severity > b.severity }
      if a.overdueTasks != b.overdueTasks { return a.overdueTasks > b.overdueTasks }
      return a.name.localizedCompare(b.name) == .orderedAscending
    }
  }

  /// Whole weeks since a date (`Math.floor(ms / week)`), for "No update in {n} weeks".
  public static func weeks(since date: Date, now: Date) -> Int {
    Int((now.timeIntervalSince(date) / (7 * 86_400)).rounded(.down))
  }
}
