import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// A response's body as it arrives, in pieces.
public typealias AIBody = AsyncThrowingStream<Data, any Error>

/// How the client reaches the AI service: URLSession in the app
/// (`URLSessionAINetwork`), a fake in tests.
public protocol AINetwork: Sendable {
  /// Sends a request; the response once its whole body is in.
  func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
  /// Sends a request; the response as soon as its headers are in, and its
  /// body as it arrives. Dropping the body stops the request.
  func bytes(for request: URLRequest) async throws -> (AIBody, HTTPURLResponse)
}

extension AINetwork {
  /// The whole body, read from `bytes(for:)`.
  public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let (body, response) = try await bytes(for: request)
    var data = Data()
    for try await piece in body { data.append(piece) }
    return (data, response)
  }
}

/// The signed-in person's Supabase access token, for each request
/// (`getToken` in client.ts). `current` gives the token (nil, or a throw:
/// nobody signed in); `refresh` asks for a new one, once, when the Worker
/// refuses the first. With MahamKit's AuthService:
/// `AITokens(current: { try await auth.validSession().accessToken },
/// refresh: { try await auth.refresh().accessToken })`.
public struct AITokens: Sendable {
  public var current: @Sendable () async throws -> String?
  public var refresh: @Sendable () async throws -> String?

  public init(
    current: @escaping @Sendable () async throws -> String?,
    refresh: @escaping @Sendable () async throws -> String?
  ) {
    self.current = current
    self.refresh = refresh
  }
}

/// The AI assistant's requests (`createAiClient`, src/features/ai/client.ts):
/// POST /v1/stream for an answer while it is written, POST /v1/generate for
/// a whole one, GET /health to test the connection. Each request carries
/// the person's token, refreshed once when the Worker refuses it. Every
/// failure is an AIError. Nothing is stored: the conversation is the
/// caller's. To stop an answer (the web's Stop), cancel the task that awaits it.
public struct AIClient: Sendable {
  /// The Worker's address, without trailing slashes.
  public let baseURL: String
  let network: any AINetwork
  let online: @Sendable () -> Bool

  /// `online` says whether the device has a connection (the web's
  /// `navigator.onLine`); by default it is taken to have one.
  public init(
    baseURL: String = AIConfig.proxyURL(),
    network: any AINetwork = URLSessionAINetwork(),
    online: @escaping @Sendable () -> Bool = { true }
  ) {
    self.baseURL = AIConfig.withoutTrailingSlashes(baseURL)
    self.network = network
    self.online = online
  }

  // MARK: Asking

  /// `streamChat`: asks the assistant, with each new piece of the answer and
  /// the answer so far given to `onDelta` as it is written (on the caller's
  /// actor). `known` are this company's never-send values on this device,
  /// for the last check before anything is sent.
  /// `quick`: a first question is answered with the least thinking
  /// (`AIConfig.firstThinkingLevel`), so its first words come sooner; should the model refuse
  /// that, it is asked again as usual.
  public func stream(
    messages: [AIMessage],
    system: String,
    known: [AIKnownValue] = [],
    token: AITokens,
    quick: Bool = false,
    isolation: isolated (any Actor)? = #isolation,
    onDelta: (_ delta: String, _ text: String) -> Void
  ) async throws -> AIAnswer {
    if quick, AIChat.recentTurns(messages).count == 1 {
      var written = false
      do {
        return try await stream(
          messages: messages, system: system, known: known, token: token, thinking: AIConfig.firstThinkingLevel
        ) { delta, text in
          written = true
          onDelta(delta, text)
        }
      } catch let error as AIError where !written && (error.code == .badRequest || error.code == .upstreamError) {
        // Asked again below.
      }
    }
    return try await stream(
      messages: messages, system: system, known: known, token: token, thinking: AIConfig.chatThinkingLevel,
      onDelta: onDelta)
  }

  private func stream(
    messages: [AIMessage], system: String, known: [AIKnownValue], token: AITokens, thinking: String,
    isolation: isolated (any Actor)? = #isolation, onDelta: (_ delta: String, _ text: String) -> Void
  ) async throws -> AIAnswer {
    let body = try AIChat.requestBody(messages: messages, system: system, known: known, thinking: thinking)
    guard case .stream(let stream) = try await post(AIConfig.streamPath, body, token: token, streaming: true)
    else { throw AIError(.internal) }
    var answer = AIAnswerReader()
    var parser = SSEParser()
    func handle(_ events: [SSEEvent]) throws {
      for event in events {
        if event.event == "error" {
          let data = try? JSONValue.parse(Data(event.data.utf8))
          throw AIError.from(body: data, status: Self.statusOf(data?["error"]) ?? 502)
        }
        guard let data = try? JSONValue.parse(Data(event.data.utf8)) else { continue }
        let delta = try answer.read(data)
        if !delta.isEmpty { onDelta(delta, answer.text) }
      }
    }
    do {
      for try await piece in stream {
        try Self.checkCancelled()
        try handle(parser.push(piece))
      }
      // A cancelled task's stream ends quietly: what was read is not the answer.
      try Self.checkCancelled()
      try handle(parser.end())
    } catch {
      throw failure(error)
    }
    return try answer.finish()
  }

