import Foundation

/// Many scans or photos at once for the employees (src/lib/hr/document-match.ts):
/// each file goes to the employee whose number is in its name ("… 424.pdf"
/// → employee 000424, numbers compared without leading zeros), or, without
/// a number, whose whole name it is ("Ali Hassan.jpg"). Only photos and PDF
/// files up to the cloud storage limit are taken.
public enum PwDocumentMatch {
  /// The cloud storage limit for one file.
  public static let maxBytes = 10 * 1024 * 1024

  public struct File: Sendable, Hashable {
    public var name: String
    public var size: Int
    /// The media type; may be empty, then the extension decides.
    public var type: String

    public init(name: String, size: Int, type: String) {
      self.name = name
      self.size = size
      self.type = type
    }
  }

  public struct Employee: Sendable, Hashable {
    public var id: String
    public var number: String
    public var name: String?
    public var nameAr: String?

    public init(id: String, number: String, name: String? = nil, nameAr: String? = nil) {
      self.id = id
      self.number = number
      self.name = name
      self.nameAr = nameAr
    }
  }

  /// `DocumentMatch`.
  public enum Match: Sendable, Hashable {
    case matched(employeeId: String, number: String?)
    /// none: no number in the file name and no employee of that name;
    /// unknown: nobody has the number; several: more than one employee has
    /// the number (or the name, when number is nil).
    case unmatched(reason: String, number: String?)
    /// size or type.
    case refused(reason: String)
  }

  private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
    // The patterns are constant and tested.
    try! NSRegularExpression(pattern: pattern, options: options)
  }

  private static let imageExtensions = regex(#"\.(jpe?g|png|gif|webp|heic|heif|bmp|tiff?)$"#, .caseInsensitive)
  private static let pdfExtension = regex(#"\.pdf$"#, .caseInsensitive)

  /// `documentKind(file)`: "pdf", "image" or nil.
  public static func kind(_ file: File) -> String? {
    if file.type == "application/pdf" { return "pdf" }
    if file.type.hasPrefix("image/") { return "image" }
    if !file.type.isEmpty { return nil }
    if matches(pdfExtension, file.name) { return "pdf" }
    if matches(imageExtensions, file.name) { return "image" }
    return nil
  }

  /// `numberKey(number)`: digits without the leading zeros ("000424" → "424").
  public static func numberKey(_ number: String) -> String {
    let digits = String(Money.normalizeDigits(number).unicodeScalars.filter { $0.value >= 48 && $0.value <= 57 })
    guard !digits.isEmpty else { return "" }
    let trimmed = digits.drop { $0 == "0" }
    return trimmed.isEmpty ? "0" : String(trimmed)
  }

  private static let endNumber = regex(#"(?:^|[\s_-])([0-9]+)[\s_-]*$"#)
  private static let digitRuns = regex(#"[0-9]+"#)

  /// `numberInFileName(name)`: the number at its end, or else its only number.
  public static func numberInFileName(_ name: String) -> String? {
    let base = baseName(name)
    let range = NSRange(base.startIndex..., in: base)
    if let end = endNumber.firstMatch(in: base, range: range), let group = Range(end.range(at: 1), in: base) {
      return String(base[group])
    }
    let runs = digitRuns.matches(in: base, range: range)
    guard runs.count == 1, let only = Range(runs[0].range, in: base) else { return nil }
    return String(base[only])
  }

  private static let year = #"(?:19|20)[0-9]{2}"#
  private static let month = #"(?:0?[1-9]|1[0-2])"#
  private static let day = #"(?:0?[1-9]|[12][0-9]|3[01])"#
  /// Dates as file names write them (2026-03-15, 15.03.26, 20260315, 03-2026…).
  private static let date: NSRegularExpression = {
    let dates = [
      "\(year)([-_.])\(month)\\1\(day)",
      "\(day)([-_.])\(month)\\2\(year)",
      "\(month)([-_.])\(day)\\3\(year)",
      "\(day)([-_.])\(month)\\4[0-9]{2}",
      "\(year)(?:0[1-9]|1[0-2])(?:0[1-9]|[12][0-9]|3[01])",
      "(?:0[1-9]|[12][0-9]|3[01])(?:0[1-9]|1[0-2])\(year)",
      "\(year)[-_.]\(month)",
      "\(month)[-_.]\(year)",
    ]
    return regex("(?<![0-9])(?:\(dates.joined(separator: "|")))(?![0-9])")
  }()
  private static let extensionAtEnd = regex(#"\.[a-z0-9]{1,5}$"#, .caseInsensitive)
  private static let copyMarks = regex(#"(\s*\([0-9]+\)|\s*-?\s*copy)+$"#, .caseInsensitive)
  private static let trailing = regex(#"[\s_-]+$"#)

  /// A file name without its extension, the marks of copies and dates.
  static func baseName(_ name: String) -> String {
    var text = Money.normalizeDigits(name)
    text = replace(extensionAtEnd, in: text, with: "")
    text = replace(copyMarks, in: text, with: "")
    text = replace(date, in: text, with: " ")
    text = replace(trailing, in: text, with: "")
    return WebJS.trim(text)
  }

  private static let marks = regex("[\u{064B}-\u{0652}\u{0670}\u{0640}]")
  private static let notLetters = regex(#"[^\p{L}\p{N}]+"#)

  /// `nameKey(name)`: compared without case, punctuation, Arabic letter variants or diacritics.
  public static func nameKey(_ name: String) -> String {
    var text = Money.normalizeDigits(name).lowercased()
    text = replace(marks, in: text, with: "")
    text = text.replacingOccurrences(of: "أ", with: "ا").replacingOccurrences(of: "إ", with: "ا")
      .replacingOccurrences(of: "آ", with: "ا").replacingOccurrences(of: "ى", with: "ي")
      .replacingOccurrences(of: "ة", with: "ه")
    text = replace(notLetters, in: text, with: " ")
    return WebJS.trim(text)
  }

  /// `matchDocuments(files, employees, { photosOnly })`.
  public static func match(_ files: [File], employees: [Employee], photosOnly: Bool = false) -> [Match] {
    var byNumber: [String: [String]] = [:]
    var byName: [String: [String]] = [:]
    func add(_ map: inout [String: [String]], _ key: String, _ id: String) {
      guard !key.isEmpty else { return }
      if !(map[key] ?? []).contains(id) { map[key, default: []].append(id) }
    }
    for employee in employees {
      add(&byNumber, numberKey(employee.number), employee.id)
      add(&byName, nameKey(employee.name ?? ""), employee.id)
      add(&byName, nameKey(employee.nameAr ?? ""), employee.id)
    }
    return files.map { file in
      let kind = kind(file)
      if kind == nil || (photosOnly && kind != "image") { return .refused(reason: "type") }
      if file.size > maxBytes { return .refused(reason: "size") }
      guard let number = numberInFileName(file.name) else {
        let named = byName[nameKey(baseName(file.name))] ?? []
        if named.count == 1 { return .matched(employeeId: named[0], number: nil) }
        return .unmatched(reason: named.isEmpty ? "none" : "several", number: nil)
      }
      let found = byNumber[numberKey(number)] ?? []
      if found.count == 1 { return .matched(employeeId: found[0], number: number) }
      return .unmatched(reason: found.isEmpty ? "unknown" : "several", number: number)
    }
  }

  private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
    regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }

  private static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
    regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
  }
}
