import MahamKit
import SwiftUI

// Maham Tasks' pages as tasks.mahamone.com draws them on a phone: Today
// (today-view.tsx), Tasks (task-browser.tsx), Home (dashboard/page.tsx),
// General tasks and a project, stacked by status as the phone board is.

/// Tasks' page header (`PageHeader` in page-shell.tsx): a 36pt primary-50
/// tile with the page's icon before the title (none where the website gives
/// the page none, as Home), the description in two lines at most, and the
/// page's buttons under them.
struct TasksPageHeader<Actions: View>: View {
  let icon: Icon?
  let title: String
  var description: String?
  private let actions: Actions
  @Environment(\.palette) private var palette

  init(icon: Icon, title: String, description: String? = nil, @ViewBuilder actions: () -> Actions) {
    self.icon = icon
    self.title = title
    self.description = description
    self.actions = actions()
  }

  /// A header without the icon's tile.
  init(title: String, description: String? = nil, @ViewBuilder actions: () -> Actions) {
    self.icon = nil
    self.title = title
    self.description = description
    self.actions = actions()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .top, spacing: 12) {
        if let icon {
          IconView(icon, size: 18)
            .foregroundStyle(palette.primary(600))
            .frame(width: 36, height: 36)
            .background(palette.primary(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
            .accessibilityHidden(true)
        }
        VStack(alignment: .leading, spacing: 4) {
          Text(title).webText(.pageTitle).lineLimit(2).minimumScaleFactor(0.85).accessibilityAddTraits(.isHeader)
          if let description, !description.isEmpty {
            Text(description).font(.web(14)).foregroundStyle(palette.slate(500)).lineLimit(2)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      if Actions.self != EmptyView.self {
        FlowLayout(spacing: 8, lineSpacing: 8) { actions }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.bottom, 24)
  }
}

extension TasksPageHeader where Actions == EmptyView {
  init(icon: Icon, title: String, description: String? = nil) {
    self.init(icon: icon, title: title, description: description) { EmptyView() }
  }

  init(title: String, description: String? = nil) {
    self.init(title: title, description: description) { EmptyView() }
  }
}

/// Loading, or the page's read failing with Try again ("No connection" when
/// it failed for want of one).
private struct TasksLoadState: View {
  let failed: Bool
  var offline = false
  let retry: () -> Void

  var body: some View {
    if failed {
      WebEmptyState(
        icon: offline ? .wifiOff : .triangleAlert, title: offline ? tt("offline.heading") : tt("error.title"),
        description: offline ? tt("offline.body") : tt("error.body")
      ) {
        WebButton(tt("error.retry"), variant: .outline, action: retry)
      }
    } else {
      Spinner().frame(maxWidth: .infinity).padding(.vertical, 40)
    }
  }
}

/// Read without a connection (offline-bar.tsx): a dark line, monochrome on
/// purpose (amber here means late work), saying moves, ticks and comments
/// are kept, or how many changes wait to send.
struct TasksOfflineNote: View {
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let waiting = model.tasks.outbox.count
    HStack(spacing: 8) {
      IconView(.cloudOff, size: 14)
      Text(waiting > 0 ? ttn("offline.barWaiting", waiting) : tt("offline.bar"))
    }
    .font(.web(12, .medium))
    .foregroundStyle(palette.surface)
    .multilineTextAlignment(.center)
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity)
    .background(palette.slate(900), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
    .accessibilityElement(children: .combine)
  }
}

/// Everyone's work, which only a connection can read: in place of figures
/// made from only the tasks kept on this iPhone (the viewer's own).
private struct TasksNeedsConnection: View {
  let retry: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    WebEmptyState(icon: .cloudOff, title: tt("offline.heading"), description: tt("offline.body")) {
      WebButton(tt("offline.retry"), variant: .outline, action: retry)
    }
    .background(palette.surface, in: shape)
    .overlay(shape.strokeBorder(palette.slate(200)))
  }
}

// MARK: Today

/// Today: every open task the viewer can see (the team's for a manager),
/// by what needs doing now.
struct TasksTodayPage: View {
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var open: [TaskItem] = []
  @State private var doneToday: [TaskItem] = []
  @State private var followUps: [TaskItem] = []
  @State private var loaded = false
  @State private var failed = false
  @State private var offline = false

  var body: some View {
    let now = Date()
    let overdue = open.filter { TasksWhen.overdue($0, now: now) }
    let dueToday = open.filter { TasksWhen.dueToday($0, now: now) }
    let active = open.filter { $0.status == .inProgress }
    let review = open.filter { $0.status == .inReview }
    let chase = followUps.filter { ($0.followUpAt ?? .distantFuture) <= now }
    WebPage(spacing: 16, refresh: { await load() }) {
      TasksPageHeader(
        icon: .sunrise, title: tt("nav.today"),
        description: loaded
          ? TasksWhen.longDay(now) + " · "
            + tt(
              "today.summary",
              ["overdue": String(overdue.count), "due": String(dueToday.count), "active": String(active.count)])
          : TasksWhen.longDay(now))
      if offline { TasksOfflineNote() }
      if !loaded {
        // Never read in full and no connection: "No connection", not a
        // page made of only the viewer's own tasks (the counts, the lists
        // and who is busy are everyone's).
        TasksLoadState(failed: failed, offline: offline) { Task { await load() } }
      } else {
        // Today's rows (today-view.tsx's `TodayRow`): no faces on a phone, and
        // a manager's reschedule button on each.
        TasksSectionCard(
          title: tt("meta.overdue"), tasks: overdue, empty: tt("today.nothingLate"), seeAll: .tasks(.overdue),
          amber: true, todayRows: true)
        TasksSectionCard(
          title: tt("today.dueToday"), tasks: dueToday, empty: tt("today.nothingDue"), seeAll: .tasks(.dueToday),
          todayRows: true)
        TasksSectionCard(
          title: tt("status.in_progress"), tasks: active, empty: tt("today.nothingActive"),
          seeAll: .tasks(.inProgress), hidesStatus: true, todayRows: true)
        if !review.isEmpty {
          TasksSectionCard(
            title: tt("today.waitingReview"), tasks: review, seeAll: .tasks(.inReview), hidesStatus: true,
            todayRows: true)
        }
        if !chase.isEmpty {
          TasksFollowUpCard(tasks: chase, now: now)
        }
        if model.tasks.can.manages {
          TasksBusyCard(open: open, now: now)
        }
        if !doneToday.isEmpty {
          Text(tt("today.completedToday", ["tasks": ttn("count.tasks", doneToday.count)]))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        }
      }
    }
    .task(id: router.reloadTick) { await load() }
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    do {
      async let open = repo.openTasks()
      async let done = repo.doneToday(zone: .current)
      async let follow = repo.followUps()
      (self.open, doneToday, followUps) = try await (open.tasks, done, follow)
      model.tasks.remember(today: TasksPageCopies.Today(open: self.open, doneToday: doneToday, followUps: followUps))
      failed = false
      offline = false
      loaded = true
    } catch MahamError.offline {
      offline = true
      // The last full read, as it was; what was finished counts only if it
      // was finished today. With none, "No connection" (not the viewer's own
      // tasks counted as if they were everyone's).
      if let copy = model.tasks.pageCopies.today {
        let now = Date()
        open = copy.open
        doneToday = copy.doneToday.filter {
          $0.updatedAt.map { TasksWorkWeek.gregorian.isDate($0, inSameDayAs: now) } ?? false
        }
        followUps = copy.followUps
        failed = false
        loaded = true
      } else if !loaded {
        failed = true
      }
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      if !loaded { failed = true } else { model.show(error) }
    }
  }
}

/// "Follow up now": each task with its note, and how long ago it fell due to chase.
/// No count beside the title, as the website's card has none.
private struct TasksFollowUpCard: View {
  let tasks: [TaskItem]
  let now: Date
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text(tt("today.followUpNow")).font(.web(16, .semibold)).foregroundStyle(palette.slate(900))
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      ForEach(tasks) { task in
        Button {
          Haptics.play(.tap)
          router.open(task)
        } label: {
          HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
              Text(task.title).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(2)
              // The note when there is one; nothing in its place when not (today-view.tsx).
              if let note = task.followUpNote, !note.isEmpty {
                Text(note)
                  .font(.web(12))
                  .foregroundStyle(palette.slate(500))
                  .lineLimit(2)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let at = task.followUpAt {
              TasksFollowDayBadge(text: TasksWhen.relative(at, now: now), due: false)
            }
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          .contentShape(Rectangle())
        }
        .buttonStyle(PressedFill(radius: 0, color: .slate(50)))
        .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
      }
    }
    .background(palette.surface, in: shape)
    .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
    .clipShape(shape)
  }
}

/// A follow-up's day (`relativeDay`) as the website's badge: primary once it
/// is due to chase ("default"), quiet before ("subtle").
private struct TasksFollowDayBadge: View {
  let text: String
  let due: Bool
  @Environment(\.palette) private var palette

