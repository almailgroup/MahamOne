import Foundation
import Testing

@testable import MahamKit

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// src/features/ai/client.test.ts: the AI client over a fake Worker: the
/// request it sends, the answer read from the model's SSE events however
/// they are split, Stop, and what each failure becomes. No real service,
/// token or person.
@Suite("AI client")
struct AIClientTests {
  static let base = "https://ai.example.test"
  static let bearer = "header.payload.signature"
  static let question = [AIMessage(role: .user, text: "How do I record annual leave?")]
  static let system = "You are the Maham One assistant."

  /// A client over `network`, online unless told.
  func client(_ network: AIFakeNetwork, online: @escaping @Sendable () -> Bool = { true }) -> AIClient {
    AIClient(baseURL: Self.base + "/", network: network, online: online)
  }

  func ask(_ network: AIFakeNetwork, tokens: AITokens = .fake(), online: @escaping @Sendable () -> Bool = { true })
    async -> Result<AIAnswer, AIError>
  {
    await AIFake.result {
      try await client(network, online: online).stream(
        messages: Self.question, system: Self.system, token: tokens
      ) { _, _ in }
    }
  }

  // MARK: The app's first question, with the least thinking

  /// The thinking each request asked for.
  func levels(_ network: AIFakeNetwork) throws -> [String?] {
    try network.seen.map { seen in
      let body = try JSONValue.parse(seen.httpBody ?? Data())
      return body["generationConfig"]?["thinkingConfig"]?["thinkingLevel"]?.string
    }
  }

  @Test("a first question is asked with the least thinking, a later one as on the website")
  func quick() async throws {
    let first = AIFakeNetwork(.sse([AIFake.chunk("Open Leave.")]))
    _ = try await client(first).stream(messages: Self.question, system: Self.system, token: .fake(), quick: true) {
      _, _ in
    }
    #expect(try levels(first) == ["minimal"])
    let later = AIFakeNetwork(.sse([AIFake.chunk("Open Leave.")]))
    _ = try await client(later).stream(
      messages: Self.question + [AIMessage(role: .model, text: "Yes?"), AIMessage(role: .user, text: "And sick leave?")],
      system: Self.system, token: .fake(), quick: true
    ) { _, _ in }
    #expect(try levels(later) == ["low"])
  }

