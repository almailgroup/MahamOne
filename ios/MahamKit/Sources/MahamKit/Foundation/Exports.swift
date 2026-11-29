import Foundation

/// A cell of an exported table: a number is written as JavaScript writes it,
/// text is kept from running as a spreadsheet formula.
public enum CsvValue: Sendable, Equatable, ExpressibleByStringLiteral, ExpressibleByFloatLiteral,
  ExpressibleByIntegerLiteral
{
  case text(String)
  case number(Double)
  case empty

  public init(stringLiteral value: String) { self = .text(value) }
  public init(floatLiteral value: Double) { self = .number(value) }
  public init(integerLiteral value: Int) { self = .number(Double(value)) }

  /// Text, or nothing when nil.
  public static func of(_ text: String?) -> CsvValue { text.map(CsvValue.text) ?? .empty }
}

/// The web's CSV exports (src/lib/csv.ts).
public enum Csv {
  /// `neutralizeFormula(text)`: text a spreadsheet would run as a formula
  /// gets an apostrophe in front; plain numbers are left alone.
  public static func neutralizeFormula(_ text: String) -> String {
    guard let first = text.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) else { return text }
    return isPlainNumber(text) ? text : "'\(text)"
  }

  /// `/^[-+]?(?:\d[\d,]*(?:\.\d+)?|\.\d+)$/`, with ASCII digits as JavaScript's `\d`.
  static func isPlainNumber(_ text: String) -> Bool {
    var scalars = Substring(text).unicodeScalars[...]
    if let sign = scalars.first, sign == "-" || sign == "+" { scalars = scalars.dropFirst() }
    let digit: (Unicode.Scalar) -> Bool = { $0.value >= 48 && $0.value <= 57 }
    guard let first = scalars.first else { return false }
    if first == "." {
      let rest = scalars.dropFirst()
      return !rest.isEmpty && rest.allSatisfy(digit)
    }
    guard digit(first) else { return false }
    var rest = scalars.dropFirst()
    while let next = rest.first, digit(next) || next == "," { rest = rest.dropFirst() }
    if rest.isEmpty { return true }
    guard rest.first == "." else { return false }
    let fraction = rest.dropFirst()
    return !fraction.isEmpty && fraction.allSatisfy(digit)
  }

  static func escape(_ value: CsvValue) -> String {
    let text: String
    switch value {
    case .empty: return ""
    case .number(let number): text = Money.jsString(number)
    case .text(let string): text = neutralizeFormula(string)
    }
    let needsQuotes = text.unicodeScalars.contains { $0 == "\"" || $0 == "," || $0 == "\n" || $0 == "\r" }
    return needsQuotes ? "\"\(text.replacingOccurrences(of: "\"", with: "\"\""))\"" : text
  }

  /// `toCsv(headers, rows)`: RFC 4180 text.
  public static func toCsv(headers: [String], rows: [[CsvValue]]) -> String {
    ([headers.map(CsvValue.text)] + rows).map { $0.map(escape).joined(separator: ",") }.joined(separator: "\r\n")
  }

  /// `downloadCsv`'s content: a byte order mark first, so Excel reads UTF-8.
  public static func fileData(headers: [String], rows: [[CsvValue]]) -> Data {
    Data(("\u{FEFF}" + toCsv(headers: headers, rows: rows)).utf8)
  }
}

/// Names of the files the app saves (src/lib/file-names.ts): ASCII only, so
/// they save the same everywhere.
public enum FileNames {
  /// `fileSlug(text)`: lower case, dashes, English letters and digits.
  public static func slug(_ text: String) -> String {
    var out = ""
    var dash = false
    for scalar in text.lowercased().unicodeScalars {
      if (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") {
        if dash && !out.isEmpty { out.append("-") }
        dash = false
        out.unicodeScalars.append(scalar)
      } else {
        dash = true
      }
    }
    return out
  }

  /// `asciiPart(text)`.
  static func asciiPart(_ text: String) -> String {
    var out = ""
    for scalar in text.decomposedStringWithCompatibilityMapping.unicodeScalars {
      if (0x2010...0x2015).contains(scalar.value) || scalar.value == 0x2212 {
        out.append("-")
      } else if scalar.value >= 0x20 && scalar.value <= 0x7E {
        out.unicodeScalars.append(scalar)
      }
    }
    // Characters files can't have, then single spaces.
    var cleaned = ""
    var inBad = false
    for character in out {
      if "\\/:*?\"<>|".contains(character) {
        if !inBad { cleaned.append("-") }
        inBad = true
      } else {
        cleaned.append(character)
        inBad = false
      }
    }
    let spaced = cleaned.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    let edge: (Character) -> Bool = { $0 == " " || $0 == "." || $0 == "-" }
    let trimmed = spaced.drop(while: edge)
    return String(trimmed.reversed().drop(while: edge).reversed())
  }

  /// `fileName(parts, extension, fallback)`.
  public static func fileName(_ parts: [String], _ fileExtension: String, fallback: String = "file") -> String {
    let base = parts.map(asciiPart).filter { !$0.isEmpty }.joined(separator: " - ")
    var ext = fileExtension
    if ext.hasPrefix(".") { ext.removeFirst() }
    let suffix = fileExtension.isEmpty ? "" : ".\(ext.lowercased())"
    let fallbackPart = asciiPart(fallback)
    return (base.isEmpty ? (fallbackPart.isEmpty ? "file" : fallbackPart) : base) + suffix
  }

  /// `downloadName(name, fallback)`: a name about to be saved made safe, keeping its extension.
  public static func downloadName(_ name: String, fallback: String = "file") -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if let dot = trimmed.lastIndex(of: ".") {
      let ext = trimmed[trimmed.index(after: dot)...]
      if (1...5).contains(ext.count), ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
        return fileName([String(trimmed[..<dot])], String(trimmed[dot...]), fallback: fallback)
      }
    }
    return fileName([trimmed], "", fallback: fallback)
  }
}
