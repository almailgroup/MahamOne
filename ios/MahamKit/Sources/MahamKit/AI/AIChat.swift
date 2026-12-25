import Foundation

/// One message of a conversation (`ChatMessage`, src/features/ai/client.ts).
public struct AIMessage: Hashable, Sendable {
  public enum Role: String, Sendable, Codable {
    case user, model
  }

  public var role: Role
  public var text: String

  public init(role: Role, text: String) {
    self.role = role
    self.text = text
  }
}

/// Token counts of an answer (`AiUsage`, the model's usageMetadata).
public struct AIUsage: Equatable, Sendable {
  public var promptTokens: Int?
  public var outputTokens: Int?
  public var thoughtsTokens: Int?
  public var totalTokens: Int?

  public init(promptTokens: Int? = nil, outputTokens: Int? = nil, thoughtsTokens: Int? = nil, totalTokens: Int? = nil) {
    self.promptTokens = promptTokens
    self.outputTokens = outputTokens
    self.thoughtsTokens = thoughtsTokens
    self.totalTokens = totalTokens
  }
}

/// A whole answer (`ChatAnswer`).
public struct AIAnswer: Equatable, Sendable {
  public var text: String
  /// Why the model stopped (STOP, MAX_TOKENS, SAFETY…), when it said.
  public var finishReason: String?
  public var usage: AIUsage?

  public init(text: String, finishReason: String? = nil, usage: AIUsage? = nil) {
    self.text = text
    self.finishReason = finishReason
    self.usage = usage
  }
}

/// The pure parts of the AI assistant's requests and conversation
/// (client.ts and store.ts): the messages sent, the request body, and the
/// conversation before an answer.
public enum AIChat {
  /// `recentTurns(messages, max)`: the latest `max` messages with text,
  /// starting with one of the person's (the model expects the conversation
  /// to open with the user).
  public static func recentTurns(_ messages: [AIMessage], max: Int = AIConfig.maxTurns) -> [AIMessage] {
    let withText = messages.filter { !WebJS.trim($0.text).isEmpty }
    // `slice(-max)`, as JavaScript reads it (0 keeps them all).
    let from = max > 0 ? Swift.max(withText.count - max, 0) : Swift.min(-max, withText.count)
    let kept = Array(withText[from...])
    guard let first = kept.firstIndex(where: { $0.role == .user }) else { return [] }
    return Array(kept[first...])
  }

  /// `requestBody({messages, system, known})`: the body both /v1 routes
  /// take, with a chat answer's length and low thinking every time. The last
  /// check first: a message of the person's that still holds one of
  /// `known`, a Civil ID or an IBAN (`AIPrivacy.holdsPrivate`) is not sent
  /// at all (kept_private); nothing to ask is bad_request.
  public static func requestBody(
    messages: [AIMessage], system: String, known: [AIKnownValue] = [], thinking: String = AIConfig.chatThinkingLevel
  ) throws -> JSONValue {
    let turns = recentTurns(messages)
    if turns.isEmpty { throw AIError(.badRequest, detail: "Nothing to ask.") }
    if turns.contains(where: { $0.role == .user && AIPrivacy.holdsPrivate($0.text, known: known) }) {
      throw AIError(.keptPrivate)
    }
    return .object([
      "contents": .array(
        turns.map { .object(["role": .string($0.role.rawValue), "parts": .array([.object(["text": .string($0.text)])])]) }
      ),
      "systemInstruction": .object(["parts": .array([.object(["text": .string(system)])])]),
      "generationConfig": .object([
        "maxOutputTokens": .number(Double(AIConfig.chatMaxOutputTokens)),
        "thinkingConfig": .object(["thinkingLevel": .string(thinking)]),
      ]),
    ])
  }

  // MARK: The conversation (store.ts)

  /// `TurnStatus`
  public enum TurnStatus: String, Sendable {
    case streaming, done, stopped, error
  }

  /// `ChatTurn`: a question as it was sent (private details replaced) or an answer.
  public struct Turn: Equatable, Sendable, Identifiable {
    public var id: String
    public var role: AIMessage.Role
    /// For the person's questions, as sent: with private details replaced.
    public var text: String
    /// The person's questions only: what was hidden before sending, when anything was.
    public var hidden: [AIHiddenKind: Int]?
    /// The assistant's answers only.
    public var status: TurnStatus?
    public var error: AIError?

    public init(
      id: String, role: AIMessage.Role, text: String, hidden: [AIHiddenKind: Int]? = nil,
      status: TurnStatus? = nil, error: AIError? = nil
    ) {
      self.id = id
      self.role = role
      self.text = text
      self.hidden = hidden
      self.status = status
      self.error = error
    }
  }