  @Test("a model that refuses the least thinking is asked again as usual, once; other failures are not")
  func quickRefused() async throws {
    let network = AIFakeNetwork(
      .text(status: 400, #"{"error":{"code":"bad_request","message":"no such level"}}"#),
      .sse([AIFake.chunk("Open Leave.")]))
    let answer = try await client(network).stream(
      messages: Self.question, system: Self.system, token: .fake(), quick: true
    ) { _, _ in }
    #expect(answer.text == "Open Leave.")
    #expect(try levels(network) == ["minimal", "low"])
    let busy = AIFakeNetwork(.text(status: 429, #"{"error":{"code":"rate_limited","message":"wait"}}"#))
    let result = await AIFake.result {
      try await client(busy).stream(messages: Self.question, system: Self.system, token: .fake(), quick: true) { _, _ in }
    }
    #expect(throws: AIError.self) { try result.get() }
    #expect(busy.seen.count == 1)
  }

  // MARK: Asking with the answer streamed

  @Test("posts the conversation and the system instruction with the token, and reads the answer")
  func posts() async throws {
    let network = AIFakeNetwork(
      .sse([
        AIFake.chunk("Open "),
        AIFake.chunk("Payroll → Leave."),
        AIFake.event([
          "candidates": [["content": ["parts": [["text": ""]]], "finishReason": "STOP"]],
          "usageMetadata": ["promptTokenCount": 120, "candidatesTokenCount": 8, "totalTokenCount": 128],
        ]),
      ]))
    let pieces = AIBox<[String]>([])
    let answer = try await client(network).stream(messages: Self.question, system: Self.system, token: .fake()) {
      delta, _ in pieces.update { $0.append(delta) }
    }
    #expect(
      answer
        == AIAnswer(
          text: "Open Payroll → Leave.", finishReason: "STOP",
          usage: AIUsage(promptTokens: 120, outputTokens: 8, thoughtsTokens: nil, totalTokens: 128)))
    #expect(pieces.value == ["Open ", "Payroll → Leave."])
    let seen = network.seen
    #expect(seen.count == 1)
    #expect(seen[0].url?.absoluteString == "\(Self.base)/v1/stream")
    #expect(seen[0].httpMethod == "POST")
    #expect(seen[0].value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.bearer)")
    #expect(!seen[0].httpShouldHandleCookies)
    let body = try JSONValue.parse(seen[0].httpBody ?? Data())
    #expect(
      body
        == [
          "contents": [["role": "user", "parts": [["text": "How do I record annual leave?"]]]],
          "systemInstruction": ["parts": [["text": .string(Self.system)]]],
          // A chat answer's length and low thinking, every time.
          "generationConfig": ["maxOutputTokens": 2048, "thinkingConfig": ["thinkingLevel": "low"]],
        ])
  }

  @Test("sends only the headers the Worker allows, and no Origin")
  func headers() async throws {
    let network = AIFakeNetwork(.sse([AIFake.chunk("Yes.")]))
    _ = try await client(network).stream(messages: Self.question, system: Self.system, token: .fake()) { _, _ in }
    let sent = (network.seen[0].allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() }.sorted()
    // workers/ai-proxy/src/worker.js, ALLOWED_REQUEST_HEADERS: Authorization, Content-Type, X-Maham-*.
    #expect(sent == ["authorization", "content-type"])
    #expect(network.seen[0].value(forHTTPHeaderField: "Origin") == nil)
    #expect(network.seen[0].value(forHTTPHeaderField: "Content-Type") == "application/json")
  }

  @Test("reads the same answer however the stream is split, in Arabic too")
  func split() async throws {
    let whole = Data([AIFake.chunk("سجّل "), AIFake.chunk("الإجازة من الرواتب."), AIFake.chunk(" Done.")].joined().utf8)
    for size in [1, 3, 17] {
      let pieces = stride(from: 0, to: whole.count, by: size).map { whole[$0..<min($0 + size, whole.count)] }
      let network = AIFakeNetwork(.bytes(status: 200, pieces: pieces.map { Data($0) }))
      let answer = try await client(network).stream(messages: Self.question, system: Self.system, token: .fake()) {
        _, _ in
      }
      #expect(answer.text == "سجّل الإجازة من الرواتب. Done.", "pieces of \(size)")
    }
  }

  @Test("leaves out thought parts and reads several parts and data lines")
  func thoughts() async throws {
    let network = AIFakeNetwork(
      .sse([
        AIFake.event([
          "candidates": [
            ["content": ["parts": [["text": "Thinking about payroll…", "thought": true], ["text": "Use "]]]]
          ]
        ]),
        // One event over two data lines (JSON allows the line break).
        "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"Payroll\"},\ndata: {\"text\":\".\"}]}}]}\n\n",
      ]))
    let answer = try await client(network).stream(messages: Self.question, system: Self.system, token: .fake()) {
      _, _ in
    }
    #expect(answer.text == "Use Payroll.")
  }

  @Test("turns an error event in the middle of the answer into an error, after the text so far")
  func errorEvent() async {
    let network = AIFakeNetwork(
      .sse([
        AIFake.chunk("Open Payroll"),
        "\n\nevent: error\ndata: {\"error\":{\"code\":\"upstream_error\",\"message\":\"The AI service stopped in the middle of the answer.\",\"status\":502}}\n\n",
      ]))
    let texts = AIBox<[String]>([])
    let result = await AIFake.result {
      try await client(network).stream(messages: Self.question, system: Self.system, token: .fake()) { _, text in
        texts.update { $0.append(text) }
      }
    }
    #expect(result.failure?.code == .upstreamError)
    #expect(result.failure?.status == 502)
    #expect(texts.value == ["Open Payroll"])
  }

  @Test("says when the answer was empty or withheld")
  func emptyOrWithheld() async {
    let empty = AIFakeNetwork(.sse([AIFake.event(["candidates": [["finishReason": "STOP"]]])]))
    #expect(await ask(empty).failure?.code == .empty)
    let blocked = AIFakeNetwork(.sse([AIFake.event(["promptFeedback": ["blockReason": "SAFETY"]])]))
    #expect(await ask(blocked).failure == AIError(.blocked, detail: "SAFETY"))
    let safety = AIFakeNetwork(.sse([AIFake.event(["candidates": [["finishReason": "SAFETY"]]])]))
    #expect(await ask(safety).failure == AIError(.blocked, detail: "SAFETY"))
    let long = AIFakeNetwork(.sse([AIFake.event(["candidates": [["finishReason": "MAX_TOKENS"]]])]))
    #expect(await ask(long).failure == AIError(.empty, detail: "MAX_TOKENS"))
  }

  @Test("stops when the task is cancelled (the person pressed Stop), keeping what was written")
  func stop() async throws {
    let (body, continuation) = AIBody.makeStream()
    let network = AIFakeNetwork(.stream(status: 200, body))
    let texts = AIBox<[String]>([])
    let api = client(network)
    let asked = Task {
      try await api.stream(messages: Self.question, system: Self.system, token: .fake()) { _, text in
        texts.update { $0.append(text) }
      }
    }
    continuation.yield(Data(AIFake.chunk("Open Payroll").utf8))
    #expect(await AIFake.eventually { texts.value == ["Open Payroll"] })
    asked.cancel()
    let result = await asked.result
    #expect((result.failure as? AIError)?.code == .aborted)
    #expect(texts.value == ["Open Payroll"])
  }

  @Test("refreshes a refused token once and asks again")
  func refresh() async throws {
    let network = AIFakeNetwork(AIFake.workerError("unauthorized", 401), .sse([AIFake.chunk("Hello")]))
    let refreshed = AIBox(0)
    let tokens = AITokens(
      current: { Self.bearer },
      refresh: {
        refreshed.update { $0 += 1 }
        return "new.token.here"
      })
    let answer = try await client(network).stream(messages: Self.question, system: Self.system, token: tokens) {
      _, _ in
    }
    #expect(answer.text == "Hello")
    #expect(refreshed.value == 1)
    #expect(network.seen.count == 2)
    #expect(network.seen[1].value(forHTTPHeaderField: "Authorization") == "Bearer new.token.here")
    #expect(network.seen[0].httpBody == network.seen[1].httpBody)
  }

  @Test("asks to sign in again when the new token is refused too, or can’t be had")
  func refusedTwice() async {
    let twice = AIFakeNetwork(AIFake.workerError("unauthorized", 401), AIFake.workerError("unauthorized", 401))
    #expect(await ask(twice).failure?.code == .unauthorized)
    #expect(twice.seen.count == 2)
    let none = AIFakeNetwork(AIFake.workerError("unauthorized", 401))
    #expect(await ask(none, tokens: .fake(refreshed: nil)).failure == AIError(.unauthorized, status: 401))
    let throwing = AIFakeNetwork(AIFake.workerError("unauthorized", 401))
    let failing = AITokens(current: { Self.bearer }, refresh: { throw URLError(.userAuthenticationRequired) })
    #expect(await ask(throwing, tokens: failing).failure?.code == .unauthorized)
  }

  @Test("asks to sign in without sending anything when nobody is signed in")
  func signedOut() async {
    let network = AIFakeNetwork()
    #expect(await ask(network, tokens: .fake(current: nil)).failure?.code == .signedOut)
    #expect(await ask(network, tokens: AITokens(current: { "" }, refresh: { nil })).failure?.code == .signedOut)
    #expect(
      await ask(network, tokens: AITokens(current: { throw URLError(.userAuthenticationRequired) }, refresh: { nil }))
        .failure?.code == .signedOut)
    #expect(network.seen.isEmpty)
  }

