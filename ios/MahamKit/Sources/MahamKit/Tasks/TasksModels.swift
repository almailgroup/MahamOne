import Foundation

// Maham Tasks' rows (the `tasks` schema of Maham One's database), as the
// website reads them (maham-tasks/src/lib/supabase/database.types.ts).

public enum TaskStatus: String, Codable, CaseIterable, Sendable, Identifiable {
  case todo
  case inProgress = "in_progress"
  case inReview = "in_review"
  case done

  public var id: String { rawValue }

  /// The words the website uses, as string-catalog keys.
  public var title: String {
    switch self {
    case .todo: "To Do"
    case .inProgress: "In Progress"
    case .inReview: "In Review"
    case .done: "Done"
    }
  }

  public var symbol: String {
    switch self {
    case .todo: "circle"
    case .inProgress: "circle.lefthalf.filled"
    case .inReview: "eye.circle"
    case .done: "checkmark.circle.fill"
    }
  }
}

public enum TaskPriority: String, Codable, CaseIterable, Sendable, Identifiable {
  case low, medium, high, urgent

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .low: "Low"
    case .medium: "Medium"
    case .high: "High"
    case .urgent: "Urgent"
    }
  }

  /// Filled bars out of four, as the website draws it.
  public var weight: Int {
    switch self {
    case .low: 1
    case .medium: 2
    case .high: 3
    case .urgent: 4
    }
  }
}

public enum TasksRole: String, Codable, Sendable {
  case admin, manager, member

  public var canManage: Bool { self != .member }
}

public enum RepeatUnit: String, Codable, CaseIterable, Sendable {
  case day, week, month, year
}

public struct TasksProfile: Codable, Identifiable, Hashable, Sendable {
  public let id: String
  public var email: String
  public var fullName: String?
  public var avatarURL: String?
  public var role: TasksRole
  public var jobTitle: String?
  /// When they joined (the team's list reads it, for a person's "Joined").
  public var createdAt: Date? = nil
  /// When an admin turned their access off (the switch on Maham One's Team page), or nil.
  public var accessOffAt: Date? = nil

  enum CodingKeys: String, CodingKey {
    case id, email, role
    case accessOffAt = "access_off_at"
    case fullName = "full_name"
    case avatarURL = "avatar_url"
    case jobTitle = "job_title"
    case createdAt = "created_at"
  }

  public var displayName: String {
    if let fullName, !fullName.isEmpty { return fullName }
    return email
  }

  /// Up to two letters for an avatar.
  public var initials: String {
    let words = displayName.split(whereSeparator: { $0 == " " || $0 == "@" || $0 == "." })
    return words.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
  }
}

public struct TasksProject: Codable, Identifiable, Hashable, Sendable {
  public let id: String
  public var name: String
  public var description: String?
  public var archivedAt: Date?
  public var createdAt: Date?
  /// Who made it: with an admin, the one manager who may edit, archive or delete it.
  public var createdBy: String?

  enum CodingKeys: String, CodingKey {
    case id, name, description
    case archivedAt = "archived_at"
    case createdAt = "created_at"
    case createdBy = "created_by"
  }
}

/// A task with the ids of the people it is assigned to.
public struct TaskItem: Codable, Identifiable, Hashable, Sendable {
  public let id: String
  public var projectId: String?
  public var title: String
  public var description: String?
  public var status: TaskStatus
  public var priority: TaskPriority
  public var dueAt: Date?
  public var followUpAt: Date?
  public var followUpNote: String?
  public var position: Double
  public var createdBy: String?
  public var repeatEvery: RepeatUnit?
  public var repeatInterval: Int
  public var createdAt: Date?
  public var updatedAt: Date?
  public var assigneeIds: [String]
  /// The labels on it (`task_labels`), when they were read.
  public var labelIds: [String] = []
  /// The milestone of its project it counts towards.
  public var milestoneId: String?
  /// Its steps, done and in all (`checklist:task_checklist_items(done)`), when read.
  public var stepsDone = 0
  public var stepsTotal = 0
  /// How many open tasks it waits on (`waiting_on`), when read.
  public var waitingOn = 0

  enum CodingKeys: String, CodingKey {
    case id, title, description, status, priority, position
    case projectId = "project_id"
    case dueAt = "due_at"
    case followUpAt = "follow_up_at"
    case followUpNote = "follow_up_note"
    case createdBy = "created_by"
    case repeatEvery = "repeat_every"
    case repeatInterval = "repeat_interval"
    case createdAt = "created_at"
    case updatedAt = "updated_at"
    case assignees
    case labels
    case milestoneId = "milestone_id"
    case checklist
    case waitingOn = "waiting_on"
    case stepsDone = "steps_done"
    case stepsTotal = "steps_total"
  }

  private struct Assignment: Codable { let user_id: String }
  private struct Labelled: Codable { let label_id: String }

