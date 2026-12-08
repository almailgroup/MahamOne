import MahamKit
import SwiftUI

// My List as tasks.mahamone.com shows it on a phone (my-list.tsx,
// note-editor.tsx, share-note-dialog.tsx): your notes and the ones shared
// with you, pinned first; a note is a title, to-do lines and a body, saved
// as you type, and can be shared with people on the team.

/// The list of notes.
struct TasksMyListPage: View {
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var notes: [TasksNote] = []
  @State private var query = ""
  @State private var loaded = false
  @State private var failed = false
  @State private var offline = false
  @State private var creating = false

  var body: some View {
    let me = model.tasks.me?.id ?? ""
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let shown = notes.filter { $0.matches(term) }
    WebPage(spacing: 16, refresh: { await load() }) {
      TasksPageHeader(icon: .listChecks, title: tt("nav.myList")) {
        WebButton(tt("notes.new"), icon: .plus, loading: creating) { Task { await create() } }
      }
      if !loaded {
        if failed {
          WebEmptyState(
            icon: offline ? .wifiOff : .triangleAlert, title: offline ? tt("offline.heading") : tt("error.title"),
            description: offline ? tt("offline.body") : tt("error.body")
          ) {
            WebButton(tt("error.retry"), variant: .outline) { Task { await load() } }
          }
        } else {
          Spinner().frame(maxWidth: .infinity).padding(.vertical, 40)
        }
      } else {
        TextInput(text: $query, placeholder: tt("notes.search"), leadingIcon: .search)
        if notes.isEmpty {
          WebEmptyState(icon: .listChecks, title: tt("notes.none"), description: tt("notes.startOne")) {
            WebButton(tt("notes.new"), icon: .plus, variant: .outline) { Task { await create() } }
          }
        } else if shown.isEmpty {
          WebEmptyState(
            icon: .search, title: tt("browser.noMatches"), description: tt("palette.noMatch", ["query": term]))
        } else {
          let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
          VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, note in
              row(note, me: me)
                .overlay(alignment: .top) {
                  if index > 0 { Rectangle().fill(palette.slate(100)).frame(height: 1) }
                }
            }
          }
          .background(palette.surface, in: shape)
          .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
          .clipShape(shape)
        }
      }
    }
    .task(id: router.reloadTick) { await load() }
  }

  private func row(_ note: TasksNote, me: String) -> some View {
    let mine = note.isMine(me)
    let preview = note.preview(allDone: tt("notes.allDone")) ?? tt("notes.noText")
    let ownerName = note.owner?.fullName ?? tt("notes.shared")
    let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
    return Button {
      Haptics.play(.tap)
      router.push(.note(note.id))
    } label: {
      HStack(alignment: .top, spacing: 10) {
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            if note.pinned {
              IconView(.pin, size: 12).foregroundStyle(palette.primary(600)).accessibilityHidden(true)
            }
            Text(title.isEmpty ? tt("notes.new") : title)
              .font(.web(14, .medium))
              .foregroundStyle(title.isEmpty ? palette.slate(500) : palette.slate(900))
              .lineLimit(1)
          }
          if mine ? !note.sharedWith.isEmpty : true {
            HStack(spacing: 4) {
              IconView(.users, size: 12)
              Text(
                mine
                  ? tt("notes.sharedWith", ["n": String(note.sharedWith.count)])
                  : tt("notes.sharedBy", ["name": note.owner?.fullName ?? tt("activity.someone")]))
            }
            .font(.web(12))
            .foregroundStyle(palette.primary(700))
          }
          Text(mine ? preview : "\(ownerName) · \(preview)")
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let updated = note.updatedAt {
          Text(TasksWhen.noteDay(updated)).font(.web(12)).foregroundStyle(palette.slate(400))
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressedFill(radius: 0, color: .slate(50)))
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    do {
      notes = try await repo.notes()
      failed = false
      loaded = true
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      offline = (error as? MahamError) == .offline
      if !loaded { failed = true } else { model.show(error) }
    }
  }

  /// `notes.new`: an empty note, opened.
  private func create() async {
    guard let repo = model.tasks.repository, let me = model.tasks.me, !creating else { return }
    creating = true
    defer { creating = false }
    do {
      let note = try await repo.createNote(userId: me.id)
      Haptics.play(.success)
      notes.insert(note, at: notes.firstIndex { !$0.pinned } ?? notes.count)
      router.push(.note(note.id))
    } catch {
      model.show(error)
    }
  }
}

