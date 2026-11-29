import Foundation

/// The web's regular expressions (JavaScript, without the `u` flag), run
/// with NSRegularExpression (ICU) so that they find what JavaScript finds:
///
/// - `\s`, `\d` and `\b` are spelled out (ICU's are Unicode-wide;
///   JavaScript's `\d` and `\b` are ASCII, its `\s` a fixed list);
/// - the `i` flag is spelled out as `[aA]` for ASCII letters (ICU's folds
///   ſ to s and K to k, JavaScript's doesn't without `u`);
/// - the text is matched with each surrogate as one stand-in character
///   (U+E000, which no pattern names), so that positions, lengths and
///   counts such as `{0,20}` are UTF-16 code units, as in JavaScript.
struct AIRegex: @unchecked Sendable {
  // NSRegularExpression is immutable once made, and safe to share.
  let regex: NSRegularExpression

  init(_ pattern: String) {
    do {
      regex = try NSRegularExpression(pattern: pattern)
    } catch {
      fatalError("AI pattern does not compile: \(pattern)")
    }
  }

  /// `matchAll`: every match, left to right, as JavaScript's global flag finds them.
  func matches(_ text: AIText) -> [AIMatch] {
    regex.matches(in: text.view, range: NSRange(location: 0, length: text.units.count)).map {
      AIMatch(text.units, $0)
    }
  }

  /// `exec` from `lastIndex` `from`, seeing the whole text (for lookbehinds).
  func firstMatch(_ text: AIText, from: Int = 0) -> AIMatch? {
    guard from <= text.units.count else { return nil }
    let range = NSRange(location: from, length: text.units.count - from)
    return regex.firstMatch(in: text.view, options: [.withTransparentBounds], range: range).map {
      AIMatch(text.units, $0)
    }
  }

  // MARK: Pattern pieces

  /// JavaScript's `\s`, for inside a character class.
  static let jsSpace = #"\u0009-\u000d    -     　﻿"#

  /// `[A-Za-z0-9_]`: JavaScript's `\w`, which `\b` is about.
  static func isWordUnit(_ unit: UInt16) -> Bool {
    switch unit {
    case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x5F: true
    default: false
    }
  }

  /// A pattern fragment with each ASCII letter matched in either case (the
  /// `i` flag as JavaScript applies it without `u`).
  static func ignoringCase(_ fragment: String) -> String {
    var out = ""
    for scalar in fragment.unicodeScalars {
      let value = scalar.value
      if (0x41...0x5A).contains(value) || (0x61...0x7A).contains(value) {
        let lower = Character(Unicode.Scalar(value | 0x20)!)
        let upper = Character(Unicode.Scalar(value & ~0x20)!)
        out += "[\(lower)\(upper)]"
      } else {
        out.unicodeScalars.append(scalar)
      }
    }
    return out
  }

  /// The text as the patterns see it: each surrogate as U+E000.
  static func view(_ units: [UInt16]) -> AIText { AIText(units) }
}

/// A text to match: its UTF-16 code units, and the same with each surrogate as one stand-in.
struct AIText {
  let units: [UInt16]
  let view: String

  init(_ units: [UInt16]) {
    self.units = units
    view = String(decoding: units.map { (0xD800...0xDFFF).contains($0) ? 0xE000 : $0 }, as: UTF16.self)
  }
}

/// One match: where it and its groups are, in UTF-16 code units.
struct AIMatch {
  let units: [UInt16]
  let ranges: [Range<Int>?]

  init(_ units: [UInt16], _ result: NSTextCheckingResult) {
    self.units = units
    ranges = (0..<result.numberOfRanges).map { index in
      let range = result.range(at: index)
      return range.location == NSNotFound ? nil : range.location..<(range.location + range.length)
    }
  }

  var start: Int { ranges[0]?.lowerBound ?? 0 }
  var end: Int { ranges[0]?.upperBound ?? 0 }

  /// The code units of the match, or of a group (empty when it took no part).
  func units(_ group: Int = 0) -> ArraySlice<UInt16> {
    guard group < ranges.count, let range = ranges[group] else { return [] }
    return units[range]
  }

  func group(_ index: Int) -> String {
    String(decoding: units(index), as: UTF16.self)
  }
}
