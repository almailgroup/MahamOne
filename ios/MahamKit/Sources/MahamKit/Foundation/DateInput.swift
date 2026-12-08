import Foundation

// The part of the web's `src/lib/date-input.ts` that decides when a date
// being typed in a date field is used: at once when it has a full year,
// otherwise when the field is left.

public enum DateInput {
  /// `isCompleteDateText(input)`: typed far enough to use straight away (a
  /// full, four-digit year), rather than on leaving the field. "30/11/20" may
  /// still become 30/11/2026, so it waits.
  ///
  /// The web's test, on the text with its digits as 0-9:
  /// `/\d{4}/` and `/\d{1,2}\D+\d{1,2}|\d{4}\D+\d|\d{8}|[^\d\s]/`. That is four
  /// digits in a row, and either two numbers apart, eight digits in a row, or
  /// anything that is not a digit or a space (a month's name, a sign).
  public static func isCompleteDateText(_ input: String) -> Bool {
    var run = 0
    var longest = 0
    var numbers = 0
    var other = false
    for scalar in Money.normalizeDigits(input).unicodeScalars {
      if scalar.value >= 0x30 && scalar.value <= 0x39 {
        if run == 0 { numbers += 1 }
        run += 1
        longest = max(longest, run)
      } else {
        run = 0
        if !JSText.isWhitespace(scalar) { other = true }
      }
    }
    return longest >= 4 && (numbers >= 2 || longest >= 8 || other)
  }
}

// The rest of `src/lib/date-input.ts`: the order a typed date is read in,
// how a field shows its date and its placeholder, and reading what is typed.
extension DateInput {
  /// `DateOrder`: which number comes first when someone types "3/10".
  public enum Order: Sendable, Equatable { case dmy, mdy, ymd }

  /// `dateOrder(format, locale)`: from the company's format; "Based on locale"
  /// follows the locale's numeric dates (month first in the United States).
  public static func order(_ format: Format.DateFormat, locale: FormatLocale) -> Order {
    switch format.rawValue {
    case "MM/dd/yyyy", "MMM d, yyyy": return .mdy
    case "yyyy-MM-dd": return .ymd
    case "locale": break
    default: return .dmy
    }
    let id = locale.identifier.lowercased()
    if id == "en" || id.hasPrefix("en-us") { return .mdy }
    if ["ja", "zh", "ko", "hu", "sv", "lt", "en-ca", "fr-ca"].contains(where: { id.hasPrefix($0) }) { return .ymd }
    return .dmy
  }

  /// `fieldPattern(format, locale)`: the company's pattern, or a numeric one for "Based on locale".
  public static func fieldPattern(_ format: Format.DateFormat, locale: FormatLocale) -> Format.DateFormat {
    guard format.rawValue == "locale" else { return format }
    switch order(format, locale: locale) {
    case .mdy: return "MM/dd/yyyy"
    case .ymd: return "yyyy-MM-dd"
    case .dmy: return "dd/MM/yyyy"
    }
  }

  /// `formatFieldDate`: "03/10/2026", "3 Oct 2026" or "3 أكتوبر 2026"; "" for no date.
  public static func fieldText(_ iso: String?, format: Format.DateFormat, locale: FormatLocale) -> String {
    Format.date(iso, format: fieldPattern(format, locale: locale), locale: locale)
  }

  /// `fieldPlaceholder`: "dd/mm/yyyy" ("يوم/شهر/سنة" in Arabic).
  public static func placeholder(_ format: Format.DateFormat, locale: FormatLocale) -> String {
    let pattern = fieldPattern(format, locale: locale).rawValue
    if locale.isArabic {
      var text = replacingFirstRun(of: "d", in: pattern, with: "يوم")
      text = replacingFirstRun(of: "M", in: text, with: "شهر")
      text = text.replacingOccurrences(of: "yyyy", with: "سنة")
      if let comma = text.firstIndex(of: ",") { text.replaceSubrange(comma...comma, with: "،") }
      return text
    }
    guard let start = pattern.firstIndex(of: "M") else { return pattern }
    var end = start
    while end < pattern.endIndex && pattern[end] == "M" { end = pattern.index(after: end) }
    return pattern.replacingCharacters(in: start..<end, with: pattern[start..<end].lowercased())
  }

