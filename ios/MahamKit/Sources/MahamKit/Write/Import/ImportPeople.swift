import Foundation

/// How an employees file's values are read: nationalities
/// (src/lib/hr/nationalities.ts), job titles (src/lib/hr/job-titles.ts)
/// and the cells of src/db/import-employees.ts (`employeeNumberKey`,
/// `readGender`, `readBloodGroup`, `readPhone`).
public enum ImportPeople {
  // MARK: Nationalities

  /// `nationalityKey(text)`: compared as column names are.
  public static func nationalityKey(_ text: String) -> String { ImportColumns.normalizeHeader(text) }

  private static func hasArabic(_ text: String) -> Bool {
    text.unicodeScalars.contains { $0.value >= 0x0600 && $0.value <= 0x06FF }
  }

  /// `arabicForms(key)`: an Arabic adjective with or without the article, and the feminine.
  private static func arabicForms(_ key: String) -> [String] {
    if !hasArabic(key) { return [key] }
    let bare = key.hasPrefix("ال") ? String(key.unicodeScalars.dropFirst(2)) : key
    var forms = [key, bare]
    if bare.unicodeScalars.last == "\u{064A}" { forms.append(bare + "ه") }
    return forms
  }

  /// The names and adjectives of every nationality (`table()`), the first one given winning.
  private static let lookup: [String: String] = {
    var table: [String: String] = [:]
    func add(_ name: String, _ code: String) {
      for form in arabicForms(nationalityKey(name)) where !form.isEmpty && table[form] == nil { table[form] = code }
    }
    for n in nationalities {
      for name in n.names { add(name, n.code) }
      add(n.alpha3, n.code)
    }
    for locale in ["en", "ar"] {
      for option in Geo.countryOptions(locale: locale) {
        add(option.label, option.value)
        // "Myanmar (Burma)" and similar are also written without the brackets.
        let plain = withoutBrackets(option.label)
        if plain != option.label { add(plain, option.value) }
      }
    }
    return table
  }()

  /// `label.replace(/\s*\(.*\)\s*/, '')`.
  private static func withoutBrackets(_ text: String) -> String {
    let s = Array(text.unicodeScalars)
    guard let open = s.firstIndex(of: "("),
      let close = s.indices.last(where: { $0 > open && s[$0] == ")" && !s[open..<$0].contains("\n") })
    else { return text }
    var start = open
    while start > 0 && WebJS.isSpace(s[start - 1]) { start -= 1 }
    var end = close + 1
    while end < s.count && WebJS.isSpace(s[end]) { end += 1 }
    return String(String.UnicodeScalarView(s[..<start] + s[end...]))
  }

  /// `/\b(word)\b/` of a regular expression (word characters are ASCII).
  private static func hasWord(_ key: String, _ word: String) -> Bool {
    let s = Array(key.unicodeScalars)
    let w = Array(word.unicodeScalars)
    guard s.count >= w.count else { return false }
    for start in 0...(s.count - w.count) where Array(s[start..<(start + w.count)]) == w {
      let before = start == 0 || !WebJS.isWordCharacter(s[start - 1])
      let after = start + w.count == s.count || !WebJS.isWordCharacter(s[start + w.count])
      if before && after { return true }
    }
    return false
  }

  /// `NO_COUNTRY`: stateless residents and "non-Kuwaiti" have no country.
  private static func noCountry(_ key: String) -> Bool {
    ["bedoon", "bidoon", "bidun", "stateless", "non kuwaiti", "non"].contains { hasWord(key, $0) }
      || ImportColumns.contains(key, "بدون") || ImportColumns.contains(key, "غير")
  }

  /// `isStatelessText(text)`: Bedoon, stateless, بدون, غير محدد الجنسية (never a bare غير محدد).
  public static func isStatelessText(_ text: String) -> Bool {
    let key = nationalityKey(text)
    if ["bedoon", "bidoon", "bidun", "stateless"].contains(where: { hasWord(key, $0) }) { return true }
    if ImportColumns.contains(key, "بدون") { return true }
    return ["غير محدد جنسيه", "غير محدد الجنسيه", "غير محددي جنسيه", "غير محددي الجنسيه"].contains {
      ImportColumns.contains(key, $0)
    }
  }

  /// `nationalityCode(text)`: the ISO code of a nationality or country
  /// written in English or Arabic, or nil when it isn't recognised.
  public static func nationalityCode(_ text: String) -> String? {
    let value = WebJS.trim(text)
    if value.isEmpty { return nil }
    let letters = Array(value.unicodeScalars)
    if letters.count == 2, letters.allSatisfy({ ($0.value | 0x20) >= 0x61 && ($0.value | 0x20) <= 0x7A }),
      Geo.countryCodes.contains(value.uppercased())
    {
      return value.uppercased()
    }
    let key = nationalityKey(value)
    if key.isEmpty || noCountry(key) { return nil }
    if let found = lookup[key] ?? (key.hasPrefix("ال") ? lookup[String(key.unicodeScalars.dropFirst(2))] : nil) {
      return found
    }
    // "Nationality: Egyptian", "EGYPTIAN NATIONAL", "من الجنسية المصرية".
    let words = key.components(separatedBy: " ")
    for size in stride(from: min(3, words.count), through: 1, by: -1) {
      for i in 0...(words.count - size) {
        let part = words[i..<(i + size)].joined(separator: " ")
        if part.utf16.count < 3 { continue }
        if let code = lookup[part] { return code }
      }
    }
    return nil
  }

  // MARK: Job titles