// MARK: A note

/// A note: its title, to-do lines and body, saved 700ms after typing stops.
struct TasksNotePage: View {
  let id: String
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @Environment(\.scenePhase) private var scenePhase
  @State private var note: TasksNote?
  /// The shared list's live channel was joined before: joined again (after
  /// the app was away, or the socket dropped), the list is read again.
  @State private var joinedBefore = false
  @State private var title = ""
  @State private var bodyText = ""
  @State private var items: [TasksNoteItem] = []
  @State private var saved: (title: String, body: String) = ("", "")
  @State private var saving: SaveState = .idle
  /// The save being sent: one at a time, and not stopped by typing on or
  /// by leaving the page (the website lets a started save finish).
  @State private var inFlight: Task<Void, Never>?
  @State private var loaded = false
  @State private var gone = false
  /// The note couldn't be read (and whether for want of a connection).
  @State private var failed = false
  @State private var offline = false
  /// A line is being added: one at a time (`adding`).
  @State private var adding = false
  @State private var sharing = false
  @State private var confirm: AwConfirm?
  @State private var focusLine: String?

  enum SaveState { case idle, saving, saved }

  var body: some View {
    let me = model.tasks.me?.id ?? ""
    WebPage(spacing: 16) {
      Button {
        Haptics.play(.tap)
        if !router.path.isEmpty { router.path.removeLast() }
      } label: {
        HStack(spacing: 6) {
          IconView(.arrowLeft, size: 16).flipsForRightToLeftLayoutDirection(true)
          Text(tt("notes.notes"))
        }
        .font(.web(14, .medium))
        .foregroundStyle(palette.slate(600))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(tt("notes.back")))
      if gone {
        WebEmptyState(icon: .stickyNote, title: tt("notes.none"), description: tt("action.noteGone"))
      } else if !loaded {
        if failed {
          TasksNoteReadFailed(offline: offline) { Task { await load() } }
        } else {
          Spinner().frame(maxWidth: .infinity).padding(.vertical, 40)
        }
      } else if let note {
        toolbar(note, me: me)
        editor
      }
    }
    .task { await load() }
    // Live only while the list is shared (`enabled: shared`): from the
    // first person added, until the last is removed; put down in the
    // background, as the shell's channels are.
    .task(id: loaded && isShared(me) && scenePhase != .background ? me : "") {
      guard loaded, isShared(me), scenePhase != .background else { return }
      await follow(me: me)
    }
    // Autosave: 700ms after the title or body stop changing.
    .task(id: "\(title)\u{1}\(bodyText)") {
      guard loaded, title != saved.title || bodyText != saved.body else { return }
      try? await Task.sleep(for: .milliseconds(700))
      guard !Task.isCancelled else { return }
      startSave()
    }
    .onDisappear {
      if loaded && (title != saved.title || bodyText != saved.body) { startSave() }
    }
    .sheet(isPresented: $sharing) {
      if let note {
        TasksShareNoteSheet(
          note: note, onChange: { updated in self.note = updated },
          onLeft: { if !router.path.isEmpty { router.path.removeLast() } }
        )
        .environment(model)
      }
    }
    .awConfirm($confirm)
    .onDisappear { router.reload() }
  }

