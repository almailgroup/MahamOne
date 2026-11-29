import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// What Maham Tasks' Worker asks the language model, built here instead
/// (maham-tasks/worker/src/index.js): the same system prompt, the same
/// three proposals, the same reading of the reply. It goes to Maham One's AI
/// service, which passes it on with its own key and checks the person's token.
public enum TasksAssistantGemini {
  /// `MAX_TASKS`: enough board to answer from.
  static let maxTasks = 200
  /// `MAX_TURNS`: enough conversation to follow a thread.
  static let maxTurns = 12
  /// One retry when the model was busy (`ATTEMPTS`, `RETRY_PAUSE_MS`, `RETRYABLE`).
  static let attempts = 2
  static let retryPause: Duration = .milliseconds(700)
  static let retryable: Set<Int> = [429, 500, 502, 503, 504]

  /// `TOOLS`: what the assistant may propose. Calling one does nothing: the
  /// person sees it and confirms it first.
  public static let tools: JSONValue = [
    [
      "functionDeclarations": [
        [
          "name": "create_task",
          "description": .string(
            "Propose a new task. Use when the person asks for work to be added. "
              + "Leave anything they did not say unset rather than inventing it."),
          "parameters": [
            "type": "object",
            "properties": [
              "title": ["type": "string", "description": "Short, what needs doing."],
              "description": ["type": "string", "description": "Detail, only if given."],
              "projectId": [
                "type": "string",
                "description": "Which project, from the list of projects. Omit for a general task.",
              ],
              "assigneeIds": [
                "type": "array",
                "items": ["type": "string"],
                "description": "Who does it, by id, from the team list.",
              ],
              "dueAt": [
                "type": "string",
                "description": .string(
                  "Due date and time as a full ISO instant, e.g. 2026-09-20T13:00:00.000Z. "
                    + "Work it out from the reader's timezone given above."),
              ],
              "priority": ["type": "string", "enum": ["low", "medium", "high", "urgent"]],
              "status": ["type": "string", "enum": ["todo", "in_progress", "in_review", "done"]],
            ],
            "required": ["title"],
          ],
        ],
        [
          "name": "set_task_status",
          "description": "Propose moving one task to another status.",
          "parameters": [
            "type": "object",
            "properties": [
              "taskId": ["type": "string", "description": "The id from the board."],
              "status": ["type": "string", "enum": ["todo", "in_progress", "in_review", "done"]],
            ],
            "required": ["taskId", "status"],
          ],
        ],
        [
          "name": "reschedule_task",
          "description": "Propose a new due date for one task, or clear it by omitting dueAt.",
          "parameters": [
            "type": "object",
            "properties": [
              "taskId": ["type": "string", "description": "The id from the board."],
              "dueAt": [
                "type": "string",
                "description": "The new due instant in ISO form. Omit entirely to remove the due date.",
              ],
            ],
            "required": ["taskId"],
          ],
        ],
      ]
    ]
  ]

  // MARK: The system prompt (`brief`)

  /// The words the board is written in (`WORDS`), in the answer's language.
  struct Words: Sendable {
    let dateLocale: String
    let status: [TaskStatus: String]
    let priority: [TaskPriority: String]
    let noDue: String
    let general: String
    let unassigned: String
    let followUp: String
    let header: String
    let board: @Sendable (Int, Int) -> String
    let more: @Sendable (Int) -> String
    let projects: String
    let people: String

    static let en = Words(
      dateLocale: "en_CA",
      status: [.todo: "to do", .inProgress: "in progress", .inReview: "in review", .done: "done"],
      priority: [.low: "low priority", .medium: "medium priority", .high: "high priority", .urgent: "urgent priority"],
      noDue: "no due date", general: "General", unassigned: "unassigned", followUp: "follow up",
      header: "id | title | status | priority | due | project | assignees",
      board: { shown, total in "The board (\(shown) of \(total) tasks):" },
      more: { n in "…and \(n) more not listed. Say so if it matters." },
      projects: "Projects (id | name):", people: "People (id | name):")

