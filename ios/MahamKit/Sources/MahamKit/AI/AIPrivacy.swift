import Foundation

/// What kind of private detail was hidden (`HiddenKind`).
public enum AIHiddenKind: String, Sendable, CaseIterable, Codable, Hashable {
  case id, iban, account, phone, email, number
}

/// One of this company's own values that is never sent (`KnownValue`, known-values.ts).
public struct AIKnownValue: Hashable, Sendable {
  public var value: String
  public var kind: AIHiddenKind

  public init(value: String, kind: AIHiddenKind) {
    self.value = value
    self.kind = kind
  }
}

/// A question cleaned before it is sent (`Scrubbed`).
public struct AIScrubbed: Equatable, Sendable {
  /// The text to send, with each private detail replaced.
  public var text: String
  /// How many of each kind were hidden (`HiddenCounts`); kinds with none are left out.
  public var hidden: [AIHiddenKind: Int]
  /// How many were hidden in all.
  public var count: Int

  public init(text: String, hidden: [AIHiddenKind: Int], count: Int) {
    self.text = text
    self.hidden = hidden
    self.count = count
  }
}

/// What the person types is cleaned before it is sent to the AI assistant
/// (src/features/ai/scrub.ts): Kuwaiti Civil IDs, passport-like numbers,
/// numbers after a word for an ID paper, IBANs of any country, phone
/// numbers, email addresses and runs of 10 or more digits become a
/// placeholder such as "[ID number hidden]", and so does any of this
/// company's never-send values (AIKnownValues), however it is written.
///
/// Arabic-Indic, Persian and full-width digits are folded to 0-9 on a copy
/// of the text of the same length; the matches are found there and
/// replaced at their place in the original, so the rest of the question is
/// sent as it was typed. Nothing here keeps or logs the text.
public enum AIPrivacy {
  /// `HIDDEN_KINDS`: in the order the note under a message names them.
  public static let hiddenKinds: [AIHiddenKind] = [.id, .iban, .account, .phone, .email, .number]

  /// `placeholder(kind, language)`: what takes each one's place, in the language of the text it is in.
  public static func placeholder(_ kind: AIHiddenKind, _ language: InterfaceLanguage) -> String {
    switch (kind, language) {
    case (.id, .en): "[ID number hidden]"
    case (.id, .ar): "[رقم هوية مخفي]"
    case (.iban, .en): "[IBAN hidden]"
    case (.iban, .ar): "[رقم آيبان مخفي]"
    case (.account, .en): "[account number hidden]"
    case (.account, .ar): "[رقم حساب مخفي]"
    case (.phone, .en): "[phone number hidden]"
    case (.phone, .ar): "[رقم هاتف مخفي]"
    case (.email, .en): "[email address hidden]"
    case (.email, .ar): "[بريد إلكتروني مخفي]"
    case (.number, .en): "[number hidden]"
    case (.number, .ar): "[رقم مخفي]"
    }
  }

  /// `foldValue(value)`: a value as it is compared: digits folded, no
  /// spaces, marks, dashes, dots, commas, slashes or underscores, letters in capitals.
  public static func foldValue(_ value: String) -> String {
    let folded = String(decoding: foldText(Array(value.utf16)), as: UTF16.self)
    var out = String.UnicodeScalarView()
    for scalar in folded.unicodeScalars {
      if scalar.value <= 0xFFFF, isSeparator(UInt16(scalar.value)) { continue }
      let upper = String(scalar).uppercased()
      if upper.utf16.count == 1 { out.append(contentsOf: upper.unicodeScalars) } else { out.append(scalar) }
    }
    return String(out)
  }

