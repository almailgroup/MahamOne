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
  @State private var page = TaskPage(tasks: [], total: 0)
  @State private var undated = 0
  @State private var loading = true
  @State private var failed = false
  @State private var offline = false
  /// The day opened under the month.
  @State private var selected: Date?

  private var locale: Locale {
    Locale(identifier: LanguageStore.shared.isArabic ? "ar-AE@numbers=latn" : "en-AE")
  }

  var body: some View {
    let calendar = TasksWorkWeek.gregorian
    let days = TasksCalendar.grid(month)
    let byDay = TasksCalendar.byDay(page.tasks)
    let holidays = Dictionary(model.tasks.holidays.map { ($0.day, $0.name) }, uniquingKeysWith: { first, _ in first })
    WebPage(spacing: 16, refresh: { await load() }) {
      TasksPageHeader(icon: .calendarDays, title: tt("nav.calendar"), description: description) {
        HStack(spacing: 4) {
          WebButton(icon: .chevronLeft, label: tt("cal.prevMonth"), variant: .outline, size: .iconSmall) {
            move(-1)
          }
          .flipsForRightToLeftLayoutDirection(true)
          WebButton(tt("nav.today"), variant: .outline, size: .sm) {
            Haptics.play(.tap)
            month = TasksCalendar.startOfMonth(Date())
          }
          WebButton(icon: .chevronRight, label: tt("cal.nextMonth"), variant: .outline, size: .iconSmall) {
            move(1)
          }
          .flipsForRightToLeftLayoutDirection(true)
        }
      }
      if offline { TasksOfflineNote() }
      Text(month.formatted(Date.FormatStyle(locale: locale).month(.wide).year()))
        .font(.web(18, .semibold))
        .foregroundStyle(palette.slate(900))
        .accessibilityAddTraits(.isHeader)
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
        let key = TasksWorkWeek.isoDay(selected)
        dayList(selected, tasks: byDay[key] ?? [], holiday: holidays[key])
          .id(key)
      }
    }
    .task(id: "\(TasksCalendar.param(month))-\(router.reloadTick)") { await load() }
  }

  /// "{n} due this month · {n} with no date · showing part of this month".
  private var description: String {
    if failed { return tt("cal.monthFailed") }
    var parts = [tt("cal.dueThisMonth", ["n": String(TasksCalendar.dueIn(month, page.tasks))])]
    if undated > 0 { parts.append(tt("cal.noDate", ["n": String(undated)])) }
    if page.truncated { parts.append(tt("cal.partialMonth")) }
    return parts.joined(separator: " · ")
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
    return Button {
      Haptics.play(.selection)
      withAnimation(WebMotion.fade) { selected = chosen ? nil : day }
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
      .background(
        !inMonth ? Color.clear : today ? palette.primary(50).opacity(0.6) : dayOff ? palette.slate(50) : palette.surface,
        in: shape
      )
      .overlay(
        shape.strokeBorder(
          chosen ? palette.primary(300) : !inMonth ? Color.clear : today ? palette.primary(200) : palette.slate(200),
          lineWidth: chosen ? 1.5 : 1))
      .contentShape(shape)
    }
    .buttonStyle(PressedScale())
    .accessibilityLabel(Text(label))
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  /// A day, opened: its tasks by due time, each opening the task.
  private func dayList(_ day: Date, tasks: [TaskItem], holiday: String?) -> some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    return VStack(alignment: .leading, spacing: 0) {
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
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      ForEach(tasks) { task in
        TasksTaskCard(task: task)
      }
    }
    .background(palette.surface, in: shape)
    .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
    .clipShape(shape)
  }

  private func move(_ months: Int) {
    Haptics.play(.selection)
    month = TasksCalendar.adding(months: months, to: month)
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    let asked = month
    let window = TasksCalendar.window(asked)
    loading = true
    defer { loading = false }
    do {
      async let due = repo.tasksDue(from: window.from, to: window.to)
      async let none = repo.undatedCount()
      let (result, count) = try await (due, none)
      guard asked == month else { return }
      page = result
      undated = count
      failed = false
      offline = false
    } catch MahamError.offline {
      let kept = model.tasks.myTasks.filter { task in
        task.dueAt.map { $0 >= window.from && $0 < window.to } ?? false
      }
      page = TaskPage(tasks: kept, total: kept.count)
      undated = model.tasks.myTasks.filter { $0.dueAt == nil }.count
      offline = true
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      guard asked == month else { return }
      // The month failed: no tasks on its grid, not the last month's (as
      // the website records a failed month with none).
      page = TaskPage(tasks: [], total: 0)
      failed = true
    }
  }
}