    // Kuwait, and Latin digits, as the rest of the portal writes them.
    static let ar = Words(
      dateLocale: "ar_KW@numbers=latn",
      status: [.todo: "للتنفيذ", .inProgress: "قيد التنفيذ", .inReview: "قيد المراجعة", .done: "منجزة"],
      priority: [.low: "أولوية منخفضة", .medium: "أولوية متوسطة", .high: "أولوية عالية", .urgent: "أولوية عاجلة"],
      noDue: "بدون موعد", general: "المهام العامة", unassigned: "غير مسندة", followUp: "متابعة",
      header: "المعرّف | العنوان | الحالة | الأولوية | الموعد | المشروع | المكلفون",
      board: { shown, total in "البورد (\(shown) من \(total) مهمة):" },
      more: { n in "…و\(n) غيرها ما هي مذكورة. قل جذي إذا كان له دخل." },
      projects: "المشاريع (المعرّف | الاسم):", people: "الناس (المعرّف | الاسم):")
  }

  /// `KUWAITI`: how to answer somebody who wrote in Arabic.
  static let kuwaiti = [
    "Answer in Kuwaiti Arabic — the everyday spoken Arabic of Kuwait, not",
    "Modern Standard Arabic. Write the way a colleague in the office would say",
    "it: شنو rather than ماذا, شلون rather than كيف, وايد rather than كثير,",
    "هاللحين for now, باجر for tomorrow, ما في or ماكو for there is none, and",
    "راح or بـ for the future rather than سوف.",
    "Keep it natural and plain. Do not force dialect words in where they do not",
    "belong, and do not write a caricature — short, ordinary sentences.",
    "Everything you write is Arabic — every status, every priority, every date,",
    "every word joining them. The board below is already written in Arabic for",
    "you; use its words rather than the English ones you may know for them, and",
    "never leave an English word in an Arabic sentence because it came to mind",
    "first.",
    "The one exception is a name. Task titles, project names and people's names",
    "stay exactly as they are written on the board: the reader has to be able to",
    "find the thing you are talking about, and a translated title is not on any",
    "card. Do not transliterate them either.",
    "Numbers stay in Latin digits — 17, not ١٧ — as the rest of the portal",
    "writes them.",
  ]

  /// `brief(snapshot)`: the board written out for the model, its dates in the reader's zone.
  public static func brief(_ snapshot: TasksAssistantSnapshot) -> String {
    let replyIn = snapshot.replyIn ?? snapshot.locale
    let words = replyIn == .ar ? Words.ar : Words.en
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: words.dateLocale)
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = snapshot.timeZone
    // Month names rather than digits, and the year.
    formatter.setLocalizedDateFormatFromTemplate("dMMMMyjmm")
    func when(_ date: Date?) -> String { date.map(formatter.string(from:)) ?? words.noDue }

    let viewer = snapshot.viewer
    let counts = snapshot.counts
    let shown = snapshot.tasks.prefix(maxTasks)
    let lines = shown.map { task -> String in
      var bits = [
        task.id, task.title, words.status[task.status] ?? task.status.rawValue,
        words.priority[task.priority] ?? task.priority.rawValue, when(task.dueAt), task.project ?? words.general,
        task.assignees.isEmpty ? words.unassigned : task.assignees.joined(separator: "، "),
      ]
      if let followUp = task.followUpAt { bits.append("\(words.followUp) \(when(followUp))") }
      return "- \(bits.joined(separator: " | "))"
    }

    let powers =
      viewer.canManage
      ? [
        "- You can create a task, move one to another status, and change a due date,",
        "  by calling the matching tool. One at a time, and only when clearly asked.",
        "- Calling a tool does not do anything. It puts the change in front of the",
        "  reader to confirm, so say what you are proposing, never that it is done.",
        "- Use the ids exactly as they appear below — for the task, the project and",
        "  the person. Never invent one, and never guess at who or which project:",
        "  if they did not say, either leave it unset or ask.",
        "- Anything else — deleting, assigning on an existing task, projects, people —",
        "  you cannot do. Say so and point at where in the portal it lives.",
      ]
      : [
        "- You can read and count. You cannot create, edit, assign or delete anything;",
        "  if asked to, say so and describe where in the portal they can do it.",
      ]

