import MahamKit
import SwiftUI

/// A project laid out against the calendar (project-timeline.tsx): its
/// milestones, the work under each and how far along each one is.
///
/// Planners set the milestones here and put tasks under them from the task
/// itself. The chart shows what the search lets through; a milestone's
/// progress always counts all of its work.
struct TasksProjectTimeline: View {
  let projectId: String
  /// The tasks the search lets through.
  let tasks: [TaskItem]
  /// Every task of the project, for the progress.
  let allTasks: [TaskItem]
  let canPlan: Bool
  /// A milestone tapped on the chart: the page brings its card into view.
  let onShowMilestone: (String) -> Void
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  /// nil until read; `available` false on a database without milestones.
  @State private var milestones: [TasksMilestone]?
  @State private var available = true
  /// They could not be read (and weren't before): said, with Try again,
  /// rather than "No milestones yet" and Add milestone.
  @State private var failed = false
  @State private var offline = false
  @State private var adding = false

  /// A milestone's card on the page (the website's `milestone-<id>`), to scroll to.
  nonisolated static func cardId(_ id: String) -> String { "milestone-\(id)" }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if !available {
        Text(tt("milestone.notYet"))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous).strokeBorder(palette.slate(200)))
      }
      if failed {
        WebEmptyState(
          icon: offline ? .wifiOff : .triangleAlert, title: offline ? tt("offline.heading") : tt("error.title"),
          description: offline ? tt("offline.body") : tt("error.body")
        ) {
          WebButton(tt("error.retry"), variant: .outline) {
            failed = false
            Task { await load() }
          }
        }
        .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
      } else {
        milestonesView
      }
    }
    .task(id: "\(projectId)-\(router.reloadTick)") { await load() }
  }

  /// Add milestone, the chart, the milestones' cards and the work under none.
  @ViewBuilder private var milestonesView: some View {
    if available && canPlan {
      if adding {
        TasksMilestoneForm(projectId: projectId, milestone: nil) { changed in
          adding = false
          if changed { Task { await load() } }
        }
      } else {
        HStack {
          Spacer(minLength: 0)
          WebButton(tt("milestone.add"), icon: .flag, variant: .outline, size: .sm) { adding = true }
        }
      }
    }
    let list = milestones ?? []
    let layout = TasksTimeline.layout(milestones: list, tasks: tasks)
    if !layout.lanes.isEmpty {
      TasksTimelineChart(layout: layout, onShowMilestone: onShowMilestone)
    }
    if milestones == nil && available {
      Spinner().frame(maxWidth: .infinity).padding(.vertical, 24)
    } else if available && list.isEmpty {
      WebEmptyState(
        icon: .flag, title: tt("milestone.emptyTitle"),
        description: canPlan ? tt("milestone.emptyPlanner") : tt("milestone.emptyMember")
      ) { EmptyView() }
    }
    if !list.isEmpty {
      VStack(alignment: .leading, spacing: 12) {
        ForEach(TasksTimeline.sorted(list)) { milestone in
          TasksMilestoneCard(
            projectId: projectId, milestone: milestone,
            tasks: TasksTimeline.ordered(tasks.filter { $0.milestoneId == milestone.id }),
            progress: TasksTimeline.progress(milestone.id, tasks: allTasks),
            canPlan: canPlan
          ) {
            Task { await load() }
          }
          .id(Self.cardId(milestone.id))
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel(Text(tt("milestone.listLabel")))
      let loose = TasksTimeline.loose(tasks, milestones: list)
      if !loose.isEmpty { looseBox(loose) }
    }
  }

  /// "Not under a milestone": open work that counts towards none.
  private func looseBox(_ loose: [TaskItem]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text(tt("timeline.loose")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
        Text(String(loose.count)).font(.web(12, .medium, tabular: true)).foregroundStyle(palette.slate(500))
      }
      Text(canPlan ? tt("timeline.looseHintPlanner") : tt("timeline.looseHint"))
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
      TasksTimelineRows(tasks: loose)
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
  }

  private func load() async {
    #if DEBUG
      if PreviewMode.isOn {
        milestones = PreviewData.milestones(projectId: projectId, language: LanguageStore.shared.isArabic ? .ar : .en)
        return
      }
    #endif
    guard let repo = model.tasks.repository else {
      milestones = []
      return
    }
    do {
      if let found = try await repo.milestones(projectId: projectId) {
        milestones = found
        available = true
      } else {
        milestones = []
        available = false
      }
      failed = false
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      // Not read: said, never "none yet" with Add milestone. Ones read before stay.
      if milestones == nil {
        offline = (error as? MahamError) == .offline
        failed = true
      }
    }
  }
}

// MARK: The chart

/// The milestones on one time axis, with the dated work under each
/// (timeline-chart.tsx): a lane per milestone, a soft bar from its earliest
/// task to its date, a dot where each task falls due, the milestone at the
/// end. It reads in the page's direction; the cards below say it all again
/// in words.
struct TasksTimelineChart: View {
  let layout: TasksTimeline.Layout
  /// A milestone's mark tapped: its card is shown (timeline-chart.tsx's `onShowMilestone`).
  var onShowMilestone: (String) -> Void = { _ in }
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @Environment(\.layoutDirection) private var direction

  private static let weekWidth: CGFloat = 68
  private static let monthWidth: CGFloat = 104
  private static let laneHeight: CGFloat = 32
  private static let labelHeight: CGFloat = 18
  private static let laneGap: CGFloat = 12
  private static let tickHeight: CGFloat = 28

  private var minWidth: CGFloat {
    layout.grain == .week
      ? CGFloat(layout.days) / 7 * Self.weekWidth
      : CGFloat(layout.days) / 30.4 * Self.monthWidth
  }

  private var chartHeight: CGFloat {
    Self.tickHeight
      + CGFloat(layout.lanes.count) * (Self.labelHeight + 4 + Self.laneHeight)
      + CGFloat(max(0, layout.lanes.count - 1)) * Self.laneGap
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 2) {
        Text(tt("timeline.title")).font(.web(16, .semibold)).foregroundStyle(palette.slate(900))
        Text(
          tt(
            "timeline.range",
            ["from": TasksWhen.calendarDay(layout.first, weekday: true), "to": TasksWhen.calendarDay(layout.last, weekday: true)])
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
      }
      FlowLayout(spacing: 16, lineSpacing: 6) {
        legend(Circle().fill(palette.primarySolid).frame(width: 12, height: 12), tt("timeline.legendMilestone"))
        legend(Circle().fill(palette.primary(400)).frame(width: 10, height: 10), tt("timeline.legendTask"))
        legend(Circle().fill(palette[.amber(500)]).frame(width: 10, height: 10), tt("timeline.legendLate"))
      }
      GeometryReader { proxy in
        let width = max(proxy.size.width, minWidth)
        ScrollView(.horizontal, showsIndicators: true) {
          plot(width: width)
            .frame(width: width, height: chartHeight, alignment: .topLeading)
        }
        // Open on today rather than on the far past.
        .defaultScrollAnchor(UnitPoint(x: anchor(layout.today - (layout.grain == .week ? 0.05 : 0.08)), y: 0))
        .environment(\.layoutDirection, .leftToRight)
        // Each lane's name, held at the start edge while the chart scrolls
        // under it (`sticky start-0`): over the plot, not in it.
        .overlay(alignment: .topLeading) {
          laneNames(width: min(proxy.size.width, 260))
        }
      }
      .frame(height: chartHeight + 8)
    }
    .padding(16)
    .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(tt("timeline.title")))
  }

  /// A fraction of the range as a fraction across, in the page's direction
  /// (the plot itself is laid out left to right).
  private func anchor(_ fraction: Double) -> Double {
    let clamped = min(1, max(0, fraction))
    return direction == .rightToLeft ? 1 - clamped : clamped
  }

  private func legend(_ swatch: some View, _ label: String) -> some View {
    HStack(spacing: 6) {
      swatch
      Text(label).font(.web(12)).foregroundStyle(palette.slate(500))
    }
  }

  private func plot(width: CGFloat) -> some View {
    func x(_ fraction: Double) -> CGFloat { CGFloat(anchor(fraction)) * width }
    let rtl = direction == .rightToLeft
    return ZStack(alignment: .topLeading) {
      // Today: a soft column the height of the chart.
      Capsule()
        .fill(palette.primarySolid.opacity(0.07))
        .frame(width: 28, height: chartHeight)
        .offset(x: x(layout.today) - 14)
      // The ticks, leaving out any the Today pill would cover.
      ForEach(layout.ticks, id: \.day) { tick in
        let gap = (rtl ? -1 : 1) * (x(tick.at) - x(layout.today))
        if !(gap > -66 && gap < 28) {
          Text(TasksWhen.tickLabel(tick.day, monthly: layout.grain == .month))
            .font(.web(11, tabular: true))
            .foregroundStyle(palette.slate(500))
            .fixedSize()
            .frame(width: 80, alignment: rtl ? .trailing : .leading)
            .offset(x: rtl ? x(tick.at) - 80 : x(tick.at), y: 4)
        }
      }
      Text(tt("timeline.today"))
        .font(.web(11, .semibold))
        .foregroundStyle(palette.onPrimary)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(palette.primarySolid, in: Capsule())
        .fixedSize()
        .frame(width: 80)
        .offset(x: x(layout.today) - 40)
      ForEach(Array(layout.lanes.enumerated()), id: \.offset) { index, lane in
        laneView(lane, width: width)
          .offset(y: Self.tickHeight + CGFloat(index) * (Self.labelHeight + 4 + Self.laneHeight + Self.laneGap))
      }
    }
  }

  /// The lanes' names, in the page's direction at its start edge, each over
  /// its lane's bar: outside the scrolled plot, so they stay put.
  private func laneNames(width: CGFloat) -> some View {
    ZStack(alignment: .topLeading) {
      ForEach(Array(layout.lanes.enumerated()), id: \.offset) { index, lane in
        laneName(lane)
          .frame(maxWidth: width, alignment: .leading)
          .offset(y: Self.tickHeight + CGFloat(index) * (Self.labelHeight + 4 + Self.laneHeight + Self.laneGap))
      }
    }
    // Drags go through to the chart beneath.
    .allowsHitTesting(false)
  }

  private func laneName(_ lane: TasksTimeline.Lane) -> some View {
    let late = lane.state == .late
    return HStack(spacing: 6) {
      Text(lane.milestone?.title ?? tt("timeline.loose"))
        .font(.web(12, .medium))
        .foregroundStyle(palette.slate(700))
        .lineLimit(1)
      if let milestone = lane.milestone {
        Text(TasksWhen.calendarDay(milestone.dueOn, weekday: true))
          .font(.web(12, late ? .semibold : .regular, tabular: true))
          .foregroundStyle(late ? palette[.amber(700)] : palette.slate(500))
          .fixedSize()
      }
    }
  }

  private func laneView(_ lane: TasksTimeline.Lane, width: CGFloat) -> some View {
    func x(_ fraction: Double) -> CGFloat { CGFloat(anchor(fraction)) * width }
    // Its name is drawn over the chart (`laneNames`), in the room left above the bar.
    return ZStack(alignment: .leading) {
      Capsule().fill(palette.slate(100).opacity(0.7)).frame(width: width, height: Self.laneHeight)
      let from = min(x(lane.from), x(lane.to))
      let span = abs(x(lane.to) - x(lane.from))
      if span > 0 {
        Capsule()
          .fill(lane.milestone == nil ? palette.slate(200).opacity(0.7) : palette.slate(300).opacity(0.7))
          .frame(width: span, height: 10)
          .offset(x: from)
      }
      ForEach(lane.points, id: \.task.id) { point in
        dot(point).offset(x: x(point.at) - 14)
      }
      if let milestone = lane.milestone {
        marker(milestone, state: lane.state).offset(x: x(lane.to) - 16)
      }
    }
    .frame(width: width, height: Self.laneHeight, alignment: .leading)
    .offset(y: Self.labelHeight + 4)
  }

  private func dot(_ point: TasksTimeline.Point) -> some View {
    let task = point.task
    let done = task.status == .done
    let due = task.dueAt.map { TasksWhen.dateTime($0) } ?? ""
    return Button {
      Haptics.play(.open)
      router.open(task)
    } label: {
      Circle()
        .fill(point.overdue ? palette[.amber(500)] : done ? palette.primary(200) : palette.primary(400))
        .frame(width: 10, height: 10)
        .overlay(Circle().strokeBorder(palette.surface, lineWidth: 2).padding(-2))
        .frame(width: 28, height: 28)
        .contentShape(Circle())
    }
    .buttonStyle(PressedScale())
    .accessibilityLabel(
      Text(
        tt(
          point.overdue ? "timeline.taskLate" : done ? "timeline.taskDone" : "timeline.taskDue",
          ["title": task.title, "date": due])))
  }

  private func marker(_ milestone: TasksMilestone, state: TasksMilestoneState?) -> some View {
    let late = state == .late
    let reached = state == .reached
    let date = TasksWhen.calendarDay(milestone.dueOn, weekday: true)
    return Button {
      Haptics.play(.tap)
      onShowMilestone(milestone.id)
    } label: {
      ZStack {
        Circle()
          .fill((late ? palette[.amber(500)] : palette.primary(500)).opacity(0.2))
          .frame(width: 24, height: 24)
        Circle()
          .fill(late ? palette[.amber(500)] : palette.primarySolid)
          .frame(width: 16, height: 16)
        if reached {
          IconView(.check, size: 10).foregroundStyle(palette.onPrimary)
        }
      }
      .frame(width: 32, height: 32)
      .contentShape(Circle())
    }
    .buttonStyle(PressedScale())
    .accessibilityLabel(
      Text(
        tt(
          reached ? "timeline.milestoneReached" : late ? "timeline.milestoneLate" : "timeline.milestoneDue",
          ["title": milestone.title, "date": date])))
  }
}

