import Foundation

/// A search hit that is not a task (search-actions.ts `SearchHit`).
public struct TasksSearchHit: Sendable, Equatable, Identifiable {
  public enum Kind: String, Sendable { case comment, file, chat, message, note }

  public var kind: Kind
  public var rowId: String
  /// The words around the match, or the file's or note's name.
  public var label: String
  /// The task's title, the author, or the note's words.
  public var hint: String
  public var taskId: String?
  public var conversationId: String?
  public var noteId: String?

  public var id: String { "\(kind.rawValue):\(rowId)" }
}

public struct TasksSearchResults: Sendable, Equatable {
  public var tasks: [TaskItem] = []
  public var more: [TasksSearchHit] = []
  /// A found task's project name, by task id (`projectName`), read with it:
  /// an archived project's too. None for a general task.
  public var projectNames: [String: String] = [:]
  public init(tasks: [TaskItem] = [], more: [TasksSearchHit] = [], projectNames: [String: String] = [:]) {
    self.tasks = tasks
    self.more = more
    self.projectNames = projectNames
  }
}

/// The text side of search (maham-tasks/src/lib/search.ts).
public enum TasksSearchText {
  /// `MIN_SEARCH_LENGTH`.
  public static let minLength = 2

  /// `term.trim().length >= MIN_SEARCH_LENGTH`, counted as the website counts (UTF-16).
  public static func isSearchable(_ term: String) -> Bool {
    JSText.trim(term).utf16.count >= minLength
  }

  /// `likePattern` for PostgREST's URL grammar: `*` around the words, and
  /// `%`, `_` and `\` matched as themselves.
  public static func pattern(_ term: String) -> String {
    var escaped = ""
    for char in term.trimmingCharacters(in: .whitespacesAndNewlines) where char != "*" {
      if char == "\\" || char == "%" || char == "_" { escaped.append("\\") }
      escaped.append(char)
    }
    return "*\(escaped)*"
  }

  /// `likeFilterValue`: the pattern quoted for an `or` filter, which commas would otherwise split.
  public static func quoted(_ term: String) -> String {
    let inner = pattern(term).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    return "\"\(inner)\""
  }

  /// `around`: about `width` characters of the text around the match, with
  /// "…" where it was cut.
  public static func around(_ text: String, _ needle: String, width: Int = 70) -> String {
    let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let lower = flat.lowercased()
    guard let range = lower.range(of: needle.lowercased()), flat.count > width else {
      return String(flat.prefix(width))
    }
    let at = lower.distance(from: lower.startIndex, to: range.lowerBound)
    let start = max(0, at - (width - needle.count) / 2)
    let end = min(flat.count, start + width)
    let from = flat.index(flat.startIndex, offsetBy: start)
    let to = flat.index(flat.startIndex, offsetBy: end)
    return (start > 0 ? "…" : "") + flat[from..<to] + (end < flat.count ? "…" : "")
  }
}

extension TasksRepository {
  /// `searchEverything`: tasks (title or description, 8, with their
  /// project's name), and five each of comments, files, team chat, private
  /// messages and notes. A part the reader may not see (or that is not set
  /// up) is left out, not an error.
  public func searchEverything(_ term: String) async -> TasksSearchResults {
    let needle = term.trimmingCharacters(in: .whitespacesAndNewlines)
    guard TasksSearchText.isSearchable(needle) else { return TasksSearchResults() }
    let pattern = TasksSearchText.pattern(needle)
    let quoted = TasksSearchText.quoted(needle)

    struct Titled: Decodable { let title: String? }
    struct Named: Decodable {
      let full_name: String?
      let email: String?
      var name: String { full_name ?? email ?? "" }
    }
    struct CommentRow: Decodable {
      let id: String
      let content: String
      let task_id: String
      let task: Titled?
    }
    struct FileRow: Decodable {
      let id: String
      let name: String
      let task_id: String
      let task: Titled?
    }
    struct ChatRow: Decodable {
      let id: String
      let body: String
      let author: Named?
    }
    struct MessageRow: Decodable {
      let id: String
      let body: String
      let conversation_id: String
      let author: Named?
    }
    struct NoteRow: Decodable {
      let id: String
      let title: String
      let body: String
    }
    /// A task and its project's name (`project:projects!tasks_project_id_fkey(name)`).
    struct TaskRow: Decodable {
      let task: TaskItem
      let projectName: String?
      private enum Keys: String, CodingKey { case project }
      private struct Project: Decodable { let name: String? }
      init(from decoder: Decoder) throws {
        task = try TaskItem(from: decoder)
        projectName = try decoder.container(keyedBy: Keys.self).decodeIfPresent(Project.self, forKey: .project)?.name
      }
    }

    let recent: [Query] = [.order("created_at", ascending: false), .limit(5)]
    async let tasks: [TaskRow] = (try? db.select(
      "tasks", schema: .tasks,
      [
        .select(Self.taskColumns + ",project:projects!tasks_project_id_fkey(name)"), .isNull("deleted_at"),
        .or("title.ilike.\(quoted),description.ilike.\(quoted)"), .order("updated_at", ascending: false), .limit(8),
      ])) ?? []
    async let comments: [CommentRow] = (try? db.select(
      "comments", schema: .tasks,
      [.select("id,content,task_id,task:tasks(title)"), .ilike("content", pattern)] + recent)) ?? []
    async let files: [FileRow] = (try? db.select(
      "task_attachments", schema: .tasks,
      [.select("id,name,task_id,task:tasks(title)"), .ilike("name", pattern)] + recent)) ?? []
    async let chat: [ChatRow] = (try? db.select(
      "team_messages", schema: .tasks,
      [.select("id,body,author:profiles(full_name,email)"), .ilike("body", pattern)] + recent)) ?? []
    async let messages: [MessageRow] = (try? db.select(
      "direct_messages", schema: .tasks,
      [.select("id,body,conversation_id,author:profiles(full_name,email)"), .ilike("body", pattern)] + recent)) ?? []
    async let notes: [NoteRow] = (try? db.select(
      "personal_notes", schema: .tasks,
      [
        .select("id,title,body"), .or("title.ilike.\(quoted),body.ilike.\(quoted)"),
        .order("updated_at", ascending: false), .limit(5),
      ])) ?? []

    let around = { (text: String) in TasksSearchText.around(text, needle) }
    var more: [TasksSearchHit] = []
    more += await comments.map {
      TasksSearchHit(kind: .comment, rowId: $0.id, label: around($0.content), hint: $0.task?.title ?? "", taskId: $0.task_id)
    }
    more += await files.map {
      TasksSearchHit(kind: .file, rowId: $0.id, label: $0.name, hint: $0.task?.title ?? "", taskId: $0.task_id)
    }
    more += await chat.map {
      TasksSearchHit(kind: .chat, rowId: $0.id, label: around($0.body), hint: $0.author?.name ?? "")
    }
    more += await messages.map {
      TasksSearchHit(
        kind: .message, rowId: $0.id, label: around($0.body), hint: $0.author?.name ?? "",
        conversationId: $0.conversation_id)
    }
    more += await notes.map { row in
      let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
      return TasksSearchHit(
        kind: .note, rowId: row.id, label: title.isEmpty ? around(row.body) : title,
        hint: title.isEmpty ? "" : around(row.body), noteId: row.id)
    }
    let found = await tasks
    var projectNames: [String: String] = [:]
    for row in found {
      if let name = row.projectName { projectNames[row.task.id] = name }
    }
    return TasksSearchResults(tasks: found.map(\.task), more: more, projectNames: projectNames)
  }
}
