import Foundation

/// When to sync (src/cloud/manager.ts): on start, soon after a change here
/// (1 s), when the app comes back into view or online, every minute while it
/// is open and in view (the web's minute does nothing while the page is
/// hidden), and 500 ms after the cloud signals a change. Failures that may
/// pass are retried with growing pauses (2 s doubling to 5 min, ±20 %);
/// changes are never dropped in between.
///
/// Realtime: the web subscribes to `postgres_changes` on
/// `public.sync_signals` filtered by `company_id=eq.<id>`. The app's
/// Realtime client (not part of the engine yet) calls `cloudSignalled()`
/// on each signal; until then the minute's poll brings changes in.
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

  /// The device is online again.
  public func networkBecameAvailable() {
    syncAll()
  }

  /// The cloud says the company changed (a Realtime signal on sync_signals).
  public func cloudSignalled() {
    schedule(after: 0.5)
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
