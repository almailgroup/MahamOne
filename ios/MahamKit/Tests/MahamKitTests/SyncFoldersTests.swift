import Foundation
import Testing

@testable import MahamKit

@Suite("Sync: where the copies are kept")
struct SyncFoldersTests {
  func state(_ company: String = CO, user: String = OWNER) -> SyncState {
    SyncState(companyId: company, userId: user, role: .owner, status: .ready, name: "Al Mail Trading")
  }

  /// A copy of `company` for `user` under `root`, with `unsent` changes waiting (`parked` of them refused).
  @discardableResult
  func copy(
    _ root: URL, user: String = OWNER, company: String = CO, unsent: Int = 0, parked: Int = 0
  ) throws -> URL {
    let folder = MirrorFolders.folder(root: root, userId: user, companyId: company)
    let mirror = try Mirror.create(directory: folder, state: state(company, user: user))
    try mirror.write { tx in
      tx.put("clients", "c1", record("c1", ["name": "Gulf Pearl Hotel"], company: company))
      for i in 0..<unsent {
        let seq = tx.addOutbox(table: "clients", id: "c\(i)", op: .put, at: Date(), group: "g1")
        if i < parked, var entry = tx.outbox.first(where: { $0.seq == seq }) {
          entry.parked = true
          entry.error = "permission"
          tx.updateOutbox(entry)
        }
      }
    }
    return folder
  }

  @Test("peeks at a copy's waiting changes without opening it or changing a file")
  func peek() throws {
    let root = temporaryDirectory()
    let folder = try copy(root, unsent: 3, parked: 1)
    // A torn last line, as a crash mid-write leaves it: read up to it, and left as it is.
    let journal = folder.appendingPathComponent("g1/journal.log")
    let handle = try FileHandle(forWritingTo: journal)
    handle.seekToEndOfFile()
    handle.write(Data("0000000000000000 [[\"p\"".utf8))
    try handle.close()
    let before = try Data(contentsOf: journal)
    let seen = try Mirror.peek(directory: folder)
    #expect(seen.outbox.count == 3)
    #expect(seen.outbox.filter(\.parked).count == 1)
    #expect(seen.state.userId == OWNER)
    #expect(try Data(contentsOf: journal) == before)
    #expect(MirrorFolders.waiting(in: folder) == 3)
    // Folded into a snapshot, the same.
    let opened = try Mirror.open(directory: folder)
    try opened.compact(force: true)
    #expect(try Mirror.peek(directory: folder).outbox == opened.outbox)
    // No copy there: nothing waits. A copy that can't be read: not known.
    #expect(MirrorFolders.waiting(in: temporaryDirectory()) == 0)
    try Data("x".utf8).write(to: folder.appendingPathComponent("CURRENT"))
    #expect(MirrorFolders.waiting(in: folder) == nil)
  }

  @Test("signing out keeps the copies with changes not sent, removes the others, and touches no other account's")
  func signOut() throws {
    let root = temporaryDirectory()
    let legacy = temporaryDirectory()
    let sent = try copy(root, company: "co-sent")
    let unsent = try copy(root, company: "co-unsent", unsent: 2)
    let refused = try copy(root, company: "co-refused", unsent: 1, parked: 1)
    let old = try copy(legacy, company: "co-old", unsent: 1)
    let oldSent = try copy(legacy, company: "co-old-sent")
    let other = try copy(root, user: STAFF, company: "co-sent")
    // A copy that can't be read stays: what it holds isn't known.
    let broken = try copy(root, company: "co-broken", unsent: 1)
    try Data("?".utf8).write(to: broken.appendingPathComponent("CURRENT"))
    // A folder with no copy in it (one being made when the app stopped) goes.
    let empty = MirrorFolders.folder(root: root, userId: OWNER, companyId: "co-empty")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)

