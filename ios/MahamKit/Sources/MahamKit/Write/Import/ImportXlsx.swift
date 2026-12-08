import Foundation

/// Reads the first sheet of an Excel workbook (.xlsx) into rows of text,
/// without a library, as src/lib/xlsx.ts does in the browser: the ZIP
/// archive is opened here (with its own inflate) and its XML read by a
/// small reader of the parts Excel writes.
///
/// Cells come out as the import reads CSV files: dates as ISO dates
/// (yyyy-MM-dd), numbers as plain numbers ("1250.75", no thousands
/// separators), TRUE/FALSE, and text trimmed. Rows with nothing in them are
/// left out, so the first row is the header row.
public enum ImportXlsx {
  /// Parts bigger than this are refused (a 5 MB file never needs more).
  static let maxPartBytes = 200 * 1024 * 1024

  static let invalid = WriteFailure("This file is not a valid Excel workbook.")
  static let tooLarge = WriteFailure("This workbook is too large to import.")
  static let noSheets = WriteFailure("This workbook has no sheets.")

  /// `isZip(bytes)`: an .xlsx file is a ZIP archive.
  public static func isZip(_ bytes: [UInt8]) -> Bool {
    bytes.count > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B && bytes[2] == 3 && bytes[3] == 4
  }

  /// `readXlsx(data)`: the rows of the first sheet that isn't hidden.
  public static func read(_ bytes: [UInt8]) throws -> [[String]] { try readSheet(bytes).rows }

  /// `readXlsxSheet(data)`: the first sheet's name and rows.
  public static func readSheet(_ bytes: [UInt8]) throws -> (name: String, rows: [[String]]) {
    if !isZip(bytes) { throw invalid }
    let archive = try Archive(bytes)

    let root = try relationships(archive, "")
    let workbookPath =
      root.first { $0.type.hasSuffix("/officeDocument") }?.target
      ?? (archive.has("xl/workbook.xml") ? "xl/workbook.xml" : nil)
    guard let workbookPath, let workbookText = try archive.text(workbookPath), !workbookText.isEmpty else {
      throw invalid
    }
    let workbook = try XmlReader.parse(workbookText)
    let props = workbook.descendants("workbookPr").first
    let date1904 = ["1", "true"].contains(props?.attribute("date1904") ?? "")
    let sheets = workbook.descendants("sheet")
    guard let sheet = sheets.first(where: { !($0.attribute("state") ?? "").lowercased().contains("hidden") }) ?? sheets.first
    else { throw noSheets }

    let rels = try relationships(archive, workbookPath)
    let sheetId = sheet.relationId
    let index = sheets.firstIndex { $0 === sheet } ?? 0
    let sheetPath =
      rels.first { $0.id == sheetId }?.target ?? resolvePath(workbookPath, "worksheets/sheet\(index + 1).xml")
    func partOf(_ type: String, _ fallback: String) -> String {
      rels.first { $0.type.hasSuffix("/\(type)") }?.target ?? resolvePath(workbookPath, fallback)
    }

    // Shared strings.
    var strings: [String] = []
    if let shared = try archive.text(partOf("sharedStrings", "sharedStrings.xml")), !shared.isEmpty {
      strings = try XmlReader.parse(shared).descendants("si").map(stringItem)
    }

    // Which cell styles show dates.
    var dateStyles = Set<Int>()
    if let stylesText = try archive.text(partOf("styles", "styles.xml")), !stylesText.isEmpty {
      let styles = try XmlReader.parse(stylesText)
      var formats: [Double: String] = [:]
      for f in styles.descendants("numFmt") {
        formats[number(f.attribute("numFmtId"))] = f.attribute("formatCode") ?? ""
      }
      if let cellXfs = styles.descendants("cellXfs").first {
        for (index, xf) in cellXfs.children("xf").enumerated() {
          let id = number(xf.attribute("numFmtId") ?? "0")
          if isDateFormat(id, formats[id]) { dateStyles.insert(index) }
        }
      }
    }

    guard let sheetText = try archive.text(sheetPath) else { throw noSheets }
    var rows: [[String]] = []
    for row in try XmlReader.parse(sheetText).descendants("row") {
      var values: [String] = []
      var next = 0
      for cell in row.children("c") {
        let column = columnIndex(cell.attribute("r")) ?? next
        next = column + 1
        let type = cell.attribute("t") ?? "n"
        let v = cell.children("v").first?.textContent ?? ""
        var value = ""
        switch type {
        case "s":
          let at = number(v)
          if at >= 0 && at.rounded() == at && at < Double(strings.count) { value = strings[Int(at)] }
        case "inlineStr":
          value = cell.children("is").first.map(stringItem) ?? ""
        case "str":
          value = unescapeText(v)
        case "b":
          value = v == "1" ? "TRUE" : v == "0" ? "FALSE" : ""
        case "e":
          value = ""
        case "d":
          value = ImportFile.leadingISODate(v) ?? v
        default:
          if !v.isEmpty {
            let n = number(v)
            if !n.isFinite {
              value = v
            } else if abs(n) < 1e8, dateStyles.contains(Int(exactly: number(cell.attribute("s") ?? "0")) ?? -1) {
              // Excel's last date is serial 2,958,465: a longer number in a date cell (an ID typed
              // there) is read as the number it is.
              value = serialToISODate(n, date1904: date1904)
            } else {
              value = formatNumber(n)
            }
          }
        }
        while values.count < column { values.append("") }
        if column < values.count { values[column] = WebJS.trim(value) } else { values.append(WebJS.trim(value)) }
      }
      if values.contains(where: { !$0.isEmpty }) { rows.append(values) }
    }
    return (sheet.attribute("name") ?? "", rows)
  }

