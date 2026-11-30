import Foundation
import MahamKit
import Observation

/// Every record of the company on screen, on this iPhone, as the web keeps
/// them in the browser (`src/cloud/sync.ts`): the sync engine downloads the
/// company once into a mirror on disk, then brings in what changes, every
/// minute and when the app comes back. Pages read records from here, by
/// kind, as raw JSON (typed views in `One/Records`); they redraw when
/// `revision` moves. Nothing is written to the cloud from here yet: the
/// engine's writable kinds are empty until each kind's rules match the web.
@MainActor
@Observable
final class OneData {
  enum Phase: Equatable {
    /// No company opened yet.
    case idle
    /// The company is being copied to this iPhone (records so far, of about `total`).
    case downloading(done: Int, total: Int)
    /// Its records are here.
    case ready
    /// The first download failed; what is here (if anything) stays.
    case failed(String)
  }

  private(set) var phase: Phase = .idle
  /// Moves each time the mirror changes, so pages read it again.
  private(set) var revision = 0
  /// The engine is talking to the cloud.
  private(set) var syncing = false
  private(set) var companyId: String?
  /// The role the company's copy on this iPhone was last given: the sync
  /// engine's check with the cloud changes it, every 5 minutes.
  private(set) var copyRole: MemberRole?

  private let services: AppServices?
  /// Who saves, for the activity log (`user.fullName || user.email`).
  private var author: (id: String, name: String)?
  private var mirror: Mirror?
  private var engine: SyncEngine?
  private var watchers: [Task<Void, Never>] = []
  private var opening: Task<Void, Never>?
  /// What pages read, per table, until the mirror changes.
  @ObservationIgnored private var cache: [String: [JSONValue]] = [:]
  @ObservationIgnored private var byId: [String: [String: JSONValue]] = [:]

  init(services: AppServices?) {
    self.services = services
  }

  // MARK: Reading

  /// The records of a kind (none until the company is here).
  func records(_ kind: RecordKind) -> [JSONValue] {
    _ = revision
    if let found = cache[kind.rawValue] { return found }
    let list = mirror?.records(kind.rawValue) ?? []
    cache[kind.rawValue] = list
    return list
  }

  /// One record of a kind, by id.
  func record(_ kind: RecordKind, _ id: String) -> JSONValue? {
    _ = revision
    if let table = byId[kind.rawValue] { return table[id] }
    let table = mirror?.recordsById(kind.rawValue) ?? [:]
    byId[kind.rawValue] = table
    return table[id]
  }

  /// The company record (settings, numbering, branding), as on the web's `db.companies`.
  var company: JSONValue? {
    guard let companyId else { return nil }
    return record(.companies, companyId)
  }

  /// What the company's server has, as last asked (`link.features`): the
  /// suite's ports wait for it as the web does (`linkHasFeature`). Every
  /// company opened here is kept in the cloud.
  var cloud: SwCloud? {
    _ = revision
    guard let mirror else { return nil }
    return SwCloud(features: mirror.state.features ?? [])
  }

  /// The company is on this iPhone (at least partly, while it downloads again).
  var hasData: Bool {
    _ = revision
    return mirror != nil && phase != .idle
  }

  // MARK: Opening a company

  /// Opens the company's copy on this iPhone, or downloads it, and keeps it
  /// in step with the cloud. Opening the one already open just syncs it.
  func open(_ company: Company, userId: String, authorName: String = "") {
    author = (userId, authorName)
    if companyId == company.id {
      Task { await sync() }
      return
    }
    close()
    companyId = company.id
    opening = Task { await start(company, userId: userId) }
  }