    let kept = MirrorFolders.removeSent(userId: OWNER, roots: [root, legacy])
    #expect(Set(kept.map(\.lastPathComponent)) == ["co-unsent", "co-refused", "co-old", "co-broken"])
    for folder in [unsent, refused, old, broken] { #expect(MirrorFolders.exists(folder)) }
    for folder in [sent, oldSent, empty] { #expect(!MirrorFolders.exists(folder)) }
    #expect(MirrorFolders.exists(other))
    // What is kept opens again for the same account, whole.
    let again = try Mirror.open(directory: unsent)
    #expect(again.outbox.count == 2)
    #expect(again.state.userId == OWNER)
    #expect(again.record("clients", "c1") != nil)

    // Nothing kept: the account's folder goes too.
    MirrorFolders.removeSent(userId: STAFF, roots: [root, legacy])
    #expect(!MirrorFolders.exists(root.appendingPathComponent(STAFF)))
  }

  @Test("moves every copy to the new place whole, once, and leaves one that can't move where it is used from")
  func move() throws {
    let legacy = temporaryDirectory()
    let root = temporaryDirectory()
    let a = try copy(legacy, company: "co-a", unsent: 2)
    try copy(legacy, company: "co-b")
    try copy(legacy, user: STAFF, company: "co-a", unsent: 1)
    let before = try Mirror.open(directory: a).outbox

    let left = MirrorFolders.move(from: legacy, to: root)
    #expect(left.isEmpty)
    #expect(!MirrorFolders.exists(legacy))
    let moved = MirrorFolders.folder(root: root, legacy: legacy, userId: OWNER, companyId: "co-a")
    #expect(moved == MirrorFolders.folder(root: root, userId: OWNER, companyId: "co-a"))
    let opened = try Mirror.open(directory: moved)
    #expect(opened.outbox == before)
    #expect(opened.record("clients", "c1")?["name"] == "Gulf Pearl Hotel")
    #expect(try Mirror.open(directory: MirrorFolders.folder(root: root, userId: STAFF, companyId: "co-a")).outbox.count == 1)
    #expect(MirrorFolders.exists(MirrorFolders.folder(root: root, userId: OWNER, companyId: "co-b")))
    // A second launch has nothing to move.
    #expect(MirrorFolders.move(from: legacy, to: root).isEmpty)
  }

  @Test("a copy that can't move stays whole where it was, and is used from there")
  func moveRefused() throws {
    let legacy = temporaryDirectory()
    let root = temporaryDirectory()
    // The account's folder can't be made (a file is in its place).
    let blocked = try copy(legacy, user: STAFF, company: "co-c", unsent: 1)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data().write(to: root.appendingPathComponent(STAFF))

    let left = MirrorFolders.move(from: legacy, to: root)
    #expect(left == [blocked])
    #expect(try Mirror.open(directory: blocked).outbox.count == 1)
    // Used from where it is until it can move.
    #expect(MirrorFolders.folder(root: root, legacy: legacy, userId: STAFF, companyId: "co-c") == blocked)
    // A company with no copy anywhere goes to the new place.
    #expect(
      MirrorFolders.folder(root: root, legacy: legacy, userId: OWNER, companyId: "co-new")
        == MirrorFolders.folder(root: root, userId: OWNER, companyId: "co-new"))
    // Once the way is clear, the next try moves it.
    try FileManager.default.removeItem(at: root.appendingPathComponent(STAFF))
    #expect(MirrorFolders.move(from: legacy, to: root).isEmpty)
    let moved = MirrorFolders.folder(root: root, legacy: legacy, userId: STAFF, companyId: "co-c")
    #expect(moved == MirrorFolders.folder(root: root, userId: STAFF, companyId: "co-c"))
    #expect(try Mirror.open(directory: moved).outbox.count == 1)
  }

  @Test("when a copy's new place is taken, the one with changes not sent is the one used; neither is lost")
  func moveTaken() throws {
    let legacy = temporaryDirectory()
    let root = temporaryDirectory()
    // Only the old copy holds changes not sent: it takes the new place.
    try copy(legacy, company: "co-a", unsent: 2)
    try copy(root, company: "co-a")
    // Both hold some: the old one is put aside next to the new one, whole.
    try copy(legacy, company: "co-b", unsent: 1)
    try copy(root, company: "co-b", unsent: 3)
    // The old one holds nothing: it goes, the new one stays as it is.
    try copy(legacy, company: "co-c")
    try copy(root, company: "co-c", unsent: 1)
    // The old one can't be read: put aside, never taken for empty.
    let broken = try copy(legacy, company: "co-d", unsent: 1)
    try Data("?".utf8).write(to: broken.appendingPathComponent("CURRENT"))
    try copy(root, company: "co-d")

    let left = MirrorFolders.move(from: legacy, to: root)
    #expect(left.isEmpty)
    #expect(!MirrorFolders.exists(legacy))
    func used(_ company: String) -> URL {
      MirrorFolders.folder(root: root, legacy: legacy, userId: OWNER, companyId: company)
    }
    #expect(try Mirror.open(directory: used("co-a")).outbox.count == 2)
    #expect(try Mirror.open(directory: used("co-b")).outbox.count == 3)
    #expect(try Mirror.open(directory: used("co-c")).outbox.count == 1)
    #expect(try Mirror.open(directory: used("co-d")).outbox.isEmpty)
    let kept = MirrorFolders.kept(userId: OWNER, roots: [root, legacy])
    let aside = kept.filter { $0.asideAt != nil }
    #expect(aside.map(\.companyId).sorted() == ["co-b", "co-d"])
    #expect(aside.first { $0.companyId == "co-b" }?.changes == 1)
    #expect(aside.first { $0.companyId == "co-b" }?.name == "Al Mail Trading")
    // What the unreadable one holds isn't known.
    #expect(aside.first { $0.companyId == "co-d" }?.changes == nil)
    #expect(kept.count == 6)
  }

