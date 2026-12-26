import MahamKit
import SwiftUI

/// "New project" and "Edit project" (project-dialog.tsx): its name and what it is for.
/// Typing stops at the fields' limits (`maxLength`); a problem shows under
/// its field and in the form, as the website's dialog shows them, not as a toast.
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
  /// `FormError` and each field's `FieldError` (message keys by field: "name", "description").
  @State private var formError: String?
  @State private var fieldErrors: [String: String] = [:]

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(project == nil ? tt("project.newDesc") : tt("project.editDesc"))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
          if let formError { AwFormError(text: formError) }
          Field(tt("project.name"), error: fieldErrors["name"].map { tt($0) }) {
            TextInput(text: $name, placeholder: tt("project.namePlaceholder"))
          }
          Field(tt("task.description"), error: fieldErrors["description"].map { tt($0) }) {
            TextField(tt("project.descPlaceholder"), text: $words, axis: .vertical)
              .font(.web(15))
              .lineLimit(3...8)
              .padding(.horizontal, 12)
              .padding(.vertical, 10)
              .modifier(InputChrome(focused: false))
          }
          // Not held back for a blank name: Save then says what is missing, as the website's does.
          WebButton(project == nil ? tt("project.create") : tt("task.saveChanges"), loading: saving) {
            Task { await save() }
          }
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
    // The inputs' `maxLength` (120 and 2000): typing stops there.
    .onChange(of: name) { _, typed in
      if typed.utf16.count > TasksProjectForm.nameLimit {
        name = TasksNoteLimits.clip(typed, to: TasksProjectForm.nameLimit)
      }
    }
    .onChange(of: words) { _, typed in
      if typed.utf16.count > TasksProjectForm.descriptionLimit {
        words = TasksNoteLimits.clip(typed, to: TasksProjectForm.descriptionLimit)
      }
    }
  }

  private func save() async {
    guard let repo = model.tasks.repository, let me = model.tasks.me, !saving else { return }
    // `projectSchema` first: "Check the fields below." and each field's problem under it.
    let problems = TasksProjectForm.problems(name: name, description: words)
    fieldErrors = problems
    guard problems.isEmpty else {
      formError = tt("action.checkFields")
      return
    }
    formError = nil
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
      // The database's answer in the form (`FormError`), as the website's dialog keeps it.
      formError = model.message(for: error)
    }
  }
}

/// "Project members" (project-members.tsx): who can see it, by name, each
/// with their job title (or email); a manager adds and removes people.
/// Members that could not be read are said to be, with Try again, and no one
/// is offered to add: an empty list would put the whole team under "Add someone".
struct TasksMembersSheet: View {
  let projectId: String
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var members: [TasksProfile] = []
  @State private var loaded = false
  @State private var failed = false
  @State private var offline = false
  /// The person being added or removed.
  @State private var pending: String?

  var body: some View {
    let manages = model.tasks.can.manages
    let others = model.tasks.team.filter { person in !members.contains { $0.id == person.id } }
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          Text(tt("members.onlyThese") + " " + (manages ? tt("members.autoAdded") : tt("members.askManager")))
            .font(.web(13))
            .foregroundStyle(palette.slate(500))
          if !loaded {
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
            } else {
              Spinner().frame(maxWidth: .infinity).padding(.vertical, 24)
            }
          } else {
            if members.isEmpty {
              Text(tt("members.nobody")).font(.web(14)).foregroundStyle(palette.slate(500))
            }
            ForEach(members) { person in
              HStack(spacing: 10) {
                AvatarView(profile: person, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                  Text(person.displayName).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
                  Text(person.jobTitle ?? person.email).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if manages {
                  WebButton(
                    icon: .userMinus, label: tt("assign.remove", ["name": person.displayName]),
                    loading: pending == person.id
                  ) {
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
                    if pending == person.id {
                      SpinningIcon(size: 16).foregroundStyle(palette.slate(500))
                    } else {
                      IconView(.userPlus, size: 16).foregroundStyle(palette.primary(600))
                    }
                  }
                  .frame(minHeight: 44)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(pending == person.id)
                .accessibilityHint(Text(tt("members.addTo")))
              }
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

  /// The members, by name (`getProjectMembers`); not read, it says so.
  private func load() async {
    guard let repo = model.tasks.repository else {
      failed = true
      return
    }
    do {
      members = try await repo.projectMembers(projectId)
      failed = false
      loaded = true
    } catch is CancellationError {
      // The sheet went away.
    } catch {
      offline = (error as? MahamError) == .offline
      failed = true
    }
  }

  private func add(_ person: TasksProfile) async {
    guard let repo = model.tasks.repository, let me = model.tasks.me, loaded else { return }
    pending = person.id
    defer { pending = nil }
    do {
      try await repo.addProjectMember(projectId, userId: person.id, by: me.id)
      members = TasksProfile.byName(members + [person])
      Haptics.play(.success)
      model.confirm(tt("members.canSee", ["name": person.displayName]))
    } catch {
      model.show(error)
    }
  }

  private func remove(_ person: TasksProfile) async {
    guard let repo = model.tasks.repository else { return }
    pending = person.id
    defer { pending = nil }
    do {
      try await repo.removeProjectMember(projectId, userId: person.id)
      members.removeAll { $0.id == person.id }
      model.confirm(tt("members.removed", ["name": person.displayName]), haptic: .delete)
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
              // `aria-expanded`, as the drawer's groups say it.
              .accessibilityValue(Text(showsEarlier ? t("Open") : t("Closed")))
              if showsEarlier {
                ForEach(earlier) { update in entry(update) }
              }
            }
          } else {
            Text(tt("health.none")).font(.web(13)).foregroundStyle(palette.slate(500))
            // Only to those who may post one: not on an archived project (`canPost`).
            if can.manages && project.archivedAt == nil {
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
        TasksStatusPill(status: update.status)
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
          // The website's button is "Withdraw", the one thing this menu does.
          .accessibilityLabel(Text(tt("health.withdraw")))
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

/// A project status's pill (project-status.tsx's `StatusPill`), with its dot.
/// On track is grey on purpose: amber is kept for late and urgent work; At
/// risk is that (amber on its surface), and Off track more of it (solid amber).
struct TasksStatusPill: View {
  /// "on_track", "at_risk" or "off_track".
  let status: String
  @Environment(\.palette) private var palette

  var body: some View {
    let colors = self.colors
    HStack(spacing: 6) {
      Circle().fill(colors.dot).frame(width: 6, height: 6).accessibilityHidden(true)
      Text(tt("health.\(status)"))
    }
    .font(.web(12, .medium))
    .lineLimit(1)
    .fixedSize()
    .foregroundStyle(colors.text)
    .padding(.horizontal, 8)
    .padding(.vertical, 2)
    .background(colors.fill, in: Capsule())
    .border(colors.ring, in: Capsule())
  }

  /// `--warning` is amber-700, its surface amber-50 and border amber-200;
  /// `text-background` is the page's colour on a phone.
  private var colors: (fill: Color, text: Color, ring: Color, dot: Color) {
    switch status {
    case "off_track": (palette[.amber(700)], palette.page, palette[.amber(700)], palette.page)
    case "at_risk": (palette[.amber(50)], palette[.amber(700)], palette[.amber(200)], palette[.amber(700)])
    default: (palette.slate(100), palette.slate(700), palette.slate(500).opacity(0.1), palette.slate(400))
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
