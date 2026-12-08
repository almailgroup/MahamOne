import Foundation
import Testing

@testable import MahamKit

/// The cloud's change signals and the connection coming back, after
/// src/cloud/manager.ts (`watch` → `schedule(id, 500)`, `online` → `syncAll()`)
/// and src/cloud/supabase-api.ts (`watch`).
@Suite("Sync: the cloud's signals and the connection")
struct SyncSignalTests {
  func engine(
    _ cloud: FakeCloud, clock: ManualClock, writable: Set<String> = [],
    wrap: (@Sendable (Mirror, any CloudAPI) -> any CloudAPI)? = nil
  ) async throws -> SyncEngine {
    var configuration = SyncConfiguration()
    configuration.clock = clock
    configuration.random = { 0.5 }
    configuration.writableKinds = writable
    return try await downloadedEngine(cloud, configuration: configuration, wrap: wrap)
  }

  /// The client a company's signals come on, over a fake socket.
  func client(_ wire: FakeWire, token: String? = "token-owner") throws -> RealtimeClient {
    RealtimeClient(
      url: try #require(URL(string: "wss://example.invalid/realtime/v1/websocket")), token: { token },
      connect: { _ in wire })
  }

  /// Waits (briefly) until the fake has sent a message that matches.
  func sent(_ wire: FakeWire, _ match: (RealtimeMessage) -> Bool) async -> RealtimeMessage? {
    for _ in 0..<200 {
      if let found = wire.sent.first(where: match) { return found }
      try? await Task.sleep(for: .milliseconds(5))
    }
    return nil
  }

  /// Starts listening and answers the join as the server does.
  func listen(_ engine: SyncEngine, on client: RealtimeClient, wire: FakeWire) async throws -> Task<Void, Never> {
    let listening = Task { await engine.listenForSignals(on: client) }
    let join = try #require(await sent(wire) { $0.event == "phx_join" })
    wire.feed(RealtimeMessage(topic: join.topic, event: "phx_reply", payload: ["status": "ok", "response": [:]], ref: join.ref))
    return listening
  }