  @Test("the cache's sign-out wipe never touches the copies still kept in the old place under it")
  func cacheClear() throws {
    // As on the iPhone: the cache's folder, with the old place for copies inside it.
    let caches = temporaryDirectory()
    let legacy = caches.appendingPathComponent("mirrors", isDirectory: true)
    let root = temporaryDirectory()
    let old = try copy(legacy, company: "co-old", unsent: 2)
    let other = try copy(legacy, user: STAFF, company: "co-other", unsent: 1)
    let cache = DiskCache(directory: caches)
    cache.save(["Al Mail Trading"], as: "companies")
    cache.save(["c1"], as: "company-co-old")
    #expect(cache.load([String].self, as: "companies") == ["Al Mail Trading"])

    cache.clear()
    // Nothing of the account's answers stays.
    #expect(cache.load([String].self, as: "companies") == nil)
    #expect(cache.load([String].self, as: "company-co-old") == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: caches.path) == ["mirrors"])
    // The copies do, whole, and sign-out then keeps them for what they hold.
    #expect(MirrorFolders.removeSent(userId: OWNER, roots: [root, legacy]) == [old])
    #expect(try Mirror.open(directory: old).outbox.count == 2)
    #expect(try Mirror.open(directory: other).outbox.count == 1)
    // The cache works again afterwards.
    cache.save(["x"], as: "companies")
    #expect(cache.load([String].self, as: "companies") == ["x"])
    // A cache that was never written has nothing to clear.
    DiskCache(directory: temporaryDirectory()).clear()
  }

  @Test("a journal that is there but can't be read is never taken for empty")
  func unreadableJournal() throws {
    let root = temporaryDirectory()
    let folder = try copy(root, unsent: 2)
    // Not readable as a file (a folder in its place stands in for a disk error).
    let journal = folder.appendingPathComponent("g1/journal.log")
    let aside = folder.appendingPathComponent("g1/journal.kept")
    try FileManager.default.moveItem(at: journal, to: aside)
    try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
    #expect(throws: MirrorError.self) { try Mirror.peek(directory: folder) }
    #expect(MirrorFolders.waiting(in: folder) == nil)
    #expect(MirrorFolders.owed(by: folder) == nil)
    #expect(MirrorFolders.removeSent(userId: OWNER, roots: [root]) == [folder])
    // Nor opened without it: the copy stays as it is until it can be read.
    do {
      _ = try Mirror.open(directory: folder)
      Issue.record("opened without its journal")
    } catch let error as MirrorError {
      guard case .io = error else {
        Issue.record("\(error)")
        return
      }
    }
    // Readable again: everything is still there.
    try FileManager.default.removeItem(at: journal)
    try FileManager.default.moveItem(at: aside, to: journal)
    #expect(try Mirror.open(directory: folder).outbox.count == 2)
    // A copy whose journal was never made (stopped right after its snapshot) is empty, not broken.
    let fresh = try copy(root, company: "co-fresh")
    try Mirror.open(directory: fresh).compact(force: true)
    try FileManager.default.removeItem(at: fresh.appendingPathComponent("g2/journal.log"))
    #expect(MirrorFolders.waiting(in: fresh) == 0)
    #expect(try Mirror.open(directory: fresh).record("clients", "c1") != nil)
  }