  /// Pin, share, the save state, and ⋯ (clear ticked lines, delete).
  private func toolbar(_ note: TasksNote, me: String) -> some View {
    let mine = note.isMine(me)
    return FlowLayout(spacing: 8, lineSpacing: 8) {
      WebButton(
        note.pinned ? tt("notes.unpinShort") : tt("notes.pinShort"), icon: note.pinned ? .pinOff : .pin,
        variant: .outline, size: .sm
      ) { Task { await pin(!note.pinned) } }
      WebButton(
        note.sharedWith.isEmpty ? tt("share.short") : ttn("share.sharedWith", note.sharedWith.count), icon: .users,
        variant: .outline, size: .sm
      ) { sharing = true }
      Menu {
        Button {
          Task { await clearTicked() }
        } label: {
          Label(tt("notes.clearTicked"), systemImage: "checklist.checked")
        }
        .disabled(!items.contains(where: \.done))
        if mine {
          Button(role: .destructive) {
            askDelete(note)
          } label: {
            Label(tt("notes.delete"), systemImage: "trash")
          }
        } else {
          Button {} label: { Label(tt("notes.onlyOwnerDeletes"), systemImage: "trash") }
            .disabled(true)
        }
      } label: {
        IconView(.moreHorizontal, size: 16)
          .foregroundStyle(palette.slate(600))
          .frame(width: 36, height: 32)
          .glassButtonLabel()
          .frame(minWidth: 44, minHeight: 44)
          .contentShape(Rectangle())
      }
      .accessibilityLabel(Text(tt("notes.actions")))
      switch saving {
      case .idle: EmptyView()
      case .saving: Text(tt("notes.saving")).font(.web(12)).foregroundStyle(palette.slate(500))
      case .saved: Text(tt("notes.saved")).font(.web(12)).foregroundStyle(palette.slate(500))
      }
    }
  }

