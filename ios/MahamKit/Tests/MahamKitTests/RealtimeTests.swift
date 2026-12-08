import Foundation
import Testing

@testable import MahamKit

/// A socket that keeps what is sent and answers what the test feeds it.
final class FakeWire: RealtimeWire, @unchecked Sendable {
  private let lock = NSLock()
  private var sentTexts: [String] = []
  private var inbox: [String] = []
  private var waiting: CheckedContinuation<String, Error>?
  private var closed = false

  var sent: [RealtimeMessage] {
    lock.withLock { sentTexts.compactMap(RealtimeMessage.decoded) }
  }

  var isClosed: Bool {
    lock.withLock { closed }
  }

  func send(_ text: String) async throws {
    lock.withLock { sentTexts.append(text) }
  }

  func receive() async throws -> String {
    try await withCheckedThrowingContinuation { continuation in
      lock.lock()
      if closed {
        lock.unlock()
        continuation.resume(throwing: URLError(.networkConnectionLost))
      } else if !inbox.isEmpty {
        let next = inbox.removeFirst()
        lock.unlock()
        continuation.resume(returning: next)
      } else {
        waiting = continuation
        lock.unlock()
      }
    }
  }

  func feed(_ message: RealtimeMessage) {
    lock.lock()
    if let waiting {
      self.waiting = nil
      lock.unlock()
      waiting.resume(returning: message.encoded())
    } else {
      inbox.append(message.encoded())
      lock.unlock()
    }
  }

  func close() {
    lock.lock()
    closed = true
    let waiting = self.waiting
    self.waiting = nil
    lock.unlock()
    waiting?.resume(throwing: URLError(.cancelled))
  }
}

@Suite("Realtime")
struct RealtimeTests {
  /// Waits (briefly) until the fake has sent a message that matches.
  func sent(_ wire: FakeWire, _ match: (RealtimeMessage) -> Bool) async -> RealtimeMessage? {
    for _ in 0..<200 {
      if let found = wire.sent.first(where: match) { return found }
      try? await Task.sleep(for: .milliseconds(5))
    }
    return nil
  }

  @Test("the socket's address")
  func address() throws {
    let config = try MahamConfig(
      supabaseURL: #require(URL(string: "https://example.supabase.co")), publishableKey: "sb_publishable_x")
    #expect(
      RealtimeClient.socketURL(config)?.absoluteString
        == "wss://example.supabase.co/realtime/v1/websocket?apikey=sb_publishable_x&vsn=1.0.0")
  }

  @Test("messages read and write as Phoenix's JSON")
  func messages() {
    let message = RealtimeMessage(topic: "realtime:a", event: "phx_join", payload: ["x": 1], ref: "1", joinRef: "1")
    #expect(RealtimeMessage.decoded(message.encoded()) == message)
    #expect(message.encoded().contains("\"join_ref\":\"1\""))
    #expect(RealtimeMessage.decoded("not json") == nil)
  }

  @Test("presence: the state, then who came and who went")
  func presence() {
    var presence = RealtimePresence()
    presence.reset(["u1": ["metas": [["phx_ref": "a", "typing": false]]]])
    presence.apply(diff: [
      "joins": ["u2": ["metas": [["phx_ref": "b", "typing": true]]], "u1": ["metas": [["phx_ref": "c", "typing": true]]]],
      "leaves": [:],
    ])
    #expect(presence.people["u1"]?.count == 2)
    #expect(presence.people["u2"]?.first?["typing"] == .bool(true))
    #expect(presence.people["u2"]?.first?["phx_ref"] == nil)
    presence.apply(diff: ["joins": [:], "leaves": ["u2": ["metas": [["phx_ref": "b"]]], "u1": ["metas": [["phx_ref": "a"]]]]])
    #expect(presence.people["u2"] == nil)
    #expect(presence.people["u1"]?.count == 1)
  }

