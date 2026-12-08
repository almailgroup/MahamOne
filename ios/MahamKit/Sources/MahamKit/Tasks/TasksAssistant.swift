import Foundation

// Maham AI, Maham Tasks' assistant (maham-tasks/src/lib/assistant/*.ts,
// src/lib/data/assistant-actions.ts and worker/src/index.js): it answers
// questions about where work stands from a snapshot of the board the person
// may already see, and may propose a change they then confirm. The language
// model is reached through Maham One's AI service with the person's own
// token; when it cannot be reached, the local brain answers, as on the
// website.

// MARK: The shapes (types.ts)

/// A task flattened to what the assistant needs to talk about it (`AssistantTask`).
public struct TasksAssistantTask: Sendable, Equatable, Encodable {
  public var id: String
  public var title: String
  public var status: TaskStatus
  public var priority: TaskPriority
  /// The project's name; nil for a general task.
  public var project: String?
  public var dueAt: Date?
  public var followUpAt: Date?
  /// The names of the people on it.
  public var assignees: [String]
  public var createdAt: Date?

  public init(
    id: String, title: String, status: TaskStatus = .todo, priority: TaskPriority = .medium,
    project: String? = nil, dueAt: Date? = nil, followUpAt: Date? = nil, assignees: [String] = [],
    createdAt: Date? = nil
  ) {
    self.id = id
    self.title = title
    self.status = status
    self.priority = priority
    self.project = project
    self.dueAt = dueAt
    self.followUpAt = followUpAt
    self.assignees = assignees
    self.createdAt = createdAt
  }

  enum CodingKeys: String, CodingKey {
    case id, title, status, priority, project, dueAt, followUpAt, assignees, createdAt
  }

  /// As the website sends it: instants as ISO text, nulls as nulls.
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encode(title, forKey: .title)
    try c.encode(status, forKey: .status)
    try c.encode(priority, forKey: .priority)
    try c.encode(project, forKey: .project)
    try c.encode(dueAt.map(TasksDays.stamp), forKey: .dueAt)
    try c.encode(followUpAt.map(TasksDays.stamp), forKey: .followUpAt)
    try c.encode(assignees, forKey: .assignees)
    try c.encode(createdAt.map(TasksDays.stamp), forKey: .createdAt)
  }
}

/// Everything the assistant knows when it answers, gathered under the
/// person's own permissions (`AssistantSnapshot`): a member's holds only the
/// tasks they can see, because the database already scopes the read.
public struct TasksAssistantSnapshot: Sendable, Equatable, Encodable {
  public struct Viewer: Sendable, Equatable, Encodable {
    public var name: String
    public var role: String
    /// Whether this person may create and change tasks at all.
    public var canManage: Bool

    public init(name: String, role: String, canManage: Bool) {
      self.name = name
      self.role = role
      self.canManage = canManage
    }
  }

