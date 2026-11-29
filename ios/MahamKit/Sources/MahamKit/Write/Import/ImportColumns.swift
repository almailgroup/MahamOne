import Foundation

/// What a Settings → Import file can bring in.
public enum ImportKind: String, CaseIterable, Sendable, Codable {
  case contacts, products, opening, documents, employees
}

/// A field of a kind of file and the names its column goes by (`ImportColumn`).
public struct ImportColumn: Sendable, Equatable {
  public let key: String
  /// An English key: show it with `t`.
  public let label: String
  public let required: Bool
  /// Other names the column goes by in exports and spreadsheets.
  public let aliases: [String]
  /// Names too general to look for inside another column's name: they match only as they are.
  public let exact: [String]

  init(_ key: String, _ label: String, required: Bool = false, aliases: [String], exact: [String] = []) {
    self.key = key
    self.label = label
    self.required = required
    self.aliases = aliases
    self.exact = exact
  }
}

/// Which file column holds each field, by field key (`ColumnMapping`): a
/// field that isn't in the file has no entry.
public typealias ColumnMapping = [String: Int]

/// The columns of each kind of file and how a file's own column names are
/// matched to them (src/features/company/import-columns.ts): English or
/// Arabic, any case, with or without spaces and punctuation.
public enum ImportColumns {
  /// The fields of a kind (`IMPORT_COLUMNS[kind]`).
  public static func columns(_ kind: ImportKind) -> [ImportColumn] { all[kind] ?? [] }

  /// `STOCK_COLUMNS`: product columns that bring stock into the books,
  /// matched only for owners, admins and accountants, who may post opening stock.
  public static let stockColumns = ["quantity", "warehouse"]

  /// The mapping a person who may not bring stock uses: the stock columns are never read.
  public static func withoutStock(_ mapping: ColumnMapping) -> ColumnMapping {
    mapping.filter { !stockColumns.contains($0.key) }
  }

  /// The columns the matching form offers: for products, the stock ones only to those who may post stock.
  public static func offered(_ kind: ImportKind, stockAllowed: Bool) -> [ImportColumn] {
    columns(kind).filter { kind != .products || stockAllowed || !stockColumns.contains($0.key) }
  }

  /// `DATE_COLUMNS`: date fields of a kind, for guessing how the file writes dates.
  public static let dateColumns: [ImportKind: [String]] = [
    .contacts: [], .products: [], .opening: [], .documents: ["date", "dueDate"],
    .employees: [
      "hireDate", "birthDate", "civilIdExpiry", "passportExpiry", "residencyExpiry", "workPermitExpiry",
      "centralCardExpiry", "drivingLicenceExpiry",
    ],
  ]

  /// Fields an employee's name can come from: one of them must be in the file.
  private static let employeeNameFields = ["name", "firstName", "middleName", "lastName", "nameAr"]

  /// `missingColumns(kind, mapping)`: the fields still to match before rows can be checked.
  public static func missing(_ kind: ImportKind, _ mapping: ColumnMapping) -> [ImportColumn] {
    if kind == .employees {
      let named = employeeNameFields.contains { mapping[$0] != nil }
      return named || mapping["number"] != nil ? [] : columns(.employees).filter { $0.key == "name" }
    }
    return columns(kind).filter { $0.required && mapping[$0.key] == nil }
  }

  // MARK: Matching names

  /// `normalizeHeader(text)`: compared without case, Arabic diacritics,
  /// letter variants or punctuation (also `nationalityKey`).
  public static func normalizeHeader(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    var gap = false
    for scalar in Money.normalizeDigits(text).lowercased().unicodeScalars {
      let value = scalar.value
      // ً-ْ, ٰ and ـ are left out.
      if (0x064B...0x0652).contains(value) || value == 0x0670 || value == 0x0640 { continue }
      var folded = scalar
      switch value {
      case 0x0623, 0x0625, 0x0622: folded = "\u{0627}"
      case 0x0649: folded = "\u{064A}"
      case 0x0629: folded = "\u{0647}"
      default: break
      }
      if ImportFile.isLetterOrNumber(folded) {
        if gap && !out.isEmpty { out.append(" ") }
        gap = false
        out.append(folded)
      } else {
        gap = true
      }
    }
    return String(out)
  }