  /// `scrubText(text, known)`: the text with every private detail replaced
  /// by a placeholder, and what was hidden. `known` are this company's
  /// never-send values on this device; `language` is the interface's, for
  /// placeholders in a text with as many Arabic letters as Latin ones.
  public static func scrubText(
    _ text: String, known: [AIKnownValue] = [], language: InterfaceLanguage = .en
  ) -> AIScrubbed {
    let original = Array(text.utf16)
    let folded = foldText(original)
    var ranges = findPrivate(folded, known, lastCheck: false)
    if ranges.isEmpty { return AIScrubbed(text: text, hidden: [:], count: 0) }
    ranges.sort { $0.start < $1.start }

    var rest: [UInt16] = []
    var from = 0
    for range in ranges {
      rest += original[from..<range.start]
      rest.append(0x20)
      from = range.end
    }
    rest += original[from...]
    let inText = languageOf(rest) ?? language

    var hidden: [AIHiddenKind: Int] = [:]
    var out: [UInt16] = []
    from = 0
    for range in ranges {
      out += original[from..<range.start]
      out += placeholder(range.kind, inText).utf16
      from = range.end
      hidden[range.kind, default: 0] += 1
    }
    out += original[from...]
    return AIScrubbed(text: String(decoding: out, as: UTF16.self), hidden: hidden, count: ranges.count)
  }

  /// `holdsPrivate(text, known)`: the last check before a question leaves
  /// the device (AIChat.requestBody): whether a text still holds one of the
  /// company's own values, or a Civil ID or an IBAN that passes its check,
  /// in any digit form. It hides nothing.
  public static func holdsPrivate(_ text: String, known: [AIKnownValue] = []) -> Bool {
    !findPrivate(foldText(Array(text.utf16)), known, lastCheck: true).isEmpty
  }

  // MARK: Folding

  /// `foldText`: digits in 0-9 (normalizeDigits) and full-width letters and
  /// signs in their usual form, one code unit for one.
  static func foldText(_ units: [UInt16]) -> [UInt16] {
    units.map { unit in
      switch unit {
      case 0x0660...0x0669: unit - 0x0660 + 0x30
      case 0x06F0...0x06F9: unit - 0x06F0 + 0x30
      case 0x066B: 0x2E
      case 0x066C, 0x060C: 0x2C
      case 0xFF01...0xFF5E: unit - 0xFEE0
      default: unit
      }
    }
  }

  /// `MARKS`: the invisible marks of right-to-left text, soft hyphens and zero-width spaces.
  static func isMark(_ unit: UInt16) -> Bool {
    switch unit {
    case 0x00AD, 0x061C, 0x200B...0x200F, 0x202A...0x202E, 0x2060, 0x2066...0x2069, 0xFEFF: true
    default: false
    }
  }

  /// `DASH`: a dash of any length, and the minus sign.
  static func isDash(_ unit: UInt16) -> Bool {
    unit == 0x2D || (0x2010...0x2015).contains(unit) || unit == 0x2212
  }

  /// `GAP`: any space (JavaScript's `\s`) or invisible mark.
  static func isGap(_ unit: UInt16) -> Bool {
    guard let scalar = Unicode.Scalar(unit) else { return false }
    return WebJS.isSpace(scalar) || isMark(unit)
  }

  /// `SEPARATOR`: left out when values are compared: spaces, marks, dashes, and . , / _.
  static func isSeparator(_ unit: UInt16) -> Bool {
    isGap(unit) || isDash(unit) || unit == 0x2E || unit == 0x2C || unit == 0x2F || unit == 0x5F
  }

  static func isAlnum(_ unit: UInt16?) -> Bool {
    guard let unit else { return false }
    return (0x30...0x39).contains(unit) || (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit)
  }

  static func isDigit(_ unit: UInt16?) -> Bool {
    guard let unit else { return false }
    return (0x30...0x39).contains(unit)
  }

  /// `NUMBER_JOINER`: what carries a number on: 1,234.500, 22/10, 10:30.
  static func isNumberJoiner(_ unit: UInt16?) -> Bool {
    unit == 0x2E || unit == 0x2C || unit == 0x2F || unit == 0x3A
  }

  // MARK: Finding

  struct Found: Equatable {
    var start: Int
    var end: Int
    var kind: AIHiddenKind
  }

  /// `partOfLonger`: whether what was found at start..<end runs on from, or
  /// into, a longer number or word.
  static func partOfLonger(_ text: [UInt16], _ start: Int, _ end: Int) -> Bool {
    func at(_ index: Int) -> UInt16? { text.indices.contains(index) ? text[index] : nil }
    if isAlnum(at(start - 1)) || isAlnum(at(end)) { return true }
    if isNumberJoiner(at(start - 1)) && isDigit(at(start - 2)) { return true }
    return isNumberJoiner(at(end)) && isDigit(at(end + 1))
  }

