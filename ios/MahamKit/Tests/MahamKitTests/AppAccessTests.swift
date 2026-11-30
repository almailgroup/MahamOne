import Foundation
import Testing

@testable import MahamKit

/// src/suite/apps.test.ts ("the owner’s limits on a member", the split
/// layout's) and src/suite/app-gate.tsx's choice of banner, on the app's
/// port (Access/AppAccess.swift). The roles' own access is the manifests'
/// (`roleAccess`), written out here.
@Suite("App access")
struct AppAccessTests {
  /// `roleAccess(app, role)` of the web's manifests; nil is a company on this device.
  static func roleAccess(_ app: Roles.App, _ role: MemberRole?) -> Roles.AppAccess {
    switch app {
    case .books, .sales, .inventory:
      switch role {
      case .staff: return .edit
      case .viewer: return .view
      default: return .manage
      }
    case .people:
      return role == .staff || role == .viewer ? .noAccess : .manage
    case .crm:
      switch role {
      case .accountant, .staff: return .edit
      case .viewer: return .view
      default: return .manage
      }
    case .compliance:
      return role == .staff || role == .viewer ? .view : .manage
    }
  }

  static let roles: [MemberRole?] = [nil, .owner, .admin, .accountant, .staff, .viewer]
  static let classic: [Roles.App] = [.books, .people, .crm, .compliance]

  func access(_ app: Roles.App, _ role: MemberRole?, _ limits: [Roles.CoreApp: Roles.AppAccess] = [:])
    -> Roles.AppAccess
  {
    Roles.appAccess(
      app, roleAccess: Self.roleAccess(app, role), role: role, permissions: Roles.Permissions(apps: limits))
  }

  func notice(
    _ app: Roles.App, _ role: MemberRole?, _ limits: [Roles.CoreApp: Roles.AppAccess] = [:]
  ) -> Roles.AppNotice? {
    Roles.appNotice(
      app, roleAccess: Self.roleAccess(app, role), role: role, permissions: Roles.Permissions(apps: limits),
      readOnly: role == .viewer)
  }

  @Test func limitsOnlyTakeAwayFromTheRoleAndNeverFromTheOwner() {
    let limits: [Roles.CoreApp: Roles.AppAccess] = [.books: .view, .people: .noAccess, .compliance: .edit]
    #expect(access(.books, .accountant, limits) == .view)
    #expect(access(.people, .accountant, limits) == .noAccess)
    // CRM works on Books' customers and quotes: no more open than Books.
    #expect(access(.crm, .accountant, limits) == .view)
    #expect(access(.compliance, .accountant, limits) == .edit)
    // Staff look at Compliance whatever the limit says.
    #expect(access(.compliance, .staff, limits) == .view)
    for app in Self.classic {
      #expect(access(app, .owner, limits) == access(app, .owner))
      #expect(access(app, nil, limits) == access(app, nil))
      for role in Self.roles {
        #expect(access(app, role) == Self.roleAccess(app, role))
      }
    }
  }

  @Test func booksIsNeverHidden() {
    let off: [Roles.CoreApp: Roles.AppAccess] = [.books: .noAccess]
    #expect(access(.books, .admin, off) == .view)
    #expect(access(.crm, .admin, off) == .view)
    #expect(access(.books, .staff, off) == .view)
    #expect(access(.crm, .staff, off) == .view)
    #expect(access(.compliance, .staff, off) == .view)
    #expect(access(.people, .staff, off) == .noAccess)
  }

