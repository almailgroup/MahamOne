import MahamKit
import SwiftUI

/// One task in a list: a button that finishes it, its title, where it
/// belongs, when it is due, how urgent it is and who has it. Callers wrap it
/// in `NavigationLink(value: task)` and add `.taskRowActions(task)`.
struct TaskRow: View {
  @Environment(AppModel.self) private var model
  let task: TaskItem
  private let showsProject: Bool
  private let onChange: ((TaskRowChange) -> Void)?

  /// `onChange` is for screens with their own copy of the tasks; screens
  /// that read `model.tasks` leave it out.
  init(task: TaskItem, showsProject: Bool = true, onChange: ((TaskRowChange) -> Void)? = nil) {
    self.task = task
    self.showsProject = showsProject
    self.onChange = onChange
  }

  var body: some View {
    let project = showsProject ? model.tasks.project(task.projectId) : nil
    let people = model.tasks.assignees(of: task)
    HStack(alignment: .center, spacing: 12) {
      TaskStatusButton(task: task, onChange: onChange)

      VStack(alignment: .leading, spacing: 4) {
        Text(task.title)
          .font(.body.weight(.medium))
          .strikethrough(task.isDone)
          .foregroundStyle(task.isDone ? Color.secondary : Color.primary)
          .multilineTextAlignment(.leading)
          .lineLimit(3)

        if project != nil || task.dueAt != nil || task.repeatEvery != nil {
          HStack(spacing: 10) {
            if let due = task.dueAt {
              DueLabel(date: due, done: task.isDone)
            }
            if let project {
              Label(project.name, systemImage: "folder")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            if task.repeatEvery != nil {
              Image(systemName: "repeat")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Repeats"))
            }
          }
        }
      }

      Spacer(minLength: 8)

      VStack(alignment: .trailing, spacing: 6) {
        PriorityBars(priority: task.priority)
        if !people.isEmpty {
          AvatarStack(people: people, size: 22)
        }
      }
    }
    .padding(.vertical, 2)
    .contentShape(.rect)
  }
}

/// The circle in front of a task: a tap finishes it (or sends it for review
/// when Done is a manager's), another reopens it.
struct TaskStatusButton: View {
  @Environment(AppModel.self) private var model
  let task: TaskItem
  private let onChange: ((TaskRowChange) -> Void)?
  /// Shown at once, before the database answers.
  @State private var pendingDone: Bool?
  @State private var bounce = 0
  @State private var doneTick = 0

  init(task: TaskItem, onChange: ((TaskRowChange) -> Void)? = nil) {
    self.task = task
    self.onChange = onChange
  }

  private var showsDone: Bool { pendingDone ?? task.isDone }

  var body: some View {
    Button(action: toggle) {
      Image(systemName: showsDone ? TaskStatus.done.symbol : task.status.symbol)
        .font(.title2)
        .foregroundStyle(showsDone ? TaskStatus.done.color : task.status.color)
        .contentTransition(.symbolEffect(.replace))
        .symbolEffect(.bounce, value: bounce)
        .frame(minWidth: 36, minHeight: 36)
        .contentShape(.circle)
    }
    .buttonStyle(.borderless)
    .disabled(pendingDone != nil)
    .haptic(.success, trigger: doneTick)
    .accessibilityLabel(showsDone ? Text("Mark as not done") : Text("Mark done"))
    .accessibilityValue(Text(task.status.label))
  }

  private func toggle() {
    let can = model.tasks.can
    let reopening = task.isDone
    // A manager closes or reopens; a member moves their own task one step on.
    let target: TaskStatus? = reopening ? (can.canComplete ? .todo : nil) : can.forward(task)
    guard let target else {
      model.show(MahamError.permission(tt(reopening ? "kanban.reopenGate" : "kanban.doneGate")))
      return
    }
    pendingDone = target == .done
    bounce += 1
    // The haptic now: the row may leave the list once the change lands.
    if target == .done { doneTick += 1 }
    Task {
      do {
        let updated = try await model.tasks.changeStatus(task, to: target)
        if target != .done && !reopening {
          model.confirm(tt("swipe.moved", ["title": task.title, "status": tt("status.\(target.rawValue)")]))
        }
        onChange?(.updated(updated))
      } catch {
        model.show(error)
      }
      pendingDone = nil
    }
  }
}

extension View {
  /// A task row's swipes and long-press menu: Done on the leading edge;
  /// Tomorrow and Delete on the trailing edge; status, reschedule, share and
  /// delete in the menu.
  func taskRowActions(_ task: TaskItem, onChange: ((TaskRowChange) -> Void)? = nil) -> some View {
    modifier(TaskRowActions(task: task, onChange: onChange))
  }
}

private struct TaskRowActions: ViewModifier {
  @Environment(AppModel.self) private var model
  let task: TaskItem
  let onChange: ((TaskRowChange) -> Void)?
  @State private var confirmingDelete = false
  @State private var doneTick = 0
  @State private var changeTick = 0
  @State private var deleteTick = 0

