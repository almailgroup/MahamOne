import MahamKit
import SwiftUI

// What someone may do in each app of Maham One, in one place
// (`src/suite/apps.ts` `appAccess`, MahamKit `Roles.appAccess`): the role's
// access in the app's manifest, lowered by the owner's limits on the member
// (`link.permissions`, which the company's copy on this iPhone keeps). The
// shell (`SuiteState.access`), the app's pages (`AppGateView`, the web's
// `AppGate`) and every area's write gates (`AwAccess`, `DcWrite.edits`,
// `IwGate.edits`, `SwAccess(model, app:)`, `PwKinds.can`) read it, so a member
// the owner made an app view only for sees the web's banner there and no
// Edit, New or Record, as the sync rules (`OutboxRules.byRole`) refuse those
// changes anyway.

/// What someone may do in an app.
@MainActor
enum OwnerLimits {
  /// `roleAccess(app, role)`: what the role alone allows, before any limits;
  /// the same in both layouts.
  static func roleAccess(_ id: SuiteAppID, _ role: MemberRole?) -> SuiteAccess {
    manifest(id).access[AccessKey(role)] ?? .hidden
  }

  /// `appAccess(app, role, true, permissions)`.
  static func access(_ id: SuiteAppID, role: MemberRole?, limits: Roles.Permissions) -> SuiteAccess {
    SuiteAccess(
      Roles.appAccess(
        Roles.App(id), roleAccess: roleAccess(id, role).appAccess, role: role, permissions: limits))
  }

  /// What the app's pages say before them (`Limited`): the view-only banner,
  /// or the app shut. Viewers, who change nothing anywhere, get no banner.
  static func notice(_ id: SuiteAppID, role: MemberRole?, limits: Roles.Permissions) -> Roles.AppNotice? {
    Roles.appNotice(
      Roles.App(id), roleAccess: roleAccess(id, role).appAccess, role: role, permissions: limits,
      readOnly: role == .viewer)
  }

  /// The owner's limits on the signed-in person in the company on screen,
  /// as its copy on this iPhone was last told them (the sync engine asks the
  /// cloud every few minutes). Until that copy is open and has been told
  /// them (a company still downloading, a role that just changed), Maham
  /// People is shut for everyone but the owner (`Roles.heldLimits`): the
  /// cloud sends payroll and people data by the role alone, so the app is
  /// the only lock for a member the owner closed People to, and nothing of
  /// People shows on a guess, as before the role is known.
  static func limits(_ model: AppModel) -> Roles.Permissions {
    Roles.heldLimits(model.business.company?.role, copy: openCopy(model))
  }

  /// Whether the copy has been told the owner's limits on the person
  /// (`Roles.limitsKnown`); the owner has none to wait for.
  static func known(_ model: AppModel) -> Bool {
    Roles.limitsKnown(model.business.company?.role, copy: openCopy(model))
  }

  /// Whether the signed-in person is shown payroll and people data of the
  /// company on screen (`access.people !== 'none'`): Maham People, pay runs
  /// and letters waiting for approval, employees' papers and confidential
  /// ones. Their role sees them (of the companies list's role and the
  /// copy's, the one that sees less decides, as `WebShell.syncRole`), the
  /// owner's limits on them are known, and People isn't turned off for them.
  static func opensPeople(_ model: AppModel) -> Bool {
    guard let company = model.business.company, let state = openCopy(model), Roles.canSeePeople(state.role) else {
      return false
    }
    return Roles.opensPeople(company.role, copy: state)
  }

  /// The copy of the company on screen as the sync engine keeps it now; nil
  /// until it is open. Read as the gates read it (`OneData.gateLink`): the
  /// gates follow the limits the moment the cloud tells them, and nothing
  /// draws again for a sync that changed none of it.
  private static func openCopy(_ model: AppModel) -> SyncState? {
    let one = model.one
    guard let open = one.companyId, open == model.business.company?.id else { return nil }
    return one.gateLink
  }

