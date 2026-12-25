import Foundation
import MahamKit
import Observation

/// Every record of the company on screen, on this iPhone, as the web keeps
/// them in the browser (`src/cloud/sync.ts`): the sync engine downloads the
/// company once into a mirror on disk, then brings in what changes, every
/// minute while the app is in view, when it comes back, when the connection
/// comes back and half a second after the cloud says the company changed
/// (its Realtime signal, heard while the app is in view). Pages read
/// records from here, by kind, as raw JSON (typed views in `One/Records`);
/// they redraw when `revision` moves. Nothing is written to the cloud from
/// here yet: the engine's writable kinds are empty until each kind's rules
/// match the web.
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
  /// Moves each time the mirror's records change, so pages read it again.
  private(set) var revision = 0
  /// Moves each time anything of the mirror changes, its bookkeeping too
  /// (what waits to be sent, what was refused, the last sync): the sync
  /// status and Settings → Cloud and sync read it.
  private(set) var syncRevision = 0
  /// The copy's link as the gates read it (the role, the owner's limits and whether they were
  /// told, the features, the status): changed only when one of those changes, not by the sync's
  /// own bookkeeping (cursor, last sync), so the pages the gates guard don't draw again, and
  /// work out their lists again, at every sync.
  private(set) var gateLink: SyncState?
  /// Today (in the company's days), moved on when the app comes back or the records change on a
  /// new day: work kept by `memo` that depends on the date (expiries, overdue) is done again then.
  private(set) var day = ISODates.today()
  /// The engine is talking to the cloud.
  private(set) var syncing = false
  /// What the engine is doing, as it last said (nil until a company is open).
  private(set) var engineStatus: SyncStatus?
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
  /// The company asked for and the account that asked (`open`): an opening
  /// that failed is tried again with them (`retry`).
  @ObservationIgnored private var asked: (company: Company, userId: String)?
  /// Moves each time a company is opened or let go of: work begun for an
  /// earlier one (a download, an engine's news) sees that it is no longer
  /// wanted and changes nothing here.
  @ObservationIgnored private var generation = 0
  /// An opening is under way (`start`).
  @ObservationIgnored private var starting = false
  /// The engines let go of, until each has stopped for good, and the
  /// opening that was under way with them: no copy is opened, moved or
  /// removed before that (a copy is never open twice).
  @ObservationIgnored private var stopping: Task<Void, Never>?
  /// The same, company by company: opening a company waits only for its
  /// own engine and opening let go of, not for another company's.
  @ObservationIgnored private var stoppingFor: [String: Task<Void, Never>] = [:]
  /// The copy of the company asked for couldn't be read (damaged and not
  /// put aside, or not readable at all): the only failure where putting it
  /// aside and downloading again is offered (`stuckCopy`).
  @ObservationIgnored private var unopenable = false
  /// Signing out (or the app's data shutting down) has begun: nothing is
  /// handed to the background any more (`sendLeft`).
  @ObservationIgnored private var stopped = false
  /// The app is in the background: an engine's minute waits (`appWentToBackground`).
  @ObservationIgnored private var away = false
  /// The open company's Realtime socket, for the cloud's word that it
  /// changed (`signalSocket`), and the listening on it while the app is in
  /// view (`hearSignals`).
  @ObservationIgnored private var signalClient: RealtimeClient?
  @ObservationIgnored private var signals: Task<Void, Never>?
  /// When the connection last came back (`networkBecameAvailable`).
  @ObservationIgnored private var lastReconnect: Date?
  /// Sending what the account's other kept copies still owe (`sendKept`).
  @ObservationIgnored private var keptPass: Task<Void, Never>?
  /// The company whose kept copy is being sent now, and its engine.
  @ObservationIgnored private var keptCompany: String?
  @ObservationIgnored private var keptEngine: SyncEngine?
  /// The sending of that one copy: stopped alone when its company is
  /// opened or left, while the pass goes on with the others.
  @ObservationIgnored private var keptWork: Task<Void, Never>?
  /// Counts the passes, so one that ends doesn't clear a newer one.
  @ObservationIgnored private var keptRun = 0
  /// A kept copy wasn't sent in the last pass (offline, the cloud didn't
  /// answer): the next refresh starts another (`AppModel.sendKept`).
  private(set) var keptUnsent = false
  /// Moves when the copies kept on this iPhone may have changed (one put
  /// aside, removed or sent): Settings → Cloud and sync lists them again.
  private(set) var keptRevision = 0
  /// Told when the copy of the company being opened couldn't be used and
  /// was put aside for a fresh download: the person hears of it, and finds
  /// the copy in Settings → Cloud and sync.
  @ObservationIgnored var onPutAside: (@MainActor () -> Void)?
  /// Told when the clients of the company open here may have changed: its
  /// copy opened or was let go of, or a sync or a save changed them (the
  /// iPhone's search lists them: `SystemSync.clientsChanged`).
  @ObservationIgnored var onClientsChanged: (@MainActor () -> Void)?
  /// What pages read, per table, until the mirror changes.
  @ObservationIgnored private var cache: [String: [JSONValue]] = [:]
  @ObservationIgnored private var byId: [String: [String: JSONValue]] = [:]
  @ObservationIgnored private var problemsCache: (revision: Int, value: OneSyncProblems)?
  /// Work done on the records (`memo`), until they change.
  @ObservationIgnored private var memos: [String: Any] = [:]
  @ObservationIgnored private var memoKey = ""

  init(services: AppServices?) {
    self.services = services
    #if DEBUG
      // The made-up records never touch the real copies.
      if PreviewMode.isOn { return }
    #endif
    // At launch, before any copy is open.
    if services != nil { Self.prepareStorage() }
  }

  // MARK: Reading

  /// The records of a kind (none until the company is here), in the order
  /// of their ids: the order the website's database gives them (a company's
  /// records by its index, then by id), so "the first account that matches"
  /// and rows that tie come out as they do there, and as the writes read them.
  func records(_ kind: RecordKind) -> [JSONValue] {
    _ = revision
    if let found = cache[kind.rawValue] { return found }
    let byId = mirror?.recordsById(kind.rawValue) ?? [:]
    let list = byId.keys.sorted().compactMap { byId[$0] }
    cache[kind.rawValue] = list
    return list
  }

  /// `make()`'s result, worked out once while the records stay as they are: a page reads it in
  /// its body without working it out again at each keystroke or draw. `key` names everything
  /// else the result depends on (the language, a filter, the person's role).
  func memo<T>(_ key: String, _ make: () -> T) -> T {
    let now = "\(companyId ?? "")#\(revision)#\(day)"
    if memoKey != now {
      memos = [:]
      memoKey = now
    }
    if let found = memos[key] as? T { return found }
    let value = make()
    memos[key] = value
    return value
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

  /// The server has said what it has (`!checking`): until then nothing is
  /// said about what it lacks.
  var cloudKnown: Bool {
    _ = revision
    return mirror?.state.features != nil
  }

  /// The company is on this iPhone (at least partly, while it downloads again).
  var hasData: Bool {
    _ = revision
    return mirror != nil && phase != .idle
  }

  // MARK: Opening a company

  /// Opens the company's copy on this iPhone, or downloads it, and keeps it
  /// in step with the cloud. Opening the one already open for this same
  /// account just syncs it (or tries again, when it failed to open); for
  /// anyone else it is closed first and theirs is opened.
  func open(_ company: Company, userId: String, authorName: String = "") {
    author = (userId, authorName)
    if companyId == company.id, asked?.userId == userId {
      asked = (company, userId)
      if engine != nil { Task { await sync() } } else { retry() }
      return
    }
    close(handOff: true)
    stopped = false
    companyId = company.id
    asked = (company, userId)
    begin()
  }

  /// Starts opening the company asked for, once what was let go of has stopped.
  private func begin() {
    guard let asked else { return }
    let token = generation
    let before = stoppingFor[asked.company.id]
    starting = true
    unopenable = false
    opening = Task { await start(asked.company, userId: asked.userId, token: token, after: before) }
  }

  /// A company that failed to open is tried again (Try again, Sync now,
  /// pull to refresh, coming back to the app). Nothing while it is open or
  /// still opening.
  func retry() {
    guard asked != nil, companyId != nil, engine == nil, !starting else { return }
    if case .failed = phase { phase = .idle }
    begin()
  }

  private func start(_ company: Company, userId: String, token: Int, after before: Task<Void, Never>?) async {
    defer { if token == generation { starting = false } }
    guard let services else { return }
    // The engines let go of have stopped first (the earlier company's, or
    // this one's, closed a moment ago): its copy is never open twice.
    await before?.value
    guard token == generation else { return }
    if keptCompany == company.id {
      // Its kept copy is being sent in the background: that ends first
      // (the pass goes on with the others; this one now sends its own).
      await stopKeptCopy()
      guard token == generation else { return }
    }
    let directory = Self.directory(userId: userId, companyId: company.id)
    // Every request of this copy's engine is this account's own, or isn't
    // made (`SupabaseCloudAPI.init(db:timeout:account:)`).
    let api = SupabaseCloudAPI(db: services.db, account: userId)
    let cloud = CloudCompany(id: company.id, name: company.name, role: company.role, members: company.members)
    // The copy kept here, if any. One that can't be read now is never
    // replaced by a download: changes not sent yet may be in it.
    var existing: Mirror?
    do {
      existing = try Mirror.open(directory: directory)
    } catch MirrorError.missing {
      existing = nil
    } catch MirrorError.corrupt(_) {
      // Damaged files: put aside whole (never deleted, and listed in Settings →
      // Cloud and sync), and the company comes again from the cloud.
      guard MirrorFolders.setAside(directory) != nil else {
        unopenable = true
        phase = .failed(t("Something went wrong. Try again in a moment."))
        return
      }
      existing = nil
      keptRevision &+= 1
      onPutAside?()
    } catch {
      // Not readable now (the disk, the iPhone locked): tried again (`retry`).
      unopenable = true
      phase = .failed(Self.describe(error))
      return
    }
    let opened: Mirror
    var marked = false
    do {
      if let existing, existing.state.userId == userId, existing.state.status != .removed {
        opened = existing
      } else if let existing, existing.state.userId == userId,
        !existing.outbox.isEmpty || existing.fileQueue.contains(where: { !$0.failed })
      {
        // Marked as removed, and it still holds changes that were never
        // sent: it is kept as it is, and carries on from where it stopped
        // only once the cloud itself says the account is in the company
        // again (below), as a device that was away meanwhile would.
        opened = existing
        marked = true
      } else {
        // A copy kept for someone else (never, in this account's own folder)
        // keeps what it was still waiting to send, aside.
        if let existing, !existing.outbox.isEmpty {
          guard MirrorFolders.setAside(directory) != nil else {
            unopenable = true
            phase = .failed(t("Something went wrong. Try again in a moment."))
            return
          }
          keptRevision &+= 1
          onPutAside?()
        }
        phase = .downloading(done: 0, total: 0)
        opened = try await SyncEngine.startDownload(cloud, userId: userId, api: api, directory: directory)
      }
    } catch {
      guard token == generation else { return }
      phase = .failed(Self.describe(error))
      return
    }
    guard token == generation else { return }
    var configuration = SyncConfiguration()
    // Only the kinds whose saving rules are ported and tested against the web's.
    configuration.writableKinds = OneWritable.kinds
    // What the engine logs by itself is the signed-in person's.
    configuration.authorName = author?.id == userId ? author?.name : nil
    // Attachment content goes to Storage before its record (`uploadContent`).
    configuration.uploader = StorageFiles(db: services.db, account: userId)
    // The files of deleted attachments leave Storage (`processFileQueue`), and Clean up files.
    configuration.files = StorageFiles(db: services.db, account: userId)
    configuration.onProgress = { [weak self] progress in
      Task { @MainActor in
        guard let self, self.generation == token, progress.kind == .download else { return }
        self.phase = .downloading(done: progress.done, total: progress.total)
      }
    }
    let engine = SyncEngine(mirror: opened, api: api, userId: userId, configuration: configuration)
    if marked {
      // Only on the cloud's word, asked now as this account
      // (`SyncEngine.rejoinIfMember`): the companies list this opening was
      // asked with may be the one kept on this iPhone from the last run, or
      // older than the removal. Until the cloud answers that the account is
      // in the company the copy stays untouched (marked, not put aside, its
      // changes waiting) and nothing of it is shown; it is asked again with
      // every `retry`.
      let outcome = await engine.rejoinIfMember()
      guard token == generation else { return }
      switch outcome {
      case .rejoined:
        break
      case .notMember:
        phase = .failed(t("You are no longer a member of this company."))
        return
      case .unknown(let code):
        phase = .failed(Self.describe(code))
        return
      }
    }
    // A copy kept from when the person saw more than the companies list now
    // says: what the narrower role may not see leaves it before any of it shows.
    if Self.narrows(company.role, opened.state.role) {
      try? await engine.applyRole(company.role)
      guard token == generation else { return }
    }
    copyRole = opened.state.role
    mirror = opened
    self.engine = engine
    signalClient = Self.signalSocket(services: services, account: userId)
    invalidate()
    onClientsChanged?()
    phase = opened.state.status == .downloading ? .downloading(done: 0, total: opened.state.total ?? 0) : .ready
    watch(opened, engine: engine, token: token)
    // Opened while the app is away (woken in the background): one sync, the minute once it is back.
    if away { await engine.appWentToBackground() }
    await engine.start()
    guard token == generation else { return }
    // Its opening sync is under way: the first join asks for no other.
    hearSignals(catchUp: false)
  }

  /// The socket the open company's signals come on: Supabase Realtime of
  /// the project Maham One's cloud is on (the same address and publishable
  /// key as every request), joined with the signed-in person's own token as
  /// the website's channel is, so the signal's row-level security lets only
  /// the company's members hear it. Only ever as `account`, the copy's: while
  /// the session is anyone else's, or none, nothing is joined. Nil in
  /// preview mode, which never reaches the network.
  private static func signalSocket(services: AppServices, account: String) -> RealtimeClient? {
    #if DEBUG
      if PreviewMode.isOn { return nil }
    #endif
    guard let url = RealtimeClient.socketURL(services.config) else { return nil }
    let auth = services.auth
    return RealtimeClient(
      url: url,
      token: {
        guard let session = try? await auth.validSession(), session.user.id == account else { return nil }
        return session.accessToken
      },
      connect: { URLSessionRealtimeWire(url: $0) })
  }

  /// Hears the cloud's word that the open company changed, as the website
  /// does (`watch` in src/cloud/supabase-api.ts): the engine syncs half a
  /// second after each signal (`SyncEngine.listenForSignals`). Only while
  /// the app is in view: the channel is put down in the background and when
  /// the company closes or the person signs out (`close`), and joined again
  /// on the way back, whose sync brings in what was missed meanwhile.
  private func hearSignals(catchUp: Bool = true) {
    guard signals == nil, !away, !stopped, let engine, let signalClient else { return }
    signals = Task { await engine.listenForSignals(on: signalClient, catchUp: catchUp) }
  }

  /// Leaves the channel; the socket closes with nothing else on it.
  private func stopHearingSignals() {
    signals?.cancel()
    signals = nil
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

  /// `notePermissions(companyId, mine)`: the owner's limits on the person as
  /// the cloud just told them (Settings → Team asks for them), kept by the
  /// copy at once rather than at the engine's next check, as the web's Team
  /// page does: an app the owner just closed or made view only follows now.
  /// Only for the copy of that company, kept for the account they were asked as.
  func notePermissions(_ mine: MyPermissions, companyId id: String, userId: String) async {
    guard companyId == id, let engine, let mirror, mirror.state.userId == userId else { return }
    try? await engine.notePermissions(mine)
  }

  /// A role that doesn't see People where the copy's still does.
  private static func narrows(_ role: MemberRole, _ copy: MemberRole) -> Bool {
    !Roles.canSeePeople(role) && Roles.canSeePeople(copy)
  }

  /// Redraws on every change of the mirror, and follows the engine's status.
  private func watch(_ mirror: Mirror, engine: SyncEngine, token: Int) {
    let changes = mirror.changes()
    watchers.append(
      Task { [weak self] in
        for await change in changes {
          guard let self, self.generation == token else { return }
          // A demotion may remove no record: the role is read on every change.
          let role = mirror.state.role
          if role != self.copyRole { self.copyRole = role }
          // The status and the problems follow what waits, what was refused, the last sync.
          self.syncRevision &+= 1
          self.refreshGate()
          self.noteDay()
          // The sync's own bookkeeping (cursor, last sync) changes no record.
          if change.tables.isEmpty { continue }
          self.invalidate()
          if change.tables.contains(RecordKind.clients.rawValue) { self.onClientsChanged?() }
        }
      })
    watchers.append(
      Task { [weak self] in
        let updates = await engine.statusUpdates()
        for await status in updates {
          guard let self, self.generation == token else { return }
          self.syncing = status.phase == .syncing
          if status != self.engineStatus { self.engineStatus = status }
          if status.syncedOnce, mirror.state.status == .ready {
            // A first download done: Spotlight's clients from the whole copy, in
            // case a notice of a page of them was dropped on the way.
            if self.phase != .ready { self.onClientsChanged?() }
            self.phase = .ready
          } else if status.phase == .error, case .downloading = self.phase, mirror.state.status == .downloading {
            self.phase = .failed(Self.describe(status.error))
          }
        }
      })
  }

  /// `day` moved on when the date changed.
  private func noteDay() {
    let today = ISODates.today()
    if today != day { day = today }
  }

  private func invalidate() {
    noteDay()
    cache = [:]
    byId = [:]
    revision &+= 1
    syncRevision &+= 1
    refreshGate()
  }

  /// `gateLink` again, when what the gates read of the copy changed.
  private func refreshGate() {
    let now = mirror?.state
    if !Self.sameGate(now, gateLink) { gateLink = now }
  }

  /// The two links the same as far as the gates go: the sync's bookkeeping left out, and of the
  /// times the owner's limits and the features were told, only whether they were.
  nonisolated static func sameGate(_ a: SyncState?, _ b: SyncState?) -> Bool {
    func gate(_ state: SyncState) -> SyncState {
      var state = state
      state.cursor = 0
      state.lastSyncAt = nil
      state.lastError = nil
      state.lastErrorAt = nil
      state.total = nil
      state.duplicates = []
      state.featuresAt = state.featuresAt.map { _ in Date(timeIntervalSince1970: 0) }
      state.permissionsAt = state.permissionsAt.map { _ in Date(timeIntervalSince1970: 0) }
      return state
    }
    switch (a, b) {
    case (nil, nil): return true
    case (let a?, let b?): return gate(a) == gate(b)
    default: return false
    }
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
    // Made as this account, or not at all.
    let api = SupabaseCloudAPI(db: services.db, account: userId)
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
      MirrorFolders.remove(directory)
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
    // What waits changes with each sync, which may change no record: read with the bookkeeping.
    _ = syncRevision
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
  var unsentCount: Int {
    _ = syncRevision
    return mirror?.outbox.count ?? 0
  }
  /// Changes waiting to be sent that the cloud hasn't refused.
  var sendable: Bool {
    _ = syncRevision
    return mirror?.outbox.contains { !$0.parked } == true
  }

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
  /// Read off the screen's thread, once while the records stay as they are: a question waits for
  /// nothing when they are ready already.
  func aiKnownValues() async -> [AIKnownValue] {
    guard let mirror else { return [] }
    return await memo("ai.known") {
      Task.detached(priority: .userInitiated) { AIKnownValues.values(in: mirror) }
    }.value
  }

  /// The Supabase client, for the Edge Functions (Settings → Email alerts).
  var database: DatabaseClient? { services?.db }

  /// The owner's limits on the signed-in person, app by app ("books":
  /// "none"), as the gates hold them: until the copy has been told them,
  /// Maham People shut for everyone but the owner (`Roles.heldLimits`).
  var myLimits: [String: String] {
    guard let state = link else { return [:] }
    var limits = state.permissions ?? [:]
    if !Roles.limitsKnown(state.role, copy: state) { limits["people"] = "none" }
    return limits
  }

  /// The company's files in the cloud (deleting the company removes them first).
  var storageFiles: StorageFiles? { services.map { StorageFiles(db: $0.db) } }

  /// `manager.syncNow(companyId)`: the errors are the sync status's.
  func syncNow() async {
    guard let engine else { return }
    _ = try? await engine.sync()
  }

  // MARK: Cloud and sync

  /// The company's link as the engine keeps it now, its bookkeeping too
  /// (the last sync, documents that share a number).
  var link: SyncState? {
    _ = syncRevision
    return mirror?.state
  }

  /// `useCloudStatus(companyId)` for the company open here; `signedIn` is
  /// the account signed in on this iPhone.
  func cloudStatus(signedIn: String?) -> CloudStatusView {
    let found = problems
    return CloudStatusView.of(
      state: link, signedIn: signedIn, runtime: engineStatus, pending: found.pending, refused: found.refusedCount,
      duplicates: found.numbers.count, unremoved: found.files.count, skus: found.skus.count)
  }

  /// What Settings → Cloud and sync lists for the open company, worked out
  /// again when anything of its copy changes.
  var problems: OneSyncProblems {
    _ = syncRevision
    if let problemsCache, problemsCache.revision == syncRevision { return problemsCache.value }
    guard let mirror, let companyId else { return OneSyncProblems() }
    let outbox = mirror.outbox
    let parked = outbox.filter(\.parked)
    let company = mirror.record("companies", companyId)
    let rules = Roles.approvalRulesOf(company)
    let duplicates = mirror.state.duplicates
    let found = OneSyncProblems(
      refused: SyncProblems.shownOnce(parked, rules: rules), refusedCount: parked.count,
      pending: outbox.count - parked.count,
      numbers: duplicates.isEmpty
        ? [] : SyncProblems.numberProblems(
          companyId: companyId, duplicates: duplicates, documents: mirror.recordsById("documents")),
      skus: SyncProblems.skuProblems(companyId: companyId, company: company, products: mirror.recordsById("products")),
      files: SyncProblems.failedFileRemovals(mirror.fileQueue), rules: rules)
    problemsCache = (syncRevision, found)
    return found
  }

  /// "Try again" (`retryParked`): the refused changes go again, now.
  func retryParked() async {
    guard let engine else { return }
    try? await engine.retryParked()
    await syncNow()
  }

  /// "Undo my change" (`discardParked`): the record as the cloud has it,
  /// and what was changed with it. A record the cloud never had leaves this
  /// iPhone only with `deleteNew` (the person agreed).
  func undoParked(_ entry: OutboxEntry, deleteNew: Bool = false) async throws -> SyncEngine.DiscardOutcome {
    guard let engine else { throw WriteFailure("Something went wrong.") }
    return try await engine.discardParked(table: entry.table, id: entry.id, deleteNew: deleteNew)
  }

  /// "Send for approval instead" (`sendParkedForApproval`).
  func sendParkedForApproval(_ entry: OutboxEntry, reason: String) async throws {
    guard let engine else { throw WriteFailure("Something went wrong.") }
    try await engine.sendParkedForApproval(table: entry.table, id: entry.id, reason: reason, byName: author?.name)
  }

  /// "Send for confirmation instead" (`sendParkedForConfirmation`).
  func sendParkedForConfirmation(_ entry: OutboxEntry, reason: String) async throws {
    guard let engine else { throw WriteFailure("Something went wrong.") }
    try await engine.sendParkedForConfirmation(
      table: entry.table, id: entry.id, reason: reason, byName: author?.name, tr: Localization.translator)
  }

  /// The failed file removals are tried again (`retryFileRemovals`), now.
  func retryFileRemovals() async {
    guard let engine else { return }
    try? await engine.retryFileRemovals()
    await syncNow()
  }

  /// "Clean up files" (`cleanupFiles`, owners): how many unused files were removed.
  func cleanupFiles() async throws -> Int {
    guard let engine else { throw CloudError(.server) }
    return try await engine.cleanupFiles()
  }

  // MARK: Syncing

  /// Brings in what changed now (pull to refresh, Sync now). A company that
  /// failed to open is opened again instead.
  func sync() async {
    guard let engine else {
      retry()
      return
    }
    syncing = true
    defer { syncing = false }
    _ = try? await engine.sync()
    if mirror?.state.status == .ready { phase = .ready }
  }

  /// The app came back into view.
  func appBecameActive() async {
    away = false
    noteDay()
    guard let engine else {
      retry()
      return
    }
    hearSignals()
    await engine.appBecameActive()
  }

  /// The app went to the background: the engine's minute waits until it is
  /// back, as the web's does while the page is hidden (a change made here
  /// and the send before suspending still go), and the cloud's signals are
  /// no longer heard.
  func appWentToBackground() {
    away = true
    stopHearingSignals()
    guard let engine else { return }
    Task { await engine.appWentToBackground() }
  }

  /// The app is in view again, behind the lock too: the minute goes on,
  /// and the cloud's signals are heard again.
  func appCameToForeground() {
    away = false
    noteDay()
    guard let engine else { return }
    hearSignals()
    Task { await engine.appCameToForeground() }
  }

  /// The connection came back (the web's `online` event), with the app in
  /// view: a sync now, and the signals' socket, if it was waiting to try
  /// again, tries now. A company that failed to open is tried again.
  func networkBecameAvailable() {
    // Only in view: a wake in the background (a refresh, a reminder's
    // button) is for the tasks, and coming back into view syncs anyway. And
    // at most once in 10 seconds, so a network that keeps dropping doesn't
    // undo the engine's growing waits.
    guard !away else { return }
    let now = Date()
    if let last = lastReconnect, now.timeIntervalSince(last) < 10 { return }
    lastReconnect = now
    guard let engine else {
      retry()
      return
    }
    if signals != nil, let client = signalClient { Task { await client.reconnectNow() } }
    Task { await engine.networkBecameAvailable() }
  }

  /// Lets go of the company (another one opens, or signing out). Its engine
  /// is shut down for good and the opening under way ended, in the
  /// background: whatever opens, moves or removes a copy next waits for
  /// that first (`begin`, `settled`).
  func close(handOff: Bool = false) {
    let left = asked
    let wasOpening = opening
    wasOpening?.cancel()
    opening = nil
    watchers.forEach { $0.cancel() }
    watchers = []
    // Its channel is left and its socket closed (signing out too: `shutDown`).
    stopHearingSignals()
    if let client = signalClient { Task { await client.stop() } }
    signalClient = nil
    let engine = self.engine
    if engine != nil || wasOpening != nil {
      let earlier = companyId.flatMap { stoppingFor[$0] }
      let stop = Task {
        await earlier?.value
        // It may be making a copy: it ends first.
        await wasOpening?.value
        await engine?.shutDown()
      }
      if let companyId { stoppingFor[companyId] = stop }
      let before = stopping
      stopping = Task {
        await before?.value
        await stop.value
      }
      // Another company was opened: what the sync under way didn't get to
      // send (it is cut off after a moment) goes in the background, once
      // this engine has stopped, as a kept copy's does.
      if handOff, let left {
        Task { [weak self] in
          await stop.value
          self?.sendLeft(left.company, userId: left.userId)
        }
      }
    }
    self.engine = nil
    mirror = nil
    gateLink = nil
    companyId = nil
    asked = nil
    generation &+= 1
    starting = false
    copyRole = nil
    phase = .idle
    syncing = false
    engineStatus = nil
    problemsCache = nil
    invalidate()
    onClientsChanged?()
  }

  /// Waits until every engine let go of has stopped for good (`close`).
  private func settled() async {
    while let pending = stopping {
      await pending.value
      if stopping == pending {
        stopping = nil
        stoppingFor = [:]
      }
    }
  }

  /// Lets go of the company and stops everything that works on a copy, and
  /// waits for it: the engine of the company on screen, an opening under
  /// way, and the sending of kept copies. Once this returns nothing here
  /// asks the cloud anything or touches a copy.
  func shutDown() async {
    stopped = true
    close()
    let pass = keptPass
    pass?.cancel()
    keptPass = nil
    keptUnsent = false
    let work = keptWork
    work?.cancel()
    await keptEngine?.shutDown()
    await work?.value
    await pass?.value
    await settled()
  }

  /// A company let go of for another one sends what it still owes, in the
  /// background (`sendKept`); with a pass already under way, the next
  /// refresh starts another (`keptUnsent`). Not once signing out has begun,
  /// not for a role that changes nothing, and never a copy marked as
  /// removed (that one waits for the cloud's word, `rejoinIfMember`).
  private func sendLeft(_ company: Company, userId: String) {
    guard !stopped, Roles.canEdit(company.role) else { return }
    let directory = Self.directory(userId: userId, companyId: company.id)
    Task { [weak self] in
      let owes = await Task.detached(priority: .utility) { () -> Bool in
        guard let seen = try? Mirror.peek(directory: directory), seen.state.userId == userId,
          seen.state.status != .removed
        else { return false }
        return MirrorFolders.owed(by: directory)?.isEmpty == false
      }.value
      guard let self, owes, !self.stopped, self.companyId != company.id else { return }
      if self.keptPass == nil {
        self.sendKept(userId: userId, companies: [company])
      } else {
        self.keptUnsent = true
      }
    }
  }

  /// Stops the sending of the kept copy under way, and only that one.
  private func stopKeptCopy() async {
    let work = keptWork
    work?.cancel()
    await keptEngine?.shutDown()
    await work?.value
  }

  // MARK: Kept copies

  /// The account's other companies kept on this iPhone send what they
  /// still owe the cloud: changes made here that were never sent (kept at
  /// sign-out, or left when another company was opened) and files still to
  /// remove from Storage. As the website syncs every company of the account
  /// at sign-in (`SyncManager.syncAll`), here one copy at a time, each
  /// synced once, in the background. Only this account's own copies (its
  /// folder, its id in the copy, its session for every request), only of
  /// `companies` (those it is in now, as the cloud lists them) and only
  /// with a role that may change anything. The company on screen sends its
  /// own. Asked once per sign-in or launch.
  func sendKept(userId: String, companies: [Company]) {
    guard let services, keptPass == nil else { return }
    let wanted = companies.filter { Roles.canEdit($0.role) }
    guard !wanted.isEmpty else { return }
    keptUnsent = false
    keptRun &+= 1
    let run = keptRun
    keptPass = Task { [weak self] in
      for company in wanted {
        guard let self, !Task.isCancelled else { return }
        // Each copy on its own: opening or leaving its company stops it
        // alone (`stopKeptCopy`), and the pass goes on with the next.
        let work = Task { await self.sendKeptCopy(of: company, userId: userId, services: services) }
        self.keptWork = work
        await work.value
        if self.keptWork == work { self.keptWork = nil }
      }
      // Done: a copy that couldn't be sent is tried by the next pass.
      if let self, self.keptRun == run { self.keptPass = nil }
    }
  }

  private func sendKeptCopy(of company: Company, userId: String, services: AppServices) async {
    // The company on screen (or opening) sends its own; `start` waits for
    // this one to end before it opens the same copy (`keptCompany`).
    guard companyId != company.id else { return }
    keptCompany = company.id
    defer {
      keptCompany = nil
      keptEngine = nil
    }
    // Its own engine, let go of a moment ago when it was the company on
    // screen, has stopped first: a copy is never open twice.
    await stoppingFor[company.id]?.value
    guard !Task.isCancelled, companyId != company.id else { return }
    let directory = Self.directory(userId: userId, companyId: company.id)
    // Looked at off the main thread; only a copy that owes something is opened.
    let copy = await Task.detached(priority: .utility) { () -> Mirror? in
      guard MirrorFolders.owed(by: directory)?.isEmpty == false else { return nil }
      return try? Mirror.open(directory: directory)
    }.value
    guard let copy, !Task.isCancelled, copy.state.userId == userId else { return }
    var configuration = SyncConfiguration()
    configuration.writableKinds = OneWritable.kinds
    configuration.uploader = StorageFiles(db: services.db, account: userId)
    configuration.files = StorageFiles(db: services.db, account: userId)
    configuration.authorName = author?.id == userId ? author?.name : nil
    // Never started: no timers. One sync, then it is shut down.
    let engine = SyncEngine(
      mirror: copy, api: SupabaseCloudAPI(db: services.db, account: userId), userId: userId,
      configuration: configuration)
    keptEngine = engine
    // Marked as removed while the account is in the company again, as the
    // cloud just listed it (`companies` is never the list kept from an
    // earlier run: `AppModel.sendKept`): it carries on. Nothing of it shows.
    if copy.state.status == .removed { try? await engine.rejoin() }
    // The role and name as the cloud lists them now: a narrower role drops
    // what it may not hold before anything is sent or brought in.
    await engine.apply(
      membership: [CloudCompany(id: company.id, name: company.name, role: company.role, members: company.members)])
    if !Task.isCancelled {
      do {
        _ = try await engine.sync()
      } catch {
        // Not when it was stopped on purpose (its company opened or left).
        // It was opened because it owes something.
        if !Task.isCancelled { keptUnsent = true }
      }
    }
    await engine.shutDown(grace: 0)
    keptRevision &+= 1
  }

  /// The company records of the account's other companies kept on this
  /// iPhone (companies opened here before), as the web reads every company
  /// on the device (`db.companies`) for what companies share there: the
  /// company types they use. Only this account's own copies, of companies
  /// it is in now (`members`, as the companies list has them), never the
  /// company open here (its record is read from its copy as it is), one put
  /// aside or one marked as removed; of each, its company record alone
  /// (`MirrorFolders.companyRecords`, read off the main thread).
  func otherCompanies(userId: String, members: Set<String>) async -> [JSONValue] {
    let roots = Self.roots
    let wanted = members.subtracting(companyId.map { [$0] } ?? [])
    guard !wanted.isEmpty else { return [] }
    return await Task.detached(priority: .utility) {
      MirrorFolders.companyRecords(userId: userId, companies: wanted, roots: roots)
    }.value
  }

  /// The copies kept on this iPhone for `userId` that are not sent by
  /// themselves and wait for the person to decide: those put aside (damaged
  /// ones, and one left in the earlier place next to a newer copy), and
  /// those of companies the account is no longer in. `members`: the
  /// account's companies as the cloud lists them; nil while that isn't
  /// known, and then only the ones put aside are listed.
  func keptToDecide(userId: String, members: Set<String>?) async -> [MirrorFolders.Kept] {
    let roots = Self.roots
    let open = mirror?.directory.standardizedFileURL.path
    return await Task.detached(priority: .utility) {
      MirrorFolders.kept(userId: userId, roots: roots).filter { copy in
        if copy.folder.standardizedFileURL.path == open { return false }
        if copy.asideAt != nil { return true }
        guard let members else { return false }
        return !members.contains(copy.companyId)
      }
    }.value
  }

  /// The account's other companies kept on this iPhone with changes the
  /// cloud refused (sent in the background, `sendKept`): they wait there
  /// until the person opens that company, where Settings → Cloud and sync
  /// offers what to do. Only companies the account is in, as the cloud
  /// lists them (`members`), never the one open, never a copy put aside.
  func keptRefused(userId: String, members: Set<String>?) async -> [MirrorFolders.Kept] {
    guard let members else { return [] }
    let roots = Self.roots
    let open = mirror?.directory.standardizedFileURL.path
    return await Task.detached(priority: .utility) {
      MirrorFolders.kept(userId: userId, roots: roots).filter { copy in
        copy.folder.standardizedFileURL.path != open && copy.asideAt == nil && members.contains(copy.companyId)
          && (copy.refused ?? 0) > 0
      }
    }.value
  }

  /// "Delete from this device": a kept copy the person gives up, with the
  /// changes it held. Only ever one of this account's own, never the copy
  /// that is open.
  /// False when it is in use right now (the copy being sent in the
  /// background) or couldn't be removed.
  @discardableResult
  func discardKept(_ copy: MirrorFolders.Kept, userId: String) async -> Bool {
    let roots = Self.roots
    let path = copy.folder.standardizedFileURL.path
    // The folder being sent in the background, not every copy of its company
    // (one put aside is another folder, which nothing has open).
    let sending = keptCompany.map { Self.directory(userId: userId, companyId: $0).standardizedFileURL.path }
    guard mirror?.directory.standardizedFileURL.path != path, sending != path else { return false }
    let removed = await Task.detached(priority: .userInitiated) { () -> Bool in
      let mine = MirrorFolders.copies(userId: userId, roots: roots)
      guard let folder = mine.first(where: { $0.standardizedFileURL.path == path }) else { return false }
      MirrorFolders.remove(folder)
      return !FileManager.default.fileExists(atPath: folder.path)
    }.value
    keptRevision &+= 1
    return removed
  }

  /// What is known of the copy that failed to open; nil while the company
  /// is open or opening, or when there is no copy of it here (a first
  /// download that failed).
  func stuckCopy() async -> OneStuckCopy? {
    // Only a copy that couldn't be read: never one that waits for the
    // cloud's word, or a company the cloud couldn't be reached for (put
    // aside, its changes would never be sent).
    guard unopenable, engine == nil, !starting, case .failed = phase, let asked else { return nil }
    let directory = Self.directory(userId: asked.userId, companyId: asked.company.id)
    return await Task.detached(priority: .utility) { () -> OneStuckCopy? in
      guard FileManager.default.fileExists(atPath: directory.path) else { return nil }
      return OneStuckCopy(changes: MirrorFolders.waiting(in: directory))
    }.value
  }

  /// "Put this copy aside and download again" (Settings → Cloud and sync,
  /// for a copy that can't be opened): the copy is kept whole under another
  /// name, with whatever it still holds, and the company comes again from
  /// the cloud. False when it couldn't be moved.
  func setAsideAndDownload() async -> Bool {
    guard unopenable, engine == nil, !starting, let asked else { return false }
    let token = generation
    // Nothing has it open.
    await settled()
    guard token == generation, engine == nil, !starting else { return false }
    let directory = Self.directory(userId: asked.userId, companyId: asked.company.id)
    let moved = await Task.detached(priority: .userInitiated) { MirrorFolders.setAside(directory) != nil }.value
    keptRevision &+= 1
    guard moved, token == generation else { return moved }
    retry()
    return true
  }

  /// A company left or deleted on purpose (`deleteCompany(id, { force: true })`):
  /// every copy of it kept for the account leaves this iPhone (the one in
  /// use, one still in the earlier place, those put aside), once nothing
  /// has it open.
  func forget(companyId id: String, userId: String) async {
    if companyId == id { close() }
    if keptCompany == id { await stopKeptCopy() }
    await settled()
    let roots = Self.roots
    await Task.detached(priority: .userInitiated) {
      MirrorFolders.forget(userId: userId, companyId: id, roots: roots)
    }.value
    keptRevision &+= 1
  }

  // MARK: Signing out

  /// Changes made on this iPhone that the cloud hasn't confirmed yet, in
  /// every company kept here for `userId`, refused ones included (the
  /// sign-out dialog's count, `db.outbox` of the account's companies).
  /// Only what will be sent at the next sign-in is counted: not a copy put
  /// aside, and not one of a company the account is no longer in
  /// (`members`: its companies as the cloud lists them, nil while not
  /// known); those are listed in Settings → Cloud and sync.
  func unsentEverywhere(userId: String, members: Set<String>? = nil) async -> Int {
    let open = mirror.map { (path: $0.directory.standardizedFileURL.path, count: $0.outbox.count) }
    let roots = Self.roots
    return await Task.detached(priority: .userInitiated) {
      var total = open?.count ?? 0
      for folder in MirrorFolders.copies(userId: userId, roots: roots)
      where folder.standardizedFileURL.path != open?.path && !MirrorFolders.isSetAside(folder) {
        if let members, !members.contains(MirrorFolders.companyId(of: folder)) { continue }
        total += MirrorFolders.waiting(in: folder) ?? 0
      }
      return total
    }.value
  }

  /// Signing out (`signOutCloud`, keeping what isn't sent). First every
  /// engine stops and is waited for, while the session is still this
  /// account's; only then is it decided what stays: the copies of this
  /// account's companies leave the iPhone, except those that still owe the
  /// cloud something (changes it hasn't confirmed, files still to remove).
  /// Those stay in this account's own folder (`<root>/<userId>`), are
  /// opened again only when this same account signs in here, and send
  /// their changes then (`sendKept`). Another person signing in here gets
  /// their own folder and never reads them. The caller clears the session
  /// after this returns.
  func signOut(userId: String) async {
    await shutDown()
    let root = Self.root
    let legacy = Self.legacyRoot
    let roots = Self.roots
    _ = await Task.detached(priority: .userInitiated) { () -> [URL] in
      // A copy an earlier launch couldn't move out of the caches is tried
      // again, now that none is open.
      if let legacy { MirrorFolders.move(from: legacy, to: root) }
      return MirrorFolders.removeSent(userId: userId, roots: roots)
    }.value
    keptRevision &+= 1
  }

  // MARK: Where the copies live

  /// Application Support/Maham/mirrors: kept until the app removes them
  /// (Caches, where they were, is emptied by iOS when storage runs low, and
  /// changes not sent yet would go with it), out of iCloud backups (the
  /// company is in the cloud), and readable once the iPhone has been
  /// unlocked after it started, as before (the app's default protection).
  private static let storeRoot: URL = {
    guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
      return cachesRoot
    }
    return support.appendingPathComponent("Maham/mirrors", isDirectory: true)
  }()

  /// Where earlier versions kept the copies: those still there move at launch.
  private static let cachesRoot: URL = {
    let caches =
      FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    return caches.appendingPathComponent("Maham/mirrors", isDirectory: true)
  }()

  private static var root: URL {
    #if DEBUG
      if PreviewMode.isOn {
        return cachesRoot.deletingLastPathComponent().deletingLastPathComponent()
          .appendingPathComponent("MahamPreview/mirrors", isDirectory: true)
      }
    #endif
    return storeRoot
  }

  /// The earlier place, while copies may still be there (one whose move failed is used from it).
  private static var legacyRoot: URL? {
    #if DEBUG
      if PreviewMode.isOn { return nil }
    #endif
    return cachesRoot == storeRoot ? nil : cachesRoot
  }

  /// Every place a copy may be.
  private static var roots: [URL] { [root] + (legacyRoot.map { [$0] } ?? []) }

  /// The folder of a company's copy for an account: where it is, or where a new one goes.
  static func directory(userId: String, companyId: String) -> URL {
    MirrorFolders.folder(root: root, legacy: legacyRoot, userId: userId, companyId: companyId)
  }

  /// Once per launch, before any copy opens: the folder is made, kept out
  /// of backups and protected as the copies were, and the copies kept in
  /// Caches by earlier versions move into it, each with one rename (a copy
  /// that can't move stays whole where it was and is used from there).
  private static let prepared: Void = {
    let manager = FileManager.default
    let protection: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
    try? manager.createDirectory(at: storeRoot, withIntermediateDirectories: true, attributes: protection)
    try? manager.setAttributes(protection, ofItemAtPath: storeRoot.path)
    var folder = storeRoot
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
    // What a removal stopped part way left behind goes for good.
    MirrorFolders.sweep(roots: [storeRoot] + (legacyRoot.map { [$0] } ?? []))
    if let legacy = legacyRoot { MirrorFolders.move(from: legacy, to: storeRoot) }
  }()

  private static func prepareStorage() {
    _ = prepared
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
      gateLink = made.state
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

    /// As a sync that brought a change (the speed tour).
    func previewChange() { invalidate() }
  #endif
}

/// The copy of the company on screen that couldn't be opened, with the
/// changes it still holds when that can be read (`OneData.stuckCopy`).
struct OneStuckCopy: Equatable, Sendable {
  var changes: Int?
}

/// What Settings → Cloud and sync lists for the company open here
/// (`Problems`, `NumberProblems`, `SkuProblems`, `FileProblems` of the web's
/// cloud settings), and the counts its status is worked out from.
struct OneSyncProblems {
  /// Changes the cloud refused, once per record and once per go (`shownOnce`).
  var refused: [SyncProblems.Shown] = []
  /// Refused changes, each counted.
  var refusedCount = 0
  /// Changes waiting to be sent.
  var pending = 0
  /// Documents that share a number, by number.
  var numbers: [[JSONValue]] = []
  /// Items that share an SKU, by SKU.
  var skus: [[JSONValue]] = []
  /// Files whose removal from the cloud kept failing.
  var files: [FileTask] = []
  /// The company's approval rules: what a refused change may be sent for approval as.
  var rules: JSONValue?
}
