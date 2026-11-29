import Foundation

/// What the Updates page keeps of the feed (the `Feed` of
/// src/pages/notifications.tsx), without the screen: the changes loaded,
/// newest first, the older pages asked for, "Mark all as read", the
/// filters and the days.
///
/// The page asks `changeFeed(company:limit:)` when it opens and again
/// whenever `ChangeFeedStatus.latest` changes (`receiveNewest`), and
/// `changeFeed(company:before: oldest)` for "Show older changes"
/// (`receiveOlder`). "Mark all as read" calls `markChangesRead(company:
/// upto: status.latest)` (when `latest` isn't 0), then `markAllRead()`, then
/// asks for the status again. The Unread choice shows `status.unread` (when
/// it isn't 0) and "Mark all as read" shows while it is above 0.
public struct ChangeFeedList: Sendable, Hashable {
  /// The filter of All, Unread and Important.
  public enum Show: String, Sendable, Hashable, CaseIterable {
    case all, unread, important
  }

  /// The changes loaded, newest first; nil until the first page arrives.
  public private(set) var events: [ChangeFeedEvent]?
  /// The last page was full: there may be older changes.
  public private(set) var more = false

  public init(events: [ChangeFeedEvent]? = nil, more: Bool = false) {
    self.events = events
    self.more = more
  }

  /// The newest page arrived (nil: the server has no feed). Older pages
  /// already loaded stay below it.
  public mutating func receiveNewest(_ rows: [ChangeFeedEvent]?) {
    let fresh = rows ?? []
    let before = events ?? []
    if let oldest = fresh.last?.id {
      events = fresh + before.filter { $0.id < oldest }
    } else {
      events = fresh + before
    }
    more = (rows?.count ?? 0) == ChangeFeed.pageSize
  }

  /// The change to ask older ones before (`events.at(-1).id`); nil when
  /// there is none, and nothing is asked for.
  public var oldest: Int64? {
    guard let id = events?.last?.id, id != 0 else { return nil }
    return id
  }

  /// An older page arrived, asked for before `oldest`.
  public mutating func receiveOlder(_ rows: [ChangeFeedEvent]?, before oldest: Int64) {
    let rows = rows ?? []
    events = (events ?? []) + rows.filter { $0.id < oldest }
    more = rows.count == ChangeFeed.pageSize
  }

  /// Every change loaded is read now (after `markChangesRead`).
  public mutating func markAllRead() {
    events = events?.map { event in
      var read = event
      read.unread = false
      return read
    }
  }

  /// The changes shown with the filters ("" for every kind of change).
  public func shown(_ show: Show, kind: String) -> [ChangeFeedEvent] {
    (events ?? []).filter { event in
      let chosen: Bool
      switch show {
      case .all: chosen = true
      case .unread: chosen = event.unread
      case .important: chosen = event.important
      }
      return chosen && (kind.isEmpty || event.kind == kind)
    }
  }

  /// The kinds to choose from: each kind among the changes loaded, sorted.
  public var kinds: [String] { ChangeFeed.filterKinds(events ?? []) }

  /// The changes shown by day (`yyyy-MM-dd` on the device's calendar, ""
  /// for a time that isn't one), the newest first.
  public func days(_ show: Show, kind: String, zone: TimeZone = .current) -> [ChangeFeedDay] {
    var groups: [ChangeFeedDay] = []
    for event in shown(show, kind: kind) {
      let day = Format.moment(event.at).map { ISODates.string(from: $0, in: zone) } ?? ""
      if let last = groups.indices.last, groups[last].day == day {
        groups[last].events.append(event)
      } else {
        groups.append(ChangeFeedDay(day: day, events: [event]))
      }
    }
    return groups
  }

  /// `dayLabel(day)`: "Today", "Yesterday", or the day as `date` writes it ("" for none).
  public static func dayLabel(
    _ day: String, now: Date = Date(), zone: TimeZone = .current, date: (String) -> String
  ) -> ChangeWords {
    let today = ISODates.today(in: zone, now: now)
    if day == today { return .key("Today") }
    if day == ISODates.addDays(today, -1) { return .key("Yesterday") }
    return day.isEmpty ? .empty : .literal(date(day))
  }
}

/// A day of changes on the Updates page.
public struct ChangeFeedDay: Sendable, Hashable, Identifiable {
  /// `yyyy-MM-dd`, or "" for changes without a time.
  public var day: String
  public var events: [ChangeFeedEvent]
  public var id: String { day }

  public init(day: String, events: [ChangeFeedEvent]) {
    self.day = day
    self.events = events
  }
}
