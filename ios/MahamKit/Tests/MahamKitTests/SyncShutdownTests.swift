import Foundation
import Synchronization
import Testing

@testable import MahamKit

/// A view of the cloud whose pushes wait until the test lets them through,
/// and end as a request cut off does when their task is cancelled.
struct HeldAPI: CloudAPI {
  final class Hold: Sendable {
    private let state = Mutex<(open: Bool, arrived: Int)>((false, 0))
    var isOpen: Bool { state.withLock { $0.open } }
    var arrived: Int { state.withLock { $0.arrived } }
    func arrive() { state.withLock { $0.arrived += 1 } }
    func open() { state.withLock { $0.open = true } }
  }

  let base: any CloudAPI
  let hold: Hold
  /// When given, my_companies waits too, and answers even when its task was
  /// cancelled meanwhile (an answer that was already on its way).
  var list: Hold?

  func pushRecords(company: String, changes: [PushChange]) async throws -> [PushResult] {
    hold.arrive()
    while !hold.isOpen { try await Task.sleep(nanoseconds: 2_000_000) }
    return try await base.pushRecords(company: company, changes: changes)
  }

  func myCompanies() async throws -> [CloudCompany] {
    if let list {
      list.arrive()
      while !list.isOpen {
        if Task.isCancelled { await Task.yield() } else { try? await Task.sleep(nanoseconds: 2_000_000) }
      }
    }
    return try await base.myCompanies()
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
    try await base.patchCompany(company: company, ops: ops)
  }
  func reserveNumber(company: String, kind: String, date: String, min: Int64) async throws -> ReservedCounter? {
    try await base.reserveNumber(company: company, kind: kind, date: date, min: min)
  }
  func serverFeatures(company: String) async throws -> [String] { try await base.serverFeatures(company: company) }
  func myPermissions(company: String) async throws -> MyPermissions? { try await base.myPermissions(company: company) }
}

@Suite("Sync: stopping for good (signing out)")
struct SyncShutdownTests {
  @Test("waits for the request on its way and keeps its answer; nothing is asked or saved afterwards")
  func waitsForTheRequest() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let gate = HeldAPI.Hold()
    var configuration = SyncConfiguration()
    configuration.writableKinds = ["clients"]
    let engine = try await downloadedEngine(
      cloud, configuration: configuration, wrap: { _, base in HeldAPI(base: base, hold: gate) })
    try await engine.perform(group: [.put(table: "clients", record: record("c9", ["name": "Fahaheel Marine"]))])
    // A sync is sending the change when the person signs out.
    let syncing = Task { try? await engine.sync() }
    #expect(await eventually { gate.arrived == 1 })
    let stopping = Task { await engine.shutDown(grace: 30) }
    #expect(await eventually { await engine.closed })
    #expect(engine.mirror.outbox.count == 1)
    // The cloud answers: the change was taken, and is not kept to be sent again.
    gate.open()
    await stopping.value
    _ = await syncing.value
    #expect(cloud.record(CO, "clients", "c9")?["name"] == "Fahaheel Marine")
    #expect(engine.mirror.outbox.isEmpty)
    #expect(cloud.pushes.count == 1)

