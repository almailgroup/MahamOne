import Foundation
import MahamKit

/// Your day for the widgets: fetched over the network with the session the
/// app and its widgets share (through the Keychain), kept in the widgets'
/// own cache, and read back from there when there is no network. A saved
/// day is only ever shown to the person it was fetched for: several people
/// can sign in on one iPhone, one after the other.
enum TodayLoader {
  /// The last day saved, without the network, whoever it was for.
  private static func saved() -> TodaySnapshot? {
    AppServices.shared?.cache.load(TodaySnapshot.self, as: TodaySnapshot.cacheKey)
  }

  /// The last day saved for `userId` (the person signed in now), without the network.
  static func cached(for userId: String?) -> TodaySnapshot? {
    guard let snapshot = saved(), snapshot.belongs(to: userId) else { return nil }
    return snapshot
  }

  /// Who is signed in all the way now (two-step sign-in finished too, when it is on).
  static func currentUserId() async -> String? {
    guard let services = AppServices.shared, let session = await services.auth.currentSession,
      session.complete
    else { return nil }
    return session.user.id
  }

  /// Your tasks, fresh: saved for next time and returned. Without a session
  /// (or before two-step sign-in's code), `.signedOut`; offline (or when the
  /// server can't answer), your saved copy.
  @discardableResult
  static func load(now: Date = Date()) async -> TodaySnapshot {
    guard let services = AppServices.shared else { return .signedOut }
    guard let userId = await currentUserId() else { return signedOut(services) }
    do {
      let me = try await services.tasks.me()
      // The session changed meanwhile (signed out, someone else signed in): not saved for them.
      guard me.id == userId else {
        let current = await currentUserId()
        return cached(for: current) ?? .signedOut
      }
      let tasks = try await services.tasks.myDay(userId: me.id, now: now)
      let snapshot = TodaySnapshot(plan: DayPlan(tasks: tasks, now: now), now: now, userId: me.id)
      services.cache.save(snapshot, as: TodaySnapshot.cacheKey)
      return snapshot
    } catch MahamError.notSignedIn {
      return signedOut(services)
    } catch MahamError.sessionExpired {
      return signedOut(services)
    } catch MahamError.notInTasks {
      // Signed in to Maham One but not in Maham Tasks: nothing to do.
      let empty = TodaySnapshot(plan: DayPlan(tasks: [], now: now), now: now, userId: userId)
      services.cache.save(empty, as: TodaySnapshot.cacheKey)
      return empty
    } catch {
      return cached(for: userId) ?? TodaySnapshot(plan: DayPlan(tasks: [], now: now), now: now, userId: userId)
    }
  }

  /// The session is gone: nothing of the account stays on the widgets.
  private static func signedOut(_ services: AppServices) -> TodaySnapshot {
    services.cache.save(TodaySnapshot.signedOut, as: TodaySnapshot.cacheKey)
    return .signedOut
  }
}
