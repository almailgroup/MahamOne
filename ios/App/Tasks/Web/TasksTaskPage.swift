import MahamKit
import SwiftUI

/// A task, opened over the page, or a new one (task-dialog.tsx): its form for
/// a manager (and for any new task), the read-only view with the status for
/// a member; then its steps, its follow-up, and the comments and activity.
struct TasksTaskPage: View {
  let task: TaskItem?
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @Environment(\.scenePhase) private var scenePhase
  @State private var current: TaskItem?
  @State private var draft: TaskDraft
  /// The comments' live channel was joined before: joined again (after the
  /// app was away, or the socket dropped), what was missed is read.
  @State private var commentsJoinedBefore = false
  @State private var saving = false
  @State private var problem: String?
  @State private var steps: [ChecklistItem] = []
  @State private var comments: [TaskComment] = []
  @State private var activity: [TasksActivity]?
  /// Whether the steps, the comments or the activity could not be read: said,
  /// rather than "none" on a task that may have twenty (comment-thread.tsx's
  /// `loadFailed`), which invites somebody to add again what is already there.
  @State private var stepsFailed = false
  @State private var commentsFailed = false
  @State private var activityFailed = false
  @State private var tab = 0
  @State private var stepText = ""
  @State private var commentText = ""
  @State private var sendingComment = false
  @State private var followEditing = false
  /// Empty until a day is picked (`useState(toLocalInput(task.follow_up_at))`).
  @State private var followAt: Date?
  @State private var followNote = ""
  @State private var assigning = false
  @State private var templates: [TasksTemplate] = []
  /// Reactions on the comments, by comment.
  @State private var reactions: [String: [TasksReactions.Row]] = [:]
  @State private var templateId = ""
  @State private var namingLabel = false
  @State private var newLabelName = ""
  /// The project's milestones, for a manager to put the task under one.
  @State private var milestones: [TasksMilestone] = []
  /// The milestone chosen ("" for none).
  @State private var milestoneId: String

  init(
    task: TaskItem?, projectId: String? = nil, status: TaskStatus = .todo, milestoneId: String? = nil,
    title: String = "", due: Date? = nil
  ) {
    self.task = task
    _current = State(initialValue: task)
    var draft = task.map { TaskDraft($0) } ?? TaskDraft(title: title, status: status, dueAt: due, projectId: projectId)
    // Added under a milestone on the timeline: it goes under it.
    if task == nil, let milestoneId { draft.milestone = .set(milestoneId) }
    _draft = State(initialValue: draft)
    _milestoneId = State(initialValue: task?.milestoneId ?? milestoneId ?? "")
  }

