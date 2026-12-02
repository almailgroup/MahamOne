import Foundation

/// A line of the team chat or of a private conversation, with its author.
public struct TasksChatMessage: Decodable, Sendable, Equatable, Identifiable {
  public let id: String
  public var authorId: String
  public var body: String
  public var createdAt: Date
  public var conversationId: String?
  public var author: TasksProfile?

  enum CodingKeys: String, CodingKey {
    case id, body, author
    case authorId = "author_id"
    case createdAt = "created_at"
    case conversationId = "conversation_id"
  }

  public init(id: String, authorId: String, body: String, createdAt: Date, author: TasksProfile? = nil) {
    self.id = id
    self.authorId = authorId
    self.body = body
    self.createdAt = createdAt
    self.author = author
  }
}

/// A private conversation as `my_conversations()` lists it.
public struct TasksConversation: Decodable, Sendable, Equatable, Identifiable {
  public let id: String
  public var lastMessageAt: Date?
  public var otherId: String?
  public var otherName: String?
  public var otherEmail: String?
  public var otherTitle: String?
  public var lastMessage: String?
  public var lastAuthorId: String?
  public var unread: Int

  enum CodingKeys: String, CodingKey {
    case id, unread
    case lastMessageAt = "last_message_at"
    case otherId = "other_id"
    case otherName = "other_name"
    case otherEmail = "other_email"
    case otherTitle = "other_title"
    case lastMessage = "last_message"
    case lastAuthorId = "last_author_id"
  }

  public var otherDisplayName: String { otherName?.isEmpty == false ? otherName! : (otherEmail ?? "") }
}

/// Runs and days in a transcript (maham-tasks/src/lib/chat/grouping.ts).
public enum TasksChatGrouping {
  /// `RUN_GAP_MS`: five minutes.
  public static let runGap: TimeInterval = 5 * 60

  /// `startsNewDay`.
  public static func startsNewDay(_ previous: TasksChatMessage?, _ message: TasksChatMessage, calendar: Calendar = TasksWorkWeek.gregorian)
    -> Bool
  {
    guard let previous else { return true }
    return !calendar.isDate(previous.createdAt, inSameDayAs: message.createdAt)
  }

  /// `continues`: the same author within five minutes.
  public static func continues(_ previous: TasksChatMessage?, _ message: TasksChatMessage) -> Bool {
    guard let previous, previous.authorId == message.authorId else { return false }
    let gap = message.createdAt.timeIntervalSince(previous.createdAt)
    return gap >= 0 && gap < runGap
  }

  /// `MAX_LENGTH`.
  public static let maxLength = 4000
}

extension TasksRepository {
  /// `getTeamMessages`: the last 100, oldest first.
  public func teamMessages(limit: Int = 100) async throws -> [TasksChatMessage] {
    let rows: [TasksChatMessage] = try await db.select(
      "team_messages", schema: .tasks,
      [.select("*,author:profiles(*)"), .order("created_at", ascending: false), .limit(limit)])
    return rows.reversed()
  }

  /// `sendTeamMessage`.
  public func sendTeamMessage(_ body: String, by userId: String) async throws -> TasksChatMessage {
    let text = try Self.checked(body)
    struct New: Encodable {
      let author_id: String
      let body: String
    }
    let rows: [TasksChatMessage] = try await db.insert(
      "team_messages", schema: .tasks, New(author_id: userId, body: text), returning: "*,author:profiles(*)")
    guard let row = rows.first else { throw MahamError.decoding("The message came back empty.") }
    return row
  }

  /// `deleteTeamMessage`: yours, or any for an admin.
  public func deleteTeamMessage(id: String) async throws {
    let gone = try await db.deleteCounting("team_messages", schema: .tasks, where: [.eq("id", id)])
    if gone == 0 { throw TasksActionError("chat.notYours") }
  }

  /// `getConversations` (`my_conversations()`): the latest first.
  public func conversations() async throws -> [TasksConversation] {
    try await db.rpc("my_conversations", schema: .tasks, NoParams())
  }

  /// `unread_direct_count()`.
  public func unreadDirectCount() async throws -> Int {
    let count: Int? = try await db.rpc("unread_direct_count", schema: .tasks, NoParams())
    return count ?? 0
  }

  /// `startConversation` (`start_direct_conversation`): the conversation's id.
  public func startConversation(with otherId: String, me: String) async throws -> String {
    guard otherId != me else { throw TasksActionError("dm.notYourself") }
    struct Params: Encodable { let other: String }
    let id: String? = try await db.rpc("start_direct_conversation", schema: .tasks, Params(other: otherId))
    guard let id, !id.isEmpty else { throw TasksActionError("dm.couldNotOpen") }
    return id
  }

  /// `getDirectMessages`: the last 100, oldest first; nil when the conversation isn't yours.
  public func directMessages(conversationId: String, limit: Int = 100) async throws -> [TasksChatMessage]? {
    struct Row: Decodable { let id: String }
    let found: [Row] = try await db.select(
      "conversations", schema: .tasks, [.select("id"), .eq("id", conversationId), .limit(1)])
    guard !found.isEmpty else { return nil }
    let rows: [TasksChatMessage] = try await db.select(
      "direct_messages", schema: .tasks,
      [
        .select("*,author:profiles(*)"), .eq("conversation_id", conversationId),
        .order("created_at", ascending: false), .limit(limit),
      ])
    return rows.reversed()
  }

  /// `sendDirectMessage`.
  public func sendDirectMessage(_ body: String, to conversationId: String, by userId: String) async throws
    -> TasksChatMessage
  {
    let text = try Self.checked(body)
    struct New: Encodable {
      let conversation_id: String
      let author_id: String
      let body: String
    }
    let rows: [TasksChatMessage] = try await db.insert(
      "direct_messages", schema: .tasks, New(conversation_id: conversationId, author_id: userId, body: text),
      returning: "*,author:profiles(*)")
    guard let row = rows.first else { throw MahamError.decoding("The message came back empty.") }
    return row
  }

  /// `deleteDirectMessage`: your own.
  public func deleteDirectMessage(id: String) async throws {
    let gone = try await db.deleteCounting("direct_messages", schema: .tasks, where: [.eq("id", id)])
    if gone == 0 { throw TasksActionError("dm.notYours") }
  }

  /// `markConversationRead`.
  public func markConversationRead(_ conversationId: String, userId: String, now: Date = Date()) async throws {
    struct Patch: Encodable { let last_read_at: String }
    try await db.update(
      "conversation_participants", schema: .tasks, Patch(last_read_at: TasksDays.stamp(now)),
      where: [.eq("conversation_id", conversationId), .eq("user_id", userId)], returning: "conversation_id"
    ) as [[String: String]]
  }

  static func checked(_ body: String) throws -> String {
    let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { throw TasksActionError("chat.emptyMessage") }
    if text.utf16.count > TasksChatGrouping.maxLength { throw TasksActionError("chat.tooLong") }
    return text
  }
}
