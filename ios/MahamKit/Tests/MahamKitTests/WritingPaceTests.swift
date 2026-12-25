import Foundation
import Testing

@testable import MahamKit

/// The answer written out on screen: never long behind, no word cut in two, no bare signs.
@Suite("Writing an answer out")
struct WritingPaceTests {
  /// Seconds until an answer of `count` letters is all there, at forty steps a second.
  func time(_ count: Int) -> Double {
    var pace = WritingPace()
    var steps = 0
    while !pace.isDone(count: count, ended: true), steps < 4000 {
      pace.advance(by: 0.025, count: count, ended: true)
      steps += 1
    }
    return Double(steps) * 0.025
  }

  @Test("a short answer is out in half a second, a long one in little over one")
  func quick() {
    #expect(time(40) <= 0.35)
    #expect(time(130) <= 0.6)
    #expect(time(2000) <= 1.3)
    #expect(time(0) <= 0.1)
  }

  @Test("while more may come it waits at the last letter, and goes on from there")
  func waits() {
    var pace = WritingPace()
    for _ in 0..<200 { pace.advance(by: 0.025, count: 50, ended: false) }
    #expect(pace.shown == 50)
    #expect(pace.isDone(count: 50, ended: false))
    #expect(!pace.isDone(count: 50, ended: true))
    #expect(!pace.isDone(count: 60, ended: false))
    pace.advance(by: 5, count: 60, ended: false)
    #expect(pace.shown > 50 && pace.shown <= 60)
    // It became shorter.
    pace.advance(by: 0.025, count: 20, ended: true)
    #expect(pace.shown == 20 + WritingPace.tail)
  }

  @Test("whole words are laid out, their last letters hidden")
  func words() {
    let text = "Open Payroll now"
    #expect(WritingPace(shown: 0).part(of: text).text == "")
    let part = WritingPace(shown: 6.5).part(of: text)
    #expect(part.text == "Open Payroll")
    #expect(part.hidden == 5.5)
    #expect(WritingPace(shown: 4).part(of: text).text == "Open")
    let all = WritingPace(shown: 16 + WritingPace.tail).part(of: text)
    #expect(all.text == text)
    #expect(all.hidden == -WritingPace.tail)
    #expect(WritingPace(shown: 3).part(of: "افتح الرواتب").text == "افتح")
  }

  @Test("the newest letters fade in, the last one last")
  func fades() {
    #expect(WritingPace.strength(fromEnd: 0, hidden: 0) < 0.1)
    #expect(WritingPace.strength(fromEnd: 11, hidden: 0) == 1)
    #expect(WritingPace.strength(fromEnd: 3, hidden: 4) == 0)
    #expect(WritingPace.strength(fromEnd: 0, hidden: -WritingPace.tail) == 1)
  }

  @Test(
    "signs not closed yet don't show",
    arguments: [
      ("Tap **Sal", "Tap **Sal**"), ("Tap **", "Tap "), ("Tap **Sales** now", "Tap **Sales** now"),
      ("Use `code", "Use `code`"), ("Open [Invoices", "Open Invoices"),
      ("Open [Invoices](https://exa", "Open Invoices"), ("Open [Invoices](https://e.co) x", "Open [Invoices](https://e.co) x"),
      ("See note [1] here", "See note [1] here"), ("Steps:\n-", "Steps:"), ("Steps:\n1. Open\n2.", "Steps:\n1. Open"),
      ("Steps:\n##", "Steps:"), ("It was 12.", "It was 12."), ("A\n| a | b |", "A"), ("A\n| a | b |\n| --", "A"),
      ("A\n| a |\n| --- |\n| 1", "A\n| a |\n| --- |"), ("```\n**a", "```\n**a"), ("", ""), ("a\n", "a\n"),
    ])
  func unclosed(written: String, shown: String) {
    #expect(AIMarkdown.whileWritten(written) == shown)
  }

  /// A block's words as they are drawn.
  static func plain(_ block: AIMarkdown.Block) -> String {
    func words(_ pieces: [AIMarkdown.Inline]) -> String {
      pieces.map { piece in
        switch piece {
        case .text(let text), .code(let text): text
        case .link(_, let inner), .strong(let inner), .em(let inner): words(inner)
        }
      }.joined()
    }
    func line(_ text: String) -> String { words(AIMarkdown.inline(text)) }
    return switch block {
    case .heading(let text): line(text)
    case .paragraph(let lines), .quote(let lines): line(lines.joined(separator: "\n"))
    case .list(_, _, let items): items.map { line($0.text) }.joined(separator: "\n")
    case .code(let code): code
    case .table(let head, let rows): (head + rows.flatMap { $0 }).map(line).joined(separator: " ")
    case .rule: ""
    }
  }

  @Test("no half of an answer shows a bare ** or a link's address")
  func halves() {
    let answer = "Do this:\n\n1. Open **People** and tap [Leave](https://example.com/leave).\n2. Tap **+**, then *Save*.\n\n| Day | Pay |\n| --- | --- |\n| 1 | `10` |\n"
    for count in 0...answer.count {
      let part = AIMarkdown.whileWritten(WritingPace(shown: Double(count)).part(of: answer).text)
      let words = "\(AIMarkdown.blocks(part).map(Self.plain))"
      #expect(!words.contains("**") && !words.contains("https:") && !words.contains("`"), "\(count): \(words)")
    }
  }
}