  /// `sendQuestion`'s first step: the question trimmed and cleaned
  /// (`AIPrivacy.scrubText`); nil when there is nothing to ask. Only the
  /// cleaned text is kept and sent.
  public static func question(
    _ typed: String, id: String, known: [AIKnownValue] = [], language: InterfaceLanguage = .en
  ) -> Turn? {
    let question = WebJS.trim(typed)
    if question.isEmpty { return nil }
    let sent = AIPrivacy.scrubText(question, known: known, language: language)
    return Turn(id: id, role: .user, text: sent.text, hidden: sent.count > 0 ? sent.hidden : nil)
  }

  /// `historyBefore(turns, id)`: the conversation before an answer, as sent.
  /// An answer that failed is left out with the question it was for, so the
  /// model isn't asked that one again with the next.
  public static func historyBefore(_ turns: [Turn], id: String) -> [AIMessage] {
    let at = turns.firstIndex { $0.id == id } ?? turns.count
    let before = Array(turns[..<at])
    return before.enumerated()
      .filter { i, turn in
        let next = i + 1 < before.count ? before[i + 1] : nil
        return turn.status != .error && !(turn.role == .user && next?.status == .error)
      }
      .map { AIMessage(role: $0.element.role, text: $0.element.text) }
  }

  /// `isAnswering(state)`: whether an answer is being written.
  public static func isAnswering(_ turns: [Turn]) -> Bool {
    turns.contains { $0.status == .streaming }
  }

  /// `openAssistant(question)`'s draft: a question from elsewhere (the
  /// search's "Ask AI…") put in the box under the one already there, never sent from here.
  public static func draft(_ draft: String, adding question: String?) -> String {
    let text = WebJS.trim(question ?? "")
    let kept = trimEnd(draft)
    if text.isEmpty || kept == text { return draft }
    return kept.isEmpty ? text : "\(kept)\n\(text)"
  }

  /// `text.trimEnd()`.
  static func trimEnd(_ text: String) -> String {
    let scalars = text.unicodeScalars
    guard let last = scalars.lastIndex(where: { !WebJS.isSpace($0) }) else { return "" }
    return String(scalars[...last])
  }
}

/// Collects an answer from the model's responses, one or one per SSE event
/// (`AnswerReader`, client.ts).
public struct AIAnswerReader: Sendable {
  public private(set) var text = ""
  public private(set) var finishReason: String?
  public private(set) var blockReason: String?
  public private(set) var usage: AIUsage?

  public init() {}

  /// `WITHHELD`: the answer was withheld (the model's finish and block reasons).
  static let withheld: Set<String> = [
    "SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII", "IMAGE_SAFETY", "OTHER",
  ]

  /// `read(response)`: reads one response; returns the new text in it.
  /// Throws the error a response with `error` in it stands for.
  public mutating func read(_ response: JSONValue) throws -> String {
    guard case .object(let r) = response else { return "" }
    if let error = r["error"], WebJS.truthy(error) {
      throw AIError.from(body: response, status: AIClient.statusOf(error))
    }
    if case .string(let reason)? = r["promptFeedback"]?["blockReason"] { blockReason = reason }
    if let usage = r["usageMetadata"], usage.object != nil || usage.array != nil {
      func count(_ key: String) -> Int? {
        guard let value = usage[key]?.double, value.isFinite else { return nil }
        return Int(exactly: value)
      }
      self.usage = AIUsage(
        promptTokens: count("promptTokenCount"), outputTokens: count("candidatesTokenCount"),
        thoughtsTokens: count("thoughtsTokenCount"), totalTokens: count("totalTokenCount"))
    }
    guard case .object(let candidate)? = r["candidates"]?.array?.first else { return "" }
    if case .string(let reason)? = candidate["finishReason"] { finishReason = reason }
    var delta = ""
    for part in candidate["content"]?["parts"]?.array ?? [] {
      guard case .object(let p) = part else { continue }
      // A model that thinks first may send its thoughts as parts: never shown.
      if p["thought"] == .bool(true) { continue }
      guard case .string(let piece)? = p["text"] else { continue }
      delta += piece
    }
    text += delta
    return delta
  }

  /// `finish()`: the whole answer, or why there is none (blocked when the
  /// model withheld it, else empty).
  public func finish() throws -> AIAnswer {
    if WebJS.trim(text).isEmpty {
      let withheld = blockReason != nil || finishReason.map(Self.withheld.contains) == true
      throw AIError(withheld ? .blocked : .empty, detail: blockReason ?? finishReason)
    }
    return AIAnswer(text: text, finishReason: finishReason, usage: usage)
  }
}
