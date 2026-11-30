import Foundation
import Synchronization
import Testing

@testable import MahamKit

/// Storage in memory: the files kept, those the person's rules hide from
/// them (removing them removes nothing), and failures to give.
final class FakeStorage: FileRemover, Sendable {
  struct State: Sendable {
    /// Path → when it was made.
    var files: [String: String?] = [:]
    var hidden: Set<String> = []
    var failures: [CloudError] = []
    /// A server without stored_files.
    var legacy = false
    var removals: [[String]] = []
  }

  let state = Mutex(State())

  func add(_ path: String, createdAt: String? = nil, hidden: Bool = false) {
    state.withLock { s in
      s.files[path] = .some(createdAt)
      if hidden { s.hidden.insert(path) }
    }
  }

  var paths: Set<String> { state.withLock { Set($0.files.keys) } }

  func removeFiles(_ paths: [String]) async throws -> [String] {
    try state.withLock { s in
      s.removals.append(paths)
      if !s.failures.isEmpty { throw s.failures.removeFirst() }
      let removed = paths.filter { s.files[$0] != nil && !s.hidden.contains($0) }
      for path in removed { s.files[path] = nil }
      return removed
    }
  }

  func storedFiles(company: String, paths: [String]) async throws -> [String]? {
    state.withLock { s in s.legacy ? nil : paths.filter { s.files[$0] != nil } }
  }

  func listFiles(company: String) async throws -> [StoredFile] {
    state.withLock { s in
      s.files.keys.sorted().filter { $0.hasPrefix("\(company)/") && !s.hidden.contains($0) }.map {
        StoredFile(path: $0, createdAt: s.files[$0] ?? nil)
      }
    }
  }
}

@Suite("Sync: files of deleted records")
struct SyncFilesTests {
  func engine(_ cloud: FakeCloud, _ storage: FakeStorage, now: TestNow = TestNow()) async throws -> SyncEngine {
    var configuration = SyncConfiguration()
    configuration.writableKinds = ["attachments"]
    configuration.files = storage
    configuration.now = { now.date }
    return try await downloadedEngine(cloud, configuration: configuration)
  }

  func queue(_ engine: SyncEngine, _ paths: [String], user: String? = OWNER) throws {
    try engine.mirror.write { tx in
      for path in paths { tx.addFile(path: path, at: Date(), attempts: 0, lastError: nil, userId: user) }
    }
  }

  @Test("an attachment deleted here has its file removed at the next sync")
  func removes() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let storage = FakeStorage()
    storage.add("co-1/a-inv")
    let engine = try await engine(cloud, storage)
    try await engine.perform(group: [.delete(table: "attachments", id: "a-inv")])
    try await engine.sync()
    #expect(cloud.record(CO, "attachments", "a-inv") == nil)
    #expect(engine.mirror.fileQueue.map(\.path) == ["co-1/a-inv"])
    try await engine.sync()
    #expect(engine.mirror.fileQueue.isEmpty)
    #expect(storage.paths.isEmpty)
  }

  @Test("a removal that removes nothing is tried five times, then shown until it is tried again")
  func failing() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let storage = FakeStorage()
    storage.add("co-1/hidden", hidden: true)
    storage.add("co-1/gone")
    let engine = try await engine(cloud, storage)
    try queue(engine, ["co-1/hidden", "co-1/gone"])
    try await engine.sync()
    #expect(engine.mirror.fileQueue.map(\.path) == ["co-1/hidden"])
    #expect(engine.mirror.fileQueue.first?.lastError == "permission")
    for _ in 0..<4 { try await engine.sync() }
    let task = try #require(engine.mirror.fileQueue.first)
    #expect(task.attempts == 5)
    #expect(task.failed)
    #expect(SyncProblems.failedFileRemovals(engine.mirror.fileQueue).count == 1)
    // Not tried again by itself.
    let tries = storage.state.withLock { $0.removals.count }
    try await engine.sync()
    #expect(storage.state.withLock { $0.removals.count } == tries)
    // "Try again".
    try await engine.retryFileRemovals()
    #expect(engine.mirror.fileQueue.first?.failed == false)
    #expect(engine.mirror.fileQueue.first?.attempts == 0)
    storage.state.withLock { $0.hidden = [] }
    try await engine.sync()
    #expect(engine.mirror.fileQueue.isEmpty)
  }

  @Test("an older server is asked for the files the person sees instead")
  func legacyServer() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let storage = FakeStorage()
    storage.state.withLock { $0.legacy = true }
    storage.add("co-1/hidden", hidden: true)
    let engine = try await engine(cloud, storage)
    try queue(engine, ["co-1/hidden"])
    try await engine.sync()
    // Out of sight: counted as gone, as on the web.
    #expect(engine.mirror.fileQueue.isEmpty)
  }

  @Test("while Storage can't be reached removals wait, never shown as failed; a former member's are dropped")
  func errors() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let storage = FakeStorage()
    storage.add("co-1/a")
    let engine = try await engine(cloud, storage)
    try queue(engine, ["co-1/a", "co-1/theirs"])
    try engine.mirror.write { tx in
      // Another account's removal waits for that account.
      if var task = tx.fileQueue.last {
        task.userId = STAFF
        tx.updateFile(task)
      }
    }
    storage.state.withLock { $0.failures = Array(repeating: CloudError(.offline, "Failed to fetch"), count: 6) }
    for _ in 0..<6 { try await engine.sync() }
    let mine = try #require(engine.mirror.fileQueue.first { $0.path == "co-1/a" })
    #expect(mine.attempts == 6)
    #expect(!mine.failed)
    #expect(mine.lastError == "offline")
    #expect(storage.state.withLock { $0.removals.allSatisfy { $0 == ["co-1/a"] } })
    storage.state.withLock { $0.failures = [CloudError(.notMember, "almail:not_member")] }
    try await engine.sync()
    #expect(engine.mirror.fileQueue.map(\.path) == ["co-1/theirs"])
  }

  @Test("Clean up files removes the files no attachment uses, an hour old or more")
  func cleanup() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let now = TestNow()
    let storage = FakeStorage()
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    storage.add("co-1/a-inv", createdAt: iso.string(from: now.date.addingTimeInterval(-86_400)))
    storage.add("co-1/a-emp", createdAt: iso.string(from: now.date.addingTimeInterval(-86_400)))
    storage.add("co-1/old", createdAt: iso.string(from: now.date.addingTimeInterval(-7_200)))
    storage.add("co-1/young", createdAt: iso.string(from: now.date.addingTimeInterval(-600)))
    storage.add("co-1/undated")
    storage.add("co-1/unreadable", createdAt: "soon")
    let engine = try await engine(cloud, storage, now: now)
    #expect(try await engine.cleanupFiles() == 2)
    #expect(storage.paths == ["co-1/a-inv", "co-1/a-emp", "co-1/young", "co-1/unreadable"])
    #expect(try await engine.cleanupFiles() == 0)
  }

  @Test("Storage's answer to a removal names each object by its path or its last part")
  func removedPaths() {
    let answer = Data(#"[{"name":"co-1/a1"},{"name":"a2"},{"name":"zzz"},{"id":"x"}]"#.utf8)
    #expect(CloudFiles.removedPaths(answer, batch: ["co-1/a1", "co-1/a2", "co-1/a3"]) == ["co-1/a1", "co-1/a2"])
    #expect(CloudFiles.removedPaths(Data(), batch: ["co-1/a1"]).isEmpty)
  }
}
