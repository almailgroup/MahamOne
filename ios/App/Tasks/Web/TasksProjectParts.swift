import MahamKit
import SwiftUI

/// "New project" and "Edit project" (project-dialog.tsx): its name and what it is for.
struct TasksProjectSheet: View {
  /// nil: a new project.
  let project: TasksProject?
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var name = ""
  @State private var words = ""
  @State private var saving = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(project == nil ? tt("project.newDesc") : tt("project.editDesc"))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
          Field(tt("project.name")) {
            TextInput(text: $name, placeholder: tt("project.namePlaceholder"))
          }
          Field(tt("task.description")) {
            TextField(tt("project.descPlaceholder"), text: $words, axis: .vertical)
              .font(.web(15))
              .lineLimit(3...8)
              .padding(.horizontal, 12)
              .padding(.vertical, 10)
              .modifier(InputChrome(focused: false))
          }
          WebButton(project == nil ? tt("project.create") : tt("task.saveChanges"), loading: saving) {
            Task { await save() }
          }
          .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(project == nil ? tt("nav.newProject") : tt("project.edit"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button(tt("common.cancel")) { dismiss() } }
      }
    }
    .presentationDetents([.medium, .large])
    .onAppear {
      name = project?.name ?? ""
      words = project?.description ?? ""
    }
  }

  private func save() async {
    guard let repo = model.tasks.repository, let me = model.tasks.me, !saving else { return }
    saving = true
    defer { saving = false }
    do {
      if let project {
        try await repo.updateProject(project.id, name: name, description: words)
        model.confirm(tt("project.updated"))
        await model.tasks.refresh()
        router.reload()
      } else {
        let id = try await repo.createProject(name: name, description: words, by: me.id)
        model.confirm(tt("project.created"))
        await model.tasks.refresh()
        router.go(.project(id))
      }
      Haptics.play(.success)
      dismiss()
    } catch {
      model.show(error)
    }
  }
}

/// "Project members": who can see it; a manager adds and removes people.
struct TasksMembersSheet: View {
  let projectId: String
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var members: [TasksProfile] = []
  @State private var loaded = false

  var body: some View {
    let manages = model.tasks.can.manages
    let others = model.tasks.team.filter { person in !members.contains { $0.id == person.id } }
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          Text(tt("members.onlyThese") + " " + (manages ? tt("members.autoAdded") : tt("members.askManager")))
            .font(.web(13))
            .foregroundStyle(palette.slate(500))
          if loaded && members.isEmpty {
            Text(tt("members.nobody")).font(.web(14)).foregroundStyle(palette.slate(500))
          }
          ForEach(members) { person in
            HStack(spacing: 10) {
              AvatarView(profile: person, size: 28)
              Text(person.displayName).font(.web(14)).foregroundStyle(palette.slate(900))
              Spacer(minLength: 0)
              if manages {
                WebButton(icon: .x, label: tt("assign.remove", ["name": person.displayName])) {
                  Task { await remove(person) }
                }
              }
            }
          }
          if manages {
            Divider()
            Text(tt("members.addSomeone")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
            if others.isEmpty {
              Text(tt("members.everyone")).font(.web(13)).foregroundStyle(palette.slate(500))
            }
            ForEach(others) { person in
              Button {
                Task { await add(person) }
              } label: {
                HStack(spacing: 10) {
                  AvatarView(profile: person, size: 28)
                  Text(person.displayName).font(.web(14)).foregroundStyle(palette.slate(900))
                  Spacer(minLength: 0)
                  IconView(.userPlus, size: 16).foregroundStyle(palette.primary(600))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityHint(Text(tt("members.addTo")))
            }
          }
        }
        .padding(20)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(tt("members.title"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button(tt("common.done")) { dismiss() } }
      }
    }
    .presentationDetents([.medium, .large])
    .task { await load() }
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    members = (try? await repo.projectMembers(projectId)) ?? members
    loaded = true
  }

  private func add(_ person: TasksProfile) async {
    guard let repo = model.tasks.repository, let me = model.tasks.me else { return }
    do {
      try await repo.addProjectMember(projectId, userId: person.id, by: me.id)
      members.append(person)
      Haptics.play(.success)
      model.confirm(tt("members.canSee", ["name": person.displayName]))
    } catch {
      model.show(error)
    }
  }

  private func remove(_ person: TasksProfile) async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.removeProjectMember(projectId, userId: person.id)
      members.removeAll { $0.id == person.id }
      model.confirm(tt("members.removed", ["name": person.displayName]))
    } catch {
      model.show(error)
    }
  }
}

