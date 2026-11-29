import Foundation

/// Profile pictures (avatar-upload.tsx, `lib/positions.ts`): straight to the
/// public `tasks-avatars` bucket under the person's own folder, then only the
/// picture's address is written to the profile.
public enum TasksAvatars {
  public static let bucket = "tasks-avatars"
  /// The bucket's limit.
  public static let maxBytes = 2 * 1024 * 1024
  public static let mimeTypes = ["image/png", "image/jpeg", "image/webp", "image/gif"]

  /// `avatarPath`: the person's id first (the storage rule reads it), and the
  /// time, so the new picture isn't served from the cache of the old one.
  public static func path(userId: String, fileName: String, now: Date = Date()) -> String {
    let lower = fileName.lowercased()
    let ext = [".png", ".jpg", ".jpeg", ".webp", ".gif"].first { lower.hasSuffix($0) } ?? ".png"
    return "\(userId)/avatar-\(Int64((now.timeIntervalSince1970 * 1000).rounded(.down)))\(ext)"
  }

  /// `getPublicUrl`.
  public static func publicURL(base: URL, path: String) -> String {
    base.appendingPathComponent("storage/v1/object/public/\(bucket)/\(path)").absoluteString
  }

  /// `setOwnAvatar`: a web address, or nothing.
  public static func isAddress(_ url: String) -> Bool {
    let lower = url.lowercased()
    return lower.hasPrefix("https://") || lower.hasPrefix("http://")
  }
}

extension TasksRepository {
  /// Uploads the picture and answers its public address.
  public func uploadAvatar(userId: String, data: Data, mimeType: String, fileName: String) async throws -> String {
    guard TasksAvatars.mimeTypes.contains(mimeType) else { throw TasksActionError("avatar.badType") }
    guard data.count <= TasksAvatars.maxBytes else { throw TasksActionError("avatar.tooBig") }
    let path = TasksAvatars.path(userId: userId, fileName: fileName)
    let upload = try await db.storage(
      method: "POST", path: "object/\(TasksAvatars.bucket)/\(path)", body: data,
      headers: ["Content-Type": mimeType, "cache-control": "max-age=3600", "x-upsert": "true"])
    guard (200..<300).contains(upload.status) else { throw TasksActionError("avatar.uploadFailed") }
    return TasksAvatars.publicURL(base: db.auth.config.supabaseURL, path: path)
  }

  /// `setOwnAvatar`: the picture on the person's own profile; "" takes it off.
  public func setOwnAvatar(_ url: String, userId: String) async throws {
    let address = url.trimmingCharacters(in: .whitespacesAndNewlines)
    if !address.isEmpty && !TasksAvatars.isAddress(address) { throw TasksActionError("action.imageNotSaved") }
    struct Patch: Encodable {
      let avatar_url: String?
      func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(avatar_url, forKey: .avatar_url)
      }
      enum Key: String, CodingKey { case avatar_url }
    }
    struct Row: Decodable { let id: String }
    let rows: [Row] = try await db.update(
      "profiles", schema: .tasks, Patch(avatar_url: address.isEmpty ? nil : address), where: [.eq("id", userId)],
      returning: "id")
    if rows.isEmpty { throw TasksActionError("db.noPermission") }
  }
}
