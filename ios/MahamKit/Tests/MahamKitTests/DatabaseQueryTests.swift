import Foundation
import Testing

@testable import MahamKit

/// The reads and writes Maham Tasks' pages need: more filters, counts,
/// deletes that say how many went, and upserts.
@Suite struct DatabaseQueryTests {
  private func database(_ fake: FakeTransport) -> DatabaseClient {
    let auth = AuthService(config: testConfig, transport: fake, store: MemorySessionStore(signedInSession()))
    return DatabaseClient(auth: auth, transport: fake)
  }

  @Test func filters() {
    #expect(Query.lte("day", "2026-12-31").value == "lte.2026-12-31")
    #expect(Query.gt("expires_at", "now").value == "gt.now")
    #expect(Query.like("mime_type", "image/%").value == "like.image/%")
    #expect(Query.not("follow_up_at", "is", "null").value == "not.is.null")
    let or = Query.or("title.ilike.*lic*,description.ilike.*lic*")
    #expect(or.name == "or" && or.value == "(title.ilike.*lic*,description.ilike.*lic*)")
  }

  @Test func countsAndDeletes() async throws {
    let fake = FakeTransport { request in
      switch request.httpMethod {
      case "HEAD": return .init(status: 200, body: "", headers: ["Content-Range": "*/42"])
      case "DELETE": return .init(status: 204, body: "", headers: ["Content-Range": "*/0"])
      case "GET": return .init(status: 200, body: "[{\"id\":\"a\"}]", headers: ["Content-Range": "0-0/501"])
      default: return .init(status: 201, body: "")
      }
    }
    let db = database(fake)
    #expect(try await db.count("tasks", schema: .tasks, [.isNull("due_at")]) == 42)
    #expect(try await db.deleteCounting("team_messages", schema: .tasks, where: [.eq("id", "m1")]) == 0)
    struct Row: Decodable { let id: String }
    let page: (rows: [Row], total: Int?) = try await db.selectCounted("tasks", schema: .tasks, [.limit(1)])
    #expect(page.rows.count == 1 && page.total == 501)
    try await db.upsert("company_holidays", schema: .tasks, [["day": "2026-12-01", "name": "Holiday"]], onConflict: "day")
    let sent = fake.sent
    #expect(sent[0].value(forHTTPHeaderField: "Prefer") == "count=exact")
    #expect(sent[1].value(forHTTPHeaderField: "Prefer") == "return=minimal,count=exact")
    #expect(sent.last?.query.contains("on_conflict=day") == true)
    #expect(sent.last?.value(forHTTPHeaderField: "Prefer") == "resolution=merge-duplicates,return=minimal")
  }
}
