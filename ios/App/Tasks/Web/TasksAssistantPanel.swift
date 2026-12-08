import MahamKit
import SwiftUI

// Maham AI, Maham Tasks' assistant (assistant-panel.tsx and use-assistant.ts),
// as a sheet over Maham Tasks: questions about where work stands, answered
// from the board the person can already see, and changes it proposes that
// run only once they press Confirm. The model is reached through Maham One's
// AI service with the person's own token (MahamKit's TasksAssistant); when it
// can't be, the local brain answers, as on the website.

// MARK: The conversation (use-assistant.ts)

/// The conversation, held by the shell so closing the panel keeps it. One
/// question at a time, and one proposal carried out at a time.
@MainActor
@Observable
final class TasksAssistantChat {
  private(set) var messages: [TasksAssistantMessage] = []
  var draft = ""
  /// A question is being answered.
  private(set) var pending = false
  /// The message whose proposal is being carried out.
  private(set) var running: String?
  /// Whose conversation this is; another person forgets it.
  private var owner: String?
  /// Changes when the conversation is forgotten, so an old answer never lands in a new one.
  private var epoch = 0

  func claim(_ person: String?) {
    if owner != nil && owner != person { forget() }
    owner = person
  }

  func forget() {
    epoch += 1
    messages = []
    draft = ""
    pending = false
    running = nil
  }

  /// `send(text)`: the question goes in the thread at once, the answer when it comes.
  func send(_ text: String, model: AppModel) {
    let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !question.isEmpty, !pending else { return }
    let history = messages + [TasksAssistantMessage(role: .user, text: question)]
    messages = history
    draft = ""
    pending = true
    let forEpoch = epoch
    Task { @MainActor [weak self] in
      let reply: String
      var action: TasksAssistantAction?
      do {
        let answer = try await TasksAssistantService.ask(history, model: model)
        reply = answer.text
        action = answer.action
      } catch let refusal as TasksActionError {
        reply = tt(refusal.key)
      } catch {
        // Not even a snapshot of the board could be read.
        reply = tt("assistant.unreachable")
      }
      guard let self, self.epoch == forEpoch else { return }
      self.messages.append(TasksAssistantMessage(role: .assistant, text: reply, action: action))
      self.pending = false
    }
  }

  /// `confirm(messageId)`: the arguments are checked again and carried out
  /// through the same calls the buttons use; the pages behind read again.
  func confirm(_ id: String, model: AppModel, router: TasksRouter) {
    guard running == nil, let message = messages.first(where: { $0.id == id }), let action = message.action,
      message.outcome == nil
    else { return }
    running = id
    let forEpoch = epoch
    Task { @MainActor [weak self] in
      do {
        try await TasksAssistantService.run(action, model: model)
        if let self, self.epoch == forEpoch { self.settle(id, .done) }
        Haptics.play(.success)
        model.confirm(tt("assistant.done"))
        router.reload()
      } catch let partly as TasksActionError where partly.taskWasCreated {
        // The task exists: the proposal is done, so Confirm can't make it twice.
        if let self, self.epoch == forEpoch { self.settle(id, .done) }
        model.show(partly)
        router.reload()
      } catch {
        model.show(error)
      }
      if let self, self.epoch == forEpoch { self.running = nil }
    }
  }

  /// `dismiss(messageId)`: the board is left alone.
  func dismiss(_ id: String) { settle(id, .dismissed) }

  func clear() {
    guard !pending, running == nil else { return }
    messages = []
  }

  private func settle(_ id: String, _ outcome: TasksAssistantMessage.Outcome) {
    guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
    messages[index].outcome = outcome
  }
}

/// Maham Tasks' words in each language: the answer is in the question's
/// language, whichever the interface is in.
@MainActor
enum TasksAssistantWords {
  private static let englishWords = load("tasks-en")
  private static let arabicWords = load("tasks-ar")
  static let english = TasksI18n(arabic: false, words: englishWords, english: englishWords)
  static let arabic = TasksI18n(arabic: true, words: arabicWords, english: englishWords)