  /// Whether the person changes records of an app, for the write gates that
  /// have the model: their role in the company's copy (viewers change
  /// nothing; nobody before it is open) and the owner's limits on them.
  static func edits(_ model: AppModel, _ id: SuiteAppID) -> Bool {
    guard let role = model.one.writeLink?.role else { return false }
    return access(id, role: role, limits: limits(model)).canEdit
  }

  /// `edits` for the gates that have no model at hand (People's actions).
  static func edits(_ id: SuiteAppID) -> Bool {
    edits(AppModel.shared, id)
  }

  /// Files kept with a record (`attachment_app`): the app of the record
  /// they are kept with decides; viewers change none.
  static func editsFiles(_ model: AppModel, of ownerId: String) -> Bool {
    guard let role = model.one.writeLink?.role, role != .viewer else { return false }
    let held = limits(model)
    guard Roles.hasLimits(role, held) else { return true }
    // The record they are kept with, in whichever table holds it.
    var owners: [String: JSONValue] = [:]
    for table in Roles.attachmentOwnerTables {
      if let kind = RecordKind(rawValue: table), let found = model.one.record(kind, ownerId) { owners[table] = found }
    }
    let kept = owners
    let record: JSONValue = .object(["ownerId": .string(ownerId)])
    return !Roles.limitBlocksWrite(
      role, held, "attachments", record, lookup: { table, id in id == ownerId ? kept[table] : nil })
  }

  /// The manifest whose role table an app has (Books' is the same in both layouts).
  private static func manifest(_ id: SuiteAppID) -> SuiteApp {
    switch id {
    case .books: SuiteManifests.books
    case .people: SuiteManifests.people
    case .crm: SuiteManifests.crm
    case .compliance: SuiteManifests.compliance
    case .sales: SuiteManifests.sales
    case .inventory: SuiteManifests.inventory
    }
  }
}

extension Roles.App {
  /// The app of the suite, as the owner's limits name it.
  init(_ id: SuiteAppID) {
    switch id {
    case .books: self = .books
    case .people: self = .people
    case .crm: self = .crm
    case .compliance: self = .compliance
    case .sales: self = .sales
    case .inventory: self = .inventory
    }
  }
}

extension SuiteAccess {
  init(_ access: Roles.AppAccess) {
    switch access {
    case .noAccess: self = .hidden
    case .view: self = .view
    case .edit: self = .edit
    case .manage: self = .manage
    }
  }

  var appAccess: Roles.AppAccess {
    switch self {
    case .hidden: .noAccess
    case .view: .view
    case .edit: .edit
    case .manage: .manage
    }
  }
}

// MARK: The pages of an app

private struct AppViewOnlyKey: EnvironmentKey {
  static let defaultValue: String? = nil
}

extension EnvironmentValues {
  /// The banner over the pages of an app the person may only look at
  /// (`AppGate`'s); `WebPage` shows it above the page.
  var appViewOnly: String? {
    get { self[AppViewOnlyKey.self] }
    set { self[AppViewOnlyKey.self] = newValue }
  }
}

/// `AppGate`: the pages of an app, for those who may open it. An app the
/// person may only look at (Compliance for staff, or an app the owner made
/// view only for them) says so above each page; one the owner turned off
/// for them shows why in its place. People keeps its own lock card for the
/// roles that don't see it (`PeGate`). Nothing is said until the role is
/// known, and the page stays the same view when a limit becomes known. A
/// page of Maham People waits with the spinner until the owner's limits on
/// the person are known: neither the page nor a lock card on a guess.
struct AppGateView<Content: View>: View {
  let route: Route
  private let content: () -> Content
  @Environment(SuiteState.self) private var suite: SuiteState?

  init(route: Route, @ViewBuilder content: @escaping () -> Content) {
    self.route = route
    self.content = content
  }

  var body: some View {
    let gate = self.gate
    if waitsForLimits {
      PeLoadingPage()
    } else if let gate, case .off(let byOwner) = gate.notice {
      AppOffPage(name: gate.name, byOwner: byOwner)
    } else {
      // `ViewOnlyBanner`: a viewer is told above every page; the others, above an app's pages
      // they may only look at.
      content().environment(
        \.appViewOnly,
        suite?.role == .viewer
          ? t("You can view this company but not change it. Ask an owner or admin for more access.")
          : gate.flatMap { banner($0) })
    }
  }

