import Foundation

/// A sentence as it is worked through: its words, and which of them have been understood.
struct AssistantSentence {
  /// As written, for a name or a note. A piece of several words ("what's") is written on the first.
  let raw: [String]
  private(set) var words: [String]
  private(set) var bare: [String]
  /// Each word as a verb of a list may have it, and as the start of a name ("للفواتير").
  private var forms: [[String]]
  private var starts: [[String]]
  /// The words for `AssistantNumbers`: a day or a time ("12/3", "5:30") is no amount.
  let counted: [String]
  /// Written with a question mark at its end.
  let marked: Bool
  private(set) var used: [Bool]

  init(_ text: String) {
    var raw: [String] = []
    var words: [String] = []
    var counted: [String] = []
    for piece in AssistantNumbers.joinDigits(text).split(whereSeparator: \.isWhitespace) {
      // Heard as a word, written as it was ("10%").
      var folded = piece == "%" || piece == "٪" ? ["percent"] : SpokenWords.tokens(String(piece))
      // "Invoices 107 & 108".
      if piece == "&", words.last?.allSatisfy(\.isNumber) == true { folded = ["and"] }
      let isDate = folded.count > 1 && folded.allSatisfy { $0.allSatisfy(\.isNumber) }
      for (index, token) in folded.enumerated() {
        raw.append(index == 0 ? Self.clean(piece) : "")
        words.append(token)
        counted.append(isDate ? "" : token)
      }
    }
    self.raw = raw
    self.words = words
    self.counted = counted
    bare = words.map(SpokenWords.bare)
    forms = words.map(Self.forms)
    starts = words.map(Self.starts)
    let end = text.trimmingCharacters(in: .whitespacesAndNewlines)
    marked = end.hasSuffix("?") || end.hasSuffix("؟")
    used = [Bool](repeating: false, count: words.count)
  }

