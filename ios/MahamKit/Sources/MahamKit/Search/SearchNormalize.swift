import Foundation

/// Text normalisation for search, ported from the web's
/// `src/features/search/normalize.ts`: "أحمد", "احمد" and the same name
/// written with vowel marks find the same customer, "Café" matches "cafe",
/// Arabic-Indic digits are read as 0-9, and typed amounts are understood.
public enum SearchNormalize {
  /// `normalizeSearch(text)`: lower case, no diacritics, one form of each
  /// Arabic letter, Western digits, single spaces; anything but letters,
  /// numbers and `.@+-` is a space.
  public static func normalize(_ text: String) -> String {
    if text.utf8.allSatisfy({ $0 < 0x80 }) { return normalizeASCII(text) }
    var out = String.UnicodeScalarView()
    var space = false
    func keep(_ scalar: Unicode.Scalar) {
      // `.replace(/[‌-‏‪-‮⁦-⁩]/g, '')` after lowering.
      if isControl(scalar.value) { return }
      if isKept(scalar) {
        if space, !out.isEmpty { out.append(" ") }
        space = false
        out.append(scalar)
      } else {
        space = true
      }
    }
    for scalar in text.decomposedStringWithCompatibilityMapping.unicodeScalars {
      // Latin and Arabic marks and tatweel go before anything else.
      if isMark(scalar.value) { continue }
      let mapped = fold(scalar)
      if mapped.value < 0x80 {
        keep(lowerASCII(mapped))
      } else if mapped.properties.changesWhenLowercased {
        for lower in mapped.properties.lowercaseMapping.unicodeScalars { keep(lower) }
      } else {
        keep(mapped)
      }
    }
    return String(out)
  }

  /// `compactSearch(text)`: letters and digits only, so "INV-2026-0001" and
  /// "inv 2026 0001" both give "inv20260001".
  public static func compact(_ text: String) -> String {
    let normal = normalize(text)
    if normal.utf8.allSatisfy({ $0 < 0x80 }) {
      return String(decoding: normal.utf8.filter { isASCIILetterOrDigit($0) }, as: UTF8.self)
    }
    var out = String.UnicodeScalarView()
    for scalar in normal.unicodeScalars where isLetterOrNumber(scalar) { out.append(scalar) }
    return String(out)
  }

  /// `textMatches(query, fields)`: every word typed is in one of the fields,
  /// both folded as search folds them; a number is also found without its
  /// separators ("18202455" finds "18/2024/55").
  public static func textMatches(_ query: String, _ fields: [String?]) -> Bool {
    let words = normalize(query).split(separator: " ").map(String.init)
    if words.isEmpty { return true }
    let present = fields.compactMap { $0 }.filter { !$0.isEmpty }
    let text = present.map(normalize).joined(separator: " ")
    if words.allSatisfy({ SearchBytes.contains(text, $0) }) { return true }
    let compact = compact(query)
    return compact.utf16.count >= 2 && present.contains { SearchBytes.contains(Self.compact($0), compact) }
  }

  /// `amountQuery(query)`: a typed amount ("1,250.750", "١٢٥٠٫٧٥", "KD 300")
  /// as a plain decimal ("1250.750"), or nil when the query isn't a number.
  public static func amount(_ query: String) -> String? {
    var scalars = String.UnicodeScalarView()
    for scalar in JSText.trim(query).unicodeScalars {
      let v = scalar.value
      if let digit = digit(v) {
        scalars.append(digit)
      } else if v == 0x066B {
        // ٫, the Arabic decimal separator.
        scalars.append(".")
      } else if v == 0x2C || v == 0x066C || JSText.isWhitespace(scalar) {
        // `,`, ٬ and white space: thousands separators.
        continue
      } else {
        scalars.append(scalar)
      }
    }
    var text = String(scalars)
    // `.replace(/^(kd|kwd|د\.ك)/i, '')`, then the same at the end.
    for unit in currencyUnits {
      if let range = text.range(of: unit, options: [.anchored, .caseInsensitive]) {
        text.removeSubrange(range)
        break
      }
    }
    for unit in currencyUnits {
      if let range = text.range(of: unit, options: [.anchored, .backwards, .caseInsensitive]) {
        text.removeSubrange(range)
        break
      }
    }
    // `/^\d+(\.\d*)?$/`
    let bytes = Array(text.utf8)
    var index = 0
    while index < bytes.count, bytes[index] >= 0x30, bytes[index] <= 0x39 { index += 1 }
    guard index > 0 else { return nil }
    if index < bytes.count {
      guard bytes[index] == 0x2E else { return nil }
      index += 1
      while index < bytes.count, bytes[index] >= 0x30, bytes[index] <= 0x39 { index += 1 }
      guard index == bytes.count else { return nil }
    }
    return text.hasSuffix(".") ? String(text.dropLast()) : text
  }