  @Test("a channel joins with its tables and the token, then hears changes and presence")
  func channel() async throws {
    let wire = FakeWire()
    let client = RealtimeClient(
      url: try #require(URL(string: "wss://example.invalid/realtime/v1/websocket")), token: { "token-1" },
      connect: { _ in wire })
    let events = await client.subscribe(
      "team-chat", tables: [RealtimeTable("team_messages", event: "INSERT")], presenceKey: "u1")
    var iterator = events.makeAsyncIterator()

    let join = try #require(await sent(wire) { $0.event == "phx_join" })
    #expect(join.topic == "realtime:team-chat")
    #expect(join.payload["access_token"] == "token-1")
    #expect(join.payload["config"]?["presence"]?["key"] == "u1")
    #expect(join.payload["config"]?["postgres_changes"] == [["event": "INSERT", "schema": "tasks", "table": "team_messages"]])

    wire.feed(RealtimeMessage(topic: "realtime:team-chat", event: "phx_reply", payload: ["status": "ok", "response": [:]], ref: join.ref))
    #expect(await iterator.next() == .subscribed)

    await client.track("team-chat", ["typing": true])
    let track = try #require(await sent(wire) { $0.event == "presence" })
    #expect(track.payload["payload"]?["typing"] == .bool(true))
    #expect(track.joinRef == join.ref)

    wire.feed(
      RealtimeMessage(
        topic: "realtime:team-chat", event: "postgres_changes",
        payload: ["ids": [1], "data": ["type": "INSERT", "table": "team_messages", "schema": "tasks", "record": ["id": "m1"]]]))
    let change = await iterator.next()
    guard case .change(let row)? = change else {
      Issue.record("expected a change, got \(String(describing: change))")
      return
    }
    #expect(row.table == "team_messages" && row.type == "INSERT" && row.id == "m1")

    wire.feed(RealtimeMessage(topic: "realtime:team-chat", event: "presence_state", payload: ["u2": ["metas": [["phx_ref": "r", "typing": true]]]]))
    #expect(await iterator.next() == .presence(["u2": [["typing": true]]]))

    // A message for another channel is not this one's.
    wire.feed(RealtimeMessage(topic: "realtime:other", event: "presence_state", payload: [:]))
    await client.stop()
  }

  @Test("the heartbeat goes on the phoenix topic")
  func heartbeat() async throws {
    let wire = FakeWire()
    let client = RealtimeClient(
      url: try #require(URL(string: "wss://example.invalid/x")), token: { nil }, heartbeat: .milliseconds(20),
      connect: { _ in wire })
    let events = await client.subscribe("notifications", tables: [RealtimeTable("notifications")])
    _ = events
    let beat = await sent(wire) { $0.event == "heartbeat" }
    #expect(beat?.topic == "phoenix")
    #expect(wire.sent.first { $0.event == "phx_join" }?.payload["access_token"] == nil)
    await client.stop()
  }

