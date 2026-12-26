import AVFAudio
import Combine
import MahamKit
import SwiftUI
import UIKit

// The assistant on every page. The day's report, the company's figures and
// records, and opening forms are worked out on this iPhone (App/Assistant).
// Any other question goes to the AI service, once the owner or an admin
// turned it on (src/features/ai): it is sent only what is typed or said, the
// app and page the person is on, their role and the app's language, never a
// record; ID numbers, IBANs and the like are hidden first.

enum AIAssistant {
  /// `useAiAvailability() === 'on'`: the company's switch on, kept in the
  /// cloud, shared with this person and they signed in to it.
  @MainActor
  static func available(_ model: AppModel) -> Bool {
    let one = model.one
    guard let link = one.syncState, let userId = one.userId, link.userId == userId, link.status != .removed else {
      return false
    }
    return one.company?["ai"]?["on"] == .bool(true)
  }

  /// `accessKey(role, permissions)`: the role and the owner's limits on the
  /// person, in a fixed order, as one comparable text; nil while not known.
  static func accessKey(known: Bool, role: MemberRole?, limits: [String: String]) -> String? {
    guard known else { return nil }
    let sorted = limits.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
    return "\(role?.rawValue ?? "")|\(sorted)"
  }

  /// `useAiContext()`: the system instruction, where the person is and the questions to start with.
  @MainActor
  static func context(_ suite: SuiteState, path: String) -> AIContext.PageContext {
    let current = suite.currentApp(path: path)
    let open = suite.visibleApps
    return AIContext.pageContext(
      pathname: PathMatch.pathOnly(path), current: guide(current, suite), open: open.map { guide($0, suite) },
      settings: SuSettings.items.map { (path: $0.path, label: $0.label) },
      language: LanguageStore.shared.isArabic ? .ar : .en, role: suite.role, translate: { t($0) })
  }

  /// An app's sidebar as this company shows it (`GuideApp`).
  @MainActor
  private static func guide(_ app: SuiteApp, _ suite: SuiteState) -> AIGuideApp {
    let nav = app.visibleNav(suite.flags).map { entry -> AIGuideEntry in
      switch entry {
      case .link(let link): return .link(AIGuideLink(to: link.to, label: link.label, end: link.end))
      case .group(let group):
        return .group(label: group.label, children: group.children.map { AIGuideLink(to: $0.to, label: $0.label) })
      }
    }
    return AIGuideApp(
      id: AIAppId(rawValue: app.id.rawValue) ?? .books, name: app.name, nameAr: app.nameAr, nav: nav,
      footer: app.footer.map { AIGuideLink(to: $0.to, label: $0.label, end: $0.end) })
  }

  /// `hiddenLine(kind, count)`: "1 ID number was hidden before sending".
  static func hiddenLine(_ kind: AIHiddenKind, _ count: Int) -> String {
    switch kind {
    case .id: tp(count, "{count} ID number was hidden before sending", "{count} ID numbers were hidden before sending")
    case .iban: tp(count, "{count} IBAN was hidden before sending", "{count} IBANs were hidden before sending")
    case .account:
      tp(count, "{count} account number was hidden before sending", "{count} account numbers were hidden before sending")
    case .phone:
      tp(count, "{count} phone number was hidden before sending", "{count} phone numbers were hidden before sending")
    case .email:
      tp(count, "{count} email address was hidden before sending", "{count} email addresses were hidden before sending")
    case .number:
      tp(count, "{count} long number was hidden before sending", "{count} long numbers were hidden before sending")
    }
  }

  /// `aiErrorMessage(error)`.
  static func message(_ error: Error?) -> String {
    let (key, vars) = AIError.messageKey(for: error ?? AIError(.internal))
    return t(key, vars)
  }
}

/// The panel over the shell, the bar's place over the tabs, the report that opens by itself in the
/// morning, and whose conversation it is: another person, company or role forgets it.
struct AIAssistantHost: ViewModifier {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite
  @Environment(ShellChrome.self) private var chrome

