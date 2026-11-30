import MahamKit
import SwiftUI

// The pieces Maham Tasks' pages share, drawn as the website draws them
// (maham-tasks/src/components/tasks/task-meta.tsx, task-table.tsx): the
// status badge, the priority bars, the due date, and a task's card.

/// Dates as the website writes them (`formatDateTime`, `relativeDay`), in
/// the phone's time zone: "29 Nov, 2:00 PM", the year only when it isn't this one.
@MainActor
enum TasksWhen {
  static var locale: Locale {
    Locale(identifier: LanguageStore.shared.isArabic ? "ar-AE@numbers=latn" : "en-AE")
  }

  static func dateTime(_ date: Date, now: Date = Date()) -> String {
    let calendar = Calendar.current
    var style = Date.FormatStyle(locale: locale).day().month(.abbreviated).hour().minute()
    if calendar.component(.year, from: date) != calendar.component(.year, from: now) { style = style.year() }
    return date.formatted(style)
  }

  /// "29 Nov".
  static func day(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated))
  }

  /// A calendar day ("2026-11-29", a milestone's) as "29 Nov", or "Sun, 29 Nov":
  /// read in UTC, so it is the same day wherever the iPhone is.
  static func calendarDay(_ day: String, weekday: Bool = false) -> String {
    var style = Date.FormatStyle(locale: locale, timeZone: TimeZone(identifier: "UTC")!).day().month(.abbreviated)
    if weekday { style = style.weekday(.abbreviated) }
    return TasksTimeline.noon(day).formatted(style)
  }

  /// A timeline tick: "29 Nov" week by week, "Dec" month by month.
  static func tickLabel(_ day: String, monthly: Bool) -> String {
    let base = Date.FormatStyle(locale: locale, timeZone: TimeZone(identifier: "UTC")!)
    return TasksTimeline.noon(day).formatted(monthly ? base.month(.abbreviated) : base.day().month(.abbreviated))
  }

  /// "Saturday, 29 November".
  static func longDay(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(locale: locale).weekday(.wide).day().month(.wide))
  }

  /// `relativeDay`: today, tomorrow, yesterday, in 3 days, 2 days ago.
  static func relative(_ date: Date, now: Date = Date()) -> String {
    let calendar = Calendar.current
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    switch days {
    case 0: return tt("rel.today")
    case 1: return tt("rel.tomorrow")
    case -1: return tt("rel.yesterday")
    default: return days > 0 ? ttn("rel.inDays", days) : ttn("rel.daysAgo", -days)
    }
  }

  /// `isOverdue`: due and not done.
  static func overdue(_ task: TaskItem, now: Date = Date()) -> Bool {
    guard let due = task.dueAt, task.status != .done else { return false }
    return due < now
  }

  /// `isDueToday` in the phone's time zone.
  static func dueToday(_ task: TaskItem, now: Date = Date()) -> Bool {
    guard let due = task.dueAt else { return false }
    return Calendar.current.isDate(due, inSameDayAs: now)
  }
}

/// `StatusBadge`: Maham One's badge colours, grey to do, blue in progress,
/// violet in review, green done.
struct TasksStatusBadge: View {
  let status: TaskStatus

  var body: some View {
    Badge(tt("status.\(status.rawValue)"), tone: tone)
  }

  private var tone: StatusTone {
    switch status {
    case .todo: .gray
    case .inProgress: .blue
    case .inReview: .violet
    case .done: .green
    }
  }
}

/// `PriorityIndicator`: four bars filled up to the priority, amber when urgent.
struct TasksPriorityBars: View {
  let priority: TaskPriority
  var showsLabel = false
  @Environment(\.palette) private var palette

  private var weight: Int {
    switch priority {
    case .low: 1
    case .medium: 2
    case .high: 3
    case .urgent: 4
    }
  }

