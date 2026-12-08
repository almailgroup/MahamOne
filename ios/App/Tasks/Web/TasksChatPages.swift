import MahamKit
import SwiftUI

// Team chat (team-chat.tsx) and Messages (components/messages/*) as the
// website shows them on a phone. They read when they open, when the app
// comes back and when their live channel is joined (again); the website then
// relies on that channel alone. Here they also read again every few seconds
// while the channel isn't joined (no socket, or it dropped), and once a
// minute while it is.

/// How often an open chat reads again while its live channel isn't joined.
private let chatRefresh: Duration = .seconds(5)
/// How often a page reads again while its live channel is joined: only in
/// case the channel stopped bringing changes without saying so (its table
/// feed failed on the server, or a message slipped in as it joined).
private let joinedRefresh: Duration = .seconds(60)
/// How often the list of conversations reads again while the bell's live
/// channel (which a new message rings) isn't joined.
private let conversationsRefresh: Duration = .seconds(15)

/// A transcript: day separators, the author's name and time at the start of
/// each run (the same author within five minutes), and Delete on a long press.
struct TasksTranscript: View {
  let messages: [TasksChatMessage]
  let me: String
  /// Whether a message may be deleted from here.
  let canDelete: (TasksChatMessage) -> Bool
  let onDelete: (TasksChatMessage) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
        let previous = index > 0 ? messages[index - 1] : nil
        let newDay = TasksChatGrouping.startsNewDay(previous, message)
        let continues = !newDay && TasksChatGrouping.continues(previous, message)
        VStack(alignment: .leading, spacing: 0) {
          if newDay {
            Text(dayLabel(message.createdAt))
              .font(.web(12, .medium))
              .foregroundStyle(palette.slate(500))
              .padding(.horizontal, 10)
              .padding(.vertical, 4)
              .background(palette.slate(100), in: Capsule())
              .frame(maxWidth: .infinity)
              .padding(.vertical, 12)
          }
          row(message, continues: continues)
        }
        .id(message.id)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(tt("chat.transcript")))
  }

  private func row(_ message: TasksChatMessage, continues: Bool) -> some View {
    let author = message.author ?? model.tasks.profile(message.authorId)
    let mine = message.authorId == me
    return HStack(alignment: .top, spacing: 10) {
      if continues {
        Color.clear.frame(width: 32, height: 1)
      } else if let author {
        AvatarView(profile: author, size: 32)
      } else {
        Circle().fill(palette.slate(200)).frame(width: 32, height: 32)
      }
      VStack(alignment: .leading, spacing: 2) {
        if !continues {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(mine ? tt("chat.you") : (author?.displayName ?? "—"))
              .font(.web(14, .semibold))
              .foregroundStyle(palette.slate(900))
            Text(TasksWhen.clock(message.createdAt))
              .font(.web(12))
              .foregroundStyle(palette.slate(400))
          }
        }
        Text(message.body)
          .font(.web(15))
          .foregroundStyle(palette.slate(800))
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .padding(.top, continues ? 2 : 10)
    .contentShape(Rectangle())
    .contextMenu {
      Button {
        UIPasteboard.general.string = message.body
      } label: {
        Label(t("Copy"), systemImage: "doc.on.doc")
      }
      if canDelete(message) {
        Button(role: .destructive) {
          onDelete(message)
        } label: {
          Label(tt("chat.delete"), systemImage: "trash")
        }
      }
    }
  }

  private func dayLabel(_ date: Date) -> String {
    let calendar = TasksWorkWeek.gregorian
    if calendar.isDateInToday(date) { return tt("chat.today") }
    if calendar.isDateInYesterday(date) { return tt("chat.yesterday") }
    return TasksWhen.longDay(date)
  }
}

