import Foundation

/// When to sync (src/cloud/manager.ts): on start, soon after a change here
/// (1 s), when the app comes back into view or online, every minute while it
/// is open and in view (the web's minute does nothing while the page is
/// hidden), and 500 ms after the cloud signals a change. Failures that may
/// pass are retried with growing pauses (2 s doubling to 5 min, ±20 %);
/// changes are never dropped in between.
///
/// Realtime: the web subscribes to `postgres_changes` on
/// `public.sync_signals` filtered by `company_id=eq.<id>`
/// (src/cloud/supabase-api.ts `watch`); `listenForSignals(on:)` joins the
/// same channel and calls `cloudSignalled()` on each signal. Without it (no
/// socket, a server that doesn't publish the table) the minute's sync
/// brings changes in, as before.
extension SyncEngine {
  /// Pause before retry number `attempt` (1, 2, …), in seconds.
  public static func backoff(attempt: Int, random: Double) -> Double {
    let base = min(2000 * pow(2, Double(max(1, attempt) - 1)), 5 * 60_000)
    return (base * (0.8 + 0.4 * random)).rounded() / 1000
  }

  /// Starts syncing: now, then every minute while the app is in view, and on
  /// the other triggers.
  public func start() {
    guard !started, !closed else { return }
    started = true
    if inView { startTicking() }
    schedule(after: 0)
    Task { await self.refreshMembership() }
  }

  /// The minute's sync, a minute after the last full one (a minute from now
  /// at the start): the cadence the web's interval keeps, so a moment away
  /// doesn't push the next sync further off.
  private func startTicking() {
    tickTask?.cancel()
    let interval = config.interval
    let clock = config.clock
    let first = lastAll.map { max(0, $0 + interval - clock.now()) } ?? interval
    tickTask = Task { [weak self] in
      var wait = first
      while !Task.isCancelled {
        do {
          try await clock.sleep(seconds: wait)
        } catch {
          return
        }
        wait = interval
        guard let self, await self.tick() else { return }
      }
    }
  }

  /// Stops the timers. A sync under way finishes; nothing is lost.
  public func stop() {
    started = false
    tickTask?.cancel()
    tickTask = nil
    scheduledTask?.cancel()
    scheduledTask = nil
    scheduledAt = nil
  }

  /// The minute's sync; false once stopped, or out of view (the minute
  /// starts again when the app comes back).
  private func tick() async -> Bool {
    guard started, inView else { return false }
    syncAll()
    await refreshMembership(throttle: Self.membershipRecheck)
    return started
  }

  /// The app went to the background: the minute's sync waits until it is in
  /// view again, as the web's does while the page is hidden. A change made
  /// here, a retry and a sync asked for still go.
  public func appWentToBackground() {
    guard inView else { return }
    inView = false
    tickTask?.cancel()
    tickTask = nil
  }

  /// The app is in view again (behind the lock too): the minute's sync goes
  /// on, a minute from now.
  public func appCameToForeground() {
    guard !inView else { return }
    inView = true
    if started { startTicking() }
  }

  /// The app came back into view (focus): a sync unless one ran in the last 30 s.
  public func appBecameActive() async {
    appCameToForeground()
    syncAll(throttle: 30)
    await refreshMembership(throttle: Self.membershipRecheck)
  }

  /// The device is online again (the web's `online` event): a sync now, in
  /// view or not, as the web's handler doesn't look at the page's
  /// visibility. It cuts a retry's wait short (an earlier request wins);
  /// the backoff goes on growing until a sync gets through.
  public func networkBecameAvailable() {
    syncAll()
  }

  /// The cloud says the company changed (a Realtime signal on sync_signals):
  /// a sync half a second later. Signals that come together make one sync
  /// (an earlier request wins), and those heard while a sync runs make one
  /// more after it (`again`), as the web's do.
  ///
  /// The signal of this device's own push comes back too, as on the web:
  /// it brings one more sync, which brings back what the server made of
  /// those writes and, with nothing new changed here meanwhile, sends
  /// nothing, so it changes nothing in the cloud and raises no new signal
  /// (only a write bumps `sync_signals`). No loop.
  public func cloudSignalled() {
    signalsHeard += 1
    schedule(after: 0.5)
  }

