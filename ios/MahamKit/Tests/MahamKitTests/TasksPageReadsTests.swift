import Foundation
import Testing

@testable import MahamKit

/// The reads behind Maham Tasks' Today, Tasks and Home pages, as the website asks for them
/// (maham-tasks/src/lib/data/queries.ts).
@Suite struct TasksPageReadsTests {
  private func repository(_ fake: FakeTransport) -> TasksRepository {
    let auth = AuthService(config: testConfig, transport: fake, store: MemorySessionStore(signedInSession()))
    return TasksRepository(db: DatabaseClient(auth: auth, transport: fake))
  }

  @Test func filtersAndCounts() async throws {
    let fake = FakeTransport { request in
      if request.path.hasSuffix("/rpc/task_counts") {
        return .init(
          status: 200,
          body: #"[{"total":12,"done":4,"todo":3,"in_progress":2,"in_review":3,"overdue":1,"due_today":2}]"#)
      }
      return .init(status: 200, body: "[]", headers: ["Content-Range": "*/0"])
    }
    let repo = repository(fake)
    let kuwait = TimeZone(identifier: "Asia/Kuwait")!
    // 29 November 2026, 10:00 in Kuwait.
    let now = Date(timeIntervalSince1970: 1_795_935_600)
    _ = try await repo.tasks(filter: .dueToday, zone: kuwait, now: now)
    let counts = try await repo.counts(zone: kuwait)
    #expect(counts.pending == 8 && counts.count(.inReview) == 3 && counts.count(.all) == 12)
    let asked = fake.sent[0].query.removingPercentEncoding ?? ""
    #expect(asked.contains("status=neq.done"))
    #expect(asked.contains("due_at=gte.2026-11-28T21:00:00.000Z"))
    #expect(asked.contains("due_at=lt.2026-11-29T21:00:00.000Z"))
    #expect(asked.contains("limit=500"))
    #expect(fake.sent[0].value(forHTTPHeaderField: "Prefer") == "count=exact")
    #expect(fake.sent[1].bodyText == #"{"tz":"Asia\/Kuwait"}"# || fake.sent[1].bodyText == #"{"tz":"Asia/Kuwait"}"#)
    #expect(TaskFilter.overdue.key == "meta.overdue" && TaskFilter.dueToday.blurbKey == "filter.dueToday.blurb")
  }
}
