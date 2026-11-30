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
