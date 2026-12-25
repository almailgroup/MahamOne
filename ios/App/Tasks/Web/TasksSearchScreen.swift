import MahamKit
import SwiftUI

/// Maham Tasks' search (command-palette.tsx): pages, filters, actions, people
/// and projects filter as you type; from two characters, tasks, comments,
/// files, the team chat, private messages and notes are searched too.
struct TasksSearchScreen: View {
  let onClose: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var query = ""
  @State private var results = TasksSearchResults()
  @State private var searching = false
  /// "Sign out?", asked over the search as everywhere in the app.
  @State private var signingOut = false
  @FocusState private var focused: Bool

  private enum Action {
    case page(TasksPage)
    case newTask
    case newNote
    case task(TaskItem)
    case openTask(String)
    case note(String)
    case thread(String)
    /// The person's private conversation (the palette's people).
    case message(TasksProfile)
    /// The Getting started guide, back on the dashboard.
    case guide
    /// Light or dark (`setTheme`).
    case theme
    case signOut
  }

  private struct Entry: Identifiable {
    let id: String
    let title: String
    var subtitle: String?
    let icon: Icon
    let action: Action
    /// More words it is found by (`hint`): a project's description.
    var hint: String? = nil
  }

  private struct ResultGroup: Identifiable {
    let id: String
    let label: String
    let entries: [Entry]
  }

