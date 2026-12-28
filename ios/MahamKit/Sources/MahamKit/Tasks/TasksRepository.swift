import Foundation

/// Maham Tasks' data, read and written as the website does
/// (maham-tasks/src/lib/data/*.ts), under the same database rules: the review
/// gate, who may edit what, and notifications are all the database's.
public struct TasksRepository: Sendable {
  public let db: DatabaseClient

  /// Gap between neighbours on the board, as the website leaves it.
  public static let positionStep = 1024.0

  /// Tasks with the ids of everyone they're assigned to.
  static let taskColumns = "*,assignees:task_assignments(user_id)"
  /// With the labels (`LABELS_EMBED`), where the database has them.
  static let taskColumnsWithLabels = taskColumns + ",labels:task_labels(label_id)"
  /// And the steps' count and how many open tasks it waits on
  /// (`TASK_WITH_ASSIGNEES`: `checklist:task_checklist_items(done)`, `waiting_on`).
  static let taskColumnsWithCounts = taskColumnsWithLabels + ",checklist:task_checklist_items(done),waiting_on"

  /// A read with everything newer migrations add to a task, and again with
  /// less on a database that is behind (`withLabels`): without the counts,
  /// then without the labels too.
  func withLabels<Row>(_ read: (String) async throws -> Row) async throws -> Row {
    func behind(_ code: String?) -> Bool {
      code == "PGRST200" || code == "PGRST100" || code == "42P01" || code == "42703" || code == "42883"
    }
    do {
      return try await read(Self.taskColumnsWithCounts)
    } catch MahamError.server(_, let code, _) where behind(code) {
      do {
        return try await read(Self.taskColumnsWithLabels)
      } catch MahamError.server(_, let code, _) where behind(code) {
        return try await read(Self.taskColumns)
      }
    }
  }

  public init(db: DatabaseClient) {
    self.db = db
  }

  private var schema: DatabaseSchema { .tasks }

  // MARK: People

  /// Your Maham Tasks profile. Signing in is what accepts an invite
  /// (`tasks.join`), as on the website; without a profile or an invite,
  /// `MahamError.notInTasks`.
  public func me() async throws -> TasksProfile {
    let session = try await db.auth.validSession()
    let id = session.user.id
    if let profile = try await profile(id) { return profile }
    let joined: Bool = (try? await db.rpc("join", schema: schema, NoParams())) ?? false
    if joined, let profile = try await profile(id) { return profile }
    throw MahamError.notInTasks
  }

  private func profile(_ id: String) async throws -> TasksProfile? {
    let rows: [TasksProfile] = try await db.select(
      "profiles", schema: schema, [.select("id,email,full_name,avatar_url,role,job_title"), .eq("id", id)])
    return rows.first
  }

  /// Everyone in Maham Tasks (`getTeam`), without those whose access is off. Every column is
  /// asked for, as a database from before the switch has no `access_off_at` to name.
  public func team() async throws -> [TasksProfile] {
    let people: [TasksProfile] = try await db.select("profiles", schema: schema, [.select("*"), .order("full_name")])
    return people.filter { $0.accessOffAt == nil }
  }

  // MARK: Projects

  public func projects(includeArchived: Bool = false) async throws -> [TasksProject] {
    var query: [Query] = [.select("id,name,description,archived_at,created_at,created_by"), .order("name")]
    if !includeArchived { query.append(.isNull("archived_at")) }
    return try await db.select("projects", schema: schema, query)
  }

  // MARK: Reading tasks

  /// Open and finished tasks assigned to you, not in the bin.
  public func myTasks(userId: String) async throws -> [TaskItem] {
    try await db.selectAll(
      "tasks", schema: schema,
      [
        .select(Self.taskColumns + ",mine:task_assignments!inner()"),
        .eq("mine.user_id", userId),
        .isNull("deleted_at"),
        .order("due_at"),
      ])
  }