  var body: some View {
    Text(text)
      .font(.web(12, .medium))
      .lineLimit(1)
      .fixedSize()
      .frame(minHeight: 16)
      .foregroundStyle(due ? palette.primary(700) : palette.slate(500))
      .padding(.horizontal, 8)
      .padding(.vertical, 2)
      .background(due ? palette.primary(50) : palette.slate(50), in: Capsule())
      .overlay(Capsule().strokeBorder(ring, lineWidth: 1))
  }

  private var ring: Color {
    due ? palette.primary(600).opacity(0.15) : palette.slate(500).opacity(0.1)
  }
}

/// "Who is busy today" (managers): each person's late, due-today and
/// in-progress work, the busiest first.
private struct TasksBusyCard: View {
  let open: [TaskItem]
  let now: Date
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  private struct Load: Identifiable {
    let person: TasksProfile
    var late = 0
    var today = 0
    var active = 0
    var id: String { person.id }
  }

  private var loads: [Load] {
    model.tasks.team.compactMap { person in
      var load = Load(person: person)
      for task in open where task.assigneeIds.contains(person.id) {
        if TasksWhen.overdue(task, now: now) { load.late += 1 }
        if TasksWhen.dueToday(task, now: now) { load.today += 1 }
        if task.status == .inProgress { load.active += 1 }
      }
      return load.late + load.today + load.active > 0 ? load : nil
    }
    .sorted { ($0.late, $0.today) > ($1.late, $1.today) }
  }