  /// `matchColumns(fields, headers)`: which file column holds each field.
  /// Exact names win over partial ones, longer names over shorter ones; a
  /// column is used once. The fields' labels count in the reader's language too.
  public static func match(
    _ fields: [ImportColumn], headers: [String], translator: I18n.Translator = .english
  ) -> ColumnMapping {
    let names = headers.map(normalizeHeader)
    var candidates: [(field: String, column: Int, score: Double, order: Int)] = []
    for (order, field) in fields.enumerated() {
      let aliases = ([field.label, translator.t(field.label), field.key] + field.aliases).map(normalizeHeader)
        .filter { !$0.isEmpty }
      let exact = field.exact.map(normalizeHeader).filter { !$0.isEmpty }
      for (column, name) in names.enumerated() where !name.isEmpty {
        var score = 0
        for alias in exact where name == alias { score = max(score, 1000 + alias.utf16.count) }
        for alias in aliases {
          let length = alias.utf16.count
          if name == alias {
            score = max(score, 1000 + length)
          } else if length >= 4 && (contains(" \(name) ", " \(alias) ") || hasPrefix(name, alias)) {
            score = max(score, length * 10)
          }
        }
        // Earlier fields win ties (e.g. "Name" over "Contact person").
        if score != 0 {
          candidates.append((field.key, column, Double(score) - Double(order) / 100, candidates.count))
        }
      }
    }
    // A stable sort, highest score first.
    candidates.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
    var mapping: ColumnMapping = [:]
    var used = Set<Int>()
    for c in candidates where mapping[c.field] == nil && !used.contains(c.column) {
      mapping[c.field] = c.column
      used.insert(c.column)
    }
    return mapping
  }

  /// `text.includes(part)`, by code units as JavaScript compares.
  static func contains(_ text: String, _ part: String) -> Bool {
    let a = Array(text.utf16)
    let b = Array(part.utf16)
    if b.isEmpty { return true }
    if b.count > a.count { return false }
    for start in 0...(a.count - b.count) where a[start] == b[0] && Array(a[start..<(start + b.count)]) == b {
      return true
    }
    return false
  }

  /// `text.startsWith(part)`, by code units.
  static func hasPrefix(_ text: String, _ part: String) -> Bool {
    text.utf16.starts(with: part.utf16)
  }

  /// The "On hand" heading of the Products export, in English and Arabic (as normalised).
  private static let exportedOnHand = ["on hand", "الكميه المتوفره"]

  /// `guessColumns(kind, headers, rows)`: the best guess of which file
  /// column holds each field. With the rows, employees without an Arabic
  /// name column take Arabic names from a column of document file names
  /// ("<Arabic name> 424.pdf").
  public static func guess(
    _ kind: ImportKind, headers: [String], rows: [[String]] = [], translator: I18n.Translator = .english
  ) -> ColumnMapping {
    var mapping = match(columns(kind), headers: headers, translator: translator)
    if kind == .products, let quantity = mapping["quantity"] {
      // The "On hand" of the Products page's own export is the stock on
      // record today, in all warehouses: re-importing it (to change prices)
      // must not post stock unless the column is matched by hand.
      let name = normalizeHeader(quantity < headers.count ? headers[quantity] : "")
      if exportedOnHand.contains(name) { mapping["quantity"] = nil }
    }
    let used = Set(mapping.values)
    if kind == .employees {
      let body = Array(rows.dropFirst())
      let column = { (index: Int) in body.map { index < $0.count ? $0[index] : "" } }
      if mapping["nameAr"] != nil {
        mapping["nameArFile"] = nil
      } else if let files = mapping["nameArFile"], !body.isEmpty, !holdsArabicFileNames(column(files)) {
        // A "Docs" column that doesn't hold Arabic names.
        mapping["nameArFile"] = nil
      }
      if mapping["nameAr"] == nil && mapping["nameArFile"] == nil && !body.isEmpty {
        if let found = headers.indices.first(where: { !used.contains($0) && holdsArabicFileNames(column($0)) }) {
          mapping["nameArFile"] = found
        }
      }
    }
    return mapping
  }