  /// `Number(text)` (null as 0).
  private static func number(_ text: String?) -> Double {
    guard let text else { return 0 }
    return WebJS.toNumber(.string(text))
  }

  // MARK: Numbers and dates

  /// Built-in number formats that show a date (time-only ones stay numbers).
  private static let builtInDates: Set<Double> = [
    14, 15, 16, 17, 22, 27, 28, 29, 30, 31, 34, 35, 36, 50, 51, 52, 53, 54, 57, 58,
  ]

  /// `isDateFormat(id, code)`: it has a day or year once quoted text is removed.
  public static func isDateFormat(_ id: Double, _ code: String?) -> Bool {
    if builtInDates.contains(id) { return true }
    guard let code, !code.isEmpty else { return false }
    var bare: [Unicode.Scalar] = []
    let s = Array(code.unicodeScalars)
    // /"[^"]*"/g
    var i = 0
    var unquoted: [Unicode.Scalar] = []
    while i < s.count {
      if s[i] == "\"", let close = s[(i + 1)...].firstIndex(of: "\"") {
        i = close + 1
        continue
      }
      unquoted.append(s[i])
      i += 1
    }
    // /\\./g
    i = 0
    var unescaped: [Unicode.Scalar] = []
    while i < unquoted.count {
      if unquoted[i] == "\\", i + 1 < unquoted.count, !isLineTerminator(unquoted[i + 1]) {
        i += 2
        continue
      }
      unescaped.append(unquoted[i])
      i += 1
    }
    // /\[[^\]]*\]/g
    i = 0
    while i < unescaped.count {
      if unescaped[i] == "[", let close = unescaped[(i + 1)...].firstIndex(of: "]") {
        i = close + 1
        continue
      }
      bare.append(unescaped[i])
      i += 1
    }
    // Only the first section (positive numbers) decides.
    let first = bare.split(separator: ";", omittingEmptySubsequences: false).first ?? []
    return first.contains { "dDyY".unicodeScalars.contains($0) }
  }

  private static func isLineTerminator(_ scalar: Unicode.Scalar) -> Bool {
    scalar == "\n" || scalar == "\r" || scalar == "\u{2028}" || scalar == "\u{2029}"
  }

  /// `serialToISODate(serial, date1904)`: serial 1 is 1 January 1900 (Excel
  /// counts a 29 February 1900 that never was); 0 and below fall before it.
  public static func serialToISODate(_ serial: Double, date1904: Bool = false) -> String {
    // To the nearest second: times are stored as fractions of a day.
    let days = Int((IwMoney.jsRound(serial * 86_400) / 86_400).rounded(.down))
    let start: (Int, Int, Int)
    if date1904 {
      start = (1904, 1, 1)
    } else if days >= 61 || days <= 0 {
      start = (1899, 12, 30)
    } else {
      start = (1899, 12, 31)
    }
    // `toISOString()` writes years past 9999 as +YYYYYY; the first ten characters are kept.
    return WebJS.prefix(civil(daysFromCivil(start.0, start.1, start.2) + days), 10)
  }

