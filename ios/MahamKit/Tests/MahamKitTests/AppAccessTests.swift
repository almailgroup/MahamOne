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
}

extension Roles.AppAccess {
  /// `canEdit(access)`, for these tests.
  fileprivate var canEditApp: Bool { self == .edit || self == .manage }
}
