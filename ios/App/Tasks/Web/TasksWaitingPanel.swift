import MahamKit
import SwiftUI

/// Waiting on (waiting-panel.tsx): the tasks this one waits on, the open
/// ones first, and those waiting for it; a manager adds and removes them.
/// A member sees nothing when there is nothing to show.
struct TasksWaitingPanel: View {
  let task: TaskItem
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var links: TasksDependencies?
  @State private var query = ""
  @State private var results: [TaskItem] = []

  private var manages: Bool { model.tasks.can.manages }

  var body: some View {
    // A VStack, not a Group: an empty Group never runs its task.
    VStack(spacing: 0) {
      if let links, manages || !links.waitingOn.isEmpty || !links.holdingUp.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            Text(tt("dependency.title")).font(.web(15, .semibold)).foregroundStyle(palette.slate(900))
            if !links.waitingOn.isEmpty {
              // Plain grey either way, as the website's.
              Text(
                links.openCount == 0
                  ? tt("dependency.allDone") : tt("dependency.openCount", ["n": String(links.openCount)])
              )
              .font(.web(12, tabular: true))
              .foregroundStyle(palette.slate(500))
            }
          }
          ForEach(links.waitingOn) { ref in row(ref, removable: manages) }
          if manages {
            TextInput(text: $query, placeholder: tt("dependency.find"), leadingIcon: .search)
            if !results.isEmpty {
              Text(tt("dependency.results")).font(.web(12, .medium)).foregroundStyle(palette.slate(500))
              ForEach(results) { found in
                Button {
                  Task { await add(found) }
                } label: {
                  HStack(spacing: 8) {
                    TasksStatusBadge(status: found.status)
                    // Its title, and where it lives: its project, or General.
                    VStack(alignment: .leading, spacing: 0) {
                      Text(found.title).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
                      Text(place(found)).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    IconView(.plus, size: 14).foregroundStyle(palette.primary(600))
                  }
                  .frame(minHeight: 40)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
              }
            }
          }
          if !links.holdingUp.isEmpty {
            Text(tt("dependency.holdingUp")).font(.web(13, .semibold)).foregroundStyle(palette.slate(700))
              .padding(.top, 4)
            ForEach(links.holdingUp) { ref in row(ref, removable: false) }
          }
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
      }
    }
    .task { await load() }
    .task(id: query) { await search() }
  }

  private func row(_ ref: TasksTaskRef, removable: Bool) -> some View {
    HStack(spacing: 8) {
      Button {
        Task {
          if let found = try? await model.tasks.task(ref.id) { router.open(found) }
        }
      } label: {
        HStack(spacing: 8) {
          TasksStatusBadge(status: ref.status)
          Text(ref.title)
            .font(.web(14))
            .foregroundStyle(ref.status == .done ? palette.slate(500) : palette.slate(900))
            .strikethrough(ref.status == .done)
            .lineLimit(1)
          Spacer(minLength: 0)
        }
        .frame(minHeight: 40)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if removable {
        WebButton(icon: .x, label: tt("dependency.remove", ["title": ref.title])) { Task { await remove(ref) } }
      }
    }
  }

  /// The project's name; General for none; "Project" for one not in the list (archived).
  private func place(_ found: TaskItem) -> String {
    guard let id = found.projectId else { return tt("common.general") }
    return model.tasks.project(id)?.name ?? tt("common.project")
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    do {
      links = try await repo.dependencies(of: task.id)
    } catch is CancellationError {
      // The task closed, or a newer read took over.
    } catch MahamError.offline {
      // No connection: the offline bar says so; a task opened from the copy kept here has no links to show.
    } catch {
      // waiting-panel.tsx's `load`: the website's toast.
      model.toast = Toast(kind: .error, message: tt("common.somethingWrong"))
    }
  }

  private func search() async {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard manages, TasksSearchText.isSearchable(term), let repo = model.tasks.repository else {
      results = []
      return
    }
    try? await Task.sleep(for: .milliseconds(250))
    guard !Task.isCancelled else { return }
    let linked = Set((links?.waitingOn ?? []).map(\.id))
    results = await repo.searchEverything(term).tasks.filter { $0.id != task.id && !linked.contains($0.id) }
  }

  private func add(_ other: TaskItem) async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.addDependency(task.id, waitsOn: other.id)
      query = ""
      results = []
      Haptics.play(.success)
      await load()
    } catch {
      model.show(error)
    }
  }

  private func remove(_ ref: TasksTaskRef) async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.removeDependency(task.id, waitsOn: ref.id)
      links?.waitingOn.removeAll { $0.id == ref.id }
    } catch {
      model.show(error)
    }
  }
}