  // MARK: What each failure becomes

  @Test(
    "the Worker’s own codes",
    arguments: [
      ("forbidden", 403), ("forbidden_origin", 403), ("bad_request", 400), ("payload_too_large", 413),
      ("model_not_allowed", 400), ("upstream_error", 502), ("upstream_timeout", 504), ("not_found", 404),
      ("internal", 500), ("not_enabled", 403), ("budget_exceeded", 429), ("update_required", 426),
    ])
  func workerCodes(code: String, status: Int) async {
    let error = await ask(AIFakeNetwork(AIFake.workerError(code, status))).failure
    #expect(error == AIError(AIError.Code(rawValue: code)!, status: status, detail: "Worker says \(code)"))
    #expect(error.map { !$0.messageKey.key.contains("Worker says") } == true)
  }

  @Test("says what each refusal means")
  func refusals() async {
    func said(_ reply: AIFakeNetwork.Reply) async -> String? {
      await ask(AIFakeNetwork(reply)).failure?.messageKey.key
    }
    let notMember = "Your account is not a member of the company the AI assistant is set up for. Ask the owner."
    let notAvailable = "The AI assistant is not available for this account."
    let origin = "The AI assistant isn’t available in this app right now. Try again later."
    #expect(await said(AIFake.workerError("forbidden", 403)) == notMember)
    #expect(await said(AIFake.workerError("forbidden_origin", 403)) == origin)
    // Any other 403: in general words, never the web address's.
    for reply in [
      AIFake.workerError("not_known_to_this_version", 403), AIFake.workerError("some_later_code", 403),
      AIFakeNetwork.Reply.text(status: 403, "<html>Forbidden</html>"), .text(status: 403, ""),
    ] {
      #expect(await said(reply) == notAvailable)
    }
    func internalError(_ message: String) -> AIFakeNetwork.Reply {
      .text(status: 500, #"{"error":{"code":"internal","message":"\#(message)","status":500}}"#)
    }
    #expect(await said(internalError("The AI service is not set up yet.")) == "The AI assistant is not set up yet. Ask the owner.")
    #expect(await said(internalError("Something broke.")) == "Something went wrong with the AI assistant. Try again.")
    #expect(
      await said(AIFake.workerError("not_enabled", 403))
        == "The AI assistant is not switched on for this company. Ask the owner.")
    #expect(
      await said(AIFake.workerError("budget_exceeded", 429))
        == "The AI assistant has reached today’s limit for this company. Try again tomorrow.")
    #expect(
      await said(AIFake.workerError("update_required", 426))
        == "The AI assistant needs the latest version of the app. Update the app from the App Store and try again.")
  }

  @Test("a limit, with the wait in seconds from Retry-After, translated by the app")
  func rateLimited() async {
    let error = await ask(AIFakeNetwork(AIFake.workerError("rate_limited", 429, headers: ["Retry-After": "42"]))).failure
    #expect(error?.code == .rateLimited)
    #expect(error?.retryAfter == 42)
    let (key, vars) = error?.messageKey ?? ("", [:])
    #expect(key == "Too many questions in a short time. Try again in {seconds} seconds.")
    #expect(vars == ["seconds": "42"])
    #expect(I18n.interpolate(key, vars) == "Too many questions in a short time. Try again in 42 seconds.")
    let arabic = "أسئلة كثيرة في وقت قصير. حاول مرة أخرى بعد {seconds} ثانية."
    #expect(I18n.interpolate(arabic, vars) == "أسئلة كثيرة في وقت قصير. حاول مرة أخرى بعد 42 ثانية.")
  }

  @Test("an answer that is not the Worker’s, by its status")
  func byStatus() async {
    #expect(
      await ask(AIFakeNetwork(.text(status: 502, "<html>Bad gateway</html>"))).failure
        == AIError(.upstreamError, status: 502))
    // A 403 without a code the app knows: not said to be about the company, nor the address.
    #expect(await ask(AIFakeNetwork(.text(status: 403, "Forbidden"))).failure == AIError(.notAvailable, status: 403))
    #expect(
      await ask(AIFakeNetwork(.text(status: 429, ""))).failure == AIError(.rateLimited, status: 429, retryAfter: 60))
    #expect(AIError.code(forStatus: 418) == .badRequest)
    #expect(AIError.code(forStatus: 500, body: ["error": ["code": "forbidden"]]) == .forbidden)
    #expect(AIError.code(forStatus: nil) == .upstreamError)
  }

  @Test("no internet, before anything is sent")
  func offline() async {
    let network = AIFakeNetwork()
    let error = await ask(network, online: { false }).failure
    #expect(error?.code == .offline)
    #expect(error?.messageKey.key == "The AI assistant needs an internet connection.")
    #expect(network.seen.isEmpty)
  }

  @Test("the service out of reach, or the connection lost")
  func network() async {
    #expect(await ask(AIFakeNetwork(.failure(URLError(.cannotConnectToHost)))).failure?.code == .network)
    #expect(await ask(AIFakeNetwork(.failure(URLError(.notConnectedToInternet)))).failure?.code == .offline)
    let online = AIBox(true)
    let lost = AIFakeNetwork(.failure(URLError(.networkConnectionLost)), before: { online.set(false) })
    #expect(await ask(lost, online: { online.value }).failure?.code == .offline)
  }

  @Test("a stream cut off by the network")
  func cutOff() async {
    let network = AIFakeNetwork(
      .bytes(status: 200, pieces: [Data(AIFake.chunk("Open").utf8)], then: URLError(.networkConnectionLost)))
    #expect(await ask(network).failure?.code == .network)
  }

  @Test("every code has a message of its own")
  func messages() {
    let keys = AIError.Code.allCases.map { AIError($0).messageKey.key }
    #expect(Set(keys).count == AIError.Code.allCases.count)
    #expect(AIError.messageKey(for: URLError(.badURL)).key == AIError(.internal).messageKey.key)
    #expect(AIError(.rateLimited).messageKey.vars == ["seconds": "60"])
    #expect(AIError(.rateLimited, retryAfter: 0).messageKey.vars == ["seconds": "60"])
  }

  @Test("reads waits from a header, a date or the message")
  func waits() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(AIError.retryAfterSeconds("30") == 30)
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "GMT")
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
    let later = formatter.string(from: now.addingTimeInterval(90))
    #expect(AIError.retryAfterSeconds(later, now: now) == 90)
    #expect(AIError.retryAfterSeconds("2027-01-15T08:00:30Z", now: now) == 30)
    #expect(AIError.retryAfterSeconds("Fri, 15 Jan 2027 07:00:00 GMT", now: now) == 1)
    #expect(AIError.retryAfterSeconds(nil, message: "Try again in 37 seconds.") == 37)
    #expect(AIError.retryAfterSeconds(nil) == 60)
    #expect(AIError.retryAfterSeconds("0") == 1)
  }

  // MARK: The whole answer at once, and the connection

  @Test("posts to /v1/generate and reads the answer")
  func generate() async throws {
    let network = AIFakeNetwork(
      .text(status: 200, #"{"candidates":[{"content":{"parts":[{"text":"Payroll → Leave."}]},"finishReason":"STOP"}]}"#))
    let answer = try await client(network).generate(messages: Self.question, system: Self.system, token: .fake())
    #expect(answer.text == "Payroll → Leave.")
    #expect(network.seen[0].url?.absoluteString == "\(Self.base)/v1/generate")
    let broken = AIFakeNetwork(.text(status: 200, "not json"))
    let error = await AIFake.result {
      try await client(broken).generate(messages: Self.question, system: Self.system, token: .fake())
    }
    #expect(error.failure == AIError(.upstreamError, status: 200))
  }

  @Test("reads the health answer without a token")
  func health() async throws {
    let network = AIFakeNetwork(.text(status: 200, #"{"ok":true,"model":"test-model"}"#))
    #expect(try await client(network).health() == "test-model")
    #expect(network.seen[0].url?.absoluteString == "\(Self.base)/health")
    #expect(network.seen[0].httpMethod == "GET")
    #expect(network.seen[0].value(forHTTPHeaderField: "Authorization") == nil)
    let noModel = AIFakeNetwork(.text(status: 200, #"{"ok":true}"#))
    #expect(try await client(noModel).health() == nil)
    let notOk = AIFakeNetwork(.text(status: 200, #"{"ok":"yes"}"#))
    #expect(await AIFake.result { try await client(notOk).health() }.failure == AIError(.upstreamError, status: 200))
  }

  @Test("gives the error when the service refuses the health check")
  func healthRefused() async {
    let network = AIFakeNetwork(AIFake.workerError("forbidden_origin", 403))
    #expect(await AIFake.result { try await client(network).health() }.failure?.code == .forbiddenOrigin)
    #expect(await AIFake.result { try await client(network, online: { false }).health() }.failure?.code == .offline)
  }

  @Test("the default address is the web's")
  func address() {
    #expect(AIConfig.proxyURL() == "https://maham-ai-proxy.steep-band-c624.workers.dev")
    #expect(AIConfig.proxyURL("  https://other.example.test// ") == "https://other.example.test")
    #expect(AIConfig.proxyURL("   ") == AIConfig.defaultProxyURL)
    #expect(AIClient().baseURL == AIConfig.defaultProxyURL)
  }

  // MARK: The messages sent

  @Test("are the latest 20, starting with one of the person’s, without empty ones")
  func recent() {
    let many = (0..<30).map { AIMessage(role: $0 % 2 == 0 ? .user : .model, text: "message \($0)") }
    let sent = AIChat.recentTurns(many)
    #expect(sent.count == 20)
    #expect(sent.first == AIMessage(role: .user, text: "message 10"))
    #expect(sent.last == AIMessage(role: .model, text: "message 29"))
    // The window starting on an answer drops it.
    #expect(AIChat.recentTurns(Array(many.prefix(21))).first == AIMessage(role: .user, text: "message 2"))
    #expect(
      AIChat.recentTurns([
        AIMessage(role: .user, text: "Hello"), AIMessage(role: .model, text: ""), AIMessage(role: .user, text: "Again"),
      ]) == [AIMessage(role: .user, text: "Hello"), AIMessage(role: .user, text: "Again")])
    #expect(throws: AIError(.badRequest, detail: "Nothing to ask.")) {
      try AIChat.requestBody(messages: [], system: Self.system)
    }
    #expect(AIChat.recentTurns(many, max: 0).count == 30)
  }

  // MARK: The last check before sending

  static let civilId = "287041512345"
  static let iban = "KW81CBKU0000000000001234560101"
  static let known = [AIKnownValue(value: "X98765", kind: .id)]

  @Test("sends nothing when a message of the person’s still holds a Civil ID, an IBAN or a known value")
  func keptPrivate() async {
    let grouped = Self.iban.enumerated().map { $0.offset % 4 == 3 ? "\($0.element) " : "\($0.element)" }.joined()
    let arabic = String(Self.civilId.unicodeScalars.map { Character(Unicode.Scalar(0x0660 + $0.value - 0x30)!) })
    for text in ["My Civil ID is \(Self.civilId)", "Pay to \(grouped)", "Renew X98765", "رقمي \(arabic)"] {
      let network = AIFakeNetwork(.sse([AIFake.chunk("Should not be asked")]))
      let result = await AIFake.result {
        try await client(network).stream(
          messages: [
            AIMessage(role: .user, text: "How do I add an employee?"), AIMessage(role: .model, text: "Open Maham People."),
            AIMessage(role: .user, text: text),
          ], system: Self.system, known: Self.known, token: .fake()
        ) { _, _ in }
      }
      #expect(result.failure?.code == .keptPrivate, "\(text)")
      #expect(network.seen.isEmpty, "\(text)")
      #expect(
        result.failure?.messageKey.key
          == "This was not sent: it still holds an ID number, an IBAN or another private detail. Start a new chat and ask without it."
      )
    }
    let network = AIFakeNetwork()
    let result = await AIFake.result {
      try await client(network).generate(
        messages: [AIMessage(role: .user, text: "IBAN \(Self.iban)")], system: Self.system, token: .fake())
    }
    #expect(result.failure?.code == .keptPrivate)
    #expect(network.seen.isEmpty)
  }

  @Test("lets through what was hidden, the answers, and numbers that only look alike")
  func letsThrough() throws {
    _ = try AIChat.requestBody(
      messages: [
        AIMessage(role: .user, text: "My Civil ID is [ID number hidden], passport 1234 5678"),
        // An answer may show the standard example IBAN: the answers are the model's.
        AIMessage(role: .model, text: "An IBAN looks like \(Self.iban)."),
        AIMessage(role: .user, text: "Invoice 287041512346 and X987650"),
      ], system: Self.system, known: Self.known)
  }

  // MARK: Reading answers

  @Test("reads usage, finish and block reasons, and errors in a response")
  func reader() throws {
    var reader = AIAnswerReader()
    #expect(try reader.read("text") == "")
    #expect(try reader.read(["candidates": []]) == "")
    #expect(
      try reader.read([
        "candidates": [["content": ["parts": ["x", ["text": 7], ["text": "One"], ["thought": false, "text": " two"]]]]],
        "usageMetadata": ["promptTokenCount": 3, "thoughtsTokenCount": "4", "totalTokenCount": 9],
      ]) == "One two")
    #expect(reader.usage == AIUsage(promptTokens: 3, totalTokens: 9))
    #expect(try reader.read(["candidates": [["finishReason": "MAX_TOKENS"]], "promptFeedback": "x"]) == "")
    #expect(reader.finishReason == "MAX_TOKENS")
    #expect(reader.blockReason == nil)
    #expect(try reader.finish() == AIAnswer(text: "One two", finishReason: "MAX_TOKENS", usage: AIUsage(promptTokens: 3, totalTokens: 9)))
    #expect(throws: AIError(.rateLimited, status: 429, retryAfter: 60, detail: "Slow")) {
      try reader.read(["error": ["code": "rate_limited", "message": "Slow", "status": 429]])
    }
    #expect(throws: AIError(.upstreamError)) { try reader.read(["error": "broken"]) }
    // An error that is empty is no error, as in JavaScript.
    #expect(try reader.read(["error": "", "candidates": [["content": ["parts": [["text": "!"]]]]]]) == "!")
  }

  // MARK: The conversation (store.ts)

  @Test("the history before an answer leaves out failed answers with their questions")
  func history() {
    let turns = [
      AIChat.Turn(id: "1", role: .user, text: "First"),
      AIChat.Turn(id: "2", role: .model, text: "Answer", status: .done),
      AIChat.Turn(id: "3", role: .user, text: "Failed question"),
      AIChat.Turn(id: "4", role: .model, text: "", status: .error, error: AIError(.network)),
      AIChat.Turn(id: "5", role: .user, text: "Stopped question"),
      AIChat.Turn(id: "6", role: .model, text: "Part", status: .stopped),
      AIChat.Turn(id: "7", role: .user, text: "Now"),
      AIChat.Turn(id: "8", role: .model, text: "", status: .streaming),
    ]
    #expect(
      AIChat.historyBefore(turns, id: "8").map(\.text) == ["First", "Answer", "Stopped question", "Part", "Now"])
    // Asked again, the answer being asked keeps its question.
    #expect(AIChat.historyBefore(turns, id: "4").map(\.text) == ["First", "Answer", "Failed question"])
    // An id not in the conversation: all of it.
    #expect(
      AIChat.historyBefore(turns, id: "missing").map(\.text) == ["First", "Answer", "Stopped question", "Part", "Now", ""])
    #expect(AIChat.isAnswering(turns))
    #expect(!AIChat.isAnswering(Array(turns.prefix(7))))
  }

  @Test("a question is trimmed and cleaned before it is kept and sent")
  func question() {
    #expect(AIChat.question("   ", id: "q") == nil)
    let asked = AIChat.question("  My Civil ID is \(Self.civilId)  ", id: "q")
    #expect(asked == AIChat.Turn(id: "q", role: .user, text: "My Civil ID is [ID number hidden]", hidden: [.id: 1]))
    #expect(AIChat.question("How do I record leave?", id: "q")?.hidden == nil)
    #expect(AIChat.question(Self.civilId, id: "q", language: .ar)?.text == "[رقم هوية مخفي]")
  }

  @Test("a question from the search is put in the box under the one there")
  func draft() {
    #expect(AIChat.draft("", adding: "  Payroll  ") == "Payroll")
    #expect(AIChat.draft("Leave  \n", adding: "Payroll") == "Leave\nPayroll")
    #expect(AIChat.draft("Payroll ", adding: "Payroll") == "Payroll ")
    #expect(AIChat.draft("Leave", adding: nil) == "Leave")
    #expect(AIChat.draft("Leave", adding: "  ") == "Leave")
  }
}