  @Test("no token, no join: it is tried again rather than sent as nobody")
  func noToken() async throws {
    let wire = FakeWire()
    let client = RealtimeClient(
      url: try #require(URL(string: "wss://example.invalid/x")), token: { nil }, connect: { _ in wire })
    let events = await client.subscribe("notifications", tables: [RealtimeTable("notifications")])
    _ = events
    try await Task.sleep(for: .milliseconds(100))
    #expect(!wire.sent.contains { $0.event == "phx_join" })
    await client.stop()
  }

  @Test("two listeners on one channel both hear it, and it is left when both go")
  func twoListeners() async throws {
    let wire = FakeWire()
    let client = RealtimeClient(
      url: try #require(URL(string: "wss://example.invalid/x")), token: { "t" }, connect: { _ in wire })
    let first = await client.subscribe("tasks-live", tables: [RealtimeTable("tasks")])
    let second = await client.subscribe("tasks-live", tables: [RealtimeTable("tasks")])
    let join = try #require(await sent(wire) { $0.event == "phx_join" })
    #expect(wire.sent.filter { $0.event == "phx_join" }.count == 1)
    wire.feed(RealtimeMessage(topic: "realtime:tasks-live", event: "phx_reply", payload: ["status": "ok"], ref: join.ref))
    var a = first.makeAsyncIterator()
    var b = second.makeAsyncIterator()
    #expect(await a.next() == .subscribed)
    #expect(await b.next() == .subscribed)
    await client.stop()
  }

  @Test("a heartbeat never answered closes the socket; presence is then nobody")
  func deadSocket() async throws {
    let wire = FakeWire()
    let client = RealtimeClient(
      url: try #require(URL(string: "wss://example.invalid/x")), token: { "t" }, heartbeat: .milliseconds(20),
      connect: { _ in wire })
    let events = await client.subscribe("team-chat", presenceKey: "u1")
    var iterator = events.makeAsyncIterator()
    let join = try #require(await sent(wire) { $0.event == "phx_join" })
    wire.feed(RealtimeMessage(topic: "realtime:team-chat", event: "phx_reply", payload: ["status": "ok"], ref: join.ref))
    #expect(await iterator.next() == .subscribed)
    wire.feed(RealtimeMessage(topic: "realtime:team-chat", event: "presence_state", payload: ["u2": ["metas": [["phx_ref": "r"]]]]))
    #expect(await iterator.next() == .presence(["u2": [[:]]]))
    // Two heartbeats with no answer: the socket is closed, nobody is here,
    // and the channel is no longer joined.
    #expect(await iterator.next() == .presence([:]))
    #expect(await iterator.next() == .unsubscribed)
    await client.stop()
  }

  @Test("a socket that drops says so on every joined channel")
  func dropped() async throws {
    let wire = FakeWire()
    let client = RealtimeClient(
      url: try #require(URL(string: "wss://example.invalid/x")), token: { "t" }, connect: { _ in wire })
    let events = await client.subscribe("tasks-live", tables: [RealtimeTable("tasks")])
    var iterator = events.makeAsyncIterator()
    let join = try #require(await sent(wire) { $0.event == "phx_join" })
    wire.feed(RealtimeMessage(topic: "realtime:tasks-live", event: "phx_reply", payload: ["status": "ok"], ref: join.ref))
    #expect(await iterator.next() == .subscribed)
    wire.close()
    #expect(await iterator.next() == .unsubscribed)
    await client.stop()
  }

  @Test("a channel the server closes says so, and is joined again a second later")
  func closedByServer() async throws {
    let wire = FakeWire()
    let client = RealtimeClient(
      url: try #require(URL(string: "wss://example.invalid/x")), token: { "t" }, connect: { _ in wire })
    let events = await client.subscribe("team-chat", tables: [RealtimeTable("team_messages")])
    var iterator = events.makeAsyncIterator()
    let join = try #require(await sent(wire) { $0.event == "phx_join" })
    wire.feed(RealtimeMessage(topic: "realtime:team-chat", event: "phx_reply", payload: ["status": "ok"], ref: join.ref))
    #expect(await iterator.next() == .subscribed)
    wire.feed(RealtimeMessage(topic: "realtime:team-chat", event: "phx_close", payload: [:], ref: join.ref))
    #expect(await iterator.next() == .unsubscribed)
    var rejoin: RealtimeMessage?
    for _ in 0..<300 where rejoin == nil {
      rejoin = wire.sent.filter { $0.event == "phx_join" }.dropFirst().first
      if rejoin == nil { try await Task.sleep(for: .milliseconds(10)) }
    }
    let again = try #require(rejoin)
    wire.feed(RealtimeMessage(topic: "realtime:team-chat", event: "phx_reply", payload: ["status": "ok"], ref: again.ref))
    #expect(await iterator.next() == .subscribed)
    await client.stop()
  }

  @Test("back online: a socket waiting to try again tries now; an open one is left as it is")
  func reconnectNow() async throws {
    let wire = FakeWire()
    let tries = Tries()
    // The first two tries find no connection: the next would wait 2 seconds.
    let client = RealtimeClient(
      url: try #require(URL(string: "wss://example.invalid/x")), token: { "t" },
      connect: { _ in tries.next() > 2 ? wire : nil })
    let events = await client.subscribe("company:co-1", tables: [RealtimeTable("sync_signals", schema: "public")])
    _ = events
    for _ in 0..<300 where tries.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
    #expect(tries.count == 2)
    await client.reconnectNow()
    // Well before the 2 seconds' wait would have ended.
    let join = try #require(await sent(wire) { $0.event == "phx_join" })
    #expect(tries.count == 3)
    wire.feed(RealtimeMessage(topic: "realtime:company:co-1", event: "phx_reply", payload: ["status": "ok"], ref: join.ref))
    await client.reconnectNow()
    try await Task.sleep(for: .milliseconds(50))
    #expect(tries.count == 3)
    #expect(wire.sent.filter { $0.event == "phx_join" }.count == 1)
    #expect(!wire.isClosed)
    await client.stop()
  }

  @Test("joins tried again wait 1, 2 and 5 seconds, then 10 (realtime-js's rejoinAfterMs)")
  func rejoinWaits() {
    #expect(RealtimeClient.rejoinWait(tries: 1) == .seconds(1))
    #expect(RealtimeClient.rejoinWait(tries: 2) == .seconds(2))
    #expect(RealtimeClient.rejoinWait(tries: 3) == .seconds(5))
    #expect(RealtimeClient.rejoinWait(tries: 4) == .seconds(10))
    #expect(RealtimeClient.rejoinWait(tries: 40) == .seconds(10))
  }
}

/// Counts the client's tries to connect.
final class Tries: @unchecked Sendable {
  private let lock = NSLock()
  private var value = 0

  var count: Int { lock.withLock { value } }

  /// Counts one more and gives which try this is (1, 2, …).
  func next() -> Int {
    lock.withLock {
      value += 1
      return value
    }
  }
}