  public struct Named: Sendable, Equatable, Encodable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
      self.id = id
      self.name = name
    }
  }

  public struct Counts: Sendable, Equatable, Encodable {
    public var total = 0
    public var todo = 0
    public var inProgress = 0
    public var inReview = 0
    public var done = 0
    public var overdue = 0
    public var dueToday = 0
    public var unassigned = 0
    public var noDueDate = 0

    public init(
      total: Int = 0, todo: Int = 0, inProgress: Int = 0, inReview: Int = 0, done: Int = 0, overdue: Int = 0,
      dueToday: Int = 0, unassigned: Int = 0, noDueDate: Int = 0
    ) {
      self.total = total
      self.todo = todo
      self.inProgress = inProgress
      self.inReview = inReview
      self.done = done
      self.overdue = overdue
      self.dueToday = dueToday
      self.unassigned = unassigned
      self.noDueDate = noDueDate
    }
  }

  public var viewer: Viewer
  public var projects: [Named]
  public var team: [Named]
  /// The interface language, a setting chosen once.
  public var locale: InterfaceLanguage
  /// The language to answer in, worked out from the question (`replyIn`).
  public var replyIn: InterfaceLanguage?
  /// The reader's zone: it decides what "today" is.
  public var timeZone: TimeZone
  public var takenAt: Date
  public var tasks: [TasksAssistantTask]
  public var counts: Counts

  public init(
    viewer: Viewer, projects: [Named] = [], team: [Named] = [], locale: InterfaceLanguage = .en,
    replyIn: InterfaceLanguage? = nil, timeZone: TimeZone, takenAt: Date, tasks: [TasksAssistantTask],
    counts: Counts
  ) {
    self.viewer = viewer
    self.projects = projects
    self.team = team
    self.locale = locale
    self.replyIn = replyIn
    self.timeZone = timeZone
    self.takenAt = takenAt
    self.tasks = tasks
    self.counts = counts
  }

  enum CodingKeys: String, CodingKey {
    case viewer, projects, team, locale, replyIn, timeZone, takenAt, tasks, counts
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(viewer, forKey: .viewer)
    try c.encode(projects, forKey: .projects)
    try c.encode(team, forKey: .team)
    try c.encode(locale, forKey: .locale)
    try c.encodeIfPresent(replyIn, forKey: .replyIn)
    try c.encode(timeZone.identifier, forKey: .timeZone)
    try c.encode(TasksDays.stamp(takenAt), forKey: .takenAt)
    try c.encode(tasks, forKey: .tasks)
    try c.encode(counts, forKey: .counts)
  }

  /// `buildSnapshot()`: the open work the person can see, the figures the
  /// dashboard tiles show, the live projects and the team.
  public static func build(
    viewer: TasksProfile, open: [TaskItem], counts: TaskCounts, projects: [TasksProject], team: [TasksProfile],
    locale: InterfaceLanguage, zone: TimeZone, now: Date = Date()
  ) -> TasksAssistantSnapshot {
    let projectName = Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    let people = Dictionary(team.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
    let flattened = open.map { task in
      TasksAssistantTask(
        id: task.id, title: task.title, status: task.status, priority: task.priority,
        project: task.projectId.flatMap { projectName[$0] }, dueAt: task.dueAt, followUpAt: task.followUpAt,
        assignees: task.assigneeIds.compactMap { people[$0] }, createdAt: task.createdAt)
    }
    return TasksAssistantSnapshot(
      viewer: Viewer(name: viewer.displayName, role: viewer.role.rawValue, canManage: viewer.role.canManage),
      projects: projects.map { Named(id: $0.id, name: $0.name) },
      team: team.map { Named(id: $0.id, name: $0.displayName) },
      locale: locale, timeZone: zone, takenAt: now, tasks: flattened,
      counts: Counts(
        total: counts.total, todo: counts.todo, inProgress: counts.inProgress, inReview: counts.inReview,
        done: counts.done, overdue: counts.overdue, dueToday: counts.dueToday,
        // Over the open work that was read, which is what these two are about.
        unassigned: open.filter { $0.assigneeIds.isEmpty }.count,
        noDueDate: open.filter { $0.dueAt == nil }.count))
  }
}

/// A change the assistant would like to make, written out for the person
/// who has to agree to it (`AssistantPreview`).
public struct TasksAssistantPreview: Sendable, Equatable {
  public struct Row: Sendable, Equatable {
    public var label: String
    public var value: String

    public init(label: String, value: String) {
      self.label = label
      self.value = value
    }
  }

  public var heading: String
  public var rows: [Row]

  public init(heading: String, rows: [Row]) {
    self.heading = heading
    self.rows = rows
  }
}

/// Something the assistant would like to do, if the person agrees
/// (`AssistantAction`). Nothing in it is trusted: what runs is `arguments`,
/// checked again when Confirm is pressed.
public struct TasksAssistantAction: Sendable, Equatable {
  public var name: String
  public var arguments: [String: JSONValue]
  /// The same proposal in words, for display only.
  public var preview: TasksAssistantPreview?

  public init(name: String, arguments: [String: JSONValue] = [:], preview: TasksAssistantPreview? = nil) {
    self.name = name
    self.arguments = arguments
    self.preview = preview
  }
}

/// One turn of the conversation (`AssistantMessage`).
public struct TasksAssistantMessage: Sendable, Equatable, Identifiable {
  public enum Role: String, Sendable {
    case user, assistant
  }