// MARK: Fakes

/// A value shared with the closures of a test.
final class AIBox<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: Value

  init(_ value: Value) { stored = value }

  var value: Value { lock.withLock { stored } }
  func set(_ value: Value) { lock.withLock { stored = value } }
  func update(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}

/// A Worker that answers each request with the next reply, and remembers what it was asked.
final class AIFakeNetwork: AINetwork, @unchecked Sendable {
  enum Reply: @unchecked Sendable {
    /// A status, headers, and the body in pieces, maybe failing after them.
    case bytes(status: Int, headers: [String: String] = [:], pieces: [Data], then: (any Error)? = nil)
    /// A body the test writes while it is read.
    case stream(status: Int, AIBody)
    /// No answer at all.
    case failure(any Error)

    static func text(status: Int, _ text: String, headers: [String: String] = [:]) -> Reply {
      .bytes(status: status, headers: headers, pieces: [Data(text.utf8)])
    }

    static func sse(_ pieces: [String]) -> Reply {
      .bytes(status: 200, headers: ["Content-Type": "text/event-stream"], pieces: pieces.map { Data($0.utf8) })
    }
  }

  private let lock = NSLock()
  private var replies: [Reply]
  private var requests: [URLRequest] = []
  private let before: @Sendable () -> Void

  init(_ replies: Reply..., before: @escaping @Sendable () -> Void = {}) {
    self.replies = replies
    self.before = before
  }

