import Foundation

/// Reading a chosen file for Settings → Import: what it is
/// (`spreadsheetKind`), its text (`decodeCsv`) and its rows (`readImportFile`)
/// from src/features/company/import-columns.ts, and how CSV text, amounts
/// and dates are read (`parseCsvRows`, `parseAmount`, `parseStatementDate`,
/// `detectDateFormats` of src/lib/banking/statement.ts). Excel workbooks
/// are read by `ImportXlsx`.
public enum ImportFile {
  /// The largest file the import takes (`MAX_BYTES`, 5 MB).
  public static let maxBytes = 5 * 1024 * 1024

  /// What a chosen file is (`spreadsheetKind`).
  public enum Kind: String, Sendable {
    case xlsx, xls, text
  }

  /// `spreadsheetKind(bytes, name)`: an Excel workbook (a ZIP archive), an
  /// old binary Excel file, or text (CSV).
  public static func spreadsheetKind(_ bytes: [UInt8], name: String = "") -> Kind {
    if bytes.count >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B && bytes[2] == 0x03 && bytes[3] == 0x04 { return .xlsx }
    if bytes.count >= 4 && bytes[0] == 0xD0 && bytes[1] == 0xCF && bytes[2] == 0x11 && bytes[3] == 0xE0 { return .xls }
    // /\.xls$/i
    let tail = Array(name.unicodeScalars.suffix(4)).map { scalar -> UInt32 in
      (scalar.value >= 0x41 && scalar.value <= 0x5A) ? scalar.value + 0x20 : scalar.value
    }
    if tail == [0x2E, 0x78, 0x6C, 0x73] { return .xls }
    return .text
  }

  /// `readImportFile(data, name)`: the rows of a CSV file or of an Excel
  /// workbook's first sheet, the column names first. Throws the web's
  /// English words (`WriteFailure`) for files it can't read.
  public static func read(_ data: Data, name: String = "") throws -> [[String]] {
    let bytes = [UInt8](data)
    switch spreadsheetKind(bytes, name: name) {
    case .xlsx:
      return try ImportXlsx.read(bytes)
    case .xls:
      throw WriteFailure("Older Excel files (.xls) can’t be read. In Excel, save the file as .xlsx or CSV.")
    case .text:
      return parseCsvRows(decodeCsv(bytes))
    }
  }

  /// What the import needs of a file before its columns are matched: a
  /// row of column names and at least one row of data (the page's check).
  public static func checkRows(_ rows: [[String]]) throws {
    if rows.count < 2 {
      throw WriteFailure("The file needs a row of column names and at least one row of data.")
    }
  }

  // MARK: Text

  /// `decodeCsv(bytes)`: Excel saves "CSV UTF-8" (with a byte order mark),
  /// plain "CSV" in the Windows Arabic code page, and "Unicode text" as
  /// UTF-16; all three are read.
  public static func decodeCsv(_ bytes: [UInt8]) -> String {
    if bytes.count >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE { return utf16(bytes, littleEndian: true) }
    if bytes.count >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF { return utf16(bytes, littleEndian: false) }
    if let text = String(validating: bytes, as: UTF8.self) {
      // TextDecoder leaves out the byte order mark.
      return text.unicodeScalars.first == "\u{FEFF}" ? String(text.unicodeScalars.dropFirst()) : text
    }
    var scalars = String.UnicodeScalarView()
    for byte in bytes {
      let value = byte < 0x80 ? UInt32(byte) : UInt32(windows1256[Int(byte) - 0x80])
      scalars.append(Unicode.Scalar(value) ?? "\u{FFFD}")
    }
    return String(scalars)
  }

  /// `new TextDecoder('utf-16le' | 'utf-16be').decode(bytes)`, its byte order mark left out.
  private static func utf16(_ bytes: [UInt8], littleEndian: Bool) -> String {
    var units: [UInt16] = []
    units.reserveCapacity(bytes.count / 2)
    var index = 2
    while index + 1 < bytes.count {
      let a = UInt16(bytes[index])
      let b = UInt16(bytes[index + 1])
      units.append(littleEndian ? (b << 8 | a) : (a << 8 | b))
      index += 2
    }
    var text = String(decoding: units, as: UTF16.self)
    // A byte left over is a character that can't be read.
    if bytes.count % 2 == 1 { text += "\u{FFFD}" }
    return text
  }

  // MARK: CSV

