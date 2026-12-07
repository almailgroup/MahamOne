import Foundation

/// A file or a link on a task (`task_attachments`).
public struct TasksAttachment: Decodable, Sendable, Equatable, Identifiable {
  public let id: String
  public var taskId: String
  public var uploadedBy: String?
  /// "file" or "link".
  public var kind: String
  public var name: String
  public var storagePath: String?
  public var url: String?
  public var mimeType: String?
  public var sizeBytes: Int?
  public var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id, kind, name, url
    case taskId = "task_id"
    case uploadedBy = "uploaded_by"
    case storagePath = "storage_path"
    case mimeType = "mime_type"
    case sizeBytes = "size_bytes"
    case createdAt = "created_at"
  }

  public var isImage: Bool { (mimeType ?? "").hasPrefix("image/") }
}

/// maham-tasks/src/lib/attachments.ts.
public enum TasksAttachments {
  /// `ATTACHMENT_BUCKET`.
  public static let bucket = "tasks-attachments"
  /// `MAX_ATTACHMENT_BYTES`: 25 MB.
  public static let maxBytes = 25 * 1024 * 1024

  /// `attachmentPath`: `<task>/<uuid>-<ascii stem>.<ext>`; the name people
  /// read is kept on the row, the key only has to be safe and keep its extension.
  public static func path(taskId: String, fileName: String, id: UUID = UUID()) -> String {
    let dot = fileName.lastIndex(of: ".")
    let hasExtension = dot.map { $0 > fileName.startIndex && fileName.index(after: $0) < fileName.endIndex } ?? false
    let stemText = hasExtension ? String(fileName[..<dot!]) : fileName
    let extText = hasExtension ? String(fileName[fileName.index(after: dot!)...]) : ""

    func ascii(_ value: String) -> String {
      let decomposed = value.decomposedStringWithCompatibilityMapping
      var kept = ""
      for scalar in decomposed.unicodeScalars {
        let c = Character(scalar)
        if scalar.isASCII && (c.isLetter || c.isNumber || c == "_" || c == "." || c == "-" || c == " ") { kept.append(c) }
      }
      // Runs of spaces become one dash; leading dots and dashes go.
      var dashed = ""
      var space = false
      for c in kept {
        if c == " " {
          if !space { dashed.append("-") }
          space = true
        } else {
          dashed.append(c)
          space = false
        }
      }
      while let first = dashed.first, first == "." || first == "-" { dashed.removeFirst() }
      return dashed
    }

    let stem = String(ascii(stemText).suffix(100))
    let ext = String(
      extText.decomposedStringWithCompatibilityMapping.unicodeScalars
        .filter { $0.isASCII && (Character($0).isLetter || Character($0).isNumber || $0 == "_") }
        .map(Character.init)
        .prefix(16))
    return "\(taskId)/\(id.uuidString.lowercased())-\(stem.isEmpty ? "file" : stem)\(ext.isEmpty ? "" : ".\(ext)")"
  }

  /// `linkHost`: the host without "www.".
  public static func host(_ url: String) -> String {
    guard let host = URL(string: url)?.host else { return url }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }
}

extension TasksRepository {
  /// The task's files and links, the newest first.
  public func attachments(taskId: String) async throws -> [TasksAttachment] {
    try await db.select(
      "task_attachments", schema: .tasks,
      [.select("*"), .eq("task_id", taskId), .order("created_at", ascending: false)])
  }

  /// Uploads a file to the task (as the browser does), then records it; the
  /// file goes again if the record is refused.
  public func attachFile(taskId: String, name: String, data: Data, mimeType: String?, by me: String) async throws {
    guard data.count <= TasksAttachments.maxBytes else { throw TasksActionError("attach.tooBig") }
    let path = TasksAttachments.path(taskId: taskId, fileName: name)
    let upload = try await db.storage(
      method: "POST", path: "object/\(TasksAttachments.bucket)/\(path)", body: data,
      headers: ["Content-Type": mimeType ?? "application/octet-stream", "cache-control": "max-age=3600"])
    guard (200..<300).contains(upload.status) else { throw TasksActionError("attach.uploadFailed") }
    struct New: Encodable {
      let task_id: String
      let uploaded_by: String
      let kind: String
      let name: String
      let storage_path: String
      let mime_type: String?
      let size_bytes: Int
    }
    do {
      try await db.insert(
        "task_attachments", schema: .tasks,
        New(
          task_id: taskId, uploaded_by: me, kind: "file", name: name, storage_path: path, mime_type: mimeType,
          size_bytes: data.count))
    } catch {
      _ = try? await db.storage(
        method: "DELETE", path: "object/\(TasksAttachments.bucket)",
        body: try? JSONEncoder().encode(["prefixes": [path]]), headers: ["Content-Type": "application/json"])
      throw TasksActionError("action.fileNotAttached")
    }
  }

  /// `addLinkAttachment`: a name and an http(s) address.
  public func attachLink(taskId: String, name: String, url: String, by me: String) async throws {
    let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let address = url.trimmingCharacters(in: .whitespacesAndNewlines)
    // `linkSchema`'s URL: at most 2,048 characters, as the website refuses longer.
    if address.utf16.count > 2048 { throw TasksActionError("validation.urlTooLong") }
    guard !label.isEmpty, label.utf16.count <= 255,
      let parsed = URL(string: address), ["http", "https"].contains(parsed.scheme?.lowercased() ?? "")
    else { throw TasksActionError("action.checkFields") }
    try await db.insert(
      "task_attachments", schema: .tasks,
      ["task_id": taskId, "uploaded_by": me, "kind": "link", "name": label, "url": address])
  }

  /// `deleteAttachment`: the row, then the file.
  public func deleteAttachment(_ attachment: TasksAttachment) async throws {
    let gone = try await db.deleteCounting("task_attachments", schema: .tasks, where: [.eq("id", attachment.id)])
    if gone == 0 {
      // Still there, and not removed: the database said no (`action.noPermissionRemove`).
      let left = (try? await db.count("task_attachments", schema: .tasks, [.eq("id", attachment.id)])) ?? 0
      throw TasksActionError(left > 0 ? "action.noPermissionRemove" : "action.attachmentGone")
    }
    if let path = attachment.storagePath {
      _ = try? await db.storage(
        method: "DELETE", path: "object/\(TasksAttachments.bucket)",
        body: try? JSONEncoder().encode(["prefixes": [path]]), headers: ["Content-Type": "application/json"])
    }
  }

  /// A file's bytes, as the signed-in person.
  public func attachmentData(_ attachment: TasksAttachment) async throws -> Data {
    guard let path = attachment.storagePath else { throw TasksActionError("action.attachmentNoFile") }
    let answer = try await db.storage(method: "GET", path: "object/authenticated/\(TasksAttachments.bucket)/\(path)")
    guard (200..<300).contains(answer.status) else { throw TasksActionError("action.downloadFailed") }
    return answer.data
  }
}