  private var can: TasksPermissions { model.tasks.can }
  /// The form: a manager's, or anyone's new task.
  private var editable: Bool { task == nil || can.canEditDetails }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          header
          if editable { form } else if let current { readOnly(current) }
          if let current {
            stepsPanel(current)
            TasksWaitingPanel(task: current)
            followUpPanel(current)
            threads(current)
          }
        }
        .padding(20)
      }
      .scrollDismissesKeyboard(.interactively)
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(task == nil ? tt("palette.newTask") : tt("task.title"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(editable ? tt("common.cancel") : tt("common.close")) { dismiss() }
        }
        moreItem
        if editable { saveItem }
      }
    }
    .task { await loadThreads() }
    // Live (comment-thread.tsx's channel): comments as teammates add or remove
    // them. Put down in the background, as the shell's channels are.
    .task(id: scenePhase != .background ? current?.id : nil) {
      guard scenePhase != .background, let taskId = current?.id, let live = model.tasks.live() else { return }
      let filter = "task_id=eq.\(taskId)"
      let events = await live.subscribe(
        "comments:\(taskId)",
        tables: [
          RealtimeTable("comments", event: "INSERT", filter: filter),
          RealtimeTable("comments", event: "DELETE", filter: filter),
          // The history, live as each line is written (task-activity-feed.tsx):
          // a status or follow-up changed here or elsewhere shows at once.
          RealtimeTable("task_activity", event: "INSERT", filter: filter),
        ])
      for await event in events {
        if case .subscribed = event {
          // Joined again: what was added, removed or done meanwhile.
          if commentsJoinedBefore {
            await reloadComments(taskId)
            activity = nil
          }
          commentsJoinedBefore = true
          continue
        }
        guard case .change(let change) = event else { continue }
        if change.table == "task_activity" {
          activity = nil
          continue
        }
        if change.type == "DELETE", let gone = change.id {
          comments.removeAll { $0.id == gone }
        } else {
          await reloadComments(taskId)
        }
        activity = nil
      }
    }
    .sheet(isPresented: $assigning) { assigneePicker }
    .alert(tt("label.newName"), isPresented: $namingLabel) {
      TextField(tt("label.namePlaceholder"), text: $newLabelName)
      Button(tt("label.add")) { Task { await makeLabel() } }
      Button(tt("common.cancel"), role: .cancel) {}
    }
  }

  // MARK: Header

  private var header: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(
        task == nil
          ? tt("task.addToProject")
          : can.canEditDetails ? tt("task.updateDetails") : tt("task.updateProgress")
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
      if let current {
        let creator = current.createdBy.flatMap { model.tasks.profile($0) }
        Text(
          [
            "\(tt("meta.createdBy")) \(creator?.displayName ?? tt("meta.removedAccount"))",
            current.createdAt.map { TasksWhen.dateTime($0) },
          ].compactMap { $0 }.joined(separator: " · ")
        )
        .font(.web(12))
        .foregroundStyle(palette.slate(400))
      }
    }
  }

  // MARK: The form

  private var form: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let problem {
        Text(problem)
          .font(.web(13, .medium))
          .foregroundStyle(palette[.red(700)])
          .padding(12)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(palette[.red(50)], in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
      }
      if task == nil && !templates.isEmpty {
        Field(tt("template.startFrom")) {
          VStack(alignment: .leading, spacing: 6) {
            Select(
              selection: Binding(get: { templateId }, set: { apply(template: $0) }),
              options: [SelectOption("", tt("template.blank"))] + templates.map { SelectOption($0.id, $0.name) })
            if !draft.steps.isEmpty {
              Text(ttn("template.bringsSteps", draft.steps.count)).font(.web(12)).foregroundStyle(palette.slate(500))
            }
          }
        }
      }
      Field(tt("task.fieldTitle")) {
        TextInput(text: $draft.title, placeholder: tt("task.titlePlaceholder"))
      }
      Field(tt("task.description")) {
        TextField(tt("task.descriptionPlaceholder"), text: $draft.description, axis: .vertical)
          .font(.web(15))
          .lineLimit(3...12)
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .modifier(InputChrome(focused: false))
      }
      HStack(alignment: .top, spacing: 12) {
        Field(tt("sort.status")) {
          Select(
            selection: $draft.status,
            options: TaskStatus.allCases.filter { $0 != .done || can.canComplete }.map {
              SelectOption($0, tt("status.\($0.rawValue)"))
            })
        }
        Field(tt("sort.priority")) {
          Select(
            selection: $draft.priority,
            options: TaskPriority.allCases.map { SelectOption($0, tt("priority.\($0.rawValue)")) })
        }
      }
      if !can.canComplete {
        Text(tt("task.reviewHint")).font(.web(12)).foregroundStyle(palette.slate(500))
      }
      dueField
      repeatField
      assigneesField
      if can.manages { labelsField }
      if can.canEditDetails && !offeredMilestones.isEmpty { milestoneField }
    }
  }

  /// Reached milestones are history: not offered, unless it is this task's.
  private var offeredMilestones: [TasksMilestone] {
    milestones.filter { $0.doneAt == nil || $0.id == milestoneId }
  }

  private var milestoneField: some View {
    Field(tt("milestone.field")) {
      Select(
        selection: Binding(
          get: { milestoneId },
          set: {
            milestoneId = $0
            draft.milestone = .set($0.isEmpty ? nil : $0)
          }),
        options: [SelectOption("", tt("milestone.none"))]
          + offeredMilestones.map {
            SelectOption($0.id, tt("milestone.option", ["title": $0.title, "date": TasksWhen.calendarDay($0.dueOn)]))
          })
    }
  }

  private var dueField: some View {
    Field(tt("task.dueDateTime")) {
      VStack(alignment: .leading, spacing: 8) {
        // Always there, as the website's date-and-time input is: any day and
        // hour, picked straight away, on a task with no date too. With none it
        // opens on the next working day at 17:00 (the end of the working day,
        // as the quick dates), dimmed, and sets nothing until one is picked.
        // One picker either way, so a pick does not close it under the finger.
        HStack(spacing: 8) {
          DatePicker(
            tt("task.dueDateTime"),
            selection: Binding(
              get: { draft.dueAt ?? TasksQuickDate.nextWorkingDay.value(holidays: model.tasks.holidayDays) },
              set: { draft.dueAt = $0 }),
            displayedComponents: [.date, .hourAndMinute]
          )
          .labelsHidden()
          .datePickerStyle(.compact)
          .opacity(draft.dueAt == nil ? 0.5 : 1)
          if draft.dueAt == nil {
            Text(tt("resched.noDueDate")).font(.web(13)).foregroundStyle(palette.slate(500))
          }
          Spacer(minLength: 0)
        }
        if can.canReschedule {
          FlowLayout(spacing: 6, lineSpacing: 6) {
            // "Later today" whatever the hour, as the website's quick dates
            // offer it (`quickDateOptions`: 17:00 today; only a follow-up goes without).
            ForEach(TasksQuickDate.options(includeToday: true), id: \.self) { choice in
              chip(tt(choice.key)) {
                draft.dueAt = choice.value(holidays: model.tasks.holidayDays)
              }
            }
            chip(tt("task.noDate"), active: draft.dueAt == nil) { draft.dueAt = nil }
          }
          .accessibilityLabel(Text(tt("task.quickDates")))
        } else if draft.dueAt == nil {
          chip(tt("quick.nextWorkingDay")) {
            draft.dueAt = TasksQuickDate.nextWorkingDay.value(holidays: model.tasks.holidayDays)
          }
        }
      }
    }
  }

  private var repeatField: some View {
    Field(tt("task.repeats")) {
      VStack(alignment: .leading, spacing: 8) {
        Select(
          selection: Binding(get: { draft.repeatEvery?.rawValue ?? "" }, set: { draft.repeatEvery = RepeatUnit(rawValue: $0) }),
          options: [SelectOption("", tt("task.repeatNever"))]
            + RepeatUnit.allCases.map { SelectOption($0.rawValue, tt("task.repeat.\($0.rawValue)")) })
        if let unit = draft.repeatEvery {
          HStack(spacing: 8) {
            Text(tt("task.repeatEveryN")).font(.web(14)).foregroundStyle(palette.slate(700))
            Stepper(value: $draft.repeatInterval, in: 1...365) {
              Text("\(draft.repeatInterval) \(tt("task.repeatUnit.\(unit.rawValue)"))")
                .font(.web(14, .medium, tabular: true))
                .foregroundStyle(palette.slate(900))
            }
            .stepHaptic(draft.repeatInterval)
          }
          Text(tt("task.repeatHint")).font(.web(12)).foregroundStyle(palette.slate(500))
        }
      }
    }
  }

  private var assigneesField: some View {
    Field(tt("table.assignees")) {
      FlowLayout(spacing: 6, lineSpacing: 6) {
        ForEach(draft.assigneeIds, id: \.self) { id in
          let person = model.tasks.profile(id)
          HStack(spacing: 6) {
            if let person { AvatarView(profile: person, size: 20) }
            Text(person?.displayName ?? "—").font(.web(13, .medium)).foregroundStyle(palette.slate(800))
            Button {
              draft.assigneeIds.removeAll { $0 == id }
            } label: {
              IconView(.x, size: 12).foregroundStyle(palette.slate(500)).frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(tt("assign.remove", ["name": person?.displayName ?? ""])))
          }
          .padding(.leading, 4)
          .background(palette.slate(100), in: Capsule())
        }
        chip(tt("assign.to"), icon: .userPlus) { assigning = true }
      }
    }
  }

  /// Labels (managers): the ones on it, and a menu to add or take one off.
  private var labelsField: some View {
    Field(tt("label.title")) {
      FlowLayout(spacing: 6, lineSpacing: 6) {
        ForEach((draft.labelIds ?? []).compactMap { model.tasks.label($0) }) { label in
          TasksLabelPill(label: label)
        }
        Menu {
          ForEach(model.tasks.labels) { label in
            let on = draft.labelIds?.contains(label.id) ?? false
            Button {
              var ids = draft.labelIds ?? []
              if on { ids.removeAll { $0 == label.id } } else { ids.append(label.id) }
              draft.labelIds = ids
            } label: {
              if on { Label(label.name, systemImage: "checkmark") } else { Text(label.name) }
            }
          }
          // label-picker.tsx's "New label…": made (slate) and put on the task.
          Divider()
          Button {
            newLabelName = ""
            namingLabel = true
          } label: {
            Label(tt("label.new"), systemImage: "plus")
          }
        } label: {
          HStack(spacing: 4) {
            IconView(.plus, size: 12)
            Text(draft.labelIds?.isEmpty == false ? ttn("label.count", draft.labelIds!.count) : tt("label.none"))
          }
          .font(.web(12, .medium))
          .foregroundStyle(palette.slate(700))
          .padding(.horizontal, 10)
          .frame(height: 30)
          .glassButtonLabel(.capsule)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
      }
    }
  }

  private var assigneePicker: some View {
    NavigationStack {
      List(model.tasks.team.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }) {
        person in
        let on = draft.assigneeIds.contains(person.id)
        Button {
          Haptics.play(.selection)
          if on { draft.assigneeIds.removeAll { $0 == person.id } } else { draft.assigneeIds.append(person.id) }
        } label: {
          HStack(spacing: 10) {
            AvatarView(profile: person, size: 28)
            Text(person.displayName).foregroundStyle(palette.slate(900))
            Spacer(minLength: 0)
            if on { IconView(.check, size: 16).foregroundStyle(palette.primary(600)) }
          }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
      }
      .navigationTitle(ttn("assign.count", draft.assigneeIds.count))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(tt("common.done")) { assigning = false }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }

  /// "⋯": Save as a template, and Delete (no question: Undo on the toast).
  @ToolbarContentBuilder
  private var moreItem: some ToolbarContent {
    if let current, can.manages || (editable && can.canDelete) {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          if can.manages {
            Button(tt("template.saveAs"), systemImage: "bookmark") { Task { await saveAsTemplate(current) } }
          }
          if editable, can.canDelete {
            Button(tt("common.delete"), systemImage: "trash", role: .destructive) { Task { await delete(current) } }
          }
        } label: {
          Image(systemName: "ellipsis")
        }
        .accessibilityLabel(Text(t("More actions")))
      }
      ToolbarSpacer(.fixed, placement: .topBarTrailing)
    }
  }

  /// Save, or Create for a new task: at the end of the title bar, as on every form.
  private var saveItem: some ToolbarContent {
    ToolbarItem(placement: .topBarTrailing) {
      Button {
        Task { await save() }
      } label: {
        if saving {
          ProgressView().tint(palette.onPrimary)
        } else {
          Text(task == nil ? tt("task.create") : tt("common.save")).fontWeight(.semibold).lineLimit(1)
        }
      }
      .buttonStyle(.glassProminent)
      .tint(palette.primarySolid)
      .disabled(saving)
    }
  }

  // MARK: A member's view

  private func readOnly(_ task: TaskItem) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      // Its labels above the rest, as the dialog shows them to a member
      // (`LabelPills`, max 8): more than that collapse into "+n".
      let labels = model.tasks.labels(for: task.labelIds)
      if !labels.isEmpty {
        FlowLayout(spacing: 4, lineSpacing: 4) {
          ForEach(labels.prefix(8)) { label in TasksLabelPill(label: label) }
          if labels.count > 8 {
            Text("+\(labels.count - 8)")
              .font(.web(11, .medium, tabular: true))
              .foregroundStyle(palette.slate(500))
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(palette.slate(100), in: Capsule())
          }
        }
      }
      Text(task.title).font(.web(20, .semibold)).foregroundStyle(palette.slate(900))
      Text(task.description?.isEmpty == false ? task.description! : tt("readonly.noDescription"))
        .font(.web(15))
        .foregroundStyle(task.description?.isEmpty == false ? palette.slate(800) : palette.slate(500))
        .textSelection(.enabled)
      Field(tt("sort.status")) {
        Select(
          selection: Binding(get: { task.status }, set: { next in Task { await changeStatus(task, to: next) } }),
          options: can.statuses(for: task).filter { $0.enabled }.map { SelectOption($0.status, tt("status.\($0.status.rawValue)")) })
      }
      VStack(alignment: .leading, spacing: 8) {
        line(tt("sort.priority")) { TasksPriorityBars(priority: task.priority, showsLabel: true) }
        line(tt("meta.dueDate")) {
          if let due = task.dueAt {
            FlowLayout(spacing: 8, lineSpacing: 4) {
              Text(TasksWhen.dateTime(due))
                .font(.web(14))
                .foregroundStyle(TasksWhen.overdue(task) ? palette[.amber(700)] : palette.slate(800))
                .accessibilityLabel(Text(TasksWhen.dueSpoken(due, late: TasksWhen.overdue(task))))
              // `RepeatBadge` beside the date: a repeating task says how often.
              if let every = task.repeatEvery {
                HStack(spacing: 4) {
                  IconView(.repeat, size: 12).accessibilityHidden(true)
                  Text(repeats(every, task.repeatInterval))
                }
                .font(.web(12))
                .foregroundStyle(palette.slate(500))
              }
            }
          } else {
            Text(tt("readonly.none")).font(.web(14)).foregroundStyle(palette.slate(500))
          }
        }
        line(tt("table.assignees")) {
          let people = model.tasks.assignees(of: task)
          Text(people.isEmpty ? tt("filter.unassigned") : people.map(\.displayName).joined(separator: ", "))
            .font(.web(14))
            .foregroundStyle(palette.slate(800))
        }
      }
      Text(tt("readonly.hint") + " " + tt("readonly.reviewHint"))
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
        .padding(12)
        .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
    }
  }

  /// `RepeatBadge`'s words: "Repeats monthly", or "Repeats every 2 weeks".
  private func repeats(_ every: RepeatUnit, _ interval: Int) -> String {
    guard interval == 1 else {
      return tt("task.repeatsEvery", ["n": String(interval), "unit": tt("task.repeatUnit.\(every.rawValue)")])
    }
    switch every {
    case .day: return tt("task.repeatsDaily")
    case .week: return tt("task.repeatsWeekly")
    case .month: return tt("task.repeatsMonthly")
    case .year: return tt("task.repeatsYearly")
    }
  }

  private func line<Value: View>(_ label: String, @ViewBuilder _ value: () -> Value) -> some View {
    HStack(spacing: 8) {
      Text(label).font(.web(13)).foregroundStyle(palette.slate(500)).frame(width: 96, alignment: .leading)
      value()
      Spacer(minLength: 0)
    }
  }

  // MARK: Steps

  private func stepsPanel(_ task: TaskItem) -> some View {
    let done = steps.filter(\.done).count
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text(tt("checklist.title")).font(.web(15, .semibold)).foregroundStyle(palette.slate(900))
        if !steps.isEmpty {
          Text(tt("checklist.progress", ["done": String(done), "total": String(steps.count)]))
            .font(.web(12, tabular: true))
            .foregroundStyle(palette.slate(500))
        }
      }
      if stepsFailed && steps.isEmpty {
        // checklist-panel.tsx's words when its read fails.
        Text(tt("common.somethingWrong")).font(.web(13)).foregroundStyle(palette.slate(500))
      } else if steps.isEmpty && !can.canEditSteps {
        Text(tt("checklist.none")).font(.web(13)).foregroundStyle(palette.slate(500))
      }
      ForEach(steps) { step in
        HStack(spacing: 10) {
          Button {
            Task { await tick(step) }
          } label: {
            IconView(step.done ? .checkSquare : .square, size: 20)
              .foregroundStyle(step.done ? palette.primary(600) : palette.slate(400))
              .frame(width: 32, height: 32)
          }
          .buttonStyle(.plain)
          .disabled(!can.canTick(task))
          // checklist-panel.tsx's checkbox: named by the step, ticked when done.
          .accessibilityLabel(Text(step.content))
          .accessibilityAddTraits(step.done ? .isSelected : [])
          Text(step.content)
            .font(.web(14))
            .foregroundStyle(step.done ? palette.slate(400) : palette.slate(800))
            .strikethrough(step.done)
            .frame(maxWidth: .infinity, alignment: .leading)
          if can.canEditSteps {
            Button {
              Task { await removeStep(step) }
            } label: {
              IconView(.x, size: 14).foregroundStyle(palette.slate(400)).frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(tt("checklist.remove", ["step": step.content])))
          }
        }
      }
      if can.canEditSteps {
        HStack(spacing: 8) {
          TextInput(text: $stepText, placeholder: tt("checklist.add"), submitLabel: .done) {
            Task { await addStep(task) }
          }
          WebButton(tt("checklist.addButton"), variant: .outline) { Task { await addStep(task) } }
            .disabled(stepText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .padding(16)
    .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
  }

  // MARK: Follow-up

  private func followUpPanel(_ task: TaskItem) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        IconView(.bellRing, size: 16).foregroundStyle(palette.slate(500))
        if let at = task.followUpAt {
          Text(tt("follow.on", ["when": TasksWhen.dateTime(at)])).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
        } else {
          Text(tt("follow.none")).font(.web(14)).foregroundStyle(palette.slate(500))
        }
        Spacer(minLength: 0)
      }
      if let note = task.followUpNote, !note.isEmpty {
        Text(note).font(.web(13)).foregroundStyle(palette.slate(600))
      }
      if can.manages {
        if followEditing {
          VStack(alignment: .leading, spacing: 10) {
            Field(tt("follow.onLabel")) {
              VStack(alignment: .leading, spacing: 8) {
                if let chosen = followAt {
                  DatePicker(
                    tt("follow.onLabel"), selection: Binding(get: { chosen }, set: { followAt = $0 }),
                    displayedComponents: [.date, .hourAndMinute]
                  )
                  .labelsHidden()
                } else {
                  WebButton(tt("resched.pick"), icon: .calendarClock, variant: .outline, size: .sm) {
                    followAt = TasksQuickDate.nextWorkingDay.value(holidays: model.tasks.holidayDays, hour: 9)
                  }
                }
                FlowLayout(spacing: 6, lineSpacing: 6) {
                  ForEach(TasksQuickDate.options(includeToday: false), id: \.self) { choice in
                    chip(tt(choice.key)) { followAt = choice.value(holidays: model.tasks.holidayDays, hour: 9) }
                  }
                }
              }
            }
            Field(tt("follow.what")) {
              TextInput(text: $followNote, placeholder: tt("follow.whatPlaceholder"))
            }
            HStack(spacing: 8) {
              Spacer(minLength: 0)
              WebButton(tt("common.cancel"), variant: .outline, size: .sm) { followEditing = false }
              WebButton(tt("follow.save"), size: .sm) {
                // No day picked: said, not saved (`follow.pickDate`).
                guard let followAt else {
                  model.show(TasksActionError("follow.pickDate"))
                  return
                }
                Task { await setFollowUp(task, at: followAt) }
              }
            }
          }
        } else {
          HStack(spacing: 8) {
            WebButton(task.followUpAt == nil ? tt("follow.setButton") : tt("follow.change"), variant: .outline, size: .sm) {
              followAt = task.followUpAt
              followNote = task.followUpNote ?? ""
              followEditing = true
            }
            if task.followUpAt != nil {
              WebButton(tt("follow.clear"), variant: .ghost, size: .sm) { Task { await setFollowUp(task, at: nil) } }
            }
          }
        }
      }
    }
    .padding(16)
    .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
  }

  // MARK: Comments and activity

  private func threads(_ task: TaskItem) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Segmented(
        selection: $tab,
        options: [
          SegmentOption(0, tt("task.comments"), count: comments.count), SegmentOption(2, tt("task.files")),
          SegmentOption(1, tt("task.activity")),
        ])
      switch tab {
      case 0: commentsPanel(task)
      case 2: TasksFilesPanel(task: task)
      default: activityPanel
      }
    }
    // A comment kept offline has gone: the thread again, with it in its
    // place (the website reads the page again once kept changes are sent).
    .onChange(of: model.tasks.unsentComments(on: task.id).count) { before, now in
      if now < before { Task { await reloadComments(task.id) } }
    }
  }

  private func commentsPanel(_ task: TaskItem) -> some View {
    let unsent = model.tasks.unsentComments(on: task.id)
    return VStack(alignment: .leading, spacing: 12) {
      if commentsFailed && comments.isEmpty {
        Text(tt("comment.loadFailed")).font(.web(13)).foregroundStyle(palette.slate(500))
      } else if comments.isEmpty && unsent.isEmpty {
        Text(tt("comment.empty")).font(.web(13)).foregroundStyle(palette.slate(500))
      }
      ForEach(comments) { comment in
        let author = comment.userId.flatMap { model.tasks.profile($0) }
        HStack(alignment: .top, spacing: 10) {
          if let author { AvatarView(profile: author, size: 28) } else { Circle().fill(palette.slate(200)).frame(width: 28, height: 28) }
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(author?.displayName ?? tt("comment.unknownUser")).font(.web(13, .semibold)).foregroundStyle(palette.slate(900))
              Text(TasksWhen.ago(comment.createdAt)).font(.web(12)).foregroundStyle(palette.slate(400))
            }
            Text(mentions(comment.content)).font(.web(14)).foregroundStyle(palette.slate(800)).textSelection(.enabled)
            reactionRow(comment)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contextMenu {
          if can.canModerateComments {
            Button(role: .destructive) {
              Task { await deleteComment(comment) }
            } label: {
              Label(tt("comment.delete"), systemImage: "trash")
            }
          }
        }
      }
      // Written with no connection: under the thread, faded and marked
      // "Waiting to send", until they go (comment-thread.tsx's `unsent`).
      ForEach(unsent) { item in
        let me = model.tasks.me
        HStack(alignment: .top, spacing: 10) {
          if let me { AvatarView(profile: me, size: 28) } else { Circle().fill(palette.slate(200)).frame(width: 28, height: 28) }
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(me?.displayName ?? "").font(.web(13, .semibold)).foregroundStyle(palette.slate(900))
              HStack(spacing: 4) {
                IconView(.cloudUpload, size: 12).accessibilityHidden(true)
                Text(tt("outbox.waiting"))
              }
              .font(.web(12))
              .foregroundStyle(palette.slate(400))
            }
            Text(mentions(item.content)).font(.web(14)).foregroundStyle(palette.slate(800)).textSelection(.enabled)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .opacity(0.75)
      }
      VStack(alignment: .trailing, spacing: 8) {
        // "@" and the start of a name: the teammates it could be.
        let suggestions = TasksMentions.suggestions(for: commentText, team: model.tasks.team)
        if !suggestions.isEmpty {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestions) { person in
              Button {
                Haptics.play(.selection)
                commentText = TasksMentions.complete(commentText, with: person)
              } label: {
                HStack(spacing: 8) {
                  AvatarView(profile: person, size: 22)
                  Text(TasksMentions.name(person)).font(.web(13, .medium)).foregroundStyle(palette.slate(900))
                  Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 40)
                .contentShape(Rectangle())
              }
              .buttonStyle(PressedFill(radius: 0, color: .slate(50)))
            }
          }
          .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous).strokeBorder(palette.slate(200)))
        }
        TextField(tt("comment.placeholder"), text: $commentText, axis: .vertical)
          // comment-thread.tsx's `aria-label`; the placeholder stays the prompt.
          .accessibilityLabel(Text(tt("comment.new")))
          .font(.web(14))
          .lineLimit(2...6)
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .modifier(InputChrome(focused: false))
        WebButton(tt("comment.send"), loading: sendingComment) { Task { await sendComment(task) } }
          .disabled(commentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
  }

  /// The comment with its @mentions picked out (`MentionText`).
  private func mentions(_ content: String) -> AttributedString {
    var text = AttributedString()
    for segment in TasksMentions.parse(content, team: model.tasks.team) {
      var part = AttributedString(segment.text)
      if segment.mentioned != nil {
        part.font = .web(14, .semibold)
        part.backgroundColor = palette.slate(100)
        part.foregroundColor = palette.slate(900)
      }
      text.append(part)
    }
    return text
  }

  /// The comment's reactions as chips, yours marked; a tap adds or takes back yours.
  private func reactionRow(_ comment: TaskComment) -> some View {
    let me = model.tasks.me?.id ?? ""
    let summary = TasksReactions.summary(reactions[comment.id] ?? [], me: me)
    return FlowLayout(spacing: 6, lineSpacing: 6) {
      ForEach(summary, id: \.emoji) { item in
        Button {
          Task { await react(comment, item.emoji) }
        } label: {
          Text("\(item.emoji) \(item.count)")
            .font(.web(12, .medium, tabular: true))
            .foregroundStyle(item.mine ? palette.primary(700) : palette.slate(700))
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(item.mine ? palette.primary(100) : palette.slate(100), in: Capsule())
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(tt("reaction.label", ["emoji": item.emoji, "n": String(item.count)])))
      }
      Menu {
        ForEach(TasksReactions.emoji, id: \.self) { emoji in
          Button(emoji) { Task { await react(comment, emoji) } }
        }
      } label: {
        IconView(.smilePlus, size: 14)
          .foregroundStyle(palette.slate(400))
          .frame(width: 30, height: 26)
          .frame(minHeight: 36)
          .contentShape(Rectangle())
      }
      .accessibilityLabel(Text(tt("reaction.add")))
    }
  }

  private func react(_ comment: TaskComment, _ emoji: String) async {
    guard let repo = model.tasks.repository, let me = model.tasks.me else { return }
    let before = reactions[comment.id] ?? []
    reactions[comment.id] = TasksReactions.toggled(before, emoji: emoji, me: me.id)
    Haptics.play(.selection)
    do {
      try await repo.toggleReaction(commentId: comment.id, emoji: emoji, me: me.id)
    } catch {
      reactions[comment.id] = before
      model.show(error)
    }
  }

  private var activityPanel: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let activity {
        if activityFailed {
          Text(tt("activity.loadFailed")).font(.web(13)).foregroundStyle(palette.slate(500))
        } else if activity.isEmpty {
          Text(tt("activity.empty")).font(.web(13)).foregroundStyle(palette.slate(500))
        }
        ForEach(activity) { entry in
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            let name = Text(entry.actor?.displayName ?? tt("activity.someone"))
              .font(.web(13, .semibold)).foregroundStyle(palette.slate(900))
            let what = Text(describe(entry)).font(.web(13)).foregroundStyle(palette.slate(700))
            Text("\(name) \(what)")
            Spacer(minLength: 0)
            Text(TasksWhen.ago(entry.createdAt, days: true)).font(.web(12)).foregroundStyle(palette.slate(400))
          }
        }
      } else {
        Spinner()
      }
    }
    // Read again whenever it is put aside (a comment came in live).
    .task(id: activity == nil) { if activity == nil { await loadActivity() } }
  }

  /// `activity-log.tsx`'s sentences.
  private func describe(_ entry: TasksActivity) -> String {
    func status(_ raw: String?) -> String { raw.map { tt("status.\($0)") } ?? tt("activity.none") }
    func priority(_ raw: String?) -> String { raw.map { tt("priority.\($0)") } ?? tt("activity.none") }
    func when(_ raw: String?) -> String {
      guard let raw, let date = instant(raw) else { return raw ?? "" }
      return TasksWhen.dateTime(date)
    }
    func who(_ raw: String?) -> String { raw.flatMap { model.tasks.profile($0)?.displayName } ?? raw ?? tt("activity.someone") }
    switch entry.action {
    case "created": return tt("activity.created")
    case "status_changed": return tt("activity.statusChanged", ["from": status(entry.oldValue), "to": status(entry.newValue)])
    case "priority_changed":
      return tt("activity.priorityChanged", ["from": priority(entry.oldValue), "to": priority(entry.newValue)])
    case "due_date_changed":
      return entry.newValue == nil ? tt("activity.dueCleared") : tt("activity.dueSet", ["when": when(entry.newValue)])
    case "follow_up_set": return tt("activity.followUpSet", ["when": when(entry.newValue)])
    case "follow_up_cleared": return tt("activity.followUpCleared")
    case "assignee_added": return tt("activity.assigned", ["who": who(entry.newValue)])
    case "assignee_removed": return tt("activity.unassigned", ["who": who(entry.oldValue ?? entry.newValue)])
    case "commented": return tt("activity.commented")
    case "deleted": return tt("activity.deleted")
    case "restored": return tt("activity.restored")
    case "updated":
      return entry.field == "description"
        ? tt("activity.descriptionUpdated") : tt("activity.renamed", ["title": entry.newValue ?? ""])
    default: return tt("activity.updated")
    }
  }

  // MARK: Pieces

  private func chip(_ label: String, icon: Icon? = nil, active: Bool = false, _ action: @escaping () -> Void) -> some View {
    Button {
      Haptics.play(.selection)
      action()
    } label: {
      HStack(spacing: 4) {
        if let icon { IconView(icon, size: 12) }
        Text(label)
      }
      .font(.web(12, .medium))
      .foregroundStyle(active ? palette.primary(700) : palette.slate(700))
      .padding(.horizontal, 10)
      .frame(height: 30)
      .glassButtonLabel(.capsule, tint: active ? palette.primary(50) : nil)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    // The tint says it is the one in force ("No date" on a task without one).
    .accessibilityAddTraits(active ? .isSelected : [])
  }

  // MARK: Reading and writing

  /// "Start from a template": its title, words, priority and steps; due so
  /// many working days from today at 17:00 (none: today, or the next working day).
  private func apply(template id: String) {
    templateId = id
    // The website's form starts again from the template, or blank
    // (`key={template?.id ?? "blank"}`): its title, words, priority and due
    // date, or none; its labels only when there is one.
    let template = templates.first(where: { $0.id == id })
    draft.title = template?.title ?? ""
    draft.description = template?.description ?? ""
    draft.priority = template?.priority ?? .medium
    draft.steps = Array((template?.steps ?? []).prefix(50))
    guard let template else {
      draft.dueAt = nil
      return
    }
    draft.labelIds = template.labelIds.filter { id in model.tasks.labels.contains { $0.id == id } }
    draft.dueAt = nil
    if let days = template.dueInWorkingDays {
      let holidays = model.tasks.holidayDays
      let day =
        days == 0
        ? TasksWorkWeek.onOrAfter(Date(), holidays: holidays)
        : TasksWorkWeek.adding(days, to: Date(), holidays: holidays)
      draft.dueAt = TasksWorkWeek.at(17, on: day)
    }
  }

  private func makeLabel() async {
    guard let repo = model.tasks.repository else { return }
    do {
      let label = try await repo.addLabel(name: newLabelName, colour: "slate")
      model.tasks.adopt(label)
      // A task whose labels aren't read yet keeps them as they are.
      guard draft.labelIds != nil || task == nil else { return }
      var ids = draft.labelIds ?? []
      if !ids.contains(label.id) { ids.append(label.id) }
      draft.labelIds = ids
      Haptics.play(.success)
    } catch {
      model.show(error)
    }
  }

  private func loadThreads() async {
    if task == nil, can.manages, let repo = model.tasks.repository {
      templates = (try? await repo.templates()) ?? []
    }
    // Only a planner sets it, and only a project has any.
    if can.canEditDetails, let projectId = draft.projectId, let repo = model.tasks.repository {
      milestones = ((try? await repo.milestones(projectId: projectId)) ?? nil) ?? []
    }
    guard let current, let repo = model.tasks.repository else { return }
    if let labels = try? await repo.labelIds(of: current.id) {
      draft.labelIds = labels
      self.current?.labelIds = labels
    }
    async let steps = repo.checklist(taskId: current.id)
    async let comments = repo.comments(taskId: current.id)
    do {
      self.steps = try await steps
      stepsFailed = false
    } catch {
      if !Task.isCancelled { stepsFailed = true }
    }
    do {
      self.comments = try await comments
      commentsFailed = false
    } catch {
      if !Task.isCancelled { commentsFailed = true }
    }
    reactions = (try? await repo.reactions(commentIds: self.comments.map(\.id))) ?? [:]
  }

  /// The thread read again (a comment kept offline was sent, one added
  /// elsewhere, or the live channel joined again after missing some).
  private func reloadComments(_ taskId: String) async {
    guard let repo = model.tasks.repository, let fresh = try? await repo.comments(taskId: taskId) else { return }
    comments = fresh
    commentsFailed = false
    reactions = (try? await repo.reactions(commentIds: fresh.map(\.id))) ?? reactions
    activity = nil
  }

  private func loadActivity() async {
    guard let current, let repo = model.tasks.repository else { return }
    do {
      activity = try await repo.activity(taskId: current.id)
      activityFailed = false
    } catch {
      // Put aside before it came back (the tab was left): read again when next shown.
      guard !Task.isCancelled else { return }
      activityFailed = true
      activity = []
    }
  }

  /// `validation.repeatNeedsDue` and the draft's own rules.
  private var validation: String? {
    if draft.repeatEvery != nil && draft.dueAt == nil { return tt("validation.repeatNeedsDue") }
    return draft.problemKey.map { tt($0) }
  }

  private func save() async {
    guard !saving else { return }
    if let reason = validation {
      problem = reason
      Haptics.play(.error)
      return
    }
    problem = nil
    saving = true
    defer { saving = false }
    do {
      if let task {
        let saved = try await model.tasks.update(task.id, with: draft)
        current = saved
        model.confirm(tt("task.updated"))
      } else {
        _ = try await model.tasks.create(draft)
        model.confirm(tt("task.created"))
      }
      Haptics.play(.success)
      // The sheet's onDismiss reloads the page under it.
      dismiss()
    } catch let partly as TasksActionError where partly.taskWasCreated {
      // Made, but not all of it: said, and not made again by a second tap.
      model.show(partly)
      dismiss()
    } catch {
      model.show(error)
    }
  }

  private func delete(_ task: TaskItem) async {
    do {
      try await model.tasks.trash(task)
      Haptics.play(.warning)
      model.confirm(tt("task.deletedToast"), action: TasksUndoDelete.action(task, model: model, router: router))
      dismiss()
    } catch {
      model.show(error)
    }
  }

  /// A member's status change (`TaskDetailReadonly`): saved, or kept to
  /// send when back online (the store says "outbox.kept" then, and nothing
  /// more is said); either way the task closes, as the website's dialog does.
  private func changeStatus(_ task: TaskItem, to status: TaskStatus) async {
    guard status != task.status else { return }
    let waiting = Set(model.tasks.outbox.map(\.id))
    do {
      current = try await model.tasks.setStatus(task, to: status)
      Haptics.play(.change)
      let kept = model.tasks.outbox.contains { !waiting.contains($0.id) }
      if !kept {
        model.confirm(tt("readonly.statusUpdated"))
        router.reload()
      }
      dismiss()
    } catch {
      model.show(error)
    }
  }

  private func tick(_ step: ChecklistItem) async {
    do {
      let next = try await model.tasks.setStep(step, done: !step.done)
      if let index = steps.firstIndex(where: { $0.id == step.id }) { steps[index] = next }
      Haptics.play(next.done ? .success : .change)
    } catch {
      model.show(error)
    }
  }

  private func addStep(_ task: TaskItem) async {
    let text = stepText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    guard text.count <= 500 else {
      model.show(TasksActionError("checklist.tooLong"))
      return
    }
    do {
      steps.append(try await model.tasks.addStep(task.id, text))
      stepText = ""
    } catch {
      model.show(error)
    }
  }

  private func removeStep(_ step: ChecklistItem) async {
    do {
      try await model.tasks.repository?.removeStep(step.id)
      steps.removeAll { $0.id == step.id }
    } catch {
      model.show(error)
    }
  }

  private func setFollowUp(_ task: TaskItem, at: Date?) async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.setFollowUp(taskId: task.id, at: at, note: at == nil ? nil : followNote)
      current?.followUpAt = at
      current?.followUpNote = at == nil ? nil : (followNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : followNote)
      followEditing = false
      Haptics.play(.success)
      model.confirm(at == nil ? tt("follow.cleared") : tt("follow.set"))
      router.reload()
    } catch {
      model.show(error)
    }
  }

  private func sendComment(_ task: TaskItem) async {
    guard !sendingComment else { return }
    sendingComment = true
    defer { sendingComment = false }
    do {
      // None back: kept offline (the store says so), and shown under the
      // thread as waiting, not in it as posted.
      if let posted = try await model.tasks.postComment(task.id, commentText) {
        comments.append(posted)
        activity = nil
      }
      commentText = ""
      Haptics.play(.success)
    } catch {
      model.show(error)
    }
  }

  /// `saveAsTemplate`: its title, words, priority and steps.
  private func saveAsTemplate(_ task: TaskItem) async {
    guard let repo = model.tasks.repository else { return }
    do {
      let name = try await repo.saveAsTemplate(task, steps: steps.map(\.content), labelIds: task.labelIds)
      Haptics.play(.success)
      model.confirm(tt("template.saved", ["name": name]))
    } catch {
      model.show(error)
    }
  }

  private func deleteComment(_ comment: TaskComment) async {
    do {
      try await model.tasks.repository?.deleteComment(comment.id)
      comments.removeAll { $0.id == comment.id }
    } catch {
      model.show(error)
    }
  }
}