  private static let titles: (english: [String: String], arabic: [String: String]) = {
    var english: [String: String] = [:]
    var arabic: [String: String] = [:]
    for title in jobTitles {
      for name in title.en { english[nationalityKey(name)] = title.ar }
      arabic[nationalityKey(title.ar)] = title.en[0]
    }
    return (english, arabic)
  }()

  /// `arabicJobTitle(title)`: the Arabic of a common job title written in English, or "".
  public static func arabicJobTitle(_ title: String) -> String { titles.english[nationalityKey(title)] ?? "" }

  /// `englishJobTitle(title)`: the English of a common job title written in Arabic, or "".
  public static func englishJobTitle(_ title: String) -> String { titles.arabic[nationalityKey(title)] ?? "" }

  // MARK: Cells

  /// `employeeNumberKey(number)`: compared without case or the leading zeros of numeric ones.
  public static func employeeNumberKey(_ number: String) -> String {
    let v = WebJS.trim(Money.normalizeDigits(number)).lowercased()
    let s = Array(v.unicodeScalars)
    guard !s.isEmpty, s.allSatisfy(WebJS.isDigit) else { return v }
    var start = 0
    while start < s.count - 1 && s[start] == "0" { start += 1 }
    return String(String.UnicodeScalarView(s[start...]))
  }

  /// `readGender(value)`: male or female in English or Arabic; nil when empty or not recognised.
  public static func readGender(_ value: String) -> String? {
    let v = ImportColumns.normalizeHeader(value)
    if ["m", "male", "man", "ذكر", "رجل"].contains(v) { return "male" }
    if ["f", "female", "woman", "انثي", "امراه", "انثى"].contains(v) { return "female" }
    return nil
  }

  /// `readBloodGroup(value)`: "A +ve", "a pos", "O-" → "A+", "O−"; other text kept as written (spaces collapsed).
  public static func readBloodGroup(_ value: String) -> String {
    let v = WebJS.removing(value.uppercased(), where: WebJS.isSpace)
    let signs = ["+", "-", "−", "+VE", "-VE", "POS", "POSITIVE", "NEG", "NEGATIVE"]
    for group in ["AB", "A", "B", "O"] where v.hasPrefix(group) {
      let rest = String(v.unicodeScalars.dropFirst(group.unicodeScalars.count))
      if rest.isEmpty { return group }
      if signs.contains(rest) { return group + (rest.hasPrefix("+") || rest.hasPrefix("POS") ? "+" : "-") }
    }
    return collapse(value)
  }

  /// How a phone number was read (`PhoneKind`).
  public enum PhoneKind: String, Sendable { case kuwaiti, international, kept }

  /// `readPhone(value)`: Kuwaiti numbers "+965 5000 0000", others
  /// "+977 9812345678" (Zoho writes them "977-9812345678"); numbers that
  /// don't look like either are kept as written.
  public static func readPhone(_ value: String) -> (phone: String, kind: PhoneKind)? {
    let v = WebJS.trim(Money.normalizeDigits(value))
    if v.isEmpty { return nil }
    if let kuwaiti = Kuwait.normalizeKuwaitPhone(v) { return (kuwaiti, .kuwaiti) }
    let s = Array(v.unicodeScalars)
    let isSep = { (c: Unicode.Scalar) in WebJS.isSpace(c) || c == "-" }
    /// `\d[\d\s-]{n,}\d` for all of `rest`.
    func spaced(_ rest: ArraySlice<Unicode.Scalar>, atLeast n: Int) -> Bool {
      guard rest.count >= n + 2, let first = rest.first, let last = rest.last, WebJS.isDigit(first),
        WebJS.isDigit(last)
      else { return false }
      return rest.dropFirst().dropLast().allSatisfy { WebJS.isDigit($0) || isSep($0) }
    }
    let plain = { (rest: ArraySlice<Unicode.Scalar>) in
      String(String.UnicodeScalarView(rest.filter { !isSep($0) }))
    }
    // /^(?:\+|00)?(\d{1,3})[\s-]+(\d[\d\s-]{5,}\d)$/
    var prefixes: [Int] = []
    if s.first == "+" { prefixes.append(1) } else if s.count >= 2 && s[0] == "0" && s[1] == "0" { prefixes.append(2) }
    prefixes.append(0)
    for prefix in prefixes {
      var i = prefix
      while i < s.count && WebJS.isDigit(s[i]) { i += 1 }
      let code = i - prefix
      guard (1...3).contains(code), i < s.count, isSep(s[i]) else { continue }
      var j = i
      while j < s.count && isSep(s[j]) { j += 1 }
      guard spaced(s[j...], atLeast: 5) else { continue }
      let country = String(String.UnicodeScalarView(s[prefix..<i]))
      if country == "965" { break }
      return ("+\(country) \(plain(s[j...]))", .international)
    }
    // /^(?:\+|00)(\d[\d\s-]{6,}\d)$/
    let start = s.first == "+" ? 1 : (s.count >= 2 && s[0] == "0" && s[1] == "0") ? 2 : 0
    if start > 0, spaced(s[start...], atLeast: 6) {
      let digits = String(String.UnicodeScalarView(s[start...].filter(WebJS.isDigit)))
      if !digits.hasPrefix("965") { return ("+" + plain(s[start...]), .international) }
    }
    return (v, .kept)
  }

  /// `collapse(text)`: runs of spaces as one, ends trimmed.
  static func collapse(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    var gap = false
    for c in text.unicodeScalars {
      if WebJS.isSpace(c) {
        gap = true
      } else {
        if gap && !out.isEmpty { out.append(" ") }
        gap = false
        out.append(c)
      }
    }
    return String(out)
  }
}