  /// What became of a proposal; nil while it has not been decided.
  public enum Outcome: String, Sendable {
    case done, dismissed
  }

  public let id: String
  public var role: Role
  public var text: String
  public var at: Date
  public var action: TasksAssistantAction?
  public var outcome: Outcome?

  public init(
    id: String = UUID().uuidString, role: Role, text: String, at: Date = Date(),
    action: TasksAssistantAction? = nil, outcome: Outcome? = nil
  ) {
    self.id = id
    self.role = role
    self.text = text
    self.at = at
    self.action = action
    self.outcome = outcome
  }
}

/// What comes back, and which brain answered it (`AssistantAnswer`).
public struct TasksAssistantAnswer: Sendable, Equatable {
  public enum Source: String, Sendable {
    case gemini, local
  }

  public var text: String
  public var source: Source
  public var action: TasksAssistantAction?

  public init(text: String, source: Source, action: TasksAssistantAction? = nil) {
    self.text = text
    self.source = source
    self.action = action
  }
}

// MARK: Asking (assistant-actions.ts)

public enum TasksAssistant {
  /// The longest question asked (`question.length > 2000`).
  public static let maxQuestionLength = 2000
  /// How long a turn may take, retry included (`AbortSignal.timeout(20_000)`).
  public static let timeout: Duration = .seconds(20)
  /// The openers that match what the assistant can answer (`STARTERS`).
  public static let starters = [
    "assistant.starter.overdue", "assistant.starter.today", "assistant.starter.next", "assistant.starter.review",
    "assistant.starter.summary",
  ]

  /// The question to send when the box's text changed from `before` to
  /// `after` by Return (Enter sends on the website), or nil when it didn't.
  /// What changed is the one stretch between the parts both texts share:
  /// a lone line break is Return (over a selection too: the question stays
  /// as it was); a stretch ending in the only new line break is Return with
  /// the keyboard's correction of the last word, kept without the break. A
  /// line break pasted inside other words stays.
  public static func returnPressed(before: String, after: String) -> String? {
    let old = Array(before)
    let new = Array(after)
    guard new.filter(\.isNewline).count == old.filter(\.isNewline).count + 1 else { return nil }
    var start = 0
    while start < old.count, start < new.count, old[start] == new[start] { start += 1 }
    var tail = 0
    while tail < old.count - start, tail < new.count - start, old[old.count - 1 - tail] == new[new.count - 1 - tail] {
      tail += 1
    }
    let inserted = new[start..<(new.count - tail)]
    guard let last = inserted.last, last.isNewline, inserted.filter(\.isNewline).count == 1 else { return nil }
    if inserted.count == 1 { return before }
    return String(new[..<(new.count - tail - 1)]) + String(new[(new.count - tail)...])
  }

  /// The latest question of the person's, checked as `askAssistant` checks it.
  public static func question(in messages: [TasksAssistantMessage]) throws -> String {
    guard let question = messages.last(where: { $0.role == .user })?.text, !JSText.trim(question).isEmpty else {
      throw TasksActionError("action.askSomething")
    }
    if question.utf16.count > maxQuestionLength { throw TasksActionError("action.questionTooLong") }
    return question
  }

  // MARK: The language of the answer (language.ts)