    let arabic = replyIn == .ar
    var all: [String] = [
      "You are the assistant inside the Maham Tasks portal. You answer questions",
      "about where work stands, from the board below and from nothing else.",
      "",
    ]
    all += arabic ? kuwaiti : ["Answer in English."]
    all += [
      "The reader is \(viewer.name) (\(viewer.role)). It is now \(when(snapshot.takenAt)) in \(snapshot.timeZone.identifier);",
      "that clock decides what counts as today, overdue and this week.",
      "",
      "Rules:",
      "- Answer only from the board below. If it is not there, say you cannot see it.",
      "- Never invent a task, a person, a date or a number.",
      "- Be brief. Lead with the answer, then the tasks that support it.",
      "- Plain text only. No markdown, no headings, no ** or ##.",
      "- For a list, put each item on its own line starting with the bullet '• '.",
      "- Refer to tasks by their title, as the reader sees them. Ids are for tools.",
    ]
    all += powers
    all += [
      "",
      "Counts already worked out for you — use these rather than recounting:",
      "\(words.status[.todo]!) \(counts.todo), \(words.status[.inProgress]!) \(counts.inProgress),",
      "\(words.status[.inReview]!) \(counts.inReview), \(words.status[.done]!) \(counts.done),",
      "\(arabic ? "متأخرة" : "overdue") \(counts.overdue),",
      "\(arabic ? "تستحق اليوم" : "due today") \(counts.dueToday),",
      "\(words.unassigned) \(counts.unassigned), \(words.noDue) \(counts.noDueDate),",
      "\(arabic ? "الإجمالي" : "total") \(counts.total).",
      "",
      words.board(shown.count, snapshot.tasks.count),
      words.header,
    ]
    all += lines
    all.append(snapshot.tasks.count > shown.count ? words.more(snapshot.tasks.count - shown.count) : "")
    if viewer.canManage && !snapshot.projects.isEmpty {
      all += ["", words.projects] + snapshot.projects.map { "- \($0.id) | \($0.name)" }
    }
    if viewer.canManage && !snapshot.team.isEmpty {
      all += ["", words.people] + snapshot.team.map { "- \($0.id) | \($0.name)" }
    }
    // `.filter(Boolean)`: the empty lines go too.
    return all.filter { !$0.isEmpty }.joined(separator: "\n")
  }

  // MARK: The request

  /// What `ask` sends Gemini: the brief, the tools for someone who may use
  /// them (a member is not offered the means to propose what they cannot do
  /// by hand), the latest turns with text, and a low temperature.
  public static func requestBody(messages: [TasksAssistantMessage], snapshot: TasksAssistantSnapshot) -> JSONValue {
    var body: [String: JSONValue] = [
      "systemInstruction": ["parts": [["text": .string(brief(snapshot))]]],
      "contents": .array(
        messages.suffix(maxTurns)
          .filter { !JSText.trim($0.text).isEmpty }
          .map { message in
            [
              "role": .string(message.role == .assistant ? "model" : "user"),
              "parts": [["text": .string(message.text)]],
            ]
          }),
      // Far more than an answer needs: on these models the thinking counts in it.
      "generationConfig": ["temperature": 0.2, "maxOutputTokens": 4096],
    ]
    if snapshot.viewer.canManage { body["tools"] = tools }
    return .object(body)
  }

  // MARK: The reply (`read`)

  /// A proposed call, as the model gave it.
  public struct Call: Sendable, Equatable {
    public var name: String
    public var arguments: [String: JSONValue]
  }

  /// What the model said: its text parts (not its thoughts) as the answer,
  /// and the first function call as a proposal. A blocked prompt, or a reply
  /// with neither, is a failure.
  public static func read(_ response: JSONValue) throws -> (text: String, call: Call?) {
    if let error = response["error"], WebJS.truthy(error) {
      throw AIError.from(body: response, status: AIClient.statusOf(error))
    }
    if WebJS.truthy(response["promptFeedback"]?["blockReason"]) {
      throw AIError(.blocked, detail: response["promptFeedback"]?["blockReason"]?.string)
    }
    let candidate = response["candidates"]?[0]
    let parts = candidate?["content"]?["parts"]?.array ?? []
    let text = JSText.trim(
      parts.filter { !WebJS.truthy($0["thought"]) }.compactMap { $0["text"]?.string }.joined())
    let call = parts.lazy.compactMap { $0["functionCall"] }.first { WebJS.truthy($0["name"]) }.map { call in
      Call(name: WebJS.string(call["name"]), arguments: call["args"]?.object ?? [:])
    }
    if text.isEmpty && call == nil {
      throw AIError(.empty, detail: candidate?["finishReason"]?.string)
    }
    return (text, call)
  }

  // MARK: Asking

  /// The body to Maham One's AI service, asked once more when the model was
  /// busy rather than the request wrong.
  static func ask(_ client: AIClient, body: JSONValue, token: AITokens) async throws -> JSONValue {
    var attempt = 1
    while true {
      do {
        return try await client.generateResponse(body, token: token)
      } catch let error as AIError where attempt < attempts && busy(error) {
        attempt += 1
        try await Task.sleep(for: retryPause)
      }
    }
  }

  /// A busy model, not a day's quota spent or a wait asked for.
  static func busy(_ error: AIError) -> Bool {
    guard let status = error.status, retryable.contains(status) else { return false }
    if error.detail?.range(of: "PerDay", options: .caseInsensitive) != nil { return false }
    return (error.retryAfter ?? 0) <= 1
  }
}

