import Foundation
import Testing

@testable import MahamKit

/// The switch "Also in Maham Tasks" on Maham One's Team page (`team_access`, `set_teammate`).
@Suite struct TasksAccessTests {
  private func repository(_ transport: HTTPTransport) -> TasksRepository {
    let auth = AuthService(config: testConfig, transport: transport, store: MemorySessionStore(signedInSession()))
    return TasksRepository(db: DatabaseClient(auth: auth, transport: transport))
  }

  private func access(_ status: Int, _ body: String) async throws -> TasksAccess? {
    try await repository(FakeTransport { _ in .init(status: status, body: body) }).teamAccess()
  }

  @Test func isReadForAnAdminAndHiddenFromEveryoneElse() async throws {
    let ready = try #require(
      try await access(
        200,
        #"{"state":"ready","people":[{"id":"u1","email":"dana@example.com"}],"invites":["huda@example.com"]}"#))
    #expect(ready.state == .ready)
    #expect(ready.place(userId: "u1", email: "changed@example.com") == .inside)
    #expect(ready.place(userId: nil, email: " Dana@example.com ") == .inside)
    #expect(ready.place(userId: "u2", email: "Huda@example.com") == .invited)
    // Another account that shares nothing but the look of an address in use is not in.
    #expect(ready.place(userId: "u3", email: "dana@example.com") == .outside)

    #expect(try await access(200, #"{"state":"setup","people":[],"invites":[]}"#)?.state == .setup)
    #expect(try await access(200, #"{"state":"code","people":[]}"#)?.state == .code)
    #expect(try await access(200, #"{"state":"none"}"#) == nil)
    // Before the database has the switch, or Maham Tasks at all.
    #expect(try await access(404, #"{"code":"PGRST202","message":"no function"}"#) == nil)
    #expect(try await access(406, #"{"code":"PGRST106","message":"no schema"}"#) == nil)
    await #expect(throws: MahamError.self) { try await access(500, #"{"message":"boom"}"#) }
  }

  @Test func turnsForAPersonOrAnAddress() async throws {
    let transport = FakeTransport { _ in .init(status: 200, body: #"{"status":"invited"}"#) }
    let place = try await repository(transport).setAccess(
      true, userId: "u2", email: "huda@example.com", name: "Huda Test")
    #expect(place == .invited)
    #expect(transport.sent.last?.path.hasSuffix("/rpc/set_teammate") == true)
    let off = FakeTransport { _ in .init(status: 200, body: #"{"status":"off"}"#) }
    #expect(try await repository(off).setAccess(false, userId: nil, email: "huda@example.com", name: nil) == .outside)
    let refused = FakeTransport { _ in .init(status: 403, body: #"{"code":"42501","message":"Only an admin"}"#) }
    await #expect(throws: MahamError.self) {
      try await repository(refused).setAccess(false, userId: "u1", email: "dana@example.com", name: nil)
    }
  }

  @Test func theTeamLeavesOutWhoeverIsLockedOut() async throws {
    let people = """
      [{"id":"u1","email":"a@example.com","role":"admin","access_off_at":null},
       {"id":"u2","email":"b@example.com","role":"member","access_off_at":"2026-12-28T09:00:00.123456+00:00"},
       {"id":"u3","email":"c@example.com","role":"member"}]
      """
    let transport = FakeTransport { _ in .init(status: 200, body: people) }
    #expect(try await repository(transport).team().map(\.id) == ["u1", "u3"])
  }
}
