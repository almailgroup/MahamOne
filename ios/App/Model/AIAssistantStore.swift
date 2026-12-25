import Foundation
import MahamKit
import Observation

/// The AI assistant's conversation (src/features/ai/store.ts): one person's
/// in one company under one role, kept on this iPhone only while the app
/// runs, never synced. Questions are cleaned of ID numbers, IBANs and the
/// like before they are sent (`AIChat.question`), with this company's own.
@MainActor
@Observable
final class AIAssistantStore {
  var isOpen = false
  var draft = ""
  private(set) var turns: [AIChat.Turn] = []
  /// Whose conversation this is ("user:company"); nil before the first.
  private var owner: String?
  /// The role and the owner's limits it was had under; nil while not known.
  private var granted: String?
  private var running: Task<Void, Never>?
  /// Changes with each new chat, so an answer of the old one never lands in it.
  private var epoch = 0
  /// Counts the times the panel was closed.
  @ObservationIgnored private var closings = 0
  private let client = AIClient()

  /// Answers worked out on the phone, by their turn; neither they nor what was asked for them
  /// ever goes to the AI service with a later question.
  private(set) var replies: [String: AssistantReply] = [:]
  private var local: Set<String> = []
  /// Answers that have not been on screen yet: those are written out as they come up.
  @ObservationIgnored private(set) var unwritten: Set<String> = []
  /// When the way to the AI service was last opened.
  @ObservationIgnored private var connected = Date.distantPast
  let voice = AssistantVoice()
  let speaker = AssistantSpeaker()
  /// The panel opens listening.
  var startsListening = false
  /// When that was asked: a panel that could only open later (a sheet was in front) opens without the microphone.
  @ObservationIgnored private(set) var listenAsked = Date.distantPast
  /// One step at a time, in the bar over the tabs.
  var guiding = false
  /// The last question was spoken.
  private var spoken = false
  /// The panel closes because the assistant is opening something.
  @ObservationIgnored private var acting = false
  @ObservationIgnored private var afterClosing: (@MainActor () -> Void)?
  /// The chat in which the phone is working out an answer of its own: finding a record, adding
  /// up the ledger. Nil when it isn't.
  private var workingIn: Int?

  var working: Bool { workingIn == epoch }

  /// Nothing else is asked while an answer is on its way, the phone's own or the AI service's.
  var answering: Bool { working || AIChat.isAnswering(turns) }

  /// Where something was asked: an answer that comes once the conversation is another one, or the
  /// panel was closed, does nothing any more.
  struct Place: Equatable {
    let epoch: Int
    let closings: Int
  }

  var place: Place { Place(epoch: epoch, closings: closings) }

  /// `claimConversation(key, access)`: another person or company forgets
  /// it and closes the panel; another role or other limits (`access`, nil
  /// while not known yet) forget it with the panel left open. The first
  /// person, and the access first known, forget nothing.
  func claim(_ key: String, access: String?) {
    if owner == key {
      guard let access, access != granted else { return }
      let before = granted
      granted = access
      if before != nil { forget(close: false) }
      return
    }
    let first = owner == nil
    owner = key
    granted = access
    if first && turns.isEmpty && running == nil { return }
    forget()
  }

  /// `forgetConversation`: the conversation goes, with the answer being
  /// written, and the panel unless `close` is false.
  func forget(close: Bool = true) {
    stop()
    epoch += 1
    empty()
    if close {
      isOpen = false
      // A panel that never came up (a sheet was in front) isn't closed by anything else.
      startsListening = false
      guiding = false
      afterClosing = nil
    }
  }

  private func empty() {
    turns = []
    replies = [:]
    local = []
    unwritten = []
    draft = ""
    spoken = false
    voice.stop()
    speaker.stop()
  }

  /// Signed out: nobody's conversation is kept.
  func signedOut() {
    forget()
    owner = nil
    granted = nil
    AssistantLater.shared.clear()
  }

  /// `openAssistant(question)`: a question from elsewhere goes in the box, never sent from here.
  func open(question: String? = nil) {
    draft = AIChat.draft(draft, adding: question)
    isOpen = true
  }

  /// The day's report, in a new conversation.
  func openReport() {
    if !turns.isEmpty { newChat() }
    isOpen = true
  }