  var body: some View {
    let rows = loads
    if !rows.isEmpty {
      Card {
        CardHeader(tt("today.whoIsBusy"))
        VStack(spacing: 0) {
          ForEach(rows) { load in
            HStack(spacing: 10) {
              AvatarView(profile: load.person, size: 28)
              VStack(alignment: .leading, spacing: 2) {
                Text(load.person.displayName).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
                if let job = load.person.jobTitle, !job.isEmpty {
                  Text(job).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              VStack(alignment: .trailing, spacing: 2) {
                if load.late > 0 {
                  Text(tt("today.late", ["n": String(load.late)])).foregroundStyle(palette[.amber(700)])
                }
                Text(tt("today.todayCount", ["n": String(load.today)])).foregroundStyle(palette.slate(500))
                Text(tt("today.active", ["n": String(load.active)])).foregroundStyle(palette.slate(500))
              }
              .font(.web(12, tabular: true))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
          }
        }
      }
    }
  }
}

// MARK: Tasks

/// Tasks: everything the viewer can see, by the chips' filters, with a search
/// over the titles and descriptions.
struct TasksBrowserPage: View {
  let filter: TaskFilter
  /// Words already in the search box (`?q=`, the search's "All tasks matching …").
  let initialQuery: String
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var shown: TaskFilter?
  @State private var page = TaskPage(tasks: [], total: 0)
  @State private var counts: TaskCounts?
  @State private var query = ""
  @State private var loaded = false
  @State private var failed = false
  @State private var offline = false
  /// The chip scrolled into view.
  @State private var chipInView: TaskFilter?
  /// The sort (nil: as the database lists them).
  @State private var sort: TasksSort?
  /// Only tasks with this label (nil: any).
  @State private var labelId: String?
  /// Bulk actions (managers): the tasks chosen, while choosing.
  @State private var choosing = false
  @State private var chosen: Set<String> = []

  private var current: TaskFilter { shown ?? filter }

  init(filter: TaskFilter, initialQuery: String = "") {
    self.filter = filter
    self.initialQuery = initialQuery
    _query = State(initialValue: initialQuery)
  }

  var body: some View {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let searched = term.isEmpty ? page.tasks : page.tasks.filter { Self.matches($0, term) }
    let found = labelId.map { id in searched.filter { $0.labelIds.contains(id) } } ?? searched
    let rows = sort?.apply(found, projectName: projectName) ?? found
    WebPage(spacing: 0, refresh: { await load() }) {
      TasksPageHeader(icon: .listFilter, title: tt("nav.tasks"), description: tt("browser.description"))
      if offline { TasksOfflineNote().padding(.bottom, 16) }
      chips.padding(.bottom, 16)
      TextInput(text: $query, placeholder: tt("browser.searchThese"), leadingIcon: .search)
        .padding(.bottom, 8)
      if loaded {
        HStack(spacing: 8) {
          Text(tt("browser.countOf", ["shown": String(rows.count), "total": String(page.total)]))
            .font(.web(12, tabular: true))
            .foregroundStyle(palette.slate(500))
          if page.truncated {
            Badge(tt("browser.narrowToSeeRest", ["shown": String(page.tasks.count)]), tone: .amber)
          }
          Spacer(minLength: 0)
          if model.tasks.can.manages && !rows.isEmpty {
            WebButton(choosing ? tt("common.cancel") : tt("table.select"), variant: .ghost, size: .sm) {
              withAnimation(WebMotion.fade) {
                choosing.toggle()
                chosen = []
              }
            }
          }
          if !model.tasks.labels.isEmpty { labelMenu }
          TasksSortMenu(sort: $sort, withProject: true)
          if !rows.isEmpty {
            WebButton(icon: .download, label: tt("browser.exportLabel"), variant: .outline, size: .iconSmall) {
              // In the list's own order (due first), as the website exports it, whatever the sort on screen.
              export(found)
            }
          }
        }
        .padding(.bottom, 12)
      }
      if !loaded {
        TasksLoadState(failed: failed) { Task { await load() } }
      } else if rows.isEmpty {
        Group {
          if term.isEmpty {
            WebEmptyState(icon: .listFilter, title: tt("browser.nothingInView"), description: tt("browser.pickFilter"))
          } else {
            WebEmptyState(
              icon: .search, title: tt("browser.noMatches"), description: tt("browser.noMatchesBody", ["query": term]))
          }
        }
        .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
      } else {
        let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
        LazyVStack(spacing: 0) {
          ForEach(rows) { task in
            TasksTaskCard(task: task, selection: choosing ? $chosen : nil, swipeable: true)
          }
        }
        .padding(.top, -1)
        .background(palette.surface, in: shape)
        .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
        .clipShape(shape)
      }
    }
    .task(id: "\(current.rawValue)-\(router.reloadTick)") { await load() }
    .onChange(of: filter) { _, next in shown = next }
    // Words that arrive from the search while this page is already open.
    .onChange(of: initialQuery) { _, next in
      if !next.isEmpty { query = next }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      // Bulk moves number the chosen tasks in the list's own order, as the
      // website's do (`task-table.tsx`), not in the sort on screen.
      if choosing && !chosen.isEmpty { bulkBar(found.filter { chosen.contains($0.id) }) }
    }
  }

  /// The chips (`TASK_FILTERS`), each with its count; the active one primary.
  private var chips: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        ForEach(TaskFilter.allCases) { option in
          let active = option == current
          Button {
            Haptics.play(.selection)
            withAnimation(WebMotion.fade) { shown = option }
          } label: {
            HStack(spacing: 6) {
              Text(tt(option.key))
              if let counts {
                Text(String(counts.count(option)))
                  .font(.web(12, .medium, tabular: true))
                  .foregroundStyle(active ? palette.primary(600) : palette.slate(400))
              }
            }
            .font(.web(14, .medium))
            .foregroundStyle(active ? palette.primary(700) : palette.slate(600))
            .padding(.horizontal, 12)
            .frame(height: 36)
            .glassButtonLabel(.capsule, tint: active ? palette.primary(50) : nil)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(active ? .isSelected : [])
          .id(option)
        }
      }
      .scrollTargetLayout()
    }
    .scrollIndicators(.hidden)
    .scrollPosition(id: $chipInView, anchor: .center)
    .onChange(of: current) { _, value in
      withAnimation(WebMotion.standard) { chipInView = value }
    }
    .task {
      try? await Task.sleep(for: .milliseconds(60))
      chipInView = current
    }
    .padding(.horizontal, -16)
    .contentMargins(.horizontal, 16, for: .scrollContent)
    .accessibilityLabel(Text(tt("browser.filters")))
  }

  /// The project's name; General for no project; "Project" for one not in
  /// the list (archived), as task-browser.tsx's `projectName`.
  private func projectName(_ id: String?) -> String {
    guard let id else { return tt("common.general") }
    return model.tasks.project(id)?.name ?? tt("common.project")
  }

  /// "{n} selected", Move to, Delete, Clear selection (task-table.tsx's bulk bar).
  private func bulkBar(_ tasks: [TaskItem]) -> some View {
    StickyActions {
      Text(ttn("count.selected", tasks.count)).font(.web(13, .medium)).foregroundStyle(palette.slate(700))
      Spacer(minLength: 0)
      Menu {
        ForEach(TaskStatus.allCases, id: \.self) { status in
          Button(tt("status.\(status.rawValue)")) { Task { await move(tasks, to: status) } }
            .disabled(status == .done && !model.tasks.can.canComplete)
        }
      } label: {
        Text(tt("task.moveTo")).font(.web(14, .medium)).padding(.horizontal, 12).frame(minHeight: 40)
      }
      WebButton(tt("common.delete"), icon: .trash2, variant: .outline) { Task { await delete(tasks) } }
      WebButton(icon: .x, label: tt("bulk.clearSelection")) { chosen = [] }
    }
  }

  private func move(_ tasks: [TaskItem], to status: TaskStatus) async {
    let start = (Date().timeIntervalSince1970 * 1000).rounded()
    var failed = 0
    for (index, task) in tasks.enumerated() {
      do {
        _ = try await model.tasks.move(task, to: status, position: start + Double(index))
      } catch {
        failed += 1
      }
    }
    finish()
    if failed > 0 {
      model.toast = Toast(kind: .error, message: tt("table.partialFail", ["tasks": ttn("count.tasks", failed)]))
    } else {
      Haptics.play(.success)
      model.confirm(
        tt("table.movedTo", ["tasks": ttn("count.tasks", tasks.count), "status": tt("status.\(status.rawValue)")]))
    }
  }

  private func delete(_ tasks: [TaskItem]) async {
    var gone: [TaskItem] = []
    for task in tasks {
      if (try? await model.tasks.trash(task)) != nil { gone.append(task) }
    }
    finish()
    if gone.count < tasks.count {
      model.toast = Toast(
        kind: .error, message: tt("table.partialFail", ["tasks": ttn("count.tasks", tasks.count - gone.count)]))
    }
    guard !gone.isEmpty else { return }
    Haptics.play(.warning)
    model.confirm(
      tt("table.deleted", ["tasks": ttn("count.tasks", gone.count)]),
      action: ToastAction(label: tt("common.undo")) {
        Task {
          var back = 0
          for task in gone {
            if (try? await model.tasks.repository?.restore(task.id)) != nil { back += 1 }
          }
          await model.tasks.refresh()
          router.reload()
          if back == gone.count {
            model.confirm(tt("table.restored", ["tasks": ttn("count.tasks", back)]))
          } else {
            model.toast = Toast(kind: .error, message: tt("table.restoredFailed", ["n": String(gone.count - back)]))
          }
        }
      })
  }

  private func finish() {
    choosing = false
    chosen = []
    router.reload()
  }

  /// The label filter: "Any label" or one.
  private var labelMenu: some View {
    Menu {
      Button(tt("label.any")) { labelId = nil }
      ForEach(model.tasks.labels) { label in
        Button {
          Haptics.play(.selection)
          labelId = label.id
        } label: {
          if labelId == label.id { Label(label.name, systemImage: "checkmark") } else { Text(label.name) }
        }
      }
    } label: {
      HStack(spacing: 4) {
        if let id = labelId, let label = model.tasks.label(id) {
          Circle().fill(TasksLabelColour.color(label.colour)).frame(width: 8, height: 8)
          Text(label.name).lineLimit(1)
        } else {
          Text(tt("label.filter"))
        }
      }
      .font(.web(12, .medium))
      .foregroundStyle(palette.slate(700))
      .padding(.horizontal, 10)
      .frame(height: 32)
      .glassButtonLabel()
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    // label-filter.tsx's `aria-label`, the label chosen as its value.
    .accessibilityLabel(Text(tt("label.filter")))
    .accessibilityValue(Text(labelId.flatMap { model.tasks.label($0)?.name } ?? ""))
  }

  /// `tasksToCsv`, shared from the iPhone: "<filter> Tasks-2026-11-29.csv".
  private func export(_ rows: [TaskItem]) {
    let header = ["title", "project", "status", "priority", "due", "assignees", "created", "description"]
      .reduce(into: [String: String]()) { $0[$1] = tt("csv.\($1)") }
    let csv = TasksCsv.tasks(
      rows, header: header, status: { tt("status.\($0.rawValue)") }, priority: { tt("priority.\($0.rawValue)") },
      assignees: { model.tasks.assignees(of: $0).map(\.displayName) }, projectName: projectName)
    let name = TasksCsv.filename("\(tt(current.key)) Tasks")
    do {
      let url = try AppFiles.write(Data(csv.utf8), name: name, type: "text/csv", key: "export-\(UUID().uuidString)")
      Presenter.share(url, text: "") { _ in }
    } catch {
      model.show(error)
    }
  }

  /// `matchesQuery`: the title or the description holds the words, ignoring case.
  static func matches(_ task: TaskItem, _ term: String) -> Bool {
    let needle = term.lowercased()
    return task.title.lowercased().contains(needle) || (task.description ?? "").lowercased().contains(needle)
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    let asked = current
    do {
      async let rows = repo.tasks(filter: asked, zone: .current)
      async let counted = repo.counts(zone: .current)
      let (result, tally) = try await (rows, counted)
      guard asked == current else { return }
      page = result
      counts = tally
      failed = false
      offline = false
      loaded = true
    } catch MahamError.offline {
      let kept = model.tasks.myTasks
      let rows = asked.apply(kept, now: Date(), zone: .current)
      page = TaskPage(tasks: rows, total: rows.count)
      counts = TaskCounts(tasks: kept, now: Date(), zone: .current)
      offline = true
      loaded = true
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      if !loaded { failed = true } else { model.show(error) }
    }
  }
}

/// `TaskSortMenu`: each field ascending, then descending, then the board's
/// order; by project only on a list that spans more than one.
struct TasksSortMenu: View {
  @Binding var sort: TasksSort?
  /// Offers sorting by project (the Tasks page, not a project's own list).
  var withProject = false
  @Environment(\.palette) private var palette

  var body: some View {
    Menu {
      ForEach(TasksSort.Key.allCases.filter { $0 != .project || withProject }, id: \.self) { key in
        Button {
          Haptics.play(.selection)
          sort = TasksSort.next(sort, key)
        } label: {
          if sort?.key == key {
            Label(tt(key.labelKey), systemImage: sort?.ascending == true ? "arrow.up" : "arrow.down")
          } else {
            Text(tt(key.labelKey))
          }
        }
      }
      if sort != nil {
        Button(tt("table.boardOrder")) { sort = nil }
      }
    } label: {
      HStack(spacing: 4) {
        IconView(.arrowUpDown, size: 14)
        Text(
          sort.map {
            tt(
              "sort.current",
              ["field": tt($0.key.labelKey), "direction": tt($0.ascending ? "sort.ascending" : "sort.descending")])
          } ?? tt("sort.label")
        )
        .lineLimit(1)
      }
      .font(.web(12, .medium))
      .foregroundStyle(palette.slate(700))
      .padding(.horizontal, 10)
      .frame(height: 32)
      .glassButtonLabel()
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
  }
}

// MARK: Home

/// One of Home's six tiles.
private struct HomeTile: Identifiable {
  let filter: TaskFilter
  let label: String
  let value: Int
  let hint: String
  var id: TaskFilter { filter }
}

/// Home (`/dashboard`): projects needing attention, the six tiles, overall
/// progress, your work, the late work and who carries what.
struct TasksHomePage: View {
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var counts = TaskCounts()
  @State private var mine: [TaskItem] = []
  @State private var late: [TaskItem] = []
  @State private var workload: [TasksWorkload] = []
  /// A person from the workload, open over the page (workload-card.tsx's person menu).
  @State private var person: TasksProfile?
  @State private var attention: [TasksAttentionItem]?
  @State private var attentionFailed = false
  @State private var loaded = false
  @State private var failed = false
  @State private var offline = false
  /// Offline, never read in full: only what is assigned to the viewer (the
  /// tasks kept on this iPhone are theirs) is shown; the counts, the late
  /// work and the workload are everyone's, and wait for a connection.
  @State private var partial = false

  var body: some View {
    let can = model.tasks.can
    let projects = model.tasks.projects.filter { $0.archivedAt == nil }
    let projectCount = ttn("count.projects", projects.count)
    // "You can see …" counts everyone's tasks: not said from the viewer's own alone.
    let seen = partial ? "" : " · " + tt("dash.youCanSee", ["tasks": ttn("count.tasks", counts.total)])
    WebPage(spacing: 16, refresh: { await load() }) {
      // No icon, as the dashboard's header has none.
      TasksPageHeader(title: welcome, description: projectCount + seen)
      if offline { TasksOfflineNote() }
      if !loaded {
        TasksLoadState(failed: failed) { Task { await load() } }
      } else if projects.isEmpty {
        // The guide above the empty message too, as the dashboard has it: a
        // new workspace is where its steps help most.
        TasksGuideCard()
        WebEmptyState(
          icon: .folderOpen, title: tt("dash.empty.title"),
          description: can.manages ? tt("dash.empty.create") : tt("dash.empty.wait")
        ) {
          if can.manages {
            WebButton(tt("dash.empty.goGeneral"), variant: .outline) { router.go(.general) }
          }
        }
      } else if partial {
        TasksGuideCard()
        if can.manages { attentionCard }
        // The tiles, the progress, the late work and the workload need everyone's tasks.
        TasksNeedsConnection { Task { await load() } }
        TasksHomeListCard(
          title: tt("dash.assignedToYou"), tasks: mine, empty: tt("dash.nothingAssigned"), seeAll: .myList)
      } else {
        TasksGuideCard()
        if can.manages { attentionCard }
        tiles
        Text(tt("dash.inProgressNote", ["n": String(counts.inProgress)]))
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
        progress
        // The website's "See all" here goes to My List.
        TasksHomeListCard(
          title: tt("dash.assignedToYou"), tasks: mine, empty: tt("dash.nothingAssigned"), seeAll: .myList)
        TasksHomeListCard(
          title: tt("dash.needsAttention"), tasks: late, empty: tt("dash.noOverdue"), seeAll: .tasks(.overdue))
        workloadCard
      }
    }
    .task(id: "\(router.reloadTick)-\(model.tasks.me?.id ?? "")") { await load() }
    .sheet(item: $person) { person in
      TasksPersonSheet(profile: person).environment(model).environment(router)
    }
  }

  /// "Welcome back, {first name}", else Dashboard.
  private var welcome: String {
    let first = (model.tasks.me?.fullName ?? "").split(separator: " ").first.map(String.init) ?? ""
    return first.isEmpty ? tt("nav.dashboard") : tt("dash.welcome", ["name": first])
  }

  private var tiles: some View {
    let completion = counts.total == 0 ? 0 : Int((Double(counts.done) / Double(counts.total) * 100).rounded())
    let items: [HomeTile] = [
      HomeTile(filter: .todo, label: tt("status.todo"), value: counts.todo, hint: tt("dash.notStarted")),
      HomeTile(filter: .pending, label: tt("filter.pending"), value: counts.pending, hint: tt("dash.notYetDone")),
      HomeTile(
        filter: .inReview, label: tt("status.in_review"), value: counts.inReview, hint: tt("dash.awaitingReview")),
      HomeTile(
        filter: .done, label: tt("filter.done"), value: counts.done,
        hint: tt("dash.percentOfAll", ["n": String(completion)])),
      HomeTile(
        filter: .dueToday, label: tt("filter.dueToday"), value: counts.dueToday, hint: tt("dash.dueBeforeMidnight")),
      HomeTile(
        filter: .overdue, label: tt("meta.overdue"), value: counts.overdue,
        hint: counts.overdue > 0 ? tt("dash.pastDue") : tt("dash.allClear")),
    ]
    return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
      ForEach(items) { tile in
        let filter = tile.filter
        let label = tile.label
        let value = tile.value
        let hint = tile.hint
        let amber = filter == .overdue && value > 0
        let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
        Button {
          Haptics.play(.tap)
          router.go(.tasks(filter))
        } label: {
          VStack(alignment: .leading, spacing: 4) {
            Text(label)
              .font(.web(13, .medium))
              .foregroundStyle(amber ? palette[.amber(700)] : palette.slate(500))
              .lineLimit(1)
            Text(String(value))
              .font(.web(28, .semibold, tabular: true))
              .foregroundStyle(amber ? palette[.amber(700)] : palette.slate(900))
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(16)
          .background(amber ? palette[.amber(50)] : palette.surface, in: shape)
          .overlay(shape.strokeBorder(amber ? palette[.amber(200)] : palette.slate(200), lineWidth: 1))
          .contentShape(shape)
        }
        .buttonStyle(PressedScale())
        .accessibilityHint(Text(hint))
      }
    }
  }

  private var progress: some View {
    let completion = counts.total == 0 ? 0 : Double(counts.done) / Double(counts.total)
    return Button {
      Haptics.play(.tap)
      router.go(.tasks(.all))
    } label: {
      Card {
        VStack(alignment: .leading, spacing: 10) {
          // The title and its arrow (the card opens every task), no figure: the bar says how far.
          HStack {
            Text(tt("dash.overallProgress")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
            Spacer(minLength: 0)
            IconView(.arrowRight, size: 14)
              .foregroundStyle(palette.slate(500))
              .flipsForRightToLeftLayoutDirection(true)
              .accessibilityHidden(true)
          }
          GeometryReader { proxy in
            ZStack(alignment: .leading) {
              Capsule().fill(palette.slate(100))
              Capsule().fill(palette.primarySolid).frame(width: proxy.size.width * completion)
            }
          }
          .frame(height: 6)
          Text(tt("dash.completeOf", ["done": String(counts.done), "total": String(counts.total)]))
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
        }
        .padding(16)
      }
    }
    .buttonStyle(PressedScale())
  }

  @ViewBuilder private var attentionCard: some View {
    if attentionFailed {
      Text(tt("attention.unavailable")).font(.web(12)).foregroundStyle(palette.slate(500))
    } else if let items = attention, !items.isEmpty {
      Card {
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 8) {
            IconView(.flag, size: 16).foregroundStyle(palette[.amber(600)])
            Text(tt("attention.title")).font(.web(16, .semibold)).foregroundStyle(palette.slate(900))
          }
          Text(tt("attention.subtitle")).font(.web(14)).foregroundStyle(palette.slate(500))
        }
        .padding(16)
        VStack(spacing: 8) {
          ForEach(items) { item in attentionRow(item) }
        }
        .padding([.horizontal, .bottom], 16)
      }
    }
  }

  private func attentionRow(_ item: TasksAttentionItem) -> some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    let now = Date()
    return Button {
      Haptics.play(.tap)
      router.go(.project(item.projectId))
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        FlowLayout(spacing: 8, lineSpacing: 4) {
          Text(item.name).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
          ForEach(Array(item.reasons.enumerated()), id: \.offset) { _, reason in
            switch reason {
            case .status(let status):
              TasksStatusPill(status: status)
            case .overdue(let count):
              Text(ttn("attention.overdue", count)).font(.web(12, .medium)).foregroundStyle(palette[.amber(700)])
            case .silent(let since):
              Text(
                since.map { ttn("attention.silentWeeks", TasksAttention.weeks(since: $0, now: now)) }
                  ?? tt("attention.never")
              )
              .font(.web(12))
              .foregroundStyle(palette.slate(500))
            }
          }
        }
        if let body = item.latestBody, !body.isEmpty {
          Text(
            body
              + (item.latestAt.map {
                " — " + tt("health.by", ["name": item.latestAuthor ?? "—", "when": TasksWhen.relative($0, now: now)])
              } ?? "")
          )
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
          .lineLimit(2)
          .multilineTextAlignment(.leading)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .background(palette.slate(50), in: shape)
      .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
      .contentShape(shape)
    }
    .buttonStyle(PressedScale())
  }

  /// Workload: each person with open or finished work, the most late first.
  @ViewBuilder private var workloadCard: some View {
    // `getWorkload`: the team's people (by name, as the team is read), the
    // most late first, then the most open; equals stay in the team's order.
    let team = model.tasks.team
    let order = Dictionary(team.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    let people = workload.filter { ($0.open > 0 || $0.done > 0) && (team.isEmpty || order[$0.userId] != nil) }
      .sorted { a, b in
        if (a.overdue, a.open) != (b.overdue, b.open) { return (a.overdue, a.open) > (b.overdue, b.open) }
        return (order[a.userId] ?? Int.max) < (order[b.userId] ?? Int.max)
      }
    let most = max(1, people.map(\.open).max() ?? 1)
    Card {
      CardHeader(tt("dash.workload"))
      if people.isEmpty {
        WebEmptyState(icon: .users, title: tt("dash.noAssigned"), description: tt("dash.noAssignedHint")) {
          // For everyone, as the website's link (`/general?new=1`): General, with the new task's form over it.
          WebButton(tt("palette.newTask"), icon: .plus, variant: .outline, size: .sm) {
            router.go(.general)
            router.create(in: nil)
          }
        }
      } else {
        VStack(spacing: 14) {
          ForEach(people, id: \.userId) { row in
            let person = model.tasks.profile(row.userId)
            VStack(alignment: .leading, spacing: 6) {
              HStack(spacing: 10) {
                if let person { AvatarView(profile: person, size: 24) }
                Text(person?.displayName ?? "—").font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
                Spacer(minLength: 0)
                Text(tt("dash.open", ["n": String(row.open)])).foregroundStyle(palette.slate(600))
                // Dark grey, as workload-card.tsx has it: amber is for the tiles' late work.
                if row.overdue > 0 {
                  Text(tt("dash.overdueCount", ["n": String(row.overdue)]))
                    .font(.web(12, .medium, tabular: true))
                    .foregroundStyle(palette.slate(900))
                }
              }
              .font(.web(12, tabular: true))
              GeometryReader { proxy in
                ZStack(alignment: .leading) {
                  Capsule().fill(palette.slate(100))
                  Capsule().fill(palette.primarySolid)
                    .frame(width: proxy.size.width * Double(row.open) / Double(most))
                }
              }
              .frame(height: 6)
              Text(tt("dash.completedCount", ["n": String(row.done)]))
                .font(.web(12))
                .foregroundStyle(palette.slate(500))
            }
            .accessibilityElement(children: .combine)
            .contentShape(Rectangle())
            .onTapGesture {
              guard let person else { return }
              Haptics.play(.open)
              self.person = person
            }
            .accessibilityAddTraits(person == nil ? [] : .isButton)
            .accessibilityHint(Text(person.map { tt("person.open", ["name": $0.displayName]) } ?? ""))
          }
        }
        .padding(16)
      }
    }
  }

  private func load() async {
    guard let repo = model.tasks.repository, let me = model.tasks.me else {
      if model.tasks.loadedOnce { failed = true }
      return
    }
    do {
      async let counted = repo.counts(zone: .current)
      async let assigned = repo.myOpenTasks(userId: me.id)
      async let overdue = repo.overdueTasks()
      async let load = repo.workload()
      (counts, mine, late, workload) = try await (counted, assigned, overdue, load)
      model.tasks.remember(home: TasksPageCopies.Home(counts: counts, mine: mine, late: late, workload: workload))
      failed = false
      offline = false
      partial = false
      loaded = true
    } catch MahamError.offline {
      offline = true
      if let copy = model.tasks.pageCopies.home {
        // The last full read, as it was.
        (counts, mine, late, workload) = (copy.counts, copy.mine, copy.late, copy.workload)
        partial = false
      } else if !loaded || partial {
        // Only what is assigned to the viewer can be told from the tasks kept here.
        mine = Array(TaskFilter.pending.apply(model.tasks.myTasks, now: Date(), zone: .current).prefix(6))
        partial = true
      }
      failed = false
      loaded = true
      return
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      if !loaded { failed = true } else { model.show(error) }
      return
    }
    guard model.tasks.can.manages else { return }
    do {
      attention = TasksAttention.items(try await repo.projectHealth(), now: Date())
      attentionFailed = false
    } catch {
      attentionFailed = true
    }
  }
}

/// One of Home's two lists (dashboard/page.tsx's `TaskListCard`): its title
/// with "See all" to the whole list, always; then up to six rows, each the
/// priority and title, then the due date, status and two faces at most,
/// opening where its task lives (`taskHref`); or a line saying there is none.
private struct TasksHomeListCard: View {
  let title: String
  let tasks: [TaskItem]
  let empty: String
  let seeAll: TasksPage
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    Card {
      HStack(spacing: 8) {
        Text(title).webText(.cardTitle).frame(maxWidth: .infinity, alignment: .leading)
        Button {
          Haptics.play(.tap)
          router.go(seeAll)
        } label: {
          HStack(spacing: 4) {
            Text(tt("card.seeAll"))
            IconView(.arrowRight, size: 12).flipsForRightToLeftLayoutDirection(true)
          }
          .font(.web(12, .medium))
          .foregroundStyle(palette.primary(700))
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 16)
      .padding(.top, 4)
      VStack(alignment: .leading, spacing: 8) {
        if tasks.isEmpty {
          Text(empty).font(.web(14)).foregroundStyle(palette.slate(500))
        } else {
          ForEach(tasks) { task in row(task) }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding([.horizontal, .bottom], 16)
    }
  }

  private func row(_ given: TaskItem) -> some View {
    // As it will be once a change kept offline is sent (`withPending`).
    let task = TasksOutbox.applied([given], model.tasks.outbox).first ?? given
    let people = model.tasks.assignees(of: task)
    let late = TasksWhen.overdue(task)
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    return Button {
      Haptics.play(.tap)
      router.push(task.projectId.map { .project($0) } ?? .general)
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          TasksPriorityBars(priority: task.priority)
          Text(task.title)
            .font(.web(14))
            .foregroundStyle(palette.slate(900))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        FlowLayout(spacing: 8, lineSpacing: 4) {
          if let due = task.dueAt {
            HStack(spacing: 4) {
              IconView(.calendarDays, size: 12)
              Text(TasksWhen.dateTime(due))
            }
            .font(.web(12, late ? .medium : .regular))
            .foregroundStyle(late ? palette[.amber(700)] : palette.slate(500))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(TasksWhen.dueSpoken(due, late: late)))
          }
          TasksStatusBadge(status: task.status)
          if !people.isEmpty { TasksAssigneeStack(people: people, limit: 2) }
        }
        .padding(.leading, 20)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.slate(50), in: shape)
      .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
      .contentShape(shape)
    }
    .buttonStyle(PressedScale())
    .contextMenu { TasksTaskMenu(task: task) }
  }
}

// MARK: General and projects

/// General tasks, or a project's: the board's columns stacked by status, as
/// the website shows them on a phone, with New task for a manager.
struct TasksListPage: View {
  let projectId: String?
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var tasks: [TaskItem] = []
  /// The filter bar's choices (task-filter-bar.tsx), the search among them.
  @State private var filters = TasksListFilters()
  /// The List view's ticked tasks (a manager's bulk actions): every card has
  /// its box, with no Select to tap first (task-table.tsx).
  @State private var chosen: Set<String> = []
  /// General tasks: read, or the copy kept here offline. A project: it and
  /// its tasks read (never a board made of only the viewer's own tasks).
  @State private var loaded = false
  @State private var failed = false
  @State private var offline = false
  /// The project isn't there, or isn't this person's to see: the website's
  /// "Not found" (`notFound()`), with nothing to add to it.
  @State private var missing = false
  /// The project as read here (an archived one isn't in the menu's list).
  @State private var fetched: TasksProject?
  /// The project's members as read here, for the Members button's count; nil until read.
  @State private var members: [TasksProfile]?
  @State private var showsMembers = false
  @State private var editing = false
  @State private var confirm: AwConfirm?
  /// General tasks: the board (0) or the follow-ups (1); a project's: the
  /// board (0) or the timeline (2).
  @State private var view: Int = {
    #if DEBUG
      // Preview mode's screenshots can open on the timeline.
      if PreviewMode.isOn && PreviewMode.options.route.contains("view=timeline") { return 2 }
      if PreviewMode.isOn && PreviewMode.options.route.contains("view=list") { return 3 }
    #endif
    return 0
  }()
  @State private var followUps: [TaskItem] = []
  /// The list a dragged card is over.
  @State private var dropTarget: TaskStatus?
  /// The List view's sort (nil: the board's order).
  @State private var sort: TasksSort?

  var body: some View {
    let can = model.tasks.can
    let project = fetched ?? model.tasks.project(projectId)
    let rows = tasks.filter(filters.matches)
    // A project's buttons once it has been read: none on one that isn't
    // there, or that couldn't be read for want of a connection.
    let ready = projectId == nil || loaded
    // "3 members" (`tn("count.members", members.length)`), once they have been read.
    let membersLabel: String = members.map { ttn("count.members", $0.count) } ?? tt("members.title")
    ScrollViewReader { scroller in
      WebPage(spacing: 16, refresh: { await load() }) {
        if missing {
          WebEmptyState(icon: .fileQuestion, title: tt("notFound.title"), description: tt("notFound.body")) {
            WebButton(tt("notFound.back"), variant: .outline, size: .sm) { router.go(.home) }
          }
        } else {
          if let project, project.archivedAt != nil { archivedNote }
          TasksPageHeader(
            icon: projectId == nil ? .clipboardList : .hash,
            title: projectId == nil ? tt("nav.general") : (project?.name ?? tt("nav.projects")),
            description: projectId == nil
              ? (can.manages ? tt("general.descManager") : tt("general.descMember"))
              : project?.description
          ) {
            if ready && project != nil {
              WebButton(membersLabel, icon: .users, variant: .outline) { showsMembers = true }
            }
            // An archived project still takes new tasks from those who may create them, as on the website.
            if ready && can.canCreate {
              WebButton(projectId == nil ? tt("general.new") : tt("palette.newTask"), icon: .plus) {
                router.create(in: projectId)
              }
            }
            if ready, let project, can.canManageProject(project) {
              projectMenu(project)
            }
          }
          if offline && loaded { TasksOfflineNote() }
          if loaded, let project { TasksProjectStatusCard(project: project) }
          // A project's pulse (project-pulse.tsx); General has none, as on the website.
          if loaded && projectId != nil && !tasks.isEmpty { pulse }
          // The views' tabs, then the search, the filters, the count and the
          // export, with tasks or without any yet (general-tasks.tsx,
          // project-workspace.tsx: the tabs sit at the head of the filter bar).
          if loaded {
            if projectId == nil {
              Segmented(
                selection: $view,
                options: [
                  SegmentOption(0, tt("view.board")), SegmentOption(3, tt("view.list")),
                  // The count only when there are some (general-tasks.tsx).
                  SegmentOption(1, tt("view.followUps"), count: followUps.isEmpty ? nil : followUps.count),
                ])
            } else {
              Segmented(
                selection: $view,
                options: [
                  SegmentOption(0, tt("view.board")), SegmentOption(3, tt("view.list")),
                  SegmentOption(2, tt("view.timeline")),
                ])
            }
            TextInput(
              text: $filters.query, placeholder: projectId == nil ? tt("general.search") : tt("browser.searchThese"),
              leadingIcon: .search)
            if view != 1 {
              TasksFilterBar(filters: $filters, shown: rows.count, total: tasks.count) {
                TasksExport.share(
                  rows, title: projectId == nil ? tt("nav.general") : (project?.name ?? tt("nav.projects")), model: model)
              }
            }
          }
          content(rows, project: project, can: can) { id in
            // A milestone on the chart brings its card into view (project-timeline.tsx's `showMilestone`).
            withAnimation(.smooth) { scroller.scrollTo(TasksProjectTimeline.cardId(id), anchor: .center) }
          }
        }
      }
    }
    .task(id: "\(projectId ?? "general")-\(router.reloadTick)") { await load() }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      // Only the ticked tasks still on screen (a filter may have hidden some).
      if view == 3 && rows.contains(where: { chosen.contains($0.id) }) {
        TasksBulkBar(
          tasks: rows.filter { chosen.contains($0.id) }, onClear: { chosen = [] }, onDone: { chosen = [] })
      }
    }
    .onChange(of: view) { _, _ in
      chosen = []
    }
    .sheet(isPresented: $showsMembers, onDismiss: { Task { await readMembers() } }) {
      if let projectId { TasksMembersSheet(projectId: projectId).environment(model) }
    }
    .sheet(isPresented: $editing) {
      if let project = fetched ?? model.tasks.project(projectId) {
        TasksProjectSheet(project: project).environment(model).environment(router)
      }
    }
    .awConfirm($confirm)
  }

  /// An archived project says so the moment somebody arrives on it
  /// (project-workspace.tsx): grey, with the archive icon.
  private var archivedNote: some View {
    HStack(alignment: .top, spacing: 8) {
      IconView(.archive, size: 14).padding(.top, 1).accessibilityHidden(true)
      Text(tt("project.archivedNote")).frame(maxWidth: .infinity, alignment: .leading)
    }
    .font(.web(12))
    .foregroundStyle(palette.slate(600))
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous).strokeBorder(palette.slate(200)))
  }