/// The message box: grows to five lines; Send.
struct TasksComposer: View {
  let placeholder: String
  @Binding var text: String
  let sending: Bool
  let onSend: () -> Void
  @Environment(ShellChrome.self) private var chrome: ShellChrome?
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    HStack(alignment: .bottom, spacing: 8) {
      TextField(placeholder, text: $text, axis: .vertical)
        .font(.web(15))
        .lineLimit(1...5)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous).strokeBorder(palette.slate(200)))
      WebButton(icon: .send, label: tt("chat.send"), variant: .primary, loading: sending) {
        onSend()
      }
      .disabled(empty || sending)
    }
    .padding(10)
    .glassEffect(.regular, in: shape)
    .padding(.horizontal, 12)
    .padding(.bottom, max(8, 12 - (chrome?.safeArea.bottom ?? 0)))
    .onAppear { chrome?.registerStickyActions() }
    .onDisappear { chrome?.unregisterStickyActions() }
  }
}

/// A page that is a transcript: the header, the messages from the bottom up,
/// and the box to write in.
private struct TasksChatScaffold<Header: View>: View {
  let messages: [TasksChatMessage]
  let loaded: Bool
  let empty: String
  let me: String
  let canDelete: (TasksChatMessage) -> Bool
  let onDelete: (TasksChatMessage) -> Void
  let placeholder: String
  @Binding var draft: String
  let sending: Bool
  let onSend: () -> Void
  /// "Sample is typing…", over the box (team-chat.tsx); its line is kept
  /// either way, so the box doesn't jump as people start and stop.
  var typing: String?
  /// The messages could not be read: the website's error page, with Try
  /// again, rather than an empty transcript.
  var failed = false
  /// A conversation the person isn't in: the website's "Not found", with no box to write in.
  var notFound = false
  var onRetry: () -> Void = {}
  @ViewBuilder let header: () -> Header
  @Environment(\.palette) private var palette
  @State private var bottom: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        header()
        if !loaded {
          Spinner().frame(maxWidth: .infinity).padding(.vertical, 40)
        } else if notFound {
          WebEmptyState(icon: .fileQuestion, title: tt("notFound.title"), description: tt("notFound.body"))
            .padding(.vertical, 24)
        } else if failed && messages.isEmpty {
          WebEmptyState(icon: .triangleAlert, title: tt("error.title"), description: tt("error.body")) {
            WebButton(tt("error.retry"), variant: .outline, action: onRetry)
          }
          .padding(.vertical, 24)
        } else if messages.isEmpty {
          Text(empty)
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else {
          TasksTranscript(messages: messages, me: me, canDelete: canDelete, onDelete: onDelete)
        }
      }
      .padding(.horizontal, 16)
      .padding(.top, 20)
      .padding(.bottom, 12)
      .scrollTargetLayout()
    }
    // A short transcript starts at the top; a long one opens at its end and
    // stays there as messages come.
    .defaultScrollAnchor(.top, for: .alignment)
    .defaultScrollAnchor(.bottom, for: .initialOffset)
    .defaultScrollAnchor(.bottom, for: .sizeChanges)
    .scrollPosition(id: $bottom, anchor: .bottom)
    .scrollDismissesKeyboard(.interactively)
    .contentMargins(.top, ShellMetrics.topBar, for: .scrollContent)
    .contentMargins(.top, ShellMetrics.topBar, for: .scrollIndicators)
    .background(palette.page.ignoresSafeArea())
    .toolbar(.hidden, for: .navigationBar)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if !notFound {
      VStack(alignment: .leading, spacing: 0) {
        if let typing {
          Text(typing)
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
            .lineLimit(1)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
            .background(palette.page)
            .transition(.opacity)
            .accessibilityAddTraits(.updatesFrequently)
        }
        TasksComposer(placeholder: placeholder, text: $draft, sending: sending, onSend: onSend)
      }
      .animation(WebMotion.fade, value: typing)
      }
    }
    .onChange(of: messages.last?.id) { _, last in
      if let last { withAnimation(WebMotion.fade) { bottom = last } }
    }
  }
}

// MARK: Team chat