  private static func clean(_ piece: Substring) -> String {
    piece.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?؟،؛\"“”'()#"))
  }

  // MARK: What is left

  /// The words not understood yet.
  var left: [Int] { words.indices.filter { !used[$0] } }
  var first: Int? { words.indices.first { !used[$0] } }
  var isEmpty: Bool { first == nil }

  /// Whether nothing left stands before it.
  func isFirst(_ index: Int) -> Bool { !left.contains { $0 < index } }

  func next(after index: Int) -> Int? { words.indices.first { $0 > index && !used[$0] } }

  /// The word at a place, "" beyond the ends.
  func word(_ index: Int) -> String { words.indices.contains(index) ? words[index] : "" }

  mutating func take(_ range: Range<Int>) { for index in range { used[index] = true } }
  mutating func take(_ index: Int) { used[index] = true }
  mutating func giveBack(_ range: some Sequence<Int>) { for index in range { used[index] = false } }

  // MARK: Words

  /// Whether one of a list's words is said there: "سوي" also as "سويلي" and "وسوي".
  static func matches(_ word: String, _ set: Set<String>) -> Bool { forms(word).contains { set.contains($0) } }

  private static func forms(_ word: String) -> [String] {
    var forms = [word]
    let bare = SpokenWords.bare(word)
    if bare != word { forms.append(bare) }
    guard let letter = word.unicodeScalars.first, letter.value >= 0x0600, word.count >= 4 else { return forms }
    var whole = [word]
    if "وفب".contains(word.first ?? " ") { whole.append(String(word.dropFirst())) }
    for form in whole {
      if form != word { forms.append(form) }
      for ending in Self.endings where form.hasSuffix(ending) && form.count - ending.count >= 2 {
        forms.append(String(form.dropLast(ending.count)))
      }
    }
    return forms
  }

  /// "For me", "for us", and "it" or "them", written on a verb: "سويلي", "ارسلها", "سويلهم".
  private static let endings = ["لي", "لنا", "لهم", "لها", "له", "ها", "هم", "ه"]

  /// "هالفاتورة", "هالعميل": "this", written on what it is.
  static func pointed(_ word: String) -> String? {
    // "لهالفاتورة", "بهالفاتورة": "to" or "with" written on it.
    var word = word
    if let first = word.first, "لبو".contains(first), word.dropFirst().hasPrefix("هال") { word = String(word.dropFirst()) }
    guard word.hasPrefix("هال"), word.count >= 6 else { return nil }
    return String(word.dropFirst(3))
  }

  /// The words a thing's name may start with there: without "to" or "this" on it, or "ours" ("مهامي", "فواتيرنا").
  private static func starts(_ word: String) -> [String] {
    let bare = SpokenWords.bare(word)
    var starts = SpokenWords.variants(word)
    if let rest = pointed(word) { starts.append(rest) }
    for ending in ["نا", "ي"] where bare.hasSuffix(ending) && bare.count - ending.count >= 4 {
      starts.append(String(bare.dropLast(ending.count)))
      break
    }
    return starts
  }

  func isOne(_ index: Int, of set: Set<String>) -> Bool {
    guard words.indices.contains(index), !used[index] else { return false }
    // "دورة" (a course) is not "look for him".
    return raw[index].hasSuffix("ة")
      ? set.contains(words[index]) || set.contains(bare[index]) : forms[index].contains { set.contains($0) }
  }

  /// Whether a word there is just one of these, as listed. "علي" is a name, "على" is not.
  func isOnly(_ index: Int, in set: Set<String>) -> Bool {
    set.contains(words[index]) && raw[index] != "علي"
  }

  /// "تقدر تسوي", "ممكن ترسل": after a polite word, "you do" is heard as "do".
  mutating func hearAsked(_ verbs: Set<String>) {
    guard let first, words[first].hasPrefix("ت"), !verbs.contains(words[first]) else { return }
    let rest = String(words[first].dropFirst())
    guard let verb = [rest, "ا" + rest].first(where: { Self.matches($0, verbs) }) else { return }
    words[first] = verb
    bare[first] = SpokenWords.bare(verb)
    forms[first] = Self.forms(verb)
    starts[first] = Self.starts(verb)
  }

  func has(_ set: Set<String>) -> Bool { place(of: set) != nil }

  func place(of set: Set<String>) -> Int? { words.indices.first { isOne($0, of: set) } }

  mutating func take(_ set: Set<String>) {
    for index in words.indices where isOne(index, of: set) { used[index] = true }
  }

  // MARK: Phrases

  /// Whether a phrase starts there, none of it taken. A word written without "ال" is heard with it too.
  func says(_ phrase: [String], at start: Int, attached: Bool = false) -> Bool {
    guard !phrase.isEmpty, start >= 0, start + phrase.count <= words.count else { return false }
    for (offset, word) in phrase.enumerated() {
      let index = start + offset
      if used[index] { return false }
      if words[index] == word || bare[index] == word { continue }
      if attached, offset == 0, SpokenWords.variants(words[index]).contains(word) { continue }
      return false
    }
    return true
  }

  /// The longest of these phrases said right there.
  func phrase(_ phrases: [[String]], at start: Int) -> Range<Int>? {
    phrases.first { says($0, at: start) }.map { start..<(start + $0.count) }
  }

  /// Where the first of these phrases is said, in the list's order.
  func place(of phrases: [[String]]) -> Range<Int>? {
    for phrase in phrases {
      if let start = words.indices.first(where: { says(phrase, at: $0) }) { return start..<(start + phrase.count) }
    }
    return nil
  }

  func says(_ phrases: [[String]]) -> Bool { place(of: phrases) != nil }

  @discardableResult
  mutating func take(first phrases: [[String]]) -> Bool {
    guard let range = place(of: phrases) else { return false }
    take(range)
    return true
  }

  mutating func take(all phrases: [[String]]) {
    while let range = place(of: phrases) { take(range) }
  }

  // MARK: As written

  /// Words as they were written; a possessive "'s" is no part of what to look for.
  func text(_ indices: some Sequence<Int>, plain: Bool = false) -> String {
    indices.filter { !raw[$0].isEmpty }.map { index in
      guard plain, word(index + 1) == "s", raw[index + 1].isEmpty else { return raw[index] }
      return String(raw[index].dropLast(2))
    }.joined(separator: " ").replacingOccurrences(of: " %", with: "%").replacingOccurrences(of: " ٪", with: "٪")
  }

  /// The words left, without those that say nothing at either end.
  func trimmed(_ filler: Set<String>) -> [Int] {
    var indices = left
    while let last = indices.last, isOnly(last, in: filler) || raw[last].isEmpty { indices.removeLast() }
    while let first = indices.first, isOnly(first, in: filler) || raw[first].isEmpty { indices.removeFirst() }
    return indices
  }

  // MARK: Things

  struct Named {
    let thing: AssistantWords.Thing
    let range: Range<Int>
    /// Said for several ("invoices").
    let many: Bool
  }

  /// The things said, the first first; of those that start together, the longest name.
  func things(creating: Bool = false) -> [Named] {
    var found: [Named] = []
    var start = 0
    while start < words.count {
      var best: Named?
      for each in used[start] ? [] : starts[start].flatMap({ AssistantWords.thingNames[$0] ?? [] }) {
        guard !creating || each.thing.create != nil, each.name.count > (best?.range.count ?? 0),
          isNamed(each.name, at: start, many: each.many)
        else { continue }
        best = Named(thing: each.thing, range: start..<(start + each.name.count), many: each.many)
      }
      if let best { found.append(best) }
      start = best?.range.upperBound ?? start + 1
    }
    return found
  }

  private func isNamed(_ name: [String], at start: Int, many: Bool) -> Bool {
    guard start + name.count <= words.count else { return false }
    // "Ours" only of several: "العاملي" is a name.
    if !many || name.count > 1, bare[start] != name[0], !SpokenWords.variants(words[start]).contains(name[0]),
      Self.pointed(words[start]) != name[0]
    {
      return false
    }
    return name.indices.dropFirst().allSatisfy { !used[start + $0] && bare[start + $0] == name[$0] }
  }

  /// The thing meant: the first one said, or in English the last of those said together
  /// ("customer invoice", "bank letter").
  func thing(creating: Bool = false) -> Named? {
    let all = things(creating: creating)
    guard var best = all.first else { return nil }
    for next in all.dropFirst() where next.range.lowerBound == best.range.upperBound && isEnglish(best.range.lowerBound)
    {
      guard Self.heads.contains(next.thing.page) else { break }
      best = Named(thing: next.thing, range: best.range.lowerBound..<next.range.upperBound, many: next.many)
    }
    return best
  }

  /// What is said last of several names: the thing itself, not whose it is.
  private static let heads: Set<String> = {
    let creating = AssistantWords.things.filter { thing in
      guard let kind = thing.create else { return false }
      return !AssistantWords.contacts.contains(kind)
    }
    let pages = ["/cheques", "/compliance/documents", "/payroll", "/payroll/leave", "/payroll/loans"]
    return Set(creating.map(\.page) + pages)
  }()

  private func isEnglish(_ index: Int) -> Bool { words[index].utf8.allSatisfy { $0 < 0x80 } }

  mutating func takeThings() { for each in things() { take(each.range) } }

  // MARK: What is on the screen

  /// Whether any word points at the record the person is looking at.
  var points: Bool { words.indices.contains { points(at: $0) } }

  /// "This", "them", "هالفاتورة", or "it" written on the verb ("ارسلها", "ذكرهم").
  func points(at index: Int) -> Bool {
    typealias W = AssistantWords
    let word = words[index]
    if W.pointing.contains(word) { return !W.timesAfterThis.contains(self.word(index + 1)) }
    if W.theyDid.contains(word) { return true }
    if W.pointingOne.contains(where: { $0 == [word, self.word(index + 1)] }) { return true }
    if let rest = Self.pointed(word) {
      return W.thingNames[rest] != nil || W.clientWords.contains(rest) || W.vendorWords.contains(rest)
    }
    // "دورة" and "اضافة" end as "it" does, and are no verb with one.
    guard let letter = word.unicodeScalars.first, letter.value >= 0x0600, !raw[index].hasSuffix("ة"),
      !W.pointedVerbs.contains(word), !W.pointedVerbs.contains(bare[index])
    else { return false }
    var whole = [word]
    if "وف".contains(word.first ?? " ") { whole.append(String(word.dropFirst())) }
    for form in whole {
      for ending in ["لهم", "لها", "له", "ها", "هم", "ه"] where form.hasSuffix(ending) {
        let verb = String(form.dropLast(ending.count))
        if verb.count >= 2, W.pointedVerbs.contains(verb) { return true }
      }
    }
    return false
  }
}