// MARK: A milestone

/// A milestone's card (MilestoneCard): its date and where it stands, what
/// is done of the work under it, the tasks, and a planner's actions.
struct TasksMilestoneCard: View {
  let projectId: String
  let milestone: TasksMilestone
  let tasks: [TaskItem]
  let progress: (done: Int, total: Int)
  let canPlan: Bool
  let onChange: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var editing = false
  @State private var busy = false
  @State private var confirm: AwConfirm?

  var body: some View {
    let standing = TasksTimeline.state(of: milestone, today: TasksTimeline.officeDay(Date()))
    let state = standing.state
    let daysLeft = standing.daysLeft
    let share = progress.total == 0 ? 0 : Double(progress.done) / Double(progress.total)
    VStack(alignment: .leading, spacing: 12) {
      if editing {
        TasksMilestoneForm(projectId: projectId, milestone: milestone) { changed in
          editing = false
          if changed { onChange() }
        }
      } else {
        HStack(alignment: .top, spacing: 12) {
          IconView(state == .reached ? .check : .flag, size: 16)
            .foregroundStyle(
              state == .late ? palette[.amber(700)] : state == .reached ? palette.onPrimary : palette.primary(600)
            )
            .frame(width: 36, height: 36)
            .background(
              state == .late ? palette[.amber(50)] : state == .reached ? palette.primarySolid : palette.primary(50),
              in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 4) {
            Text(milestone.title).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
            FlowLayout(spacing: 8, lineSpacing: 4) {
              Text(TasksWhen.calendarDay(milestone.dueOn, weekday: true))
                .font(.web(12, tabular: true))
                .foregroundStyle(palette.slate(500))
              switch state {
              case .late:
                HStack(spacing: 4) {
                  IconView(.clock, size: 12)
                  Text(ttn("milestone.daysLate", -daysLeft))
                }
                .font(.web(12, .medium))
                .foregroundStyle(palette[.amber(700)])
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(palette[.amber(50)], in: Capsule())
                .overlay(Capsule().strokeBorder(palette[.amber(200)]))
              case .reached:
                Text(tt("milestone.reached")).font(.web(12, .medium)).foregroundStyle(palette.primary(700))
              case .due:
                Text(daysLeft == 0 ? tt("milestone.dueToday") : ttn("milestone.daysLeft", daysLeft))
                  .font(.web(12))
                  .foregroundStyle(palette.slate(500))
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          if canPlan {
            HStack(spacing: 2) {
              if state != .reached {
                WebButton(
                  icon: .check, label: tt("milestone.markReachedNamed", ["title": milestone.title]),
                  variant: .outline, size: .iconSmall, loading: busy
                ) { Task { await reach(true) } }
              }
              menu(state)
            }
          }
        }
      }
      VStack(alignment: .leading, spacing: 6) {
        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            Capsule().fill(palette.slate(100))
            Capsule().fill(palette.primarySolid).frame(width: proxy.size.width * share)
          }
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel(
          Text(
            tt(
              "milestone.progressLabel",
              ["title": milestone.title, "done": String(progress.done), "total": String(progress.total)])))
        Text(
          progress.total == 0
            ? tt("milestone.noTasks")
            : tt("milestone.progress", ["done": String(progress.done), "total": String(progress.total)])
        )
        .font(.web(12, tabular: true))
        .foregroundStyle(palette.slate(500))
      }
      if !tasks.isEmpty { TasksTimelineRows(tasks: tasks) }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
    .awConfirm($confirm)
  }

  private func menu(_ state: TasksMilestoneState) -> some View {
    Menu {
      Button {
        router.create(in: projectId, milestone: milestone.id)
      } label: {
        Label(tt("milestone.addTask"), systemImage: "plus")
      }
      Button {
        editing = true
      } label: {
        Label(tt("milestone.editShort"), systemImage: "pencil")
      }
      if state == .reached {
        Button {
          Task { await reach(false) }
        } label: {
          Label(tt("milestone.reopen"), systemImage: "arrow.uturn.backward")
        }
      }
      Divider()
      Button(role: .destructive) {
        confirm = AwConfirm(
          title: tt("milestone.deleteTitle"), description: tt("milestone.deleteBody", ["title": milestone.title]),
          confirmLabel: tt("milestone.delete"), cancelLabel: tt("common.cancel"), danger: true
        ) { Task { await remove() } }
      } label: {
        Label(tt("milestone.delete"), systemImage: "trash")
      }
    } label: {
      IconView(.moreHorizontal, size: 16)
        .foregroundStyle(palette.slate(600))
        .frame(width: 36, height: 36)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
    .accessibilityLabel(Text(tt("milestone.actions", ["title": milestone.title])))
  }

  private func reach(_ reached: Bool) async {
    guard let repo = model.tasks.repository, !busy else { return }
    busy = true
    defer { busy = false }
    do {
      try await repo.setMilestoneReached(milestone.id, reached: reached)
      if reached {
        Haptics.play(.success)
        model.confirm(tt("milestone.reachedToast", ["title": milestone.title]))
      }
      onChange()
    } catch {
      model.show(error)
    }
  }

  private func remove() async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.deleteMilestone(milestone.id)
      Haptics.play(.warning)
      onChange()
      router.reload()
    } catch {
      model.show(error)
    }
  }
}

/// Adding a milestone, or renaming and re-dating one (MilestoneForm).
struct TasksMilestoneForm: View {
  let projectId: String
  let milestone: TasksMilestone?
  /// Closed; true when something was saved.
  let onDone: (Bool) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var title: String
  @State private var dueOn: String
  @State private var saving = false

  init(projectId: String, milestone: TasksMilestone?, onDone: @escaping (Bool) -> Void) {
    self.projectId = projectId
    self.milestone = milestone
    self.onDone = onDone
    _title = State(initialValue: milestone?.title ?? "")
    _dueOn = State(initialValue: milestone?.dueOn ?? "")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Field(tt("milestone.name")) {
        TextInput(text: $title, placeholder: tt("milestone.titlePlaceholder"), submitLabel: .done)
      }
      Field(tt("milestone.date")) {
        DateField(value: $dueOn)
      }
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        WebButton(tt("common.cancel"), variant: .ghost, size: .sm) { onDone(false) }
        WebButton(
          milestone == nil ? tt("milestone.addShort") : tt("common.save"), icon: .check, size: .sm, loading: saving
        ) { Task { await save() } }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous).strokeBorder(palette.slate(200)))
    .onChange(of: title) { _, next in
      if next.utf16.count > 120 { title = TasksNoteLimits.clip(next, to: 120) }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(milestone.map { tt("milestone.edit", ["title": $0.title]) } ?? tt("milestone.add")))
  }