  @Test("the website's channel: every change of the company's row in public.sync_signals, joined with the person's token")
  func channel() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let engine = try await engine(cloud, clock: ManualClock())
    let channel = SyncEngine.signalChannel(company: CO)
    #expect(channel.name == "company:co-1")
    let wire = FakeWire()
    let client = try client(wire)
    let listening = Task { await engine.listenForSignals(on: client) }
    let join = try #require(await sent(wire) { $0.event == "phx_join" })
    #expect(join.topic == "realtime:company:co-1")
    #expect(join.payload["access_token"] == "token-owner")
    #expect(
      join.payload["config"]?["postgres_changes"]
        == [["event": "*", "schema": "public", "table": "sync_signals", "filter": "company_id=eq.co-1"]])
    #expect(join.payload["config"]?["private"] == .bool(false))
    #expect(join.payload["config"]?["presence"]?["enabled"] == .bool(false))
    wire.feed(RealtimeMessage(topic: join.topic, event: "phx_reply", payload: ["status": "ok"], ref: join.ref))
    try await Task.sleep(for: .milliseconds(50))
    // Put down (the company closes, signing out, the background): the
    // channel is left and, with nothing else on it, the socket closed.
    listening.cancel()
    let leave = try #require(await sent(wire) { $0.event == "phx_leave" })
    #expect(leave.topic == "realtime:company:co-1")
    #expect(await eventually { wire.isClosed })
    await client.stop()
  }

  @Test("no session, no join: never joined as nobody, nothing synced")
  func noToken() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let engine = try await engine(cloud, clock: ManualClock())
    let wire = FakeWire()
    let client = try client(wire, token: nil)
    let listening = Task { await engine.listenForSignals(on: client) }
    try await Task.sleep(for: .milliseconds(100))
    #expect(!wire.sent.contains { $0.event == "phx_join" })
    listening.cancel()
    await client.stop()
  }

  @Test("listening again after the app was away: the join itself catches up; the first join doesn't")
  func catchUpOnJoin() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let clock = ManualClock()
    let engine = try await engine(cloud, clock: clock)
    let before = await engine.syncsFinished
    await engine.start()
    #expect(await eventually { await engine.syncsFinished == before + 1 })
    // The company's first join: its opening sync is done, no other.
    let wire = FakeWire()
    let opening = try client(wire)
    let first = try await listen(engine, on: opening, wire: wire)
    try await Task.sleep(for: .milliseconds(50))
    #expect(await engine.signalsHeard == 0)
    first.cancel()
    await opening.stop()
    // Back from the background: a teammate changed something meanwhile.
    cloud.seed(CO, "clients", record("c-away", ["name": "While away"]))
    let wire2 = FakeWire()
    let back = try client(wire2)
    let again = Task { await engine.listenForSignals(on: back, catchUp: true) }
    let join = try #require(await sent(wire2) { $0.event == "phx_join" })
    wire2.feed(RealtimeMessage(topic: join.topic, event: "phx_reply", payload: ["status": "ok", "response": [:]], ref: join.ref))
    #expect(await eventually { await engine.signalsHeard == 1 })
    #expect(await eventually { clock.pending.contains(0.5) })
    clock.advance(0.5)
    #expect(await eventually { await engine.syncsFinished == before + 2 })
    #expect(engine.mirror.record("clients", "c-away")?["name"] == "While away")
    again.cancel()
    await back.stop()
  }

  @Test("a signal syncs half a second later; signals that come together make one sync")
  func signals() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let clock = ManualClock()
    let engine = try await engine(cloud, clock: clock)
    let before = await engine.syncsFinished
    await engine.start()
    #expect(await eventually { await engine.syncsFinished == before + 1 })
    let wire = FakeWire()
    let client = try client(wire)
    let listening = try await listen(engine, on: client, wire: wire)

    // A teammate's change: the cloud's word comes, and the sync half a second later brings it.
    cloud.seed(CO, "clients", record("c-team", ["name": "From the team"]))
    wire.feed(signalMessage(rev: 20))
    #expect(await eventually { await engine.signalsHeard == 1 })
    #expect(await eventually { clock.pending.contains(0.5) })
    clock.advance(0.2)
    wire.feed(signalMessage(rev: 21))
    wire.feed(signalMessage(rev: 22))
    #expect(await eventually { await engine.signalsHeard == 3 })
    // The first one's time holds.
    #expect(clock.pending.filter { $0 < 1 }.count == 1)
    #expect(clock.pending.contains { abs($0 - 0.3) < 0.0001 })
    clock.advance(0.3)
    #expect(await eventually { await engine.syncsFinished == before + 2 })
    #expect(engine.mirror.record("clients", "c-team")?["name"] == "From the team")
    try await Task.sleep(nanoseconds: 50_000_000)
    #expect(await engine.syncsFinished == before + 2)
    #expect(clock.pending.allSatisfy { $0 > 50 })
    // A change of another table on the channel (there is none) is not a signal.
    wire.feed(
      RealtimeMessage(
        topic: "realtime:company:co-1", event: "postgres_changes",
        payload: ["ids": [1], "data": ["type": "UPDATE", "table": "records", "schema": "public", "record": [:]]]))
    try await Task.sleep(nanoseconds: 50_000_000)
    #expect(await engine.signalsHeard == 3)
    listening.cancel()
    await engine.stop()
    await client.stop()
  }

  @Test("signals heard while a sync runs make one more sync after it")
  func duringSync() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let clock = ManualClock()
    let gate = Gate()
    let engine = try await engine(cloud, clock: clock) { _, base in
      InterceptedAPI(base: base, afterPull: { _ in await gate.pass() })
    }
    let before = await engine.syncsFinished
    await engine.start()
    #expect(await eventually { await engine.syncsFinished == before + 1 })
    let wire = FakeWire()
    let client = try client(wire)
    let listening = try await listen(engine, on: client, wire: wire)

    await gate.close()
    wire.feed(signalMessage(rev: 20))
    #expect(await eventually { clock.pending.contains(0.5) })
    clock.advance(0.5)
    // The sync is under way, held in its pull.
    #expect(await eventually { await gate.held == 1 })
    for rev in 21...23 { wire.feed(signalMessage(rev: rev)) }
    #expect(await eventually { await engine.signalsHeard == 4 })
    #expect(await eventually { clock.pending.contains(0.5) })
    clock.advance(0.5)
    try await Task.sleep(nanoseconds: 20_000_000)
    await gate.open()
    #expect(await eventually { await engine.syncsFinished == before + 3 })
    try await Task.sleep(nanoseconds: 50_000_000)
    #expect(await engine.syncsFinished == before + 3)
    #expect(clock.pending.allSatisfy { $0 > 50 })
    listening.cancel()
    await engine.stop()
    await client.stop()
  }

  @Test("the signal of this device's own push brings one more sync, then nothing: no loop")
  func ownWrite() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let clock = ManualClock()
    let wire = FakeWire()
    let written = Tries()
    // The server: a push that writes something bumps the company's signal,
    // which Realtime sends to every member listening, the writer too.
    let engine = try await engine(cloud, clock: clock, writable: ["clients"]) { _, base in
      SignallingAPI(base: base) {
        _ = written.next()
        wire.feed(signalMessage(rev: 100))
      }
    }
    let before = await engine.syncsFinished
    await engine.start()
    #expect(await eventually { await engine.syncsFinished == before + 1 })
    let client = try client(wire)
    let listening = try await listen(engine, on: client, wire: wire)

    try await engine.perform(group: [.put(table: "clients", record: record("c9", ["name": "Made here"]))])
    #expect(await eventually { clock.pending.contains(1) })
    clock.advance(1)
    #expect(await eventually { await engine.syncsFinished == before + 2 })
    #expect(cloud.record(CO, "clients", "c9") != nil)
    #expect(await eventually { await engine.signalsHeard == 1 })
    #expect(await eventually { clock.pending.contains(0.5) })
    clock.advance(0.5)
    #expect(await eventually { await engine.syncsFinished == before + 3 })
    // That sync sent nothing: no new signal, no further sync.
    try await Task.sleep(nanoseconds: 50_000_000)
    #expect(written.count == 1)
    #expect(await engine.signalsHeard == 1)
    #expect(await engine.syncsFinished == before + 3)
    #expect(clock.pending.allSatisfy { $0 > 50 })
    #expect(engine.mirror.outbox.isEmpty)
    listening.cancel()
    await engine.stop()
    await client.stop()
  }

  @Test("a server without the signal refuses the channel: nothing said, the minute's sync goes on")
  func noSignalOnServer() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let clock = ManualClock()
    let engine = try await engine(cloud, clock: clock)
    let before = await engine.syncsFinished
    await engine.start()
    #expect(await eventually { await engine.syncsFinished == before + 1 })
    let wire = FakeWire()
    let client = try client(wire)
    let listening = Task { await engine.listenForSignals(on: client) }
    let join = try #require(await sent(wire) { $0.event == "phx_join" })
    // Realtime's words for a table it doesn't publish, then the join refused.
    wire.feed(
      RealtimeMessage(
        topic: join.topic, event: "system",
        payload: [
          "extension": "postgres_changes", "status": "error",
          "message": "Unable to subscribe to changes with given parameters.",
        ]))
    wire.feed(RealtimeMessage(topic: join.topic, event: "phx_reply", payload: ["status": "error", "response": ["reason": "x"]], ref: join.ref))
    try await Task.sleep(nanoseconds: 50_000_000)
    #expect(await engine.signalsHeard == 0)
    #expect(clock.pending == [60])
    #expect(await engine.status.phase == .idle)
    clock.advance(60)
    #expect(await eventually { await engine.syncsFinished == before + 2 })
    #expect(await engine.status.phase == .idle)
    #expect(await engine.status.error == nil)
    listening.cancel()
    await engine.stop()
    await client.stop()
  }

  @Test("the connection coming back syncs now, in view or not, cutting a retry's wait short")
  func backOnline() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let clock = ManualClock()
    let engine = try await engine(cloud, clock: clock)
    let before = await engine.syncsFinished
    await engine.start()
    #expect(await eventually { await engine.syncsFinished == before + 1 })
    #expect(await eventually { clock.pending == [60] })
    // Offline: the minute's sync fails and is tried again in 2 s.
    cloud.offline = true
    clock.advance(60)
    #expect(await eventually { await engine.syncsFinished == before + 2 })
    #expect(await engine.status.phase == .offline)
    #expect(await eventually { clock.pending.contains(2) })
    await engine.appWentToBackground()
    #expect(await eventually { clock.pending == [2] })
    // Back online (the web's `online`, which doesn't look at the page's
    // visibility): a sync now, not when the retry's wait ends.
    cloud.offline = false
    await engine.networkBecameAvailable()
    #expect(await eventually { await engine.syncsFinished == before + 3 })
    #expect(await engine.status.phase == .idle)
    // The retry's timer gave way to it; in the background there is no minute.
    #expect(await eventually { clock.pending.isEmpty })
    await engine.stop()
  }

  @Test("the web's online event: once each time the connection comes back, never for the first answer")
  func onlineWatch() {
    /// What each of the system's answers comes to.
    func cameBack(_ answers: [Bool]) -> [Bool] {
      var watch = OnlineWatch()
      return answers.map { watch.update($0) }
    }
    #expect(OnlineWatch().online)
    #expect(cameBack([true, false, false, true, true, false, true]) == [false, false, false, true, false, false, true])
    #expect(cameBack([false, true]) == [false, true])
    #expect(cameBack([true, true, true]) == [false, false, false])
  }
}