  @Test func salesAndInventoryFollowBooks() {
    let viewOnly: [Roles.CoreApp: Roles.AppAccess] = [.books: .view]
    #expect(access(.sales, .accountant, viewOnly) == .view)
    #expect(access(.books, .accountant, viewOnly) == .view)
    #expect(access(.inventory, .accountant, viewOnly) == .view)
    #expect(access(.people, .accountant, viewOnly) == .manage)
    #expect(access(.crm, .accountant, viewOnly) == .view)
    #expect(access(.compliance, .accountant, viewOnly) == .manage)
    for app in [Roles.App.sales, .books, .inventory] {
      #expect(access(app, .admin, [.books: .noAccess]) == .view)
      #expect(access(app, .owner, viewOnly) == .manage)
    }
    // A limit on another app leaves them as they are.
    #expect(access(.sales, .admin, [.people: .noAccess]) == .manage)
  }

  @Test func theLimitsAsTheCopyKeepsThem() {
    let read = Roles.permissions(apps: ["books": "view", "people": "weird", "zzz": "none", "crm": "none"])
    #expect(read == Roles.Permissions(apps: [.books: .view, .crm: .noAccess]))
    #expect(Roles.permissions(apps: nil) == Roles.Permissions())
    #expect(Roles.permissions(apps: [:]) == Roles.Permissions())
  }

  /// A company's copy as the sync engine keeps it: `asked` once it was told
  /// the owner's limits (`my_permissions`), on a server that has them or not.
  func copy(
    _ role: MemberRole, limits: [String: String]? = nil, asked: Bool,
    features: [String]? = ["tables_v16", "super_admin"], status: SyncState.Status = .ready
  ) -> SyncState {
    var state = SyncState(companyId: "co-1", userId: "user-1", role: role, status: status, name: "Made-up")
    state.features = features
    state.permissions = limits
    state.permissionsAt = asked ? Date(timeIntervalSince1970: 1_800_000_000) : nil
    return state
  }

  @Test func limitsNotToldYetAreNotNoLimits() {
    // A new copy (still downloading), or a role just changed: not told yet.
    for role: MemberRole in [.admin, .accountant, .staff, .viewer] {
      #expect(!Roles.limitsKnown(role, copy: copy(role, asked: false, status: .downloading)))
      #expect(!Roles.limitsKnown(role, copy: copy(role, asked: false)))
      // What the server has isn't known either.
      #expect(!Roles.limitsKnown(role, copy: copy(role, asked: false, features: nil)))
      // No copy open.
      #expect(!Roles.limitsKnown(role, copy: nil))
      #expect(Roles.limitsKnown(role, copy: copy(role, asked: true)))
      // A server without the owner's limits has none to tell.
      #expect(Roles.limitsKnown(role, copy: copy(role, asked: false, features: ["tables_v16"])))
    }
    // The owner has no limits to wait for.
    #expect(Roles.limitsKnown(.owner, copy: copy(.owner, asked: false, status: .downloading)))
    #expect(Roles.limitsKnown(.owner, copy: nil))
    // Nobody's role: nothing is known.
    #expect(!Roles.limitsKnown(nil, copy: nil))
  }

