import Foundation
import Testing

@testable import MahamKit

/// My List's notes as the website reads and shows them (my-list.tsx).
@Suite struct TasksNotesTests {
  func item(_ content: String, done: Bool = false, at position: Double) -> TasksNoteItem {
    TasksNoteItem(id: "i\(position)", noteId: "n", userId: "u", content: content, done: done, position: position)
  }

  @Test func decodesItsLinesInOrderAndWhoItIsSharedWith() throws {
    let json = """
      {"id":"n1","user_id":"u1","title":"Shop","body":"","pinned":true,"created_at":"2026-11-29T08:00:00Z",
       "updated_at":"2026-11-29T09:00:00Z",
       "items":[{"id":"b","note_id":"n1","user_id":"u1","content":"Bread","done":false,"position":2048},
                {"id":"a","note_id":"n1","user_id":"u1","content":"Milk","done":true,"position":1024}],
       "owner":{"id":"u1","email":"owner@example.com","full_name":"Noor Ali","role":"member"},
       "shares":[{"user":{"id":"u2","email":"guest@example.com","full_name":"Omar","role":"member"}},{"user":null}]}
      """
    let note = try MahamJSON.decoder().decode(TasksNote.self, from: Data(json.utf8))
    #expect(note.items.map(\.content) == ["Milk", "Bread"])
    #expect(note.sharedWith.map(\.id) == ["u2"])
    #expect(note.owner?.fullName == "Noor Ali")
    #expect(note.pinned)
  }

  @Test func aNewNoteWithNothingElse() throws {
    let json = #"{"id":"n2","user_id":"u1","title":"","body":"","pinned":false}"#
    let note = try MahamJSON.decoder().decode(TasksNote.self, from: Data(json.utf8))
    #expect(note.items.isEmpty && note.sharedWith.isEmpty && note.owner == nil)
  }

  @Test func previewOf() {
    var note = TasksNote(id: "n", userId: "u", body: "  First line\nSecond")
    #expect(note.preview(allDone: "all done") == "First line")
    note.body = "   "
    #expect(note.preview(allDone: "all done") == nil)
    note.items = [item("Milk", done: true, at: 1), item("  Bread ", at: 2)]
    #expect(note.preview(allDone: "all done") == "1/2 · Bread")
    note.items = [item("Milk", done: true, at: 1)]
    #expect(note.preview(allDone: "all done") == "1/1 · all done")
  }

  @Test func searchCoversTitleBodyAndLines() {
    let note = TasksNote(id: "n", userId: "u", title: "Groceries", body: "for the weekend", items: [item("Olive oil", at: 1)])
    #expect(note.matches("GROC"))
    #expect(note.matches("weekend"))
    #expect(note.matches("olive"))
    #expect(!note.matches("printer"))
    #expect(note.matches("  "))
  }

  @Test("sharing and saving refuse in the website's words")
  func refusals() async throws {
    func repo(_ status: Int, _ body: String) -> (TasksRepository, FakeTransport) {
      let fake = FakeTransport { _ in .init(status: status, body: body) }
      let auth = AuthService(config: testConfig, transport: fake, store: MemorySessionStore(signedInSession()))
      return (TasksRepository(db: DatabaseClient(auth: auth, transport: fake)), fake)
    }
    let (notOwner, _) = repo(403, #"{"code":"42501","message":"new row violates row-level security policy"}"#)
    await #expect(throws: TasksActionError("action.onlyOwnerShares")) {
      try await notOwner.shareNote(noteId: "n", with: "u2", by: "u1")
    }
    let (notSetUp, _) = repo(404, #"{"code":"PGRST205","message":"Could not find the table"}"#)
    await #expect(throws: TasksActionError("action.sharingNotSetUp")) {
      try await notSetUp.shareNote(noteId: "n", with: "u2", by: "u1")
    }
    let (already, _) = repo(409, #"{"code":"23505","message":"duplicate key"}"#)
    try await already.shareNote(noteId: "n", with: "u2", by: "u1")
    let (saving, fake) = repo(200, "[]")
    await #expect(throws: TasksActionError("action.titleUnder200")) {
      try await saving.saveNote(id: "n", title: String(repeating: "a", count: 201), body: "")
    }
    #expect(fake.sent.isEmpty)
  }

  @Test("text is cut by the website's count, never inside an emoji")
  func clip() {
    #expect(TasksNoteLimits.clip("hello", to: 10) == "hello")
    #expect(TasksNoteLimits.clip("hello", to: 3) == "hel")
    // 👍 is two UTF-16 units: it doesn't fit in one.
    #expect(TasksNoteLimits.clip("a👍b", to: 2) == "a")
    #expect(TasksNoteLimits.clip("a👍b", to: 3) == "a👍")
  }
}