/// Who is in the room (team-chat.tsx's column): online first, then by name,
/// each with Online, typing… or Away.
private struct TasksChatPeopleSheet: View {
  let here: [String: Bool]
  let me: String
  /// A person tapped: the list closes and their card opens.
  let onPick: (TasksProfile) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let team = model.tasks.team.contains { $0.id == me } ? model.tasks.team : model.tasks.team + [model.tasks.me].compactMap { $0 }
    let people = team.sorted { a, b in
      let x = here[a.id] != nil, y = here[b.id] != nil
      if x != y { return x }
      return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
    }
    NavigationStack {
      ScrollView {
        VStack(spacing: 0) {
          ForEach(people) { person in
            let online = here[person.id] != nil
            Button {
              Haptics.play(.tap)
              onPick(person)
            } label: {
            HStack(spacing: 10) {
              AvatarView(profile: person, size: 32)
                .overlay(alignment: .bottomTrailing) {
                  if online {
                    Circle().fill(palette[.emerald(500)]).frame(width: 10, height: 10)
                      .overlay(Circle().strokeBorder(palette.surface, lineWidth: 2))
                  }
                }
              Text(person.displayName).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
              Spacer(minLength: 0)
              Text(here[person.id] == true ? tt("chat.typing") : online ? tt("chat.online") : tt("chat.offline"))
                .font(.web(12))
                .foregroundStyle(online ? palette[.emerald(700)] : palette.slate(400))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
            }
            .buttonStyle(PressedFill(radius: 0, color: .slate(50)))
            .accessibilityElement(children: .combine)
          }
        }
        .padding(.vertical, 8)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(ttn("chat.onlineCount", here.count))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(tt("common.close")) { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}

/// Team chat: one room for the whole team.
struct TasksChatPage: View {
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.palette) private var palette
  @State private var messages: [TasksChatMessage] = []
  @State private var loaded = false
  @State private var failed = false
  @State private var offline = false
  @State private var draft = ""
  @State private var sending = false
  /// Who is here (the channel's presence), and whether each is typing.
  @State private var here: [String: Bool] = [:]
  /// What this person last said about typing, said again only when it changes.
  @State private var typingSaid = false
  @State private var typingIdle: Task<Void, Never>?
  @State private var showsPeople = false
  @State private var person: TasksProfile?
  /// The live channel is joined: new and removed messages come over it.
  @State private var joined = false

  /// `TYPING_IDLE_MS`: after this long without a keystroke somebody has stopped typing.
  private static let typingIdle: Duration = .milliseconds(2500)

  var body: some View {
    let me = model.tasks.me?.id ?? ""
    TasksChatScaffold(
      messages: messages, loaded: loaded, empty: tt("chat.empty"), me: me,
      canDelete: { $0.authorId == me || model.tasks.can.isAdmin },
      onDelete: { message in Task { await delete(message) } },
      placeholder: tt("chat.placeholder"), draft: $draft, sending: sending,
      onSend: { Task { await send() } },
      typing: typingLine(me: me), failed: failed, onRetry: { Task { await load() } }
    ) {
      VStack(alignment: .leading, spacing: 0) {
        TasksPageHeader(icon: .messagesSquare, title: tt("nav.chat"), description: tt("chat.subtitle"))
        if !here.isEmpty {
          // The website's column of the team, as a list a tap away.
          Button {
            Haptics.play(.open)
            showsPeople = true
          } label: {
            HStack(spacing: 6) {
              Circle().fill(palette[.emerald(500)]).frame(width: 8, height: 8)
              Text(ttn("chat.onlineCount", here.count)).font(.web(12)).foregroundStyle(palette.slate(500))
              IconView(.chevronRight, size: 12).foregroundStyle(palette.slate(400))
                .flipsForRightToLeftLayoutDirection(true)
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          // What it does, as the website's roster button is named.
          .accessibilityHint(Text(tt("chat.showMembers")))
          .padding(.bottom, 8)
        }
        if offline { TasksOfflineNote().padding(.bottom, 12) }
      }
    }
    // Read on opening, on coming back and once joined (what was missed);
    // again every few seconds while the live channel isn't joined, and once
    // a minute while it is.
    .task(id: "\(scenePhase == .active)-\(joined)") {
      guard scenePhase == .active else { return }
      while !Task.isCancelled {
        await load()
        try? await Task.sleep(for: joined ? joinedRefresh : chatRefresh)
      }
    }
    // Live (team-chat.tsx's channel): new and removed messages at once, who
    // is here and who is typing.
    .task(id: scenePhase != .background ? me : "") {
      guard scenePhase != .background, !me.isEmpty, let live = model.tasks.live() else { return }
      let events = await live.subscribe(
        "team-chat",
        tables: [RealtimeTable("team_messages", event: "INSERT"), RealtimeTable("team_messages", event: "DELETE")],
        presenceKey: me)
      for await event in events {
        switch event {
        case .subscribed:
          joined = true
          typingSaid = false
          await live.track("team-chat", ["typing": false])
        case .unsubscribed:
          joined = false
        case .change(let change):
          if change.type == "DELETE", let id = change.id {
            messages.removeAll { $0.id == id }
          } else {
            await load()
          }
        case .presence(let people):
          here = people.mapValues { connections in connections.contains { $0["typing"] == .bool(true) } }
        }
      }
      joined = false
      here = [:]
    }
    .sheet(isPresented: $showsPeople) {
      TasksChatPeopleSheet(here: here, me: me) { picked in
        showsPeople = false
        Task {
          // After the list has gone: one sheet at a time.
          try? await Task.sleep(for: .milliseconds(450))
          person = picked
        }
      }
      .environment(model)
    }
    .sheet(item: $person) { person in
      TasksPersonSheet(profile: person).environment(model).environment(router)
    }
    .onChange(of: draft) { _, text in
      announceTyping(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      typingIdle?.cancel()
      typingIdle = Task {
        try? await Task.sleep(for: Self.typingIdle)
        guard !Task.isCancelled else { return }
        announceTyping(false)
      }
    }
  }

  /// "Sample is typing…", "A and B are typing…", "3 people are typing…".
  private func typingLine(me: String) -> String? {
    let names = here.filter { $0.value && $0.key != me }.keys.sorted().compactMap { id -> String? in
      guard let person = model.tasks.profile(id) else { return nil }
      return person.displayName.split(separator: " ").first.map(String.init) ?? person.displayName
    }
    switch names.count {
    case 0: return nil
    case 1: return tt("chat.isTyping", ["name": names[0]])
    case 2: return tt("chat.twoTyping", ["a": names[0], "b": names[1]])
    default: return ttn("chat.manyTyping", names.count)
    }
  }

  /// Says whether this person is mid-sentence, but only when it changes.
  private func announceTyping(_ typing: Bool) {
    guard typing != typingSaid, let live = model.tasks.live() else { return }
    typingSaid = typing
    Task { await live.track("team-chat", ["typing": .bool(typing)]) }
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    do {
      let next = try await repo.teamMessages()
      if next != messages { messages = next }
      offline = false
      failed = false
      loaded = true
    } catch MahamError.offline {
      offline = true
      loaded = true
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      // The website's error page when the chat can't be read, not an empty chat.
      failed = true
      loaded = true
    }
  }

  private func send() async {
    guard let repo = model.tasks.repository, let me = model.tasks.me, !sending else { return }
    sending = true
    defer { sending = false }
    do {
      let sent = try await repo.sendTeamMessage(draft, by: me.id)
      draft = ""
      Haptics.play(.success)
      if !messages.contains(where: { $0.id == sent.id }) { messages.append(sent) }
    } catch {
      model.show(error)
    }
  }

  private func delete(_ message: TasksChatMessage) async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.deleteTeamMessage(id: message.id)
      messages.removeAll { $0.id == message.id }
      Haptics.play(.warning)
    } catch {
      model.show(error)
    }
  }
}

// MARK: Messages

/// Messages: your private conversations, the latest first.
struct TasksMessagesPage: View {
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @Environment(\.scenePhase) private var scenePhase
  @State private var conversations: [TasksConversation] = []
  @State private var loaded = false
  @State private var failed = false
  @State private var offline = false
  @State private var picking = false
  /// The bell's live channel is joined: a new message rings it.
  @State private var joined = false

  var body: some View {
    let me = model.tasks.me?.id ?? ""
    WebPage(spacing: 16, refresh: { await load() }) {
      TasksPageHeader(icon: .send, title: tt("dm.title"), description: tt("dm.subtitle")) {
        WebButton(tt("dm.new"), icon: .plus) { picking = true }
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
      } else if conversations.isEmpty {
        WebEmptyState(icon: .send, title: tt("dm.noConversations"), description: tt("dm.startOne")) {
          WebButton(tt("dm.new"), icon: .plus, variant: .outline) { picking = true }
        }
      } else {
        let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
        VStack(spacing: 0) {
          ForEach(Array(conversations.enumerated()), id: \.element.id) { index, conversation in
            row(conversation, me: me)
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
    // Read on opening, on coming back and once the bell's live channel is
    // joined (what was missed); while it is, a message to this person rings
    // it and the list reads again (below), and once a minute; while it isn't,
    // every 15 seconds.
    .task(id: "\(router.reloadTick)-\(scenePhase == .active)-\(joined)") {
      guard scenePhase == .active else { return }
      while !Task.isCancelled {
        await load()
        try? await Task.sleep(for: joined ? joinedRefresh : conversationsRefresh)
      }
    }
    .task(id: scenePhase != .background ? me : "") {
      guard scenePhase != .background, !me.isEmpty, let live = model.tasks.live() else { return }
      let channel = TasksLiveUpdates.notificationsChannel(me)
      let events = await live.subscribe(channel.name, tables: channel.tables)
      for await event in events {
        switch event {
        case .subscribed: joined = true
        case .unsubscribed: joined = false
        case .change(let change):
          if change.record["type"]?.string == NotificationKind.directMessage.rawValue { await load() }
        case .presence: break
        }
      }
      joined = false
    }
    .sheet(isPresented: $picking) {
      TasksPersonPicker { person in
        picking = false
        Task { await start(with: person) }
      }
      .environment(model)
    }
  }

  private func row(_ conversation: TasksConversation, me: String) -> some View {
    let other = conversation.otherId.flatMap { model.tasks.profile($0) }
    let preview: String = {
      guard let last = conversation.lastMessage, !last.isEmpty else { return tt("dm.draft") }
      return conversation.lastAuthorId == me ? "\(tt("dm.you")): \(last)" : last
    }()
    return Button {
      Haptics.play(.tap)
      router.push(.thread(conversation.id))
    } label: {
      HStack(alignment: .top, spacing: 10) {
        if let other {
          AvatarView(profile: other, size: 36)
        } else {
          AvatarView(initials: String(conversation.otherDisplayName.prefix(1)).uppercased(), id: conversation.otherId ?? conversation.id, size: 36)
        }
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(conversation.otherDisplayName)
              .font(.web(14, conversation.unread > 0 ? .semibold : .medium))
              .foregroundStyle(palette.slate(900))
              .lineLimit(1)
            if let title = conversation.otherTitle, !title.isEmpty {
              Text(title).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let at = conversation.lastMessageAt {
              Text(TasksWhen.relative(at)).font(.web(12)).foregroundStyle(palette.slate(400))
            }
          }
          HStack(spacing: 6) {
            Text(preview)
              .font(.web(13))
              .foregroundStyle(conversation.unread > 0 ? palette.slate(800) : palette.slate(500))
              .lineLimit(1)
              .frame(maxWidth: .infinity, alignment: .leading)
            if conversation.unread > 0 {
              Text(conversation.unread > 9 ? "9+" : String(conversation.unread))
                .font(.web(11, .semibold, tabular: true))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .frame(minWidth: 18, minHeight: 18)
                .background(palette.primarySolid, in: Capsule())
                .accessibilityLabel(Text(ttn("dm.unread", conversation.unread)))
            }
          }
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
      let next = try await repo.conversations()
      if next != conversations { conversations = next }
      failed = false
      loaded = true
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      offline = (error as? MahamError) == .offline
      if !loaded { failed = true }
    }
  }

  private func start(with person: TasksProfile) async {
    guard let repo = model.tasks.repository, let me = model.tasks.me else { return }
    do {
      let id = try await repo.startConversation(with: person.id, me: me.id)
      router.push(.thread(id))
    } catch {
      model.show(error)
    }
  }
}

/// "Who do you want to message?": the team but you, searchable.
struct TasksPersonPicker: View {
  let onPick: (TasksProfile) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var query = ""

  var body: some View {
    let me = model.tasks.me?.id
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let people = model.tasks.team.filter { $0.id != me }
      .filter {
        term.isEmpty || $0.displayName.lowercased().contains(term) || $0.email.lowercased().contains(term)
          || ($0.jobTitle ?? "").lowercased().contains(term)
      }
      .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          TextInput(text: $query, placeholder: tt("dm.searchPeople"), leadingIcon: .search)
          if people.isEmpty {
            Text(tt("dm.noPeople")).font(.web(14)).foregroundStyle(palette.slate(500)).padding(.vertical, 20)
          }
          VStack(spacing: 0) {
            ForEach(people) { person in
              Button {
                Haptics.play(.selection)
                onPick(person)
              } label: {
                HStack(spacing: 10) {
                  AvatarView(profile: person, size: 32)
                  VStack(alignment: .leading, spacing: 1) {
                    Text(person.displayName).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
                    if let job = person.jobTitle, !job.isEmpty {
                      Text(job).font(.web(12)).foregroundStyle(palette.slate(500))
                    }
                  }
                  Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
              }
              .buttonStyle(PressedFill(radius: 0, color: .slate(50)))
            }
          }
        }
        .padding(20)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(tt("dm.pickSomeone"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(tt("common.cancel")) { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}

/// A private conversation: back to the list, the other person, the
/// transcript and the box; read as soon as it opens and as messages come.
struct TasksThreadPage: View {
  let id: String
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @Environment(\.scenePhase) private var scenePhase
  @State private var messages: [TasksChatMessage] = []
  @State private var partner: TasksConversation?
  @State private var loaded = false
  @State private var missing = false
  @State private var failed = false
  @State private var offline = false
  @State private var draft = ""
  @State private var sending = false
  /// The other person is typing (the channel's presence).
  @State private var partnerTyping = false
  @State private var typingSaid = false
  @State private var typingIdle: Task<Void, Never>?
  /// The live channel is joined: new and removed messages come over it.
  @State private var joined = false

  var body: some View {
    let me = model.tasks.me?.id ?? ""
    let name = partner?.otherDisplayName ?? ""
    TasksChatScaffold(
      messages: messages, loaded: loaded, empty: tt("dm.draft"), me: me,
      canDelete: { $0.authorId == me },
      onDelete: { message in Task { await delete(message) } },
      placeholder: tt("dm.placeholder", ["name": name]), draft: $draft, sending: sending,
      onSend: { Task { await send() } },
      typing: partnerTyping && !name.isEmpty
        ? tt("chat.isTyping", ["name": name.split(separator: " ").first.map(String.init) ?? name]) : nil,
      failed: failed, notFound: missing, onRetry: { Task { await load() } }
    ) {
      VStack(alignment: .leading, spacing: 8) {
        Button {
          Haptics.play(.tap)
          if !router.path.isEmpty { router.path.removeLast() }
        } label: {
          HStack(spacing: 6) {
            IconView(.arrowLeft, size: 16).flipsForRightToLeftLayoutDirection(true)
            Text(tt("dm.back"))
          }
          .font(.web(14, .medium))
          .foregroundStyle(palette.slate(600))
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        HStack(spacing: 10) {
          if let other = partner?.otherId.flatMap({ model.tasks.profile($0) }) {
            AvatarView(profile: other, size: 36)
          }
          VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.web(18, .semibold)).foregroundStyle(palette.slate(900))
            HStack(spacing: 4) {
              IconView(.lock, size: 12)
              Text(tt("dm.privateNote"))
            }
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
          }
        }
        .padding(.bottom, 8)
        if offline { TasksOfflineNote().padding(.bottom, 12) }
      }
    }
    // Read on opening, on coming back and once joined (what was missed);
    // again every few seconds while the live channel isn't joined, and once
    // a minute while it is.
    .task(id: "\(scenePhase == .active)-\(joined)") {
      guard scenePhase == .active else { return }
      while !Task.isCancelled {
        await load()
        try? await Task.sleep(for: joined ? joinedRefresh : chatRefresh)
      }
    }
    // Live (direct-thread.tsx's channel): messages as they are sent or
    // removed, and whether the other person is typing.
    .task(id: scenePhase != .background ? "\(id)-\(me)" : "") {
      guard scenePhase != .background, !me.isEmpty, let live = model.tasks.live() else { return }
      let filter = "conversation_id=eq.\(id)"
      let events = await live.subscribe(
        "dm-\(id)",
        tables: [
          RealtimeTable("direct_messages", event: "INSERT", filter: filter),
          RealtimeTable("direct_messages", event: "DELETE", filter: filter),
        ],
        presenceKey: me)
      for await event in events {
        switch event {
        case .subscribed:
          joined = true
          typingSaid = false
          await live.track("dm-\(id)", ["typing": false])
        case .unsubscribed:
          joined = false
        case .change(let change):
          if change.type == "DELETE", let gone = change.id {
            messages.removeAll { $0.id == gone }
          } else {
            await load()
          }
        case .presence(let people):
          partnerTyping = people.contains { key, connections in
            key != me && connections.contains { $0["typing"] == .bool(true) }
          }
        }
      }
      joined = false
      partnerTyping = false
    }
    .onChange(of: draft) { _, text in
      announceTyping(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      typingIdle?.cancel()
      typingIdle = Task {
        try? await Task.sleep(for: .milliseconds(2500))
        guard !Task.isCancelled else { return }
        announceTyping(false)
      }
    }
  }

  /// Says whether this person is mid-sentence, but only when it changes.
  private func announceTyping(_ typing: Bool) {
    guard typing != typingSaid, let live = model.tasks.live() else { return }
    typingSaid = typing
    Task { await live.track("dm-\(id)", ["typing": .bool(typing)]) }
  }

  private func load() async {
    guard let repo = model.tasks.repository, let me = model.tasks.me else { return }
    do {
      if partner == nil {
        partner = try await repo.conversations().first { $0.id == id }
      }
      guard let next = try await repo.directMessages(conversationId: id) else {
        missing = true
        loaded = true
        return
      }
      let arrived = next.last?.id != messages.last?.id
      if next != messages { messages = next }
      offline = false
      failed = false
      loaded = true
      if arrived { try? await repo.markConversationRead(id, userId: me.id) }
    } catch MahamError.offline {
      offline = true
      loaded = true
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      failed = true
      loaded = true
    }
  }

  private func send() async {
    guard let repo = model.tasks.repository, let me = model.tasks.me, !sending else { return }
    sending = true
    defer { sending = false }
    do {
      let sent = try await repo.sendDirectMessage(draft, to: id, by: me.id)
      draft = ""
      Haptics.play(.success)
      if !messages.contains(where: { $0.id == sent.id }) { messages.append(sent) }
    } catch {
      model.show(error)
    }
  }

  private func delete(_ message: TasksChatMessage) async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.deleteDirectMessage(id: message.id)
      messages.removeAll { $0.id == message.id }
      model.confirm(tt("dm.deleted"))
    } catch {
      model.show(error)
    }
  }
}
