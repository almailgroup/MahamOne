import Foundation
import Testing

@testable import MahamKit

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// A network that is never there.
private struct NoNetwork: HTTPTransport {
  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw MahamError.offline }
}

/// A project's own reads and the status updates' withdraw, as the website has
/// them (maham-tasks/src/lib/data/queries.ts, project-status-actions.ts).
@Suite struct TasksProjectsTests {
  private func repository(_ transport: HTTPTransport) -> TasksRepository {
    let auth = AuthService(config: testConfig, transport: transport, store: MemorySessionStore(signedInSession()))
    return TasksRepository(db: DatabaseClient(auth: auth, transport: transport))
  }

  private static let zainab =
    #"{"id":"u2","email":"zainab@example.com","full_name":"Zainab","role":"member","job_title":"Accountant"}"#
  private static let ahmad = #"{"id":"u1","email":"ahmad@example.com","full_name":"Ahmad","role":"manager"}"#

  @Test func aProjectNotThereReadsAsNotFound() async throws {
    let found = repository(FakeTransport { _ in .init(status: 200, body: #"[{"id":"p1","name":"Office move"}]"#) })
    #expect(try await found.project("p1")?.name == "Office move")
    // Hidden by the database, or an id that isn't one: the website's notFound() either way.
    let hidden = repository(FakeTransport { _ in .init(status: 200, body: "[]") })
    #expect(try await hidden.project("p1") == nil)
    let malformed = repository(
      FakeTransport { _ in .init(status: 400, body: #"{"code":"22P02","message":"invalid input syntax for type uuid"}"#) })
    #expect(try await malformed.project("nope") == nil)
    // No connection, or a server that failed: not "not found".
    await #expect(throws: MahamError.offline) { try await repository(NoNetwork()).project("p1") }
    let broken = repository(FakeTransport { _ in .init(status: 500, body: #"{"message":"boom"}"#) })
    await #expect(throws: MahamError.self) { try await broken.project("p1") }
  }

  @Test func membersByNameAndTheLongWay() async throws {
    let embedded = FakeTransport { _ in
      .init(status: 200, body: "[{\"user\":\(Self.zainab)},{\"user\":\(Self.ahmad)},{\"user\":null}]")
    }
    #expect(try await repository(embedded).projectMembers("p1").map(\.id) == ["u1", "u2"])

    // The embed refused (PGRST201): the membership and the profiles apart, still by name.
    let longWay = FakeTransport { request in
      let asked = request.query.removingPercentEncoding ?? ""
      if request.path.hasSuffix("/project_members") && asked.contains("select=user:profiles") {
        return .init(status: 400, body: #"{"code":"PGRST201","message":"more than one relationship"}"#)
      }
      if request.path.hasSuffix("/project_members") {
        return .init(status: 200, body: #"[{"user_id":"u2"},{"user_id":"u1"}]"#)
      }
      return .init(status: 200, body: "[\(Self.zainab),\(Self.ahmad)]")
    }
    let people = try await repository(longWay).projectMembers("p1")
    #expect(people.map(\.id) == ["u1", "u2"])
    #expect(people[1].jobTitle == "Accountant")
    #expect(longWay.sent.count == 3)
    #expect((longWay.sent[2].query.removingPercentEncoding ?? "").contains("id=in.(u2,u1)"))

    // Failing both ways, or with no connection, is an error, never "nobody".
    let failing = FakeTransport { _ in .init(status: 400, body: #"{"code":"PGRST201","message":"no"}"#) }
    await #expect(throws: MahamError.self) { try await repository(failing).projectMembers("p1") }
    await #expect(throws: MahamError.offline) { try await repository(NoNetwork()).projectMembers("p1") }
  }

  @Test func withdrawingSomeoneElsesUpdateSaysWhoMay() async throws {
    let refused = repository(FakeTransport { _ in .init(status: 204, body: "", headers: ["Content-Range": "*/0"]) })
    await #expect(throws: TasksActionError("health.notYours")) { try await refused.withdrawStatusUpdate("s1") }
    let removed = repository(FakeTransport { _ in .init(status: 204, body: "", headers: ["Content-Range": "0-0/1"]) })
    try await removed.withdrawStatusUpdate("s1")
  }

  @Test func theFormsProblemsFieldByField() throws {
    #expect(TasksProjectForm.problems(name: "  ", description: "") == ["name": "validation.projectNameRequired"])
    #expect(TasksProjectForm.problems(name: "Office move", description: "Why") == [:])
    #expect(
      TasksProjectForm.problems(name: String(repeating: "a", count: 121), description: String(repeating: "b", count: 2001))
        == ["name": "validation.nameMax", "description": "validation.descriptionMax2000"])
    #expect(TasksProjectForm.problems(name: String(repeating: "a", count: 120), description: "") == [:])
    // The save itself refuses with the name's problem first.
    #expect(throws: TasksActionError("validation.projectNameRequired")) {
      try TasksRepository.checkedProject(" ", String(repeating: "b", count: 2001))
    }
    let (name, words) = try TasksRepository.checkedProject(" Office move ", "  ")
    #expect(name == "Office move" && words == nil)
  }
}
