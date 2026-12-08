import Foundation
import Testing

@testable import MahamKit

/// maham-tasks/src/lib/search.ts and `around` in search-actions.ts.
@Suite struct TasksSearchTests {
  @Test func needsTwoCharacters() {
    #expect(!TasksSearchText.isSearchable(" a "))
    #expect(TasksSearchText.isSearchable("ab"))
    // Counted as the website counts: an emoji is two.
    #expect(TasksSearchText.isSearchable("👍"))
  }

  @Test func foundTasksCarryTheirProjectsName() async throws {
    let fake = FakeTransport { request in
      guard request.path.hasSuffix("/tasks") else { return .init(status: 200, body: "[]") }
      return .init(
        status: 200,
        body: """
          [{"id":"t1","title":"Ship the catalogue","status":"in_review","priority":"high","project_id":"p1",
            "created_at":"2026-11-29T08:00:00Z","updated_at":"2026-11-29T09:00:00Z","assignees":[],
            "project":{"name":"Freight"}},
           {"id":"t2","title":"Ship samples","status":"todo","priority":"low","project_id":null,
            "created_at":"2026-11-29T08:00:00Z","updated_at":"2026-11-29T09:00:00Z","assignees":[],"project":null}]
          """)
    }
    let auth = AuthService(config: testConfig, transport: fake, store: MemorySessionStore(signedInSession()))
    let repo = TasksRepository(db: DatabaseClient(auth: auth, transport: fake))
    let found = await repo.searchEverything("ship")
    #expect(found.tasks.map(\.id) == ["t1", "t2"])
    #expect(found.projectNames == ["t1": "Freight"])
    let asked = fake.sent.first { $0.path.hasSuffix("/tasks") }?.url?.query?.removingPercentEncoding ?? ""
    #expect(asked.contains("project:projects!tasks_project_id_fkey(name)"))
  }

  @Test func patternsMatchTheWordsAsThemselves() {
    #expect(TasksSearchText.pattern(" 50% off ") == "*50\\% off*")
    #expect(TasksSearchText.pattern("a_b") == "*a\\_b*")
    #expect(TasksSearchText.quoted("say \"hi\", then") == "\"*say \\\"hi\\\", then*\"")
  }

  @Test func aroundTheMatch() {
    let text = String(repeating: "word ", count: 30) + "INVOICE due " + String(repeating: "more ", count: 30)
    let cut = TasksSearchText.around(text, "invoice", width: 30)
    #expect(cut.hasPrefix("…") && cut.hasSuffix("…"))
    #expect(cut.contains("INVOICE"))
    #expect(TasksSearchText.around("  short\n text ", "text") == "short text")
  }
}
