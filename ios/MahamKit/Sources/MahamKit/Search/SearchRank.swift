import Foundation

// The search's matching and ordering, ported from the web's
// `src/features/search/rank.ts`: each entry's text is normalised once
// (`SearchEntry.init`, `makeEntry`), so a keystroke only compares bytes;
// names count most, a whole query that starts a name wins, numbers are
// found with or without their dashes, and amounts as typed.

/// What a search result is (`SearchKind`), in the web's words.
public enum SearchKind: String, Sendable, CaseIterable {
  case page, action, client, vendor, item, employee
  /// An employee of another company (the search across companies).
  case elsewhere
  case document
  /// A paper of the documents register, stored or on an employee's record (the document finder).
  case paper
  /// A stored file (the document finder).
  case file
  case recent
}

/// One thing search can find. `names`, `terms`, `compact` and `amounts` are
/// already normalised.
public struct SearchEntry: Sendable, Identifiable, Equatable {
  /// Unique, e.g. "contact:<id>".
  public let key: String
  public let kind: SearchKind
  /// Shown in the list, in the interface language.
  public let title: String
  public let subtitle: String?
  /// The amount shown at the end of the row (`amount`), written in the
  /// company's way when it is shown: only the rows on screen are formatted.
  public let amount: SearchAmount?
  /// The web address it opens.
  public let to: String
  /// The company `to` is a page of, when it is not the open one.
  public let companyId: String?
  /// Names in every language: the best matches.
  public let names: [String]
  /// Numbers, emails, phones, the customer on a document.
  public let terms: [String]
  /// Numbers without separators, for "inv20260001".
  public let compact: [String]
  /// Amounts as plain decimals ("1250.750").
  public let amounts: [String]
  /// A small tie-breaker: recent documents and common pages come first.
  public let boost: Double

  public var id: String { key }

  /// `makeEntry(input)`: the text normalised once. Blank values are dropped
  /// and each value is kept once; `numbers` are searched as terms and
  /// without their separators; `amounts` are written with `precision`
  /// decimals (3 when not given), as `toFixed` writes them.
  public init(
    key: String, kind: SearchKind, title: String, subtitle: String? = nil, amount: SearchAmount? = nil, to: String,
    companyId: String? = nil, names: [String?], terms: [String?] = [], numbers: [String?] = [],
    amounts: [Double] = [], precision: Int? = nil, boost: Double = 0
  ) {
    self.init(
      key: key, kind: kind, title: title, subtitle: subtitle, amount: amount, to: to, companyId: companyId,
      names: names, terms: terms, numbers: numbers, amounts: amounts, precision: precision, boost: boost,
      folding: SearchFolding())
  }

  /// `makeEntry`, with the text folded through `folding` (shared by the
  /// entries of one company, whose names come back on every document).
  init(
    key: String, kind: SearchKind, title: String, subtitle: String? = nil, amount: SearchAmount? = nil, to: String,
    companyId: String? = nil, names: [String?], terms: [String?] = [], numbers: [String?] = [],
    amounts: [Double] = [], precision: Int? = nil, boost: Double = 0, folding: SearchFolding
  ) {
    let numbers = numbers.compactMap { $0 }.filter { !Self.isBlank($0) }
    self.key = key
    self.kind = kind
    self.title = title
    self.subtitle = subtitle
    self.amount = amount
    self.to = to
    self.companyId = companyId?.isEmpty == false ? companyId : nil
    self.names = Self.clean(names, folding)
    self.terms = Self.clean(terms + numbers.map { Optional($0) }, folding)
    self.compact = Self.unique(numbers.map(folding.compact).filter { !$0.isEmpty })
    self.amounts = amounts.map { SearchRank.toFixed($0, precision ?? 3) }
    self.boost = boost
  }

  /// An entry with only what is shown: one opened before, kept as it was.
  public init(key: String, kind: SearchKind, title: String, subtitle: String?, to: String) {
    self.init(key: key, kind: kind, title: title, subtitle: subtitle, to: to, names: [])
  }