  /// `generate`: asks the assistant and waits for the whole answer (not
  /// used by the chat yet).
  public func generate(
    messages: [AIMessage], system: String, known: [AIKnownValue] = [], token: AITokens
  ) async throws -> AIAnswer {
    let body = try AIChat.requestBody(messages: messages, system: system, known: known)
    guard case .whole(let data, let status) = try await post(AIConfig.generatePath, body, token: token, streaming: false)
    else { throw AIError(.internal) }
    guard let json = try? JSONValue.parse(data) else {
      if Task.isCancelled { throw AIError(.aborted) }
      throw AIError(.upstreamError, status: status)
    }
    var answer = AIAnswerReader()
    _ = try answer.read(json)
    return try answer.finish()
  }

  /// `checkHealth`: whether the AI service answers (Settings → AI assistant
  /// → Test the connection), without a token. Returns the model it answers
  /// with when a request names none.
  public func health() async throws -> String? {
    if !online() { throw AIError(.offline) }
    var request = try makeRequest(AIConfig.healthPath)
    request.httpMethod = "GET"
    let data: Data
    let response: HTTPURLResponse
    do {
      (data, response) = try await network.data(for: request)
    } catch {
      throw failure(error)
    }
    if !(200...299).contains(response.statusCode) { throw Self.httpError(data, response) }
    let json = try? JSONValue.parse(data)
    guard json?["ok"] == .bool(true) else { throw AIError(.upstreamError, status: response.statusCode) }
    return json?["model"]?.string
  }

  // MARK: Requests

  /// What a POST answered: its body as it arrives, or whole with its status.
  private enum Answered {
    case stream(AIBody)
    case whole(Data, Int)
  }

  /// `post`: POSTs with the person's token; a refused token is refreshed
  /// once. Streaming, the body comes back as it arrives; else whole.
  private func post(_ path: String, _ body: JSONValue, token: AITokens, streaming: Bool) async throws -> Answered {
    if Task.isCancelled { throw AIError(.aborted) }
    if !online() { throw AIError(.offline) }
    let first = await Self.token(token.current)
    // Stopped while the token was had: stopped, not signed out.
    if Task.isCancelled { throw AIError(.aborted) }
    guard var bearer = first, !bearer.isEmpty else { throw AIError(.signedOut) }
    let json: Data
    do {
      json = try body.data()
    } catch {
      throw AIError(.internal)
    }
    var attempt = 0
    while true {
      var request = try makeRequest(path)
      request.httpMethod = "POST"
      request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = json
      do {
        if streaming {
          let (stream, response) = try await network.bytes(for: request)
          // A refused token: the stream is dropped (which stops it), and asked again below.
          if !(response.statusCode == 401 && attempt == 0) {
            if (200...299).contains(response.statusCode) { return .stream(stream) }
            var data = Data()
            for try await piece in stream { data.append(piece) }
            throw Self.httpError(data, response)
          }
        } else {
          let (data, response) = try await network.data(for: request)
          if !(response.statusCode == 401 && attempt == 0) {
            if (200...299).contains(response.statusCode) { return .whole(data, response.statusCode) }
            throw Self.httpError(data, response)
          }
        }
      } catch {
        throw failure(error)
      }
      attempt += 1
      let refreshed = await Self.token(token.refresh)
      if Task.isCancelled { throw AIError(.aborted) }
      guard let fresh = refreshed, !fresh.isEmpty else {
        throw AIError(.unauthorized, status: 401)
      }
      bearer = fresh
    }
  }

  private func makeRequest(_ path: String) throws -> URLRequest {
    guard let url = URL(string: baseURL + path) else { throw AIError(.network) }
    var request = URLRequest(url: url)
    // The token is the only credential: no cookies to another site.
    request.httpShouldHandleCookies = false
    return request
  }

  /// A token, or nil when none can be had (a throw counts as none).
  private static func token(_ get: @Sendable () async throws -> String?) async -> String? {
    do {
      return try await get()
    } catch {
      return nil
    }
  }

  /// `httpError(response)`: the error of an answer that isn't OK, from its JSON when it is JSON.
  static func httpError(_ data: Data, _ response: HTTPURLResponse) -> AIError {
    // Not JSON (a proxy's page): the status says enough.
    let body = try? JSONValue.parse(data)
    return AIError.from(
      body: body, status: response.statusCode, retryAfter: response.value(forHTTPHeaderField: "Retry-After"))
  }

  /// `failure(error)`: what a failed request or read means: stopped by the
  /// person, no internet, or the service out of reach.
  func failure(_ error: any Error) -> AIError {
    if let error = error as? AIError { return error }
    if error is CancellationError || Task.isCancelled { return AIError(.aborted) }
    if let error = error as? URLError {
      switch error.code {
      case .cancelled: return AIError(.aborted)
      case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: return AIError(.offline)
      default: break
      }
    }
    return AIError(online() ? .network : .offline)
  }

  /// `statusOf(error)`: the status a JSON error names.
  static func statusOf(_ error: JSONValue?) -> Int? {
    error?["status"]?.double.flatMap { Int(exactly: $0) }
  }

  static func checkCancelled() throws {
    if Task.isCancelled { throw AIError(.aborted) }
  }
}