  private static func load(_ name: String) -> [String: String] {
    guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url),
      let words = try? JSONDecoder().decode([String: String].self, from: data)
    else { return [:] }
    return words
  }
}

/// Asking and carrying out, with what the app already holds
/// (assistant-actions.ts, snapshot.ts and assistant-run.ts).
@MainActor
enum TasksAssistantService {
  /// `askAssistant(messages)`: the question checked, the board read under
  /// the person's own permissions, then the model or the local brain.
  static func ask(_ history: [TasksAssistantMessage], model: AppModel) async throws -> TasksAssistantAnswer {
    let question = try TasksAssistant.question(in: history)
    let now = Date()
    let snapshot = try await snapshot(model, now: now)
    let auth = model.services?.auth
    let tokens = AITokens(
      current: { [auth] in try await auth?.validSession().accessToken },
      refresh: { [auth] in try await auth?.refresh().accessToken })
    #if DEBUG
      // Preview mode answers from its own board, without the network.
      let client: AIClient? = model.services == nil || PreviewMode.isOn ? nil : AIClient()
    #else
      let client: AIClient? = model.services == nil ? nil : AIClient()
    #endif
    return await TasksAssistant.answer(
      question: question, messages: history, snapshot: snapshot, english: TasksAssistantWords.english,
      arabic: TasksAssistantWords.arabic, client: client, token: tokens, now: now)
  }

  /// `buildSnapshot()`: every open task the person can see (the whole
  /// team's for a manager, their own for a member), the dashboard's counts,
  /// the live projects (newest first) and the team. Offline, Today's and
  /// Home's last full reads, as those pages show them; without them, no
  /// answer (the website's "can't be reached"), never figures made from only
  /// the person's own tasks.
  static func snapshot(_ model: AppModel, now: Date) async throws -> TasksAssistantSnapshot {
    let store = model.tasks
    guard let me = store.me else { throw MahamError.notInTasks }
    let zone = TimeZone.current
    let open: [TaskItem]
    let counts: TaskCounts
    if let repo = store.repository {
      do {
        async let page = repo.openTasks()
        async let counted = repo.counts(zone: zone)
        (open, counts) = try await (page.tasks, counted)
      } catch MahamError.offline {
        guard let today = store.pageCopies.today, let home = store.pageCopies.home else { throw MahamError.offline }
        open = today.open
        counts = home.counts
      }
    } else {
      open = TaskFilter.pending.apply(store.myTasks, now: now, zone: zone)
      counts = TaskCounts(tasks: store.myTasks, now: now, zone: zone)
    }
    let projects = store.projects.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    return TasksAssistantSnapshot.build(
      viewer: me, open: open, counts: counts, projects: projects, team: store.team,
      locale: LanguageStore.shared.isArabic ? .ar : .en, zone: zone, now: now)
  }

  /// `runAssistantAction(action)`: checked again, refused when the person
  /// could not do it by hand, then done as the buttons do it.
  static func run(_ action: TasksAssistantAction, model: AppModel) async throws {
    let command = try TasksAssistantRun.validate(action)
    let store = model.tasks
    switch command {
    case .create(let draft):
      if let refusal = TasksAssistantRun.refusal(command, task: nil, can: store.can) {
        throw TasksActionError(refusal)
      }
      // Only a project and people this person can see: what the card showed
      // is what is made (an unknown project would read "General" on it).
      if let project = draft.projectId, store.project(project) == nil { throw TasksActionError("db.notFound") }
      if draft.assigneeIds.contains(where: { store.profile($0) == nil }) { throw TasksActionError("db.notFound") }
      try await store.create(draft)
    case .setStatus(let id, let status):
      let task = try await store.task(id)
      if let refusal = TasksAssistantRun.refusal(command, task: task, can: store.can) {
        throw TasksActionError(refusal)
      }
      guard let task else { return }
      try await store.setStatus(task, to: status)
    case .reschedule(let id, let due):
      let task = try await store.task(id)
      if let refusal = TasksAssistantRun.refusal(command, task: task, can: store.can) {
        throw TasksActionError(refusal)
      }
      guard let task else { return }
      try await store.reschedule(task, to: due)
    }
  }
}