  /// Days since 1970-01-01 of a proleptic Gregorian date.
  private static func daysFromCivil(_ y: Int, _ m: Int, _ d: Int) -> Int {
    let year = m <= 2 ? y - 1 : y
    let era = (year >= 0 ? year : year - 399) / 400
    let yoe = year - era * 400
    let doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era * 146_097 + doe - 719_468
  }

  /// The yyyy-MM-dd of a day number (`toISOString().slice(0, 10)`).
  private static func civil(_ days: Int) -> String {
    let z = days + 719_468
    let era = (z >= 0 ? z : z - 146_096) / 146_097
    let doe = z - era * 146_097
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let d = doy - (153 * mp + 2) / 5 + 1
    let m = mp < 10 ? mp + 3 : mp - 9
    let y = yoe + era * 400 + (m <= 2 ? 1 : 0)
    let year = y >= 0 && y <= 9999 ? WebJS.padStart(String(y), 4) : (y < 0 ? "-" : "+") + WebJS.padStart(String(abs(y)), 6)
    return "\(year)-\(WebJS.padStart(String(m), 2))-\(WebJS.padStart(String(d), 2))"
  }

  /// `formatNumber(value)`: as Excel shows it at most, 15 significant
  /// digits, no exponent for normal sizes.
  public static func formatNumber(_ value: Double) -> String {
    if !value.isFinite { return "" }
    if value.rounded(.towardZero) == value && abs(value) < 1e21 { return WebJS.numberString(value) }
    return WebJS.numberString(toPrecision15(value))
  }

  /// `Number(value.toPrecision(15))`: rounded to 15 significant digits,
  /// halves away from zero, as JavaScript rounds the exact value.
  private static func toPrecision15(_ value: Double) -> Double {
    // 41 significant digits of the exact value tell the 16th digit and what follows it.
    let exact = String(format: "%.40e", abs(value))
    let parts = exact.split(separator: "e")
    guard parts.count == 2, var exponent = Int(parts[1]) else { return value }
    var digits = parts[0].unicodeScalars.filter(WebJS.isDigit).map { Int($0.value - 48) }
    guard digits.count > 15 else { return value }
    let up = digits[15] >= 5
    digits = Array(digits.prefix(15))
    if up {
      var i = 14
      while i >= 0 {
        if digits[i] == 9 {
          digits[i] = 0
          i -= 1
        } else {
          digits[i] += 1
          break
        }
      }
      if i < 0 {
        digits.insert(1, at: 0)
        digits.removeLast()
        exponent += 1
      }
    }
    let mantissa = "\(digits[0])." + digits.dropFirst().map(String.init).joined()
    let rounded = Double("\(value < 0 ? "-" : "")\(mantissa)e\(exponent)") ?? value
    return rounded == 0 ? 0 : rounded
  }

  /// `columnIndex(ref)`: "A1" is 0, "AB7" is 27; nil without letters.
  static func columnIndex(_ ref: String?) -> Int? {
    let s = Array((ref ?? "").unicodeScalars)
    let isLetter = { (c: Unicode.Scalar) in (c.value >= 0x41 && c.value <= 0x5A) || (c.value >= 0x61 && c.value <= 0x7A) }
    let letters = s.prefix(while: isLetter)
    if letters.isEmpty || !s.dropFirst(letters.count).allSatisfy(WebJS.isDigit) { return nil }
    return letters.reduce(0) { $0 * 26 + Int(($1.value | 0x20) - 0x60) } - 1
  }

  // MARK: Text

  /// `unescapeText(text)`: Excel escapes some characters as _xHHHH_ (_x000D_ for a carriage return).
  static func unescapeText(_ text: String) -> String {
    let s = Array(text.unicodeScalars)
    var units: [UInt16] = []
    var i = 0
    func hex(_ at: Int) -> UInt16? {
      guard at + 7 <= s.count, s[at] == "_", s[at + 1] == "x", s[at + 6] == "_" else { return nil }
      var value: UInt16 = 0
      for c in s[(at + 2)..<(at + 6)] {
        guard let digit = Int(String(c), radix: 16) else { return nil }
        value = value * 16 + UInt16(digit)
      }
      return value
    }
    while i < s.count {
      if let code = hex(i) {
        units.append(code)
        i += 7
      } else {
        units.append(contentsOf: String(s[i]).utf16)
        i += 1
      }
    }
    return String(decoding: units, as: UTF16.self)
  }

