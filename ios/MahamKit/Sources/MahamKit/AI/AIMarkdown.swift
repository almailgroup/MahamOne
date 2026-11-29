import Foundation

/// The assistant's answers in the Markdown it writes (src/features/ai/markdown.tsx):
/// a safe subset (paragraphs, headings, bold, italics, lists, quotes,
/// simple tables, inline code and code blocks). Never HTML: whatever the
/// answer holds is text. Only https links are links; others show as their
/// text. Unfinished Markdown, while the answer is being written, shows as it is.
public enum AIMarkdown {
  public struct ListItem: Sendable, Equatable {
    public var text: String
    public var ordered: Bool
    public var children: [ListItem]
  }

  public enum Block: Sendable, Equatable {
    case paragraph([String])
    case heading(String)
    case list(ordered: Bool, start: Int, items: [ListItem])
    case code(String)
    case quote([String])
    case table(head: [String], rows: [[String]])
    case rule
  }

  /// A piece of a line: text, or code, a link, bold or italics around more pieces.
  public indirect enum Inline: Sendable, Equatable {
    case text(String)
    case code(String)
    /// `href` is nil for an address that may not be a link (not https): its text shows.
    case link(href: String?, [Inline])
    case strong([Inline])
    case em([Inline])
  }

  // MARK: Blocks

  private static func regex(_ pattern: String) -> NSRegularExpression {
    // The patterns are fixed: a mistake in one is caught by the tests.
    try! NSRegularExpression(pattern: pattern, options: [])
  }