  /// `prepare(known)`: the known values as they are compared, longest first, each once.
  static func prepare(_ known: [AIKnownValue]) -> [(value: [UInt16], kind: AIHiddenKind)] {
    // Keyed by code units, as a JavaScript Map is (Swift's String equality
    // would take é and e + ́ for one).
    var seen: [[UInt16]: AIHiddenKind] = [:]
    var order: [[UInt16]] = []
    for item in known {
      let folded = Array(foldValue(item.value).utf16)
      if folded.count < minKnownLength || seen[folded] != nil { continue }
      seen[folded] = item.kind
      order.append(folded)
    }
    // A stable sort, as Array.prototype.sort.
    return order.enumerated()
      .sorted { a, b in
        a.element.count == b.element.count ? a.offset < b.offset : a.element.count > b.element.count
      }
      .map { ($0.element, seen[$0.element]!) }
  }

  /// `MIN_KNOWN_LENGTH`: values shorter than this are too common to hide wherever they appear.
  static let minKnownLength = 5
  /// `MIN_ID_WORD_DIGITS`.
  static let minIdWordDigits = 5

  /// `languageOf(text)`: the script most of its letters are in; nil when as
  /// many are Arabic as Latin (the interface's language then).
  static func languageOf(_ text: [UInt16]) -> InterfaceLanguage? {
    var arabic = 0
    var latin = 0
    for unit in text {
      switch unit {
      case 0x0621...0x064A, 0x066E...0x06D3, 0x06FA...0x06FF: arabic += 1
      case 0x41...0x5A, 0x61...0x7A: latin += 1
      default: break
      }
    }
    if arabic == latin { return nil }
    return arabic > latin ? .ar : .en
  }

  /// `findPrivate(folded, known, {lastCheck})`: where the private details in
  /// a folded text are, in the order the rules take them (the first to find
  /// a place keeps it). `lastCheck` runs only the company's own values, and
  /// Civil IDs and IBANs that pass their checks.
  static func findPrivate(_ folded: [UInt16], _ known: [AIKnownValue], lastCheck: Bool) -> [Found] {
    var ranges: [Found] = []
    func take(_ start: Int, _ end: Int, _ kind: AIHiddenKind) {
      if end <= start { return }
      if ranges.contains(where: { start < $0.end && $0.start < end }) { return }
      ranges.append(Found(start: start, end: end, kind: kind))
    }
    let text = AIText(folded)

    if !lastCheck {
      for m in Pattern.email.matches(text) { take(m.start, m.end, .email) }
    }

    // This company's own values, however they are spaced or written.
    let values = prepare(known)
    if !values.isEmpty {
      var compact: [UInt16] = []
      var at: [Int] = []
      for (i, unit) in folded.enumerated() {
        if (0xD800...0xDFFF).contains(unit) {
          // As JavaScript reads `folded[i]`: half of a pair, kept as it is.
          compact.append(unit)
          at.append(i)
          continue
        }
        if isSeparator(unit) { continue }
        let upper = Array(String(decoding: [unit], as: UTF16.self).uppercased().utf16)
        compact.append(upper.count == 1 ? upper[0] : unit)
        at.append(i)
      }
      for (value, kind) in values {
        var from = indexOf(value, in: compact, from: 0)
        while let found = from {
          let start = at[found]
          let end = at[found + value.count - 1] + 1
          // A whole value, not the middle of a longer number or word.
          if !partOfLonger(folded, start, end) { take(start, end, kind) }
          from = indexOf(value, in: compact, from: found + 1)
        }
      }
    }

    // IBANs: the longest start of each candidate that is one (it may run into the next word).
    var next = 0
    while let m = Pattern.ibanCandidate.firstMatch(text, from: next) {
      let start = m.start
      let candidate = Array(m.units())
      var taken = 0
      var length = candidate.count
      while length > 0 {
        defer { length -= 1 }
        if !isAlnum(candidate[length - 1]) { continue }
        let iban = Kuwait.compactIban(
          String(decoding: candidate[0..<length].filter { !isGap($0) && !isDash($0) }, as: UTF16.self))
        if iban.utf16.count < 14 { break }
        if Kuwait.isValidIban(iban) || (!lastCheck && isKuwaitIbanShape(iban)) {
          take(start, start + length, .iban)
          taken = length
          break
        }
      }
      next = start + max(taken, 1)
    }

    for m in Pattern.civilId.matches(text) {
      let digits = String(decoding: m.units().filter { isDigit($0) }, as: UTF16.self)
      if Kuwait.isValidCivilId(digits) { take(m.start, m.end, .id) }
    }
    if lastCheck { return ranges }

    for m in Pattern.passport.matches(text) { take(m.start, m.end, .id) }
    for m in Pattern.phoneInternational.matches(text) { take(m.start, m.end, .phone) }
    for m in Pattern.phoneWord.matches(text) {
      if let group = m.ranges[1] { take(m.end - group.count, m.end, .phone) }
    }
    for m in Pattern.idWord.matches(text) {
      guard let group = m.ranges[1] else { continue }
      if m.units(1).filter({ isDigit($0) }).count < minIdWordDigits { continue }
      take(m.end - group.count, m.end, .id)
    }
    for m in Pattern.phoneKuwait.matches(text) { take(m.start, m.end, .phone) }
    for m in Pattern.longRun.matches(text) { take(m.start, m.end, .number) }
    for m in Pattern.longGrouped.matches(text) {
      if m.units().filter({ isDigit($0) }).count >= 10 { take(m.start, m.end, .number) }
    }
    return ranges
  }

