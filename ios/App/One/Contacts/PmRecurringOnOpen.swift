import MahamKit
import SwiftUI
import UIKit

// Recurring invoices made as the app opens (`useRecurringGeneration`,
// src/app/layout.tsx): there is no server to schedule them, so the web
// creates what is due each time it opens a company, once per company per
// visit, and says how many with a View link to the invoices. It waits until
// the company's copy has caught up with the team (`link.status === 'ready'
// && runtime.syncedOnce`), so two devices don't both create the same
// recurring invoice.
//
// The web's visit is a page load: it empties `recurringChecked` and starts
// `syncedOnce` again. The app stays in memory for days, so a visit here
// begins when the company's copy is opened and each time the app comes back
// from the background; the check then waits for a sync of that visit, and is
// never made from a copy whose last sync failed (the rules are MahamKit's
// `PmRecurringVisits`).

/// The visits of the companies opened here, and what was checked in each.
@MainActor
enum PmDueRecurring {
  /// The visits, and `recurringChecked`.
  private static var visits = PmRecurringVisits()
  /// The account and company whose copy is open, as last seen here.
  private static var current: String?
  /// Invoices made in a company that was left before they were said, by
  /// account and company: said once the person is back in it.
  private static var unsaid: [String: Int] = [:]

  private static func key(_ one: OneData, _ companyId: String) -> String {
    "\(one.userId ?? "")/\(companyId)"
  }

  /// The engine is syncing, as the app or the engine itself last said.
  private static func syncing(_ one: OneData) -> Bool {
    one.syncing || one.engineStatus?.phase == .syncing
  }

  /// The app's returns from the background are listened for (once, for as
  /// long as the app runs, whichever screen is up when it comes back).
  private static var listening = false

  private static func listen() {
    guard !listening else { return }
    listening = true
    _ = NotificationCenter.default.addObserver(
      forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
    ) { _ in
      MainActor.assumeIsolated { PmDueRecurring.cameBack(AppModel.shared.one) }
    }
  }

  /// The company on screen changed, or the shell came on screen: a company
  /// opened a moment ago starts a visit.
  static func opened(_ one: OneData) {
    listen()
    guard let companyId = one.companyId else {
      current = nil
      return
    }
    // The same opening, seen again (the shell is back after the lock): its visit goes on.
    let opening = key(one, companyId)
    guard opening != current else { return }
    current = opening
    // Its engine is new: every sync of it begins after this.
    visits.begin(companyId, at: Date())
  }

  /// The app came back from the background (told before it asks for its
  /// sync): a new visit of the company that is open, as the web's page is
  /// loaded again. A sync under way began before the app was put away, so
  /// what it brings doesn't count.
  private static func cameBack(_ one: OneData) {
    guard let companyId = one.companyId else { return }
    current = key(one, companyId)
    visits.begin(companyId, at: Date(), syncing: syncing(one))
  }

  /// What to do about the due invoices of the company that is open, from its
  /// copy as it is now (`PmRecurringVisits.due`): make them once its copy is
  /// here, no sync is under way, the last one went through, and one has begun
  /// and ended a moment ago, in this visit.
  private static func consider(_ one: OneData, _ companyId: String) -> PmRecurringVisits.Answer {
    let state = one.syncState
    let engine = one.engineStatus
    var ready = false
    if one.phase == .ready, let state, state.companyId == companyId, state.status == .ready { ready = true }
    let copy = PmRecurringVisits.Copy(
      companyId: companyId, ready: ready, syncing: syncing(one), syncedOnce: engine?.syncedOnce == true,
      failed: engine?.phase == .offline || engine?.phase == .error, lastSyncAt: state?.lastSyncAt)
    return visits.due(copy, now: Date(), today: ISODates.today())
  }

  /// Makes what is due (for the roles that can save, as the web's saves are
  /// refused for the others) and says how many, with View to the invoices.
  /// `onScreen`: Maham One is the department on screen. Never while the app
  /// is in the background (iOS wakes it there for a moment): that waits for
  /// the person to come back, and the sync made then.
  static func run(_ model: AppModel, onScreen: Bool, view: @escaping @MainActor () -> Void) async {
    let one = model.one
    guard let companyId = one.companyId else { return }
    let answer = consider(one, companyId)
    guard answer != .wait, onScreen, UIApplication.shared.applicationState != .background else { return }
    if answer == .sync {
      // Held back until now (Maham Tasks was on screen, or the app was away):
      // the copy syncs first, and the end of that sync brings this back, so
      // they are made from what the team has now, as the web makes them.
      visits.asked(companyId, at: Date())
      await one.sync()
      return
    }
    // `recurringChecked.add(company.id)`, before the run: the syncs that follow its saves don't start another.
    visits.check(companyId, today: ISODates.today())
    let said = key(one, companyId)
    let created = await PmRecurringActions.generate(model)
    let count = created.count + (unsaid.removeValue(forKey: said) ?? 0)
    guard count > 0 else { return }
    // Said in the company they were made in, to someone looking: a company
    // left meanwhile, or an app put away (the toast would be gone by the
    // return), hears of them with the next run, when the person is back.
    guard one.companyId == companyId, UIApplication.shared.applicationState != .background else {
      unsaid[said] = count
      return
    }
    model.confirm(
      tp(count, "{count} recurring invoice created", "{count} recurring invoices created"),
      action: ToastAction(label: t("View"), run: view))
  }
}

/// On the shell: watches the company's copy (opened, ready, syncing, what the
/// sync engine last said) and the app coming back, and makes the due
/// recurring invoices at the web's moment, while Maham One is on screen.
struct PmRecurringOnOpen: ViewModifier {
  let router: ShellRouter
  let suite: SuiteState
  @Environment(AppModel.self) private var model

  /// What the check waits on: it runs again whenever one of these changes.
  private struct Moment: Hashable {
    let companyId: String?
    let ready: Bool
    let syncing: Bool
    /// What the sync engine last said: syncing, a sync that went through, or one that failed.
    let engine: SyncStatus.Phase?
    /// The engine of this opening has caught up with the cloud.
    let syncedOnce: Bool
    /// When the copy last caught up: every sync that goes through moves it,
    /// however quickly it began and ended.
    let synced: Date?
    let one: Bool
  }

  func body(content: Content) -> some View {
    let one = model.one
    let engine = one.engineStatus
    content
      .onChange(of: one.companyId, initial: true) { _, _ in PmDueRecurring.opened(one) }
      // After each sync that went through: decisions sent late are tidied.
      .task(id: one.link?.lastSyncAt) { await SuDecide.settleWaiting(model) }
      .task(
        id: Moment(
          companyId: one.companyId, ready: one.phase == .ready, syncing: one.syncing, engine: engine?.phase,
          syncedOnce: engine?.syncedOnce == true, synced: one.link?.lastSyncAt, one: suite.department == .one)
      ) {
        let onScreen = self.suite.department == .one
        let router = self.router
        let suite = self.suite
        await PmDueRecurring.run(model, onScreen: onScreen) {
          // A form with changes on screen asks first.
          router.guarded {
            suite.department = .one
            router.go(path: "/invoices")
          }
        }
      }
  }
}