  /// An Arabic name in a document's file name, as HR systems keep scans.
  public struct FileName: Sendable, Equatable {
    public let name: String
    public let number: String?
  }

  /// `arabicNameFromFileName(value)`: "<Arabic name> <employee number>.pdf"
  /// (the number is optional); nil when the name isn't Arabic only.
  public static func arabicNameFromFileName(_ value: String) -> FileName? {
    // /^(.+?)[\s_-]*(\d+)?\s*(?:\(\d+\))?\.([a-z0-9]{2,5})$/i
    let s = Array(WebJS.trim(Money.normalizeDigits(value)).unicodeScalars)
    let isAlnum = { (c: Unicode.Scalar) in
      WebJS.isDigit(c) || (c.value >= 0x41 && c.value <= 0x5A) || (c.value >= 0x61 && c.value <= 0x7A)
    }
    var extStart = s.count
    while extStart > 0 && isAlnum(s[extStart - 1]) { extStart -= 1 }
    let extLength = s.count - extStart
    guard (2...5).contains(extLength), extStart >= 2, s[extStart - 1] == "." else { return nil }
    let dot = extStart - 1
    let isSep = { (c: Unicode.Scalar) in WebJS.isSpace(c) || c == "_" || c == "-" }
    // The shortest name before what is left matches [\s_-]*(\d+)?\s*(\(\d+\))?.
    for split in 1...dot {
      if s[split - 1] == "\n" || s[split - 1] == "\r" || s[split - 1] == "\u{2028}" || s[split - 1] == "\u{2029}" {
        return nil
      }
      var i = split
      while i < dot && isSep(s[i]) { i += 1 }
      let digitsStart = i
      while i < dot && WebJS.isDigit(s[i]) { i += 1 }
      let number = i > digitsStart ? String(String.UnicodeScalarView(s[digitsStart..<i])) : nil
      while i < dot && WebJS.isSpace(s[i]) { i += 1 }
      if i < dot && s[i] == "(" {
        var j = i + 1
        while j < dot && WebJS.isDigit(s[j]) { j += 1 }
        if j > i + 1 && j < dot && s[j] == ")" { i = j + 1 }
      }
      guard i == dot else { continue }
      let raw = String(String.UnicodeScalarView(s[0..<split]))
      var name = String.UnicodeScalarView()
      var gap = false
      for c in raw.unicodeScalars {
        if WebJS.isSpace(c) || c == "_" {
          gap = true
        } else {
          if gap { name.append(" ") }
          gap = false
          name.append(c)
        }
      }
      if gap { name.append(" ") }
      let trimmed = WebJS.trim(String(name))
      let arabic = trimmed.unicodeScalars.contains { $0.value >= 0x0600 && $0.value <= 0x06FF }
      if !arabic || trimmed.unicodeScalars.contains(where: isAlnum) { return nil }
      return FileName(name: trimmed, number: number)
    }
    return nil
  }

  /// `holdsArabicFileNames(values)`: most values are file names made of an Arabic name and a number.
  static func holdsArabicFileNames(_ values: [String]) -> Bool {
    let filled = values.filter { !WebJS.trim($0).isEmpty }
    if filled.isEmpty { return false }
    let named = filled.filter { !(arabicNameFromFileName($0)?.number ?? "").isEmpty }
    return Double(named.count) >= max(1, Double(filled.count) * 0.6)
  }

  // MARK: The file's dates

  /// `textDates(rows, mapping, kind)`: the dates written as text (CSV),
  /// whose way round must be chosen; spreadsheet dates are ISO already.
  public static func textDates(_ rows: [[String]], _ mapping: ColumnMapping, _ kind: ImportKind) -> [String] {
    (dateColumns[kind] ?? []).compactMap { mapping[$0] }.flatMap { index in
      rows.dropFirst().map { index < $0.count ? $0[index] : "" }
    }.filter { value in
      let v = WebJS.trim(value)
      return !v.isEmpty && !ImportFile.isPlainISODate(v)
    }
  }