  private func save() async {
    guard let repo = model.tasks.repository, !saving else { return }
    saving = true
    defer { saving = false }
    do {
      if let milestone {
        try await repo.updateMilestone(milestone.id, title: title, dueOn: dueOn)
      } else {
        try await repo.createMilestone(projectId: projectId, title: title, dueOn: dueOn)
        model.confirm(tt("milestone.added", ["title": title.trimmingCharacters(in: .whitespacesAndNewlines)]))
      }
      Haptics.play(.success)
      onDone(true)
    } catch {
      model.show(error)
    }
  }
}

/// A milestone's tasks (TaskRows): white rows with an edge, each opening its task.
struct TasksTimelineRows: View {
  let tasks: [TaskItem]
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(spacing: 4) {
      ForEach(tasks) { task in
        Button {
          Haptics.play(.tap)
          router.open(task)
        } label: {
          HStack(spacing: 8) {
            Text(task.title)
              .font(.web(14))
              .foregroundStyle(task.status == .done ? palette.slate(500) : palette.slate(800))
              .strikethrough(task.status == .done)
              .lineLimit(1)
              .frame(maxWidth: .infinity, alignment: .leading)
            TasksStatusBadge(status: task.status)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 8)
          .frame(minHeight: 44)
          .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous).strokeBorder(palette.slate(200)))
          .contentShape(Rectangle())
        }
        .buttonStyle(PressedScale())
        .contextMenu { TasksTaskMenu(task: task) }
      }
    }
  }
}
