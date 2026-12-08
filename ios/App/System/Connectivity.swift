import Foundation
import MahamKit
import Network
import Observation

/// Whether the iPhone has a network path right now (the web's
/// `navigator.onLine`), kept up to date by one path monitor for the app,
/// and the web's `online` event when it comes back (`OnlineStatus.onReconnect`).
enum Connectivity {
  private static let monitor: NWPathMonitor = {
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { path in
      let online = path.status == .satisfied
      let cameBack = state.set(online)
      Task { @MainActor in
        OnlineStatus.shared.online = online
        if cameBack { OnlineStatus.shared.onReconnect?() }
      }
    }
    monitor.start(queue: DispatchQueue(label: "com.almailgroup.mahamone.connectivity"))
    return monitor
  }()

  private static let state = OnlineState()

  /// Online, as far as the system knows; true until the first answer, as the web's starts.
  static var online: Bool {
    _ = monitor
    return state.get()
  }

  /// Starts watching early, so the first question has an answer.
  static func start() { _ = monitor }
}

/// The same answer for screens that change with it (the AI panel's "needs an internet connection").
@MainActor
@Observable
final class OnlineStatus {
  static let shared = OnlineStatus()
  var online = true
  /// Told each time the connection comes back after it was lost (the web's
  /// `online` event): Maham One syncs then (`AppModel`).
  @ObservationIgnored var onReconnect: (@MainActor () -> Void)?
}

/// The last answer, read and written from different threads.
private final class OnlineState: @unchecked Sendable {
  private let lock = NSLock()
  private var watch = OnlineWatch()

  func get() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return watch.online
  }

  /// Takes the new answer; true when it is the connection coming back.
  func set(_ online: Bool) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return watch.update(online)
  }
}