  func body(content: Content) -> some View {
    @Bindable var ai = model.ai
    let owner = AssistantDay.owner(model)
    let access = AIAssistant.accessKey(known: suite.roleKnown, role: suite.role, limits: model.one.myLimits)
    let company = AssistantDay.hasCompany(model)
    content
      // ⌘J opens it too, as Ctrl J or ⌘J does on the web (a keyboard on an iPad or iPhone).
      .background {
        if company {
          Button(t("AI assistant")) { ai.open() }
            .keyboardShortcut("j", modifiers: .command)
            .opacity(0)
            .accessibilityHidden(true)
        }
      }
      // Swept down too, not only by its button.
      .haptic(.close, trigger: ai.isOpen) { was, now in was && !now }
      .sheet(isPresented: $ai.isOpen, onDismiss: { ai.closed() }) {
        AIAssistantPanel(path: router.currentPath)
          .environment(model)
          .environment(router)
          .environment(suite)
          .environment(chrome)
          .ownPage()
      }
      .task(id: "\(owner) \(access ?? "")") {
        if model.one.userId != nil {
          AssistantLater.shared.open(owner)
          ai.claim(owner, access: access)
        } else {
          ai.forget()
        }
      }
      // The company's switch turned off, or this person taken off it: what the AI said goes.
      .onChange(of: AIAssistant.available(model)) { was, on in
        if was && !on && model.one.syncState != nil { ai.forget() }
      }
      .modifier(AssistantMorning())
      .modifier(AssistantQuiet(speaker: ai.speaker))
  }
}

/// Reading aloud ends when the app is left or a call comes: the figures are never read on later,
/// when nobody asked.
private struct AssistantQuiet: ViewModifier {
  let speaker: AssistantSpeaker

  /// A call or another app's sound; Apple tells it on any thread.
  private static let interruptions = NotificationCenter.default
    .publisher(for: AVAudioSession.interruptionNotification)
    .receive(on: DispatchQueue.main)

  func body(content: Content) -> some View {
    content
      .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
        speaker.stop()
      }
      .onReceive(Self.interruptions) { note in
        let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        if type == AVAudioSession.InterruptionType.began.rawValue { speaker.stop() }
      }
  }
}

/// The daily report opens by itself the first time each day the person is on Today with nothing
/// else being done, once the company's records are here. The panel's menu turns it off.
private struct AssistantMorning: ViewModifier {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(ShellChrome.self) private var chrome
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage(AIAssistantStore.morningKey) private var morning = true

  func body(content: Content) -> some View {
    // Tried again on coming to Today: the app may come back on another page.
    let onToday = router.tab == .today && router.path.isEmpty
    content.task(id: "\(scenePhase == .active) \(AssistantDay.ready(model)) \(AssistantDay.owner(model)) \(onToday)") {
      guard morning, scenePhase == .active, AssistantDay.hasCompany(model), AssistantDay.ready(model) else { return }
      #if DEBUG
        // Pictures show what they ask for.
        if PreviewMode.isOn { return }
      #endif
      let key = "almail-assistant-seen:\(AssistantDay.owner(model))"
      let today = ISODates.today()
      guard UserDefaults.standard.string(forKey: key) != today else { return }
      // The first screen settles first; someone already doing something isn't interrupted.
      try? await Task.sleep(for: .milliseconds(1100))
      guard !Task.isCancelled else { return }
      // The person opened the assistant themselves: the report is in front of them. Not while it
      // listens (Siri, Control Center, the microphone): the report is dimmed behind what is said.
      if model.ai.isOpen, model.ai.turns.isEmpty, !model.ai.voice.listening {
        UserDefaults.standard.set(today, forKey: key)
        return
      }
      let free =
        router.tab == .today && router.path.isEmpty && !chrome.searchOpen && !chrome.keyboardVisible
        && !model.ai.isOpen && model.pendingLink == nil && !UnsavedChanges.shared.any
      // Seen only once it was shown: until then the day is still to come.
      guard free else { return }
      UserDefaults.standard.set(today, forKey: key)
      Haptics.play(.knock)
      model.ai.openReport()
    }
  }
}