/// An instant as the database writes it, with or without fractions of a second.
private func instant(_ text: String) -> Date? {
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  if let date = formatter.date(from: text) { return date }
  formatter.formatOptions = [.withInternetDateTime]
  return formatter.date(from: text)
}

extension TasksWhen {
  /// Comments' and the bell's `formatTime` / `relativeTime`: just now, 5m ago, 3h ago (rounded,
  /// as `Math.round`), then the date ("6 Dec") from a day on. With `days` (the activity list's
  /// `relativeTime`): 2d ago too, under 30 days.
  static func ago(_ date: Date, now: Date = Date(), days: Bool = false) -> String {
    let seconds = now.timeIntervalSince(date)
    if days {
      let rounded = seconds.rounded()
      if rounded < 60 { return tt("common.justNow") }
      let minutes = (rounded / 60).rounded()
      if minutes < 60 { return tt("common.minutesAgo", ["n": String(Int(minutes))]) }
      let hours = (minutes / 60).rounded()
      if hours < 24 { return tt("common.hoursAgo", ["n": String(Int(hours))]) }
      let count = (hours / 24).rounded()
      if count < 30 { return tt("common.daysAgo", ["n": String(Int(count))]) }
      return day(date)
    }
    let minutes = (seconds / 60).rounded()
    if minutes < 1 { return tt("common.justNow") }
    if minutes < 60 { return tt("common.minutesAgo", ["n": String(Int(minutes))]) }
    if minutes < 60 * 24 { return tt("common.hoursAgo", ["n": String(Int((minutes / 60).rounded()))]) }
    return day(date)
  }
}