  /// The first run of `letter` ("dd", "MMM") replaced by `word`.
  private static func replacingFirstRun(of letter: Character, in text: String, with word: String) -> String {
    guard let start = text.firstIndex(of: letter) else { return text }
    var end = start
    while end < text.endIndex && text[end] == letter { end = text.index(after: end) }
    return text.replacingCharacters(in: start..<end, with: word)
  }

  /// `parseFieldDate`: what someone typed, read as the web reads it: "3/10/2026", "3/10" (this
  /// year), "03102026", "2026-10-03", "3 Oct 2026", "٣ أكتوبر ٢٠٢٦", "+7" (in a week), "+2w",
  /// "+1m", "today", "tomorrow", "yesterday". yyyy-MM-dd, or nil when it isn't a date.
  public static func parse(_ input: String, order: Order, today: String) -> String? {
    var text = simplifyArabic(Money.normalizeDigits(input).lowercased())
    text.removeAll { "\u{200E}\u{200F}\u{061C}".contains($0) }
    text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return nil }

    if text == "today" || text == "اليوم" { return today }
    if text == "tomorrow" || text == "غدا" { return ISODates.addDays(today, 1) }
    if text == "yesterday" || text == "امس" { return ISODates.addDays(today, -1) }
    if let relative = relative(text, today: today) { return relative }

    let year = Int(today.prefix(4)) ?? 2026
    // A month's name: the numbers left are the day and the year.
    for (name, month) in monthNames {
      guard let range = text.range(of: name) else { continue }
      let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
      let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
      if !isBoundary(before) || !isBoundary(after) { continue }
      let rest = String(text[..<range.lowerBound]) + " " + String(text[range.upperBound...])
      let numbers = digitRuns(rest)
      guard let day = numbers.first, numbers.count <= 2, day.count <= 2 else { return nil }
      let typedYear = numbers.count == 2 ? fullYear(numbers[1], today: today) : year
      return build(typedYear, month, Int(day) ?? 0)
    }
    if text.unicodeScalars.contains(where: isLetter) { return nil }