  func body(content: Content) -> some View {
    content
      .swipeActions(edge: .leading, allowsFullSwipe: true) {
        // `swipeActionsFor`: Done for a manager; Start or Send for review for a member's own task.
        let can = model.tasks.can
        if task.isDone {
          if can.canComplete {
            Button("Reopen", systemImage: "arrow.uturn.backward") { setStatus(.todo) }
              .tint(.gray)
          }
        } else if let next = can.forward(task) {
          Button(forwardLabel(next), systemImage: next == .done ? "checkmark" : next.symbol) { setStatus(next) }
            .tint(next == .done ? .green : .blue)
        }
      }
      .swipeActions(edge: .trailing, allowsFullSwipe: true) {
        let can = model.tasks.can
        if can.canPutOff(task) {
          Button("Tomorrow", systemImage: "sunrise") { reschedule(TaskDuePreset.tomorrow.date()) }
            .tint(.orange)
        }
        if can.canDelete {
          Button("Delete", systemImage: "trash") { confirmingDelete = true }
            .tint(.red)
        }
      }
      .contextMenu { menu }
      .confirmationDialog("Delete this task?", isPresented: $confirmingDelete, titleVisibility: .visible) {
        Button("Delete", role: .destructive) { trash() }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("It goes to the bin for 30 days.")
      }
      .haptic(.success, trigger: doneTick)
      .haptic(.change, trigger: changeTick)
      .haptic(.warning, trigger: deleteTick)
  }

  /// `swipe.done` "Done", `swipe.start` "Start", `swipe.review` "Send for review".
  private func forwardLabel(_ status: TaskStatus) -> String {
    switch status {
    case .done: tt("swipe.done")
    case .inProgress: tt("swipe.start")
    default: tt("swipe.review")
    }
  }

  @ViewBuilder
  private var menu: some View {
    let can = model.tasks.can
    Section("Status") {
      ForEach(TaskStatus.allCases) { status in
        Button {
          setStatus(status)
        } label: {
          Label(status.label, systemImage: status == task.status ? "checkmark" : status.symbol)
        }
        // Done and reopening are a manager's; a member moves their own task up to In Review.
        .disabled(status == task.status || !can.canChangeStatus(task, to: status))
      }
    }

    if can.canReschedule {
      Menu("Reschedule", systemImage: "calendar") {
        ForEach(TaskDuePreset.allCases) { preset in
          Button(preset.title, systemImage: preset.symbol) { reschedule(preset.date()) }
        }
        if task.dueAt != nil {
          Divider()
          Button("No date", systemImage: "calendar.badge.minus") { reschedule(nil) }
        }
      }
    }

    if let url = model.taskWebLink(task) {
      ShareLink(item: url, subject: Text(task.title)) {
        Label("Share link", systemImage: "square.and.arrow.up")
      }
    }

    if can.canDelete {
      Divider()
      Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = true }
    }
  }

  private func setStatus(_ status: TaskStatus) {
    if status == .done { doneTick += 1 } else { changeTick += 1 }
    Task {
      do {
        let updated = try await model.tasks.changeStatus(task, to: status)
        if status != .done, status != .todo || !task.isDone {
          model.confirm(tt("swipe.moved", ["title": task.title, "status": tt("status.\(status.rawValue)")]))
        }
        onChange?(.updated(updated))
      } catch {
        model.show(error)
      }
    }
  }

  private func reschedule(_ date: Date?) {
    changeTick += 1
    Task {
      do {
        let updated = try await model.tasks.reschedule(task, to: date)
        onChange?(.updated(updated))
        if let due = updated.dueAt {
          model.confirm(String(localized: "Moved to \(due.relativeDue)."))
        } else {
          model.confirm(String(localized: "Due date cleared."))
        }
      } catch {
        model.show(error)
      }
    }
  }

  private func trash() {
    deleteTick += 1
    Task {
      do {
        try await model.tasks.trash(task)
        onChange?(.removed(task))
        model.confirm(String(localized: "Task deleted."))
      } catch {
        model.show(error)
      }
    }
  }
}
