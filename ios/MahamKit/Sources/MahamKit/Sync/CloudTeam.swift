import Foundation

// Settings → Team (src/pages/settings/team.tsx): the company's members and
// their roles, the owner's limits on each, invitations, and handing the
// company over or leaving it. The database's own functions, called as the
// signed-in person (src/cloud/supabase-api.ts); the server checks who may.

/// A member of a company (`company_team`).
public struct TeamMember: Sendable, Identifiable, Hashable {
  public let userId: String
  public let fullName: String
  public let email: String
  public let role: MemberRole
  public let joinedAt: String
  public var id: String { userId }
  /// `member.fullName || member.email`.
  public var label: String { fullName.isEmpty ? email : fullName }

  public init(userId: String, fullName: String, email: String, role: MemberRole, joinedAt: String) {
    self.userId = userId
    self.fullName = fullName
    self.email = email
    self.role = role
    self.joinedAt = joinedAt
  }
}

/// An invitation not used yet (`list_invites`, `create_invite`).
public struct TeamInvite: Sendable, Identifiable, Hashable {
  public let id: String
  public let email: String
  public let role: MemberRole
  public let token: String
  public let createdAt: String
  public let expiresAt: String
  public let invitedByName: String
}

/// What the owner lets a member do (`team_permissions`).
public struct MemberAccess: Sendable, Hashable {
  public let userId: String
  public let permissions: Roles.Permissions
  public let canApprove: Bool
}

/// An invitation as the invitee sees it (`invite_details`).
public struct InviteDetails: Sendable, Equatable {
  public let companyId: String
  public let companyName: String
  public let invitedByName: String
  public let email: String
  public let role: MemberRole
  public let expiresAt: String
  /// pending, expired, revoked or accepted.
  public let status: String
  /// The invitation is for the signed-in person's address.
  public let emailMatches: Bool
}

/// A company joined (`accept_invite`).
public struct JoinedCompany: Sendable, Equatable {
  public let companyId: String
  public let companyName: String
  public let role: MemberRole
}

/// A company the signed-in person owns (`owned_companies_overview`).
public struct OwnedCompany: Sendable, Identifiable, Hashable {
  public let id: String
  public let name: String
  public let members: Int
  /// Approval requests waiting for a decision.
  public let pendingApprovals: Int
}

extension SupabaseCloudAPI {
  /// `ownedCompanies`: nil when the server doesn't have it yet.
  public func ownedCompanies() async throws -> [OwnedCompany]? {
    guard let answer = try await optionalCall("owned_companies_overview", [:]) else { return nil }
    return Self.rows(answer).map { row in
      OwnedCompany(
        id: Self.text(row["company_id"]), name: Self.text(row["name"]),
        members: Int(Self.int64(row["members"]) ?? 0), pendingApprovals: Int(Self.int64(row["pending_approvals"]) ?? 0))
    }
  }

  /// `role(value)`: a role this version knows; anything else is a viewer.
  private static func role(_ value: JSONValue?) -> MemberRole {
    MemberRole(rawValue: text(value)) ?? .viewer
  }

  /// `company_team`: everyone in the company.
  public func companyTeam(company: String) async throws -> [TeamMember] {
    Self.rows(try await call("company_team", ["p_company": .string(company)])).map { row in
      TeamMember(
        userId: Self.text(row["user_id"]), fullName: Self.text(row["full_name"]), email: Self.text(row["email"]),
        role: Self.role(row["role"]), joinedAt: Self.text(row["joined_at"]))
    }
  }

  private static func invite(_ row: JSONValue, createdAt: String? = nil) -> TeamInvite {
    TeamInvite(
      id: text(row["id"]), email: text(row["email"]), role: role(row["role"]), token: text(row["token"]),
      createdAt: createdAt ?? text(row["created_at"]), expiresAt: text(row["expires_at"]),
      invitedByName: text(row["invited_by_name"]))
  }