  private var editor: some View {
    let done = items.filter(\.done).count
    return VStack(alignment: .leading, spacing: 16) {
      TextField(tt("notes.titlePlaceholder"), text: $title, axis: .vertical)
        .font(.web(20, .semibold))
        .foregroundStyle(palette.slate(900))
        .accessibilityLabel(Text(tt("notes.titleLabel")))
        .onChange(of: title) { _, next in
          // One line, as the website's input: a line break typed or pasted goes.
          let flat = next.filter { $0 != "\n" && $0 != "\r" && $0 != "\r\n" }
          let kept = TasksNoteLimits.clip(flat, to: TasksNoteLimits.title)
          if kept != next { title = kept }
        }
      VStack(alignment: .leading, spacing: 4) {
        ForEach($items) { $item in
          TasksNoteLineRow(
            item: $item, focus: $focusLine,
            onSubmit: { Task { await addLine(after: item.id) } },
            onRemove: { Task { await removeLine(item) } })
        }
        Button {
          Haptics.play(.tap)
          Task { await addLine(after: nil) }
        } label: {
          HStack(spacing: 8) {
            IconView(.plus, size: 16)
            Text(tt("notes.addTodo"))
          }
          .font(.web(14, .medium))
          .foregroundStyle(palette.primary(700))
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(adding)
        if !items.isEmpty {
          Text(tt("common.doneOf", ["done": String(done), "total": String(items.count)]))
            .font(.web(12, tabular: true))
            .foregroundStyle(palette.slate(500))
        }
      }
      TextField(tt("notes.bodyPlaceholder"), text: $bodyText, axis: .vertical)
        .font(.web(15))
        .foregroundStyle(palette.slate(800))
        .lineLimit(4...)
        .accessibilityLabel(Text(tt("notes.bodyLabel")))
        .onChange(of: bodyText) { _, next in
          if next.utf16.count > TasksNoteLimits.body { bodyText = TasksNoteLimits.clip(next, to: TasksNoteLimits.body) }
        }
    }
    .padding(16)
    .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
  }

  // MARK: Reading and writing

  /// A shared list's changes as teammates make them (use-note-stream.ts):
  /// its lines, and its title and words when nothing here is unsaved.
  private func follow(me: String) async {
    guard let note, !note.sharedWith.isEmpty || note.userId != me, let live = model.tasks.live(),
      let repo = model.tasks.repository
    else { return }
    let events = await live.subscribe(
      "note:\(id)",
      tables: [
        RealtimeTable("personal_note_items", filter: "note_id=eq.\(id)"),
        RealtimeTable("personal_notes", event: "UPDATE", filter: "id=eq.\(id)"),
      ])
    for await event in events {
      if case .subscribed = event {
        // Joined again: what teammates changed meanwhile.
        let again = joinedBefore
        joinedBefore = true
        guard again else { continue }
      } else {
        guard case .change = event else { continue }
      }
      guard let fresh = try? await repo.note(id: id) else { continue }
      self.note = fresh
      // Lines: the server's; the row being typed in keeps its own text (its guard).
      items = fresh.items
      if title == saved.title && bodyText == saved.body {
        title = fresh.title
        bodyText = fresh.body
        saved = (fresh.title, fresh.body)
      }
    }
  }

  /// Shared, so worth following: with someone else on it, or someone else's.
  private func isShared(_ me: String) -> Bool {
    guard let note else { return false }
    return !note.sharedWith.isEmpty || note.userId != me
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    do {
      guard let found = try await repo.note(id: id) else {
        gone = true
        return
      }
      note = found
      failed = false
      if !loaded {
        title = found.title
        bodyText = found.body
        saved = (found.title, found.body)
        items = found.items
        loaded = true
      }
    } catch is CancellationError {
      // Left before it was read.
    } catch {
      // Said in place, with Try again, rather than a spinner that never ends.
      if !loaded {
        offline = (error as? MahamError) == .offline
        failed = true
      } else {
        model.show(error)
      }
    }
  }

  private func startSave() {
    let before = inFlight
    inFlight = Task {
      await before?.value
      await save()
    }
  }

  private func save() async {
    guard let repo = model.tasks.repository else { return }
    let sending = (title: title, body: bodyText)
    guard sending != saved else { return }
    saving = .saving
    do {
      try await repo.saveNote(id: id, title: sending.title, body: sending.body)
      saved = sending
      saving = .saved
      try? await Task.sleep(for: .milliseconds(1600))
      if saving == .saved { saving = .idle }
    } catch {
      saving = .idle
      model.show(error)
    }
  }

  private func pin(_ pinned: Bool) async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.setNotePinned(id: id, pinned: pinned)
      Haptics.play(.change)
      note?.pinned = pinned
    } catch {
      model.show(error)
    }
  }

  /// A new line after `after` (at the end: the database orders by position),
  /// focused for typing.
  private func addLine(after: String?) async {
    guard !adding, let repo = model.tasks.repository, let me = model.tasks.me else { return }
    adding = true
    defer { adding = false }
    do {
      let line = try await repo.addNoteItem(noteId: id, userId: me.id)
      items.append(line)
      focusLine = line.id
    } catch {
      model.show(error)
    }
  }

  private func removeLine(_ item: TasksNoteItem) async {
    guard let repo = model.tasks.repository else { return }
    let before = items
    items.removeAll { $0.id == item.id }
    do {
      try await repo.deleteNoteItem(id: item.id)
    } catch {
      items = before
      model.show(error)
    }
  }

  private func clearTicked() async {
    guard let repo = model.tasks.repository else { return }
    let before = items
    items.removeAll(where: \.done)
    do {
      try await repo.clearDoneItems(noteId: id)
      Haptics.play(.change)
    } catch {
      items = before
      model.show(error)
    }
  }

  private func askDelete(_ note: TasksNote) {
    confirm = AwConfirm(
      title: tt("notes.deleteTitle"),
      description: tt("notes.deleteBody", ["title": title.isEmpty ? tt("notes.new") : title]),
      confirmLabel: tt("common.delete"), cancelLabel: tt("common.cancel"), danger: true
    ) {
      Task {
        guard let repo = model.tasks.repository else { return }
        do {
          try await repo.deleteNote(id: note.id)
          Haptics.play(.warning)
          if !router.path.isEmpty { router.path.removeLast() }
        } catch {
          model.show(error)
        }
      }
    }
  }
}

/// A note that couldn't be read: no connection, or the error, with Try again.
private struct TasksNoteReadFailed: View {
  let offline: Bool
  let retry: () -> Void