  var seen: [URLRequest] { lock.withLock { requests } }

  func bytes(for request: URLRequest) async throws -> (AIBody, HTTPURLResponse) {
    let reply: Reply? = lock.withLock {
      requests.append(request)
      return replies.isEmpty ? nil : replies.removeFirst()
    }
    before()
    guard let reply else { throw URLError(.resourceUnavailable) }
    func response(_ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
      HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }
    switch reply {
    case .failure(let error):
      throw error
    case .stream(let status, let body):
      return (body, response(status, [:]))
    case .bytes(let status, let headers, let pieces, let then):
      let (body, continuation) = AIBody.makeStream()
      for piece in pieces { continuation.yield(piece) }
      continuation.finish(throwing: then)
      return (body, response(status, headers))
    }
  }
}

enum AIFake {
  /// An SSE event of a JSON value.
  static func event(_ value: JSONValue) -> String {
    let json = (try? value.data()).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    return "data: \(json)\r\n\r\n"
  }

  /// An SSE event with a piece of the answer.
  static func chunk(_ text: String) -> String {
    event(["candidates": [["content": ["role": "model", "parts": [["text": .string(text)]]]]]])
  }

  /// The Worker's JSON error.
  static func workerError(_ code: String, _ status: Int, headers: [String: String] = [:]) -> AIFakeNetwork.Reply {
    .text(
      status: status, #"{"error":{"code":"\#(code)","message":"Worker says \#(code)","status":\#(status)}}"#,
      headers: headers.merging(["Content-Type": "application/json"]) { a, _ in a })
  }

  static func result<T>(_ body: () async throws -> T) async -> Result<T, AIError> {
    do {
      return .success(try await body())
    } catch let error as AIError {
      return .failure(error)
    } catch {
      return .failure(AIError(.internal, detail: "not an AIError: \(error)"))
    }
  }

  /// Waits (a few seconds at most) until `condition` holds.
  static func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
      if condition() { return true }
      try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return condition()
  }
}

extension AITokens {
  /// A fake session: a token, a new one when asked to refresh, or nobody signed in.
  static func fake(current: String? = AIClientTests.bearer, refreshed: String? = "new.token.here") -> AITokens {
    AITokens(current: { current }, refresh: { refreshed })
  }
}

extension Result {
  var failure: Failure? {
    if case .failure(let error) = self { return error }
    return nil
  }
}