  private func start(_ company: Company, userId: String) async {
    guard let services else { return }
    let directory = Self.directory(userId: userId, companyId: company.id)
    let api = SupabaseCloudAPI(db: services.db)
    let cloud = CloudCompany(id: company.id, name: company.name, role: company.role, members: company.members)
    let opened: Mirror
    do {
      if let existing = try? Mirror.open(directory: directory), existing.state.status != .removed,
        existing.state.userId == userId
      {
        opened = existing
      } else {
        phase = .downloading(done: 0, total: 0)
        opened = try await SyncEngine.startDownload(cloud, userId: userId, api: api, directory: directory)
      }
    } catch {
      guard companyId == company.id else { return }
      phase = .failed(Self.describe(error))
      return
    }
    guard companyId == company.id else { return }
    var configuration = SyncConfiguration()
    // Only the kinds whose saving rules are ported and tested against the web's.
    configuration.writableKinds = OneWritable.kinds
    // Attachment content goes to Storage before its record (`uploadContent`).
    configuration.uploader = StorageFiles(db: services.db)
    configuration.onProgress = { [weak self] progress in
      Task { @MainActor in
        guard let self, self.companyId == company.id, progress.kind == .download else { return }
        self.phase = .downloading(done: progress.done, total: progress.total)
      }
    }
    let engine = SyncEngine(mirror: opened, api: api, userId: userId, configuration: configuration)
    // A copy kept from when the person saw more than the companies list now
    // says: what the narrower role may not see leaves it before any of it shows.
    if Self.narrows(company.role, opened.state.role) {
      try? await engine.applyRole(company.role)
      guard companyId == company.id else { return }
    }
    copyRole = opened.state.role
    mirror = opened
    self.engine = engine
    invalidate()
    phase = opened.state.status == .downloading ? .downloading(done: 0, total: opened.state.total ?? 0) : .ready
    watch(opened, engine: engine, companyId: company.id)
    await engine.start()
  }

  /// The companies list's role for the open company, when it sees less than
  /// the copy's: the copy drops what that role may not see now, not at the
  /// engine's next check with the cloud (up to 5 minutes), as the web
  /// changes the role and drops the records together (`sync.ts`). A wider
  /// role waits for that check, which then downloads what it may see.
  func narrow(to role: MemberRole, companyId id: String) {
    guard companyId == id, let engine, let mirror, Self.narrows(role, mirror.state.role) else { return }
    Task { try? await engine.applyRole(role) }
  }

  /// A role that doesn't see People where the copy's still does.
  private static func narrows(_ role: MemberRole, _ copy: MemberRole) -> Bool {
    !Roles.canSeePeople(role) && Roles.canSeePeople(copy)
  }

  /// Redraws on every change of the mirror, and follows the engine's status.
  private func watch(_ mirror: Mirror, engine: SyncEngine, companyId: String) {
    let changes = mirror.changes()
    watchers.append(
      Task { [weak self] in
        for await change in changes {
          guard let self, self.companyId == companyId else { return }
          // A demotion may remove no record: the role is read on every change.
          let role = mirror.state.role
          if role != self.copyRole { self.copyRole = role }
          // The sync's own bookkeeping (cursor, last sync) changes no record.
          if change.tables.isEmpty { continue }
          self.invalidate()
        }
      })
    watchers.append(
      Task { [weak self] in
        let updates = await engine.statusUpdates()
        for await status in updates {
          guard let self, self.companyId == companyId else { return }
          self.syncing = status.phase == .syncing
          if status.syncedOnce, mirror.state.status == .ready {
            self.phase = .ready
          } else if status.phase == .error, case .downloading = self.phase, mirror.state.status == .downloading {
            self.phase = .failed(Self.describe(status.error))
          }
        }
      })
  }

  private func invalidate() {
    cache = [:]
    byId = [:]
    revision &+= 1
  }

  // MARK: Saving

  /// Saves one user action, as the web saves one in a Dexie transaction:
  /// `body` reads the company's records and writes its changes through the
  /// context (the ports of the web's write functions, in MahamKit/Write);
  /// the sync engine then applies them here and queues them for the cloud,
  /// all or nothing. Throws `SyncWriteError` with the web's words when the
  /// rules refuse it.
  @discardableResult
  func write<T>(_ body: (WriteContext) throws -> T) async throws -> T {
    guard let mirror, let engine, let companyId else {
      throw SyncWriteError.refused("This company is still being downloaded. Try again in a moment.")
    }
    let context = WriteContext(
      companyId: companyId, userId: author?.id, userName: author?.name, role: mirror.state.role,
      records: { mirror.recordsById($0) })
    let result = try body(context)
    let changes = context.changes
    if !changes.isEmpty {
      try await engine.perform(group: changes)
      invalidate()
    }
    return result
  }