/// The assistant: the day's report and what can be said, then the conversation, with the box to
/// type in and the microphone. What the company's records answer is worked out here; other
/// questions go to the AI service, when the company turned it on.
struct AIAssistantPanel: View {
  let path: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite
  @Environment(ShellChrome.self) private var chrome
  @Environment(\.palette) private var palette
  @Environment(\.dismiss) private var dismiss
  @FocusState private var typing: Bool
  /// The conversation stays at its end while an answer grows, until the person scrolls up to read.
  @State private var follows = true
  @State private var detent = PresentationDetent.large
  @AppStorage(AIAssistantStore.morningKey) private var morning = true
  @AppStorage(AIAssistantStore.speaksKey) private var speaks = false

  private var brain: AssistantBrain { AssistantBrain(model: model, router: router, suite: suite, chrome: chrome) }

  var body: some View {
    let ai = model.ai
    NavigationStack {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            if ai.turns.isEmpty {
              AssistantReport(brain: brain)
              AssistantSuggestions(brain: brain, path: path)
            } else {
              ForEach(ai.turns) { turn in
                AITurnView(turn: turn, reply: ai.replies[turn.id], brain: brain, answering: ai.answering) {
                  retry(turn.id)
                }
              }
              // The phone is on an answer of its own: finding a record, adding up the ledger.
              if ai.working { AssistantWritingDots(after: 0.2) }
            }
            Color.clear.frame(height: 1).id("end")
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
            // The daily report is read from its top.
            guard follows, let last = ai.turns.last, ai.replies[last.id]?.report != true else { return }
            withAnimation(.smooth(duration: 0.2)) { proxy.scrollTo("end", anchor: .bottom) }
          }
        }
        .scrollDismissesKeyboard(.interactively)
        .onScrollPhaseChange { _, phase, context in
          if phase == .interacting {
            follows = false
          } else if phase == .idle {
            let seen = context.geometry
            let end = seen.contentSize.height + seen.contentInsets.bottom
            if end - (seen.contentOffset.y + seen.containerSize.height) < 60 { follows = true }
          }
        }
        // What is said is what matters while it listens.
        .opacity(ai.voice.listening ? 0.35 : 1)
        .allowsHitTesting(!ai.voice.listening)
        // Out of VoiceOver's reach too: read aloud, it would be heard as what is asked.
        .accessibilityHidden(ai.voice.listening)
        .onChange(of: ai.turns.count) { _, _ in
          detent = .large
          follows = true
          withAnimation {
            if let last = ai.turns.last, ai.replies[last.id]?.report == true {
              proxy.scrollTo(last.id, anchor: .top)
            } else {
              proxy.scrollTo("end", anchor: .bottom)
            }
          }
        }
      }
      // The same faint light as behind the menu, under the report and the chat; listening has its own.
      .background {
        ZStack {
          palette.grouped.ignoresSafeArea()
          // Over the keyboard when that is up, so it meets the one behind the typing bar.
          palette.grouped
            .overlay(alignment: .bottom) { MenuGlowView(shown: !ai.voice.listening) }
            .ignoresSafeArea(.container)
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        if ai.voice.listening {
          AssistantListening(voice: ai.voice) { listen() }
            .transition(.opacity)
        } else {
          VStack(spacing: 0) {
            ChatDone(shown: typing) { typing = false }
            composer
          }
          .animation(WebMotion.fade, value: typing)
        }
      }
      .animation(WebMotion.fade, value: ai.voice.listening)
      .navigationTitle(t("AI assistant"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            dismiss()
          } label: {
            Image(systemName: "xmark")
          }
          .accessibilityLabel(Text(t("Close")))
        }
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            if !ai.turns.isEmpty {
              Button {
                ai.newChat()
              } label: {
                Label(t("Daily report"), systemImage: "sun.max")
              }
            }
            Section {
              Toggle(t("Show the report every morning"), isOn: $morning)
              Toggle(t("Read answers to me when I speak"), isOn: $speaks)
            }
          } label: {
            Image(systemName: "ellipsis")
          }
          .accessibilityLabel(Text(t("More actions")))
        }
      }
    }
    .presentationDetents([.medium, .large], selection: $detent)
    .presentationDragIndicator(.visible)
    .environment(\.openURL, OpenURLAction { url in follow(url) })
    // Also when it is asked for with the panel already open (Siri, Control Center).
    .onChange(of: ai.startsListening, initial: true) { _, starts in
      guard starts else { return }
      ai.startsListening = false
      // Asked for a while ago (another sheet was in front until now): the panel, without the microphone.
      guard Date().timeIntervalSince(ai.listenAsked) < 5 else { return }
      detent = .medium
      listen()
    }
    // What the first answer needs is made ready once the panel has come up, and the way to the AI
    // service is opened again when something is being asked after a while.
    .task {
      try? await Task.sleep(for: .milliseconds(400))
      if !Task.isCancelled { await brain.warm() }
    }
    .onChange(of: typing || ai.voice.listening) { _, asks in
      if asks { Task { await brain.warm() } }
    }
    // Nothing listens while the app is away.
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
      if ai.voice.listening && ai.voice.permitted { ai.voice.stop() }
    }
  }

  private var composer: some View {
    @Bindable var ai = model.ai
    let empty = ai.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return VStack(spacing: 8) {
      AssistantVoiceProblem(voice: ai.voice)
      HStack(alignment: .bottom, spacing: 8) {
        TextField(t("Ask or tell me what to do"), text: $ai.draft, axis: .vertical)
          .font(.web(17))
          .lineLimit(1...6)
          .focused($typing)
          .ownsKeyboardDone()
          .submitLabel(.send)
          .onSubmit { ask(ai.draft) }
          // `maxLength`, counted as the browser counts (UTF-16 units: a vowel mark is one).
          .onChange(of: ai.draft) { _, text in
            if text.utf16.count > AIConfig.maxQuestionLength {
              // Cut between whole characters, so an emoji is never split in half.
              var kept = ""
              var units = 0
              for character in text {
                units += character.utf16.count
                if units > AIConfig.maxQuestionLength { break }
                kept.append(character)
              }
              ai.draft = kept
            }
          }
          .padding(.leading, 14)
          .padding(.vertical, 11)
          .accessibilityLabel(Text(t("Your question")))
        Group {
          // Only an answer of the AI service can be stopped: the phone's own comes in a moment.
          if AIChat.isAnswering(ai.turns) {
            round("stop.fill", t("Stop"), filled: false) { ai.stop() }
          } else if empty {
            round("mic.fill", t("Speak to the assistant"), filled: true) { listen() }
              // VoiceOver stops talking once this is tapped: the microphone would hear it.
              .accessibilityAddTraits(.startsMediaSession)
          } else {
            round("arrow.up", t("Send"), filled: true) { ask(ai.draft) }
          }
        }
        .padding(4)
      }
      .background(palette.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(palette.separator, lineWidth: 1))
      if AIAssistant.available(model), !ai.turns.isEmpty {
        Text(t("AI can make mistakes. Check important answers."))
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, 8)
    .padding(.bottom, 10)
    // What is written scrolls away under the bar; the light goes on behind it, the same one in the same place.
    .background {
      ZStack {
        palette.grouped.ignoresSafeArea()
        palette.grouped
          .overlay(alignment: .bottom) { MenuGlowView() }
          .clipped()
          .ignoresSafeArea(.container)
      }
    }
  }

  private func round(_ symbol: String, _ name: String, filled: Bool, action: @escaping () -> Void) -> some View {
    Button {
      Haptics.play(.tap)
      action()
    } label: {
      Image(systemName: symbol)
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(filled ? palette.onPrimary : palette.slate(700))
        .frame(width: 38, height: 38)
        .background(filled ? palette.primarySolid : palette.fill, in: Circle())
        .contentShape(Circle().inset(by: -4))
    }
    .buttonStyle(PressedScale())
    .accessibilityLabel(Text(name))
  }

  /// The microphone: what is said is asked, as if typed.
  private func listen() {
    let ai = model.ai
    typing = false
    ai.speaker.stop()
    ai.voice.start(hints: brain.spokenNames) { said, capped in
      // Cut off at its longest, it may be half a sentence: it waits in the box to be read first.
      if capped { ai.draft = AIChat.draft(ai.draft, adding: said) } else { ask(said, byVoice: true) }
    }
  }

  private func ask(_ text: String, byVoice: Bool = false) {
    let ai = model.ai
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    if ai.answering {
      // An earlier answer is still being written: what was said waits in the box.
      if byVoice { ai.draft = AIChat.draft(ai.draft, adding: text) }
      return
    }
    ai.said(byVoice: byVoice)
    let brain = self.brain
    Task { await brain.ask(text, path: path) }
  }

  private func retry(_ id: String) {
    Task { await retried(id) }
  }

  private func retried(_ id: String) async {
    let ai = model.ai
    let brain = self.brain
    let said = ai.question(before: id)
    // The page the panel was opened on: what "this" and "them" in the question mean.
    let page = path
    let known = await model.one.aiKnownValues()
    ai.retry(
      id, system: brain.system(page), known: known, auth: model.services?.auth,
      act: { [place = ai.place] in await brain.act(on: $0, said: said, asked: place, path: page) })
  }

  /// A link in an answer: a page of Maham One opens here; nothing opens the website.
  private func follow(_ url: URL) -> OpenURLAction.Result {
    if MahamLinks.isTasks(url) {
      // The exact page of Maham Tasks, in the app (as a company link opens it).
      model.ai.close { [router, suite] in
        router.guarded {
          suite.tasksLink = url.path + (url.query.map { "?" + $0 } ?? "")
          suite.department = .tasks
        }
      }
      return .handled
    }
    if let path = MahamLinks.path(url) {
      brain.perform(.path(path))
      return .handled
    }
    // Another of Maham's sites never opens the website; another https site opens in the browser.
    if MahamLinks.isMaham(url) { return .discarded }
    return url.scheme == "https" ? .systemAction : .discarded
  }
}

