import Foundation
import Testing

@testable import MahamKit

/// When the app makes the due recurring invoices by itself
/// (`useRecurringGeneration`, src/app/layout.tsx): only right after a sync of
/// this visit, so a device with an old copy never creates the invoices
/// another device already created; and again at every visit, as the web
/// checks at every page load.
@Suite("Recurring invoices: when the app makes what is due")
struct PmRecurringVisitsTests {
  private let nine = Date(timeIntervalSince1970: 1_800_000_000)
  private let day = "2026-11-30"
  private let nextDay = "2026-12-01"

  /// The app's visits, as it keeps them while it runs.
  private final class Visits {
    private var kept = PmRecurringVisits()

    func begin(_ companyId: String, at now: Date, syncing: Bool = false) {
      kept.begin(companyId, at: now, syncing: syncing)
    }

    func due(_ copy: PmRecurringVisits.Copy, now: Date, today: String) -> PmRecurringVisits.Answer {
      kept.due(copy, now: now, today: today)
    }

    func check(_ companyId: String, today: String) {
      kept.check(companyId, today: today)
    }

    func asked(_ companyId: String, at now: Date) {
      kept.asked(companyId, at: now)
    }
  }

  private func copy(
    _ company: String = "c1", ready: Bool = true, syncing: Bool = false, syncedOnce: Bool = true, failed: Bool = false,
    synced: Date?
  ) -> PmRecurringVisits.Copy {
    PmRecurringVisits.Copy(
      companyId: company, ready: ready, syncing: syncing, syncedOnce: syncedOnce, failed: failed, lastSyncAt: synced)
  }

  @Test func waitsForASyncOfThisVisit() {
    let visits = Visits()
    // Never opened here: nothing.
    #expect(visits.due(copy(synced: nine), now: nine, today: day) == .wait)
    visits.begin("c1", at: nine)
    // The engine of this opening hasn't caught up yet: its first sync is awaited, whatever the copy says.
    let old = nine.addingTimeInterval(-3600)
    #expect(visits.due(copy(syncedOnce: false, synced: old), now: nine, today: day) == .wait)
    #expect(visits.due(copy(syncing: true, syncedOnce: false, synced: old), now: nine, today: day) == .wait)
    #expect(visits.due(copy(syncedOnce: false, failed: true, synced: old), now: nine, today: day) == .wait)
    #expect(visits.due(copy(syncedOnce: false, synced: nil), now: nine, today: day) == .wait)
    // Syncing, or still downloading.
    let synced = nine.addingTimeInterval(4)
    let now = nine.addingTimeInterval(5)
    #expect(visits.due(copy(syncing: true, synced: synced), now: now, today: day) == .wait)
    #expect(visits.due(copy(ready: false, synced: synced), now: now, today: day) == .wait)
    // Caught up since the visit began, a moment ago.
    #expect(visits.due(copy(synced: synced), now: now, today: day) == .make)
  }

  /// 09:00 the app opens on Maham Tasks and the copy syncs; 10:00 another
  /// device creates today's invoices; 11:00 the app is brought back on a bad
  /// connection and Maham One is tapped.
  @Test func neverFromACopyLeftBehind() {
    let visits = Visits()
    visits.begin("c1", at: nine)
    let morning = nine.addingTimeInterval(5)
    let eleven = nine.addingTimeInterval(2 * 3600)
    visits.begin("c1", at: eleven)
    // The sync on coming back is under way, then fails: the morning's copy makes nothing.
    #expect(visits.due(copy(syncing: true, synced: morning), now: eleven.addingTimeInterval(1), today: day) == .wait)
    #expect(visits.due(copy(failed: true, synced: morning), now: eleven.addingTimeInterval(3), today: day) == .wait)
    // Nor before any sync was tried in this visit: one is asked for first.
    #expect(visits.due(copy(synced: morning), now: eleven.addingTimeInterval(3), today: day) == .sync)
    // The connection is back and a sync went through: now it does.
    let caughtUp = eleven.addingTimeInterval(180)
    #expect(visits.due(copy(synced: caughtUp), now: caughtUp.addingTimeInterval(1), today: day) == .make)
  }

  /// Maham Tasks stays on screen while the app is open, then Maham One is
  /// tapped: the copy synced in this visit, but not a moment ago.
  @Test func heldBackItSyncsFirst() {
    let visits = Visits()
    visits.begin("c1", at: nine)
    let synced = nine.addingTimeInterval(600)
    // The syncs have been failing since: nothing, the engine tries again by itself.
    #expect(visits.due(copy(failed: true, synced: synced), now: nine.addingTimeInterval(1800), today: day) == .wait)
    // The last minute's sync went through 40 seconds ago: another is asked for, then it is made.
    #expect(visits.due(copy(synced: synced), now: synced.addingTimeInterval(40), today: day) == .sync)
    let after = synced.addingTimeInterval(PmRecurringVisits.rightAfter)
    #expect(visits.due(copy(synced: synced), now: after, today: day) == .make)
    #expect(visits.due(copy(synced: synced), now: after.addingTimeInterval(0.5), today: day) == .sync)
    let asked = synced.addingTimeInterval(42)
    #expect(visits.due(copy(synced: asked), now: asked.addingTimeInterval(0.2), today: day) == .make)
  }