  /// What the widgets' day needs of your tasks (`DayPlan`): the open ones and those finished
  /// today, not the whole history `myTasks` reads (a widget has little memory and time).
  public func myDay(userId: String, zone: TimeZone = MahamDates.kuwait, now: Date = Date()) async throws
    -> [TaskItem]
  {
    let start = TasksDays.stamp(TasksDays.bounds(now, in: zone).start)
    return try await db.selectAll(
      "tasks", schema: schema,
      [
        .select(Self.taskColumns + ",mine:task_assignments!inner()"),
        .eq("mine.user_id", userId),
        .isNull("deleted_at"),
        .or("status.neq.\(TaskStatus.done.rawValue),updated_at.gte.\"\(start)\""),
        .order("due_at"),
      ])
  }

  /// Every task of a project you can see, in board order.
  public func tasks(projectId: String) async throws -> [TaskItem] {
    try await withLabels { columns in
      try await db.selectAll(
        "tasks", schema: schema,
        [.select(columns), .eq("project_id", projectId), .isNull("deleted_at"), .order("position")])
    }
  }

  /// General tasks: assigned work that belongs to no project.
  public func generalTasks() async throws -> [TaskItem] {
    try await withLabels { columns in
      try await db.selectAll(
        "tasks", schema: schema, [.select(columns), .isNull("project_id"), .isNull("deleted_at"), .order("position")])
    }
  }

  public func task(id: String) async throws -> TaskItem? {
    let rows: [TaskItem] = try await withLabels { columns in
      try await db.select("tasks", schema: schema, [.select(columns), .eq("id", id), .isNull("deleted_at")])
    }
    return rows.first
  }

  /// Titles that contain the words, newest first.
  public func search(_ term: String, limit: Int = 30) async throws -> [TaskItem] {
    let words = term.trimmingCharacters(in: .whitespacesAndNewlines)
    guard words.count >= 2 else { return [] }
    let pattern = "*\(words.replacingOccurrences(of: "*", with: ""))*"
    return try await db.select(
      "tasks", schema: schema,
      [
        .select(Self.taskColumns), .ilike("title", pattern), .isNull("deleted_at"),
        .order("updated_at", ascending: false), .limit(limit),
      ])
  }

  // MARK: Writing tasks

  /// After the last task in the column it lands in.
  func nextPosition(projectId: String?, status: TaskStatus) async throws -> Double {
    var query: [Query] = [
      .select("position"), .eq("status", status.rawValue), .isNull("deleted_at"),
      .order("position", ascending: false), .limit(1),
    ]
    query.append(projectId.map { .eq("project_id", $0) } ?? .isNull("project_id"))
    struct Row: Decodable { let position: Double }
    let rows: [Row] = try await db.select("tasks", schema: schema, query)
    return (rows.first?.position ?? 0) + Self.positionStep
  }

