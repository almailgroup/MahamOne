import Foundation
import MahamKit
import Observation

/// `useChangeFeedStatus` (src/features/notifications/hooks.ts): how many of
/// the team's changes this person hasn't read, and the newest one, for the
/// company open. Asked when the bell or Updates is on screen, every two
/// minutes while it stays there and the app is in view, when the app comes
/// back, and after "Mark all as read".
@MainActor
@Observable
final class ChangeFeedStore {
  /// What the cloud said last, for `key`; nil when there is no feed.
  private(set) var status: ChangeFeedStatus?
  /// The company and person the status is for ("" for none).
  private(set) var key = ""

  /// How often the status is asked again (`RECHECK_MS`).
  static let recheck: Duration = .seconds(120)
  /// The question on its way, and whose (`asking`).
  @ObservationIgnored private var asking: (key: String, task: Task<Void, Never>)?

  /// The person gets the feed of the company open (`useChangeFeedAccess`).
  func access(_ one: OneData) -> (api: SupabaseCloudAPI, companyId: String, key: String)? {
    guard let companyId = one.companyId, let api = one.teamAPI,
      ChangeFeed.hasAccess(link: one.syncState, userId: one.userId)
    else { return nil }
    return (api, companyId, "\(companyId) \(one.userId ?? "")")
  }

  /// The unread count of the company open (0 for another's or none).
  func unread(_ one: OneData) -> Int {
    guard let access = access(one), access.key == key else { return 0 }
    return status?.unread ?? 0
  }

  /// The bell shows (`NotificationBell`): the person gets the feed and turned the changes on.
  func shows(_ one: OneData) -> Bool {
    guard let access = access(one), access.key == key else { return false }
    return status?.enabled == true
  }

  /// `refreshChangeStatus(access)`: offline or refused, the last answer stays.
  /// A question already on its way for the same company and person is
  /// waited for, not asked again (`asking`): the bell's timer, the app
  /// coming back, the sync that follows and Updates opening often ask
  /// together. `again`: asked anew once that one is in, for an answer that
  /// must follow a change made here (read, or the settings saved).
  func refresh(_ one: OneData, again: Bool = false) async {
    guard let access = access(one) else {
      status = nil
      key = ""
      return
    }
    if access.key != key {
      status = nil
      key = access.key
    }
    if let asking, asking.key == access.key {
      await asking.task.value
      guard again else { return }
    }
    let task = Task { [weak self] in
      do {
        let answer = try await access.api.changeFeedStatus(company: access.companyId)
        if let self, self.key == access.key { self.status = answer }
      } catch {
        // Offline: the bell keeps what it had.
      }
    }
    asking = (access.key, task)
    await task.value
    if asking?.task == task { asking = nil }
  }

  /// Read every change up to the newest (`markChangesRead`), then ask again.
  func markAllRead(_ one: OneData) async throws {
    guard let access = access(one), let latest = status?.latest, latest != 0 else { return }
    try await access.api.markChangesRead(company: access.companyId, upto: latest)
    await refresh(one, again: true)
  }
}
