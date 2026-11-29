import Foundation
import MahamKit
import Observation

/// `useChangeFeedStatus` (src/features/notifications/hooks.ts): how many of
/// the team's changes this person hasn't read, and the newest one, for the
/// company open. Asked when the bell or Updates is on screen, every two
/// minutes while it stays there, and after "Mark all as read".
@MainActor
@Observable
final class ChangeFeedStore {
  /// What the cloud said last, for `key`; nil when there is no feed.
  private(set) var status: ChangeFeedStatus?
  /// The company and person the status is for ("" for none).
  private(set) var key = ""

  /// How often the status is asked again (`RECHECK_MS`).
  static let recheck: Duration = .seconds(120)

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
  func refresh(_ one: OneData) async {
    guard let access = access(one) else {
      status = nil
      key = ""
      return
    }
    if access.key != key {
      status = nil
      key = access.key
    }
    do {
      let answer = try await access.api.changeFeedStatus(company: access.companyId)
      if key == access.key { status = answer }
    } catch {
      // Offline: the bell keeps what it had.
    }
  }

  /// Read every change up to the newest (`markChangesRead`), then ask again.
  func markAllRead(_ one: OneData) async throws {
    guard let access = access(one), let latest = status?.latest, latest != 0 else { return }
    try await access.api.markChangesRead(company: access.companyId, upto: latest)
    await refresh(one)
  }
}
