import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// "Tell the people just assigned, now" (`notifyAssignees` in
/// task-actions.ts). Being handed a task is an event: the database's trigger
/// queues the reminders as the assignment is saved, and the website then
/// sends that task's due ones at once instead of on the daily run. The app
/// saves the assignment straight to the database, so it asks Maham Tasks'
/// server to do the same, with the person's own sign-in
/// (`/api/reminders/assigned`). Nothing waits on it: a failure leaves the
/// reminders queued for the daily run, as on the website.
public enum TasksAssignedNotice {
  /// Maham Tasks' server.
  public static let site = URL(string: "https://tasks.mahamone.com")!

  /// The app's way to send it, set once at launch; none in tests and previews.
  public static func setSender(_ send: (@Sendable (String) -> Void)?) {
    box.withLock { $0 = send }
  }

  /// Called where the website calls `notifyAssignees`: a task made with
  /// people on it, or people added to one.
  static func assigned(_ taskId: String) {
    box.withLock { $0 }?(taskId)
  }

  /// The request: POST with the person's token and the task's id.
  public static func request(taskId: String, token: String, site: URL = site) -> URLRequest {
    var request = URLRequest(url: site.appendingPathComponent("api/reminders/assigned"))
    request.httpMethod = "POST"
    request.httpShouldHandleCookies = false
    request.timeoutInterval = 20
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try? JSONSerialization.data(withJSONObject: ["taskId": taskId])
    return request
  }

  private static let box = LockedSender()

  private final class LockedSender: @unchecked Sendable {
    private let lock = NSLock()
    private var send: (@Sendable (String) -> Void)?

    func withLock<T>(_ body: (inout (@Sendable (String) -> Void)?) -> T) -> T {
      lock.lock()
      defer { lock.unlock() }
      return body(&send)
    }
  }
}