  public init(
    id: String, projectId: String? = nil, title: String, description: String? = nil,
    status: TaskStatus = .todo, priority: TaskPriority = .medium, dueAt: Date? = nil,
    followUpAt: Date? = nil, followUpNote: String? = nil, position: Double = 0,
    createdBy: String? = nil, repeatEvery: RepeatUnit? = nil, repeatInterval: Int = 1,
    createdAt: Date? = nil, updatedAt: Date? = nil, assigneeIds: [String] = []
  ) {
    self.id = id
    self.projectId = projectId
    self.title = title
    self.description = description
    self.status = status
    self.priority = priority
    self.dueAt = dueAt
    self.followUpAt = followUpAt
    self.followUpNote = followUpNote
    self.position = position
    self.createdBy = createdBy
    self.repeatEvery = repeatEvery
    self.repeatInterval = repeatInterval
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.assigneeIds = assigneeIds
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    projectId = try c.decodeIfPresent(String.self, forKey: .projectId)
    title = try c.decode(String.self, forKey: .title)
    description = try c.decodeIfPresent(String.self, forKey: .description)
    status = (try? c.decode(TaskStatus.self, forKey: .status)) ?? .todo
    priority = (try? c.decode(TaskPriority.self, forKey: .priority)) ?? .medium
    dueAt = try c.decodeIfPresent(Date.self, forKey: .dueAt)
    followUpAt = try c.decodeIfPresent(Date.self, forKey: .followUpAt)
    followUpNote = try c.decodeIfPresent(String.self, forKey: .followUpNote)
    position = (try? c.decode(Double.self, forKey: .position)) ?? 0
    createdBy = try c.decodeIfPresent(String.self, forKey: .createdBy)
    repeatEvery = try? c.decodeIfPresent(RepeatUnit.self, forKey: .repeatEvery)
    repeatInterval = (try? c.decode(Int.self, forKey: .repeatInterval)) ?? 1
    createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
    updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    milestoneId = try? c.decodeIfPresent(String.self, forKey: .milestoneId)
    struct Step: Decodable { let done: Bool }
    if let steps = try? c.decodeIfPresent([Step].self, forKey: .checklist) {
      stepsTotal = steps.count
      stepsDone = steps.filter(\.done).count
    } else {
      // The copy kept on the iPhone holds the counts themselves.
      stepsTotal = (try? c.decodeIfPresent(Int.self, forKey: .stepsTotal)) ?? 0
      stepsDone = (try? c.decodeIfPresent(Int.self, forKey: .stepsDone)) ?? 0
    }
    waitingOn = (try? c.decodeIfPresent(Int.self, forKey: .waitingOn)) ?? 0
    if let assigned = try? c.decodeIfPresent([Assignment].self, forKey: .assignees) {
      assigneeIds = assigned.map(\.user_id)
    } else if let ids = try? c.decodeIfPresent([String].self, forKey: .assignees) {
      assigneeIds = ids
    } else {
      assigneeIds = []
    }
    if let labelled = try? c.decodeIfPresent([Labelled].self, forKey: .labels) {
      labelIds = labelled.map(\.label_id)
    } else if let ids = try? c.decodeIfPresent([String].self, forKey: .labels) {
      labelIds = ids
    }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encodeIfPresent(projectId, forKey: .projectId)
    try c.encode(title, forKey: .title)
    try c.encodeIfPresent(description, forKey: .description)
    try c.encode(status, forKey: .status)
    try c.encode(priority, forKey: .priority)
    try c.encodeIfPresent(dueAt, forKey: .dueAt)
    try c.encodeIfPresent(followUpAt, forKey: .followUpAt)
    try c.encodeIfPresent(followUpNote, forKey: .followUpNote)
    try c.encode(position, forKey: .position)
    try c.encodeIfPresent(createdBy, forKey: .createdBy)
    try c.encodeIfPresent(repeatEvery, forKey: .repeatEvery)
    try c.encode(repeatInterval, forKey: .repeatInterval)
    try c.encodeIfPresent(createdAt, forKey: .createdAt)
    try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
    try c.encode(assigneeIds, forKey: .assignees)
    try c.encode(labelIds, forKey: .labels)
    try c.encodeIfPresent(milestoneId, forKey: .milestoneId)
    try c.encode(stepsDone, forKey: .stepsDone)
    try c.encode(stepsTotal, forKey: .stepsTotal)
    try c.encode(waitingOn, forKey: .waitingOn)
  }

  public var isDone: Bool { status == .done }

  /// Not done, and due before now.
  public func isOverdue(now: Date = Date()) -> Bool {
    guard !isDone, let dueAt else { return false }
    return dueAt < now
  }
}

public struct TaskComment: Codable, Identifiable, Hashable, Sendable {
  public let id: String
  public var taskId: String
  public var userId: String?
  public var content: String
  public var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id, content
    case taskId = "task_id"
    case userId = "user_id"
    case createdAt = "created_at"
  }

  public init(id: String, taskId: String, userId: String?, content: String, createdAt: Date) {
    self.id = id
    self.taskId = taskId
    self.userId = userId
    self.content = content
    self.createdAt = createdAt
  }
}