  var body: some View {
    WebEmptyState(
      icon: offline ? .wifiOff : .triangleAlert, title: offline ? tt("offline.heading") : tt("error.title"),
      description: offline ? tt("offline.body") : tt("error.body")
    ) {
      WebButton(tt("error.retry"), variant: .outline, action: retry)
    }
  }
}

/// A to-do line: its tick, its words (saved 700ms after typing stops) and Remove.
private struct TasksNoteLineRow: View {
  @Binding var item: TasksNoteItem
  @Binding var focus: String?
  let onSubmit: () -> Void
  let onRemove: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var text = ""
  @State private var savedText = ""
  @FocusState private var focused: Bool

  var body: some View {
    let label = item.content.isEmpty ? tt("notes.thisLine") : item.content
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Button {
        Haptics.play(item.done ? .change : .success)
        Task { await tick(!item.done) }
      } label: {
        IconView(item.done ? .checkSquare : .square, size: 20)
          .foregroundStyle(item.done ? palette.primary(600) : palette.slate(400))
          .frame(width: 32, height: 32)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(
        Text(item.done ? tt("notes.markNotDone", ["line": label]) : tt("notes.markDone", ["line": label])))
      TextField(tt("notes.linePlaceholder"), text: $text, axis: .vertical)
        .font(.web(15))
        .foregroundStyle(item.done ? palette.slate(400) : palette.slate(900))
        .strikethrough(item.done)
        .focused($focused)
        .submitLabel(.next)
        .onSubmit(onSubmit)
        .onChange(of: text) { _, next in
          // Return in a line adds the next one, as the website's does.
          if next.contains("\n") {
            text = next.replacingOccurrences(of: "\n", with: "")
            onSubmit()
          } else if next.utf16.count > TasksNoteLimits.line {
            text = TasksNoteLimits.clip(next, to: TasksNoteLimits.line)
          }
        }
      Button {
        Haptics.play(.tap)
        onRemove()
      } label: {
        IconView(.x, size: 14)
          .foregroundStyle(palette.slate(400))
          .frame(width: 32, height: 32)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(tt("notes.removeLine", ["line": label])))
    }
    .onAppear {
      text = item.content
      savedText = item.content
      if focus == item.id { focused = true }
    }
    .onChange(of: focus) { _, next in
      if next == item.id { focused = true }
    }
    // A teammate's edit, live: shown unless this line is being typed in
    // (the typist's own save lands in a moment; note-editor.tsx's rule).
    .onChange(of: item.content) { _, remote in
      guard !focused, text == savedText, remote != text else { return }
      text = remote
      savedText = remote
    }
    .task(id: text) {
      guard text != savedText else { return }
      try? await Task.sleep(for: .milliseconds(700))
      guard !Task.isCancelled else { return }
      // Its own task: typing on or leaving doesn't stop a started save.
      Task { await saveText() }
    }
    .onDisappear {
      if text != savedText { Task { await saveText() } }
    }
  }

  private func tick(_ done: Bool) async {
    guard let repo = model.tasks.repository else { return }
    item.done = done
    do {
      try await repo.updateNoteItem(id: item.id, done: done)
    } catch {
      item.done = !done
      model.show(error)
    }
  }

  private func saveText() async {
    guard let repo = model.tasks.repository else { return }
    let sending = text
    guard sending != savedText else { return }
    do {
      try await repo.updateNoteItem(id: item.id, content: sending)
      savedText = sending
      item.content = sending
    } catch {
      model.show(error)
    }
  }
}

// MARK: Sharing

/// "Share this list": who is on it, add someone (the owner), remove them,
/// or leave it (someone it was shared with).
struct TasksShareNoteSheet: View {
  let note: TasksNote
  let onChange: (TasksNote) -> Void
  /// After leaving a shared list: its page closes too.
  var onLeft: () -> Void = {}
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var shared: [TasksProfile] = []
  @State private var busy = false