  /// `KUWAIT_IBAN`: `^KW\d{2}[A-Z0-9]{26}$`, a Kuwaiti IBAN even with a mistake in its check digits.
  static func isKuwaitIbanShape(_ iban: String) -> Bool {
    let units = Array(iban.utf16)
    guard units.count == 30, units[0] == 0x4B, units[1] == 0x57, isDigit(units[2]), isDigit(units[3]) else {
      return false
    }
    return units[4...].allSatisfy { isDigit($0) || (0x41...0x5A).contains($0) }
  }

  /// `String.prototype.indexOf` on code units.
  static func indexOf(_ needle: [UInt16], in haystack: [UInt16], from: Int) -> Int? {
    guard !needle.isEmpty, haystack.count >= needle.count, from <= haystack.count - needle.count else { return nil }
    var start = max(from, 0)
    while start <= haystack.count - needle.count {
      if haystack[start] == needle[0], haystack[start..<(start + needle.count)].elementsEqual(needle) { return start }
      start += 1
    }
    return nil
  }

  // MARK: The patterns

  /// The patterns of scrub.ts, as AIRegex spells them.
  enum Pattern {
    static let marks = #"­؜​-‏‪-‮⁠⁦-⁩﻿"#
    /// `GAP`
    static let gap = "[" + AIRegex.jsSpace + marks + "]"
    /// `LINE_GAP`: a space or an invisible mark on the same line.
    static let lineGap = #"[\u0009\u000b\u000c    -   　"# + marks + "]"
    /// `DASH`
    static let dash = #"[\-‐-―−]"#
    /// `\d`
    static let d = "[0-9]"
    /// `LINE_SEP`: between two groups of a number on one line.
    static let lineSep = "(?:\(lineGap){1,3}(?:\(dash)\(lineGap){0,3})?|\(dash)\(lineGap){0,3})"
    /// `ID_SEP`: between two digits of an ID number.
    static let idSep = "(?:\(gap){0,3}(?:\(dash)\(gap){0,3})?|[.,/_])"
    /// `ALONE_BEFORE` and `ALONE_AFTER`.
    static let aloneBefore = "(?<![A-Za-z0-9]|[A-Za-z0-9][/\\-]|\(d)\(lineGap))"
    static let aloneAfter = "(?![A-Za-z0-9]|[/\\-][A-Za-z0-9]|(?:\(lineGap)|-)\(d))"
    /// `\b` before a word that starts with a letter.
    static let wordStart = "(?<![A-Za-z0-9_])"
    /// `\b` after a word that ends with a letter.
    static let wordEnd = "(?![A-Za-z0-9_])"

