import MahamKit
import SwiftUI

/// Calendar (calendar-view.tsx on a phone): the month's six weeks, Sunday
/// first; each day with its number, a dot for a holiday and how many tasks
/// fall due (amber when some are late); Friday, Saturday and holidays
/// shaded. A day opens its tasks.
struct TasksCalendarPage: View {
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var month = TasksCalendar.startOfMonth(Date())
  /// Each month as last read in full (`byMonth`), by `TasksCalendar.param`:
  /// what it shows while it is read again, and without a connection.
  @State private var reads: [String: TaskPage] = [:]
  /// How many tasks have no due date, as last read.
  @State private var undated = 0
  @State private var loading = true
  /// The months whose read failed (`failed: true`): none of their tasks,
  /// and Try again.
  @State private var failedMonths: Set<String> = []
  @State private var offline = false
  /// Bumped by Try again, to read the month again.
  @State private var attempt = 0
  /// The day opened under the month.
  @State private var selected: Date?

  private var locale: Locale {
    Locale(identifier: LanguageStore.shared.isArabic ? "ar-AE@numbers=latn" : "en-AE")
  }

  var body: some View {
    let calendar = TasksWorkWeek.gregorian
    let key = TasksCalendar.param(month)
    let failed = failedMonths.contains(key)
    // A failed month shows no tasks (as the website records it), not its last read.
    let read = failed ? nil : reads[key]
    // No connection and the month never read in full: nothing of it is
    // drawn, rather than a month made of only the viewer's own tasks (the
    // ones kept on this iPhone) counted as if they were all.
    let unread = offline && read == nil
    let days = TasksCalendar.grid(month)
    let byDay = TasksCalendar.byDay(read?.tasks ?? [])
    let holidays = Dictionary(model.tasks.holidays.map { ($0.day, $0.name) }, uniquingKeysWith: { first, _ in first })
    WebPage(spacing: 16, refresh: { await load() }) {
      TasksPageHeader(
        icon: .calendarDays, title: tt("nav.calendar"), description: description(read, failed: failed, unread: unread)
      ) {
        HStack(spacing: 4) {
          WebButton(icon: .chevronLeft, label: tt("cal.prevMonth"), variant: .outline, size: .iconSmall) {
            turn(to: TasksCalendar.adding(months: -1, to: month))
          }
          .flipsForRightToLeftLayoutDirection(true)
          WebButton(tt("nav.today"), variant: .outline, size: .sm) {
            turn(to: TasksCalendar.startOfMonth(Date()))
          }
          WebButton(icon: .chevronRight, label: tt("cal.nextMonth"), variant: .outline, size: .iconSmall) {
            turn(to: TasksCalendar.adding(months: 1, to: month))
          }
          .flipsForRightToLeftLayoutDirection(true)
        }
        // "… could not be loaded · Try again" (`retryMonth`).
        if failed {
          WebButton(tt("error.retry"), variant: .outline, size: .sm) { attempt += 1 }
        }
      }
      if offline { TasksOfflineNote() }
      Text(month.formatted(Date.FormatStyle(locale: locale).month(.wide).year()))
        .font(.web(18, .semibold))
        .foregroundStyle(palette.slate(900))
        .accessibilityAddTraits(.isHeader)
      if unread {
        needsConnection
      } else {
        VStack(spacing: 4) {
          HStack(spacing: 4) {
            ForEach(weekdays, id: \.self) { name in
              Text(name)
                .font(.web(11, .medium))
                .foregroundStyle(palette.slate(500))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
          }
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(days, id: \.self) { day in
              cell(day, tasks: byDay[TasksWorkWeek.isoDay(day)] ?? [], holiday: holidays[TasksWorkWeek.isoDay(day)],
                inMonth: calendar.isDate(day, equalTo: month, toGranularity: .month))
            }
          }
          .accessibilityElement(children: .contain)
          .accessibilityLabel(Text(tt("cal.gridLabel")))
        }
        .padding(6)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
        .opacity(loading ? 0.6 : 1)
        if let selected {
          let day = TasksWorkWeek.isoDay(selected)
          dayList(selected, tasks: byDay[day] ?? [], holiday: holidays[day])
            .id(day)
        }
      }
    }
    .task(id: "\(key)-\(router.reloadTick)-\(attempt)") { await load() }
  }