  /// `stringItem(element)`: plain <t>, or rich text runs, without phonetic guides.
  static func stringItem(_ element: XmlElement) -> String {
    var text = ""
    for child in element.elements {
      if child.localName == "t" {
        text += child.textContent
      } else if child.localName == "r" {
        for run in child.children("t") { text += run.textContent }
      }
    }
    return unescapeText(text)
  }

  /// `resolvePath(base, target)`: a part's path from the part it is named in.
  static func resolvePath(_ base: String, _ target: String) -> String {
    if target.hasPrefix("/") { return String(target.dropFirst()) }
    var parts = base.components(separatedBy: "/").dropLast().map { $0 }
    for piece in target.components(separatedBy: "/") {
      if piece == ".." {
        if !parts.isEmpty { parts.removeLast() }
      } else if !piece.isEmpty && piece != "." {
        parts.append(piece)
      }
    }
    return parts.joined(separator: "/")
  }

  struct Relationship {
    let id: String
    let type: String
    let target: String
  }

  /// `relationships(archive, partPath)`: what a part links to (its .rels).
  static func relationships(_ archive: Archive, _ partPath: String) throws -> [Relationship] {
    let slash = partPath.lastIndex(of: "/")
    let folder = slash.map { String(partPath[...$0]) } ?? ""
    let file = slash.map { String(partPath[partPath.index(after: $0)...]) } ?? partPath
    guard let text = try archive.text("\(folder)_rels/\(file).rels"), !text.isEmpty else { return [] }
    return try XmlReader.parse(text).descendants("Relationship").map {
      Relationship(
        id: $0.attribute("Id") ?? "", type: $0.attribute("Type") ?? "",
        target: resolvePath(partPath, $0.attribute("Target") ?? ""))
    }
  }

  // MARK: The archive

  /// The entries of a ZIP archive and their contents (`Archive`, `zipEntries`).
  struct Archive {
    struct Entry {
      var name: String
      var method: Int
      var flags: Int
      var compressedSize: Int
      var size: Int
      var offset: Int
    }

    let bytes: [UInt8]
    private(set) var entries: [String: Entry] = [:]
    private(set) var lowerCase: [String: String] = [:]

    init(_ bytes: [UInt8]) throws {
      self.bytes = bytes
      func u16(_ at: Int) throws -> Int {
        guard at >= 0, at + 2 <= bytes.count else { throw ImportXlsx.invalid }
        return Int(bytes[at]) | Int(bytes[at + 1]) << 8
      }
      func u32(_ at: Int) throws -> Int {
        guard at >= 0, at + 4 <= bytes.count else { throw ImportXlsx.invalid }
        return try u16(at) | (try u16(at + 2)) << 16
      }
      func u64(_ at: Int) throws -> Int {
        let low = try u32(at)
        let high = try u32(at + 4)
        return high << 32 | low
      }
      var end = -1
      // The end record is 22 bytes plus a comment of up to 64 KB.
      var at = bytes.count - 22
      while at >= max(0, bytes.count - 22 - 65_535) {
        if try u32(at) == 0x0605_4B50 {
          end = at
          break
        }
        at -= 1
      }
      if end < 0 { throw ImportXlsx.invalid }
      var count = try u16(end + 10)
      var offset = try u32(end + 16)
      let locator = end >= 20 ? try u32(end - 20) : 0
      if (count == 0xFFFF || offset == 0xFFFF_FFFF) && locator == 0x0706_4B50 {
        let record = try u64(end - 12)
        if (try? u32(record)) == 0x0606_4B50 {
          count = try u64(record + 32)
          offset = try u64(record + 48)
        }
      }
      var position = offset
      var i = 0
      while i < count && position + 46 <= bytes.count {
        if try u32(position) != 0x0201_4B50 { break }
        let nameLength = try u16(position + 28)
        let extraLength = try u16(position + 30)
        let commentLength = try u16(position + 32)
        let nameEnd = min(bytes.count, position + 46 + nameLength)
        var entry = Entry(
          name: String(decoding: bytes[min(nameEnd, position + 46)..<nameEnd], as: UTF8.self),
          method: try u16(position + 10), flags: try u16(position + 8), compressedSize: try u32(position + 20),
          size: try u32(position + 24), offset: try u32(position + 42))
        // ZIP64: sizes and offsets that don't fit 32 bits are in an extra field.
        var extra = position + 46 + nameLength
        let extraEnd = extra + extraLength
        while extra + 4 <= extraEnd {
          let id = try u16(extra)
          let length = try u16(extra + 2)
          if id == 0x0001 {
            var field = extra + 4
            if entry.size == 0xFFFF_FFFF {
              entry.size = try u64(field)
              field += 8
            }
            if entry.compressedSize == 0xFFFF_FFFF {
              entry.compressedSize = try u64(field)
              field += 8
            }
            if entry.offset == 0xFFFF_FFFF { entry.offset = try u64(field) }
          }
          extra += 4 + length
        }
        var name = entry.name.replacingOccurrences(of: "\\", with: "/")
        if name.hasPrefix("/") { name.removeFirst() }
        entries[name] = entry
        lowerCase[name.lowercased()] = name
        position = extraEnd + commentLength
        i += 1
      }
    }

