import Foundation
import Testing

@testable import MahamKit

/// src/features/ai/sse.test.ts: Server-Sent Events read however the
/// stream is split, even inside a letter or a CRLF.
@Suite("AI server-sent events")
struct AISSETests {
  enum Piece {
    case text(String)
    case bytes([UInt8])
  }

  /// Every event of a stream sent in the given pieces.
  func parse(_ pieces: [Piece]) -> [SSEEvent] {
    var parser = SSEParser()
    var events: [SSEEvent] = []
    for piece in pieces {
      switch piece {
      case .text(let text): events += parser.push(text)
      case .bytes(let bytes): events += parser.push(bytes)
      }
    }
    return events + parser.end()
  }

  func parse(_ texts: String...) -> [SSEEvent] { parse(texts.map { .text($0) }) }

  /// The stream split into pieces of `size` bytes, so letters and line ends break apart.
  func bytes(_ text: String, _ size: Int) -> [Piece] {
    let all = Array(text.utf8)
    return stride(from: 0, to: all.count, by: size).map { .bytes(Array(all[$0..<min($0 + size, all.count)])) }
  }

  static let stream =
    "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"مرحبا\"}]}}]}\r\n\r\n"
    + "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\" world\"}]}}]}\r\n\r\n" + ": a comment\r\n"
    + "event: error\r\ndata: {\"error\":{\"code\":\"upstream_error\"}}\r\n\r\n"

  @Test("reads events whatever the line ends")
  func lineEnds() {
    let lf = parse("data: one\n\ndata: two\n\n")
    let crlf = parse("data: one\r\n\r\ndata: two\r\n\r\n")
    let cr = parse("data: one\r\rdata: two\r\r")
    for events in [lf, crlf, cr] {
      #expect(events == [SSEEvent(event: "message", data: "one"), SSEEvent(event: "message", data: "two")])
    }
  }

  @Test("reads the same events however the stream is split, even inside a letter or a CRLF")
  func split() {
    let whole = parse(Self.stream)
    #expect(whole.count == 3)
    #expect(whole.last == SSEEvent(event: "error", data: #"{"error":{"code":"upstream_error"}}"#))
    for size in [1, 2, 3, 5, 7, 64] {
      #expect(parse(bytes(Self.stream, size)) == whole, "pieces of \(size)")
    }
    // A CR at the end of one piece and its LF at the start of the next is one line end.
    #expect(
      parse("data: a\r", "\n\r", "\ndata: b\r\n\r\n")
        == [SSEEvent(event: "message", data: "a"), SSEEvent(event: "message", data: "b")])
  }

  @Test("joins several data lines with a new line, and ignores comments and other fields")
  func dataLines() {
    #expect(
      parse(": keep-alive\nid: 7\nretry: 100\ndata: first\ndata:second\ndata\n\n")
        == [SSEEvent(event: "message", data: "first\nsecond\n")])
  }

  @Test("gives a named event its name, then forgets it")
  func named() {
    #expect(
      parse("event: error\ndata: {}\n\ndata: next\n\n")
        == [SSEEvent(event: "error", data: "{}"), SSEEvent(event: "message", data: "next")])
  }

  @Test("keeps an event the server ended without a blank line")
  func unfinished() {
    #expect(
      parse("data: one\n\ndata: last") == [SSEEvent(event: "message", data: "one"), SSEEvent(event: "message", data: "last")])
    #expect(parse("data: last\r") == [SSEEvent(event: "message", data: "last")])
  }

  @Test("dispatches nothing for blank lines or a name without data")
  func nothing() {
    #expect(parse("\n\n\r\n", "event: ping\n\n").isEmpty)
  }

  @Test("decodes UTF-8 as TextDecoder does: a byte order mark dropped, bad bytes replaced")
  func decoding() {
    #expect(parse([.bytes([0xEF]), .bytes([0xBB, 0xBF]), .text("data: x\n\n")]) == [SSEEvent(event: "message", data: "x")])
    // Only the first one: a mark later on is text.
    #expect(parse([.bytes([0xEF, 0xBB, 0xBF] + Array("data: \u{FEFF}x\n\n".utf8))]).first?.data == "\u{FEFF}x")
    #expect(parse([.bytes(Array("data: a".utf8) + [0xFF] + Array("b\n\n".utf8))]).first?.data == "a\u{FFFD}b")
    // A letter cut off by the end of the stream.
    #expect(parse([.bytes(Array("data: a".utf8) + [0xE2, 0x82])]).first?.data == "a\u{FFFD}")
    // A four-byte letter split three ways.
    let smile = Array("data: 😀\n\n".utf8)
    #expect(parse([.bytes(Array(smile[..<7])), .bytes(Array(smile[7..<9])), .bytes(Array(smile[9...]))]).first?.data == "😀")
    #expect(SSEParser.completeLength([0x61, 0xF0, 0x9F]) == 1)
    #expect(SSEParser.completeLength([0x61, 0xF0, 0x9F, 0x98, 0x80]) == 5)
    #expect(SSEParser.completeLength([0x80, 0x80, 0x80, 0x80]) == 4)
  }
}