  /// The app was put away in the middle of a sync, and that sync ends once it
  /// is back: what it read may be as old as when it started.
  @Test func aSyncBegunBeforeTheVisitDoesNotCount() {
    let visits = Visits()
    visits.begin("c1", at: nine)
    let back = nine.addingTimeInterval(3 * 3600)
    visits.begin("c1", at: back, syncing: true)
    #expect(visits.due(copy(syncing: true, synced: nine.addingTimeInterval(5)), now: back, today: day) == .wait)
    // It ended a moment after the app came back: a sync of this visit is asked for.
    let tail = back.addingTimeInterval(1)
    #expect(visits.due(copy(synced: tail), now: tail.addingTimeInterval(0.1), today: day) == .sync)
    #expect(visits.due(copy(synced: tail), now: tail.addingTimeInterval(2), today: day) == .sync)
    #expect(visits.due(copy(syncing: true, synced: tail), now: tail.addingTimeInterval(3), today: day) == .wait)
    // That one began in this visit.
    let fresh = tail.addingTimeInterval(4)
    #expect(visits.due(copy(synced: fresh), now: fresh.addingTimeInterval(0.1), today: day) == .make)
  }

  /// Whatever keeps the copy from catching up (a clock set back an hour, so
  /// every sync looks older than the visit): a sync is asked for once a
  /// minute at most, never in a loop.
  @Test func asksForASyncOnceAMinuteAtMost() {
    let visits = Visits()
    let visit = nine.addingTimeInterval(3600)
    visits.begin("c1", at: visit)
    #expect(visits.due(copy(synced: nine), now: nine, today: day) == .sync)
    visits.asked("c1", at: nine)
    // That sync ended, still "before" the visit.
    let ended = nine.addingTimeInterval(2)
    #expect(visits.due(copy(synced: ended), now: ended, today: day) == .wait)
    #expect(visits.due(copy(synced: ended), now: nine.addingTimeInterval(59), today: day) == .wait)
    #expect(visits.due(copy(synced: ended), now: nine.addingTimeInterval(60), today: day) == .sync)
    // Another company isn't held by it, nor the next visit of this one.
    visits.begin("c2", at: visit)
    #expect(visits.due(copy("c2", synced: nine), now: ended, today: day) == .sync)
    visits.asked("c1", at: nine.addingTimeInterval(60))
    visits.begin("c1", at: nine.addingTimeInterval(70))
    #expect(visits.due(copy(synced: ended), now: nine.addingTimeInterval(71), today: day) == .sync)
  }

  @Test func oncePerVisitAndAgainAtTheNext() {
    let visits = Visits()
    visits.begin("c1", at: nine)
    let synced = nine.addingTimeInterval(2)
    #expect(visits.due(copy(synced: synced), now: synced, today: day) == .make)
    visits.check("c1", today: day)
    // The minute's syncs of the same visit don't check again.
    let minute = synced.addingTimeInterval(60)
    #expect(visits.due(copy(synced: minute), now: minute, today: day) == .wait)
    #expect(visits.due(copy(synced: minute), now: minute.addingTimeInterval(30), today: day) == .wait)
    // Another company has its own visit.
    #expect(visits.due(copy("c2", synced: minute), now: minute, today: day) == .wait)
    visits.begin("c2", at: synced)
    #expect(visits.due(copy("c2", synced: minute), now: minute, today: day) == .make)
    // The app is brought back the next morning: a new visit, checked again once it has synced.
    let morning = nine.addingTimeInterval(24 * 3600)
    visits.begin("c1", at: morning)
    #expect(visits.due(copy(synced: minute), now: morning, today: nextDay) == .sync)
    let again = morning.addingTimeInterval(2)
    #expect(visits.due(copy(synced: again), now: again, today: nextDay) == .make)
    // Left for another company and opened again the same day: a new visit too, after its new engine's first sync.
    visits.check("c1", today: nextDay)
    let reopened = morning.addingTimeInterval(600)
    visits.begin("c1", at: reopened)
    #expect(visits.due(copy(syncedOnce: false, synced: again), now: reopened, today: nextDay) == .wait)
    let third = reopened.addingTimeInterval(2)
    #expect(visits.due(copy(synced: third), now: third, today: nextDay) == .make)
  }

  /// The app stays in view past midnight: tomorrow's invoices are made after
  /// the first sync of the new day, without a new visit.
  @Test func againOnANewDay() {
    let visits = Visits()
    visits.begin("c1", at: nine)
    let synced = nine.addingTimeInterval(2)
    visits.check("c1", today: day)
    #expect(visits.due(copy(synced: synced), now: synced, today: day) == .wait)
    let midnight = nine.addingTimeInterval(15 * 3600)
    #expect(visits.due(copy(synced: midnight), now: midnight.addingTimeInterval(1), today: nextDay) == .make)
    visits.check("c1", today: nextDay)
    #expect(visits.due(copy(synced: midnight), now: midnight.addingTimeInterval(1), today: nextDay) == .wait)
  }
}
