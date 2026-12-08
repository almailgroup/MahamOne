import Foundation

/// A to-do line of a note (`personal_note_items`).
public struct TasksNoteItem: Codable, Sendable, Equatable, Identifiable {
  public let id: String
  public var noteId: String
  public var userId: String
  public var content: String
  public var done: Bool
  public var position: Double

  enum CodingKeys: String, CodingKey {
    case id, content, done, position
    case noteId = "note_id"
    case userId = "user_id"
  }

  public init(id: String, noteId: String, userId: String, content: String, done: Bool, position: Double) {
    self.id = id
    self.noteId = noteId
    self.userId = userId
    self.content = content
    self.done = done
    self.position = position
  }
}

/// A note of My List (`personal_notes`): its own, or one shared with the
/// reader; its lines in order, its owner and who else it is shared with.
public struct TasksNote: Decodable, Sendable, Equatable, Identifiable {
  public let id: String
  public var userId: String
  public var title: String
  public var body: String
  public var pinned: Bool
  public var createdAt: Date?
  public var updatedAt: Date?
  public var items: [TasksNoteItem]
  public var owner: TasksProfile?
  public var sharedWith: [TasksProfile]

  enum CodingKeys: String, CodingKey {
    case id, title, body, pinned, items, owner, shares
    case userId = "user_id"
    case createdAt = "created_at"
    case updatedAt = "updated_at"
  }

  private struct Share: Decodable { let user: TasksProfile? }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    userId = try c.decode(String.self, forKey: .userId)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
    pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
    createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
    updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    items = (try c.decodeIfPresent([TasksNoteItem].self, forKey: .items) ?? []).sorted { $0.position < $1.position }
    owner = try c.decodeIfPresent(TasksProfile.self, forKey: .owner)
    // By name (or email), as the website lists the people on a list.
    sharedWith = (try c.decodeIfPresent([Share].self, forKey: .shares) ?? []).compactMap(\.user)
      .sorted { ($0.fullName ?? $0.email).localizedCompare($1.fullName ?? $1.email) == .orderedAscending }
  }

  public init(
    id: String, userId: String, title: String = "", body: String = "", pinned: Bool = false,
    updatedAt: Date? = nil, items: [TasksNoteItem] = [], owner: TasksProfile? = nil, sharedWith: [TasksProfile] = []
  ) {
    self.id = id
    self.userId = userId
    self.title = title
    self.body = body
    self.pinned = pinned
    self.updatedAt = updatedAt
    self.items = items
    self.owner = owner
    self.sharedWith = sharedWith
  }

  public func isMine(_ userId: String) -> Bool { self.userId == userId }

  /// `previewOf`: with lines, "{done}/{total} · {first open line}" (or "all
  /// done"); without, the body's first line, or nil for "No additional text".
  public func preview(allDone: String) -> String? {
    if !items.isEmpty {
      let open = items.filter { !$0.done }
      let progress = "\(items.count - open.count)/\(items.count)"
      let next = open.first?.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return "\(progress) · \(next.isEmpty ? allDone : next)"
    }
    let first = body.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
      .first.map(String.init) ?? ""
    return first.isEmpty ? nil : first
  }

  /// The search of My List: the title, the body or a line holds the words, ignoring case.
  public func matches(_ query: String) -> Bool {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return true }
    return title.lowercased().contains(q) || body.lowercased().contains(q)
      || items.contains { $0.content.lowercased().contains(q) }
  }
}

/// A refusal the website words itself (`fail("action.…")`): the key of its
/// words in the Tasks dictionary.
public struct TasksActionError: Error, Equatable, Sendable {
  public let key: String
  public init(_ key: String) { self.key = key }

  /// The task was made, but a part of it wasn't saved: not to be made again.
  public var taskWasCreated: Bool {
    ["action.assigneesNotSaved", "task.labelsNotSaved", "template.stepsNotSaved"].contains(key)
  }
}