  /// `parseCsvRows(text, delimiter)`: rows of cells (quotes, doubled quotes,
  /// CRLF; `,` `;` or tab). A quote opens a quoted value only at the start of
  /// a cell (after spaces at most); elsewhere it is part of the text, as in
  /// `Monitor 27"`. The delimiter is the one the first line uses most,
  /// unless one is given. Cells are trimmed; empty rows are left out.
  public static func parseCsvRows(_ text: String, delimiter: Unicode.Scalar? = nil) -> [[String]] {
    var clean = Array(text.unicodeScalars)
    if clean.first == "\u{FEFF}" { clean.removeFirst() }
    let separator = delimiter ?? lineDelimiter(firstLine(clean))
    var rows: [[String]] = []
    var row: [String] = []
    var cell = String.UnicodeScalarView()
    var quoted = false
    // The cell had a quoted part: later quotes are text.
    var wasQuoted = false
    let blank = { (value: String.UnicodeScalarView) in value.allSatisfy(WebJS.isSpace) }
    var i = 0
    while i < clean.count {
      let c = clean[i]
      if quoted {
        if c == "\"" && i + 1 < clean.count && clean[i + 1] == "\"" {
          cell.append("\"")
          i += 1
        } else if c == "\"" {
          quoted = false
        } else {
          cell.append(c)
        }
      } else if c == "\"" && !wasQuoted && blank(cell) {
        quoted = true
        wasQuoted = true
        cell = String.UnicodeScalarView()
      } else if c == separator {
        row.append(String(cell))
        cell = String.UnicodeScalarView()
        wasQuoted = false
      } else if c == "\n" || c == "\r" {
        if c == "\r" && i + 1 < clean.count && clean[i + 1] == "\n" { i += 1 }
        row.append(String(cell))
        rows.append(row)
        row = []
        cell = String.UnicodeScalarView()
        wasQuoted = false
      } else {
        cell.append(c)
      }
      i += 1
    }
    if !cell.isEmpty || !row.isEmpty {
      row.append(String(cell))
      rows.append(row)
    }
    return rows.map { $0.map(WebJS.trim) }.filter { $0.contains { !$0.isEmpty } }
  }

  /// `text.split(/\r?\n/, 1)[0]`.
  private static func firstLine(_ scalars: [Unicode.Scalar]) -> [Unicode.Scalar] {
    guard let newline = scalars.firstIndex(of: "\n") else { return scalars }
    var end = newline
    if end > 0 && scalars[end - 1] == "\r" { end -= 1 }
    return Array(scalars[..<end])
  }

  /// `count(text, char)`: the delimiters outside quoted parts.
  private static func count(_ line: [Unicode.Scalar], _ char: Unicode.Scalar) -> Int {
    var total = 0
    var i = 0
    while i < line.count {
      if line[i] == "\"", let close = line[(i + 1)...].firstIndex(of: "\"") {
        i = close + 1
        continue
      }
      if line[i] == char { total += 1 }
      i += 1
    }
    return total
  }

  private static let delimiters: [Unicode.Scalar] = [",", ";", "\t"]

  /// `lineDelimiter(line)`: the one used most, a comma when none is.
  private static func lineDelimiter(_ line: [Unicode.Scalar]) -> Unicode.Scalar {
    delimiters.reduce(",") { best, d in count(line, d) > count(line, best) ? d : best }
  }

  // MARK: Dates

  /// How dates are written in a file (`DateFormat`).
  public enum DateFormat: String, CaseIterable, Sendable {
    case isoDate = "yyyy-MM-dd"
    case dayFirst = "dd/MM/yyyy"
    case monthFirst = "MM/dd/yyyy"
    case dotted = "dd.MM.yyyy"
    case dashed = "dd-MM-yyyy"
    case monthName = "d MMM yyyy"
    case compact = "yyyyMMdd"

    /// `DATE_FORMATS`, in the web's order, with their labels (English keys
    /// where the label has words: translate those with `t`).
    public static let choices: [(format: DateFormat, label: String)] = [
      (.dayFirst, "31/12/2026 (day first)"), (.monthFirst, "12/31/2026 (month first)"), (.isoDate, "2026-12-31"),
      (.dotted, "31.12.2026"), (.dashed, "31-12-2026"), (.monthName, "31 Dec 2026"), (.compact, "20261231"),
    ]
  }

  private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
  // Month names as Kuwaiti banks print them in Arabic.
  private static let arabicMonths: [[String]] = [
    ["يناير"], ["فبراير"], ["مارس"], ["أبريل", "ابريل", "إبريل"], ["مايو"], ["يونيو"], ["يوليو"], ["أغسطس", "اغسطس"],
    ["سبتمبر"], ["أكتوبر", "اكتوبر"], ["نوفمبر"], ["ديسمبر"],
  ]