  /// The panel, listening at once.
  func listen() {
    listenAsked = Date()
    startsListening = true
    isOpen = true
  }

  /// Closes the panel and does `action`: at once, so the page is there as the panel goes, or, when
  /// a form with changes will ask first, once it has gone (a question can't show under it).
  func close(then action: @escaping @MainActor () -> Void) {
    voice.stop()
    // A report being read stops here: its Stop button goes with the panel. What is said about
    // the page that opens starts after this.
    speaker.stop()
    acting = isOpen
    if isOpen, UnsavedChanges.shared.any {
      afterClosing = action
      isOpen = false
    } else {
      isOpen = false
      action()
    }
  }

  /// The panel has gone.
  func closed() {
    closings += 1
    // What was being written is all there when the panel comes back.
    unwritten = []
    voice.stop()
    // What it is doing is still read to the end.
    if !acting { speaker.stop() }
    acting = false
    startsListening = false
    let action = afterClosing
    afterClosing = nil
    action?()
  }

  // MARK: Answered on the phone

  /// The phone starts working out an answer of its own: nothing else is asked until it `end`s.
  func begin() { workingIn = epoch }

  /// It has its answer, or the question is the AI service's. Nothing in a chat begun since `asked`.
  func end(_ asked: Place) {
    if workingIn == asked.epoch { workingIn = nil }
  }

  /// A question the phone answers itself: it shows at once, stays in the conversation, and
  /// never goes anywhere.
  func asked(_ text: String) {
    let question = AIChat.Turn(id: UUID().uuidString, role: .user, text: text)
    local.insert(question.id)
    turns.append(question)
  }

  /// The answer worked out here: it stays in the conversation too, and never goes anywhere.
  func answered(with reply: AssistantReply) {
    let answer = AIChat.Turn(id: UUID().uuidString, role: .model, text: reply.text, status: .done)
    local.insert(answer.id)
    unwritten.insert(answer.id)
    replies[answer.id] = reply
    turns.append(answer)
  }

  /// A question answered here at once.
  func answered(_ text: String, with reply: AssistantReply) {
    asked(text)
    answered(with: reply)
  }

  /// Something is asked, by voice or not: why it couldn't listen before no longer matters.
  func said(byVoice: Bool) {
    spoken = byVoice
    voice.clearProblem()
  }

  static let speaksKey = "almail-assistant-speaks"
  static let morningKey = "almail-assistant-morning"

  /// Reads the answer to a spoken question aloud, when the person turned that on; never over an
  /// open microphone.
  func speakIfAsked(_ text: String, arabic: Bool = LanguageStore.shared.isArabic) {
    guard spoken, !voice.listening, UserDefaults.standard.bool(forKey: Self.speaksKey) else { return }
    speaker.speak(text, arabic: arabic)
  }

  /// Reads aloud what the person asked to hear again, whether answers are read or not; never over
  /// an open microphone. In the language most of it is written in: the AI service may answer in another.
  func speakAgain(_ text: String) {
    guard !voice.listening else { return }
    speaker.speak(text, arabic: AssistantSpeaker.mostlyArabic(text))
  }

  /// The panel something was asked in is still open: its answer may be read aloud.
  private func stillOpen(since asked: Place) -> Bool { isOpen && place == asked }

  /// `newChat`: the typed question goes too.
  func newChat() {
    stop()
    epoch += 1
    empty()
  }

  /// `stopAnswer`: what was written so far stays, marked stopped.
  func stop() {
    running?.cancel()
    running = nil
  }

  /// `sendQuestion(text, system, known)`.
  /// `act`: what the app does when the answer names something to do (`AssistantReplyBlock`).
  func send(
    _ text: String, system: String, known: [AIKnownValue], language: InterfaceLanguage, auth: AuthService?,
    act: (@MainActor (AssistantCommand) async -> AssistantReply)? = nil
  ) {
    guard !answering, let asked = AIChat.question(text, id: UUID().uuidString, known: known, language: language)
    else { return }
    let reply = AIChat.Turn(id: UUID().uuidString, role: .model, text: "", status: .streaming)
    unwritten.insert(reply.id)
    turns += [asked, reply]
    answer(reply.id, system: system, known: known, auth: auth, act: act)
  }