  var body: some View {
    let urgent = priority == .urgent
    HStack(spacing: 6) {
      HStack(alignment: .bottom, spacing: 2) {
        ForEach(1...4, id: \.self) { bar in
          RoundedRectangle(cornerRadius: 1)
            .fill(bar <= weight ? (urgent ? palette[.amber(500)] : palette.primarySolid) : palette.slate(200))
            .frame(width: 2, height: CGFloat(4 + bar * 2))
        }
      }
      if showsLabel {
        Text(tt("priority.\(priority.rawValue)"))
          .font(.web(12, urgent ? .medium : .regular))
          .foregroundStyle(urgent ? palette[.amber(700)] : palette.slate(500))
      }
    }
    .accessibilityElement()
    .accessibilityLabel(Text(tt("meta.priorityTitle", ["label": tt("priority.\(priority.rawValue)")])))
  }
}

/// A task as a card on a phone (`task-table.tsx`): its title, where it
/// belongs, then the status, priority, due date and who has it. A tap opens it.
struct TasksTaskCard: View {
  let task: TaskItem
  /// Leave the status badge out (a list of that status already says it).
  var hidesStatus = false
  /// Choosing tasks (a manager's bulk actions): a tap ticks the card instead of opening it.
  var selection: Binding<Set<String>>?
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    // As it will be once a change kept offline is sent (`withPending`).
    let task = TasksOutbox.applied([self.task], model.tasks.outbox).first ?? self.task
    let waiting = model.tasks.waitingToSend.contains(task.id)
    let project = model.tasks.project(task.projectId)
    let people = model.tasks.assignees(of: task)
    let late = TasksWhen.overdue(task)
    let chosen = selection?.wrappedValue.contains(task.id) ?? false
    Button {
      if let selection {
        Haptics.play(.selection)
        if chosen { selection.wrappedValue.remove(task.id) } else { selection.wrappedValue.insert(task.id) }
      } else {
        Haptics.play(.tap)
        router.open(task)
      }
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          if selection != nil {
            IconView(chosen ? .checkSquare : .square, size: 18)
              .foregroundStyle(chosen ? palette.primary(600) : palette.slate(400))
              .accessibilityHidden(true)
          }
          Text(task.title)
            .font(.web(14, .medium))
            .foregroundStyle(task.status == .done ? palette.slate(500) : palette.slate(900))
            .strikethrough(task.status == .done)
            .multilineTextAlignment(.leading)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
          if !people.isEmpty {
            AvatarStack(people: Array(people.prefix(3)), size: 20)
          }
        }
        Text(project?.name ?? tt("common.general"))
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
          .lineLimit(1)
        let labels = task.labelIds.compactMap { model.tasks.label($0) }
        if !labels.isEmpty {
          FlowLayout(spacing: 4, lineSpacing: 4) {
            ForEach(labels) { label in TasksLabelPill(label: label) }
          }
        }
        FlowLayout(spacing: 8, lineSpacing: 6) {
          if !hidesStatus { TasksStatusBadge(status: task.status) }
          TasksPriorityBars(priority: task.priority, showsLabel: true)
          if let due = task.dueAt {
            HStack(spacing: 4) {
              IconView(.calendarDays, size: 12)
              Text(TasksWhen.dateTime(due))
            }
            .font(.web(12, late ? .medium : .regular))
            .foregroundStyle(late ? palette[.amber(700)] : palette.slate(500))
          }
          if task.repeatEvery != nil {
            IconView(.repeat, size: 12).foregroundStyle(palette.slate(400))
              .accessibilityLabel(Text(tt("task.repeats")))
          }
          // ChecklistProgressBadge: the steps done of all.
          if task.stepsTotal > 0 {
            HStack(spacing: 4) {
              IconView(.listChecks, size: 12)
              Text("\(task.stepsDone)/\(task.stepsTotal)")
            }
            .font(.web(12, tabular: true))
            .foregroundStyle(task.stepsDone == task.stepsTotal ? palette.slate(800) : palette.slate(500))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
              Text(tt("checklist.progress", ["done": String(task.stepsDone), "total": String(task.stepsTotal)])))
          }
          // WaitingBadge: it waits on open tasks.
          if task.waitingOn > 0 && task.status != .done {
            HStack(spacing: 4) {
              IconView(.hourglass, size: 12)
              Text(tt("dependency.waiting"))
            }
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(ttn("dependency.waitingOnCount", task.waitingOn)))
          }
          if waiting {
            Badge(tt("outbox.waiting"), tone: .amber)
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressedFill(radius: 0, color: .slate(50)))
    .background(chosen ? palette.primary(50) : Color.clear)
    .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
    .contextMenu { if selection == nil { TasksTaskMenu(task: task) } }
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }
}

