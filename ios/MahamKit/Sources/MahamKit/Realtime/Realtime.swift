import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Live updates over Supabase Realtime, as the Maham Tasks website opens
/// them (`supabase.channel(...).on("postgres_changes" | "presence")`).
///
/// One socket for the app, any number of channels on it. What a channel
/// hears arrives on its `events` stream; ending the stream (the view that
/// listened goes away) leaves the channel. Nothing here is needed for the
/// app to be right: pages read when they open and when the app comes back,
/// and those that read again every few seconds do so while their channel
/// isn't joined (`unsubscribed` until `subscribed`), so a socket that can't
/// connect only makes them a little slower to show changes.

/// A message on the socket (Phoenix's JSON, `vsn=1.0.0`).
public struct RealtimeMessage: Codable, Sendable, Equatable {
  public var topic: String
  public var event: String
  public var payload: JSONValue
  public var ref: String?
  public var joinRef: String?

  public init(topic: String, event: String, payload: JSONValue, ref: String? = nil, joinRef: String? = nil) {
    self.topic = topic
    self.event = event
    self.payload = payload
    self.ref = ref
    self.joinRef = joinRef
  }

  enum CodingKeys: String, CodingKey {
    case topic, event, payload, ref
    case joinRef = "join_ref"
  }

  public func encoded() -> String {
    guard let data = try? JSONEncoder().encode(self) else { return "{}" }
    return String(decoding: data, as: UTF8.self)
  }

  public static func decoded(_ text: String) -> RealtimeMessage? {
    try? JSONDecoder().decode(RealtimeMessage.self, from: Data(text.utf8))
  }
}

/// A table to hear about (`{event, schema, table, filter}`).
public struct RealtimeTable: Sendable, Equatable {
  public var event: String
  public var schema: String
  public var table: String
  public var filter: String?

  /// `event`: "INSERT", "UPDATE", "DELETE" or "*".
  public init(_ table: String, event: String = "*", schema: String = "tasks", filter: String? = nil) {
    self.event = event
    self.schema = schema
    self.table = table
    self.filter = filter
  }

  var json: JSONValue {
    var fields: [String: JSONValue] = [
      "event": .string(event), "schema": .string(schema), "table": .string(table),
    ]
    if let filter { fields["filter"] = .string(filter) }
    return .object(fields)
  }
}

/// A row that changed.
public struct RealtimeChange: Sendable, Equatable {
  public var table: String
  /// "INSERT", "UPDATE" or "DELETE".
  public var type: String
  public var record: [String: JSONValue]
  public var oldRecord: [String: JSONValue]

  public var id: String? { record["id"]?.string ?? oldRecord["id"]?.string }
}

/// What a channel hears.
public enum RealtimeEvent: Sendable, Equatable {
  /// Joined; changes and presence follow.
  case subscribed
  /// No longer joined (the socket dropped, or the server closed the
  /// channel): nothing is heard until `subscribed` comes again, and what
  /// changed meanwhile is missed. A page that reads again on its own only
  /// as a fallback does so until then.
  case unsubscribed
  case change(RealtimeChange)
  /// Who is here: each person's key and what each of their connections
  /// said about itself (`track`), as `presenceState()` reads.
  case presence([String: [[String: JSONValue]]])
}

/// Presence as the server sends it: a full state, then joins and leaves.
public struct RealtimePresence: Sendable, Equatable {
  /// Per key, per connection (`phx_ref`), what it tracked.
  public private(set) var state: [String: [String: [String: JSONValue]]] = [:]

  public init() {}

  /// `presence_state`: everyone here now.
  public mutating func reset(_ payload: JSONValue) {
    state = [:]
    join(payload)
  }

  /// `presence_diff`: who came and who went.
  public mutating func apply(diff payload: JSONValue) {
    if let joins = payload["joins"] { join(joins) }
    if let leaves = payload["leaves"]?.object {
      for (key, value) in leaves {
        for meta in Self.metas(value) {
          guard let ref = meta["phx_ref"]?.string else { continue }
          state[key]?[ref] = nil
        }
        if state[key]?.isEmpty == true { state[key] = nil }
      }
    }
  }

  private mutating func join(_ payload: JSONValue) {
    guard let keys = payload.object else { return }
    for (key, value) in keys {
      for meta in Self.metas(value) {
        let ref = meta["phx_ref"]?.string ?? UUID().uuidString
        state[key, default: [:]][ref] = meta
      }
    }
  }

  private static func metas(_ value: JSONValue) -> [[String: JSONValue]] {
    guard case .array(let list)? = value["metas"] else { return [] }
    return list.compactMap(\.object)
  }