    var parts = digitRuns(text)
    if parts.count == 1 {
      let digits = parts[0]
      let chars = Array(digits)
      if digits.count <= 2 { return build(year, Int(today.dropFirst(5).prefix(2)) ?? 1, Int(digits) ?? 0) }
      if digits.count == 8 {
        if order == .ymd {
          return build(Int(String(chars[0..<4])), Int(String(chars[4..<6])) ?? 0, Int(String(chars[6...])) ?? 0)
        }
        parts = [String(chars[0..<2]), String(chars[2..<4]), String(chars[4...])]
      } else if digits.count == 6 && order != .ymd {
        parts = [String(chars[0..<2]), String(chars[2..<4]), String(chars[4...])]
      } else if digits.count == 4 {
        parts = [String(chars[0..<2]), String(chars[2...])]
      } else {
        return nil
      }
    }
    if parts.count == 2 {
      let a = Int(parts[0]) ?? 0
      let b = Int(parts[1]) ?? 0
      return order == .dmy ? build(year, b, a) : build(year, a, b)
    }
    guard parts.count == 3 else { return nil }
    if parts[0].count == 4 { return build(Int(parts[0]), Int(parts[1]) ?? 0, Int(parts[2]) ?? 0) }
    let y = fullYear(parts[2], today: today)
    return order == .mdy
      ? build(y, Int(parts[0]) ?? 0, Int(parts[1]) ?? 0) : build(y, Int(parts[1]) ?? 0, Int(parts[0]) ?? 0)
  }

  /// `/^([+-])\s*(\d{1,4})\s*([dwm]?)$/`: days, weeks or months from today.
  private static func relative(_ text: String, today: String) -> String? {
    guard let sign = text.first, sign == "+" || sign == "-" else { return nil }
    var rest = text.dropFirst().trimmingCharacters(in: .whitespaces)
    var unit: Character = "d"
    if let last = rest.last, "dwm".contains(last) {
      unit = last
      rest = String(rest.dropLast()).trimmingCharacters(in: .whitespaces)
    }
    guard (1...4).contains(rest.count), rest.allSatisfy({ ("0"..."9").contains($0) }), let count = Int(rest) else {
      return nil
    }
    let n = sign == "-" ? -count : count
    switch unit {
    case "m": return addMonths(today, n)
    case "w": return ISODates.addDays(today, n * 7)
    default: return ISODates.addDays(today, n)
    }
  }

  /// date-fns' `addMonths`: the same day, or the month's last when it has fewer.
  static func addMonths(_ iso: String, _ months: Int) -> String {
    guard let y = Int(iso.prefix(4)), let m = Int(iso.dropFirst(5).prefix(2)), let d = Int(iso.dropFirst(8).prefix(2))
    else { return iso }
    let index = y * 12 + (m - 1) + months
    let year = index / 12
    let month = index % 12 + 1
    let last = daysIn(year, month)
    return String(format: "%04d-%02d-%02d", year, month, min(d, last))
  }

  private static func daysIn(_ year: Int, _ month: Int) -> Int {
    switch month {
    case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
    case 4, 6, 9, 11: return 30
    default: return 31
    }
  }

  /// `fullYear`: four digits as they are; two are this century up to twenty years ahead.
  private static func fullYear(_ text: String, today: String) -> Int? {
    if text.count == 4 { return Int(text) }
    guard text.count == 2, let yy = Int(text) else { return nil }
    let current = Int(today.dropFirst(2).prefix(2)) ?? 26
    return yy <= current + 20 ? 2000 + yy : 1900 + yy
  }

  /// `build`: a real day between 1900 and 2200, as yyyy-MM-dd.
  private static func build(_ year: Int?, _ month: Int, _ day: Int) -> String? {
    guard let year, (1900...2200).contains(year), (1...12).contains(month), day >= 1, day <= daysIn(year, month) else {
      return nil
    }
    return String(format: "%04d-%02d-%02d", year, month, day)
  }

  private static func digitRuns(_ text: String) -> [String] {
    var runs: [String] = []
    var current = ""
    for character in text {
      if ("0"..."9").contains(character) {
        current.append(character)
      } else if !current.isEmpty {
        runs.append(current)
        current = ""
      }
    }
    if !current.isEmpty { runs.append(current) }
    return runs
  }

  /// `/[a-z؀-ۿ]/`.
  private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
    (0x61...0x7A).contains(scalar.value) || (0x0600...0x06FF).contains(scalar.value)
  }

  private static func isBoundary(_ character: Character?) -> Bool {
    guard let character else { return true }
    return !character.unicodeScalars.contains(where: isLetter)
  }

  /// `simplifyArabic`: no vowel marks or tatweel, one alef, ya and ha.
  private static func simplifyArabic(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      switch scalar.value {
      case 0x064B...0x065F, 0x0670, 0x0640: continue
      case 0x0623, 0x0625, 0x0622: out.append("\u{0627}")
      case 0x0649: out.append("\u{064A}")
      case 0x0629: out.append("\u{0647}")
      default: out.append(scalar)
      }
    }
    return String(out)
  }

  /// `MONTH_NAMES`: English and Arabic (Gulf and Levantine) names, the longest first.
  static let monthNames: [(String, Int)] = {
    let table: [(String, Int)] = [
      ("january jan يناير كانون الثاني", 1), ("february feb فبراير شباط", 2), ("march mar مارس اذار", 3),
      ("april apr ابريل نيسان", 4), ("may مايو ايار", 5), ("june jun يونيو حزيران", 6),
      ("july jul يوليو تموز", 7), ("august aug اغسطس اب", 8), ("september sept sep سبتمبر ايلول", 9),
      ("october oct اكتوبر تشرين الاول", 10), ("november nov نوفمبر تشرين الثاني", 11),
      ("december dec ديسمبر كانون الاول", 12),
    ]
    var names: [(String, Int)] = []
    for (words, month) in table {
      let all = words.split(separator: " ").map(String.init)
      let latin = all.filter { $0.unicodeScalars.allSatisfy { (0x61...0x7A).contains($0.value) } }
      let arabic = all.filter { !latin.contains($0) }
      names += latin.map { ($0, month) }
      if let gulf = arabic.first { names.append((gulf, month)) }
      let levantine = arabic.dropFirst().joined(separator: " ")
      if !levantine.isEmpty { names.append((levantine, month)) }
    }
    // Stable: names of the same length keep the table's order, as JavaScript's sort does.
    return names.enumerated().sorted { a, b in
      a.element.0.count != b.element.0.count ? a.element.0.count > b.element.0.count : a.offset < b.offset
    }.map(\.element)
  }()
}