  /// "{n} due this month · {n} with no date · showing part of this month";
  /// "this month could not be loaded" when its read failed; nothing for a
  /// month never read, with no connection.
  private func description(_ read: TaskPage?, failed: Bool, unread: Bool) -> String? {
    if failed { return tt("cal.monthFailed") }
    if unread { return nil }
    var parts = [tt("cal.dueThisMonth", ["n": String(TasksCalendar.dueIn(month, read?.tasks ?? []))])]
    if undated > 0 { parts.append(tt("cal.noDate", ["n": String(undated)])) }
    if read?.truncated == true { parts.append(tt("cal.partialMonth")) }
    return parts.joined(separator: " · ")
  }

  /// Everyone's work, which only a connection can read (as Home's "No
  /// connection" card), in place of the month.
  private var needsConnection: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    return WebEmptyState(icon: .cloudOff, title: tt("offline.heading"), description: tt("offline.body")) {
      WebButton(tt("offline.retry"), variant: .outline) { attempt += 1 }
    }
    .background(palette.surface, in: shape)
    .overlay(shape.strokeBorder(palette.slate(200)))
  }

  /// Sunday to Saturday, short.
  private var weekdays: [String] {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = locale
    let names = calendar.shortWeekdaySymbols
    return Array(names[(TasksCalendar.firstWeekday - 1)...] + names[..<(TasksCalendar.firstWeekday - 1)])
  }

  private func cell(_ day: Date, tasks: [TaskItem], holiday: String?, inMonth: Bool) -> some View {
    let calendar = TasksWorkWeek.gregorian
    let today = calendar.isDateInToday(day)
    let dayOff = !TasksWorkWeek.isWorkingDay(day, holidays: model.tasks.holidayDays)
    let late = tasks.filter { TasksWhen.overdue($0) }.count
    let shape = RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous)
    let label = [
      tt("cal.dayLabel", ["date": TasksWhen.longDay(day), "n": String(tasks.count)]),
      holiday.map { tt("cal.holiday", ["name": $0]) },
    ].compactMap { $0 }.joined(separator: ", ")
    let chosen = selected.map { calendar.isDate($0, inSameDayAs: day) } ?? false
    // The website's classes, the later winning: another month's days are
    // bare, today is shaded (in another month's grid too), the open day more.
    let fill: Color =
      chosen
      ? palette.primary(50)
      : today ? palette.primary(50).opacity(0.6) : !inMonth ? Color.clear : dayOff ? palette.slate(50) : palette.surface
    let edge: Color =
      chosen ? palette.primary(300) : today ? palette.primary(200) : !inMonth ? Color.clear : palette.slate(200)
    return Button {
      Haptics.play(.selection)
      // A square opens its day, the open one too (`openDay`): never a toggle.
      withAnimation(WebMotion.fade) { selected = day }
    } label: {
      VStack(spacing: 2) {
        Text(String(calendar.component(.day, from: day)))
          .font(.web(12, today ? .semibold : .regular, tabular: true))
          .foregroundStyle(today ? Color.white : (inMonth ? palette.slate(800) : palette.slate(400)))
          .frame(width: 24, height: 24)
          .background(today ? palette.primarySolid : Color.clear, in: Circle())
        if holiday != nil {
          Circle().fill(palette.slate(400)).frame(width: 6, height: 6)
        }
        Spacer(minLength: 0)
        if !tasks.isEmpty {
          Text(String(tasks.count))
            .font(.web(11, .medium, tabular: true))
            .foregroundStyle(late > 0 ? palette[.amber(700)] : palette.slate(700))
            .padding(.horizontal, 8)
            .background(late > 0 ? palette[.amber(50)] : palette.slate(100), in: Capsule())
        }
      }
      .padding(4)
      .frame(maxWidth: .infinity, minHeight: 68)
      .background(fill, in: shape)
      .overlay(shape.strokeBorder(edge, lineWidth: chosen ? 1.5 : 1))
      .contentShape(shape)
    }
    .buttonStyle(PressedScale())
    .accessibilityLabel(Text(label))
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  /// A day, opened (the website's day dialog): its tasks by due time, each
  /// opening the task, and Close.
  private func dayList(_ day: Date, tasks: [TaskItem], holiday: String?) -> some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    return VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text(TasksWhen.longDay(day)).font(.web(16, .semibold)).foregroundStyle(palette.slate(900))
          Text(
            [holiday.map { tt("cal.holiday", ["name": $0]) },
              tasks.isEmpty ? tt("cal.nothingThatDay") : ttn("count.tasks", tasks.count)]
              .compactMap { $0 }.joined(separator: " · ")
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        WebButton(icon: .x, label: tt("common.close"), variant: .ghost, size: .iconSmall) {
          withAnimation(WebMotion.fade) { selected = nil }
        }
        .padding(.vertical, -10)
        .padding(.trailing, -10)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      if !tasks.isEmpty {
        VStack(spacing: 8) {
          ForEach(tasks) { task in
            TasksCalendarDayRow(task: task)
          }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
      }
    }
    .background(palette.surface, in: shape)
    .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
    .clipShape(shape)
  }

  /// To another month (`goTo`): an open day closes.
  private func turn(to next: Date) {
    Haptics.play(.selection)
    selected = nil
    month = next
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    let asked = month
    let key = TasksCalendar.param(asked)
    let window = TasksCalendar.window(asked)
    loading = true
    // A newer month's read says when it is done.
    defer { if asked == month { loading = false } }
    do {
      async let due = repo.tasksDue(from: window.from, to: window.to)
      async let none = repo.undatedCount()
      let (result, count) = try await (due, none)
      // Kept whichever month shows now: it is that month, read in full.
      reads[key] = result
      undated = count
      failedMonths.remove(key)
      offline = false
    } catch MahamError.offline {
      guard asked == month else { return }
      // The month as last read in full, if it was; else "No connection".
      failedMonths.remove(key)
      offline = true
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      guard asked == month, !Task.isCancelled else { return }
      // The month failed: no tasks on its grid, not the last month's (as
      // the website records a failed month with none), and Try again.
      failedMonths.insert(key)
      offline = false
    }
  }
}

