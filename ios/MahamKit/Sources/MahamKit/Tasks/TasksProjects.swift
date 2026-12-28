import Foundation

/// A project's status update (`project_status_updates`).
public struct TasksStatusUpdate: Decodable, Sendable, Equatable, Identifiable {
  public struct Author: Decodable, Sendable, Equatable {
    public var id: String
    public var fullName: String?
    public var email: String?
    enum CodingKeys: String, CodingKey {
      case id, email
      case fullName = "full_name"
    }
    public var name: String { fullName ?? email ?? "" }
  }

  public let id: String
  public var projectId: String
  public var authorId: String?
  /// "on_track", "at_risk" or "off_track".
  public var status: String
  public var body: String
  public var createdAt: Date
  public var author: Author?

  enum CodingKeys: String, CodingKey {
    case id, status, body, author
    case projectId = "project_id"
    case authorId = "author_id"
    case createdAt = "created_at"
  }

  public static let statuses = ["on_track", "at_risk", "off_track"]
}

extension TasksPermissions {
  /// Edit, archive or delete a project: an admin, or the manager who made it.
  public func canManageProject(_ project: TasksProject) -> Bool {
    isAdmin || (manages && project.createdBy == userId)
  }
}

/// The project form's checks (`projectSchema`), field by field, as the
/// website's dialog shows them under each field.
public enum TasksProjectForm {
  /// The inputs' `maxLength`: typing stops there.
  public static let nameLimit = 120
  public static let descriptionLimit = 2000

  /// The message key of each field's problem ("name", "description"); empty when both will do.
  public static func problems(name: String, description: String) -> [String: String] {
    var out: [String: String] = [:]
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      out["name"] = "validation.projectNameRequired"
    } else if trimmed.utf16.count > nameLimit {
      out["name"] = "validation.nameMax"
    }
    if description.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > descriptionLimit {
      out["description"] = "validation.descriptionMax2000"
    }
    return out
  }
}

extension TasksProfile {
  /// People by name (their email when they have none), as the website lists
  /// a project's members (`byName` in queries.ts).
  public static func byName(_ people: [TasksProfile]) -> [TasksProfile] {
    people.sorted { ($0.fullName ?? $0.email).localizedCompare($1.fullName ?? $1.email) == .orderedAscending }
  }
}

extension TasksRepository {
  /// `getProject`: nil when there is no such project or it isn't this
  /// person's to see (the database hides it, or refuses an id that isn't
  /// one), which the website answers alike with its "Not found". No
  /// connection, or a server that didn't answer, still throws.
  public func project(_ id: String) async throws -> TasksProject? {
    do {
      let rows: [TasksProject] = try await db.select(
        "projects", schema: .tasks,
        [.select("id,name,description,archived_at,created_at,created_by"), .eq("id", id), .limit(1)])
      return rows.first
    } catch MahamError.permission {
      return nil
    } catch MahamError.server(let status, _, _) where status == 400 || status == 404 {
      // An id that isn't one, or nothing there. A busy server (408, 429) still throws: Try again.
      return nil
    }
  }

  /// `createProject`: its id.
  public func createProject(name: String, description: String, by userId: String) async throws -> String {
    let (name, words) = try Self.checkedProject(name, description)
    struct New: Encodable {
      let name: String
      let description: String?
      let created_by: String
    }
    struct Row: Decodable { let id: String }
    let rows: [Row] = try await db.insert(
      "projects", schema: .tasks, New(name: name, description: words, created_by: userId), returning: "id")
    guard let id = rows.first?.id else { throw TasksActionError("action.checkFields") }
    return id
  }