  /// "Add company", as the web's setup page does it: the company is made
  /// in the cloud (`create_company`), its records are built here by the
  /// port of `setupCompany` (MahamKit `SwCompanySetup`) into a new copy on
  /// this iPhone, and every one of them waits to be uploaded (`startUpload`).
  /// Opening the company then sends them. Throws the cloud's error when it
  /// can't be made; nothing is kept here then.
  func createCompany(setup: JSONValue, taxes: [JSONValue], userId: String) async throws -> Company {
    guard let services else { throw SyncWriteError.refused("Something went wrong. Try again in a moment.") }
    let id = MahamKit.newId()
    let name = SwText.trim(setup["name"]?.string)
    let api = SupabaseCloudAPI(db: services.db)
    try await api.createCompany(id: id, name: name)
    // The company isn't in the cloud's list of this person's companies yet:
    // its first log line names nobody, as on the web.
    let context = WriteContext(companyId: id, userId: nil, role: .owner, records: { _ in [:] })
    SwCompanySetup.setupCompany(context, setup: setup, taxes: taxes, id: id)
    let changes = context.changes
    let directory = Self.directory(userId: userId, companyId: id)
    let state = SyncState(
      companyId: id, userId: userId, role: .owner, status: .uploading, name: name, total: changes.count)
    let made = try Mirror.create(directory: directory, state: state)
    var configuration = SyncConfiguration()
    configuration.writableKinds = OneWritable.kinds
    // An engine that is never started: it queues the records; the one that
    // opens the company sends them.
    let engine = SyncEngine(mirror: made, api: api, userId: userId, configuration: configuration)
    do {
      _ = try await engine.perform(group: changes)
    } catch {
      try? FileManager.default.removeItem(at: directory)
      throw error
    }
    return Company(id: id, name: name, role: .owner, members: 1)
  }

  /// An attachment's content (`attachmentContent`): kept on this iPhone, or
  /// downloaded from the cloud now (files are kept there, not downloaded
  /// with the sync).
  func fileContent(_ attachment: JSONValue) async throws -> (data: Data, type: String) {
    let type = attachment["type"]?.string ?? ""
    if let dataURL = attachment["dataUrl"]?.string, !dataURL.isEmpty, let content = CloudFiles.decode(dataURL: dataURL) {
      return (content.data, type.isEmpty ? content.type : type)
    }
    guard let services, let path = attachment["storagePath"]?.string, !path.isEmpty else {
      throw WriteFailure("This file is not available.")
    }
    let data = try await StorageFiles(db: services.db).download(path)
    return (data, type)
  }

  /// A kind of record this app may save yet.
  static func canWrite(_ kind: RecordKind) -> Bool {
    OneWritable.kinds.contains(kind.rawValue)
  }

  /// The signed-in person's link to the company, as the web's write
  /// functions read it from `db.syncState` (who they are, their role, and
  /// whether the owner lets them approve). Nil until the company is open.
  var writeLink: DcLink? {
    guard let mirror else { return nil }
    let state = mirror.state
    return DcLink(userId: state.userId, role: state.role, approver: state.approver == true)
  }

  /// The next counter of a kind from the company's counter in the cloud
  /// (`reserve_number`), for a write that gives a new number: the web takes
  /// it before saving, so two devices never give the same number. Nil
  /// offline, with no answer in 3 s, or with nothing to ask: the write then
  /// numbers it on this iPhone, as the web does.
  func reserveNumber(_ request: DcCounterRequest?) async -> ReservedCounter? {
    guard let request, let engine else { return nil }
    return await engine.reserveNumber(kind: request.kind, date: request.date, min: request.min)
  }

  // MARK: Approvals

  /// A WriteContext over the company's records now, to ask the ports
  /// questions (nothing written). Nil until the company is open.
  func peek<T>(_ body: (WriteContext) -> T) -> T? {
    guard let mirror, let companyId else { return nil }
    let context = WriteContext(
      companyId: companyId, userId: author?.id, userName: author?.name, role: mirror.state.role,
      records: { mirror.recordsById($0) })
    return body(context)
  }

  /// `decisionUnsent(id)`: a change of the request waits for the cloud;
  /// `refused`: the cloud refused it (parked).
  func decisionUnsent(_ id: String) -> (unsent: Bool, refused: Bool) {
    let entries = mirror?.outbox.filter { $0.table == "approvals" && $0.id == id } ?? []
    return (!entries.isEmpty, entries.contains(where: \.parked))
  }

  /// A record as the cloud keeps it now (nil: it has none). Throws when the
  /// cloud can't be asked.
  func cloudRecord(_ table: String, _ id: String) async throws -> JSONValue? {
    guard let services, let companyId else { throw WriteFailure("Something went wrong.") }
    return try await SupabaseCloudAPI(db: services.db).getRecord(company: companyId, table: table, id: id)?.data
  }