  private static func monthIndex(_ name: String) -> Int? {
    if let arabic = arabicMonths.firstIndex(where: { $0.contains(name) }) { return arabic }
    return months.firstIndex(of: WebJS.prefix(name, 3).lowercased())
  }

  /// `iso(y, m, d)`: two-figure years are this century's.
  private static func iso(_ y: Int, _ m: Int, _ d: Int) -> String? {
    let year = y < 100 ? 2000 + y : y
    let value = "\(year)-\(WebJS.padStart(String(m), 2))-\(WebJS.padStart(String(d), 2))"
    return ISODates.isISODate(value) ? value : nil
  }

  /// A run of ASCII digits from `start`: its end.
  private static func digits(_ s: [Unicode.Scalar], from start: Int) -> Int {
    var end = start
    while end < s.count && WebJS.isDigit(s[end]) { end += 1 }
    return end
  }

  private static func number(_ s: [Unicode.Scalar], _ range: Range<Int>) -> Int {
    range.reduce(0) { $0 * 10 + Int(s[$1].value - 0x30) }
  }

  /// `.` of a regular expression: anything but a line terminator.
  private static func isLineTerminator(_ scalar: Unicode.Scalar) -> Bool {
    scalar == "\n" || scalar == "\r" || scalar == "\u{2028}" || scalar == "\u{2029}"
  }

  /// `(?:<lead>.*)?$` from `at`: the end, or a lead scalar and no line terminator after it.
  private static func endsWithTail(_ s: [Unicode.Scalar], at: Int, lead: (Unicode.Scalar) -> Bool) -> Bool {
    if at == s.count { return true }
    return lead(s[at]) && !s[(at + 1)...].contains(where: isLineTerminator)
  }

  /// `parseStatementDate(value, format)`: yyyy-MM-dd, or nil when the text doesn't fit the format.
  public static func parseDate(_ value: String, _ format: DateFormat) -> String? {
    let s = Array(WebJS.trim(Money.normalizeDigits(value)).unicodeScalars)
    switch format {
    case .isoDate:
      // /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T\s].*)?$/
      guard s.count >= 8, digits(s, from: 0) >= 4, s[4] == "-" else { return nil }
      let monthEnd = digits(s, from: 5)
      guard (6...7).contains(monthEnd), monthEnd < s.count, s[monthEnd] == "-" else { return nil }
      let dayEnd = digits(s, from: monthEnd + 1)
      guard (1...2).contains(dayEnd - monthEnd - 1) else { return nil }
      guard endsWithTail(s, at: dayEnd, lead: { $0 == "T" || WebJS.isSpace($0) }) else { return nil }
      return iso(number(s, 0..<4), number(s, 5..<monthEnd), number(s, (monthEnd + 1)..<dayEnd))
    case .compact:
      // /^(\d{4})(\d{2})(\d{2})/
      guard s.count >= 8, digits(s, from: 0) >= 8 else { return nil }
      return iso(number(s, 0..<4), number(s, 4..<6), number(s, 6..<8))
    case .dayFirst, .monthFirst, .dotted, .dashed:
      // /^(\d{1,2})<sep>(\d{1,2})<sep>(\d{2}|\d{4})(?:\s.*)?$/
      let sep: Unicode.Scalar = format == .dotted ? "." : format == .dashed ? "-" : "/"
      let first = digits(s, from: 0)
      guard (1...2).contains(first), first < s.count, s[first] == sep else { return nil }
      let second = digits(s, from: first + 1)
      guard (1...2).contains(second - first - 1), second < s.count, s[second] == sep else { return nil }
      let year = digits(s, from: second + 1)
      let length = year - second - 1
      guard length == 2 || length == 4, endsWithTail(s, at: year, lead: WebJS.isSpace) else { return nil }
      let a = number(s, 0..<first)
      let b = number(s, (first + 1)..<second)
      let y = number(s, (second + 1)..<year)
      return format == .monthFirst ? iso(y, a, b) : iso(y, b, a)
    case .monthName:
      // /^(\d{1,2})[\s-](\p{L}{3,9})[\s-](\d{2}|\d{4})$/u
      let isGap = { (c: Unicode.Scalar) in WebJS.isSpace(c) || c == "-" }
      let first = digits(s, from: 0)
      guard (1...2).contains(first), first < s.count, isGap(s[first]) else { return nil }
      var end = first + 1
      while end < s.count && isLetter(s[end]) { end += 1 }
      guard (3...9).contains(end - first - 1), end < s.count, isGap(s[end]) else { return nil }
      let year = digits(s, from: end + 1)
      let length = year - end - 1
      guard length == 2 || length == 4, year == s.count else { return nil }
      let name = String(String.UnicodeScalarView(s[(first + 1)..<end]))
      guard let month = monthIndex(name) else { return nil }
      return iso(number(s, (end + 1)..<year), month + 1, number(s, 0..<first))
    }
  }

