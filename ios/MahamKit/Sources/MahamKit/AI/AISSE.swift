import Foundation

/// One Server-Sent Event (`SseEvent`, src/features/ai/sse.ts).
public struct SSEEvent: Equatable, Sendable {
  /// The event's name: "message" unless an `event:` line names it ("error").
  public var event: String
  public var data: String

  public init(event: String, data: String) {
    self.event = event
    self.data = data
  }
}

/// Server-Sent Events as the AI service sends them (`SseParser`): the
/// answer arrives in pieces, split anywhere, even inside a line or a
/// letter. Lines end with CRLF, LF or CR; an event is its field lines up to
/// a blank line; several data lines make one data value, joined with "\n";
/// lines starting with ":" are comments.
public struct SSEParser: Sendable {
  /// The text read but not yet split into lines, in UTF-16 code units.
  private var buffer: [UInt16] = []
  private var event = ""
  private var data: [String] = []
  /// Bytes of a letter whose end is still on its way (TextDecoder's `stream: true`).
  private var pending: [UInt8] = []
  /// Whether the decoder has seen its first character (a byte order mark there is dropped).
  private var started = false

  public init() {}

  /// `push(chunk)`: reads a piece of the stream (UTF-8 bytes); returns the events it completed.
  public mutating func push(_ bytes: some Sequence<UInt8>) -> [SSEEvent] {
    decode(Array(bytes), final: false)
    return lines(final: false)
  }

  /// `push(chunk)` with text already decoded.
  public mutating func push(_ text: String) -> [SSEEvent] {
    buffer += text.utf16
    return lines(final: false)
  }

  /// `end()`: the end of the stream. An event the server didn't end with a
  /// blank line is still read.
  public mutating func end() -> [SSEEvent] {
    decode([], final: true)
    var events = lines(final: true)
    if let last = dispatch() { events.append(last) }
    return events
  }

  // MARK: Decoding

  /// TextDecoder("utf-8"): bad bytes become U+FFFD, a byte order mark at the
  /// start is dropped, and a letter split between pieces waits for its end.
  private mutating func decode(_ bytes: [UInt8], final: Bool) {
    var all = pending + bytes
    pending = []
    if !final {
      let cut = Self.completeLength(all)
      pending = Array(all[cut...])
      all.removeSubrange(cut...)
    }
    guard !all.isEmpty else { return }
    var units = Array(String(decoding: all, as: UTF8.self).utf16)
    if !started {
      started = true
      if units.first == 0xFEFF { units.removeFirst() }
    }
    buffer += units
  }

  /// How many of `bytes` end on a whole letter: a lead byte near the end
  /// whose letter isn't complete yet is kept for the next piece.
  static func completeLength(_ bytes: [UInt8]) -> Int {
    let count = bytes.count
    var back = 1
    while back <= min(3, count) {
      let byte = bytes[count - back]
      if byte & 0xC0 != 0x80 {
        // A lead byte (or ASCII): how long its letter is.
        let length: Int
        switch byte {
        case 0xC2...0xDF: length = 2
        case 0xE0...0xEF: length = 3
        case 0xF0...0xF4: length = 4
        default: length = 1
        }
        return length > back ? count - back : count
      }
      back += 1
    }
    return count
  }

  // MARK: Lines and fields

  private mutating func lines(final: Bool) -> [SSEEvent] {
    var events: [SSEEvent] = []
    var from = 0
    defer { buffer.removeFirst(from) }
    while true {
      guard let at = buffer[from...].firstIndex(where: { $0 == 0x0D || $0 == 0x0A }) else {
        if final && from < buffer.count {
          field(Array(buffer[from...]))
          from = buffer.count
        }
        return events
      }
      // A CR at the very end may be the first half of a CRLF still on its way.
      if buffer[at] == 0x0D && at == buffer.count - 1 && !final { return events }
      let line = Array(buffer[from..<at])
      let crlf = buffer[at] == 0x0D && at + 1 < buffer.count && buffer[at + 1] == 0x0A
      from = at + (crlf ? 2 : 1)
      if line.isEmpty {
        if let event = dispatch() { events.append(event) }
      } else {
        field(line)
      }
    }
  }

  private mutating func field(_ line: [UInt16]) {
    if line.first == 0x3A { return }
    let colon = line.firstIndex(of: 0x3A)
    let name = String(decoding: line[..<(colon ?? line.count)], as: UTF16.self)
    var value = colon.map { Array(line[($0 + 1)...]) } ?? []
    if value.first == 0x20 { value.removeFirst() }
    if name == "data" {
      data.append(String(decoding: value, as: UTF16.self))
    } else if name == "event" {
      event = String(decoding: value, as: UTF16.self)
    }
    // id and retry don't matter here: the app never reconnects to an answer.
  }

  private mutating func dispatch() -> SSEEvent? {
    let out = data.isEmpty ? nil : SSEEvent(event: event.isEmpty ? "message" : event, data: data.joined(separator: "\n"))
    event = ""
    data = []
    return out
  }
}