  @Test("a copy with damaged or missing files is told apart from one that can't be read now")
  func damaged() throws {
    let root = temporaryDirectory()
    func corrupt(_ folder: URL) -> Bool {
      do {
        _ = try Mirror.open(directory: folder)
        return false
      } catch let error as MirrorError {
        if case .corrupt = error { return true }
        return false
      } catch {
        return false
      }
    }
    // Folded into a snapshot first, so the table and revs files hold something.
    func folded(_ company: String) throws -> URL {
      let folder = try copy(root, company: company, unsent: 1)
      let mirror = try Mirror.open(directory: folder)
      try mirror.write { tx in tx.setRev("clients", "c1", SyncRev(rev: 3)) }
      try mirror.compact(force: true)
      return folder.appendingPathComponent("g2", isDirectory: true)
    }
    let state = try folded("co-state")
    try Data("{\"state\":".utf8).write(to: state.appendingPathComponent("state.json"))
    #expect(corrupt(state.deletingLastPathComponent()))
    let revs = try folded("co-revs")
    try FileManager.default.removeItem(at: revs.appendingPathComponent("revs.json"))
    #expect(corrupt(revs.deletingLastPathComponent()))
    let table = try folded("co-table")
    try Data("not json".utf8).write(to: table.appendingPathComponent("t-clients.json"))
    #expect(corrupt(table.deletingLastPathComponent()))
    // Half removed: CURRENT names a generation that is gone.
    let gone = try folded("co-gone")
    try FileManager.default.removeItem(at: gone)
    #expect(corrupt(gone.deletingLastPathComponent()))
    // What such a copy holds isn't known: it is kept at sign-out, and can be put aside.
    #expect(MirrorFolders.waiting(in: gone.deletingLastPathComponent()) == nil)
    // A damaged table doesn't hide the changes waiting: they are still counted.
    #expect(MirrorFolders.waiting(in: table.deletingLastPathComponent()) == 1)
  }