  /// `\p{L}`.
  static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
    default: false
    }
  }

  /// `\p{L}` or `\p{N}`.
  static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber,
      .letterNumber, .otherNumber:
      true
    default: false
    }
  }

  /// `readFileDate(value, format)`: yyyy-MM-dd as Excel's own date cells are
  /// read, whatever the format chosen for dates written as text; else as
  /// the file writes dates.
  public static func readFileDate(_ value: String, _ format: DateFormat) -> String? {
    let v = WebJS.trim(Money.normalizeDigits(value))
    if isPlainISODate(v) && ISODates.isISODate(v) { return v }
    return parseDate(v, format)
  }

  /// `/^\d{4}-\d{2}-\d{2}$/`.
  static func isPlainISODate(_ text: String) -> Bool {
    let s = Array(text.unicodeScalars)
    guard s.count == 10, s[4] == "-", s[7] == "-" else { return false }
    return [0, 1, 2, 3, 5, 6, 8, 9].allSatisfy { WebJS.isDigit(s[$0]) }
  }

  /// `/^\d{4}-\d{2}-\d{2}/`: the first ten characters, when they are such a date.
  static func leadingISODate(_ text: String) -> String? {
    let head = String(String.UnicodeScalarView(text.unicodeScalars.prefix(10)))
    return isPlainISODate(head) ? head : nil
  }

  /// `detectDateFormats(values, preferDayFirst)`: the formats that read
  /// every filled value; month-first ones first unless day first is preferred.
  public static func detectDateFormats(_ values: [String], preferDayFirst: Bool = true) -> [DateFormat] {
    let filled = values.filter { !WebJS.trim($0).isEmpty }
    if filled.isEmpty { return [] }
    var order = DateFormat.choices.map(\.format)
    if !preferDayFirst, let index = order.firstIndex(of: .monthFirst) {
      order.insert(order.remove(at: index), at: 0)
    }
    return order.filter { format in filled.allSatisfy { parseDate($0, format) != nil } }
  }

  // MARK: Amounts

  /// `parseAmount(value)` of a statement: amounts as banks and books write
  /// them (currency signs, thousands separators, decimal commas, minus
  /// signs before or after, brackets, CR/DR, مدين/دائن); nil when it isn't one.
  public static func parseAmount(_ value: String) -> Double? {
    var v = Array(Money.normalizeDigits(value).unicodeScalars).filter { scalar in
      !(WebJS.isSpace(scalar) || scalar == "\u{00A0}" || scalar == "\u{200E}" || scalar == "\u{200F}"
        || scalar == "\u{061C}")
    }
    if v.isEmpty { return nil }
    var negative = false
    let debit = Array("مدين".unicodeScalars)
    let credit = Array("دائن".unicodeScalars)
    // Arabic statements mark debits and credits with words: مدين (debit) / دائن (credit).
    if find(v, debit) != nil { negative = true }
    v = removing(v) { s, i in starts(s, i, debit) ? debit.count : starts(s, i, credit) ? credit.count : 0 }
    if v.count >= 2, upper(v[v.count - 2]) == "D", upper(v[v.count - 1]) == "R" {
      negative.toggle()
      v.removeLast(2)
    } else if v.count >= 2, upper(v[v.count - 2]) == "C", upper(v[v.count - 1]) == "R" {
      v.removeLast(2)
    }
    // Kuwaiti dinar signs contain dots ("د.ك.", "K.D."); they go before the
    // dots are read as separators.
    v = removing(v, dinarSign)
    // Other currency signs and codes (KWD, KD, $, AED…).
    v = v.filter { WebJS.isDigit($0) || ".,()+-".unicodeScalars.contains($0) }
    if v.count >= 2, v.first == "(", v.last == ")" {
      negative.toggle()
      v = Array(v.dropFirst().dropLast())
    }
    if v.last == "-" {
      negative.toggle()
      v.removeLast()
    }
    if v.first == "-" {
      negative.toggle()
      v.removeFirst()
    } else if v.first == "+" {
      v.removeFirst()
    }
    // /^(\d[\d.,]*|[.,]\d+)$/
    guard let head = v.first else { return nil }
    if WebJS.isDigit(head) {
      guard v.allSatisfy({ WebJS.isDigit($0) || $0 == "." || $0 == "," }) else { return nil }
    } else {
      guard head == "." || head == ",", v.count > 1, v.dropFirst().allSatisfy(WebJS.isDigit) else { return nil }
    }
    let lastDot = v.lastIndex(of: ".")
    let lastComma = v.lastIndex(of: ",")
    var normal: [Unicode.Scalar]
    if let dot = lastDot, let comma = lastComma {
      // The separator that comes last is the decimal one.
      normal =
        comma > dot
        ? replacingFirst(v.filter { $0 != "." }, ",", with: ".")
        : v.filter { $0 != "," }
    } else if let comma = lastComma {
      let decimals = v.count - comma - 1
      // "0,250" is a decimal comma; "12,500" is twelve thousand five hundred.
      let leadingZero = v.first == "," || (v.count > 1 && v[0] == "0" && v[1] == ",")
      let decimalComma = v.filter { $0 == "," }.count == 1 && (decimals != 3 || leadingZero)
      normal = decimalComma ? replacingFirst(v, ",", with: ".") : v.filter { $0 != "," }
    } else {
      normal = v.filter { $0 == "." }.count > 1 ? v.filter { $0 != "." } : v
    }
    guard let n = jsNumber(normal), n.isFinite else { return nil }
    return negative ? -n : n
  }

  /// `Number(text)` for digits with at most one ".", which may start or end it.
  private static func jsNumber(_ scalars: [Unicode.Scalar]) -> Double? {
    var text = String(String.UnicodeScalarView(scalars))
    if text.hasPrefix(".") { text = "0" + text }
    if text.hasSuffix(".") { text += "0" }
    if text.isEmpty { return 0 }
    return Double(text)
  }

  private static func upper(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
    (scalar.value >= 0x61 && scalar.value <= 0x7A) ? Unicode.Scalar(scalar.value - 0x20)! : scalar
  }

  /// `/د\.?ك\.?|دينار(?:كويتي)?|فلس|K\.D\.?/gi` at `i`: how many scalars it takes (0 when none).
  private static func dinarSign(_ s: [Unicode.Scalar], _ i: Int) -> Int {
    if s[i] == "\u{062F}" {
      var j = i + 1
      if j < s.count && s[j] == "." { j += 1 }
      if j < s.count && s[j] == "\u{0643}" {
        j += 1
        if j < s.count && s[j] == "." { j += 1 }
        return j - i
      }
      let dinar = Array("دينار".unicodeScalars)
      if starts(s, i, dinar) {
        let kuwaiti = Array("كويتي".unicodeScalars)
        return dinar.count + (starts(s, i + dinar.count, kuwaiti) ? kuwaiti.count : 0)
      }
      return 0
    }
    if starts(s, i, Array("فلس".unicodeScalars)) { return 3 }
    if upper(s[i]) == "K", i + 2 < s.count, s[i + 1] == ".", upper(s[i + 2]) == "D" {
      return i + 3 < s.count && s[i + 3] == "." ? 4 : 3
    }
    return 0
  }

  private static func starts(_ s: [Unicode.Scalar], _ i: Int, _ word: [Unicode.Scalar]) -> Bool {
    i + word.count <= s.count && Array(s[i..<(i + word.count)]) == word
  }

  private static func find(_ s: [Unicode.Scalar], _ word: [Unicode.Scalar]) -> Int? {
    guard !word.isEmpty, s.count >= word.count else { return nil }
    return (0...(s.count - word.count)).first { starts(s, $0, word) }
  }

  /// A global replace by '': `match(s, i)` says how many scalars a match at `i` takes.
  private static func removing(_ s: [Unicode.Scalar], _ match: ([Unicode.Scalar], Int) -> Int) -> [Unicode.Scalar] {
    var out: [Unicode.Scalar] = []
    var i = 0
    while i < s.count {
      let taken = match(s, i)
      if taken > 0 {
        i += taken
      } else {
        out.append(s[i])
        i += 1
      }
    }
    return out
  }

  private static func replacingFirst(_ s: [Unicode.Scalar], _ old: Unicode.Scalar, with new: Unicode.Scalar)
    -> [Unicode.Scalar]
  {
    var out = s
    if let index = out.firstIndex(of: old) { out[index] = new }
    return out
  }
}