public struct ChecklistItem: Codable, Identifiable, Hashable, Sendable {
  public let id: String
  public var taskId: String
  public var content: String
  public var done: Bool
  public var position: Double

  enum CodingKeys: String, CodingKey {
    case id, content, done, position
    case taskId = "task_id"
  }
}

public enum NotificationKind: String, Codable, Sendable {
  case taskAssigned = "task_assigned"
  case taskUnassigned = "task_unassigned"
  case taskCommented = "task_commented"
  case taskMentioned = "task_mentioned"
  case taskReviewRequested = "task_review_requested"
  case taskCompleted = "task_completed"
  case directMessage = "direct_message"
  case reminderFailed = "reminder_failed"
  case taskUnblocked = "task_unblocked"
  case other

  public init(from decoder: Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self = NotificationKind(rawValue: value) ?? .other
  }

  public var symbol: String {
    switch self {
    case .taskAssigned: "person.crop.circle.badge.plus"
    case .taskUnassigned: "person.crop.circle.badge.minus"
    case .taskCommented: "text.bubble"
    case .taskMentioned: "at"
    case .taskReviewRequested: "eye"
    case .taskCompleted: "checkmark.seal"
    case .directMessage: "paperplane"
    case .reminderFailed: "exclamationmark.triangle"
    case .taskUnblocked: "lock.open"
    case .other: "bell"
    }
  }
}

public struct TaskNotification: Codable, Identifiable, Hashable, Sendable {
  public let id: String
  public var kind: NotificationKind
  public var title: String
  public var body: String?
  public var taskId: String?
  public var projectId: String?
  public var actorId: String?
  public var readAt: Date?
  public var createdAt: Date
  /// A private message's conversation.
  public var conversationId: String?

  enum CodingKeys: String, CodingKey {
    case id, title, body
    case kind = "type"
    case taskId = "task_id"
    case projectId = "project_id"
    case actorId = "actor_id"
    case readAt = "read_at"
    case createdAt = "created_at"
    case conversationId = "conversation_id"
  }

  public var isUnread: Bool { readAt == nil }
}

/// What a person fills in to make or change a task.
/// A task's milestone in a save (`milestoneFromForm`): left alone, or set
/// (nil takes it out from under one).
public enum TaskMilestoneChange: Sendable, Equatable {
  case keep
  case set(String?)
}

public struct TaskDraft: Sendable, Equatable {
  public var title: String
  public var description: String
  public var status: TaskStatus
  public var priority: TaskPriority
  public var dueAt: Date?
  public var projectId: String?
  public var assigneeIds: [String]
  /// The labels to keep on it; nil leaves them as they are.
  public var labelIds: [String]?
  public var steps: [String]
  public var repeatEvery: RepeatUnit?
  public var repeatInterval: Int
  /// The milestone: left as it is unless the form offered it.
  public var milestone: TaskMilestoneChange = .keep

  public init(
    title: String = "", description: String = "", status: TaskStatus = .todo,
    priority: TaskPriority = .medium, dueAt: Date? = nil, projectId: String? = nil,
    assigneeIds: [String] = [], steps: [String] = [], repeatEvery: RepeatUnit? = nil,
    repeatInterval: Int = 1
  ) {
    self.title = title
    self.description = description
    self.status = status
    self.priority = priority
    self.dueAt = dueAt
    self.projectId = projectId
    self.assigneeIds = assigneeIds
    self.steps = steps
    self.repeatEvery = repeatEvery
    self.repeatInterval = repeatInterval
  }

  public init(_ task: TaskItem) {
    self.init(
      title: task.title, description: task.description ?? "", status: task.status,
      priority: task.priority, dueAt: task.dueAt, projectId: task.projectId,
      assigneeIds: task.assigneeIds, repeatEvery: task.repeatEvery,
      repeatInterval: task.repeatInterval)
    // Left untouched (nil) until the task's labels are read for sure: a task
    // read without them would otherwise lose its labels on saving.
  }

  /// The website's rules (maham-tasks/src/lib/validation.ts): a title of
  /// 1–200 characters, a description of up to 20,000.
  public var problem: String? {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return "Give the task a title." }
    if trimmed.utf16.count > 200 { return "Keep the title to 200 characters." }
    if description.utf16.count > 20_000 { return "Keep the description to 20,000 characters." }
    if !(1...365).contains(repeatInterval) { return "Repeat every 1 to 365." }
    return nil
  }

  /// The same rules' messages as the website's words (`validation.*`), to be
  /// shown in the interface's language.
  public var problemKey: String? {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return "validation.titleRequired" }
    if trimmed.utf16.count > 200 { return "validation.titleMax" }
    if description.utf16.count > 20_000 { return "validation.descriptionTooLong" }
    // Without a repeat the website's form sends no interval (1).
    if repeatEvery != nil, !(1...365).contains(repeatInterval) { return "validation.repeatInterval" }
    return nil
  }
}