  /// Changes made here that the cloud hasn't confirmed yet (`unsentChanges(companyId)`).
  var unsentCount: Int { mirror?.outbox.count ?? 0 }

  /// The cloud's functions for Settings → Team, as the signed-in person.
  var teamAPI: SupabaseCloudAPI? { services.map { SupabaseCloudAPI(db: $0.db) } }

  /// The company's link as the sync engine last read it (role, approver, features).
  var syncState: SyncState? {
    _ = revision
    return mirror?.state
  }

  /// Who is signed in, for the feed of the team's changes.
  var userId: String? { author?.id }
  /// Their name, as changes they make are signed.
  var userName: String? { author?.name }

  /// The company's never-send values on this iPhone (Civil IDs, IBANs,
  /// salaries…), hidden in what is typed to the AI assistant.
  var aiKnownValues: [AIKnownValue] { mirror.map { AIKnownValues.values(in: $0) } ?? [] }

  /// The Supabase client, for the Edge Functions (Settings → Email alerts).
  var database: DatabaseClient? { services?.db }

  /// The owner's limits on the signed-in person, app by app ("books": "none").
  var myLimits: [String: String] { mirror?.state.permissions ?? [:] }

  /// The company's files in the cloud (deleting the company removes them first).
  var storageFiles: StorageFiles? { services.map { StorageFiles(db: $0.db) } }

  /// `manager.syncNow(companyId)`: the errors are the sync status's.
  func syncNow() async {
    guard let engine else { return }
    _ = try? await engine.sync()
  }

  // MARK: Syncing

  /// Brings in what changed now (pull to refresh, Sync now).
  func sync() async {
    guard let engine else { return }
    syncing = true
    defer { syncing = false }
    _ = try? await engine.sync()
    if mirror?.state.status == .ready { phase = .ready }
  }

  /// The app came back into view.
  func appBecameActive() async {
    await engine?.appBecameActive()
  }

  /// Stops syncing and lets go of the company (another one opens, or signing out).
  func close() {
    opening?.cancel()
    opening = nil
    watchers.forEach { $0.cancel() }
    watchers = []
    if let engine { Task { await engine.stop() } }
    engine = nil
    mirror = nil
    companyId = nil
    copyRole = nil
    phase = .idle
    syncing = false
    invalidate()
  }

  /// Signing out: the copies of this account's companies leave the iPhone.
  func removeAll(userId: String) {
    close()
    try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(userId, isDirectory: true))
  }

  // MARK: Where the copies live

  private static var root: URL {
    let caches =
      FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    #if DEBUG
      if PreviewMode.isOn { return caches.appendingPathComponent("MahamPreview/mirrors", isDirectory: true) }
    #endif
    return caches.appendingPathComponent("Maham/mirrors", isDirectory: true)
  }

  static func directory(userId: String, companyId: String) -> URL {
    root.appendingPathComponent(userId, isDirectory: true).appendingPathComponent(companyId, isDirectory: true)
  }

  private static func describe(_ error: Error) -> String {
    describe((error as? CloudError)?.code)
  }

  /// The web's words for a sync that failed.
  private static func describe(_ code: CloudErrorCode?) -> String {
    code == .offline
      ? t("No connection. Check your internet and try again.")
      : t("Something went wrong. Try again in a moment.")
  }

  #if DEBUG
    /// Preview mode (App/Preview): a mirror filled with the made-up records,
    /// never synced.
    func openPreview(_ company: Company, userId: String, records: [String: [JSONValue]]) {
      close()
      companyId = company.id
      let directory = Self.directory(userId: userId, companyId: company.id)
      var state = SyncState(
        companyId: company.id, userId: userId, role: company.role, status: .ready, name: company.name,
        linkedAt: Date())
      state.cursor = 1
      guard let made = try? Mirror.seeded(directory: directory, state: state, records: records) else { return }
      mirror = made
      author = (userId, "Sample User")
      // An engine that is never started: saving works on the made-up data, nothing is sent.
      if let services {
        var configuration = SyncConfiguration()
        configuration.writableKinds = OneWritable.kinds
        engine = SyncEngine(
          mirror: made, api: SupabaseCloudAPI(db: services.db), userId: userId, configuration: configuration)
      }
      phase = .ready
      invalidate()
    }
  #endif
}
