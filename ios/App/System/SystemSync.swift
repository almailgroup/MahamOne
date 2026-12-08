import MahamKit
import SwiftUI
import UserNotifications
import WidgetKit

/// Settings kept on this iPhone (Settings screen, `@AppStorage` keys).
enum Preferences {
  static let spotlightKey = "spotlightEnabled"
  static let remindersKey = "remindersEnabled"
  static let lockKey = "lockEnabled"

  static var spotlight: Bool { UserDefaults.standard.object(forKey: spotlightKey) as? Bool ?? true }
  static var reminders: Bool { UserDefaults.standard.object(forKey: remindersKey) as? Bool ?? true }
}

/// What the rest of iOS hears after the app's data changes: the widgets'
/// snapshot, Spotlight, the due-date reminders and the icon's badge.
@MainActor
enum SystemSync {
  /// Spotlight's and the reminders' changes, one after another in the order they were asked
  /// for: a sign-out's clearing always comes after what was given before it, never in between.
  private static var queue: Task<Void, Never>?
  /// Moves on at each sign-out: work asked for before it, still waiting, is dropped.
  private static var account = 0

  private static func enqueue(_ work: @escaping @MainActor () async -> Void) {
    let previous = queue
    let asked = account
    queue = Task {
      await previous?.value
      guard asked == account else { return }
      await work()
    }
  }

  /// The widgets fetch their own copy (they can't read the app's cache): told to, here.
  static func tasksChanged(_ tasks: [TaskItem], plan _: DayPlan, projects: [TasksProject]) {
    WidgetCenter.shared.reloadAllTimelines()
    let open = tasks.filter { !$0.isDone }
    let userId = AppModel.shared.session?.user.id
    if Preferences.spotlight {
      enqueue { await Spotlight.index(tasks: open, projects: projects) }
    }
    if Preferences.reminders {
      enqueue { await Reminders.schedule(open, userId: userId) }
    }
  }

  /// The clients of the company open here, in Spotlight, from its copy on
  /// this iPhone: a second after it opens or its clients change (a download
  /// brings them in page by page), and only when what Spotlight shows of
  /// them changed.
  static func clientsChanged(_ one: OneData) {
    clientsPending?.cancel()
    clientsPending = nil
    // Preview mode's made-up clients never reach the device's Spotlight.
    #if DEBUG
      if PreviewMode.isOn { return }
    #endif
    guard Preferences.spotlight else { return }
    clientsPending = Task {
      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled else { return }
      let clients = Spotlight.clients(one.records(.clients))
      guard clients != indexedClients else { return }
      enqueue {
        guard clients != indexedClients else { return }
        // Kept as given only once Spotlight took them: a failure is tried again.
        if await Spotlight.index(clients: clients) { indexedClients = clients }
      }
    }
  }

  /// The clients waiting to be given to Spotlight, and those it was last given.
  private static var clientsPending: Task<Void, Never>?
  private static var indexedClients: [SpotlightClient]?

  private static func forgetClients() {
    clientsPending?.cancel()
    clientsPending = nil
    indexedClients = nil
  }

  static func badge(_ count: Int) {
    UNUserNotificationCenter.current().setBadgeCount(count, withCompletionHandler: nil)
  }

  /// Nothing of the account stays in iOS once you sign out (or the session ended while the app
  /// was closed): Spotlight, reminders waiting and shown, the badge; the widgets fetch again.
  static func signedOut() {
    WidgetCenter.shared.reloadAllTimelines()
    BriefingCache.clear()
    FocusSession.stop()
    forgetClients()
    account += 1
    enqueue {
      await Spotlight.removeAll()
      await Reminders.removeAll()
    }
    badge(0)
  }

  /// Settings switched off: take back what was given.
  static func spotlightTurnedOff() {
    forgetClients()
    enqueue { await Spotlight.removeAll() }
  }

  static func remindersTurnedOff() {
    enqueue { await Reminders.removeAll() }
  }
}
