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
  static func tasksChanged(_ tasks: [TaskItem], plan: DayPlan, projects: [TasksProject]) {
    AppServices.shared?.cache.save(TodaySnapshot(plan: plan), as: TodaySnapshot.cacheKey)
    WidgetCenter.shared.reloadAllTimelines()
    let open = tasks.filter { !$0.isDone }
    if Preferences.spotlight {
      Task { await Spotlight.index(tasks: open, projects: projects) }
    }
    if Preferences.reminders {
      Task { await Reminders.schedule(open) }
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
      // Kept as given only once Spotlight took them: a failure is tried again.
      if await Spotlight.index(clients: clients) { indexedClients = clients }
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

  /// Nothing of the account stays in iOS once you sign out.
  static func signedOut() {
    AppServices.shared?.cache.save(TodaySnapshot.signedOut, as: TodaySnapshot.cacheKey)
    WidgetCenter.shared.reloadAllTimelines()
    BriefingCache.clear()
    FocusSession.stop()
    forgetClients()
    Task {
      await Spotlight.removeAll()
      await Reminders.removeAll()
    }
    badge(0)
  }

  /// Settings switched off: take back what was given.
  static func spotlightTurnedOff() {
    forgetClients()
    Task { await Spotlight.removeAll() }
  }

  static func remindersTurnedOff() {
    Task { await Reminders.removeAll() }
  }
}