/// The limits the website checks before saving (`note-actions.ts`).
public enum TasksNoteLimits {
  public static let title = 200
  public static let body = 20_000
  public static let line = 1000
  /// `POSITION_STEP`.
  public static let step: Double = 1024

  /// The text cut to `limit` UTF-16 units, as the website's `maxLength`
  /// counts, without splitting a letter or an emoji.
  public static func clip(_ text: String, to limit: Int) -> String {
    guard text.utf16.count > limit else { return text }
    var used = 0
    var kept = ""
    for character in text {
      used += character.utf16.count
      if used > limit { break }
      kept.append(character)
    }
    return kept
  }
}

extension TasksRepository {
  static let noteColumns =
    "*, items:personal_note_items(*), owner:profiles!personal_notes_user_id_fkey(*), shares:personal_note_shares(user:profiles!personal_note_shares_user_id_fkey(*))"
  static let noteColumnsWithoutShares =
    "*, items:personal_note_items(*), owner:profiles!personal_notes_user_id_fkey(*)"

  /// `getMyNotes`: own and shared notes, pinned first, then the latest
  /// changed; without the sharing table, the notes alone.
  public func notes() async throws -> [TasksNote] {
    let order: [Query] = [.order("pinned", ascending: false), .order("updated_at", ascending: false)]
    do {
      return try await db.select("personal_notes", schema: .tasks, [.select(Self.noteColumns)] + order)
    } catch MahamError.server(_, let code, _) where code == "PGRST200" || code == "PGRST205" || code == "42P01" {
      return try await db.select("personal_notes", schema: .tasks, [.select(Self.noteColumnsWithoutShares)] + order)
    }
  }

  /// One note, as `notes()` reads it (nil once it is gone or no longer shared).
  public func note(id: String) async throws -> TasksNote? {
    do {
      let rows: [TasksNote] = try await db.select(
        "personal_notes", schema: .tasks, [.select(Self.noteColumns), .eq("id", id), .limit(1)])
      return rows.first
    } catch MahamError.server(_, let code, _) where code == "PGRST200" || code == "PGRST205" || code == "42P01" {
      let rows: [TasksNote] = try await db.select(
        "personal_notes", schema: .tasks, [.select(Self.noteColumnsWithoutShares), .eq("id", id), .limit(1)])
      return rows.first
    }
  }

  /// `createNote`: a new note, empty unless a title is given.
  public func createNote(userId: String, title: String = "") async throws -> TasksNote {
    let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard title.utf16.count <= TasksNoteLimits.title else { throw TasksActionError("action.titleTooLong") }
    struct New: Encodable {
      let user_id: String
      let title: String
    }
    let rows: [TasksNote] = try await db.insert("personal_notes", schema: .tasks, New(user_id: userId, title: title))
    guard let note = rows.first else { throw MahamError.decoding("The note came back empty.") }
    return note
  }

  /// `saveNote`: the title and body; the time it was saved.
  @discardableResult
  public func saveNote(id: String, title: String, body: String) async throws -> Date? {
    let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard title.utf16.count <= TasksNoteLimits.title else { throw TasksActionError("action.titleUnder200") }
    guard body.utf16.count <= TasksNoteLimits.body else { throw TasksActionError("action.noteTooLong") }
    struct Patch: Encodable {
      let title: String
      let body: String
    }
    struct Saved: Decodable {
      let updated_at: Date?
    }
    let rows: [Saved] = try await db.update(
      "personal_notes", schema: .tasks, Patch(title: title, body: body), where: [.eq("id", id)],
      returning: "updated_at")
    guard let saved = rows.first else { throw Self.noteGone }
    return saved.updated_at
  }

  public func setNotePinned(id: String, pinned: Bool) async throws {
    struct Patch: Encodable { let pinned: Bool }
    let rows: [IdOnly] = try await db.update(
      "personal_notes", schema: .tasks, Patch(pinned: pinned), where: [.eq("id", id)], returning: "id")
    if rows.isEmpty { throw Self.noteGone }
  }