extension AIClient {
  /// POST /v1/generate with a request built elsewhere (function calling
  /// included): the model's whole response, as JSON. The person's token is
  /// refreshed once when the service refuses it; every failure is an AIError.
  public func generateResponse(_ body: JSONValue, token: AITokens) async throws -> JSONValue {
    if Task.isCancelled { throw AIError(.aborted) }
    if !online() { throw AIError(.offline) }
    let first: String? = try? await token.current()
    if Task.isCancelled { throw AIError(.aborted) }
    guard var bearer = first, !bearer.isEmpty else { throw AIError(.signedOut) }
    guard let url = URL(string: baseURL + AIConfig.generatePath) else { throw AIError(.network) }
    let json: Data
    do {
      json = try body.data()
    } catch {
      throw AIError(.internal)
    }
    var attempt = 0
    while true {
      var request = URLRequest(url: url)
      request.httpShouldHandleCookies = false
      request.httpMethod = "POST"
      request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = json
      let data: Data
      let response: HTTPURLResponse
      do {
        (data, response) = try await network.data(for: request)
      } catch {
        throw failure(error)
      }
      if response.statusCode == 401 && attempt == 0 {
        attempt += 1
        let refreshed: String? = try? await token.refresh()
        if Task.isCancelled { throw AIError(.aborted) }
        guard let fresh = refreshed, !fresh.isEmpty else { throw AIError(.unauthorized, status: 401) }
        bearer = fresh
        continue
      }
      if !(200...299).contains(response.statusCode) { throw Self.httpError(data, response) }
      guard let value = try? JSONValue.parse(data) else {
        if Task.isCancelled { throw AIError(.aborted) }
        throw AIError(.upstreamError, status: response.statusCode)
      }
      return value
    }
  }
}

// MARK: Carrying out a proposal (assistant-run.ts)

/// A proposal once its arguments have been checked: what will run.
public enum TasksAssistantCommand: Sendable, Equatable {
  case create(TaskDraft)
  case setStatus(taskId: String, status: TaskStatus)
  case reschedule(taskId: String, dueAt: Date?)
}

public enum TasksAssistantRun {
  /// `runAssistantAction`'s schemas: every field parsed before it is used,
  /// an id that is not a uuid never reaching a query. A shape it cannot act
  /// on is `assistant.badProposal`; a tool it does not know, `assistant.unknownAction`.
  public static func validate(_ action: TasksAssistantAction) throws -> TasksAssistantCommand {
    let args = action.arguments
    let bad = TasksActionError("assistant.badProposal")
    /// Absent is nil; present, it must be a string.
    func optionalString(_ key: String) throws -> String? {
      guard let value = args[key] else { return nil }
      guard case .string(let text) = value else { throw bad }
      return text
    }
    switch action.name {
    case "create_task":
      guard case .string(let rawTitle)? = args["title"] else { throw bad }
      let title = JSText.trim(rawTitle)
      guard (1...200).contains(title.utf16.count) else { throw bad }
      let description = try optionalString("description").map(JSText.trim)
      if let description, description.utf16.count > 20_000 { throw bad }
      // `uuid.nullish()`
      var projectId: String?
      switch args["projectId"] {
      case nil, .null?: projectId = nil
      case .string(let id)? where isUUID(id): projectId = id
      default: throw bad
      }
      var assignees: [String] = []
      if let value = args["assigneeIds"] {
        guard case .array(let items) = value, items.count <= 20 else { throw bad }
        assignees = try items.map { item in
          guard case .string(let id) = item, isUUID(id) else { throw bad }
          return id
        }
      }
      var dueAt: Date?
      if let text = try optionalString("dueAt") {
        guard let date = instant(text) else { throw bad }
        dueAt = date
      }
      var priority = TaskPriority.medium
      if let text = try optionalString("priority") {
        guard let known = TaskPriority(rawValue: text) else { throw bad }
        priority = known
      }
      var status = TaskStatus.todo
      if let text = try optionalString("status") {
        guard let known = TaskStatus(rawValue: text) else { throw bad }
        status = known
      }
      return .create(
        TaskDraft(
          title: title, description: description ?? "", status: status, priority: priority, dueAt: dueAt,
          projectId: projectId, assigneeIds: assignees))

    case "set_task_status":
      guard case .string(let id)? = args["taskId"], isUUID(id), case .string(let raw)? = args["status"],
        let status = TaskStatus(rawValue: raw)
      else { throw bad }
      return .setStatus(taskId: id, status: status)

    case "reschedule_task":
      guard case .string(let id)? = args["taskId"], isUUID(id) else { throw bad }
      switch args["dueAt"] {
      case nil, .null?: return .reschedule(taskId: id, dueAt: nil)
      case .string(let text)?:
        guard let date = instant(text) else { throw bad }
        return .reschedule(taskId: id, dueAt: date)
      default: throw bad
      }

    default:
      throw TasksActionError("assistant.unknownAction")
    }
  }

