import Foundation

/// The last answers the app had, kept on the iPhone so a screen opens at once
/// and still shows something offline. The app and its widgets each keep
/// their own.
public struct DiskCache: Sendable {
  public let directory: URL

  public init(directory: URL) {
    self.directory = directory
  }

  public func save<Value: Encodable>(_ value: Value, as key: String) {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let data = try MahamJSON.encoder().encode(value)
      try data.write(to: url(key), options: [.atomic])
    } catch {
      // A cache that couldn't be written is only a slower next start.
    }
  }

  public func load<Value: Decodable>(_ type: Value.Type, as key: String) -> Value? {
    guard let data = try? Data(contentsOf: url(key)) else { return nil }
    return try? MahamJSON.decoder().decode(type, from: data)
  }

  public func remove(_ key: String) {
    try? FileManager.default.removeItem(at: url(key))
  }

  /// Every answer kept under a key that starts with `prefix`: what earlier
  /// versions kept under keys no longer used (`company-<id>`). Only the
  /// cache's own files go, never a folder next to them (as `clear`).
  public func remove(keysStartingWith prefix: String) {
    let manager = FileManager.default
    let start = Self.fileName(prefix)
    for name in (try? manager.contentsOfDirectory(atPath: directory.path)) ?? []
    where name.hasPrefix(start) && name.hasSuffix(".json") {
      let url = directory.appendingPathComponent(name)
      var folder: ObjCBool = false
      guard manager.fileExists(atPath: url.path, isDirectory: &folder), !folder.boolValue else { continue }
      try? manager.removeItem(at: url)
    }
  }

  /// Everything the cache wrote, on signing out: nothing of the account
  /// stays behind. Only its own files go, never a folder next to them: the
  /// app's cache folder is also where earlier versions kept the companies'
  /// copies (`mirrors`), and one still there may hold changes not sent yet.
  public func clear() {
    let manager = FileManager.default
    for name in (try? manager.contentsOfDirectory(atPath: directory.path)) ?? [] {
      let url = directory.appendingPathComponent(name)
      var folder: ObjCBool = false
      guard manager.fileExists(atPath: url.path, isDirectory: &folder), !folder.boolValue else { continue }
      try? manager.removeItem(at: url)
    }
  }

  private func url(_ key: String) -> URL {
    directory.appendingPathComponent(Self.fileName(key) + ".json")
  }

  /// A key as its file is named: letters, digits and "-" kept, "_" for the rest.
  private static func fileName(_ key: String) -> String {
    String(key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
  }
}

/// What the widgets show: written by the app after each refresh, and by the
/// widgets themselves when they fetch.
public struct TodaySnapshot: Codable, Sendable, Equatable {
  public struct Item: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var dueAt: Date?
    public var priority: TaskPriority
    public var overdue: Bool

    public init(_ task: TaskItem, now: Date) {
      id = task.id
      title = task.title
      dueAt = task.dueAt
      priority = task.priority
      overdue = task.isOverdue(now: now)
    }
  }

  public var updatedAt: Date
  public var items: [Item]
  public var overdueCount: Int
  public var todayCount: Int
  public var doneTodayCount: Int
  public var signedIn: Bool
  /// Whose day it is: a saved day is shown only while the same person is signed in (several
  /// people can use one iPhone). None on a day saved before this was kept: never shown again.
  public var userId: String?

  public init(plan: DayPlan, now: Date = Date(), signedIn: Bool = true, userId: String? = nil) {
    updatedAt = now
    items = plan.focus.prefix(8).map { Item($0, now: now) }
    overdueCount = plan.overdue.count
    todayCount = plan.today.count
    doneTodayCount = plan.doneToday.count
    self.signedIn = signedIn
    self.userId = userId
  }

  /// This day, for `userId` (the person signed in now, nil when nobody is): it when it is theirs.
  public func belongs(to userId: String?) -> Bool {
    signedIn && userId != nil && self.userId == userId
  }

  public static let signedOut = TodaySnapshot(
    plan: DayPlan(tasks: []), now: Date(timeIntervalSince1970: 0), signedIn: false)

  public static let cacheKey = "today-snapshot"
}