  /// The page under its header: loading (or why it couldn't be read), the
  /// follow-ups, the List view, the timeline or the board.
  @ViewBuilder private func content(
    _ rows: [TaskItem], project: TasksProject?, can: TasksPermissions, showMilestone: @escaping (String) -> Void
  ) -> some View {
    if !loaded {
      TasksLoadState(failed: failed, offline: offline) { Task { await load() } }
    } else if view == 1 {
      followUpList
    } else if view == 3 {
      listView(
        rows, canTick: can.manages, canAdd: can.canCreate)
    } else if view == 2, let projectId {
      TasksProjectTimeline(
        projectId: projectId, tasks: rows, allTasks: tasks,
        canPlan: can.canComplete && project?.archivedAt == nil, onShowMilestone: showMilestone)
    } else {
      ForEach(TaskStatus.allCases, id: \.self) { status in
        let column = rows.filter { $0.status == status }.sorted { $0.position < $1.position }
        let label = tt("status.\(status.rawValue)")
        // Who may add to this list: its + and its quick add (kanban-board.tsx's `canCreate`).
        let canAdd = can.canCreate && (status != .done || can.canComplete)
        // The header's +: the whole form, in this status.
        let add: (() -> Void)? = canAdd ? { router.create(in: projectId, status: status) } : nil
        VStack(alignment: .leading, spacing: 4) {
          TasksSectionCard(
            // An empty list says "Nothing here" only to those who can't add to it; else its count.
            title: label, tasks: column, empty: canAdd ? nil : tt("kanban.nothingHere"), hidesStatus: true,
            // An archived project's board still moves its cards, as the website's (`useSortable`).
            draggable: true,
            onDropOnto: { id, target in
              guard let task = tasks.first(where: { $0.id == id }) else { return }
              Task { await drop(task, on: target.status, onto: target.id, among: rows) }
            },
            showsAge: true,
            // The board's own cards (task-card.tsx), each with its "Status →".
            board: true, onAdd: add
          )
          // The board's drag and drop (kanban-board.tsx): a card dropped on
          // another status's list moves there, as far as the person may.
          .overlay {
            if dropTarget == status {
              RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
                .strokeBorder(palette.primary(400), lineWidth: 2)
                .allowsHitTesting(false)
            }
          }
          .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, let task = tasks.first(where: { $0.id == id }) else { return false }
            Task { await drop(task, on: status, among: rows) }
            return true
          } isTargeted: { over in
            if over {
              dropTarget = status
            } else if dropTarget == status {
              dropTarget = nil
            }
          }
          // The column's quick add (`QuickAddTask`): "Add task", a title and
          // Return, in this status; its expand button opens the whole form.
          if canAdd {
            TasksQuickAdd(projectId: projectId, status: status, label: tt("quick.addTask")) {
              Task { await load() }
            }
          }
        }
      }
    }
  }

