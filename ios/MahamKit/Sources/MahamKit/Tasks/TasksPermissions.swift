import Foundation

/// What a person may do in Maham Tasks, as the website offers it and the
/// database enforces it (row-level security, the review gate
/// `enforce_review_gate`, `enforce_task_field_permissions`, `trash_task`).
/// Admins and managers ("manager+") run the work; members move their own
/// tasks along up to In Review, tick steps, comment and attach files.
public struct TasksPermissions: Sendable, Equatable {
  public let role: TasksRole
  public let userId: String

  public init(role: TasksRole, userId: String) {
    self.role = role
    self.userId = userId
  }

  /// Admin or manager.
  public var manages: Bool { role.canManage }
  public var isAdmin: Bool { role == .admin }

  /// New task, in a project or the general list (members can't: RLS on insert).
  public var canCreate: Bool { manages }
  /// Title, description, priority, due date, repeat, milestone, assignees, labels.
  public var canEditDetails: Bool { manages }
  /// Mark Done, or reopen from Done (the review gate).
  public var canComplete: Bool { manages }
  /// A new due date (swipe back, Tomorrow, the reschedule menu).
  public var canReschedule: Bool { manages }
  /// To the bin, and back.
  public var canDelete: Bool { manages }
  /// Steps added or removed (ticking is `canTick`).
  public var canEditSteps: Bool { manages }
  /// Delete any comment, their own included.
  public var canModerateComments: Bool { manages }
  /// New project; the Reports and Settings pages.
  public var canCreateProject: Bool { manages }
  public var seesReports: Bool { manages }
  public var seesSettings: Bool { manages }
  /// Company holidays.
  public var canEditHolidays: Bool { isAdmin }

  /// The person made the task or is on it (`can_edit_task`).
  public func isOn(_ task: TaskItem) -> Bool {
    task.createdBy == userId || task.assigneeIds.contains(userId)
  }

  /// Moving a task between To Do, In Progress and In Review (and, for
  /// managers, into or out of Done).
  public func canChangeStatus(_ task: TaskItem, to status: TaskStatus) -> Bool {
    if status == task.status { return false }
    if manages { return true }
    guard isOn(task) else { return false }
    // The review gate: only a manager moves a task into or out of Done.
    return task.status != .done && status != .done
  }

  /// The statuses offered in a task's status menu (Done disabled for members).
  public func statuses(for task: TaskItem) -> [(status: TaskStatus, enabled: Bool)] {
    TaskStatus.allCases.map { ($0, $0 == task.status || canChangeStatus(task, to: $0)) }
  }

  /// Ticking a step.
  public func canTick(_ task: TaskItem) -> Bool { manages || isOn(task) }

  /// Attaching a file or a link.
  public func canAttach(_ task: TaskItem) -> Bool { manages || isOn(task) }

  /// `swipeActionsFor`: where a swipe towards the end takes a task that
  /// isn't done: Done for managers; a member's own task one step on
  /// (Start, Send for review), nothing from In Review.
  public func forward(_ task: TaskItem) -> TaskStatus? {
    if task.status == .done { return nil }
    if manages { return .done }
    guard isOn(task) else { return nil }
    switch task.status {
    case .todo: return .inProgress
    case .inProgress: return .inReview
    default: return nil
    }
  }

  /// A swipe towards the start puts the task off to the next working day: managers only, not done.
  public func canPutOff(_ task: TaskItem) -> Bool { manages && task.status != .done }
}
