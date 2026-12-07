import Foundation

/// @mentions in comments (maham-tasks/src/lib/mentions.tsx).
public enum TasksMentions {
  /// `mentionName`: the full name, or the email's first part.
  public static func name(_ profile: TasksProfile) -> String {
    let full = profile.fullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return full.isEmpty ? String(profile.email.split(separator: "@").first ?? "") : full
  }

  public struct Segment: Sendable, Equatable {
    public var text: String
    public var mentioned: TasksProfile?
  }

  /// `parseMentions`: "@" and a teammate's name (the longest that fits) is a mention.
  public static func parse(_ content: String, team: [TasksProfile]) -> [Segment] {
    let names = team.map { (profile: $0, name: name($0)) }.filter { !$0.name.isEmpty }
      .sorted { $0.name.count > $1.name.count }
    var segments: [Segment] = []
    var cursor = content.startIndex
    while cursor < content.endIndex {
      guard let at = content[cursor...].firstIndex(of: "@") else { break }
      let after = content.index(after: at)
      guard let match = names.first(where: { content[after...].hasPrefix($0.name) }) else {
        cursor = after
        continue
      }
      // The text before this mention, from where the last segment ended.
      let start = segments.isEmpty ? content.startIndex : segmentEnd(content, segments)
      if at > start { segments.append(Segment(text: String(content[start..<at]))) }
      segments.append(Segment(text: "@\(match.name)", mentioned: match.profile))
      cursor = content.index(after, offsetBy: match.name.count)
    }
    let start = segments.isEmpty ? content.startIndex : segmentEnd(content, segments)
    if start < content.endIndex { segments.append(Segment(text: String(content[start...]))) }
    return segments
  }

  private static func segmentEnd(_ content: String, _ segments: [Segment]) -> String.Index {
    content.index(content.startIndex, offsetBy: segments.reduce(0) { $0 + $1.text.count })
  }

  /// The teammates whose names hold what follows the last "@" being typed,
  /// anywhere in them, six at most (`mention-textarea.tsx`: `includes`,
  /// `slice(0, 6)`; nothing once it spans lines or passes 40 characters).
  public static func suggestions(for draft: String, team: [TasksProfile], limit: Int = 6) -> [TasksProfile] {
    guard let at = draft.lastIndex(of: "@") else { return [] }
    let fragment = draft[draft.index(after: at)...]
    if fragment.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }) || fragment.utf16.count > 40 { return [] }
    let typed = fragment.lowercased()
    return Array(team.filter { name($0).lowercased().contains(typed) }.prefix(limit))
  }

  /// The draft with the "@…" being typed replaced by the chosen teammate's name.
  public static func complete(_ draft: String, with profile: TasksProfile) -> String {
    guard let at = draft.lastIndex(of: "@") else { return draft }
    return String(draft[..<at]) + "@" + name(profile) + " "
  }
}

/// Reactions on comments (maham-tasks/src/lib/reactions.ts).
public enum TasksReactions {
  /// `REACTIONS`.
  public static let emoji = ["👍", "✅", "🙏", "👀", "🎉"]

  public struct Row: Codable, Sendable, Equatable {
    public var emoji: String
    public var userId: String
    enum CodingKeys: String, CodingKey {
      case emoji
      case userId = "user_id"
    }
    public init(emoji: String, userId: String) {
      self.emoji = emoji
      self.userId = userId
    }
  }

  public struct Summary: Sendable, Equatable {
    public var emoji: String
    public var count: Int
    public var mine: Bool
  }

  /// `summariseReactions`: each emoji used, in the set's order.
  public static func summary(_ rows: [Row], me: String) -> [Summary] {
    emoji.compactMap { emoji in
      let users = rows.filter { $0.emoji == emoji }.map(\.userId)
      return users.isEmpty ? nil : Summary(emoji: emoji, count: users.count, mine: users.contains(me))
    }
  }

  /// `toggledReactions`.
  public static func toggled(_ rows: [Row], emoji: String, me: String) -> [Row] {
    rows.contains { $0.emoji == emoji && $0.userId == me }
      ? rows.filter { !($0.emoji == emoji && $0.userId == me) } : rows + [Row(emoji: emoji, userId: me)]
  }
}

extension TasksRepository {
  /// Every reaction on the task's comments, by comment.
  public func reactions(commentIds: [String]) async throws -> [String: [TasksReactions.Row]] {
    guard !commentIds.isEmpty else { return [:] }
    struct Row: Decodable {
      let comment_id: String
      let emoji: String
      let user_id: String
    }
    let rows: [Row] = try await db.select(
      "comment_reactions", schema: .tasks, [.select("comment_id,emoji,user_id"), .in("comment_id", commentIds)])
    return Dictionary(grouping: rows, by: \.comment_id).mapValues { $0.map { TasksReactions.Row(emoji: $0.emoji, userId: $0.user_id) } }
  }

  /// `toggleReaction`: yours goes if it is there, else it is added.
  public func toggleReaction(commentId: String, emoji: String, me: String) async throws {
    guard TasksReactions.emoji.contains(emoji) else { throw TasksActionError("reaction.unknown") }
    let gone = try await db.deleteCounting(
      "comment_reactions", schema: .tasks, where: [.eq("comment_id", commentId), .eq("user_id", me), .eq("emoji", emoji)])
    if gone > 0 { return }
    do {
      try await db.insert(
        "comment_reactions", schema: .tasks, ["comment_id": commentId, "user_id": me, "emoji": emoji])
    } catch MahamError.server(_, let code, _) where code == "23505" {
    }
  }
}
