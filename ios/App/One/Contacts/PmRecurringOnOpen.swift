import MahamKit
import SwiftUI

// Recurring invoices made as the app opens (`useRecurringGeneration`,
// src/app/layout.tsx): there is no server to schedule them, so the web
// creates what is due each time it opens a company, once per company per
// visit, and says how many with a View link to the invoices. It waits until
// the company's copy has caught up with the team (`link.status === 'ready'
// && runtime.syncedOnce`), so two devices don't both create the same
// recurring invoice; here, until the copy is ready and has synced once since
// the app opened it.

/// The companies checked since the app opened, and when each was first opened.
@MainActor
enum PmDueRecurring {
  /// `recurringChecked`: once per company until the app is opened again.
  private static var checked: Set<String> = []
  /// When each company's copy was first opened since the app started: a sync
  /// that ended after it is one this device made since opening.
  private static var openedAt: [String: Date] = [:]

  /// The company on screen changed (or was opened).
  static func opened(_ companyId: String?) {
    guard let companyId, openedAt[companyId] == nil else { return }
    openedAt[companyId] = Date()
  }

  /// The company whose due invoices are made now: its copy is here, no sync
  /// is under way, and one has ended since the app opened it. Nil otherwise,
  /// or once it was checked.
  static func due(_ one: OneData) -> String? {
    guard let companyId = one.companyId, !checked.contains(companyId), one.phase == .ready, !one.syncing,
      let state = one.syncState, state.companyId == companyId, state.status == .ready,
      let synced = state.lastSyncAt, let opened = openedAt[companyId], synced >= opened
    else { return nil }
    return companyId
  }

  /// Makes what is due (for the roles that can save, as the web's saves are
  /// refused for the others) and says how many, with View to the invoices.
  static func run(_ model: AppModel, view: @escaping @MainActor () -> Void) async {
    guard let companyId = due(model.one) else { return }
    checked.insert(companyId)
    let created = await PmRecurringActions.generate(model)
    // Said in the company they were made in.
    guard !created.isEmpty, model.one.companyId == companyId else { return }
    model.confirm(
      tp(created.count, "{count} recurring invoice created", "{count} recurring invoices created"),
      action: ToastAction(label: t("View"), run: view))
  }
}

/// On the shell: watches the company's copy (opened, ready, syncing) and
/// makes the due recurring invoices at the web's moment, while Maham One is
/// on screen.
struct PmRecurringOnOpen: ViewModifier {
  let router: ShellRouter
  let suite: SuiteState
  @Environment(AppModel.self) private var model

  /// What the check waits on: it runs again whenever one of these changes.
  private struct Moment: Hashable {
    let companyId: String?
    let ready: Bool
    let syncing: Bool
    let one: Bool
  }

  func body(content: Content) -> some View {
    let one = model.one
    content
      .onChange(of: one.companyId, initial: true) { _, id in PmDueRecurring.opened(id) }
      .task(
        id: Moment(
          companyId: one.companyId, ready: one.phase == .ready, syncing: one.syncing, one: suite.department == .one)
      ) {
        guard suite.department == .one else { return }
        let router = self.router
        let suite = self.suite
        await PmDueRecurring.run(model) {
          suite.department = .one
          router.go(path: "/invoices")
        }
      }
  }
}