/// A task's long-press menu, as its card's swipes on the website
/// (`swipeActionsFor`): on to the next step (Done for a manager), put off to
/// the next working day (a manager's), and Delete (a manager's).
struct TasksTaskMenu: View {
  let task: TaskItem
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router

  var body: some View {
    let can = model.tasks.can
    if let next = can.forward(task) {
      Button {
        Task { await move(to: next) }
      } label: {
        Label(next == .done ? tt("swipe.done") : next == .inProgress ? tt("swipe.start") : tt("swipe.review"), systemImage: "arrow.forward.circle")
      }
    }
    // "Move to" any status the person may (status-move-menu.tsx).
    let others = TaskStatus.allCases.filter { can.canChangeStatus(task, to: $0) }
    if !others.isEmpty {
      Menu {
        ForEach(others, id: \.self) { status in
          Button(tt("status.\(status.rawValue)")) { Task { await move(to: status) } }
        }
      } label: {
        Label(tt("task.moveTo"), systemImage: "arrow.left.arrow.right")
      }
    }
    // The due date's quick moves (reschedule-menu.tsx).
    if can.canPutOff(task) {
      Menu {
        let now = Date()
        ForEach(TasksQuickDate.options(includeToday: Calendar.current.component(.hour, from: now) < 17), id: \.self) {
          choice in
          Button(tt(choice.key)) {
            Task { await reschedule(to: choice.value(now: now, holidays: model.tasks.holidayDays)) }
          }
        }
        // A repeating task needs its date (`tasks_repeat_needs_due_check`).
        if task.dueAt != nil && task.repeatEvery == nil {
          Divider()
          Button(tt("resched.clear"), role: .destructive) { Task { await reschedule(to: nil) } }
        }
      } label: {
        Label(tt("resched.moveDueDate"), systemImage: "calendar")
      }
    }
    if can.canDelete {
      Button(role: .destructive) {
        Task { await delete() }
      } label: {
        Label(tt("common.delete"), systemImage: "trash")
      }
    }
  }

  /// On to `status`, with Undo (not when closing a repeating task: that
  /// already opened the next one).
  private func move(to status: TaskStatus) async {
    let before = (status: task.status, position: task.position)
    do {
      _ = try await model.tasks.setStatus(task, to: status)
      Haptics.play(status == .done ? .success : .change)
      let undo =
        status == .done && task.repeatEvery != nil
        ? nil
        : ToastAction(label: tt("common.undo")) {
          Task {
            do {
              _ = try await model.tasks.move(task, to: before.status, position: before.position)
              router.reload()
            } catch {
              model.show(error)
            }
          }
        }
      model.confirm(
        tt("swipe.moved", ["title": task.title, "status": tt("status.\(status.rawValue)")]), action: undo)
      router.reload()
    } catch {
      model.show(error)
    }
  }

