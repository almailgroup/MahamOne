import Foundation
import Network
import Observation

/// Whether the iPhone has a network path right now (the web's
/// `navigator.onLine`), kept up to date by one path monitor for the app.
enum Connectivity {
  private static let monitor: NWPathMonitor = {
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { path in
      let online = path.status == .satisfied
      state.set(online)
      Task { @MainActor in OnlineStatus.shared.online = online }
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
}

/// The last answer, read and written from different threads.
private final class OnlineState: @unchecked Sendable {
  private let lock = NSLock()
  private var value = true

  func get() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return value
  }

  func set(_ online: Bool) {
    lock.lock()
    value = online
    lock.unlock()
  }
}