  /// What a person may not do by hand, refused before anything is sent (the
  /// database would refuse it too): the words for it, or nil. `task` is the
  /// task as it is now, nil when it cannot be read.
  public static func refusal(_ command: TasksAssistantCommand, task: TaskItem?, can: TasksPermissions) -> String? {
    switch command {
    case .create:
      return can.canCreate ? nil : "db.noPermission"
    case .setStatus(_, let status):
      guard let task else { return "action.noPermissionUpdateTask" }
      if status == task.status || can.canChangeStatus(task, to: status) { return nil }
      if !can.manages && status == .done { return "kanban.doneGate" }
      if !can.manages && task.status == .done { return "kanban.reopenGate" }
      return "action.noPermissionUpdateTask"
    case .reschedule:
      guard can.canReschedule, task != nil else { return "action.noPermissionReschedule" }
      return nil
    }
  }

  /// `z.string().uuid()`: 8-4-4-4-12 hexadecimal digits.
  public static func isUUID(_ text: String) -> Bool {
    let bytes = Array(text.utf8)
    guard bytes.count == 36 else { return false }
    for (index, byte) in bytes.enumerated() {
      if [8, 13, 18, 23].contains(index) {
        if byte != UInt8(ascii: "-") { return false }
      } else if !isHex(byte) {
        return false
      }
    }
    return true
  }

  private static func isHex(_ byte: UInt8) -> Bool {
    (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
  }

  /// `z.string().datetime({ offset: true })`: a real day, a time with or
  /// without seconds (and their fraction), then Z or an offset; the instant
  /// it names, or nil.
  public static func instant(_ text: String) -> Date? {
    let s = Array(text.utf8)
    var i = 0
    func digits(_ count: Int) -> Int? {
      guard i + count <= s.count else { return nil }
      var value = 0
      for byte in s[i..<(i + count)] {
        guard (48...57).contains(byte) else { return nil }
        value = value * 10 + Int(byte - 48)
      }
      i += count
      return value
    }
    func take(_ ascii: Character) -> Bool {
      guard i < s.count, s[i] == ascii.asciiValue else { return false }
      i += 1
      return true
    }
    guard let year = digits(4), take("-"), let month = digits(2), take("-"), let day = digits(2), take("T"),
      let hour = digits(2), take(":"), let minute = digits(2)
    else { return nil }
    let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    guard (1...12).contains(month), (1...lengths[month - 1]).contains(day), hour <= 23, minute <= 59 else { return nil }
    var second = 0
    var fraction = 0.0
    if take(":") {
      guard let value = digits(2), value <= 59 else { return nil }
      second = value
      if take(".") {
        let start = i
        var scale = 0.1
        while i < s.count, (48...57).contains(s[i]) {
          fraction += Double(s[i] - 48) * scale
          scale /= 10
          i += 1
        }
        if i == start { return nil }
      }
    }
    var offset = 0
    if take("Z") {
      offset = 0
    } else if i < s.count, s[i] == UInt8(ascii: "+") || s[i] == UInt8(ascii: "-") {
      let sign = s[i] == UInt8(ascii: "-") ? -1 : 1
      i += 1
      guard let hours = digits(2) else { return nil }
      _ = take(":")
      guard let minutes = digits(2) else { return nil }
      offset = sign * (hours * 3600 + minutes * 60)
    } else {
      return nil
    }
    guard i == s.count else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    guard
      let base = calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))
    else { return nil }
    return base.addingTimeInterval(fraction - Double(offset))
  }

  /// What `new Date(text)` also reads, for showing a proposal: a day alone, or ISO text with an offset.
  static func looseInstant(_ text: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    if let date = formatter.date(from: text) { return date }
    formatter.formatOptions = [.withFullDate]
    return formatter.date(from: text)
  }
}
