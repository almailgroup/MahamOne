import MahamKit
import UserNotifications

/// A local notification when one of your tasks is due, with Mark Done and
/// Snooze on it. Made on the iPhone from your tasks, so nothing is sent
/// anywhere; at most 50 are waiting at once (iOS keeps 64).
enum Reminders {
  static let category = "task-due"
  static let doneAction = "task-done"
  static let snoozeAction = "task-snooze"
  private static let prefix = "task-"
  /// A reminder put off an hour (Snooze) is kept apart from the due-date
  /// ones, which every refresh of the tasks makes again: the task is past
  /// due by then, so it would be dropped and never ring.
  private static let snoozedPrefix = "snoozed-"

  /// Asked once, after the first sign-in.
  @discardableResult
  static func requestPermission() async -> Bool {
    let center = UNUserNotificationCenter.current()
    let settings = await center.notificationSettings()
    switch settings.authorizationStatus {
    case .authorized, .provisional, .ephemeral: return true
    case .denied: return false
    default:
      return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
  }

  static func registerCategories() {
    let done = UNNotificationAction(
      identifier: doneAction, title: String(localized: "Mark Done"),
      options: [.authenticationRequired], icon: UNNotificationActionIcon(systemImageName: "checkmark.circle"))
    let snooze = UNNotificationAction(
      identifier: snoozeAction, title: String(localized: "Remind Me in an Hour"),
      options: [], icon: UNNotificationActionIcon(systemImageName: "clock.arrow.circlepath"))
    let category = UNNotificationCategory(
      identifier: category, actions: [done, snooze], intentIdentifiers: [],
      options: [.hiddenPreviewsShowTitle])
    UNUserNotificationCenter.current().setNotificationCategories([category])
  }

  /// Whose reminder it is (`userInfo`): its buttons and its tap do nothing for anyone else.
  static let userKey = "userId"

  static func schedule(_ tasks: [TaskItem], userId: String?) async {
    let center = UNUserNotificationCenter.current()
    let settings = await center.notificationSettings()
    guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
    let now = Date()
    let pending = await center.pendingNotificationRequests().map(\.identifier)
    // Due-date reminders are made again from the tasks as they are now. A
    // snoozed one stays while its task is still open and not due later
    // (a due-date reminder then rings instead); done, gone or moved to a
    // later date, it goes.
    let open = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let dropped = pending.filter { id in
      if id.hasPrefix(prefix) { return true }
      guard id.hasPrefix(snoozedPrefix) else { return false }
      guard let task = open[String(id.dropFirst(snoozedPrefix.count))], !task.isDone else { return true }
      return (task.dueAt.map { $0 > now }) ?? false
    }
    center.removePendingNotificationRequests(withIdentifiers: dropped)
    let due = tasks
      .compactMap { task in task.dueAt.map { (task, $0) } }
      .filter { !$0.0.isDone && $0.1 > now }
      .sorted { $0.1 < $1.1 }
      .prefix(50)
    for (task, date) in due {
      try? await center.add(request(for: task.id, title: task.title, at: date, userId: userId))
    }
  }

  /// Again in an hour (the Snooze button): only while the reminder's person is signed in and
  /// reminders are on.
  static func snooze(taskId: String, title: String, userId: String?) async {
    guard Preferences.reminders, await isForCurrentUser(userId) else { return }
    let request = request(
      for: taskId, title: title, at: Date().addingTimeInterval(3600), userId: userId, snoozed: true)
    try? await UNUserNotificationCenter.current().add(request)
  }

  /// Whether a reminder made for `owner` is for whoever is signed in all the way now. One made
  /// before reminders carried their person (`owner` nil) is no one's: each refresh of the tasks
  /// makes the due ones again with their person, and a tap on an old one only takes it away.
  nonisolated static func isForCurrentUser(_ owner: String?) async -> Bool {
    guard let owner, let session = await AppServices.shared?.auth.currentSession, session.complete else {
      return false
    }
    return owner == session.user.id
  }

  /// Every reminder of ours, waiting or already in Notification Center.
  static func removeAll() async {
    let center = UNUserNotificationCenter.current()
    func ours(_ id: String) -> Bool { id.hasPrefix(prefix) || id.hasPrefix(snoozedPrefix) }
    let pending = await center.pendingNotificationRequests().map(\.identifier).filter(ours)
    center.removePendingNotificationRequests(withIdentifiers: pending)
    let shown = await center.deliveredNotifications().map(\.request.identifier).filter(ours)
    center.removeDeliveredNotifications(withIdentifiers: shown)
  }

  private static func request(
    for taskId: String, title: String, at date: Date, userId: String?, snoozed: Bool = false
  ) -> UNNotificationRequest {
    let content = UNMutableNotificationContent()
    content.title = String(localized: "Task due")
    content.body = title
    content.sound = .default
    content.categoryIdentifier = category
    content.threadIdentifier = "tasks"
    content.targetContentIdentifier = taskId
    var info: [String: String] = ["link": DeepLink.task(taskId).url.absoluteString, "taskId": taskId, "title": title]
    if let userId { info[userKey] = userId }
    content.userInfo = info
    let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
    return UNNotificationRequest(
      identifier: (snoozed ? snoozedPrefix : prefix) + taskId, content: content, trigger: trigger)
  }
}