  /// Arabic letters, not the Arabic-Indic digits (`ARABIC`).
  static func isArabicLetter(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x0621...0x064A, 0x066E...0x06D3, 0x06FA...0x06FF: true
    default: false
    }
  }

  static func isLatinLetter(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x41...0x5A, 0x61...0x7A: true
    default: false
    }
  }

  /// `arabicShare(text)`: how much of it is written in Arabic, from 0 to 1. Letters only.
  public static func arabicShare(_ text: String) -> Double {
    let arabic = text.unicodeScalars.filter(isArabicLetter).count
    let latin = text.unicodeScalars.filter(isLatinLetter).count
    return arabic + latin == 0 ? 0 : Double(arabic) / Double(arabic + latin)
  }

  /// `answerLanguage(question, uiLocale)`: the script the question starts
  /// in; with no letters at all, the interface language stands.
  public static func answerLanguage(_ question: String, ui: InterfaceLanguage) -> InterfaceLanguage {
    for scalar in question.unicodeScalars {
      if isArabicLetter(scalar) { return .ar }
      if isLatinLetter(scalar) { return .en }
    }
    return ui
  }

  // MARK: The whole turn

  /// `askAssistant(messages)` once the question is known: the language model
  /// through Maham One's AI service when there is one, else (or when that
  /// call fails in any way) the local brain, in the question's language.
  /// `english` and `arabic` are Maham Tasks' words in each language.
  public static func answer(
    question: String, messages: [TasksAssistantMessage], snapshot: TasksAssistantSnapshot,
    english: TasksI18n, arabic: TasksI18n, client: AIClient?, token: AITokens, now: Date = Date()
  ) async -> TasksAssistantAnswer {
    let replyIn = answerLanguage(question, ui: snapshot.locale)
    let words = { (language: InterfaceLanguage) in language == .ar ? arabic : english }
    let speaker = TasksAssistantSpeaker(words: words(replyIn), zone: snapshot.timeZone)
    guard let client else {
      return TasksAssistantBrain.answer(question, snapshot: snapshot, speaker: speaker, now: now)
    }
    var sent = snapshot
    sent.replyIn = replyIn
    let body = TasksAssistantGemini.requestBody(messages: messages, snapshot: sent)
    do {
      let response = try await within(timeout) { try await TasksAssistantGemini.ask(client, body: body, token: token) }
      let reply = try TasksAssistantGemini.read(response)
      // A proposal nobody could read is not one worth showing: the preview
      // (in the interface's language) or nothing.
      let action = reply.call.flatMap { call -> TasksAssistantAction? in
        let interface = TasksAssistantSpeaker(words: words(snapshot.locale), zone: snapshot.timeZone)
        guard
          let preview = TasksAssistantPreviewer.preview(
            name: call.name, arguments: call.arguments, snapshot: snapshot, speaker: interface, now: now)
        else { return nil }
        return TasksAssistantAction(name: call.name, arguments: call.arguments, preview: preview)
      }
      if JSText.trim(reply.text).isEmpty && action == nil { throw AIError(.empty) }
      return TasksAssistantAnswer(text: reply.text, source: .gemini, action: action)
    } catch {
      // A model is configured; it just did not answer.
      return TasksAssistantBrain.answer(question, snapshot: snapshot, speaker: speaker, modelConfigured: true, now: now)
    }
  }

  /// The work, or a timeout once `limit` has passed.
  static func within<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws
    -> T
  {
    try await withThrowingTaskGroup(of: T.self) { group in
      group.addTask { try await work() }
      group.addTask {
        try await Task.sleep(for: limit)
        throw AIError(.upstreamTimeout)
      }
      defer { group.cancelAll() }
      guard let first = try await group.next() else { throw AIError(.upstreamTimeout) }
      return first
    }
  }
}

// MARK: Showing an answer (AnswerText in assistant-panel.tsx)

/// An answer's plain text as the panel lays it out: runs of plain lines as
/// one paragraph, "• " lines as a list (so a wrapped title hangs under its
/// first word), blank lines between.
public enum TasksAssistantText {
  public enum Block: Sendable, Equatable {
    case paragraph(String)
    case bullets([String])
  }

  public static func blocks(_ text: String) -> [Block] {
    var blocks: [Block] = []
    var bullets: [String] = []
    var lines: [String] = []
    func flushLines() {
      if lines.isEmpty { return }
      blocks.append(.paragraph(lines.joined(separator: "\n")))
      lines = []
    }
    func flushBullets() {
      if bullets.isEmpty { return }
      blocks.append(.bullets(bullets))
      bullets = []
    }
    for line in text.components(separatedBy: "\n") {
      if line.hasPrefix("• ") {
        flushLines()
        bullets.append(String(line.dropFirst(2)))
        continue
      }
      flushBullets()
      if JSText.trim(line).isEmpty {
        flushLines()
        continue
      }
      lines.append(line)
    }
    flushBullets()
    flushLines()
    return blocks
  }
}
