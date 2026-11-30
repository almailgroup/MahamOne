import MahamKit
import SwiftUI

/// A project's or the General list's filter bar (task-filter-bar.tsx):
/// status, priority, who, label, Clear, "n of m" and Export.
struct TasksFilterBar: View {
  @Binding var filters: TasksListFilters
  let shown: Int
  let total: Int
  let onExport: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      FlowLayout(spacing: 8, lineSpacing: 8) {
        menu(
          filters.status.map { tt("status.\($0.rawValue)") } ?? tt("filter.allStatuses"),
          active: filters.status != nil, label: tt("sort.status")
        ) {
          choice(tt("filter.allStatuses"), on: filters.status == nil) { filters.status = nil }
          ForEach(TaskStatus.allCases, id: \.self) { status in
            choice(tt("status.\(status.rawValue)"), on: filters.status == status) { filters.status = status }
          }
        }
        menu(
          filters.priority.map { tt("priority.\($0.rawValue)") } ?? tt("filter.allPriorities"),
          active: filters.priority != nil, label: tt("sort.priority")
        ) {
          choice(tt("filter.allPriorities"), on: filters.priority == nil) { filters.priority = nil }
          ForEach(TaskPriority.allCases, id: \.self) { priority in
            choice(tt("priority.\(priority.rawValue)"), on: filters.priority == priority) { filters.priority = priority }
          }
        }
        menu(assigneeTitle, active: filters.assignee != nil, label: tt("filter.assignee")) {
          choice(tt("filter.anyone"), on: filters.assignee == nil) { filters.assignee = nil }
          choice(tt("filter.unassigned"), on: filters.assignee == TasksListFilters.unassigned) {
            filters.assignee = TasksListFilters.unassigned
          }
          ForEach(people) { person in
            choice(person.displayName, on: filters.assignee == person.id) { filters.assignee = person.id }
          }
        }
        if !model.tasks.labels.isEmpty {
          menu(labelTitle, active: filters.label != nil, label: tt("label.filter")) {
            choice(tt("label.any"), on: filters.label == nil) { filters.label = nil }
            ForEach(model.tasks.labels) { label in
              choice(label.name, on: filters.label == label.id) { filters.label = label.id }
            }
          }
        }
        if filters.isActive {
          WebButton(tt("common.clear"), icon: .x, variant: .ghost, size: .sm) {
            Haptics.play(.selection)
            filters = TasksListFilters()
          }
        }
      }
      HStack(spacing: 8) {
        Text(tt("browser.countOf", ["shown": String(shown), "total": String(total)]))
          .font(.web(12, tabular: true))
          .foregroundStyle(palette.slate(500))
        Spacer(minLength: 0)
        if shown > 0 {
          WebButton(icon: .download, label: tt("browser.exportLabel"), variant: .outline, size: .iconSmall) { onExport() }
        }
      }
    }
  }

  private var people: [TasksProfile] {
    model.tasks.team.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
  }

  private var assigneeTitle: String {
    switch filters.assignee {
    case nil: tt("filter.anyone")
    case .some(TasksListFilters.unassigned): tt("filter.unassigned")
    case let id?: model.tasks.profile(id)?.displayName ?? tt("filter.assignee")
    }
  }

  private var labelTitle: String {
    filters.label.flatMap { model.tasks.label($0)?.name } ?? tt("label.filter")
  }

  private func choice(_ title: String, on: Bool, _ pick: @escaping () -> Void) -> some View {
    Button {
      Haptics.play(.selection)
      pick()
    } label: {
      if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
  }

  private func menu<Items: View>(
    _ title: String, active: Bool, label: String, @ViewBuilder items: () -> Items
  ) -> some View {
    Menu {
      items()
    } label: {
      HStack(spacing: 4) {
        Text(title).lineLimit(1)
        IconView(.chevronDown, size: 12)
      }
      .font(.web(12, .medium))
      .foregroundStyle(active ? palette.primary(700) : palette.slate(700))
      .padding(.horizontal, 10)
      .frame(height: 32)
      .background(active ? palette.primary(50) : palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous)
          .strokeBorder(active ? palette.primary(200) : palette.slate(200))
      )
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .accessibilityLabel(Text("\(label): \(title)"))
  }
}

/// "{n} selected", Move to, Delete, Clear selection (bulk-action-bar.tsx):
/// for the tasks ticked on a list. `onDone` closes the choosing.
struct TasksBulkBar: View {
  let tasks: [TaskItem]
  let onClear: () -> Void
  let onDone: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  /// One bulk action at a time: a second tap would act on what is already gone.
  @State private var busy = false