  /// `updateProject`.
  public func updateProject(_ id: String, name: String, description: String) async throws {
    let (name, words) = try Self.checkedProject(name, description)
    struct Patch: Encodable {
      let name: String
      let description: String?
      func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(description, forKey: .description)
      }
      enum CodingKeys: String, CodingKey { case name, description }
    }
    struct Row: Decodable { let id: String }
    let rows: [Row] = try await db.update(
      "projects", schema: .tasks, Patch(name: name, description: words), where: [.eq("id", id)], returning: "id")
    if rows.isEmpty { throw TasksActionError("action.noPermissionEditProject") }
  }

  /// `deleteProject`: with everything in it.
  public func deleteProject(_ id: String) async throws {
    let gone = try await db.deleteCounting("projects", schema: .tasks, where: [.eq("id", id)])
    if gone == 0 { throw TasksActionError("action.noPermissionDeleteProject") }
  }

  /// `setProjectArchived` (`set_project_archived`).
  public func setProjectArchived(_ id: String, archived: Bool) async throws {
    struct Params: Encodable {
      let project: String
      let archived: Bool
    }
    _ = try await db.rpcData(
      "set_project_archived", schema: .tasks, body: try MahamJSON.encoder().encode(Params(project: id, archived: archived)))
  }

  /// `getProjectMembers`: by name. A read the database refuses is tried the
  /// long way, the membership and the profiles apart, as the website does
  /// (`membersTheLongWay`); one that fails both ways, or finds no
  /// connection, throws, so nobody is shown as off a project they are on.
  public func projectMembers(_ projectId: String) async throws -> [TasksProfile] {
    struct Row: Decodable { let user: TasksProfile? }
    do {
      let rows: [Row] = try await db.select(
        "project_members", schema: .tasks,
        [.select("user:profiles!project_members_user_id_fkey(*)"), .eq("project_id", projectId)])
      return TasksProfile.byName(rows.compactMap(\.user).filter { $0.accessOffAt == nil })
    } catch MahamError.server, MahamError.permission, MahamError.decoding {
      return TasksProfile.byName(try await membersTheLongWay(projectId))
    }
  }

  /// The membership and the profiles read separately: no relationship to resolve.
  private func membersTheLongWay(_ projectId: String) async throws -> [TasksProfile] {
    struct Row: Decodable { let user_id: String }
    let rows: [Row] = try await db.select(
      "project_members", schema: .tasks, [.select("user_id"), .eq("project_id", projectId)])
    let ids = rows.map(\.user_id)
    if ids.isEmpty { return [] }
    let people: [TasksProfile] = try await db.select("profiles", schema: .tasks, [.select("*"), .in("id", ids)])
    return people.filter { $0.accessOffAt == nil }
  }

  /// `addProjectMember` (already on it is fine).
  public func addProjectMember(_ projectId: String, userId: String, by me: String) async throws {
    do {
      try await db.insert(
        "project_members", schema: .tasks, ["project_id": projectId, "user_id": userId, "added_by": me])
    } catch MahamError.server(_, let code, _) where code == "23505" {
    }
  }

  /// `removeProjectMember`.
  public func removeProjectMember(_ projectId: String, userId: String) async throws {
    let gone = try await db.deleteCounting(
      "project_members", schema: .tasks, where: [.eq("project_id", projectId), .eq("user_id", userId)])
    if gone == 0 {
      struct Row: Decodable { let user_id: String }
      let still: [Row] = try await db.select(
        "project_members", schema: .tasks,
        [.select("user_id"), .eq("project_id", projectId), .eq("user_id", userId), .limit(1)])
      if !still.isEmpty { throw TasksActionError("action.noPermissionMembership") }
    }
  }

  /// `getProjectStatusUpdates`: the latest first; nil when they can't be read.
  public func statusUpdates(_ projectId: String, limit: Int = 12) async -> [TasksStatusUpdate]? {
    try? await db.select(
      "project_status_updates", schema: .tasks,
      [
        .select("*,author:profiles!project_status_updates_author_id_fkey(id,full_name,email)"),
        .eq("project_id", projectId), .order("created_at", ascending: false), .limit(limit),
      ])
  }

  /// `postStatusUpdate`: how it is going (≤2000 characters).
  public func postStatusUpdate(_ projectId: String, status: String, body: String, by me: String) async throws {
    let words = body.trimmingCharacters(in: .whitespacesAndNewlines)
    if words.isEmpty { throw TasksActionError("health.bodyRequired") }
    if words.utf16.count > 2000 { throw TasksActionError("health.bodyTooLong") }
    guard TasksStatusUpdate.statuses.contains(status) else { throw TasksActionError("action.checkFields") }
    try await db.insert(
      "project_status_updates", schema: .tasks,
      ["project_id": projectId, "author_id": me, "status": status, "body": words])
  }

  /// `withdrawStatusUpdate`: its author's, or any for an admin. The database
  /// removes nothing, without an error, when it isn't the person's to withdraw.
  public func withdrawStatusUpdate(_ id: String) async throws {
    let gone = try await db.deleteCounting("project_status_updates", schema: .tasks, where: [.eq("id", id)])
    if gone == 0 { throw TasksActionError("health.notYours") }
  }

  static func checkedProject(_ name: String, _ description: String) throws -> (String, String?) {
    // `projectSchema`'s messages, the name's first.
    let problems = TasksProjectForm.problems(name: name, description: description)
    if let key = problems["name"] ?? problems["description"] { throw TasksActionError(key) }
    let words = description.trimmingCharacters(in: .whitespacesAndNewlines)
    return (name.trimmingCharacters(in: .whitespacesAndNewlines), words.isEmpty ? nil : words)
  }
}