  /// The values that aren't blank, normalised, each once, none empty.
  private static func clean(_ list: [String?], _ folding: SearchFolding) -> [String] {
    var out: [String] = []
    out.reserveCapacity(list.count)
    for case let value? in list where !isBlank(value) {
      let folded = folding.normalize(value)
      if !folded.isEmpty, !out.contains(folded) { out.append(folded) }
    }
    return out
  }

  /// `!s?.trim()`, without making a new string.
  static func isBlank(_ text: String) -> Bool {
    text.utf8.allSatisfy { $0 == 0x20 } || text.unicodeScalars.allSatisfy(JSText.isWhitespace)
  }

  /// Each value once, in order (a few values: no set needed).
  private static func unique(_ list: [String]) -> [String] {
    var out: [String] = []
    out.reserveCapacity(list.count)
    for value in list where !out.contains(value) { out.append(value) }
    return out
  }
}

/// An amount and its currency (nil: the company's), shown at the end of a row.
public struct SearchAmount: Sendable, Equatable {
  public let value: Double
  public let currency: String?

  public init(_ value: Double, _ currency: String? = nil) {
    self.value = value
    self.currency = currency?.isEmpty == false ? currency : nil
  }
}

/// Normalised text remembered while one company's entries are built: a
/// customer's name is folded once, not once per document.
final class SearchFolding {
  private var normalized: [String: String] = [:]
  private var compacted: [String: String] = [:]

  func normalize(_ text: String) -> String {
    if let known = normalized[text] { return known }
    let folded = SearchNormalize.normalize(text)
    normalized[text] = folded
    return folded
  }

  func compact(_ text: String) -> String {
    if let known = compacted[text] { return known }
    let folded = SearchNormalize.compact(text)
    compacted[text] = folded
    return folded
  }
}

/// What was typed, read once (`prepareQuery`).
public struct SearchQuery: Sendable, Equatable {
  public let text: String
  public let tokens: [String]
  public let compact: String
  public let amount: String?

  public init(_ raw: String) {
    text = SearchNormalize.normalize(raw)
    tokens = text.split(separator: " ").map(String.init)
    compact = SearchNormalize.compact(raw)
    amount = SearchNormalize.amount(raw)
  }

  /// Nothing to look for.
  public var isEmpty: Bool { text.isEmpty && compact.isEmpty }
}

public enum SearchRank {
  /// The most results a search gives (the web's palette shows 50).
  public static let limit = 50

  /// How well an entry matches; 0 when it doesn't (`scoreEntry`).
  public static func score(_ entry: SearchEntry, _ query: SearchQuery) -> Double {
    score(entry, Prepared(query))
  }

  /// The best matches, at most `limit`, best first; equal ones by title
  /// (`searchEntries`).
  public static func search(_ entries: [SearchEntry], _ raw: String, limit: Int = SearchRank.limit) -> [SearchEntry] {
    search([entries], raw, limit: limit)
  }

  /// `searchEntries` over several lists taken as one, in their order (the
  /// pages and actions, the records, other companies' employees), without
  /// joining them into a new list first.
  public static func search(_ lists: [[SearchEntry]], _ raw: String, limit: Int = SearchRank.limit) -> [SearchEntry] {
    let query = SearchQuery(raw)
    if query.isEmpty || limit <= 0 { return [] }
    let prepared = Prepared(query)
    // Where each entry is: its list, its place in it, and its place overall (for ties).
    var scored: [(list: Int, index: Int, order: Int, score: Double)] = []
    var order = 0
    for (list, entries) in lists.enumerated() {
      for (index, entry) in entries.enumerated() {
        let score = score(entry, prepared)
        if score > 0 { scored.append((list, index, order, score)) }
        order += 1
      }
    }
    guard !scored.isEmpty else { return [] }
    // By score first (cheap); then only the entries that can still make the
    // list (those tied with the last one included) are ordered by title.
    scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
    let cut = scored[min(limit, scored.count) - 1].score
    var top = Array(scored.prefix { $0.score >= cut })
    top.sort { a, b in
      if a.score != b.score { return a.score > b.score }
      let titles = compareTitles(lists[a.list][a.index].title, lists[b.list][b.index].title)
      return titles != .orderedSame ? titles == .orderedAscending : a.order < b.order
    }
    return top.prefix(limit).map { lists[$0.list][$0.index] }
  }