/// A change of the company's row in sync_signals, as Realtime sends it.
func signalMessage(rev: Int) -> RealtimeMessage {
  RealtimeMessage(
    topic: "realtime:company:\(CO)", event: "postgres_changes",
    payload: [
      "ids": [1],
      "data": [
        "schema": "public", "table": "sync_signals", "type": "UPDATE",
        "commit_timestamp": "2026-12-08T10:00:00.000Z",
        "record": ["company_id": .string(CO), "rev": .number(Double(rev)), "updated_at": "2026-12-08T10:00:00Z"],
        "old_record": ["company_id": .string(CO)], "errors": nil,
      ],
    ])
}

/// Holds a sync in its pull until the test lets it go.
actor Gate {
  private var shut = false
  private var waiting: [CheckedContinuation<Void, Never>] = []
  /// Pulls held now.
  var held: Int { waiting.count }

  func close() { shut = true }

  func open() {
    shut = false
    let all = waiting
    waiting = []
    for continuation in all { continuation.resume() }
  }

  func pass() async {
    guard shut else { return }
    await withCheckedContinuation { waiting.append($0) }
  }
}

/// The cloud with the server's signal: a write that changed something
/// (push_records, patch_company, reserve_number) bumps `sync_signals`.
struct SignallingAPI: CloudAPI {
  let base: any CloudAPI
  let signal: @Sendable () -> Void