  // MARK: Characters

  /// The web's alternation order: "kd" is tried before "kwd".
  private static let currencyUnits = ["kd", "kwd", "د.ك"]

  private static func normalizeASCII(_ text: String) -> String {
    var out: [UInt8] = []
    out.reserveCapacity(text.utf8.count)
    var space = false
    for byte in text.utf8 {
      if isASCIIKept(byte) {
        if space, !out.isEmpty { out.append(0x20) }
        space = false
        out.append(byte >= 0x41 && byte <= 0x5A ? byte + 0x20 : byte)
      } else {
        space = true
      }
    }
    return String(decoding: out, as: UTF8.self)
  }

  /// Letters, digits and `.@+-`.
  private static func isASCIIKept(_ byte: UInt8) -> Bool {
    isASCIILetterOrDigit(byte) || byte == 0x2E || byte == 0x40 || byte == 0x2B || byte == 0x2D
  }

  private static func isASCIILetterOrDigit(_ byte: UInt8) -> Bool {
    (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
  }

  private static func lowerASCII(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
    let v = scalar.value
    return v >= 0x41 && v <= 0x5A ? Unicode.Scalar(v + 0x20) ?? scalar : scalar
  }

  /// `[̀-ͯ]` and `[ؐ-ًؚ-ٰٟۖ-ۭـ]`.
  private static func isMark(_ v: UInt32) -> Bool {
    (0x0300...0x036F).contains(v) || (0x0610...0x061A).contains(v) || (0x064B...0x065F).contains(v)
      || v == 0x0670 || (0x06D6...0x06ED).contains(v) || v == 0x0640
  }

  /// Joiners and bidirectional controls.
  private static func isControl(_ v: UInt32) -> Bool {
    (0x200C...0x200F).contains(v) || (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v)
  }

  /// One form of each Arabic letter, and Western digits.
  private static func fold(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
    if let digit = digit(scalar.value) { return digit }
    switch scalar.value {
    case 0x0623, 0x0625, 0x0622, 0x0671: return "\u{0627}"  // أ إ آ ٱ → ا
    case 0x0649, 0x0626, 0x06CC: return "\u{064A}"  // ى ئ ی → ي
    case 0x0629: return "\u{0647}"  // ة → ه
    case 0x0624: return "\u{0648}"  // ؤ → و
    case 0x06A9: return "\u{0643}"  // ک → ك
    default: return scalar
    }
  }

  /// ٠-٩ and ۰-۹ as 0-9.
  private static func digit(_ v: UInt32) -> Unicode.Scalar? {
    switch v {
    case 0x0660...0x0669: Unicode.Scalar(v - 0x0660 + 0x30)
    case 0x06F0...0x06F9: Unicode.Scalar(v - 0x06F0 + 0x30)
    default: nil
    }
  }

  /// `[\p{L}\p{N}.@+-]`.
  private static func isKept(_ scalar: Unicode.Scalar) -> Bool {
    isLetterOrNumber(scalar) || scalar == "." || scalar == "@" || scalar == "+" || scalar == "-"
  }

  /// `[\p{L}\p{N}]`.
  private static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
    if scalar.value < 0x80 { return isASCIILetterOrDigit(UInt8(scalar.value)) }
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber,
      .letterNumber, .otherNumber:
      return true
    default:
      return false
    }
  }
}

/// Byte comparisons of normalised text (UTF-8, so a match is always whole
/// characters): what each keystroke does to every entry, kept fast.
enum SearchBytes {
  /// `haystack.includes(needle)`.
  static func contains(_ haystack: String, _ needle: String) -> Bool {
    let needle = Array(needle.utf8)
    return with(haystack) { index(of: needle, in: $0) != nil }
  }

  /// Runs `body` over the text's UTF-8 bytes, without copying when it can.
  @inline(__always)
  static func with<R>(_ text: String, _ body: (UnsafeBufferPointer<UInt8>) -> R) -> R {
    if let result = text.utf8.withContiguousStorageIfAvailable(body) { return result }
    return Array(text.utf8).withUnsafeBufferPointer(body)
  }

  /// Where `needle` first starts in `bytes`, as `indexOf`.
  static func index(of needle: [UInt8], in bytes: UnsafeBufferPointer<UInt8>) -> Int? {
    let n = needle.count
    let count = bytes.count
    if n == 0 { return 0 }
    guard n <= count else { return nil }
    let first = needle[0]
    var start = 0
    while start <= count - n {
      if bytes[start] == first {
        var matched = 1
        while matched < n, bytes[start + matched] == needle[matched] { matched += 1 }
        if matched == n { return start }
      }
      start += 1
    }
    return nil
  }
}
