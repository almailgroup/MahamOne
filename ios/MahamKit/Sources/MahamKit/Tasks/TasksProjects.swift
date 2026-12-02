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

extension TasksRepository {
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

  /// `getProjectMembers`.
  public func projectMembers(_ projectId: String) async throws -> [TasksProfile] {
    struct Row: Decodable { let user: TasksProfile? }
    let rows: [Row] = try await db.select(
      "project_members", schema: .tasks,
      [.select("user:profiles!project_members_user_id_fkey(*)"), .eq("project_id", projectId)])
    return rows.compactMap(\.user)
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

  /// `withdrawStatusUpdate`: its author's, or any for an admin.
  public func withdrawStatusUpdate(_ id: String) async throws {
    let gone = try await db.deleteCounting("project_status_updates", schema: .tasks, where: [.eq("id", id)])
    if gone == 0 { throw TasksActionError("db.notFound") }
  }

  static func checkedProject(_ name: String, _ description: String) throws -> (String, String?) {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    // `projectSchema`'s messages.
    if trimmed.isEmpty { throw TasksActionError("validation.projectNameRequired") }
    if trimmed.utf16.count > 120 { throw TasksActionError("validation.nameMax") }
    let words = description.trimmingCharacters(in: .whitespacesAndNewlines)
    guard words.utf16.count <= 2000 else { throw TasksActionError("validation.descriptionMax2000") }
    return (trimmed, words.isEmpty ? nil : words)
  }
}