    func has(_ path: String) -> Bool { entries[path] != nil || lowerCase[path.lowercased()] != nil }

    /// A part's text (UTF-8), or nil when the archive doesn't have it.
    func text(_ path: String) throws -> String? {
      guard let entry = entries[path] ?? entries[lowerCase[path.lowercased()] ?? ""] else { return nil }
      if entry.flags & 1 != 0 {
        throw WriteFailure("This workbook is protected with a password. Remove the password and try again.")
      }
      if entry.size > ImportXlsx.maxPartBytes { throw ImportXlsx.tooLarge }
      let o = entry.offset
      guard o >= 0, o + 30 <= bytes.count,
        bytes[o] == 0x50, bytes[o + 1] == 0x4B, bytes[o + 2] == 0x03, bytes[o + 3] == 0x04
      else { throw ImportXlsx.invalid }
      let start = o + 30 + (Int(bytes[o + 26]) | Int(bytes[o + 27]) << 8) + (Int(bytes[o + 28]) | Int(bytes[o + 29]) << 8)
      let from = min(start, bytes.count)
      let raw = bytes[from..<min(bytes.count, max(from, start + entry.compressedSize))]
      let data: [UInt8]
      switch entry.method {
      case 0: data = Array(raw)
      case 8: data = try Inflate.inflate(raw, limit: ImportXlsx.maxPartBytes)
      default: throw ImportXlsx.invalid
      }
      let text = String(decoding: data, as: UTF8.self)
      return text.unicodeScalars.first == "\u{FEFF}" ? String(text.unicodeScalars.dropFirst()) : text
    }
  }
}

// MARK: - Inflate

/// Raw DEFLATE (RFC 1951), as `DecompressionStream('deflate-raw')` reads it.
enum Inflate {
  private struct Bits {
    let bytes: ArraySlice<UInt8>
    var position: Int
    var buffer: UInt32 = 0
    var count = 0

    init(_ bytes: ArraySlice<UInt8>) {
      self.bytes = bytes
      position = bytes.startIndex
    }

    mutating func take(_ need: Int) throws -> Int {
      var value = buffer
      while count < need {
        guard position < bytes.endIndex else { throw ImportXlsx.invalid }
        value |= UInt32(bytes[position]) << UInt32(count)
        position += 1
        count += 8
      }
      buffer = need == 32 ? 0 : value >> UInt32(need)
      count -= need
      return Int(value & ((1 << UInt32(need)) - 1))
    }
  }

  /// A canonical Huffman code: how many codes of each length, and the symbols in order.
  private struct Huffman {
    var counts = [Int](repeating: 0, count: 16)
    var symbols: [Int]

    init(_ lengths: [Int]) throws {
      symbols = [Int](repeating: 0, count: lengths.count)
      for length in lengths { counts[length] += 1 }
      var left = 1
      for length in 1...15 {
        left <<= 1
        left -= counts[length]
        if left < 0 { throw ImportXlsx.invalid }
      }
      var offsets = [Int](repeating: 0, count: 16)
      for length in 1..<15 { offsets[length + 1] = offsets[length] + counts[length] }
      for (symbol, length) in lengths.enumerated() where length != 0 {
        symbols[offsets[length]] = symbol
        offsets[length] += 1
      }
    }