  /// `list_invites`: the invitations not used yet.
  public func listInvites(company: String) async throws -> [TeamInvite] {
    Self.rows(try await call("list_invites", ["p_company": .string(company)])).map { Self.invite($0) }
  }

  /// `create_invite`: a link for one address, as one role, for 7 days.
  public func createInvite(company: String, email: String, role: MemberRole) async throws -> TeamInvite {
    let rows = Self.rows(
      try await call(
        "create_invite", ["p_company": .string(company), "p_email": .string(email), "p_role": .string(role.rawValue)]))
    guard let row = rows.first else { throw CloudError(.server, "The cloud made no invitation.") }
    return Self.invite(row, createdAt: ISO8601DateFormatter().string(from: Date()))
  }

  /// `inviteDetails(token)`: nil when the link isn't valid.
  public func inviteDetails(token: String) async throws -> InviteDetails? {
    guard let row = Self.rows(try await call("invite_details", ["p_token": .string(token)])).first else { return nil }
    return InviteDetails(
      companyId: Self.text(row["company_id"]), companyName: Self.text(row["company_name"]),
      invitedByName: Self.text(row["invited_by_name"]), email: Self.text(row["email"]), role: Self.role(row["role"]),
      expiresAt: Self.text(row["expires_at"]), status: Self.text(row["status"]),
      emailMatches: row["email_matches"] == .bool(true))
  }

  /// `acceptInvite(token)`: the signed-in person joins the company.
  public func acceptInvite(token: String) async throws -> JoinedCompany {
    guard let row = Self.rows(try await call("accept_invite", ["p_token": .string(token)])).first else {
      throw CloudError(.inviteInvalid)
    }
    return JoinedCompany(
      companyId: Self.text(row["company_id"]), companyName: Self.text(row["company_name"]), role: Self.role(row["role"]))
  }

  /// `revoke_invite`.
  public func revokeInvite(id: String) async throws {
    _ = try await call("revoke_invite", ["p_invite": .string(id)])
  }

  /// `set_member_role`.
  public func setMemberRole(company: String, user: String, role: MemberRole) async throws {
    _ = try await call(
      "set_member_role", ["p_company": .string(company), "p_user": .string(user), "p_role": .string(role.rawValue)])
  }

  /// `remove_member`: someone removed, or the person leaving.
  public func removeMember(company: String, user: String) async throws {
    _ = try await call("remove_member", ["p_company": .string(company), "p_user": .string(user)])
  }

  /// `transfer_ownership`: another member becomes the owner; the owner an admin.
  public func transferOwnership(company: String, user: String) async throws {
    _ = try await call("transfer_ownership", ["p_company": .string(company), "p_user": .string(user)])
  }

  /// `team_permissions`: nil when the server doesn't have it yet.
  public func teamPermissions(company: String) async throws -> [MemberAccess]? {
    guard let answer = try await optionalCall("team_permissions", ["p_company": .string(company)]) else { return nil }
    return Self.rows(answer).map { row in
      MemberAccess(
        userId: Self.text(row["user_id"]), permissions: Roles.readPermissions(row["permissions"]),
        canApprove: row["can_approve"] == .bool(true))
    }
  }

  /// `set_member_permissions`: the owner's limits on a member (`{}` for none) and whether they approve.
  public func setMemberPermissions(
    company: String, user: String, permissions: Roles.Permissions, canApprove: Bool
  ) async throws {
    _ = try await call(
      "set_member_permissions",
      [
        "p_company": .string(company), "p_user": .string(user), "p_permissions": Roles.permissionsJSON(permissions),
        "p_can_approve": .bool(canApprove),
      ])
  }