// MARK: The panel (assistant-panel.tsx)

/// The panel: its header with Clear and Close, the openers or the thread,
/// and the box to ask in.
struct TasksAssistantPanel: View {
  let chat: TasksAssistantChat
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @Environment(\.dismiss) private var dismiss
  @FocusState private var typing: Bool

  var body: some View {
    VStack(spacing: 0) {
      header
      Divider().overlay(palette.slate(100))
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            if chat.messages.isEmpty {
              welcome
            } else {
              ForEach(chat.messages) { message in
                TasksAssistantBubble(
                  message: message, running: chat.running == message.id,
                  // One proposal at a time: the others wait while one is written.
                  blocked: chat.running != nil && chat.running != message.id,
                  onConfirm: { chat.confirm(message.id, model: model, router: router) },
                  onDismiss: { chat.dismiss(message.id) })
              }
              if chat.pending { TasksAssistantThinking() }
            }
            Color.clear.frame(height: 1).id("end")
          }
          .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: chat.messages.count) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
        .onChange(of: chat.pending) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
      }
      Divider().overlay(palette.slate(100))
      composer
    }
    .background(palette.surface)
    .task(id: model.tasks.me?.id ?? "") { chat.claim(model.tasks.me?.id) }
  }

  private var header: some View {
    HStack(spacing: 8) {
      IconView(.sparkles, size: 16)
        .foregroundStyle(palette.primary(700))
        .frame(width: 32, height: 32)
        .background(palette.primary(50), in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        Text(tt("nav.assistant")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
        Text(tt("assistant.subtitle")).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if !chat.messages.isEmpty {
        WebButton(icon: .rotateCcw, label: tt("assistant.clear"), variant: .ghost, size: .iconSmall) { chat.clear() }
          .disabled(chat.pending || chat.running != nil)
      }
      WebButton(icon: .x, label: tt("assistant.close"), variant: .ghost, size: .iconSmall, haptic: .close) { dismiss() }
    }
    .padding(.leading, 16)
    .padding(.trailing, 8)
    .padding(.vertical, 10)
  }

  /// What it can be asked, as outlined rows.
  private var welcome: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(tt("assistant.welcome"))
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
        .fixedSize(horizontal: false, vertical: true)
      VStack(spacing: 8) {
        ForEach(TasksAssistant.starters, id: \.self) { key in
          Button {
            Haptics.play(.tap)
            chat.send(tt(key), model: model)
          } label: {
            Text(tt(key))
              .font(.web(14))
              .foregroundStyle(palette.slate(700))
              .multilineTextAlignment(.leading)
              .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
              .padding(.horizontal, 12)
              .overlay(RoundedRectangle(cornerRadius: WebRadius.lg).stroke(palette.slate(200), lineWidth: 1))
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(chat.pending)
        }
      }
    }
  }

  /// The box and Send; the characters left only near the limit.
  private var composer: some View {
    @Bindable var chat = chat
    let length = chat.draft.utf16.count
    let empty = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return HStack(alignment: .bottom, spacing: 8) {
      TextField(tt("assistant.placeholder"), text: $chat.draft, axis: .vertical)
        .font(.web(15))
        .lineLimit(1...6)
        .focused($typing)
        .submitLabel(.send)
        .onChange(of: chat.draft) { before, text in draftChanged(from: before, to: text) }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .accessibilityLabel(Text(tt("assistant.ask")))
      if length > 1600 {
        Text(String(TasksAssistant.maxQuestionLength - length))
          .font(.web(11, tabular: true))
          .foregroundStyle(length >= TasksAssistant.maxQuestionLength ? palette[.amber(700)] : palette.slate(500))
          .frame(minHeight: 44)
      }
      WebButton(icon: .cornerDownLeft, label: tt("assistant.send"), variant: .primary, size: .icon, loading: chat.pending) {
        chat.send(chat.draft, model: model)
      }
      .disabled(chat.pending || empty)
      .flipsForRightToLeftLayoutDirection(true)
    }
    .padding(6)
    .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).stroke(palette.slate(200), lineWidth: 1))
    .padding(.horizontal, 12)
    .padding(.top, 12)
    .padding(.bottom, 8)
  }

  /// Return sends, as Enter does on the website (a line break pasted in
  /// stays, and the keyboard's correction of the last word goes with it);
  /// and no more than 2,000 characters, counted as the website's
  /// `maxLength` counts them. A box of several lines types Return as a line
  /// break, so `onSubmit` never comes: this is the only way it sends.
  private func draftChanged(from before: String, to text: String) {
    if let question = TasksAssistant.returnPressed(before: before, after: text) {
      chat.draft = question
      chat.send(question, model: model)
    } else if text.utf16.count > TasksAssistant.maxQuestionLength {
      chat.draft = TasksNoteLimits.clip(text, to: TasksAssistant.maxQuestionLength)
    }
  }
}