/// A question as it was sent, or an answer as it is written.
private struct AITurnView: View {
  let turn: AIChat.Turn
  /// What was worked out on the phone for it.
  let reply: AssistantReply?
  let brain: AssistantBrain
  let answering: Bool
  let onRetry: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

  /// Written out as it comes up, the once; read aloud by VoiceOver it is all there at once.
  private var isNew: Bool { model.ai.unwritten.contains(turn.id) && !reduceMotion && !voiceOver }

  var body: some View {
    if turn.role == .user {
      VStack(alignment: .trailing, spacing: 4) {
        Text(turn.text)
          .font(.web(16))
          .foregroundStyle(palette.onPrimary)
          .padding(.horizontal, 14)
          .padding(.vertical, 8)
          .background(palette.primarySolid, in: UnevenRoundedRectangle(
            topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 6, topTrailingRadius: 16))
          .frame(maxWidth: 300, alignment: .trailing)
        if let hidden = turn.hidden {
          let lines = AIPrivacy.hiddenKinds.compactMap { kind -> String? in
            guard let count = hidden[kind], count > 0 else { return nil }
            return AIAssistant.hiddenLine(kind, count)
          }
          if !lines.isEmpty {
            HStack(alignment: .top, spacing: 6) {
              IconView(.eyeOff, size: 14)
              Text(lines.joined(separator: "\n"))
            }
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    } else if let reply {
      VStack(alignment: .leading, spacing: 12) {
        if !reply.report && !turn.text.isEmpty {
          AnswerWriter(text: turn.text, ended: true, writes: isNew) { pace in
            let words = Text(turn.text)
              .font(.web(17))
              .foregroundStyle(palette.slate(900))
            // All of it is laid out from the start: what is under it doesn't move.
            if let pace {
              words.textRenderer(WritingTail(hidden: Double(turn.text.count) - pace.shown))
                .fixedSize(horizontal: false, vertical: true)
            } else {
              words.textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
          }
        }
        AssistantReplyBody(reply: reply, brain: brain)
          .modifier(ComesIn(animated: isNew))
      }
      // A phone's own answer in the place of the AI service's is written anew.
      .id("reply:\(turn.id)")
      .onAppear { model.ai.written(turn.id) }
      .frame(maxWidth: .infinity, alignment: .leading)
    } else {
      VStack(alignment: .leading, spacing: 8) {
        if !turn.text.isEmpty {
          AnswerWriter(text: turn.text, ended: turn.status != .streaming, writes: isNew) { pace in
            if let pace {
              let part = pace.part(of: turn.text)
              AIAnswerMarkdown(text: AIMarkdown.whileWritten(part.text), hidden: part.hidden)
            } else {
              // Written out: it can be copied.
              VStack(alignment: .leading, spacing: 8) {
                AIAnswerMarkdown(text: turn.text)
                if turn.status == .done || turn.status == .stopped {
                  WebButton(t("Copy"), icon: .copy, variant: .ghost, size: .xs) {
                    UIPasteboard.general.string = turn.text
                    model.confirm(t("Copied"))
                  }
                  .padding(.leading, -8)
                }
              }
            }
          }
          .onAppear { model.ai.written(turn.id) }
        } else if turn.status == .streaming {
          AssistantWritingDots()
        }
        if turn.status == .error {
          VStack(alignment: .leading, spacing: 8) {
            Text(AIAssistant.message(turn.error)).font(.web(14)).foregroundStyle(palette[.red(800)])
            WebButton(t("Try again"), icon: .rotateCcw, variant: .outline, size: .xs, action: onRetry)
              .disabled(answering)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(palette[.red(50)], in: RoundedRectangle(cornerRadius: 8))
        }
        if turn.status == .stopped {
          HStack(spacing: 8) {
            Text(t("Stopped")).font(.web(12)).foregroundStyle(palette.slate(500))
            WebButton(t("Try again"), icon: .rotateCcw, variant: .ghost, size: .xs, action: onRetry)
              .disabled(answering)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

/// The answer's Markdown (`Markdown`, src/features/ai/markdown.tsx), read
/// by MahamKit's `AIMarkdown` as the web reads it: paragraphs with their
/// line breaks, headings, lists (nested, numbered from where they start),
/// quotes, tables, rules and code; bold, italics, code and https links inline.
private struct AIAnswerMarkdown: View {
  let text: String
  /// While it is being written: how many of its last letters are not out yet.
  var hidden: Double?
  @Environment(\.palette) private var palette

  var body: some View {
    let blocks = AIMarkdown.blocks(text)
    let written = VStack(alignment: .leading, spacing: 10) {
      ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
        blockView(block, hidden: index == blocks.count - 1 ? hidden : nil)
      }
    }
    .font(.web(16))
    .foregroundStyle(palette.slate(800))
    if hidden == nil { written.textSelection(.enabled) } else { written }
  }

  /// `hidden` is given to the block being written, the last one.
  @ViewBuilder
  private func blockView(_ block: AIMarkdown.Block, hidden: Double?) -> some View {
    switch block {
    case .heading(let line):
      Text(inline(line)).font(.web(16, .semibold)).foregroundStyle(palette.slate(900)).written(hidden)
        .autoDirection(line)
    case .paragraph(let lines):
      Text(inline(lines.joined(separator: "\n"))).written(hidden).autoDirection(lines.first ?? "")
    case .list(let ordered, let start, let items):
      AIListView(items: items, ordered: ordered, start: start, hidden: hidden)
    case .code(let code):
      ScrollView(.horizontal, showsIndicators: false) {
        Text(verbatim: code)
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(palette.slate(800))
          .padding(12)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.slate(100), in: RoundedRectangle(cornerRadius: 8))
      .environment(\.layoutDirection, .leftToRight)
    case .quote(let lines):
      Text(inline(lines.joined(separator: "\n")))
        .foregroundStyle(palette.slate(600))
        .written(hidden)
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(palette.slate(200)).frame(width: 2) }
        .autoDirection(lines.first ?? "")
    case .table(let head, let rows):
      ScrollView(.horizontal, showsIndicators: false) {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
          GridRow {
            ForEach(Array(head.enumerated()), id: \.offset) { _, cell in
              Text(inline(cell)).font(.web(12, .semibold)).padding(.horizontal, 8).padding(.vertical, 6)
            }
          }
          // A line under each row, across every column.
          Rectangle().fill(palette.slate(200)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
          ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            GridRow {
              ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                Text(inline(cell)).font(.web(12)).padding(.horizontal, 8).padding(.vertical, 6)
              }
            }
            Rectangle().fill(palette.slate(100)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
          }
        }
      }
      .autoDirection(head.first ?? "")
    case .rule:
      Rectangle().fill(palette.slate(200)).frame(height: 1)
    }
  }

  private func inline(_ line: String) -> AttributedString {
    AIAnswerInline.string(AIMarkdown.inline(line), link: palette.primary(700), code: palette.slate(100))
  }
}

/// A list and the lists in its items: bullets, or numbers from where it starts.
private struct AIListView: View {
  let items: [AIMarkdown.ListItem]
  let ordered: Bool
  var start = 1
  /// While its last item is being written: how many of that one's letters are not out yet.
  var hidden: Double?
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(Array(items.enumerated()), id: \.offset) { index, item in
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(verbatim: ordered ? "\(start + index)." : "•")
            .foregroundStyle(palette.slate(500))
            .monospacedDigit()
            .frame(minWidth: 14, alignment: .trailing)
          VStack(alignment: .leading, spacing: 4) {
            Text(AIAnswerInline.string(AIMarkdown.inline(item.text), link: palette.primary(700), code: palette.slate(100)))
              .written(index == items.count - 1 && item.children.isEmpty ? hidden : nil)
            if let first = item.children.first {
              AIListView(
                items: item.children, ordered: first.ordered, hidden: index == items.count - 1 ? hidden : nil)
            }
          }
        }
      }
    }
    .autoDirection(items.first?.text ?? "")
  }
}

/// Inline pieces as one attributed text: bold, italics, code, and links that
/// open (https only; others are their text).
private enum AIAnswerInline {
  static func string(_ pieces: [AIMarkdown.Inline], link: Color, code: Color) -> AttributedString {
    var out = AttributedString()
    for piece in pieces { out += string(piece, link: link, code: code) }
    return out
  }

  private static func string(_ piece: AIMarkdown.Inline, link: Color, code: Color) -> AttributedString {
    switch piece {
    case .text(let text):
      return AttributedString(text)
    case .code(let text):
      var part = AttributedString(text)
      part.inlinePresentationIntent = .code
      part.backgroundColor = code
      return part
    case .link(let href, let children):
      var part = string(children, link: link, code: code)
      if let href, let url = URL(string: href) {
        part.link = url
        part.foregroundColor = link
        part.underlineStyle = Text.LineStyle.single
      }
      return part
    case .strong(let children):
      var part = string(children, link: link, code: code)
      for run in part.runs {
        let intent = run.inlinePresentationIntent ?? []
        part[run.range].inlinePresentationIntent = intent.union(.stronglyEmphasized)
      }
      return part
    case .em(let children):
      var part = string(children, link: link, code: code)
      for run in part.runs {
        let intent = run.inlinePresentationIntent ?? []
        part[run.range].inlinePresentationIntent = intent.union(.emphasized)
      }
      return part
    }
  }
}

extension View {
  /// `dir="auto"`: the first strong letter of the text decides the direction.
  fileprivate func autoDirection(_ text: String) -> some View {
    environment(\.layoutDirection, AIAnswerDirection.arabic(text) ? .rightToLeft : .leftToRight)
  }
}

private enum AIAnswerDirection {
  static func arabic(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
      if (0x0600...0x06FF).contains(scalar.value) || (0x0750...0x077F).contains(scalar.value) { return true }
      if CharacterSet.letters.contains(scalar) { return false }
    }
    return false
  }
}