    // Shut down: no request starts, no timer runs, nothing is saved through it.
    let calls = cloud.calls.count
    _ = try await engine.sync()
    await engine.start()
    await engine.refreshMembership()
    await engine.appBecameActive()
    #expect(await engine.reserveNumber(kind: "invoice", date: "2026-11-30", min: 1) == nil)
    await engine.apply(membership: [])
    try await Task.sleep(nanoseconds: 20_000_000)
    #expect(cloud.calls.count == calls)
    #expect(engine.mirror.state.status == .ready)
    await #expect(throws: SyncWriteError.self) {
      try await engine.perform(group: [.put(table: "clients", record: record("c10", ["name": "Late"]))])
    }
    #expect(engine.mirror.record("clients", "c10") == nil)
  }

  @Test("a request that doesn't answer in time is cut off: its change stays queued, as it was, and goes at the next sign-in")
  func cutsOff() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let hold = HeldAPI.Hold()
    let directory = temporaryDirectory()
    var configuration = SyncConfiguration()
    configuration.writableKinds = ["clients"]
    let engine = try await downloadedEngine(
      cloud, configuration: configuration, wrap: { _, base in HeldAPI(base: base, hold: hold) }, directory: directory)
    try await engine.perform(group: [.put(table: "clients", record: record("c9", ["name": "Fahaheel Marine"]))])
    let before = engine.mirror.state
    let syncing = Task { try? await engine.sync() }
    #expect(await eventually { hold.arrived == 1 })
    await engine.shutDown(grace: 0)
    _ = await syncing.value
    // Not sent, not refused, and no error noted: the copy is as it was.
    #expect(cloud.record(CO, "clients", "c9") == nil)
    #expect(engine.mirror.outbox.count == 1)
    #expect(engine.mirror.parkedEntries.isEmpty)
    #expect(engine.mirror.state == before)
    // Kept at sign-out, and sent once by the same account's next engine.
    #expect(MirrorFolders.owed(by: directory) == MirrorFolders.Owed(changes: 1, files: 0))
    hold.open()
    let next = SyncEngine(
      mirror: try Mirror.open(directory: directory), api: cloud.client(OWNER), userId: OWNER, configuration: configuration)
    try await next.sync()
    #expect(cloud.record(CO, "clients", "c9")?["name"] == "Fahaheel Marine")
    #expect(cloud.pushes.count == 1)
    #expect(next.mirror.outbox.isEmpty)
  }

  @Test("what the cloud answers after the shut-down began is not taken for the account's removal")
  func lateRefusal() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    let hold = HeldAPI.Hold()
    var configuration = SyncConfiguration()
    configuration.writableKinds = ["clients"]
    let engine = try await downloadedEngine(
      cloud, configuration: configuration, wrap: { _, base in HeldAPI(base: base, hold: hold) })
    try await engine.perform(group: [.put(table: "clients", record: record("c9", ["name": "Fahaheel Marine"]))])
    let syncing = Task { try? await engine.sync() }
    #expect(await eventually { hold.arrived == 1 })
    let stopping = Task { await engine.shutDown(grace: 30) }
    #expect(await eventually { await engine.closed })
    // The request ends up answered as for someone who isn't in the company.
    cloud.failNext("pushRecords", .notMember)
    hold.open()
    await stopping.value
    _ = await syncing.value
    try await Task.sleep(nanoseconds: 20_000_000)
    #expect(engine.mirror.state.status == .ready)
    #expect(engine.mirror.state.lastError == nil)
    #expect(engine.mirror.outbox.count == 1)
    #expect(engine.mirror.parkedEntries.isEmpty)
  }

  @Test("a copy marked removed that still holds changes carries on once the account is in the company again")
  func rejoin() async throws {
    let cloud = FakeCloud()
    seedCompany(cloud)
    var configuration = SyncConfiguration()
    configuration.writableKinds = ["clients"]
    let engine = try await downloadedEngine(cloud, configuration: configuration)
    cloud.offline = true
    try await engine.perform(group: [.put(table: "clients", record: record("c9", ["name": "Fahaheel Marine"]))])
    cloud.offline = false
    // Removed from the company: the copy is marked, its change stays.
    cloud.removeMember(CO, OWNER)
    _ = try? await engine.sync()
    #expect(engine.mirror.state.status == .removed)
    #expect(engine.mirror.outbox.count == 1)
    // Meanwhile the others go on working.
    cloud.seed(CO, "clients", record("c4", ["name": "Jahra Supplies"]))
    cloud.remove(CO, "clients", "c2")
    // Invited again, as an admin: the copy carries on and sends what it held.
    cloud.addMember(CO, OWNER, .admin)
    try await engine.rejoin()
    #expect(engine.mirror.state.status == .ready)
    #expect(engine.mirror.state.removedReason == nil)
    await engine.apply(membership: [CloudCompany(id: CO, name: "Al Mail Trading", role: .admin)])
    #expect(engine.mirror.state.role == .admin)
    try await engine.sync()
    #expect(cloud.record(CO, "clients", "c9")?["name"] == "Fahaheel Marine")
    #expect(engine.mirror.outbox.isEmpty)
    #expect(engine.mirror.record("clients", "c4") != nil)
    #expect(engine.mirror.record("clients", "c2") == nil)
    #expect(engine.mirror.everything()["clients"] == cloud.visible(to: OWNER)["clients"])
    // A copy that isn't marked removed is left as it is.
    let state = engine.mirror.state
    try await engine.rejoin()
    #expect(engine.mirror.state == state)
  }

  /// A device of the accountant whose copy was marked removed with one
  /// change never sent, opened again from disk as the app does at launch.
  private func removedCopy(
    _ cloud: FakeCloud, configuration: SyncConfiguration, wrap: (@Sendable (any CloudAPI) -> any CloudAPI)? = nil
  ) async throws -> SyncEngine {
    seedCompany(cloud)
    cloud.addMember(CO, ACCOUNTANT, .accountant)
    let directory = temporaryDirectory()
    let first = try await downloadedEngine(
      cloud, user: ACCOUNTANT, role: .accountant, configuration: configuration, directory: directory)
    cloud.offline = true
    try await first.perform(group: [.put(table: "clients", record: record("c9", ["name": "Fahaheel Marine"]))])
    cloud.offline = false
    // The owner removes the accountant: the copy is marked, its change stays.
    cloud.removeMember(CO, ACCOUNTANT)
    _ = try? await first.sync()
    #expect(first.mirror.state.status == .removed)
    await first.shutDown(grace: 0)
    let base = cloud.client(ACCOUNTANT)
    return SyncEngine(
      mirror: try Mirror.open(directory: directory), api: wrap?(base) ?? base, userId: ACCOUNTANT,
      configuration: configuration)
  }

  @Test("a copy marked removed is taken up again only on the cloud's own word, asked then: not offline, not while the cloud doesn't list the company")
  func rejoinOnlyOnTheCloudsWord() async throws {
    let cloud = FakeCloud()
    var configuration = SyncConfiguration()
    configuration.writableKinds = ["clients"]
    let engine = try await removedCopy(cloud, configuration: configuration)
    let marked = engine.mirror.state
    #expect(marked.status == .removed)
    #expect(marked.role == .accountant)
    #expect(engine.mirror.record("employees", "e1") != nil)
    // The one time it was sent, the cloud refused the account.
    let sent = cloud.pushes.count

    // Opened offline (the companies list on the device is the one kept from
    // the last run): the cloud can't be asked, and the copy stays as it is.
    cloud.offline = true
    #expect(await engine.rejoinIfMember() == .unknown(.offline))
    #expect(engine.mirror.state == marked)
    #expect(engine.mirror.outbox.count == 1)
    // Online, the cloud doesn't answer, then doesn't list the company: the same.
    cloud.offline = false
    cloud.failNext("myCompanies", .server)
    #expect(await engine.rejoinIfMember() == .unknown(.server))
    #expect(await engine.rejoinIfMember() == .notMember)
    #expect(engine.mirror.state == marked)
    #expect(engine.mirror.outbox.count == 1)
    // Still marked: nothing of it is sent.
    try await engine.sync()
    #expect(cloud.pushes.count == sent)
    #expect(cloud.record(CO, "clients", "c9") == nil)

    // Invited again, as staff: the copy takes that role first (payroll and
    // people data leave it), carries on, and sends what it held.
    cloud.addMember(CO, ACCOUNTANT, .staff)
    #expect(await engine.rejoinIfMember() == .rejoined)
    #expect(engine.mirror.state.status == .ready)
    #expect(engine.mirror.state.removedReason == nil)
    #expect(engine.mirror.state.role == .staff)
    for (table, id) in privateIds { #expect(engine.mirror.record(table, id) == nil) }
    #expect(engine.mirror.outbox.count == 1)
    try await engine.sync()
    #expect(cloud.record(CO, "clients", "c9")?["name"] == "Fahaheel Marine")
    #expect(cloud.pushes.count == sent + 1)
    #expect(engine.mirror.outbox.isEmpty)
    // It holds what staff may read, and nothing else.
    let held = engine.mirror.everything()
    let visible = cloud.visible(to: ACCOUNTANT)
    #expect(held.mapValues { Set($0.keys) } == visible.mapValues { Set($0.keys) })
    #expect(held["clients"] == visible["clients"])

    // A copy that isn't marked is left as it is, and the cloud isn't asked.
    let state = engine.mirror.state
    let calls = cloud.calls.count
    #expect(await engine.rejoinIfMember() == .rejoined)
    #expect(engine.mirror.state == state)
    #expect(cloud.calls.count == calls)
  }

  @Test("the cloud's answer about a removed copy changes nothing once the opening was let go of, or the engine shut down")
  func rejoinLetGoOf() async throws {
    let cloud = FakeCloud()
    var configuration = SyncConfiguration()
    configuration.writableKinds = ["clients"]
    let list = HeldAPI.Hold()
    let engine = try await removedCopy(
      cloud, configuration: configuration, wrap: { HeldAPI(base: $0, hold: HeldAPI.Hold(), list: list) })
    let marked = engine.mirror.state
    // In the company again, and the cloud is being asked when the person
    // signs out (or opens another company): the opening is cancelled.
    cloud.addMember(CO, ACCOUNTANT, .staff)
    let asking = Task { await engine.rejoinIfMember() }
    #expect(await eventually { list.arrived == 1 })
    asking.cancel()
    list.open()
    #expect(await asking.value == .unknown(.server))
    #expect(engine.mirror.state == marked)
    #expect(engine.mirror.record("employees", "e1") != nil)
    #expect(engine.mirror.outbox.count == 1)

    // Shut down: the cloud isn't asked at all.
    await engine.shutDown(grace: 0)
    let calls = cloud.calls.count
    #expect(await engine.rejoinIfMember() == .unknown(.server))
    #expect(cloud.calls.count == calls)
    #expect(engine.mirror.state == marked)
  }
}