/// The small Maham AI mark beside an answer.
private struct TasksAssistantMark: View {
  @Environment(\.palette) private var palette

  var body: some View {
    IconView(.sparkles, size: 14)
      .foregroundStyle(palette.primary(600))
      .frame(width: 24, height: 24)
      .background(palette.primary(50), in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
      .accessibilityHidden(true)
  }
}

/// A question, in the main colour on the end side; an answer, grey beside
/// the mark, with its proposal under it. The corner nearest the speaker is clipped.
private struct TasksAssistantBubble: View {
  let message: TasksAssistantMessage
  let running: Bool
  let blocked: Bool
  let onConfirm: () -> Void
  let onDismiss: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    if message.role == .user {
      HStack(spacing: 0) {
        Spacer(minLength: 40)
        Text(message.text)
          .font(.web(14))
          .foregroundStyle(palette.onPrimary)
          .textSelection(.enabled)
          // The words only: the bubble keeps the interface's clipped corner.
          .tasksAssistantDirection(message.text)
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .background(
            palette.primarySolid,
            in: UnevenRoundedRectangle(
              topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 6, topTrailingRadius: 16)
          )
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(tt("assistant.youAsked") + message.text))
      }
    } else {
      HStack(alignment: .top, spacing: 8) {
        TasksAssistantMark().padding(.top, 2)
        VStack(alignment: .leading, spacing: 10) {
          if !message.text.isEmpty {
            TasksAssistantAnswerText(text: message.text)
              .accessibilityElement(children: .ignore)
              .accessibilityLabel(Text(tt("assistant.answered") + message.text))
          }
          if let preview = message.action?.preview {
            TasksAssistantProposal(
              preview: preview, outcome: message.outcome, running: running, blocked: blocked, onConfirm: onConfirm,
              onDismiss: onDismiss)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
          palette.slate(100),
          in: UnevenRoundedRectangle(
            topLeadingRadius: 16, bottomLeadingRadius: 6, bottomTrailingRadius: 16, topTrailingRadius: 16))
        Spacer(minLength: 16)
      }
    }
  }
}

/// An answer's plain text: runs of lines as paragraphs, "• " lines as a
/// list with a hanging indent.
private struct TasksAssistantAnswerText: View {
  let text: String
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(TasksAssistantText.blocks(text).enumerated()), id: \.offset) { _, block in
        switch block {
        case .paragraph(let lines):
          Text(lines)
        case .bullets(let items):
          VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
              HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "•").opacity(0.6)
                Text(item)
              }
            }
          }
        }
      }
    }
    .font(.web(13))
    .foregroundStyle(palette.slate(900))
    .textSelection(.enabled)
    .tasksAssistantDirection(text)
  }
}