  /// What `presenceState()` gives: each key with its connections' fields
  /// (Phoenix's own `phx_ref` fields left out).
  public var people: [String: [[String: JSONValue]]] {
    state.mapValues { connections in
      connections.values.map { $0.filter { !$0.key.hasPrefix("phx_ref") } }
    }
  }
}

/// The socket under the client: a fake in tests, URLSession's web socket in the app.
public protocol RealtimeWire: Sendable {
  func send(_ text: String) async throws
  /// The next message; throws once the socket has closed.
  func receive() async throws -> String
  func close()
}

/// Supabase Realtime for one signed-in person.
public actor RealtimeClient {
  public typealias Token = @Sendable () async -> String?
  public typealias Connect = @Sendable (URL) -> RealtimeWire?

  /// The socket's address (`/realtime/v1/websocket?apikey=…&vsn=1.0.0`).
  public static func socketURL(_ config: MahamConfig) -> URL? {
    guard var parts = URLComponents(url: config.supabaseURL, resolvingAgainstBaseURL: false) else { return nil }
    parts.scheme = parts.scheme == "http" ? "ws" : "wss"
    parts.path = (parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path) + "/realtime/v1/websocket"
    parts.queryItems = [URLQueryItem(name: "apikey", value: config.publishableKey), URLQueryItem(name: "vsn", value: "1.0.0")]
    return parts.url
  }

  /// Waits between tries to connect (realtime-js's 1, 2, 5, 10 seconds),
  /// then every 30 seconds while it still can't.
  static let retryWaits: [Int] = [1, 2, 5, 10, 30]
  /// How long a join holds before its rejoin waits start again from 1 second.
  static let steadyAfter: Duration = .seconds(30)

  /// A channel refused or cut off is joined again after this long, the
  /// `tries`-th time in a row (realtime-js's `rejoinAfterMs`: 1, 2, 5, then
  /// every 10 seconds), until a join holds (`steadyAfter`).
  static func rejoinWait(tries: Int) -> Duration {
    let waits: [Duration] = [.seconds(1), .seconds(2), .seconds(5)]
    return tries >= 1 && tries <= waits.count ? waits[tries - 1] : .seconds(10)
  }

  private final class Channel: @unchecked Sendable {
    let topic: String
    let tables: [RealtimeTable]
    let presenceKey: String?
    /// Everyone listening on it (two windows can listen on the same channel).
    var listeners: [UUID: AsyncStream<RealtimeEvent>.Continuation] = [:]
    var joinRef: String?
    var joined = false
    /// A join is on its way (the token is being had): not a second one.
    var joining = false
    /// Joins tried again in a row (`rejoinWait`), counted until a join has
    /// held a while (`steadyAfter`): one answered and then closed at once
    /// counts on, so a server that keeps doing so isn't asked every second.
    var rejoins = 0
    /// When the last join was answered.
    var joinedAt: ContinuousClock.Instant?
    var presence = RealtimePresence()
    /// What this connection last said about itself, said again after a rejoin.
    var tracked: JSONValue?

    init(topic: String, tables: [RealtimeTable], presenceKey: String?) {
      self.topic = topic
      self.tables = tables
      self.presenceKey = presenceKey
    }

    func yield(_ event: RealtimeEvent) {
      for listener in listeners.values { listener.yield(event) }
    }

    func finish() {
      for listener in listeners.values { listener.finish() }
      listeners = [:]
    }
  }

  private let url: URL
  private let token: Token
  private let connect: Connect
  private let heartbeat: Duration
  private var wire: RealtimeWire?
  /// Which connection `wire` is: a step that waited checks it is still the same one.
  private var connection = 0
  /// Which run of the socket loop is current: an older one, still finishing, touches nothing.
  private var generation = 0
  private var channels: [String: Channel] = [:]
  private var ref = 0
  private var running: Task<Void, Never>?
  private var beating: Task<Void, Never>?
  private var failures = 0
  /// The heartbeat not yet answered: still unanswered at the next one, the socket is dead.
  private var unansweredBeat: String?
  /// The token the channels last joined or were told about.
  private var sentToken: String?

  public init(url: URL, token: @escaping Token, heartbeat: Duration = .seconds(25), connect: @escaping Connect) {
    self.url = url
    self.token = token
    self.heartbeat = heartbeat
    self.connect = connect
  }

  /// Hear about `tables` (and, with a key, who is here) on channel `name`.
  /// End the stream to leave.
  public func subscribe(
    _ name: String, tables: [RealtimeTable] = [], presenceKey: String? = nil
  ) -> AsyncStream<RealtimeEvent> {
    let topic = "realtime:\(name)"
    let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream(bufferingPolicy: .bufferingNewest(64))
    let id = UUID()
    let channel: Channel
    if let open = channels[topic] {
      channel = open
      if open.joined { continuation.yield(.subscribed) }
      if open.presenceKey != nil && !open.presence.state.isEmpty { continuation.yield(.presence(open.presence.people)) }
    } else {
      channel = Channel(topic: topic, tables: tables, presenceKey: presenceKey)
      channels[topic] = channel
    }
    channel.listeners[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { await self?.stopListening(id, on: topic, channel: channel) }
    }
    start()
    Task { await join(channel) }
    return stream
  }

  /// Say something about this connection on a channel (`channel.track`),
  /// such as whether the person is typing.
  public func track(_ name: String, _ fields: [String: JSONValue]) async {
    let topic = "realtime:\(name)"
    guard let channel = channels[topic] else { return }
    channel.tracked = .object(fields)
    guard channel.joined else { return }
    await send(
      RealtimeMessage(
        topic: topic, event: "presence",
        payload: .object(["type": "presence", "event": "track", "payload": .object(fields)]),
        ref: nextRef(), joinRef: channel.joinRef))
  }

  /// A fresh sign-in token for the channels already joined, when it has
  /// changed (checked with every heartbeat, as realtime-js does).
  public func refreshToken() async {
    let known = connection
    guard let access = await token(), access != sentToken, known == connection else { return }
    sentToken = access
    for channel in channels.values where channel.joined {
      await send(
        RealtimeMessage(
          topic: channel.topic, event: "access_token", payload: .object(["access_token": .string(access)]),
          ref: nextRef(), joinRef: channel.joinRef))
    }
  }

  /// The device has a connection again: a socket waiting to try again
  /// (up to 30 seconds, after a long time offline) tries now, and its waits
  /// start again from 1 second. One that is open, or nothing to listen for,
  /// is left as it is.
  public func reconnectNow() {
    guard running != nil, wire == nil, !channels.isEmpty else { return }
    failures = 0
    // The run that is waiting ends (`start` makes a newer one current).
    running?.cancel()
    running = nil
    start()
  }

  /// Signed out: every channel ends and the socket closes.
  public func stop() {
    for channel in channels.values { channel.finish() }
    channels = [:]
    generation += 1
    running?.cancel()
    beating?.cancel()
    running = nil
    beating = nil
    wire?.close()
    wire = nil
    connection += 1
  }

  // MARK: The socket

  private func nextRef() -> String {
    ref += 1
    return String(ref)
  }

  private func start() {
    guard running == nil else { return }
    generation += 1
    let mine = generation
    running = Task { await run(mine) }
  }

  /// Connects, reads until the socket closes, then tries again a little
  /// later (longer each time) while anyone listens. A run that `stop` (or a
  /// newer run) has replaced leaves everything as it is.
  private func run(_ mine: Int) async {
    func current() -> Bool { mine == generation && !Task.isCancelled }
    while current() && !channels.isEmpty {
      if let opened = connect(url) {
        connection += 1
        let this = connection
        wire = opened
        unansweredBeat = nil
        sentToken = nil
        for channel in channels.values {
          channel.joined = false
          channel.joining = false
        }
        for channel in channels.values { await join(channel) }
        if current() && this == connection {
          beating?.cancel()
          let beat = heartbeat
          beating = Task { [weak self] in
            while !Task.isCancelled {
              try? await Task.sleep(for: beat)
              guard !Task.isCancelled else { return }
              await self?.beat(this)
            }
          }
        }
        while current() && this == connection {
          guard let text = try? await opened.receive() else { break }
          guard current() && this == connection else { break }
          if let message = RealtimeMessage.decoded(text) { handle(message) }
        }
        opened.close()
        // Only this run's own connection is put away; a newer one stays.
        if this == connection {
          beating?.cancel()
          beating = nil
          wire = nil
          connection += 1
          for channel in channels.values {
            let wasJoined = channel.joined
            channel.joined = false
            if channel.presenceKey != nil {
              // Nobody is known to be here, or typing, while the socket is down.
              channel.presence = RealtimePresence()
              channel.yield(.presence([:]))
            }
            if wasJoined { channel.yield(.unsubscribed) }
          }
        }
      }
      guard current() else { break }
      let wait = Self.retryWaits[min(failures, Self.retryWaits.count - 1)]
      failures += 1
      try? await Task.sleep(for: .seconds(wait))
    }
    if mine == generation { running = nil }
  }

  private func beat(_ on: Int) async {
    guard on == connection, let wire else { return }
    if unansweredBeat != nil {
      // The last heartbeat was never answered: the connection is half open.
      unansweredBeat = nil
      wire.close()
      return
    }
    let beatRef = nextRef()
    unansweredBeat = beatRef
    await send(RealtimeMessage(topic: "phoenix", event: "heartbeat", payload: .object([:]), ref: beatRef))
    await refreshToken()
  }

  private func send(_ message: RealtimeMessage) async {
    guard let wire else { return }
    try? await wire.send(message.encoded())
  }

  private func join(_ channel: Channel) async {
    guard wire != nil, channels[channel.topic] === channel, !channel.joining, !channel.joined else { return }
    channel.joining = true
    defer { channel.joining = false }
    let on = connection
    guard let access = await token() else {
      // Joining without a token would hear nothing (the rows' rules see no
      // one): try again in a moment.
      rejoinLater(channel)
      return
    }
    // Left, or reconnected, while the token was being had: nothing to send.
    guard on == connection, wire != nil, channels[channel.topic] === channel, !channel.joined else { return }
    sentToken = access
    let joinRef = nextRef()
    channel.joinRef = joinRef
    let config: [String: JSONValue] = [
      "broadcast": .object(["ack": .bool(false), "self": .bool(false)]),
      "presence": .object(["key": .string(channel.presenceKey ?? ""), "enabled": .bool(channel.presenceKey != nil)]),
      "postgres_changes": .array(channel.tables.map(\.json)),
      "private": .bool(false),
    ]
    await send(
      RealtimeMessage(
        topic: channel.topic, event: "phx_join",
        payload: .object(["config": .object(config), "access_token": .string(access)]), ref: joinRef, joinRef: joinRef))
  }

  private func rejoinLater(_ channel: Channel) {
    channel.rejoins += 1
    let wait = Self.rejoinWait(tries: channel.rejoins)
    Task {
      try? await Task.sleep(for: wait)
      await join(channel)
    }
  }

  private func stopListening(_ id: UUID, on topic: String, channel: Channel) async {
    channel.listeners[id] = nil
    guard channel.listeners.isEmpty, channels[topic] === channel else { return }
    channels[topic] = nil
    if channel.joined || channel.joining {
      await send(
        RealtimeMessage(topic: topic, event: "phx_leave", payload: .object([:]), ref: nextRef(), joinRef: channel.joinRef))
    }
    if channels.isEmpty { stop() }
  }

  private func handle(_ message: RealtimeMessage) {
    if message.topic == "phoenix" {
      if message.event == "phx_reply" && message.ref == unansweredBeat { unansweredBeat = nil }
      return
    }
    guard let channel = channels[message.topic] else { return }
    switch message.event {
    case "phx_reply":
      guard message.ref == channel.joinRef, !channel.joined else { return }
      guard message.payload["status"]?.string == "ok" else {
        // Refused (a token the server didn't take, a hiccup): again shortly.
        rejoinLater(channel)
        return
      }
      channel.joined = true
      // A join answered: the connection works, so the next drop starts the waits again.
      failures = 0
      channel.joinedAt = .now
      channel.yield(.subscribed)
      if let tracked = channel.tracked {
        Task {
          await send(
            RealtimeMessage(
              topic: channel.topic, event: "presence",
              payload: .object(["type": "presence", "event": "track", "payload": tracked]),
              ref: nextRef(), joinRef: channel.joinRef))
        }
      }
    case "postgres_changes":
      guard let data = message.payload["data"], let table = data["table"]?.string,
        let type = (data["type"] ?? data["eventType"])?.string
      else { return }
      channel.yield(
        .change(
          RealtimeChange(
            table: table, type: type, record: data["record"]?.object ?? [:],
            oldRecord: data["old_record"]?.object ?? [:])))
    case "presence_state":
      channel.presence.reset(message.payload)
      channel.yield(.presence(channel.presence.people))
    case "presence_diff":
      channel.presence.apply(diff: message.payload)
      channel.yield(.presence(channel.presence.people))
    case "phx_error", "phx_close":
      // Joined again shortly; the socket itself may be fine.
      let wasJoined = channel.joined
      channel.joined = false
      // Held a while: its waits start again; closed soon after joining, they grow.
      if let at = channel.joinedAt, ContinuousClock.now - at >= Self.steadyAfter { channel.rejoins = 0 }
      channel.joinedAt = nil
      if wasJoined { channel.yield(.unsubscribed) }
      rejoinLater(channel)
    default:
      break
    }
  }
}

#if !canImport(FoundationNetworking)
  /// URLSession's web socket.
  public final class URLSessionRealtimeWire: RealtimeWire, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    public init(url: URL, session: URLSession = .shared) {
      task = session.webSocketTask(with: url)
      task.resume()
    }

    public func send(_ text: String) async throws {
      try await task.send(.string(text))
    }

    public func receive() async throws -> String {
      switch try await task.receive() {
      case .string(let text): return text
      case .data(let data): return String(decoding: data, as: UTF8.self)
      @unknown default: return ""
      }
    }

    public func close() {
      task.cancel(with: .goingAway, reason: nil)
    }
  }
#endif
