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

  @Test("a copy whose new place is taken, or that can't move, stays whole where it was")
  func moveRefused() throws {
    let legacy = temporaryDirectory()
    let root = temporaryDirectory()
    let kept = try copy(legacy, company: "co-a", unsent: 2)
    let taken = try copy(root, company: "co-a")
    // The other account's folder can't be made (a file is in its place).
    let blocked = try copy(legacy, user: STAFF, company: "co-c", unsent: 1)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data().write(to: root.appendingPathComponent(STAFF))

    let left = MirrorFolders.move(from: legacy, to: root)
    #expect(Set(left) == [kept, blocked])
    #expect(try Mirror.open(directory: kept).outbox.count == 2)
    #expect(try Mirror.open(directory: taken).outbox.isEmpty)
    #expect(try Mirror.open(directory: blocked).outbox.count == 1)
    // Used from where it is until it can move.
    #expect(MirrorFolders.folder(root: root, legacy: legacy, userId: STAFF, companyId: "co-c") == blocked)
    #expect(MirrorFolders.folder(root: root, legacy: legacy, userId: OWNER, companyId: "co-a") == taken)
    // A company with no copy anywhere goes to the new place.
    #expect(
      MirrorFolders.folder(root: root, legacy: legacy, userId: OWNER, companyId: "co-new")
        == MirrorFolders.folder(root: root, userId: OWNER, companyId: "co-new"))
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