/// A change the assistant would like to make, and the decision about it.
/// Once decided it stays as a record of what was agreed, its buttons
/// replaced by the outcome.
private struct TasksAssistantProposal: View {
  let preview: TasksAssistantPreview
  let outcome: TasksAssistantMessage.Outcome?
  let running: Bool
  let blocked: Bool
  let onConfirm: () -> Void
  let onDismiss: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      Text(preview.heading).font(.web(12, .semibold)).foregroundStyle(palette.slate(900))
      VStack(alignment: .leading, spacing: 4) {
        ForEach(Array(preview.rows.enumerated()), id: \.offset) { _, row in
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.label).foregroundStyle(palette.slate(500)).frame(width: 80, alignment: .leading)
            Text(row.value).foregroundStyle(palette.slate(800)).frame(maxWidth: .infinity, alignment: .leading)
          }
          .font(.web(12))
          .accessibilityElement(children: .combine)
        }
      }
      .padding(.top, 8)
      if let outcome {
        HStack(spacing: 6) {
          if outcome == .done { IconView(.check, size: 14) }
          Text(tt(outcome == .done ? "assistant.done" : "assistant.dismissed"))
        }
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
        .padding(.top, 10)
      } else {
        HStack(spacing: 6) {
          WebButton(
            running ? tt("assistant.working") : tt("assistant.confirm"), size: .sm, loading: running, action: onConfirm
          )
          .disabled(running || blocked)
          WebButton(tt("assistant.dismiss"), variant: .ghost, size: .sm, action: onDismiss)
            .disabled(running || blocked)
        }
        .padding(.top, 10)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.surface, in: shape)
    .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
  }
}

/// Three dots while an answer is on its way.
private struct TasksAssistantThinking: View {
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(alignment: .center, spacing: 8) {
      TasksAssistantMark()
      TimelineView(.animation) { context in
        let time = context.date.timeIntervalSinceReferenceDate
        HStack(spacing: 4) {
          ForEach(0..<3, id: \.self) { dot in
            Circle()
              .fill(palette.slate(400))
              .frame(width: 6, height: 6)
              .opacity(Self.glow(time, dot))
          }
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .background(
        palette.slate(100),
        in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 6, bottomTrailingRadius: 16, topTrailingRadius: 16))
      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(tt("assistant.thinking")))
  }

  /// `animate-pulse`, each dot 160 ms after the one before.
  private static func glow(_ time: Double, _ dot: Int) -> Double {
    let phase = (time - Double(dot) * 0.16) / 1.2 * 2 * Double.pi
    return 0.35 + 0.65 * (0.5 + 0.5 * sin(phase))
  }
}

/// The menu's way in (sidebar-nav.tsx): Maham AI, and what it is for.
struct TasksAssistantLauncher: View {
  let action: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    Button {
      Haptics.play(.open)
      action()
    } label: {
      HStack(spacing: 10) {
        IconView(.sparkles, size: 16)
          .foregroundStyle(palette.primary(600))
          .frame(width: 32, height: 32)
          .background(palette.primary(50), in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
        VStack(alignment: .leading, spacing: 0) {
          Text(tt("nav.assistant")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
          Text(tt("nav.assistantHint")).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(8)
      .background(palette.surface, in: shape)
      .overlay(shape.strokeBorder(palette.hairline, lineWidth: 1))
      .boxShadow(WebShadow.xs, in: shape)
      .contentShape(shape)
    }
    .buttonStyle(PressedScale())
    .accessibilityLabel(Text(tt("nav.assistant")))
    .accessibilityHint(Text(tt("nav.assistantHint")))
  }
}

extension View {
  /// `dir="auto"` for an answer: Arabic reads right to left whatever the interface is in.
  @MainActor
  fileprivate func tasksAssistantDirection(_ text: String) -> some View {
    let ui: InterfaceLanguage = LanguageStore.shared.isArabic ? .ar : .en
    return environment(\.layoutDirection, TasksAssistant.answerLanguage(text, ui: ui) == .ar ? .rightToLeft : .leftToRight)
  }
}