    func decode(_ bits: inout Bits) throws -> Int {
      var code = 0
      var first = 0
      var index = 0
      for length in 1...15 {
        code |= try bits.take(1)
        let count = counts[length]
        if code - count < first { return symbols[index + (code - first)] }
        index += count
        first += count
        first <<= 1
        code <<= 1
      }
      throw ImportXlsx.invalid
    }
  }

  private static let lengthBase = [
    3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
  ]
  private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
  private static let distanceBase = [
    1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
    8193, 12289, 16385, 24577,
  ]
  private static let distanceExtra = [
    0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
  ]
  private static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

  private static let fixed: (lengths: Huffman, distances: Huffman) = {
    var lengths = [Int](repeating: 8, count: 288)
    for i in 144..<256 { lengths[i] = 9 }
    for i in 256..<280 { lengths[i] = 7 }
    // The fixed codes are always complete.
    return (try! Huffman(lengths), try! Huffman([Int](repeating: 5, count: 30)))
  }()

  static func inflate(_ data: ArraySlice<UInt8>, limit: Int) throws -> [UInt8] {
    var bits = Bits(data)
    var out: [UInt8] = []
    out.reserveCapacity(min(limit, data.count * 4))
    var last = false
    repeat {
      last = try bits.take(1) == 1
      switch try bits.take(2) {
      case 0:
        // Stored: the rest of the byte is left out.
        bits.buffer = 0
        bits.count = 0
        guard bits.position + 4 <= data.endIndex else { throw ImportXlsx.invalid }
        let length = Int(data[bits.position]) | Int(data[bits.position + 1]) << 8
        let check = Int(data[bits.position + 2]) | Int(data[bits.position + 3]) << 8
        guard length == (~check & 0xFFFF) else { throw ImportXlsx.invalid }
        bits.position += 4
        guard bits.position + length <= data.endIndex else { throw ImportXlsx.invalid }
        out.append(contentsOf: data[bits.position..<(bits.position + length)])
        bits.position += length
      case 1:
        try codes(&bits, &out, fixed.lengths, fixed.distances, limit)
      case 2:
        let lengthCount = try bits.take(5) + 257
        let distanceCount = try bits.take(5) + 1
        let codeCount = try bits.take(4) + 4
        if lengthCount > 286 || distanceCount > 30 { throw ImportXlsx.invalid }
        var codeLengths = [Int](repeating: 0, count: 19)
        for i in 0..<codeCount { codeLengths[order[i]] = try bits.take(3) }
        let lengthCode = try Huffman(codeLengths)
        var lengths: [Int] = []
        while lengths.count < lengthCount + distanceCount {
          let symbol = try lengthCode.decode(&bits)
          if symbol < 16 {
            lengths.append(symbol)
            continue
          }
          var repeated = 0
          var times: Int
          switch symbol {
          case 16:
            guard let previous = lengths.last else { throw ImportXlsx.invalid }
            repeated = previous
            times = 3 + (try bits.take(2))
          case 17: times = 3 + (try bits.take(3))
          default: times = 11 + (try bits.take(7))
          }
          if lengths.count + times > lengthCount + distanceCount { throw ImportXlsx.invalid }
          lengths += [Int](repeating: repeated, count: times)
        }
        if lengths[256] == 0 { throw ImportXlsx.invalid }
        let lengthHuffman = try Huffman(Array(lengths[0..<lengthCount]))
        let distanceHuffman = try Huffman(Array(lengths[lengthCount...]))
        try codes(&bits, &out, lengthHuffman, distanceHuffman, limit)
      default:
        throw ImportXlsx.invalid
      }
    } while !last
    return out
  }

  private static func codes(
    _ bits: inout Bits, _ out: inout [UInt8], _ lengths: Huffman, _ distances: Huffman, _ limit: Int
  ) throws {
    while true {
      let symbol = try lengths.decode(&bits)
      if symbol < 256 {
        out.append(UInt8(symbol))
      } else if symbol == 256 {
        return
      } else {
        let index = symbol - 257
        guard index < 29 else { throw ImportXlsx.invalid }
        let length = lengthBase[index] + (try bits.take(lengthExtra[index]))
        let distanceSymbol = try distances.decode(&bits)
        guard distanceSymbol < 30 else { throw ImportXlsx.invalid }
        let distance = distanceBase[distanceSymbol] + (try bits.take(distanceExtra[distanceSymbol]))
        guard distance <= out.count else { throw ImportXlsx.invalid }
        let start = out.count - distance
        for i in 0..<length { out.append(out[start + i]) }
      }
      if out.count > limit { throw ImportXlsx.tooLarge }
    }
  }
}