  @Test("a copy is removed in one step: a stop part way leaves no half copy under its name")
  func removal() throws {
    let root = temporaryDirectory()
    let folder = try copy(root, company: "co-a")
    MirrorFolders.remove(folder)
    #expect(!MirrorFolders.exists(folder))
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.deletingLastPathComponent().path).isEmpty)
    MirrorFolders.remove(folder)
    // What a removal stopped part way leaves: out of the copy's place, under
    // another name, with some of its files gone.
    let half = try copy(root, company: "co-b", unsent: 1)
    let leftover = half.deletingLastPathComponent().appendingPathComponent("co-b.removing-4F1C", isDirectory: true)
    try FileManager.default.moveItem(at: half, to: leftover)
    try FileManager.default.removeItem(at: leftover.appendingPathComponent("g1/state.json"))
    // It is no copy of anything: not listed, not counted, not opened as the company's.
    #expect(MirrorFolders.copies(userId: OWNER, roots: [root]).isEmpty)
    #expect(MirrorFolders.kept(userId: OWNER, roots: [root]).isEmpty)
    #expect(MirrorFolders.waiting(in: half) == 0)
    #expect(throws: MirrorError.missing) { try Mirror.open(directory: half) }
    // And it goes at the next sweep (launch, sign-out).
    MirrorFolders.sweep(roots: [root])
    #expect(!MirrorFolders.exists(leftover))
    // A new copy made over an old one replaces it whole.
    let again = try copy(root, company: "co-c", unsent: 2)
    try copy(root, company: "co-c")
    #expect(try Mirror.open(directory: again).outbox.isEmpty)
    #expect(MirrorFolders.copies(userId: OWNER, roots: [root]) == [again])
  }

  @Test("file removals still to try keep a copy at sign-out; they are not counted as changes")
  func fileQueue() throws {
    let root = temporaryDirectory()
    let waiting = try copy(root, company: "co-files")
    try Mirror.open(directory: waiting).write { tx in
      tx.addFile(path: "co-files/a1", at: Date(), attempts: 0, lastError: nil, userId: OWNER)
    }
    // Given up on (and shown as a problem before): the owner's clean-up takes it.
    let failed = try copy(root, company: "co-failed")
    try Mirror.open(directory: failed).write { tx in
      tx.addFile(path: "co-failed/a1", at: Date(), attempts: 5, lastError: "permission", userId: OWNER)
      guard var task = tx.fileQueue.first else { return }
      task.failed = true
      tx.updateFile(task)
    }
    #expect(MirrorFolders.owed(by: waiting) == MirrorFolders.Owed(changes: 0, files: 1))
    #expect(MirrorFolders.owed(by: failed) == MirrorFolders.Owed(changes: 0, files: 0))
    // The sign-out dialog counts changes only, as the web's.
    #expect(MirrorFolders.waiting(in: waiting) == 0)
    #expect(MirrorFolders.removeSent(userId: OWNER, roots: [root]) == [waiting])
    #expect(try Mirror.open(directory: waiting).fileQueue.map(\.path) == ["co-files/a1"])
    #expect(!MirrorFolders.exists(failed))
  }

  @Test("leaving a company removes every copy of it for the account, those put aside and in the old place too")
  func forget() throws {
    let root = temporaryDirectory()
    let legacy = temporaryDirectory()
    let live = try copy(root, company: "co-a", unsent: 1)
    let old = try copy(legacy, company: "co-a", unsent: 1)
    let second = try copy(root, company: "co-a", unsent: 2)
    let aside = try #require(MirrorFolders.setAside(second))
    let again = try copy(root, company: "co-a", unsent: 1)
    let otherCompany = try copy(root, company: "co-ab", unsent: 1)
    let otherAccount = try copy(root, user: STAFF, company: "co-a", unsent: 1)
    #expect(live == again)
    #expect(MirrorFolders.companyId(of: aside) == "co-a")
    #expect(MirrorFolders.asideDate(of: aside) != nil)
    #expect(MirrorFolders.asideDate(of: live) == nil)

    MirrorFolders.forget(userId: OWNER, companyId: "co-a", roots: [root, legacy])
    for folder in [live, old, aside] { #expect(!MirrorFolders.exists(folder)) }
    #expect(try Mirror.open(directory: otherCompany).outbox.count == 1)
    #expect(try Mirror.open(directory: otherAccount).outbox.count == 1)
  }

  @Test("a kept copy sends its changes when the same account's engine opens it again, never under another account")
  func keptCopySent() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    cloud.addMember(CO, STAFF, .admin)
    let root = temporaryDirectory()
    let folder = MirrorFolders.folder(root: root, userId: OWNER, companyId: CO)
    var configuration = SyncConfiguration()
    configuration.writableKinds = ["clients"]
    let first = try await downloadedEngine(cloud, configuration: configuration, directory: folder)
    cloud.offline = true
    try await first.perform(group: [.put(table: "clients", record: record("c9", ["name": "Fahaheel Marine"]))])
    await first.shutDown(grace: 0)
    // Signing out keeps it: the change never reached the cloud.
    #expect(MirrorFolders.removeSent(userId: OWNER, roots: [root]) == [folder])
    cloud.offline = false
    #expect(cloud.record(CO, "clients", "c9") == nil)

    // Another person signs in on the device: an engine of theirs never sends it.
    let kept = try Mirror.open(directory: folder)
    let theirs = SyncEngine(mirror: kept, api: cloud.client(STAFF), userId: STAFF, configuration: configuration)
    try await theirs.sync()
    #expect(cloud.record(CO, "clients", "c9") == nil)
    #expect(kept.outbox.count == 1)
    await theirs.shutDown(grace: 0)

    // The same account signs in again: one sync of the kept copy sends it.
    let mine = SyncEngine(mirror: kept, api: cloud.client(OWNER), userId: OWNER, configuration: configuration)
    try await mine.sync()
    #expect(cloud.record(CO, "clients", "c9")?["name"] == "Fahaheel Marine")
    #expect(kept.outbox.isEmpty)
    await mine.shutDown(grace: 0)
    // With nothing left to send it leaves at the next sign-out.
    #expect(MirrorFolders.removeSent(userId: OWNER, roots: [root]).isEmpty)
  }

  @Test("a copy that can't be read is put aside whole, not deleted")
  func setAside() throws {
    let root = temporaryDirectory()
    let folder = try copy(root, unsent: 1)
    let aside = try #require(MirrorFolders.setAside(folder, now: Date(timeIntervalSince1970: 1_795_000_000)))
    #expect(!MirrorFolders.exists(folder))
    #expect(aside.lastPathComponent == "\(CO).unreadable-1795000000")
    #expect(MirrorFolders.isSetAside(aside))
    #expect(!MirrorFolders.isSetAside(folder))
    #expect(try Mirror.open(directory: aside).outbox.count == 1)
    // And kept at sign-out like any copy with something waiting.
    #expect(MirrorFolders.removeSent(userId: OWNER, roots: [root]) == [aside])
  }
}
