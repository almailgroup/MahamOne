import Foundation

/// A file kept in Storage for a company (`StoredFile`).
public struct StoredFile: Sendable, Equatable {
  public var path: String
  /// When Storage made it, as it says it ("2026-11-30T10:00:00.000Z"); nil when it doesn't.
  public var createdAt: String?

  public init(path: String, createdAt: String? = nil) {
    self.path = path
    self.createdAt = createdAt
  }
}

/// Removes a company's files from Storage, for the sync engine (the Storage
/// calls of src/cloud/supabase-api.ts the web's sync uses). In the app it is
/// `StorageFiles`; in tests a fake.
public protocol FileRemover: Sendable {
  /// `removeFiles(paths)`: the paths Storage removed. What its rules hide
  /// from the person is skipped without an error.
  func removeFiles(_ paths: [String]) async throws -> [String]
  /// `storedFiles(companyId, paths)`: those of `paths` still stored; nil on
  /// a server without stored_files.
  func storedFiles(company: String, paths: [String]) async throws -> [String]?
  /// `listFiles(companyId)`: every file kept for the company that the person may see.
  func listFiles(company: String) async throws -> [StoredFile]
}

/// The files of deleted attachments (src/cloud/sync.ts, Files): a removal
/// that fails waits in the mirror's file queue and is tried again at each
/// sync; one that still removes nothing after a few tries is shown as a
/// problem (Settings → Cloud and sync) until the person tries it again.
extension SyncEngine {
  /// `FILE_ATTEMPTS`.
  static let fileAttempts = 5
  /// `ORPHAN_AGE_MS`: a file this young may belong to a record still on its way.
  static let orphanAge: TimeInterval = 60 * 60

  /// `removeAndCheck(companyId, paths)`: removes files and returns those
  /// still stored afterwards. Storage skips what its rules hide without an
  /// error, so what wasn't removed is checked: with the server
  /// (stored_files), or, on an older server, against the files this person
  /// can see.
  static func removeAndCheck(companyId: String, paths: [String], files: any FileRemover) async throws -> [String] {
    let removed = Set(try await files.removeFiles(paths))
    let rest = paths.filter { !removed.contains($0) }
    if rest.isEmpty { return [] }
    let still: Set<String>
    if let stored = try await files.storedFiles(company: companyId, paths: rest) {
      still = Set(stored)
    } else {
      still = Set(try await files.listFiles(company: companyId).map(\.path))
    }
    return rest.filter { still.contains($0) }
  }

  /// `processFileQueue(ctx)` for this company: tries the file removals
  /// waiting in the queue, this account's only (a removal waits for the
  /// account that deleted the record). Nothing is tried without a way to
  /// reach Storage (`SyncConfiguration.files`): the queue waits.
  func processFileQueue(only paths: Set<String>? = nil) async throws {
    guard let files = config.files else { return }
    let userId = self.userId
    let tasks = Array(
      mirror.fileQueue.filter { task in
        !task.failed && (task.userId.map { $0.isEmpty || $0 == userId } ?? true)
          && (paths.map { $0.contains(task.path) } ?? true)
      }.prefix(100))
    if tasks.isEmpty { return }
    var left: Set<String>
    var code = CloudErrorCode.permission
    var retryable = false
    do {
      left = Set(try await Self.removeAndCheck(companyId: companyId, paths: tasks.map(\.path), files: files))
    } catch {
      let e = CloudError.from(error)
      if e.code == .notMember {
        // Not in the company any more: its owner's clean-up takes care of them.
        try mirror.write { tx in tx.deleteFiles(tasks.map(\.seq)) }
        return
      }
      left = Set(tasks.map(\.path))
      code = e.code
      retryable = e.retryable
    }
    let done = tasks.filter { !left.contains($0.path) }.map(\.seq)
    let again = Set(tasks.filter { left.contains($0.path) }.map(\.seq))
    try mirror.write { tx in
      tx.deleteFiles(done)
      for var task in tx.fileQueue where again.contains(task.seq) {
        task.attempts += 1
        task.lastError = code.rawValue
        if !retryable && task.attempts >= Self.fileAttempts { task.failed = true }
        tx.updateFile(task)
      }
    }
  }

  /// `retryFileRemovals(companyId)`: the company's failed file removals are
  /// tried again at the next sync.
  public func retryFileRemovals() throws {
    try mirror.write { tx in
      for var task in tx.fileQueue {
        task.failed = false
        task.attempts = 0
        tx.updateFile(task)
      }
    }
  }

  /// `cleanupFiles(companyId, ctx)`: removes the files in the company's
  /// folder that no attachment uses any more (owners only; the cloud keeps
  /// the others' hands off). Returns how many were removed.
  public func cleanupFiles() async throws -> Int {
    guard let files = config.files else { throw CloudError(.server, "Storage can't be reached from this device.") }
    return try await Self.cleanupFiles(companyId: companyId, api: api, files: files, now: config.now())
  }

  static func cleanupFiles(companyId: String, api: any CloudAPI, files: any FileRemover, now: Date) async throws -> Int {
    do {
      let stored = try await files.listFiles(company: companyId)
      var used = Set<String>()
      var after: RecordKey?
      while true {
        let page = try await api.recordIds(company: companyId, after: after, limit: idPage, table: "attachments")
        for key in page { used.insert(CloudFiles.path(companyId: companyId, attachmentId: key.id)) }
        if page.count < idPage { break }
        after = page.last
      }
      let cutoff = now.addingTimeInterval(-orphanAge)
      let orphans = stored.filter { !used.contains($0.path) }.filter { file in
        // As `Date.parse(createdAt) < cutoff`: a date that can't be read is never old.
        guard let createdAt = file.createdAt, !createdAt.isEmpty else { return true }
        return Format.moment(createdAt).map { $0 < cutoff } ?? false
      }.map(\.path)
      var removed = 0
      var start = 0
      while start < orphans.count {
        removed += try await files.removeFiles(Array(orphans[start..<min(start + 100, orphans.count)])).count
        start += 100
      }
      return removed
    } catch {
      throw CloudError.from(error)
    }
  }
}