// MARK: - XML

/// An element of a workbook part, as the web's DOMParser gives it.
final class XmlElement {
  let name: String
  let attributes: [(name: String, value: String)]
  fileprivate(set) var nodes: [Node] = []

  enum Node {
    case element(XmlElement)
    case text(String)
  }

  init(name: String, attributes: [(name: String, value: String)]) {
    self.name = name
    self.attributes = attributes
  }

  /// The name without its namespace prefix.
  var localName: String {
    guard let colon = name.lastIndex(of: ":") else { return name }
    return String(name[name.index(after: colon)...])
  }

  /// `getAttribute(name)`.
  func attribute(_ name: String) -> String? { attributes.first { $0.name == name }?.value }

  /// The relationship id of a <sheet> (`r:id` in whichever namespace it is written).
  var relationId: String? {
    for attribute in attributes {
      guard let colon = attribute.name.lastIndex(of: ":") else { continue }
      if attribute.name[attribute.name.index(after: colon)...] == "id" { return attribute.value }
    }
    return attribute("r:id")
  }

  var elements: [XmlElement] {
    nodes.compactMap {
      if case .element(let element) = $0 { return element }
      return nil
    }
  }

  /// `children(parent, name)`: the child elements of a local name.
  func children(_ localName: String) -> [XmlElement] { elements.filter { $0.localName == localName } }

  /// `getElementsByTagNameNS('*', name)`: the elements of a local name below, in document order.
  func descendants(_ localName: String) -> [XmlElement] {
    var found: [XmlElement] = []
    func walk(_ element: XmlElement) {
      for child in element.elements {
        if child.localName == localName { found.append(child) }
        walk(child)
      }
    }
    walk(self)
    return found
  }

  /// `textContent`: all the text below.
  var textContent: String {
    nodes.map {
      switch $0 {
      case .text(let text): text
      case .element(let element): element.textContent
      }
    }.joined()
  }
}

/// A reader of the XML Excel writes: elements, attributes, text, entity
/// and character references, CDATA; declarations, comments and processing
/// instructions are passed over. Anything not well formed is refused, as
/// DOMParser refuses it.
enum XmlReader {
  static let documentName = "#document"