  /// `project.actions`: Edit, Archive or bring back, Delete.
  private func projectMenu(_ project: TasksProject) -> some View {
    Menu {
      Button {
        editing = true
      } label: {
        Label(tt("project.edit"), systemImage: "pencil")
      }
      Button {
        Task { await archive(project, project.archivedAt == nil) }
      } label: {
        Label(
          project.archivedAt == nil ? tt("project.archive") : tt("project.restore"),
          systemImage: project.archivedAt == nil ? "archivebox" : "arrow.uturn.backward")
      }
      Button(role: .destructive) {
        askDelete(project)
      } label: {
        Label(tt("project.delete"), systemImage: "trash")
      }
    } label: {
      IconView(.moreHorizontal, size: 16)
        .foregroundStyle(palette.slate(600))
        .frame(width: 40, height: 36)
        .glassButtonLabel()
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
    .accessibilityLabel(Text(tt("project.actions")))
  }

  /// A card dropped on a status's list, or on a card in it: moved there,
  /// with Undo, if the person may (only a manager moves a task into or out of
  /// Done). Dropped on a card it takes that card's place; on the list itself,
  /// it goes to the foot. Within its own list it is only put in order (a
  /// card let go where it was stays, where the website's would go to the
  /// foot). Where it lands is measured among the cards on screen (`shown`,
  /// the filter bar's), as the website's board measures its filtered columns.
  private func drop(_ task: TaskItem, on status: TaskStatus, onto target: String? = nil, among shown: [TaskItem]) async {
    dropTarget = nil
    // kanban-board.tsx's `midpoint` either side of where it lands.
    let position = TasksBoardOrder.position(of: task.id, onto: target, in: shown.filter { $0.status == status })
    if task.status == status {
      guard target != nil, position != task.position else { return }
      do {
        _ = try await model.tasks.move(task, to: status, position: position)
        Haptics.play(.change)
        await load()
      } catch {
        model.show(error)
      }
      return
    }
    guard model.tasks.can.canChangeStatus(task, to: status) else {
      Haptics.play(.error)
      model.show(
        TasksActionError(
          task.status == .done ? "kanban.reopenGate" : status == .done ? "kanban.doneGate" : "db.noPermission"))
      return
    }
    let before = (status: task.status, position: task.position)
    do {
      _ = try await model.tasks.move(task, to: status, position: position)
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
      await load()
    } catch {
      model.show(error)
    }
  }

  private func archive(_ project: TasksProject, _ archived: Bool) async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.setProjectArchived(project.id, archived: archived)
      model.confirm(archived ? tt("project.archived") : tt("project.restored"))
      await model.tasks.refresh()
      if let read = try? await repo.project(project.id) { fetched = read }
    } catch {
      model.show(error)
    }
  }

  private func askDelete(_ project: TasksProject) {
    confirm = AwConfirm(
      title: tt("project.deleteTitle"),
      description: tt("project.deleteBody", ["name": project.name, "tasks": ttn("count.tasks", tasks.count)]),
      confirmLabel: tt("project.delete"), cancelLabel: tt("common.cancel"), danger: true
    ) {
      Task {
        guard let repo = model.tasks.repository else { return }
        do {
          try await repo.deleteProject(project.id)
          model.confirm(tt("project.deleted"))
          await model.tasks.refresh()
          router.go(.home)
        } catch {
          model.show(error)
        }
      }
    }
  }

  /// Follow-ups (follow-up-list.tsx): due to chase, then coming up.
  @ViewBuilder private var followUpList: some View {
    let now = Date()
    let due = followUps.filter { ($0.followUpAt ?? .distantFuture) <= now }
    let later = followUps.filter { ($0.followUpAt ?? .distantFuture) > now }
    if followUps.isEmpty {
      WebEmptyState(
        icon: .phoneCall, title: tt("follow.emptyTitle"),
        description: model.tasks.can.manages ? tt("follow.emptyManager") : tt("follow.emptyMember"))
    } else {
      VStack(alignment: .leading, spacing: 16) {
        if !due.isEmpty { followGroup(tt("follow.dueToChase"), due, due: true, now: now) }
        if !later.isEmpty { followGroup(tt("follow.comingUp"), later, due: false, now: now) }
      }
    }
  }

  /// A group of follow-ups: its title and count, then a card for each, amber
  /// when due to chase (late work), with the day it falls, its status, the
  /// people on it and a manager's reschedule button.
  private func followGroup(_ title: String, _ items: [TaskItem], due: Bool, now: Date) -> some View {
    let manages = model.tasks.can.manages
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Text(title).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
        Text(String(items.count))
          .font(.web(12, .medium, tabular: true))
          .foregroundStyle(palette.slate(600))
          .padding(.horizontal, 6)
          .background(palette.slate(100), in: Capsule())
      }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      ForEach(items) { given in
        // As it will be once a change kept offline is sent (`withPending`).
        let task = TasksOutbox.applied([given], model.tasks.outbox).first ?? given
        let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
        let people = model.tasks.assignees(of: task)
        VStack(alignment: .leading, spacing: 8) {
          Button {
            Haptics.play(.tap)
            router.open(task)
          } label: {
            VStack(alignment: .leading, spacing: 2) {
              Text(task.title).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
              Text(task.followUpNote?.isEmpty == false ? task.followUpNote! : tt("follow.noNote"))
                .font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          HStack(spacing: 10) {
            if let at = task.followUpAt {
              TasksFollowDayBadge(text: TasksWhen.relative(at, now: now), due: due)
                .accessibilityHint(Text(TasksWhen.dateTime(at, now: now)))
            }
            TasksStatusBadge(status: task.status)
            if !people.isEmpty { TasksAssigneeStack(people: people, limit: 2) }
            if manages { TasksRescheduleButton(task: task).padding(.vertical, -6) }
            Spacer(minLength: 0)
          }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(due ? palette[.amber(50)] : palette.surface, in: shape)
        .overlay(shape.strokeBorder(due ? palette[.amber(200)] : palette.slate(200), lineWidth: 1))
        .boxShadow(WebShadow.xs, in: shape)
        .contentShape(shape)
        .contextMenu { TasksTaskMenu(task: task) }
      }
    }
  }

  /// The List view (task-table.tsx): the tasks as rows, in board order or
  /// the Sort menu's; a manager's box on every card to tick them for Move to
  /// or Delete, and their reschedule button; the quick add above them
  /// (project-workspace.tsx, general-tasks.tsx).
  @ViewBuilder private func listView(_ rows: [TaskItem], canTick: Bool, canAdd: Bool) -> some View {
    HStack(spacing: 8) {
      Spacer(minLength: 0)
      // A project's own list, so no sorting by project.
      TasksSortMenu(sort: $sort)
    }
    // A title and Return makes a To Do task here; its expand button opens the whole form.
    if canAdd {
      TasksQuickAdd(projectId: projectId, status: .todo, label: tt("quick.addTask")) {
        Task { await load() }
      }
    }
    if rows.isEmpty {
      // `task-table.tsx`'s own empty state (the Tasks page's chips aren't here).
      WebEmptyState(icon: .listFilter, title: tt("table.noMatch"), description: tt("table.noMatchBody"))
        .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
    } else {
      let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
      // The list's own order (`order("position")`, then the newest first),
      // statuses mixed, as the website's List view has it before any sort.
      let board = rows.sorted { a, b in
        if a.position != b.position { return a.position < b.position }
        return (a.createdAt ?? .distantPast) > (b.createdAt ?? .distantPast)
      }
      LazyVStack(spacing: 0) {
        // Sorted from the board's order, so equal rows keep it.
        ForEach(sort?.apply(board) ?? board) { task in
          // No line saying where it belongs: every row here is in the same place (task-table.tsx).
          TasksTaskCard(
            task: task, selection: canTick ? $chosen : nil, swipeable: true, showsPlace: false, reschedules: canTick,
            ticksApart: true)
        }
      }
      .padding(.top, -1)
      .background(palette.surface, in: shape)
      .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
      .clipShape(shape)
    }
  }

  /// The pulse (project-pulse.tsx): in a card, how much is done, waiting on
  /// review and late, the share done as a figure at the end, and its bar.
  private var pulse: some View {
    let done = tasks.filter { $0.status == .done }.count
    let review = tasks.filter { $0.status == .inReview }.count
    let late = tasks.filter { TasksWhen.overdue($0) }.count
    // `Math.round(done / total * 100)`: the figure, and the bar drawn to it.
    let percent = tasks.isEmpty ? 0 : Int((Double(done) / Double(tasks.count) * 100).rounded())
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .center, spacing: 12) {
        Text(
          ([tt("common.doneOf", ["done": String(done), "total": String(tasks.count)])]
            + (review > 0 ? [tt("pulse.awaiting", ["n": String(review)])] : [])
            + (late > 0 ? [tt("dash.overdueCount", ["n": String(late)])] : []))
            .joined(separator: " · ")
        )
        .font(.web(12, tabular: true))
        .foregroundStyle(palette.slate(500))
        .frame(maxWidth: .infinity, alignment: .leading)
        Text(verbatim: "\(percent)%")
          .font(.web(12, .semibold, tabular: true))
          .foregroundStyle(palette.slate(900))
          .accessibilityHidden(true)
      }
      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule().fill(palette.slate(100))
          Capsule().fill(palette.primarySolid).frame(width: proxy.size.width * CGFloat(min(100, max(0, percent))) / 100)
        }
      }
      .frame(height: 6)
      .accessibilityElement()
      .accessibilityLabel(Text(tt("pulse.label", ["n": String(percent)])))
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.surface, in: shape)
    .border(palette.slate(200), in: shape)
    .boxShadow(WebShadow.xs, in: shape)
  }

  private func load() async {
    if let projectId {
      await loadProject(projectId)
      return
    }
    do {
      tasks = try await model.tasks.generalTasks()
      if let repo = model.tasks.repository {
        followUps = (try? await repo.followUps(generalOnly: true)) ?? followUps
      }
      model.tasks.remember(general: TasksPageCopies.General(tasks: tasks, followUps: followUps))
      failed = false
      offline = false
      loaded = true
    } catch MahamError.offline {
      offline = true
      // The last full read, as it was. With none, "No connection", as a
      // project's: a board of only the viewer's own tasks would get its
      // lists' counts and the "x of y" wrong.
      if let copy = model.tasks.pageCopies.general {
        tasks = copy.tasks
        followUps = copy.followUps
        failed = false
        loaded = true
      } else if !loaded {
        failed = true
      }
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      if !loaded { failed = true } else { model.show(error) }
    }
  }

  /// A project: the project itself first, as the website's page reads it
  /// (`getProject`, then `notFound()` when it isn't there or isn't the
  /// person's to see), then its tasks and members. Without a connection it
  /// says so ("No connection"): this iPhone keeps only the viewer's own
  /// tasks, and a board made of them would get the progress, the counts and
  /// the delete warning wrong. A project read before stays, marked offline.
  private func loadProject(_ projectId: String) async {
    #if DEBUG
      // Preview mode never reaches the network: its sample board is the copy kept here.
      if PreviewMode.isOn {
        tasks = model.tasks.myTasks.filter { $0.projectId == projectId }
        loaded = true
        return
      }
    #endif
    guard let repo = model.tasks.repository else {
      if !loaded { failed = true }
      return
    }
    do {
      guard let found = try await repo.project(projectId) else {
        missing = true
        failed = false
        offline = false
        return
      }
      let work = try await model.tasks.projectTasks(projectId)
      fetched = found
      tasks = work
      missing = false
      failed = false
      offline = false
      loaded = true
    } catch MahamError.offline {
      offline = true
      if !loaded { failed = true }
      return
    } catch is CancellationError {
      // A newer load took over.
      return
    } catch {
      if !loaded { failed = true } else { model.show(error) }
      return
    }
    await readMembers()
  }

  /// The members, for the Members button's count (`tn("count.members", members.length)`);
  /// as they were when they can't be read.
  private func readMembers() async {
    guard let projectId, let repo = model.tasks.repository else { return }
    if let read = try? await repo.projectMembers(projectId) { members = read }
  }
}