  /// 0 to 1 by date, so a later document wins a tie without beating a
  /// better match (`recency`).
  public static func recency(_ date: String?) -> Double {
    guard let date, let days = epochDays(date) else { return 0 }
    return min(1, max(0, (days - 10_000) / 20_000))
  }

  /// `amount.toFixed(digits)`: rounded half away from zero on the exact value.
  public static func toFixed(_ value: Double, _ digits: Int) -> String {
    guard value.isFinite else { return value.isNaN ? "NaN" : (value < 0 ? "-Infinity" : "Infinity") }
    let digits = max(0, min(digits, 20))
    let negative = value < 0
    let magnitude = abs(value)
    var text = printf(magnitude, digits)
    // printf rounds an exact half to even; JavaScript rounds it up. Only a
    // value that looks like a half is written out in full to be sure.
    let scaled = magnitude * pow(10, Double(digits))
    if scaled.truncatingRemainder(dividingBy: 1) == 0.5 {
      let longer = printf(magnitude, digits + 30)
      let tail = longer.utf8.suffix(30)
      if tail.first == UInt8(ascii: "5"), tail.dropFirst().allSatisfy({ $0 == UInt8(ascii: "0") }) {
        text = addOne(String(longer.dropLast(30)))
      }
    }
    return negative ? "-" + text : text
  }

  // MARK: Matching

  /// The query as bytes, ready for every entry.
  struct Prepared {
    let query: SearchQuery
    let text: [UInt8]
    let tokens: [[UInt8]]
    let compact: [UInt8]
    let compactLength: Int
    let wanted: Double?

    init(_ query: SearchQuery) {
      self.query = query
      text = Array(query.text.utf8)
      tokens = query.tokens.map { Array($0.utf8) }
      compact = Array(query.compact.utf8)
      compactLength = query.compact.utf16.count
      wanted = query.amount.flatMap(Double.init)
    }
  }

  static func score(_ entry: SearchEntry, _ q: Prepared) -> Double {
    if q.query.isEmpty { return 0 }
    var score: Double = 0

    // The whole query against a name: "al noor" finds "Al Noor Trading" first.
    let whole = best(entry.names, q.text)
    if whole == 4 {
      score = 1000
    } else if whole == 3 {
      score = 800
    }

    // Every word must match a name or another field.
    if score == 0, !q.tokens.isEmpty {
      var sum: Double = 0
      for token in q.tokens {
        let name = best(entry.names, token)
        let term = name == 4 ? 0 : best(entry.terms, token)
        if name == 0 && term == 0 {
          sum = 0
          break
        }
        sum += Double(max(name * 100, term * 60))
      }
      score = sum / Double(q.tokens.count)
    }

    // Numbers typed with or without their dashes.
    if q.compactLength >= 2, !entry.compact.isEmpty {
      for field in entry.compact {
        SearchBytes.with(field) { bytes in
          if bytes.count == q.compact.count, bytes.elementsEqual(q.compact) {
            score = max(score, 950)
          } else if bytes.count >= q.compact.count, bytes.suffix(q.compact.count).elementsEqual(q.compact) {
            score = max(score, 650)
          } else if SearchBytes.index(of: q.compact, in: bytes) != nil {
            score = max(score, 450)
          }
        }
      }
    }

    // Amounts: "1250.75" finds a KD 1,250.750 invoice.
    if let amount = q.query.amount, let wanted = q.wanted, !entry.amounts.isEmpty {
      for written in entry.amounts {
        if Double(written) == wanted {
          score = max(score, 700)
        } else if written.hasPrefix(amount) {
          score = max(score, 350)
        }
      }
    }

    return score > 0 ? score + entry.boost : 0
  }