  public func createTask(_ draft: TaskDraft, by userId: String) async throws -> TaskItem {
    if let problem = draft.problemKey { throw TasksActionError(problem) }
    let position = try await nextPosition(projectId: draft.projectId, status: draft.status)

    struct NewTask: Encodable {
      let project_id: String?
      let title: String
      let description: String?
      let status: TaskStatus
      let priority: TaskPriority
      let due_at: Date?
      let repeat_every: RepeatUnit?
      let repeat_interval: Int
      let position: Double
      let created_by: String
      let milestone_id: String?

      func encode(to encoder: Encoder) throws {
        // Nulls are sent as nulls (the encoder would otherwise leave them out).
        var c = encoder.container(keyedBy: Key.self)
        // Only when one was chosen: a database before milestones has no such column.
        try c.encodeIfPresent(milestone_id, forKey: .milestone_id)
        try c.encode(project_id, forKey: .project_id)
        try c.encode(title, forKey: .title)
        try c.encode(description, forKey: .description)
        try c.encode(status, forKey: .status)
        try c.encode(priority, forKey: .priority)
        try c.encode(due_at, forKey: .due_at)
        try c.encode(repeat_every, forKey: .repeat_every)
        try c.encode(repeat_interval, forKey: .repeat_interval)
        try c.encode(position, forKey: .position)
        try c.encode(created_by, forKey: .created_by)
      }
      enum Key: String, CodingKey {
        case project_id, title, description, status, priority, due_at, repeat_every,
          repeat_interval, position, created_by, milestone_id
      }
    }

    let description = draft.description.trimmingCharacters(in: .whitespacesAndNewlines)
    let rows: [TaskItem] = try await db.insert(
      "tasks", schema: schema,
      [
        NewTask(
          project_id: draft.projectId, title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
          description: description.isEmpty ? nil : description, status: draft.status,
          priority: draft.priority, due_at: draft.dueAt, repeat_every: draft.repeatEvery,
          // No repeat sends no interval on the website's form: 1 is saved.
          repeat_interval: draft.repeatEvery == nil ? 1 : draft.repeatInterval, position: position, created_by: userId,
          milestone_id: { if case .set(let id) = draft.milestone { return id } else { return nil } }())
      ], returning: Self.taskColumns)
    guard var task = rows.first else { throw MahamError.permission("") }

    // From here the task exists: a later part that fails says so
    // (`action.assigneesNotSaved`…), so it isn't made a second time.
    if !draft.assigneeIds.isEmpty {
      do {
        try await db.insert(
          "task_assignments", schema: schema,
          draft.assigneeIds.map { ["task_id": task.id, "user_id": $0] })
      } catch {
        throw TasksActionError("action.assigneesNotSaved")
      }
      task.assigneeIds = draft.assigneeIds
      TasksAssignedNotice.assigned(task.id)
    }
    if let labels = draft.labelIds, !labels.isEmpty {
      do {
        try await db.insert("task_labels", schema: schema, labels.map { ["task_id": task.id, "label_id": $0] })
      } catch {
        throw TasksActionError("task.labelsNotSaved")
      }
      task.labelIds = labels
    }

    let steps = draft.steps
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && $0.count <= 500 }
      .prefix(50)
    if !steps.isEmpty {
      struct Step: Encodable {
        let task_id: String
        let content: String
        let position: Double
        let created_by: String
      }
      do {
        try await db.insert(
          "task_checklist_items", schema: schema,
          steps.enumerated().map {
            Step(
              task_id: task.id, content: $0.element, position: Double($0.offset + 1) * Self.positionStep,
              created_by: userId)
          })
      } catch {
        throw TasksActionError("template.stepsNotSaved")
      }
    }
    return task
  }

  public func updateTask(_ id: String, with draft: TaskDraft) async throws -> TaskItem {
    if let problem = draft.problemKey { throw TasksActionError(problem) }
    struct Change: Encodable {
      let title: String
      let description: String?
      let status: TaskStatus
      let priority: TaskPriority
      let due_at: Date?
      let repeat_every: RepeatUnit?
      let repeat_interval: Int
      let milestone: TaskMilestoneChange

      func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        if case .set(let id) = milestone { try c.encode(id, forKey: .milestone_id) }
        try c.encode(title, forKey: .title)
        try c.encode(description, forKey: .description)
        try c.encode(status, forKey: .status)
        try c.encode(priority, forKey: .priority)
        try c.encode(due_at, forKey: .due_at)
        try c.encode(repeat_every, forKey: .repeat_every)
        try c.encode(repeat_interval, forKey: .repeat_interval)
      }
      enum Key: String, CodingKey {
        case title, description, status, priority, due_at, repeat_every, repeat_interval, milestone_id
      }
    }
    let description = draft.description.trimmingCharacters(in: .whitespacesAndNewlines)
    let rows: [TaskItem] = try await db.update(
      "tasks", schema: schema,
      Change(
        title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
        description: description.isEmpty ? nil : description, status: draft.status,
        priority: draft.priority, due_at: draft.dueAt, repeat_every: draft.repeatEvery,
        repeat_interval: draft.repeatEvery == nil ? 1 : draft.repeatInterval, milestone: draft.milestone),
      where: [.eq("id", id)], returning: Self.taskColumns)
    guard var task = rows.first else {
      throw TasksActionError("action.noPermissionEditTask")
    }
    try await syncAssignees(task: id, current: task.assigneeIds, wanted: draft.assigneeIds)
    task.assigneeIds = draft.assigneeIds
    if let wanted = draft.labelIds {
      let current = try await labelIds(of: id)
      try await syncLabels(task: id, current: current, wanted: wanted)
      task.labelIds = wanted
    }
    return task
  }

  /// The labels on a task.
  public func labelIds(of task: String) async throws -> [String] {
    struct Row: Decodable { let label_id: String }
    let rows: [Row] = try await db.select("task_labels", schema: schema, [.select("label_id"), .eq("task_id", task)])
    return rows.map(\.label_id)
  }

  func syncLabels(task: String, current: [String], wanted: [String]) async throws {
    let toAdd = wanted.filter { !current.contains($0) }
    let toRemove = current.filter { !wanted.contains($0) }
    if !toAdd.isEmpty {
      try await db.insert("task_labels", schema: schema, toAdd.map { ["task_id": task, "label_id": $0] })
    }
    if !toRemove.isEmpty {
      try await db.delete("task_labels", schema: schema, where: [.eq("task_id", task), .in("label_id", toRemove)])
    }
  }

  func syncAssignees(task: String, current: [String], wanted: [String]) async throws {
    let toAdd = wanted.filter { !current.contains($0) }
    let toRemove = current.filter { !wanted.contains($0) }
    if !toAdd.isEmpty {
      try await db.insert(
        "task_assignments", schema: schema, toAdd.map { ["task_id": task, "user_id": $0] })
      TasksAssignedNotice.assigned(task)
    }
    if !toRemove.isEmpty {
      try await db.delete(
        "task_assignments", schema: schema, where: [.eq("task_id", task), .in("user_id", toRemove)])
    }
  }

  /// A new status. Done waits for a manager or an admin when the task is
  /// someone else's to review: the database refuses, and this says so.
  @discardableResult
  public func setStatus(_ id: String, to status: TaskStatus) async throws -> TaskItem {
    try await change(id, ["status": status.rawValue], refusal: "action.noPermissionUpdateTask")
  }

  /// A drop on the board: the column and the place in it.
  @discardableResult
  public func move(_ id: String, to status: TaskStatus, position: Double) async throws -> TaskItem {
    struct Move: Encodable {
      let status: TaskStatus
      let position: Double
    }
    let rows: [TaskItem] = try await db.update(
      "tasks", schema: schema, Move(status: status, position: position), where: [.eq("id", id)],
      returning: Self.taskColumns)
    guard let task = rows.first else { throw TasksActionError("action.noPermissionMoveTask") }
    return task
  }

  @discardableResult
  public func reschedule(_ id: String, dueAt: Date?) async throws -> TaskItem {
    struct Due: Encodable {
      let due_at: Date?
      func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(due_at, forKey: .due_at)
      }
      enum Key: String, CodingKey { case due_at }
    }
    let rows: [TaskItem] = try await db.update(
      "tasks", schema: schema, Due(due_at: dueAt), where: [.eq("id", id)],
      returning: Self.taskColumns)
    guard let task = rows.first else { throw TasksActionError("action.noPermissionReschedule") }
    return task
  }

  /// `refusal`: the website's key for the database refusing it (translated where it is shown).
  private func change(_ id: String, _ values: [String: String], refusal: String) async throws -> TaskItem {
    let rows: [TaskItem] = try await db.update(
      "tasks", schema: schema, values, where: [.eq("id", id)], returning: Self.taskColumns)
    guard let task = rows.first else { throw TasksActionError(refusal) }
    return task
  }

  /// To the bin for thirty days, as on the website (`tasks.trash_task`).
  public func trash(_ id: String) async throws {
    let done: Bool = try await db.rpc("trash_task", schema: schema, ["task": id])
    if !done { throw TasksActionError("action.noPermissionDeleteTask") }
  }

  public func restore(_ id: String) async throws {
    let done: Bool = try await db.rpc("restore_task", schema: schema, ["task": id])
    if !done { throw TasksActionError("action.restoreFailed") }
  }

  // MARK: Comments

  public func comments(taskId: String) async throws -> [TaskComment] {
    try await db.select(
      "comments", schema: schema,
      [.select("id,task_id,user_id,content,created_at"), .eq("task_id", taskId), .order("created_at")])
  }

  @discardableResult
  public func addComment(taskId: String, content: String, by userId: String) async throws
    -> TaskComment
  {
    let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { throw TasksActionError("validation.commentRequired") }
    guard text.utf16.count <= 5000 else { throw TasksActionError("validation.commentMax") }
    let rows: [TaskComment] = try await db.insert(
      "comments", schema: schema, [["task_id": taskId, "user_id": userId, "content": text]],
      returning: "id,task_id,user_id,content,created_at")
    guard let comment = rows.first else { throw MahamError.permission("") }
    return comment
  }

  // MARK: Steps (the checklist)

  public func checklist(taskId: String) async throws -> [ChecklistItem] {
    try await db.select(
      "task_checklist_items", schema: schema,
      [.select("id,task_id,content,done,position"), .eq("task_id", taskId), .order("position")])
  }

  @discardableResult
  public func addStep(taskId: String, content: String, by userId: String) async throws
    -> ChecklistItem
  {
    let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
    // `checklist.empty`, `checklist.tooLong`: the website's words, in the language on screen.
    guard !text.isEmpty else { throw TasksActionError("checklist.empty") }
    guard text.count <= 500 else { throw TasksActionError("checklist.tooLong") }
    struct Last: Decodable { let position: Double }
    let last: [Last] = try await db.select(
      "task_checklist_items", schema: schema,
      [.select("position"), .eq("task_id", taskId), .order("position", ascending: false), .limit(1)])
    struct Step: Encodable {
      let task_id: String
      let content: String
      let position: Double
      let created_by: String
    }
    let rows: [ChecklistItem] = try await db.insert(
      "task_checklist_items", schema: schema,
      [
        Step(
          task_id: taskId, content: text, position: (last.first?.position ?? 0) + Self.positionStep,
          created_by: userId)
      ], returning: "id,task_id,content,done,position")
    guard let item = rows.first else { throw MahamError.permission("") }
    return item
  }

  @discardableResult
  public func setStep(_ id: String, done: Bool) async throws -> ChecklistItem {
    let rows: [ChecklistItem] = try await db.update(
      "task_checklist_items", schema: schema, ["done": done], where: [.eq("id", id)],
      returning: "id,task_id,content,done,position")
    guard let item = rows.first else { throw MahamError.permission("You can't tick this step.") }
    return item
  }

  // MARK: Notifications

  public func notifications(limit: Int = 50) async throws -> [TaskNotification] {
    try await db.select(
      "notifications", schema: schema,
      [
        .select("id,type,title,body,task_id,project_id,actor_id,read_at,created_at,conversation_id"),
        .order("created_at", ascending: false), .limit(limit),
      ])
  }

  /// `getUnreadNotificationCount`: every unread notification, not only the newest loaded.
  public func unreadNotificationCount() async throws -> Int {
    try await db.count("notifications", schema: schema, [.select("id"), .isNull("read_at")])
  }

  public func markRead(_ id: String) async throws {
    let _: [IdRow] = try await db.update(
      "notifications", schema: schema, ["read_at": MahamDates.timestamp(Date())],
      where: [.eq("id", id), .isNull("read_at")], returning: "id")
  }

  public func markAllRead(userId: String) async throws {
    let _: [IdRow] = try await db.update(
      "notifications", schema: schema, ["read_at": MahamDates.timestamp(Date())],
      where: [.eq("user_id", userId), .isNull("read_at")], returning: "id")
  }
}

struct IdRow: Decodable {
  let id: String
}