    /// `EMAIL`
    static let email = AIRegex(#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}"#)

    /// `IBAN_CANDIDATE`: two letters and two digits, then letters and digits, maybe in groups.
    static let ibanCandidate = AIRegex(
      "[A-Za-z]{2}\(d){2}(?:(?:\(gap){1,3}|\(gap){0,2}\(dash)\(gap){0,2})?[A-Za-z0-9]){8,34}")

    /// `CIVIL_ID`: 12 digits, maybe in groups, not part of a longer number.
    static let civilId = AIRegex("(?<!\(d)\(idSep))\(d)(?:\(idSep)\(d)){11}(?!\(idSep)\(d))")

    /// `PASSPORT`: one or two letters and 6 to 9 digits, maybe a letter after.
    static let passport = AIRegex("(?<![A-Za-z0-9])[A-Za-z]{1,2}\(d){6,9}[A-Za-z]?(?![A-Za-z0-9])")

    /// `arabicWord(word)`: an Arabic word with or without its short vowels and
    /// a stretching line, alef with or without hamza, final ة or ه, ي or ى.
    static func arabicWord(_ word: String) -> String {
      var out = ""
      for scalar in word.unicodeScalars {
        if scalar == " " {
          out += "[" + AIRegex.jsSpace + "]*"
          continue
        }
        switch scalar {
        case "ا": out += "[اأإآ]"
        case "ة": out += "[ةه]"
        case "ي": out += "[يى]"
        default: out.unicodeScalars.append(scalar)
        }
        out += #"[ً-ٰٟـ]*"#
      }
      return out
    }

    /// `ID_WORD`: a number after a word for an ID paper, in English or Arabic (the group).
    static let idWord: AIRegex = {
      let ci = AIRegex.ignoringCase
      let english = [
        ci("passports?"), ci("residency"), ci("iqama"), ci("work") + lineGap + "*" + ci("permit"),
        ci("civil") + lineGap + "*" + ci("(?:id|card|no|number)"),
        ci("central") + lineGap + "*" + ci("(?:card|agency)"), ci("pifss"),
        ci("social") + lineGap + "*" + ci("security"),
      ].joined(separator: "|")
      let arabic = [
        "جواز", "اقامة", "اذن عمل", "اذن العمل", "تصريح عمل", "التامينات", "الرقم المدني", "رقم مدني",
        "رقمي المدني", "المدنية", "هوية",
      ].map(arabicWord).joined(separator: "|")
      return AIRegex(
        "(?:\(wordStart)(?:\(english))|\(arabic))(?:[^0-9\\n]{0,20}?[^A-Za-z0-9\\n])?"
          + "([A-Za-z]{0,2}\(d)(?:\(gap){0,2}\(d))*[A-Za-z]?)(?![A-Za-z0-9]|[.,/:\\-]\(d))")
    }()

    /// `PHONE_INTERNATIONAL`: with a country code.
    static let phoneInternational = AIRegex(
      "(?<![A-Za-z0-9+])(?:\\+|00)[1-9]\(d){0,2}(?:(?:\(lineGap)|[.\\-])?\(d)){6,12}(?![\\u0020\\-]?\(d))")

    /// `PHONE_KUWAIT`: a Kuwaiti number in two groups of four.
    static let phoneKuwait = AIRegex("\(aloneBefore)[24569]\(d){3}(?:\(lineGap)|-)\(d){4}\(aloneAfter)")

    /// `PHONE_WORD`: a number after a word for a phone, in English or Arabic (the group).
    static let phoneWord: AIRegex = {
      let english = AIRegex.ignoringCase("(?:tel|telephone|phone|mobile|mob|cell|whatsapp|call)")
      let arabic = "هاتف|تلفون|تليفون|موبايل|جوال|نقال|واتساب|واتس"
      return AIRegex(
        "(?:\(wordStart)\(english)\(wordEnd)|\(arabic))[^0-9\\n]{0,15}?"
          + "(\\+?\(d)(?:(?:\(lineGap)|-)?\(d)){6,14})(?![\\u0020\\-]?\(d))")
    }()

    /// `LONG_RUN`: 10 or more digits in a row.
    static let longRun = AIRegex("(?<!\(d))\(d){10,}(?!\(d))")

    /// `LONG_GROUPED`: groups of 3 or more digits on one line (counted by the caller).
    static let longGrouped = AIRegex("\(aloneBefore)\(d){3,}(?:\(lineSep)\(d){3,})+(?!\(d))")
  }
}
