import Foundation

/// How an answer is written out on screen: as if by a quick hand, however unevenly its pieces
/// arrive. It keeps a moment behind what is known of the answer, and catches up faster the
/// further behind it is, so that a long answer never keeps the person waiting.
public struct WritingPace: Equatable, Sendable {
  /// The letters still fading in behind the newest one.
  public static let tail = 12.0

  /// How many letters are out. Past the end of the answer, its last letters finish fading in.
  public private(set) var shown: Double

  public init(shown: Double = 0) { self.shown = shown }

  /// Where it stops: at the last letter known while more may come, else when that one is fully there.
  private static func end(_ count: Int, _ ended: Bool) -> Double { Double(count) + (ended ? tail : 0) }

  /// `seconds` later. `count` letters of the answer are known; `ended`: that is all of it.
  public mutating func advance(by seconds: Double, count: Int, ended: Bool) {
    let end = Self.end(count, ended)
    // The answer became shorter (a piece of it was an instruction to the app).
    guard shown < end else {
      shown = end
      return
    }
    // A pause of the screen is not made up for in one leap.
    let time = min(max(seconds, 0), 0.1)
    let behind = end - shown
    let speed = ended ? max(200, behind * 5) : max(80, behind * 4)
    shown = min(end, shown + speed * time)
  }

  /// Nothing is left to write of what is known.
  public func isDone(count: Int, ended: Bool) -> Bool { shown >= Self.end(count, ended) }

  /// The part of the answer to lay out: up to the end of the word being written, so that no word
  /// starts on one line and jumps to the next. `hidden` is how many of its last letters are not
  /// out yet (below zero once the last ones are fading in).
  public func part(of text: String) -> (text: String, hidden: Double) {
    let characters = Array(text)
    var end = min(characters.count, max(0, Int(shown.rounded(.up))))
    if end > 0 {
      while end < characters.count, !characters[end].isWhitespace, !characters[end - 1].isWhitespace { end += 1 }
    }
    return (String(characters[..<end]), Double(end) - shown)
  }

  /// How far in the letter `fromEnd` places before the last one laid out is, 0 to 1.
  public static func strength(fromEnd: Int, hidden: Double) -> Double {
    min(1, max(0, (Double(fromEnd) + 1 - hidden) / tail))
  }
}

extension AIMarkdown {
  /// An answer half written, as it will read once the rest is there: signs that are not closed yet
  /// ("**Open the", "[Invoices](https://…") show their words and not themselves, and a line that
  /// is only the start of one ("-", "2.", "##", a table's first line) waits.
  public static func whileWritten(_ text: String) -> String {
    var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    // Inside a block of code everything is as written.
    let fences = lines.filter { line in
      let start = line.drop { $0 == " " }
      return start.hasPrefix("```") || start.hasPrefix("~~~")
    }
    guard fences.count.isMultiple(of: 2), var last = lines.popLast() else { return text }

    let bare = last.trimmingCharacters(in: .whitespaces)
    if bare.hasPrefix("|") {
      // A table shows from its second line on, the one that makes it a table.
      let before = lines.reversed().prefix { $0.trimmingCharacters(in: .whitespaces).hasPrefix("|") }.count
      if before < 2 { lines.removeLast(before) }
      return lines.joined(separator: "\n")
    }
    if ["-", "*", "+", "•", ">", "**", "__", "`", "``", "```"].contains(bare)
      || (!bare.isEmpty && bare.count <= 6 && bare.allSatisfy { $0 == "#" })
      || (bare.last == "." || bare.last == ")") && bare.count > 1 && bare.count <= 5
        && bare.dropLast().allSatisfy({ $0.isASCII && $0.isNumber })
    {
      return lines.joined(separator: "\n")
    }

    // A link without its end: its words alone.
    if let open = last.lastIndex(of: "["), last[open...].firstIndex(of: ")") == nil {
      let rest = last[last.index(after: open)...]
      let words = rest.firstIndex(of: "]")
      // "[1]" with nothing of a link after it is what it says.
      let isLink = words.map { rest[rest.index(after: $0)...].hasPrefix("(") } ?? true
      if isLink { last = String(last[..<open]) + String(rest[..<(words ?? rest.endIndex)]) }
    }
    if last.filter({ $0 == "`" }).count % 2 == 1 { last = closed(last, "`") }
    if (last.components(separatedBy: "**").count - 1) % 2 == 1 { last = closed(last, "**") }
    lines.append(last)
    return lines.joined(separator: "\n")
  }

  /// `line` with its last `sign` closed, or left out when nothing follows it yet.
  private static func closed(_ line: String, _ sign: String) -> String {
    let text = String(line.reversed().drop { $0 == " " }.reversed())
    return text.hasSuffix(sign) ? String(text.dropLast(sign.count)) : text + sign
  }
}