  /// `retryAnswer(id, system, known)`: asks again for an answer that failed or was stopped.
  func retry(
    _ id: String, system: String, known: [AIKnownValue], auth: AuthService?,
    act: (@MainActor (AssistantCommand) async -> AssistantReply)? = nil
  ) {
    guard !answering else { return }
    unwritten.insert(id)
    update(id) { turn in
      turn.text = ""
      turn.status = .streaming
      turn.error = nil
    }
    answer(id, system: system, known: known, auth: auth, act: act)
  }

  /// The question an answer is for.
  func question(before id: String) -> String {
    guard let index = turns.firstIndex(where: { $0.id == id }), index > 0 else { return "" }
    return turns[index - 1].text
  }

  private func answer(
    _ id: String, system: String, known: [AIKnownValue], auth: AuthService?,
    act: (@MainActor (AssistantCommand) async -> AssistantReply)?
  ) {
    let forEpoch = epoch
    let asked = place
    // Never what was answered here: it holds the company's names and figures.
    let messages = AIChat.historyBefore(turns.filter { !local.contains($0.id) }, id: id)
    let tokens = AITokens(
      current: { [auth] in try await auth?.validSession().accessToken },
      refresh: { [auth] in try await auth?.refresh().accessToken })
    let client = self.client
    running = Task { @MainActor [weak self] in
      do {
        let result = try await client.stream(
          messages: messages, system: system, known: known, token: tokens, quick: true
        ) { _, text in
          guard let self, self.epoch == forEpoch, !Task.isCancelled else { return }
          self.update(id) { $0.text = AssistantReplyBlock.visible(text, written: true) }
        }
        guard let self, self.epoch == forEpoch else { return }
        if let act, let command = AssistantReplyBlock.command(result.text) {
          let reply = await act(command)
          guard self.epoch == forEpoch else { return }
          // From here on it is an answer of the phone's: it and its question stay here.
          if let index = self.turns.firstIndex(where: { $0.id == id }), index > 0 {
            self.local.insert(self.turns[index - 1].id)
          }
          self.local.insert(id)
          if self.isOpen { self.unwritten.insert(id) }
          self.replies[id] = reply
          self.update(id) { turn in
            turn.text = reply.text
            turn.status = .done
          }
          if reply.act == nil, self.stillOpen(since: asked) { self.speakIfAsked(reply.text) }
        } else {
          let text = AssistantReplyBlock.visible(result.text)
          self.update(id) { turn in
            turn.text = text.isEmpty ? t("I couldn’t do that. Say it another way?") : text
            turn.status = .done
          }
          if self.stillOpen(since: asked) {
            let words = AIMarkdown.spoken(text)
            self.speakIfAsked(words, arabic: AssistantSpeaker.mostlyArabic(words))
          }
        }
      } catch {
        guard let self, self.epoch == forEpoch else { return }
        let failure = (error as? AIError) ?? (error is CancellationError ? AIError(.aborted) : AIError(.internal))
        self.update(id) { turn in
          if failure.code == .aborted {
            turn.status = .stopped
          } else {
            turn.status = .error
            turn.error = failure
          }
        }
      }
      if let self, self.epoch == forEpoch { self.running = nil }
    }
  }

  private func update(_ id: String, _ change: (inout AIChat.Turn) -> Void) {
    guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
    change(&turns[index])
  }

  #if DEBUG
    /// Preview mode: a question and an answer of the AI service, made up.
    func showPreview(_ question: String, _ answer: String) {
      let reply = AIChat.Turn(id: UUID().uuidString, role: .model, text: answer, status: .done)
      unwritten.insert(reply.id)
      turns += [AIChat.Turn(id: UUID().uuidString, role: .user, text: question), reply]
    }
  #endif

  /// An answer is on screen: it is written out this once.
  func written(_ id: String) { unwritten.remove(id) }

  /// Opens the way to the AI service before anything is asked, so the first question doesn't wait
  /// for it: a session that is still good, and a connection. Nothing of the person's or the
  /// company's is sent.
  func connect(_ auth: AuthService?) {
    guard Date().timeIntervalSince(connected) > 45 else { return }
    connected = Date()
    Task { [client] in
      async let session = try? auth?.validSession()
      async let service = try? client.health()
      _ = await (session, service)
    }
  }

  /// `checkHealth`: the model the AI service answers with, if it says (Test the connection).
  func health() async throws -> String? {
    try await client.health()
  }
}