  func myCompanies() async throws -> [CloudCompany] { try await base.myCompanies() }
  func pushRecords(company: String, changes: [PushChange]) async throws -> [PushResult] {
    let results = try await base.pushRecords(company: company, changes: changes)
    if results.contains(where: { ($0.rev ?? 0) > 0 }) { signal() }
    return results
  }
  func pullRecords(company: String, since: Int64, limit: Int) async throws -> [PulledRow] {
    try await base.pullRecords(company: company, since: since, limit: limit)
  }
  func recordIds(company: String, after: RecordKey?, limit: Int, table: String?) async throws -> [RecordKey] {
    try await base.recordIds(company: company, after: after, limit: limit, table: table)
  }
  func syncInfo(company: String) async throws -> SyncInfo { try await base.syncInfo(company: company) }
  func getRecord(company: String, table: String, id: String) async throws -> CloudRecord? {
    try await base.getRecord(company: company, table: table, id: id)
  }
  func recordsAfter(company: String, since: Int64, limit: Int) async throws -> [PulledRow] {
    try await base.recordsAfter(company: company, since: since, limit: limit)
  }
  func patchCompany(company: String, ops: [CompanyOp]) async throws -> CompanyPatchResult? {
    let result = try await base.patchCompany(company: company, ops: ops)
    if result != nil { signal() }
    return result
  }
  func reserveNumber(company: String, kind: String, date: String, min: Int64) async throws -> ReservedCounter? {
    let result = try await base.reserveNumber(company: company, kind: kind, date: date, min: min)
    if result != nil { signal() }
    return result
  }
  func serverFeatures(company: String) async throws -> [String] { try await base.serverFeatures(company: company) }
  func myPermissions(company: String) async throws -> MyPermissions? { try await base.myPermissions(company: company) }
}