  /// 4 exact, 3 starts with, 2 a word starts with, 1 contains, 0 no match.
  static func quality(_ field: UnsafeBufferPointer<UInt8>, _ token: [UInt8]) -> Int {
    let n = token.count
    if field.count == n, field.elementsEqual(token) { return 4 }
    if field.count >= n, field.prefix(n).elementsEqual(token) { return 3 }
    guard let at = SearchBytes.index(of: token, in: field) else { return 0 }
    // `/[\s.@+-]/` before it (normalised text has no other white space).
    switch field[at - 1] {
    case 0x20, 0x2E, 0x40, 0x2B, 0x2D: return 2
    default: return 1
    }
  }

  static func best(_ fields: [String], _ token: [UInt8]) -> Int {
    var top = 0
    for field in fields {
      let q = SearchBytes.with(field) { quality($0, token) }
      if q > top { top = q }
      if top == 4 { break }
    }
    return top
  }

  // MARK: Helpers

  /// `a.localeCompare(b)`.
  static func compareTitles(_ a: String, _ b: String) -> ComparisonResult {
    a.compare(b, options: [], range: nil, locale: Locale.current)
  }

  /// Days since 1970-01-01 of "2026-11-30" (or the date of a timestamp), as `Date.parse(d) / 86_400_000`.
  static func epochDays(_ date: String) -> Double? {
    let bytes = Array(date.utf8.prefix(10))
    guard bytes.count == 10, bytes[4] == 0x2D, bytes[7] == 0x2D else { return nil }
    func number(_ range: Range<Int>) -> Int? {
      var value = 0
      for i in range {
        guard bytes[i] >= 0x30, bytes[i] <= 0x39 else { return nil }
        value = value * 10 + Int(bytes[i] - 0x30)
      }
      return value
    }
    guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10), (1...12).contains(month),
      (1...31).contains(day)
    else { return nil }
    // Days from civil (proleptic Gregorian).
    let y = month <= 2 ? year - 1 : year
    let era = (y >= 0 ? y : y - 399) / 400
    let yoe = y - era * 400
    let mp = (month + 9) % 12
    let doy = (153 * mp + 2) / 5 + day - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return Double(era * 146_097 + doe - 719_468)
  }

  /// `%.<digits>f` of a finite, non-negative value (digits ≤ 50).
  private static func printf(_ value: Double, _ digits: Int) -> String {
    // 309 digits before the point at most, then the point and the decimals.
    withUnsafeTemporaryAllocation(of: CChar.self, capacity: 400) { buffer -> String in
      guard let base = buffer.baseAddress,
        withVaList([Int32(digits), value], { vsnprintf(base, buffer.count, "%.*f", $0) }) > 0
      else { return String(format: "%.\(digits)f", value) }
      return String(cString: base)
    }
  }

  /// "0.062" → "0.063", "2." → "3", "9.99" → "10.00": one more in the last digit.
  private static func addOne(_ text: String) -> String {
    var digits = Array(text.utf8)
    if digits.last == UInt8(ascii: ".") { digits.removeLast() }
    var index = digits.count - 1
    while index >= 0 {
      if digits[index] == UInt8(ascii: ".") {
        index -= 1
        continue
      }
      if digits[index] == UInt8(ascii: "9") {
        digits[index] = UInt8(ascii: "0")
        index -= 1
      } else {
        digits[index] += 1
        return String(decoding: digits, as: UTF8.self)
      }
    }
    return "1" + String(decoding: digits, as: UTF8.self)
  }
}