  var body: some View {
    StickyActions {
      Text(ttn("count.selected", tasks.count)).font(.web(13, .medium)).foregroundStyle(palette.slate(700))
      Spacer(minLength: 0)
      Menu {
        ForEach(TaskStatus.allCases, id: \.self) { status in
          Button(tt("status.\(status.rawValue)")) { Task { await move(to: status) } }
            .disabled(status == .done && !model.tasks.can.canComplete)
        }
      } label: {
        Text(tt("task.moveTo")).font(.web(14, .medium)).padding(.horizontal, 12).frame(minHeight: 40)
      }
      .disabled(busy)
      WebButton(tt("common.delete"), icon: .trash2, variant: .outline, loading: busy) { Task { await delete() } }
      WebButton(icon: .x, label: tt("bulk.clearSelection")) { onClear() }
    }
  }

  private func move(to status: TaskStatus) async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    let start = (Date().timeIntervalSince1970 * 1000).rounded()
    var failed = 0
    for (index, task) in tasks.enumerated() {
      do {
        _ = try await model.tasks.move(task, to: status, position: start + Double(index))
      } catch {
        failed += 1
      }
    }
    onDone()
    router.reload()
    if failed > 0 {
      model.toast = Toast(kind: .error, message: tt("table.partialFail", ["tasks": ttn("count.tasks", failed)]))
    } else {
      Haptics.play(.success)
      model.confirm(
        tt("table.movedTo", ["tasks": ttn("count.tasks", tasks.count), "status": tt("status.\(status.rawValue)")]))
    }
  }

  private func delete() async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    var gone: [TaskItem] = []
    for task in tasks {
      if (try? await model.tasks.trash(task)) != nil { gone.append(task) }
    }
    onDone()
    router.reload()
    let partial = gone.count < tasks.count
    guard !gone.isEmpty else {
      model.toast = Toast(
        kind: .error, message: tt("table.partialFail", ["tasks": ttn("count.tasks", tasks.count - gone.count)]))
      return
    }
    Haptics.play(.warning)
    let model = model
    let router = router
    // Some could not be deleted: said in the same toast as the Undo of the rest.
    let message =
      partial
      ? tt("table.partialFail", ["tasks": ttn("count.tasks", tasks.count - gone.count)])
      : tt("table.deleted", ["tasks": ttn("count.tasks", gone.count)])
    model.toast = Toast(
      kind: partial ? .error : .success, message: message,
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
}

/// `tasksToCsv`, shared from the iPhone: "<title>-2026-11-29.csv".
enum TasksExport {
  @MainActor
  static func share(_ rows: [TaskItem], title: String, model: AppModel) {
    let header = ["title", "project", "status", "priority", "due", "assignees", "created", "description"]
      .reduce(into: [String: String]()) { $0[$1] = tt("csv.\($1)") }
    let csv = TasksCsv.tasks(
      rows, header: header, status: { tt("status.\($0.rawValue)") }, priority: { tt("priority.\($0.rawValue)") },
      assignees: { model.tasks.assignees(of: $0).map(\.displayName) },
      projectName: { model.tasks.project($0)?.name ?? tt("common.general") })
    do {
      let url = try AppFiles.write(
        Data(csv.utf8), name: TasksCsv.filename(title), type: "text/csv", key: "export-\(UUID().uuidString)")
      Presenter.share(url, text: "") { _ in }
    } catch {
      model.show(error)
    }
  }
}

/// Quick capture at the foot of a board's list (quick-add-task.tsx): a title
/// and Return makes the task in that status and keeps the box open for the
/// next; the form for one that needs more than a title is a tap away.
struct TasksQuickAdd: View {
  let projectId: String?
  let status: TaskStatus
  /// "Add task to {column}".
  let label: String
  let onAdded: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var open = false
  @State private var title = ""
  @State private var saving = false
  @FocusState private var focused: Bool

  var body: some View {
    if open {
      HStack(spacing: 6) {
        TextInput(text: $title, placeholder: tt("quick.placeholder"), submitLabel: .done) {
          Task { await add() }
        }
        .focused($focused)
        WebButton(icon: .expand, label: tt("palette.newTask"), variant: .ghost, size: .iconSmall) {
          open = false
          // What was typed goes with it.
          router.create(in: projectId, status: status, title: title.trimmingCharacters(in: .whitespacesAndNewlines))
          title = ""
        }
        WebButton(icon: .x, label: tt("common.cancel"), variant: .ghost, size: .iconSmall) {
          title = ""
          open = false
        }
      }
      .onAppear { focused = true }
    } else {
      Button {
        Haptics.play(.open)
        open = true
      } label: {
        HStack(spacing: 6) {
          IconView(.plus, size: 14)
          Text(label)
        }
        .font(.web(13, .medium))
        .foregroundStyle(palette.slate(600))
        .frame(minHeight: 44)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }

  private func add() async {
    let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, !saving else { return }
    saving = true
    defer { saving = false }
    do {
      _ = try await model.tasks.create(TaskDraft(title: text, status: status, projectId: projectId))
      title = ""
      focused = true
      Haptics.play(.success)
      onAdded()
    } catch {
      model.show(error)
    }
  }
}