  /// A new due date (or none), with Undo.
  private func reschedule(to when: Date?) async {
    let before = task.dueAt
    do {
      _ = try await model.tasks.reschedule(task, to: when)
      Haptics.play(.change)
      model.confirm(
        when.map { tt("resched.movedTo", ["when": TasksWhen.dateTime($0)]) } ?? tt("resched.cleared"),
        action: ToastAction(label: tt("common.undo")) {
          Task {
            do {
              _ = try await model.tasks.reschedule(task, to: before)
              router.reload()
            } catch {
              model.show(error)
            }
          }
        })
      router.reload()
    } catch {
      model.show(error)
    }
  }

  /// To the bin, no question asked, with Undo for ten seconds.
  private func delete() async {
    do {
      try await model.tasks.trash(task)
      Haptics.play(.warning)
      model.confirm(tt("task.deletedToast"), action: TasksUndoDelete.action(task, model: model, router: router))
      router.reload()
    } catch {
      model.show(error)
    }
  }
}

/// Undo for a task sent to the bin (`restore_task`).
@MainActor
enum TasksUndoDelete {
  static func action(_ task: TaskItem, model: AppModel, router: TasksRouter) -> ToastAction {
    ToastAction(label: tt("common.undo")) {
      Task {
        do {
          try await model.tasks.repository?.restore(task.id)
          model.confirm(tt("task.restored"))
          await model.tasks.refresh()
          router.reload()
        } catch {
          model.show(error)
        }
      }
    }
  }
}

/// A card of tasks with a heading and its count (`Section` of the Today
/// page): "— nothing" when empty, "See all" to the whole list.
struct TasksSectionCard: View {
  let title: String
  let tasks: [TaskItem]
  var empty: String?
  /// "See all": the page with the whole list.
  var seeAll: TasksPage?
  var amber = false
  var hidesStatus = false
  /// The board: its cards can be dragged to another status's list.
  var draggable = false
  /// The board: a card dropped on one of these takes its place (the dragged
  /// task's id, and the card it landed on).
  var onDropOnto: ((String, TaskItem) -> Void)?
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  /// The card a dragged one is over.
  @State private var over: String?

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text(title).font(.web(16, .semibold)).foregroundStyle(palette.slate(900))
        Text(tasks.isEmpty ? "— \(empty ?? "")" : String(tasks.count))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .lineLimit(1)
        Spacer(minLength: 0)
        if let seeAll, !tasks.isEmpty {
          WebButton(tt("card.seeAll"), variant: .ghost, size: .sm) { router.go(seeAll) }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      ForEach(tasks) { task in
        if draggable {
          TasksTaskCard(task: task, hidesStatus: hidesStatus)
            .draggable(task.id) {
              Text(task.title)
                .font(.web(14, .medium))
                .foregroundStyle(palette.slate(900))
                .lineLimit(2)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: 280, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
            }
            .overlay {
              if over == task.id {
                Rectangle().strokeBorder(palette.primary(400), lineWidth: 2).allowsHitTesting(false)
              }
            }
            .dropDestination(for: String.self) { ids, _ in
              over = nil
              guard let id = ids.first, id != task.id, let onDropOnto else { return false }
              onDropOnto(id, task)
              return true
            } isTargeted: { on in
              if on {
                over = task.id
              } else if over == task.id {
                over = nil
              }
            }
        } else {
          TasksTaskCard(task: task, hidesStatus: hidesStatus)
        }
      }
    }
    .background(amber && !tasks.isEmpty ? palette[.amber(50)] : palette.surface, in: shape)
    .overlay(shape.strokeBorder(amber && !tasks.isEmpty ? palette[.amber(200)] : palette.slate(200), lineWidth: 1))
    .clipShape(shape)
  }
}

/// A label on a task: its coloured dot and name.
struct TasksLabelPill: View {
  let label: TasksLabel
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 4) {
      Circle().fill(TasksLabelColour.color(label.colour)).frame(width: 6, height: 6)
      Text(label.name).font(.web(11, .medium)).foregroundStyle(palette.slate(700)).lineLimit(1)
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 2)
    .background(palette.slate(100), in: Capsule())
  }
}