  /// `deleteNote`: only its owner can (the rules return nothing to anyone else).
  public func deleteNote(id: String) async throws {
    let gone = try await db.deleteCounting("personal_notes", schema: .tasks, where: [.eq("id", id)])
    if gone == 0 { throw Self.noteGone }
  }

  /// `addNoteItem`: a line at the end of the note.
  public func addNoteItem(noteId: String, userId: String, content: String = "") async throws -> TasksNoteItem {
    guard content.utf16.count <= TasksNoteLimits.line else { throw TasksActionError("action.lineTooLong") }
    struct Last: Decodable { let position: Double }
    let last: [Last] = try await db.select(
      "personal_note_items", schema: .tasks,
      [.select("position"), .eq("note_id", noteId), .order("position", ascending: false), .limit(1)])
    struct New: Encodable {
      let note_id: String
      let user_id: String
      let content: String
      let position: Double
    }
    let rows: [TasksNoteItem] = try await db.insert(
      "personal_note_items", schema: .tasks,
      New(note_id: noteId, user_id: userId, content: content, position: (last.first?.position ?? 0) + TasksNoteLimits.step))
    guard let item = rows.first else { throw MahamError.decoding("The line came back empty.") }
    return item
  }

  /// `updateNoteItem`: its words, or ticked.
  public func updateNoteItem(id: String, content: String? = nil, done: Bool? = nil) async throws {
    if let content, content.utf16.count > TasksNoteLimits.line {
      throw TasksActionError("action.lineTooLong")
    }
    struct Patch: Encodable {
      let content: String?
      let done: Bool?
    }
    guard content != nil || done != nil else { return }
    let rows: [IdOnly] = try await db.update(
      "personal_note_items", schema: .tasks, Patch(content: content, done: done), where: [.eq("id", id)],
      returning: "id")
    if rows.isEmpty { throw TasksActionError("action.lineGone") }
  }

  public func deleteNoteItem(id: String) async throws {
    try await db.delete("personal_note_items", schema: .tasks, where: [.eq("id", id)])
  }

  /// `clearDoneItems`: the ticked lines go.
  public func clearDoneItems(noteId: String) async throws {
    try await db.delete("personal_note_items", schema: .tasks, where: [.eq("note_id", noteId), .eq("done", "true")])
  }

  /// `shareNote`: the owner adds someone (already on it is fine).
  public func shareNote(noteId: String, with userId: String, by me: String) async throws {
    guard userId != me else { throw TasksActionError("action.listAlreadyYours") }
    struct New: Encodable {
      let note_id: String
      let user_id: String
      let added_by: String
    }
    do {
      try await db.insert("personal_note_shares", schema: .tasks, New(note_id: noteId, user_id: userId, added_by: me))
    } catch MahamError.server(_, let code, _) where code == "23505" {
      // Already shared with them.
    } catch MahamError.permission {
      // 42501: the rules let only the owner add someone.
      throw TasksActionError("action.onlyOwnerShares")
    } catch MahamError.server(_, let code, _) where code == "42P01" || code == "PGRST205" {
      // The sharing table isn't on this database yet.
      throw TasksActionError("action.sharingNotSetUp")
    }
  }

  /// `unshareNote`: the owner removes someone, or a guest leaves.
  public func unshareNote(noteId: String, userId: String) async throws {
    let gone = try await db.deleteCounting(
      "personal_note_shares", schema: .tasks, where: [.eq("note_id", noteId), .eq("user_id", userId)])
    // Nothing removed: refused, or they were already off the list. Look
    // before blaming the person, as the website does.
    if gone == 0 {
      let still = try await db.count(
        "personal_note_shares", schema: .tasks, [.eq("note_id", noteId), .eq("user_id", userId)])
      if still > 0 { throw TasksActionError("action.onlyOwnerRemoves") }
    }
  }

  static var noteGone: TasksActionError { TasksActionError("action.noteGone") }
}

private struct IdOnly: Decodable { let id: String }
