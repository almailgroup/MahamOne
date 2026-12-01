import Foundation

// What someone may do in each app of the suite (`appAccess` in
// src/suite/apps.ts) and what the app's pages say about it (`Limited` in
// src/suite/app-gate.tsx): the role's own access, lowered by the owner's
// limits on the member. The app's write gates and its banner read it from
// here, so the buttons follow the same limit the sync rules
// (`OutboxRules.byRole`) and the server refuse changes by.

extension Roles {
  /// The owner's limits as a company's copy keeps them (`link.permissions.apps`,
  /// "books": "view"), keeping only apps and levels this version knows.
  public static func permissions(apps: [String: String]?) -> Permissions {
    readPermissions(.object(["apps": .object((apps ?? [:]).mapValues { .string($0) })]))
  }

  /// Whether a company's copy on this device has been told the owner's
  /// limits on its person (`my_permissions`, asked with every sync and again
  /// after a change of role). The owner has none to wait for. A copy still
  /// being downloaded, or one whose role just changed, hasn't been told yet;
  /// a server without the owner's limits (no `super_admin`) has none to tell.
  public static func limitsKnown(_ role: MemberRole?, copy: SyncState?) -> Bool {
    if role == .owner { return true }
    guard let copy else { return false }
    if copy.permissionsAt != nil { return true }
    guard let features = copy.features else { return false }
    return !features.contains("super_admin")
  }

  /// The owner's limits the app's gates go by: as the copy keeps them and,
  /// until it has been told them (`limitsKnown`), Maham People shut. The
  /// server sends payroll and people data by the role alone, so the app is
  /// the only lock for a member the owner closed People to: nothing of
  /// People shows on a guess, as before the role is known.
  public static func heldLimits(_ role: MemberRole?, copy: SyncState?) -> Permissions {
    var held = permissions(apps: copy?.permissions)
    if !limitsKnown(role, copy: copy) { held.apps[.people] = .noAccess }
    return held
  }

  /// Whether someone is shown payroll and people data (Maham People, pay
  /// runs and letters waiting for approval, employees' papers and
  /// confidential ones): their role sees them (`canSeePeople`; nobody before
  /// it is known), the owner's limits on them are known (`limitsKnown`), and
  /// the owner didn't turn People off for them.
  public static func opensPeople(_ role: MemberRole?, copy: SyncState?) -> Bool {
    guard let role, canSeePeople(role) else { return false }
    return appLimit(role, heldLimits(role, copy: copy), .people) != .noAccess
  }

  /// Whether someone chooses if a register document is confidential
  /// (`!peopleHidden` of the web's `DocumentDialog`): their role alone, never
  /// `opensPeople`. A customer's cost sheet they add starts confidential by
  /// it. A member the owner closed Maham People to (or whose limits aren't
  /// known yet) isn't shown confidential papers in the app, but what they add
  /// is still marked, as on the web: stored open, the sheet and its files
  /// would go to staff and viewers.
  public static func choosesConfidential(_ role: MemberRole?) -> Bool {
    canSeePeople(role)
  }

  /// `appAccess(app, role, true, permissions)`: what someone may do in an
  /// app, from what their role may do there (`roleAccess`, the app's
  /// manifest) and the owner's limits on them, which only take away and
  /// never apply to the owner. Books (and Sales and Inventory, its pages) is
  /// never hidden: limited to no access, it is view only. CRM works on Books'
  /// customers and quotes, so it is never more open than Books.
  public static func appAccess(_ app: App, roleAccess: AppAccess, role: MemberRole?, permissions: Permissions?)
    -> AppAccess
  {
    var access = lowerAccess(roleAccess, appLimit(role, permissions, app))
    if limitApp(of: app) == .books && access == .noAccess { access = .view }
    if app == .crm {
      let books = appLimit(role, permissions, .books)
      access = lowerAccess(access, books == .noAccess ? .view : books)
    }
    return access
  }

  /// What an app's pages say before them (`Limited` of `AppGate`).
  public enum AppNotice: Hashable, Sendable {
    /// The app is shut: "The owner has turned {app} off for you" (`byOwner`)
    /// or "{app} is not part of your role".
    case off(byOwner: Bool)
    /// The banner over a page someone may only look at: "The owner has made
    /// {app} view only for you…" (`byOwner`) or "You can look at {app} but
    /// not change it…".
    case viewOnly(byOwner: Bool)

    /// The owner took it away, not the role.
    public var byOwner: Bool {
      switch self {
      case .off(let byOwner), .viewOnly(let byOwner): byOwner
      }
    }
  }

  /// What `Limited` shows for an app: nothing (nil), the app shut, or the
  /// view-only banner. Someone who changes nothing in the company at all
  /// (`readOnly`: a viewer, or a company no longer shared with them) gets no
  /// banner: they are told so elsewhere. It is the owner's doing when the
  /// access differs from the role's own.
  public static func appNotice(
    _ app: App, roleAccess: AppAccess, role: MemberRole?, permissions: Permissions?, readOnly: Bool
  ) -> AppNotice? {
    let access = appAccess(app, roleAccess: roleAccess, role: role, permissions: permissions)
    let byOwner = access != roleAccess
    if access == .noAccess { return .off(byOwner: byOwner) }
    if access == .view && !readOnly { return .viewOnly(byOwner: byOwner) }
    return nil
  }
}