/// A task in a day, opened (calendar-view.tsx's day list): its priority's
/// bars, its title and where it belongs, then the due date (an amber pill
/// when late), what else it carries, its status and two faces; no labels.
/// A tap opens it.
private struct TasksCalendarDayRow: View {
  let task: TaskItem
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    // As it will be once a change kept offline is sent (`withPending`).
    let task = TasksOutbox.applied([self.task], model.tasks.outbox).first ?? self.task
    let project = model.tasks.project(task.projectId)
    let people = model.tasks.assignees(of: task)
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    Button {
      Haptics.play(.tap)
      router.open(task)
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          TasksPriorityBars(priority: task.priority)
          VStack(alignment: .leading, spacing: 0) {
            Text(task.title)
              .font(.web(14, .medium))
              .foregroundStyle(palette.slate(900))
              .lineLimit(1)
            // A project not in the list (archived) is "Project", never "General".
            Text(project?.name ?? (task.projectId == nil ? tt("common.general") : tt("common.project")))
              .font(.web(12))
              .foregroundStyle(palette.slate(500))
              .lineLimit(1)
          }
        }
        FlowLayout(spacing: 8, lineSpacing: 4) {
          if let due = task.dueAt { dueDate(due, late: TasksWhen.overdue(task)) }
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
          TasksStatusBadge(status: task.status)
          if !people.isEmpty {
            TasksAssigneeStack(people: people, limit: 2)
          }
          if model.tasks.waitingToSend.contains(task.id) {
            Badge(tt("outbox.waiting"), tone: .amber)
          }
        }
        // Under the title, past the bars (`ps-5`).
        .padding(.leading, 20)
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.surface, in: shape)
      .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
      .contentShape(shape)
    }
    .buttonStyle(PressedScale())
    .contextMenu { TasksTaskMenu(task: task) }
  }

  /// `DueDate`: the day and time, an amber pill when it has passed.
  private func dueDate(_ due: Date, late: Bool) -> some View {
    HStack(spacing: 4) {
      IconView(.calendarDays, size: 12)
      Text(TasksWhen.dateTime(due))
    }
    .font(.web(12, late ? .medium : .regular))
    .foregroundStyle(late ? palette[.amber(700)] : palette.slate(500))
    .padding(.horizontal, late ? 8 : 0)
    .padding(.vertical, late ? 2 : 0)
    .background(late ? palette[.amber(50)] : Color.clear, in: Capsule())
    .overlay(Capsule().strokeBorder(late ? palette[.amber(200)] : Color.clear))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(late ? "\(TasksWhen.dateTime(due)) \(tt("meta.overdueSr"))" : TasksWhen.dateTime(due)))
  }
}