  private static let fence = regex(#"^\s{0,3}(```|~~~)"#)
  private static let heading = regex(#"^\s{0,3}#{1,6}\s+(.*?)\s*#*\s*$"#)
  private static let rule = regex(#"^\s{0,3}([-*_])(?:\s*\1){2,}\s*$"#)
  private static let bullet = regex(#"^(\s*)[-*+•]\s+(.*)$"#)
  private static let numbered = regex(#"^(\s*)(\d{1,4})[.)]\s+(.*)$"#)
  private static let quote = regex(#"^\s{0,3}>\s?(.*)$"#)
  private static let tableRule = regex(#"^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$"#)
  private static let leadingSpace = regex(#"^\s+"#)

  /// The groups of the first match (nil for a group that took no part), or nil for none.
  private static func exec(_ pattern: NSRegularExpression, _ text: String) -> [String?]? {
    let ns = text as NSString
    guard let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
    return (0..<match.numberOfRanges).map { index in
      let range = match.range(at: index)
      return range.location == NSNotFound ? nil : ns.substring(with: range)
    }
  }

  private static func test(_ pattern: NSRegularExpression, _ text: String) -> Bool {
    exec(pattern, text) != nil
  }

  private static func cells(_ line: String) -> [String] {
    var text = JSText.trim(line)
    if text.hasPrefix("|") { text.removeFirst() }
    if text.hasSuffix("|") { text.removeLast() }
    return text.components(separatedBy: "|").map { JSText.trim($0) }
  }

  private struct Item {
    var indent: Int
    var ordered: Bool
    var n: Int
    var text: String
  }

  private static func listItem(_ line: String) -> Item? {
    if let groups = exec(bullet, line), !test(rule, line) {
      return Item(indent: (groups[1] ?? "").utf16.count, ordered: false, n: 1, text: groups[2] ?? "")
    }
    if let groups = exec(numbered, line) {
      return Item(
        indent: (groups[1] ?? "").utf16.count, ordered: true, n: Int(groups[2] ?? "") ?? 0, text: groups[3] ?? "")
    }
    return nil
  }

  /// `parseBlocks(source)`: the blocks of an answer.
  public static func blocks(_ source: String) -> [Block] {
    let lines = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
      .components(separatedBy: "\n")
    var blocks: [Block] = []
    var i = 0
    while i < lines.count {
      let line = lines[i]
      if JSText.trim(line).isEmpty {
        i += 1
        continue
      }
      if let groups = exec(fence, line), let marker = groups[1] {
        var body: [String] = []
        i += 1
        // Unclosed (still being written): the rest is code.
        while i < lines.count && !JSText.trim(lines[i]).hasPrefix(marker) {
          body.append(lines[i])
          i += 1
        }
        i += 1
        blocks.append(.code(body.joined(separator: "\n")))
        continue
      }
      if let groups = exec(heading, line) {
        blocks.append(.heading(groups[1] ?? ""))
        i += 1
        continue
      }
      if test(rule, line) {
        blocks.append(.rule)
        i += 1
        continue
      }
      if line.contains("|") && i + 1 < lines.count && test(tableRule, lines[i + 1]) {
        let head = cells(line)
        var rows: [[String]] = []
        i += 2
        while i < lines.count && lines[i].contains("|") && !JSText.trim(lines[i]).isEmpty {
          rows.append(cells(lines[i]))
          i += 1
        }
        blocks.append(.table(head: head, rows: rows))
        continue
      }
      if let first = listItem(line) {
        var items: [ListItem] = []
        let base = first.indent
        while i < lines.count {
          let item = listItem(lines[i])
          // At the list's own depth, the other kind of list starts a new list.
          if let item, item.indent > base || item.ordered == first.ordered {
            let entry = ListItem(text: item.text, ordered: item.ordered, children: [])
            if item.indent > base, !items.isEmpty {
              items[items.count - 1].children.append(entry)
            } else {
              items.append(entry)
            }
            i += 1
            continue
          }
          if item != nil { break }
          // A line that goes on with the item above it (indented, not blank).
          if !JSText.trim(lines[i]).isEmpty && test(leadingSpace, lines[i]) && !items.isEmpty {
            let last = items.count - 1
            let more = "\n" + JSText.trim(lines[i])
            if items[last].children.isEmpty {
              items[last].text += more
            } else {
              items[last].children[items[last].children.count - 1].text += more
            }
            i += 1
            continue
          }
          // A blank line inside a list, when the list goes on after it.
          let next = JSText.trim(lines[i]).isEmpty ? listItem(i + 1 < lines.count ? lines[i + 1] : "") : nil
          if let next, next.indent > base || next.ordered == first.ordered {
            i += 1
            continue
          }
          break
        }
        blocks.append(.list(ordered: first.ordered, start: first.n, items: items))
        continue
      }
      if test(quote, line) {
        var quoted: [String] = []
        while i < lines.count, let groups = exec(quote, lines[i]) {
          quoted.append(groups[1] ?? "")
          i += 1
        }
        blocks.append(.quote(quoted))
        continue
      }
      var paragraph: [String] = []
      while i < lines.count && !JSText.trim(lines[i]).isEmpty && !test(fence, lines[i]) && !test(heading, lines[i])
        && listItem(lines[i]) == nil && !test(quote, lines[i])
      {
        paragraph.append(JSText.trim(lines[i]))
        i += 1
      }
      if paragraph.isEmpty {
        paragraph.append(JSText.trim(lines[i]))
        i += 1
      }
      blocks.append(.paragraph(paragraph))
    }
    return blocks
  }

  // MARK: Inline

  /// `safeHref(url)`: the address when it may be a link (https only).
  public static func safeHref(_ url: String) -> String? {
    guard let parts = URLComponents(string: url), parts.scheme?.lowercased() == "https",
      let host = parts.host, !host.isEmpty, let full = parts.url
    else { return nil }
    return full.absoluteString
  }

  private enum Kind { case code, link, strong, em }

  private static let inlinePatterns: [(Kind, NSRegularExpression)] = [
    (.code, regex(#"`([^`\n]+)`"#)),
    (.link, regex(#"\[([^\]\n]+)\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)"#)),
    (.strong, regex(#"\*\*(?=\S)([\s\S]*?\S)\*\*|__(?=\S)([\s\S]*?\S)__"#)),
    (.em, regex(#"\*(?=[^\s*])([^*\n]*?[^\s*])\*|(?<![\p{L}\p{N}_])_(?=\S)([^_\n]*?\S)_(?![\p{L}\p{N}_])"#)),
  ]

  /// `inline(text)`: the inline Markdown of a line, as pieces.
  public static func inline(_ text: String) -> [Inline] {
    var out: [Inline] = []
    var rest = text as NSString
    while rest.length > 0 {
      var best: (kind: Kind, match: NSTextCheckingResult)?
      let whole = NSRange(location: 0, length: rest.length)
      for (kind, pattern) in inlinePatterns {
        if let match = pattern.firstMatch(in: rest as String, range: whole),
          best == nil || match.range.location < best!.match.range.location
        {
          best = (kind, match)
        }
      }
      guard let best else {
        out.append(.text(rest as String))
        break
      }
      let match = best.match
      if match.range.location > 0 { out.append(.text(rest.substring(to: match.range.location))) }
      func group(_ index: Int) -> String? {
        guard index < match.numberOfRanges else { return nil }
        let range = match.range(at: index)
        return range.location == NSNotFound ? nil : rest.substring(with: range)
      }
      let inner = group(1) ?? group(2) ?? ""
      switch best.kind {
      case .code: out.append(.code(inner))
      case .link: out.append(.link(href: safeHref(group(2) ?? ""), inline(group(1) ?? "")))
      case .strong: out.append(.strong(inline(inner)))
      case .em: out.append(.em(inline(inner)))
      }
      rest = rest.substring(from: match.range.location + match.range.length) as NSString
    }
    return out
  }
}
