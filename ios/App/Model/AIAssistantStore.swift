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
  /// Whose conversation this is ("user:company:role"); another one forgets it.
  private var owner = ""
  private var running: Task<Void, Never>?
  /// Changes with each new chat, so an answer of the old one never lands in it.
  private var epoch = 0
  private let client = AIClient()

  var answering: Bool { AIChat.isAnswering(turns) }

  /// `claimConversation(key)`: another person, company or role forgets it.
  func claim(_ key: String) {
    guard key != owner else { return }
    forget()
    owner = key
  }

  /// `forgetConversation`: the conversation and the panel go.
  func forget() {
    stop()
    epoch += 1
    turns = []
    draft = ""
    isOpen = false
  }

  /// `openAssistant(question)`: a question from elsewhere goes in the box, never sent from here.
  func open(question: String? = nil) {
    draft = AIChat.draft(draft, adding: question)
    isOpen = true
  }

  /// `newChat`.
  func newChat() {
    stop()
    epoch += 1
    turns = []
  }

  /// `stopAnswer`: what was written so far stays, marked stopped.
  func stop() {
    running?.cancel()
    running = nil
  }

  /// `sendQuestion(text, system, known)`.
  func send(_ text: String, system: String, known: [AIKnownValue], language: InterfaceLanguage, auth: AuthService?) {
    guard !answering, let asked = AIChat.question(text, id: UUID().uuidString, known: known, language: language)
    else { return }
    let reply = AIChat.Turn(id: UUID().uuidString, role: .model, text: "", status: .streaming)
    turns += [asked, reply]
    answer(reply.id, system: system, known: known, auth: auth)
  }

  /// `retryAnswer(id, system, known)`: asks again for an answer that failed or was stopped.
  func retry(_ id: String, system: String, known: [AIKnownValue], auth: AuthService?) {
    guard !answering else { return }
    update(id) { turn in
      turn.text = ""
      turn.status = .streaming
      turn.error = nil
    }
    answer(id, system: system, known: known, auth: auth)
  }

  private func answer(_ id: String, system: String, known: [AIKnownValue], auth: AuthService?) {
    let forEpoch = epoch
    let messages = AIChat.historyBefore(turns, id: id)
    let tokens = AITokens(
      current: { [auth] in try await auth?.validSession().accessToken },
      refresh: { [auth] in try await auth?.refresh().accessToken })
    let client = self.client
    running = Task { @MainActor [weak self] in
      do {
        let result = try await client.stream(messages: messages, system: system, known: known, token: tokens) {
          _, text in
          guard let self, self.epoch == forEpoch, !Task.isCancelled else { return }
          self.update(id) { $0.text = text }
        }
        guard let self, self.epoch == forEpoch else { return }
        self.update(id) { turn in
          turn.text = result.text
          turn.status = .done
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

  /// `checkHealth`: the model the AI service answers with, if it says (Test the connection).
  func health() async throws -> String? {
    try await client.health()
  }
}