  /// `deleteFromCloud(companyId)`: the owner deletes the company for everyone,
  /// its files first. `beginDeleteCompany` is false on an older server, which
  /// is asked for the person's role before anything is removed.
  public func deleteCompany(company: String, files: StorageFiles) async throws {
    let begun = try await optionalCall("begin_delete_company", ["p_company": .string(company)])
    if begun != .bool(true) {
      let role = try await myCompanies().first { $0.id == company }?.role
      guard role == .owner else { throw CloudError(.permission, "Only the owner can delete the company.") }
    }
    var round = 0
    while true {
      let paths = try await files.list(companyId: company)
      if paths.isEmpty { break }
      if round == 3 { throw CloudError(.server, "Some files could not be removed from the cloud. Try again.") }
      try await files.remove(paths)
      round += 1
    }
    _ = try await call("delete_company", ["p_company": .string(company)])
  }

  /// `set_team_rules`: only the owner makes admins and accountants.
  public func setTeamRules(company: String, seniorRolesOwnerOnly: Bool) async throws {
    _ = try await call(
      "set_team_rules", ["p_company": .string(company), "p_senior_roles_owner_only": .bool(seniorRolesOwnerOnly)])
  }
}

extension Roles {
  /// `MemberPermissions` as the server keeps it: `{ apps: { people: 'none' } }`, or `{}` for none.
  public static func permissionsJSON(_ permissions: Permissions) -> JSONValue {
    guard !permissions.apps.isEmpty else { return .object([:]) }
    var apps: [String: JSONValue] = [:]
    for (app, access) in permissions.apps { apps[app.rawValue] = .string(access.rawValue) }
    return .object(["apps": .object(apps)])
  }

  /// `limitChoices(app, access)`: the levels the owner may give, below the role's own access.
  public static func limitChoices(_ app: CoreApp, _ access: AppAccess) -> [AppAccess] {
    var lower: [AppAccess] = []
    if access == .manage || access == .edit { lower.append(.view) }
    // Books is never hidden: the other apps use its customers and items.
    if access != .noAccess && app != .books { lower.append(.noAccess) }
    return lower
  }
}

/// Invitation links (src/cloud/invite.ts): `#/invite/{token}` on the web
/// app, with a short description (company, who invites, the address and
/// role) the invitee sees before signing in. Joining checks the token, the
/// address and the expiry in the database.
public enum InviteLinks {
  /// Where the web app is (`appBase()` there).
  public static let base = "https://mahamone.com/"

  /// `inviteUrl(token, hint)`.
  public static func url(
    token: String, company: String, by: String, email: String, role: MemberRole, base: String = InviteLinks.base
  ) -> String {
    var pairs: [(String, String)] = []
    if !company.isEmpty { pairs.append(("company", String(company.prefix(120)))) }
    if !by.isEmpty { pairs.append(("by", String(by.prefix(120)))) }
    if !email.isEmpty { pairs.append(("email", email)) }
    pairs.append(("role", role.rawValue))
    let json = "{" + pairs.map { "\(quoted($0.0)):\(quoted($0.1))" }.joined(separator: ",") + "}"
    let encoded = Data(json.utf8).base64EncodedString()
      .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
    return "\(base)#/invite/\(token)?i=\(encoded)"
  }

  /// `parseInviteLink(text)`: the token of a pasted link (the whole address or its #/invite/… part).
  public static func token(in text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let match = trimmed.range(of: "/invite/[0-9a-f]+", options: .regularExpression) else { return nil }
    let token = String(trimmed[match].dropFirst("/invite/".count))
    // `isInviteToken`: 48 to 128 hex characters.
    guard (48...128).contains(token.count) else { return nil }
    return token
  }

  /// A string as `JSON.stringify` writes it.
  static func quoted(_ text: String) -> String {
    var out = "\""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": out += "\\\""
      case "\\": out += "\\\\"
      case "\n": out += "\\n"
      case "\r": out += "\\r"
      case "\t": out += "\\t"
      case "\u{08}": out += "\\b"
      case "\u{0C}": out += "\\f"
      default:
        if scalar.value < 0x20 {
          out += String(format: "\\u%04x", scalar.value)
        } else {
          out.unicodeScalars.append(scalar)
        }
      }
    }
    return out + "\""
  }
}