  static func parse(_ text: String) throws -> XmlElement {
    let s = Array(text.unicodeScalars)
    let document = XmlElement(name: documentName, attributes: [])
    var stack = [document]
    var i = 0
    var textRun = String.UnicodeScalarView()
    func flush() throws {
      if textRun.isEmpty { return }
      let decoded = try decode(String(textRun), attribute: false)
      textRun = String.UnicodeScalarView()
      if stack.count == 1 {
        // Only white space may stand outside the root element.
        if !decoded.unicodeScalars.allSatisfy({ $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }) {
          throw ImportXlsx.invalid
        }
        return
      }
      stack[stack.count - 1].nodes.append(.text(decoded))
    }
    func starts(_ word: String, at: Int) -> Bool {
      let w = Array(word.unicodeScalars)
      return at + w.count <= s.count && Array(s[at..<(at + w.count)]) == w
    }
    func find(_ word: String, from: Int) -> Int? {
      let w = Array(word.unicodeScalars)
      var at = from
      while at + w.count <= s.count {
        if s[at] == w[0] && Array(s[at..<(at + w.count)]) == w { return at }
        at += 1
      }
      return nil
    }
    var rootSeen = false
    while i < s.count {
      if s[i] != "<" {
        textRun.append(s[i])
        i += 1
        continue
      }
      try flush()
      if starts("<?", at: i) {
        guard let close = find("?>", from: i + 2) else { throw ImportXlsx.invalid }
        i = close + 2
      } else if starts("<!--", at: i) {
        guard let close = find("-->", from: i + 4) else { throw ImportXlsx.invalid }
        i = close + 3
      } else if starts("<![CDATA[", at: i) {
        guard let close = find("]]>", from: i + 9), stack.count > 1 else { throw ImportXlsx.invalid }
        stack[stack.count - 1].nodes.append(.text(String(String.UnicodeScalarView(s[(i + 9)..<close]))))
        i = close + 3
      } else if starts("<!", at: i) {
        // A document type declaration.
        guard let close = find(">", from: i + 2) else { throw ImportXlsx.invalid }
        i = close + 1
      } else if starts("</", at: i) {
        guard let close = find(">", from: i + 2) else { throw ImportXlsx.invalid }
        let name = WebJS.trim(String(String.UnicodeScalarView(s[(i + 2)..<close])))
        guard stack.count > 1, stack[stack.count - 1].name == name else { throw ImportXlsx.invalid }
        stack.removeLast()
        i = close + 1
      } else {
        var j = i + 1
        let nameStart = j
        while j < s.count && !isSpace(s[j]) && s[j] != ">" && s[j] != "/" { j += 1 }
        let name = String(String.UnicodeScalarView(s[nameStart..<j]))
        if name.isEmpty { throw ImportXlsx.invalid }
        var attributes: [(name: String, value: String)] = []
        var selfClosing = false
        while true {
          while j < s.count && isSpace(s[j]) { j += 1 }
          guard j < s.count else { throw ImportXlsx.invalid }
          if s[j] == ">" {
            j += 1
            break
          }
          if s[j] == "/" {
            guard j + 1 < s.count, s[j + 1] == ">" else { throw ImportXlsx.invalid }
            selfClosing = true
            j += 2
            break
          }
          let attributeStart = j
          while j < s.count && !isSpace(s[j]) && s[j] != "=" && s[j] != ">" && s[j] != "/" { j += 1 }
          let attributeName = String(String.UnicodeScalarView(s[attributeStart..<j]))
          while j < s.count && isSpace(s[j]) { j += 1 }
          guard !attributeName.isEmpty, j < s.count, s[j] == "=" else { throw ImportXlsx.invalid }
          j += 1
          while j < s.count && isSpace(s[j]) { j += 1 }
          guard j < s.count, s[j] == "\"" || s[j] == "'" else { throw ImportXlsx.invalid }
          let quote = s[j]
          guard let close = s[(j + 1)...].firstIndex(of: quote) else { throw ImportXlsx.invalid }
          let raw = String(String.UnicodeScalarView(s[(j + 1)..<close]))
          if attributes.contains(where: { $0.name == attributeName }) { throw ImportXlsx.invalid }
          attributes.append((attributeName, try decode(raw, attribute: true)))
          j = close + 1
        }
        if stack.count == 1 {
          // One root element only.
          if rootSeen { throw ImportXlsx.invalid }
          rootSeen = true
        }
        let element = XmlElement(name: name, attributes: attributes)
        stack[stack.count - 1].nodes.append(.element(element))
        if !selfClosing { stack.append(element) }
        i = j
      }
    }
    try flush()
    if stack.count != 1 || !rootSeen { throw ImportXlsx.invalid }
    return document
  }

  private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
    scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r"
  }

  /// Entity and character references, and line ends as XML reads them
  /// (CRLF and CR as LF; in attributes, white space as spaces).
  private static func decode(_ raw: String, attribute: Bool) throws -> String {
    let s = Array(raw.unicodeScalars)
    var out = String.UnicodeScalarView()
    var i = 0
    while i < s.count {
      let c = s[i]
      if c == "&" {
        guard let end = s[(i + 1)...].firstIndex(of: ";") else { throw ImportXlsx.invalid }
        let name = String(String.UnicodeScalarView(s[(i + 1)..<end]))
        switch name {
        case "amp": out.append("&")
        case "lt": out.append("<")
        case "gt": out.append(">")
        case "quot": out.append("\"")
        case "apos": out.append("'")
        default:
          guard name.hasPrefix("#") else { throw ImportXlsx.invalid }
          let digits = name.dropFirst()
          let value = digits.hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits, radix: 10)
          guard let value, let scalar = Unicode.Scalar(value), value != 0 else { throw ImportXlsx.invalid }
          out.append(scalar)
        }
        i = end + 1
        continue
      }
      if c == "<" { throw ImportXlsx.invalid }
      if c == "\r" {
        if i + 1 < s.count && s[i + 1] == "\n" { i += 1 }
        out.append(attribute ? " " : "\n")
      } else if attribute && (c == "\n" || c == "\t") {
        out.append(" ")
      } else {
        out.append(c)
      }
      i += 1
    }
    return String(out)
  }
}