  /// A page of Maham People opened before the company's copy has been told
  /// the owner's limits on the person (still downloading, or their role just
  /// changed): People is shut until then (`OwnerLimits.limits`), and the
  /// page shows the spinner as it does before the role is known. The roles
  /// that never see People get their lock card (`PeGate`); the employees of
  /// several companies have their own gate (`PeAnyCompanyGate`).
  private var waitsForLimits: Bool {
    guard let suite, suite.roleKnown, route != .allCompanies else { return false }
    guard suite.appFor(path: route.path, last: nil) == .people else { return false }
    return Roles.canSeePeople(suite.role) && !suite.limitsKnown()
  }

  /// The app the page is of, what to say about it and the name to say it with.
  private var gate: (notice: Roles.AppNotice, name: String)? {
    guard let suite, suite.roleKnown else { return nil }
    // Employees of several companies (`/people/all`): each company's own
    // role and limits decide, not the open one's (`PeAnyCompanyGate`), as
    // the web keeps that page out of People's `AppGate`.
    if route == .allCompanies { return nil }
    let path = route.path
    guard let id = suite.appFor(path: path, last: nil), let notice = suite.notice(id) else { return nil }
    // People's own lock card, for the roles that don't see it.
    if id == .people, case .off = notice, !Roles.canSeePeople(suite.role) { return nil }
    // In the split layout Books' pages are also Maham Sales' and Maham
    // Inventory's: named as the app around them when its limit is the same.
    // Otherwise by the app whose gate they are behind on the web, as the
    // classic layout names it (`appById(app)`): Books' pages opened from
    // CRM (a quote, a customer, a sales order) are Maham Books' there.
    let current = suite.currentApp(path: path)
    let gate = Roles.limitApp(of: Roles.App(id))
    let sameLimit = Roles.limitApp(of: Roles.App(current.id)) == gate
    let gateApp = SuiteManifests.classic.first { Roles.limitApp(of: Roles.App($0.id)) == gate }
    let named = sameLimit ? current : (gateApp ?? suite.app(id))
    return (notice, named.title(arabic: LanguageStore.shared.isArabic))
  }

  private func banner(_ gate: (notice: Roles.AppNotice, name: String)) -> String? {
    guard case .viewOnly(let byOwner) = gate.notice else { return nil }
    return byOwner
      ? t(
        "The owner has made {app} view only for you. Ask the owner if you need to change something.",
        ["app": gate.name])
      : t("You can look at {app} but not change it. Ask the owner of the company if you need more.", ["app": gate.name])
  }
}

/// In place of the pages of an app the person may not open: the owner
/// turned it off for them, or it isn't part of their role.
struct AppOffPage: View {
  let name: String
  let byOwner: Bool
  @Environment(ShellRouter.self) private var router

  var body: some View {
    WebPage {
      Card {
        WebEmptyState(
          icon: .lock,
          title: byOwner
            ? t("The owner has turned {app} off for you", ["app": name])
            : t("{app} is not part of your role", ["app": name]),
          description: t("Ask the owner of the company if you need it.")
        ) {
          WebButton(t("Go to the home page"), variant: .outline) { router.go(.home) }
        }
      }
    }
  }
}

/// The banner over a page of an app the person may only look at (amber, with an eye).
struct AppViewOnlyBanner: View {
  let text: String
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    HStack(alignment: .top, spacing: 10) {
      IconView(.eye, size: 16).padding(.top, 2).accessibilityHidden(true)
      Text(text).font(.web(14)).fixedSize(horizontal: false, vertical: true)
    }
    .foregroundStyle(palette[.amber(900)])
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(palette[.amber(50)], in: shape)
    .overlay { shape.strokeBorder(palette[.amber(600)].opacity(0.2), lineWidth: 1) }
    .accessibilityElement(children: .combine)
  }
}