  /// The Realtime channel the website hears a company's changes on
  /// (`supabase.channel('company:<id>')` with `postgres_changes` on every
  /// event of `public.sync_signals` where `company_id=eq.<id>`). Row-level
  /// security lets only the company's members hear it, by the token the
  /// channel is joined with.
  public static func signalChannel(company: String) -> (name: String, tables: [RealtimeTable]) {
    (
      "company:\(company)",
      [RealtimeTable("sync_signals", event: "*", schema: "public", filter: "company_id=eq.\(company)")]
    )
  }

  /// Hears the cloud's signals for this company on `client` and syncs half
  /// a second after each (`cloudSignalled`), until the task this runs in is
  /// cancelled: the channel is then left, and the socket closed once
  /// nothing else listens on it. Nothing else is needed for the sync to be
  /// right: a channel that can't join (no connection, a server that doesn't
  /// publish the signal) says nothing to the person, and the minute's sync
  /// brings changes in.
  ///
  /// With `catchUp` (listening again after the app was away), the join
  /// itself counts as a signal, for what changed while nothing was heard;
  /// a join again after the socket dropped always does. The first join when
  /// the company opens doesn't: its opening sync is under way.
  public func listenForSignals(on client: RealtimeClient, catchUp: Bool = false) async {
    guard !closed else { return }
    let channel = Self.signalChannel(company: companyId)
    let events = await client.subscribe(channel.name, tables: channel.tables)
    var joinedBefore = false
    for await event in events {
      switch event {
      case .subscribed:
        if catchUp || joinedBefore { cloudSignalled() }
        joinedBefore = true
      case .change(let change) where change.table == "sync_signals":
        cloudSignalled()
      default:
        continue
      }
    }
  }

  /// Syncs now, at most once per `throttle` seconds.
  func syncAll(throttle: Double = 0) {
    let now = config.clock.now()
    if throttle > 0, let last = lastAll, now - last < throttle { return }
    lastAll = now
    schedule(after: 0)
  }

  /// Syncs after `delay` seconds; an earlier request wins.
  func schedule(after delay: Double) {
    guard started else { return }
    let clock = config.clock
    let at = clock.now() + delay
    if let current = scheduledAt, current <= at { return }
    scheduledTask?.cancel()
    scheduledAt = at
    scheduledTask = Task { [weak self] in
      do {
        try await clock.sleep(seconds: delay)
      } catch {
        return
      }
      guard let self else { return }
      await self.fire(at: at)
    }
  }

  private func fire(at: Double) async {
    guard scheduledAt == at else { return }
    scheduledAt = nil
    scheduledTask = nil
    _ = try? await sync()
  }

  // MARK: Status

  public var status: SyncStatus { statusValue }

  /// The status now, then each change of it.
  public func statusUpdates() -> AsyncStream<SyncStatus> {
    let (stream, continuation) = AsyncStream<SyncStatus>.makeStream(bufferingPolicy: .bufferingNewest(16))
    let id = nextStatusObserver
    nextStatusObserver += 1
    statusObservers[id] = continuation
    continuation.yield(statusValue)
    continuation.onTermination = { [weak self] _ in
      Task { await self?.removeStatusObserver(id) }
    }
    return stream
  }

  private func removeStatusObserver(_ id: Int) {
    statusObservers[id] = nil
  }

  func setStatus(_ change: (inout SyncStatus) -> Void) {
    var next = statusValue
    change(&next)
    guard next != statusValue else { return }
    statusValue = next
    for observer in statusObservers.values { observer.yield(next) }
  }

  /// Syncs finished since the engine was made (for tests of the timers).
  var syncsFinished: Int { finishedSyncs }
}

/// The web's `online` event from the system's answers to "is there a
/// network path?" (the app's path monitor): `update` is true once each time
/// the connection comes back after it was lost. Never for the first answer
/// (it starts online, as `navigator.onLine` does), nor for an answer that
/// changes nothing (another network, while still online).
public struct OnlineWatch: Sendable, Equatable {
  public private(set) var online: Bool

  public init(online: Bool = true) {
    self.online = online
  }

  /// Takes the system's new answer; true when it is the connection coming back.
  public mutating func update(_ now: Bool) -> Bool {
    let cameBack = now && !online
    online = now
    return cameBack
  }
}