  var body: some View {
    let me = model.tasks.me?.id ?? ""
    let mine = note.isMine(me)
    let onIt = Set(shared.map(\.id) + [note.userId])
    let others = model.tasks.team.filter { !onIt.contains($0.id) }
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(
            mine
              ? tt("share.ownerDesc")
              : tt("share.guestDesc", ["name": note.owner?.displayName ?? tt("common.someone")])
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          VStack(spacing: 0) {
            if let owner = note.owner ?? model.tasks.profile(note.userId) {
              person(owner, me: me, badge: tt("share.owner"), removable: false)
            }
            ForEach(shared) { profile in
              person(profile, me: me, badge: nil, removable: mine)
                .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
            }
          }
          .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous).strokeBorder(palette.slate(200)))
          if mine {
            Text(tt("share.with")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
            if others.isEmpty {
              Text(tt("share.everyoneOn")).font(.web(14)).foregroundStyle(palette.slate(500))
            } else {
              VStack(spacing: 0) {
                ForEach(others) { profile in
                  Button {
                    Task { await add(profile) }
                  } label: {
                    HStack(spacing: 10) {
                      AvatarView(profile: profile, size: 28)
                      Text(profile.displayName).font(.web(14)).foregroundStyle(palette.slate(900))
                      Spacer(minLength: 0)
                      IconView(.userPlus, size: 16).foregroundStyle(palette.primary(600))
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(PressedFill(radius: 0, color: .slate(50)))
                  .disabled(busy)
                }
              }
              .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous).strokeBorder(palette.slate(200)))
            }
          } else {
            WebButton(tt("share.leave"), icon: .logOut, variant: .outline) { Task { await leave(me) } }
          }
        }
        .padding(20)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(tt("share.this"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(tt("common.close")) { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
    .onAppear { shared = note.sharedWith }
  }

  /// Their name ("you" for the reader), and under it "Owner" or their email.
  private func person(_ profile: TasksProfile, me: String, badge: String?, removable: Bool) -> some View {
    HStack(spacing: 10) {
      AvatarView(profile: profile, size: 28)
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Text(profile.displayName).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
          if profile.id == me {
            Text(tt("common.you")).font(.web(12)).foregroundStyle(palette.slate(500))
          }
        }
        Text(badge ?? profile.email).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
      }
      Spacer(minLength: 0)
      if removable {
        WebButton(icon: .x, label: tt("assign.remove", ["name": profile.displayName])) {
          Task { await remove(profile) }
        }
        .disabled(busy)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .frame(minHeight: 48)
  }

  private func add(_ profile: TasksProfile) async {
    guard let repo = model.tasks.repository, let me = model.tasks.me else { return }
    busy = true
    defer { busy = false }
    do {
      try await repo.shareNote(noteId: note.id, with: profile.id, by: me.id)
      if !shared.contains(where: { $0.id == profile.id }) { shared.append(profile) }
      // In the website's order: by name, or email.
      shared.sort { ($0.fullName ?? $0.email).localizedCompare($1.fullName ?? $1.email) == .orderedAscending }
      changed()
      Haptics.play(.success)
      model.confirm(tt("share.canSee", ["name": profile.displayName]))
    } catch {
      model.show(error)
    }
  }

  private func remove(_ profile: TasksProfile) async {
    guard let repo = model.tasks.repository else { return }
    busy = true
    defer { busy = false }
    do {
      try await repo.unshareNote(noteId: note.id, userId: profile.id)
      shared.removeAll { $0.id == profile.id }
      changed()
      model.confirm(tt("share.removed", ["name": profile.displayName]))
    } catch {
      model.show(error)
    }
  }

  private func leave(_ me: String) async {
    guard let repo = model.tasks.repository else { return }
    busy = true
    defer { busy = false }
    do {
      try await repo.unshareNote(noteId: note.id, userId: me)
      model.confirm(tt("share.left"))
      dismiss()
      onLeft()
    } catch {
      model.show(error)
    }
  }

  private func changed() {
    var next = note
    next.sharedWith = shared
    onChange(next)
  }
}
