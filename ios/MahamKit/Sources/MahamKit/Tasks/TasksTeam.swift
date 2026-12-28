import Foundation

/// An invite nobody has accepted yet (`invites`; admins see them).
public struct TasksInvite: Decodable, Sendable, Equatable, Identifiable {
  public var email: String
  public var fullName: String?
  public var role: TasksRole
  public var expiresAt: Date?

  public var id: String { email }

  enum CodingKeys: String, CodingKey {
    case email, role
    case fullName = "full_name"
    case expiresAt = "expires_at"
  }
}

/// `POSITION_PRESETS` (maham-tasks/src/lib/positions.ts): suggestions; any
/// position up to 60 characters will do.
public enum TasksPositions {
  public static let presets = [
    "Sales", "Technical Support", "Finance", "HR", "Operation Manager", "General Manager", "Supervisor", "Engineer",
  ]
  public static let maxLength = 60
}

/// `newMemberSchema` (add-member-dialog.tsx): what is wrong with each field, all at once.
public enum TasksNewMember {
  /// The message key of each field's problem ("fullName", "email"); empty when both will do.
  public static func problems(fullName: String, email: String) -> [String: String] {
    var out: [String: String] = [:]
    do {
      try TasksValidation.checkName(
        fullName.trimmingCharacters(in: .whitespacesAndNewlines), short: "validation.enterTheirName")
    } catch let refusal as TasksActionError {
      out["fullName"] = refusal.key
    } catch {}
    do {
      try TasksValidation.checkEmail(email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    } catch let refusal as TasksActionError {
      out["email"] = refusal.key
    } catch {}
    return out
  }
}

/// What Maham One's Team page can do about Maham Tasks (`team_access`), for one
/// of its admins: nobody else has a say in who is in it, whatever their role
/// in the company.
public struct TasksAccess: Sendable, Equatable {
  public enum State: String, Sendable {
    /// Two-step sign-in has to be turned on first.
    case setup
    /// It is on, but this session was the password alone.
    case code
    case ready
  }
  public enum Place: Sendable { case inside, invited, outside }

  public let state: State
  /// Who is in, by id, with their email in small letters.
  public let people: [String: String]
  /// Emails invited and not joined yet; known only when ready.
  public let invites: Set<String>

  public init(state: State, people: [String: String], invites: Set<String>) {
    self.state = state
    self.people = people
    self.invites = invites
  }

  /// Where somebody stands: a member of the company by their id, an address invited to it by email.
  public func place(userId: String?, email: String) -> Place {
    let address = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let userId {
      if people[userId] != nil { return .inside }
    } else if people.values.contains(address) {
      return .inside
    }
    return invites.contains(address) ? .invited : .outside
  }
}

extension TasksRepository {
  /// nil for anyone but a Maham Tasks admin, and before the database has the switch.
  public func teamAccess() async throws -> TasksAccess? {
    struct Person: Decodable {
      let id: String
      let email: String
    }
    struct Answer: Decodable {
      let state: String
      let people: [Person]?
      let invites: [String]?
    }
    let answer: Answer
    do {
      answer = try await db.rpc("team_access", schema: .tasks, NoParams())
    } catch MahamError.server(let status, let code, _)
      where status == 404 || code == "PGRST202" || code == "PGRST106"
    {
      return nil
    }
    guard let state = TasksAccess.State(rawValue: answer.state) else { return nil }
    return TasksAccess(
      state: state,
      people: Dictionary((answer.people ?? []).map { ($0.id, $0.email) }, uniquingKeysWith: { first, _ in first }),
      invites: Set(answer.invites ?? []))
  }

  /// `set_teammate`: lets somebody into Maham Tasks, or locks them out with their work kept.
  @discardableResult
  public func setAccess(_ on: Bool, userId: String?, email: String, name: String?) async throws -> TasksAccess.Place {
    struct Params: Encodable {
      let p_on: Bool
      let p_email: String
      let p_user: String?
      let p_full_name: String?
    }
    struct Answer: Decodable { let status: String }
    let answer: Answer = try await db.rpc(
      "set_teammate", schema: .tasks,
      Params(p_on: on, p_email: email, p_user: userId, p_full_name: (name ?? "").isEmpty ? nil : name))
    switch answer.status {
    case "in": return .inside
    case "invited": return .invited
    default: return .outside
    }
  }

  /// Open invites, the oldest first.
  public func invites(now: Date = Date()) async throws -> [TasksInvite] {
    try await db.select(
      "invites", schema: .tasks,
      [.select("email,full_name,role,expires_at"), .gt("expires_at", TasksDays.stamp(now)), .order("created_at")])
  }

  /// `addTeamMember` (`add_teammate`): "invited", or "already" on the team.
  public func addTeammate(email: String, fullName: String, role: TasksRole) async throws -> String {
    struct Params: Encodable {
      let p_email: String
      let p_full_name: String
      let p_role: String
    }
    struct Result: Decodable { let status: String? }
    let name = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
    // `newMemberSchema`: their full name, then a valid email.
    try TasksValidation.checkName(name, short: "validation.enterTheirName")
    let address = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    try TasksValidation.checkEmail(address)
    let data = try await db.rpcData(
      "add_teammate", schema: .tasks,
      body: try MahamJSON.encoder().encode(Params(p_email: address, p_full_name: name, p_role: role.rawValue)))
    let result = try? JSONDecoder().decode(Result.self, from: data)
    return result?.status == "already" ? "already" : "invited"
  }

  /// `withdrawInvite`.
  public func withdrawInvite(email: String) async throws {
    try await db.delete("invites", schema: .tasks, where: [.eq("email", email)])
  }

  /// `removeMemberTwoStep` (`remove_two_step`): how many factors went.
  public func removeTwoStep(userId: String) async throws -> Int {
    struct Params: Encodable { let p_user: String }
    let removed: Int? = try await db.rpc("remove_two_step", schema: .tasks, Params(p_user: userId))
    return removed ?? 0
  }

  /// `updateMemberRole`.
  public func setRole(userId: String, role: TasksRole) async throws {
    struct Patch: Encodable { let role: String }
    struct Row: Decodable { let id: String }
    let rows: [Row] = try await db.update(
      "profiles", schema: .tasks, Patch(role: role.rawValue), where: [.eq("id", userId)], returning: "id")
    if rows.isEmpty { throw TasksActionError("action.noPermissionRoles") }
  }

  /// `updateMemberPosition`: nil or empty clears it.
  public func setPosition(userId: String, jobTitle: String?) async throws {
    let title = jobTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard title.utf16.count <= TasksPositions.maxLength else { throw TasksActionError("action.positionInvalid") }
    struct Patch: Encodable {
      let job_title: String?
      func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(job_title, forKey: .job_title)
      }
      enum CodingKeys: String, CodingKey { case job_title }
    }
    struct Row: Decodable { let id: String }
    let rows: [Row] = try await db.update(
      "profiles", schema: .tasks, Patch(job_title: title.isEmpty ? nil : title), where: [.eq("id", userId)],
      returning: "id")
    if rows.isEmpty { throw TasksActionError("action.noPermissionPositions") }
  }
}