  var body: some View {
    let groups = self.groups
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        IconView(.search, size: 20).foregroundStyle(palette.slate(400))
        ZStack(alignment: .leading) {
          if query.isEmpty {
            Text(tt("palette.placeholder")).foregroundStyle(palette.slate(400)).lineLimit(1).allowsHitTesting(false)
          }
          TextField("", text: $query)
            .accessibilityLabel(Text(tt("shell.search")))
            .focused($focused)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .submitLabel(.go)
            .onSubmit {
              if let first = groups.first?.entries.first { run(first.action) }
            }
        }
        .font(.web(16))
        .foregroundStyle(palette.slate(900))
        Button {
          Haptics.play(.close)
          onClose()
        } label: {
          Text(tt("common.cancel"))
            .font(.web(14, .medium))
            .foregroundStyle(palette.primary(700))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
        }
        .buttonStyle(.webGlass(.capsule))
        .padding(.trailing, -8)
      }
      .padding(.horizontal, 16)
      .frame(minHeight: 56)
      .overlay(alignment: .bottom) { Rectangle().fill(palette.slate(200)).frame(height: 1) }

      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if searching && groups.isEmpty {
            Spinner(tt("palette.searching")).frame(maxWidth: .infinity).padding(.vertical, 24)
          } else if groups.isEmpty {
            Text(tt("palette.noMatch", ["query": query.trimmingCharacters(in: .whitespacesAndNewlines)]))
              .font(.web(14))
              .foregroundStyle(palette.slate(500))
              .frame(maxWidth: .infinity)
              .padding(.vertical, 24)
          }
          ForEach(groups) { group in
            Text(group.label)
              .font(.web(12, .semibold))
              .foregroundStyle(palette.slate(500))
              .padding(.horizontal, 12)
              .padding(.top, 12)
              .padding(.bottom, 6)
              .accessibilityAddTraits(.isHeader)
            ForEach(group.entries) { entry in
              row(entry, highlighted: entry.id == groups.first?.entries.first?.id)
            }
          }
          if searching && !groups.isEmpty {
            Spinner(tt("palette.searching")).padding(12)
          }
        }
        .padding(8)
      }
      .scrollDismissesKeyboard(.interactively)
    }
    .background(palette.surface.ignoresSafeArea())
    .signOutDialog(isPresented: $signingOut)
    // The screen first, then the keyboard: making the first one holds the app a while.
    .task {
      try? await Task.sleep(for: .milliseconds(200))
      if !Task.isCancelled { focused = true }
    }
    // Content search, 200ms after typing stops.
    .task(id: query) {
      let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
      guard TasksSearchText.isSearchable(term), let repo = model.tasks.repository else {
        results = TasksSearchResults()
        searching = false
        return
      }
      searching = true
      try? await Task.sleep(for: .milliseconds(200))
      guard !Task.isCancelled else { return }
      let found = await repo.searchEverything(term)
      guard !Task.isCancelled else { return }
      results = found
      searching = false
    }
  }

  private var groups: [ResultGroup] {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let can = model.tasks.can
    func keep(_ entries: [Entry]) -> [Entry] {
      // `${label} ${hint}`: a person by their job title or email, a project by its description.
      term.isEmpty
        ? entries
        : entries.filter { "\($0.title) \($0.hint ?? $0.subtitle ?? "")".lowercased().contains(term) }
    }
    var actions: [Entry] = []
    if can.canCreate { actions.append(Entry(id: "a:task", title: tt("palette.newTask"), icon: .plus, action: .newTask)) }
    actions.append(Entry(id: "a:note", title: tt("palette.newNote"), icon: .stickyNote, action: .newNote))
    // Whichever family the theme on screen is in.
    let dark = palette.theme.scheme == .dark
    actions.append(
      Entry(
        id: "a:theme", title: dark ? tt("shell.themeLight") : tt("shell.themeDark"), icon: .moon, action: .theme))
    actions.append(Entry(id: "a:guide", title: tt("palette.guide"), icon: .compass, action: .guide))
    actions.append(Entry(id: "a:signout", title: tt("shell.signOut"), icon: .logOut, action: .signOut))
    var goTo = [
      Entry(id: "g:today", title: tt("nav.today"), icon: .sunrise, action: .page(.today)),
      Entry(id: "g:home", title: tt("nav.dashboard"), icon: .layoutDashboard, action: .page(.home)),
      Entry(id: "g:calendar", title: tt("nav.calendar"), icon: .calendarDays, action: .page(.calendar)),
      Entry(id: "g:general", title: tt("nav.general"), icon: .clipboardList, action: .page(.general)),
      Entry(id: "g:mylist", title: tt("nav.myList"), icon: .listChecks, action: .page(.myList)),
      Entry(id: "g:all", title: tt("palette.allTasks"), icon: .search, action: .page(.tasks(.all))),
      Entry(id: "g:team", title: tt("nav.team"), icon: .users, action: .page(.team)),
      Entry(id: "g:chat", title: tt("nav.chat"), icon: .messagesSquare, action: .page(.chat)),
      Entry(id: "g:messages", title: tt("nav.messages"), icon: .send, action: .page(.messages)),
      Entry(id: "g:profile", title: tt("shell.profile"), icon: .user, action: .page(.profile)),
    ]
    if can.seesReports {
      goTo.append(Entry(id: "g:reports", title: tt("nav.reports"), icon: .chartColumn, action: .page(.reports)))
    }
    if can.seesSettings {
      goTo.append(Entry(id: "g:settings", title: tt("nav.settings"), icon: .settings, action: .page(.settings)))
    }
    let filters = [
      Entry(id: "f:overdue", title: tt("palette.overdue"), icon: .search, action: .page(.tasks(.overdue))),
      Entry(id: "f:today", title: tt("palette.dueToday"), icon: .search, action: .page(.tasks(.dueToday))),
      Entry(id: "f:review", title: tt("palette.inReview"), icon: .search, action: .page(.tasks(.inReview))),
    ]
    let me = model.tasks.me?.id
    // `listPeople`: everyone else, by full name as the server orders them;
    // found by their job title or email too, which isn't shown.
    let people: [Entry] = model.tasks.team.filter { $0.id != me }.map { person in
      Entry(
        id: "u:\(person.id)", title: person.displayName, icon: .messageSquare, action: .message(person),
        hint: person.jobTitle?.isEmpty == false ? person.jobTitle : person.email)
    }
    // `getProjects`: the live ones, newest first.
    let projects: [Entry] = model.tasks.projects.filter { $0.archivedAt == nil }
      .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
      .map {
        Entry(id: "p:\($0.id)", title: $0.name, icon: .hash, action: .page(.project($0.id)), hint: $0.description)
      }
    var groups: [ResultGroup] = []
    if !results.tasks.isEmpty {
      // "Freight · In Review": the project read with the task (an archived one's too), and its status.
      var found: [Entry] = results.tasks.map { task in
        let place: String = results.projectNames[task.id] ?? tt("palette.general")
        let status: String = tt("status.\(task.status.rawValue)")
        return Entry(
          id: "t:\(task.id)", title: task.title, subtitle: "\(place) · \(status)", icon: .checkSquare,
          action: .task(task))
      }
      // Eight is a list; more than that is a search, and the Tasks page can
      // show every match with the filters beside it.
      if results.tasks.count >= 8 {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        found.append(
          Entry(
            id: "t:all", title: tt("palette.allMatching", ["query": words]), icon: .search,
            action: .page(.tasks(.all, query: words))))
      }
      groups.append(ResultGroup(id: "tasks", label: tt("palette.group.tasks"), entries: found))
    }
    let more: [(TasksSearchHit.Kind, String, Icon)] = [
      (.comment, "palette.group.comments", .messageSquare), (.file, "palette.group.files", .paperclip),
      (.chat, "palette.group.chat", .messagesSquare), (.message, "palette.group.messages", .send),
      (.note, "palette.group.notes", .stickyNote),
    ]
    for (kind, label, icon) in more {
      let hits = results.more.filter { $0.kind == kind }
      guard !hits.isEmpty else { continue }
      groups.append(
        ResultGroup(
          id: kind.rawValue, label: tt(label),
          entries: hits.map { hit in
            Entry(
              id: hit.id, title: hit.label, subtitle: hit.hint.isEmpty ? nil : hit.hint, icon: icon,
              action: action(for: hit))
          }))
    }
    for (id, label, entries) in [
      ("actions", "palette.group.actions", keep(actions)), ("goto", "palette.group.goTo", keep(goTo)),
      ("filters", "palette.group.filters", keep(filters)), ("people", "palette.group.people", keep(people)),
      ("projects", "palette.group.projects", keep(projects)),
    ] where !entries.isEmpty {
      groups.append(ResultGroup(id: id, label: tt(label), entries: entries))
    }
    return groups
  }

  private func action(for hit: TasksSearchHit) -> Action {
    switch hit.kind {
    case .note: .note(hit.noteId ?? hit.rowId)
    case .chat: .page(.chat)
    case .message: hit.conversationId.map { .thread($0) } ?? .page(.messages)
    case .comment, .file: .openTask(hit.taskId ?? "")
    }
  }

  private func row(_ entry: Entry, highlighted: Bool) -> some View {
    let tile = RoundedRectangle(cornerRadius: WebRadius.sm, style: .continuous)
    return Button {
      run(entry.action)
    } label: {
      HStack(spacing: 12) {
        EmojiIcon(entry.icon, size: 16)
          .foregroundStyle(highlighted ? palette.primary(700) : palette.slate(500))
          .frame(width: 32, height: 32)
          .background(highlighted ? palette.surface : palette.slate(100), in: tile)
        VStack(alignment: .leading, spacing: 0) {
          Text(entry.title).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
          if let subtitle = entry.subtitle {
            Text(subtitle).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .frame(minHeight: 44)
      .background(
        highlighted ? palette.primary(50) : Color.clear,
        in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(PressedFill(radius: WebRadius.md, color: .slate(50)))
  }

  private func run(_ action: Action) {
    Haptics.play(.selection)
    if case .signOut = action {
      signingOut = true
      return
    }
    onClose()
    switch action {
    case .page(let page):
      router.go(page)
    case .newTask:
      router.create(in: nil)
    case .task(let task):
      router.open(task)
    case .openTask(let id):
      // `/tasks?filter=all&task=<id>`: the task, or All tasks when it can't be found.
      Task {
        do {
          let found = try await model.tasks.repository?.task(id: id)
          if let found { router.open(found) } else { router.go(.tasks(.all)) }
        } catch MahamError.offline {
          // Offline, one's own task opens from the kept copy; anyone else's
          // can't be told gone, so it says there's no connection.
          if let mine = model.tasks.myTasks.first(where: { $0.id == id }) {
            router.open(mine)
          } else {
            model.show(MahamError.offline)
          }
        } catch {
          model.show(error)
        }
      }
    case .note(let id):
      router.go(.myList)
      router.push(.note(id))
    case .thread(let id):
      router.go(.messages)
      router.push(.thread(id))
    case .message(let person):
      Task {
        guard let repo = model.tasks.repository, let me = model.tasks.me else { return }
        do {
          let id = try await repo.startConversation(with: person.id, me: me.id)
          router.go(.messages)
          router.push(.thread(id))
        } catch {
          model.show(error)
        }
      }
    case .guide:
      // `/dashboard?guide=1`: shown again, its ticks kept.
      if let me = model.tasks.me?.id { UserDefaults.standard.removeObject(forKey: "almail-guide-hidden:\(me)") }
      // Shown even when every step is done (`asked`).
      TasksGuideAsk.shared.asked = true
      router.go(.home)
      router.reload()
    case .theme:
      ThemeStore.shared.mode = palette.theme.scheme == .dark ? .light : .dark
    case .signOut:
      break
    case .newNote:
      Task {
        guard let repo = model.tasks.repository, let me = model.tasks.me else { return }
        do {
          let note = try await repo.createNote(userId: me.id)
          router.go(.myList)
          router.push(.note(note.id))
        } catch {
          model.show(error)
        }
      }
    }
  }
}