  @Test func peopleIsShutUntilTheLimitsAreKnown() {
    for role: MemberRole in [.admin, .accountant] {
      // The owner closed People to them, and the copy hasn't been told yet:
      // nothing of People opens on a guess.
      let downloading = copy(role, asked: false, status: .downloading)
      #expect(Roles.heldLimits(role, copy: downloading) == Roles.Permissions(apps: [.people: .noAccess]))
      #expect(!Roles.opensPeople(role, copy: downloading))
      #expect(!Roles.opensPeople(role, copy: nil))
      #expect(
        Roles.appAccess(
          .people, roleAccess: Self.roleAccess(.people, role), role: role,
          permissions: Roles.heldLimits(role, copy: downloading)) == .noAccess)
      // The other apps are as the role has them meanwhile.
      #expect(
        Roles.appAccess(
          .books, roleAccess: Self.roleAccess(.books, role), role: role,
          permissions: Roles.heldLimits(role, copy: downloading)) == .manage)
      // Told: no limit opens People, "none" keeps it shut, "view" opens it.
      #expect(Roles.opensPeople(role, copy: copy(role, asked: true)))
      #expect(Roles.heldLimits(role, copy: copy(role, asked: true)) == Roles.Permissions())
      #expect(!Roles.opensPeople(role, copy: copy(role, limits: ["people": "none"], asked: true)))
      #expect(Roles.opensPeople(role, copy: copy(role, limits: ["people": "view"], asked: true)))
      #expect(Roles.opensPeople(role, copy: copy(role, limits: ["books": "none"], asked: true)))
      // A role just changed: the limits kept from before stay, People waits to be told.
      let changed = copy(role, limits: ["books": "view"], asked: false)
      #expect(Roles.heldLimits(role, copy: changed) == Roles.Permissions(apps: [.books: .view, .people: .noAccess]))
      #expect(!Roles.opensPeople(role, copy: changed))
      // A server without the owner's limits: the role's access.
      #expect(Roles.opensPeople(role, copy: copy(role, asked: false, features: [])))
    }
    // The owner, whatever the copy says.
    let owners = copy(.owner, limits: ["people": "none"], asked: false, status: .downloading)
    #expect(Roles.opensPeople(.owner, copy: owners))
    #expect(Roles.opensPeople(.owner, copy: nil))
    #expect(Roles.heldLimits(.owner, copy: nil) == Roles.Permissions())
    // Staff and viewers never, and nobody before the role is known.
    for role: MemberRole in [.staff, .viewer] {
      #expect(!Roles.opensPeople(role, copy: copy(role, asked: true)))
    }
    #expect(!Roles.opensPeople(nil, copy: copy(.admin, asked: true)))
  }

  /// The register's form marks a customer's cost sheet confidential by the
  /// role (`!peopleHidden` of `DocumentDialog`), whatever the owner's limit
  /// on Maham People: closed to People, or not told the limits yet, the
  /// person isn't shown confidential papers, but the sheet they add is
  /// marked and saved, never stored open for staff and viewers.
  @Test func confidentialIsChosenByTheRoleWhateverTheLimitOnPeople() {
    let marked: JSONValue = [
      "id": "d1", "ownerType": "other", "clientId": "c1", "type": "customer_cost", "confidential": true,
    ]
    let open: JSONValue = ["id": "d1", "ownerType": "other", "clientId": "c1", "type": "customer_cost"]
    #expect(Privacy.isPrivateRecord("complianceDocuments", marked))
    #expect(!Privacy.isPrivateRecord("complianceDocuments", open))
    for role: MemberRole in [.admin, .accountant] {
      let closed = copy(role, limits: ["people": "none"], asked: true)
      let notTold = copy(role, asked: false, status: .downloading)
      for state in [closed, notTold] {
        #expect(!Roles.opensPeople(role, copy: state))
        #expect(Roles.choosesConfidential(role))
        // The marked sheet is the register's, not Maham People's: it saves.
        let refusal = OutboxRules().refusal(
          state: state, table: "complianceDocuments", before: nil, after: marked, lookup: { _, _ in nil })
        #expect(refusal == nil)
      }
    }
    #expect(Roles.choosesConfidential(.owner))
    // A company kept on this device only has no role.
    #expect(Roles.choosesConfidential(nil))
    // Staff and viewers never choose (their copy holds no confidential paper).
    for role: MemberRole in [.staff, .viewer] {
      #expect(!Roles.choosesConfidential(role))
    }
  }

  @Test func theBannerOrTheLockCard() {
    // The owner's limit: the banner says so.
    #expect(notice(.books, .accountant, [.books: .view]) == .viewOnly(byOwner: true))
    #expect(notice(.sales, .staff, [.books: .view]) == .viewOnly(byOwner: true))
    #expect(notice(.compliance, .admin, [.compliance: .view]) == .viewOnly(byOwner: true))
    #expect(notice(.people, .accountant, [.people: .view]) == .viewOnly(byOwner: true))
    // Books limited to no access is view only, by the owner.
    #expect(notice(.books, .admin, [.books: .noAccess]) == .viewOnly(byOwner: true))
    #expect(notice(.crm, .staff, [.books: .view]) == .viewOnly(byOwner: true))
    // The role's own: staff look at Compliance.
    #expect(notice(.compliance, .staff) == .viewOnly(byOwner: false))
    #expect(notice(.compliance, .staff, [.compliance: .view]) == .viewOnly(byOwner: false))
    // Viewers change nothing anywhere: no banner.
    #expect(notice(.books, .viewer) == nil)
    #expect(notice(.compliance, .viewer, [.compliance: .view]) == nil)
    // Shut.
    #expect(notice(.people, .accountant, [.people: .noAccess]) == .off(byOwner: true))
    #expect(notice(.crm, .admin, [.crm: .noAccess]) == .off(byOwner: true))
    #expect(notice(.people, .staff) == .off(byOwner: false))
    #expect(notice(.people, .viewer) == .off(byOwner: false))
    // Nothing to say.
    #expect(notice(.books, .accountant) == nil)
    #expect(notice(.books, .owner, [.books: .view]) == nil)
    #expect(notice(.people, nil, [.people: .noAccess]) == nil)
    #expect(Roles.AppNotice.off(byOwner: true).byOwner)
    #expect(!Roles.AppNotice.viewOnly(byOwner: false).byOwner)
  }

  @Test func theLimitsTheWriteRulesRefuseBy() {
    // Every app limited to view only refuses its records, as the banner says.
    let state = { (limits: [String: String]) -> SyncState in
      var state = SyncState(companyId: "co-1", userId: "user-1", role: .accountant, status: .ready, name: "Made-up")
      state.permissions = limits
      return state
    }
    let cases: [(app: Roles.CoreApp, table: String, record: JSONValue)] = [
      (.books, "documents", ["id": "d1", "type": "invoice"]),
      (.people, "employees", ["id": "e1"]),
      (.compliance, "vehicles", ["id": "v1"]),
    ]
    for item in cases {
      let limits = [item.app.rawValue: "view"]
      let permissions = Roles.permissions(apps: limits)
      let app = Roles.App(rawValue: item.app.rawValue) ?? .books
      #expect(!Roles.appAccess(app, roleAccess: .manage, role: .accountant, permissions: permissions).canEditApp)
      let refusal = OutboxRules().refusal(
        state: state(limits), table: item.table, before: nil, after: item.record, lookup: { _, _ in nil })
      #expect(refusal == "The owner has made this app view only for you. Ask the owner if you need to change it.")
    }
  }

  /// The register's form stays as it is when a member limited in Maham
  /// People chooses an employee on it (`DocumentDialog`): the save itself is
  /// refused, with the web's words, and a paper of the company still saves.
  @Test func anEmployeesPaperIsRefusedOnSavingForAMemberLimitedInPeople() {
    let words = "The owner has made this app view only for you. Ask the owner if you need to change it."
    let companys: JSONValue = ["id": "d1", "ownerType": "company", "type": "commercial_licence"]
    let employees: JSONValue = ["id": "d1", "ownerType": "employee", "employeeId": "e1", "type": "health_insurance"]
    for limit in ["view", "none"] {
      let state = copy(.accountant, limits: ["people": limit], asked: true)
      let refusal = { (before: JSONValue?, after: JSONValue?) -> String? in
        OutboxRules().refusal(
          state: state, table: "complianceDocuments", before: before, after: after, lookup: { _, _ in nil })
      }
      #expect(refusal(nil, companys) == nil)
      #expect(refusal(companys, companys) == nil)
      // A new paper of an employee, and an employee chosen on the company's paper.
      #expect(refusal(nil, employees) == words)
      #expect(refusal(companys, employees) == words)
    }
  }
}

extension Roles.AppAccess {
  /// `canEdit(access)`, for these tests.
  fileprivate var canEditApp: Bool { self == .edit || self == .manage }
}