  /// The page's `guessDateFormat`: how the file writes its dates, or nil to keep the one chosen.
  public static func guessDateFormat(
    _ rows: [[String]], _ mapping: ColumnMapping, _ kind: ImportKind, preferDayFirst: Bool = true
  ) -> ImportFile.DateFormat? {
    let values = textDates(rows, mapping, kind)
    if values.isEmpty { return nil }
    return ImportFile.detectDateFormats(values, preferDayFirst: preferDayFirst).first
  }

  /// Whether the page asks how dates are written: open documents, and employee files with dates as text.
  public static func asksDateFormat(_ kind: ImportKind, _ rows: [[String]], _ mapping: ColumnMapping) -> Bool {
    kind == .documents || (kind == .employees && !textDates(rows, mapping, kind).isEmpty)
  }

  // MARK: Templates

  /// A template to download ("Download template").
  public struct Template: Sendable, Equatable {
    public let fileName: String
    /// The CSV text (RFC 4180, CRLF).
    public let csv: String
    /// The file as the web downloads it: UTF-8 with a byte order mark, so Excel opens it right.
    public var data: Data { Data(("\u{FEFF}" + csv).utf8) }
  }

  /// The page's `template()`: the columns (for employees the usual ones,
  /// not every one the import understands) with their example rows.
  public static func template(
    _ kind: ImportKind, documentType: ImportOptions.DocumentType = .invoice, stockAllowed: Bool = true,
    translator: I18n.Translator = .english
  ) -> Template {
    let rows = kind == .documents && documentType == .bill ? billTemplateRows : (templateRows[kind] ?? [])
    let offered = offered(kind, stockAllowed: stockAllowed)
    let used = kind == .employees ? offered.filter { c in rows.contains { $0[c.key] != nil } } : offered
    let name = "almailbooks-\(kind == .documents ? "open-\(documentType.rawValue)s" : kind.rawValue)-template.csv"
    return Template(
      fileName: name,
      csv: toCsv(used.map { translator.t($0.label) }, rows.map { r in used.map { r[$0.key] ?? "" } }))
  }

  /// `toCsv(headers, rows)` (src/lib/csv.ts) for text cells.
  public static func toCsv(_ headers: [String], _ rows: [[String]]) -> String {
    ([headers] + rows).map { $0.map(escapeCell).joined(separator: ",") }.joined(separator: "\r\n")
  }

  private static func escapeCell(_ value: String) -> String {
    let s = neutralizeFormula(value)
    let special = s.unicodeScalars.contains { $0 == "\"" || $0 == "," || $0 == "\n" || $0 == "\r" }
    return special ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
  }

  /// `neutralizeFormula(text)`: text a spreadsheet would run as a formula
  /// gets an apostrophe in front; plain numbers are left alone.
  public static func neutralizeFormula(_ text: String) -> String {
    guard let first = text.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) else { return text }
    return isPlainNumber(text) ? text : "'" + text
  }

  /// `/^[-+]?(?:\d[\d,]*(?:\.\d+)?|\.\d+)$/`.
  private static func isPlainNumber(_ text: String) -> Bool {
    var s = Array(text.unicodeScalars)
    if let first = s.first, first == "-" || first == "+" { s.removeFirst() }
    guard let head = s.first else { return false }
    if head == "." { return s.count > 1 && s.dropFirst().allSatisfy(WebJS.isDigit) }
    guard WebJS.isDigit(head) else { return false }
    var i = 1
    while i < s.count && (WebJS.isDigit(s[i]) || s[i] == ",") { i += 1 }
    if i == s.count { return true }
    guard s[i] == ".", i + 1 < s.count else { return false }
    return s[(i + 1)...].allSatisfy(WebJS.isDigit)
  }
}