/// A project's status (project-status.tsx): the latest update with its pill
/// and byline, Post update for a manager, Withdraw for its author or an
/// admin, and the earlier ones folded away.
struct TasksProjectStatusCard: View {
  let project: TasksProject
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var updates: [TasksStatusUpdate]?
  @State private var failed = false
  @State private var posting = false
  @State private var showsEarlier = false

  var body: some View {
    let can = model.tasks.can
    Card {
      CardHeader(tt("health.title")) {
        if can.manages && project.archivedAt == nil {
          WebButton(tt("health.post"), icon: .plus, variant: .outline, size: .sm) { posting = true }
        }
      }
      VStack(alignment: .leading, spacing: 10) {
        if failed {
          Text(tt("health.unavailable")).font(.web(13)).foregroundStyle(palette.slate(500))
        } else if let updates {
          if let latest = updates.first {
            entry(latest)
            let earlier = Array(updates.dropFirst())
            if !earlier.isEmpty {
              Button {
                withAnimation(WebMotion.standard) { showsEarlier.toggle() }
              } label: {
                HStack(spacing: 4) {
                  IconView(showsEarlier ? .chevronDown : .chevronRight, size: 14).flipsForRightToLeftLayoutDirection(true)
                  Text(tt("health.earlier", ["n": String(earlier.count)]))
                }
                .font(.web(13, .medium))
                .foregroundStyle(palette.slate(600))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              if showsEarlier {
                ForEach(earlier) { update in entry(update) }
              }
            }
          } else {
            Text(tt("health.none")).font(.web(13)).foregroundStyle(palette.slate(500))
            if can.manages {
              Text(tt("health.noneHint")).font(.web(12)).foregroundStyle(palette.slate(500))
            }
          }
        } else {
          Spinner()
        }
      }
      .padding(16)
    }
    .task(id: router.reloadTick) { await load() }
    .sheet(isPresented: $posting, onDismiss: { Task { await load() } }) {
      TasksStatusPostSheet(projectId: project.id).environment(model)
    }
  }

  private func entry(_ update: TasksStatusUpdate) -> some View {
    let mine = update.authorId == model.tasks.me?.id
    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Badge(
          tt("health.\(update.status)"),
          tone: update.status == "off_track" ? .red : update.status == "at_risk" ? .amber : .green)
        Text(tt("health.by", ["name": update.author?.name ?? "—", "when": TasksWhen.relative(update.createdAt)]))
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
        Spacer(minLength: 0)
        if mine || model.tasks.can.isAdmin {
          Menu {
            Button(tt("health.withdraw"), role: .destructive) { Task { await withdraw(update) } }
          } label: {
            IconView(.moreHorizontal, size: 16).foregroundStyle(palette.slate(500)).frame(width: 32, height: 32)
          }
        }
      }
      Text(update.body).font(.web(14)).foregroundStyle(palette.slate(800)).textSelection(.enabled)
    }
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    if let read = await repo.statusUpdates(project.id) {
      updates = read
      failed = false
    } else {
      failed = true
    }
  }

  private func withdraw(_ update: TasksStatusUpdate) async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.withdrawStatusUpdate(update.id)
      updates?.removeAll { $0.id == update.id }
      model.confirm(tt("health.withdrawn"))
    } catch {
      model.show(error)
    }
  }
}

/// "Post update": On track, At risk or Off track, and why.
private struct TasksStatusPostSheet: View {
  let projectId: String
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var status = "on_track"
  @State private var words = ""
  @State private var sending = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Field(tt("health.pick")) {
            Segmented(
              selection: $status,
              options: TasksStatusUpdate.statuses.map { SegmentOption($0, tt("health.\($0)")) })
          }
          TextField(tt("health.placeholder"), text: $words, axis: .vertical)
            .font(.web(15))
            .lineLimit(4...10)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .modifier(InputChrome(focused: false))
          WebButton(tt("health.submit"), loading: sending) { Task { await post() } }
            .disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(tt("health.post"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button(tt("common.cancel")) { dismiss() } }
      }
    }
    .presentationDetents([.medium, .large])
  }

  private func post() async {
    guard let repo = model.tasks.repository, let me = model.tasks.me, !sending else { return }
    sending = true
    defer { sending = false }
    do {
      try await repo.postStatusUpdate(projectId, status: status, body: words, by: me.id)
      Haptics.play(.success)
      model.confirm(tt("health.posted"))
      dismiss()
    } catch {
      model.show(error)
    }
  }
}
