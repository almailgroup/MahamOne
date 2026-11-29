import Foundation

/// Stock count sheets read back (src/lib/inventory/count.ts): from CSV or
/// the first sheet of an Excel workbook (`ImportFile.read`), each row
/// matched by SKU, else by the English or Arabic name, the counted quantity
/// in the sheet's last column.
public enum IwCountSheet {
  public struct Item: Sendable, Equatable {
    public var id: String
    public var sku: String
    public var name: String
    public var nameAr: String?

    public init(id: String, sku: String, name: String, nameAr: String? = nil) {
      self.id = id
      self.sku = sku
      self.name = name
      self.nameAr = nameAr
    }
  }

  /// `CountImport`: counted quantities in the order first read (a later row wins), and what wasn't read.
  public struct Result: Sendable, Equatable {
    public var counted: [(id: String, quantity: Double)]
    /// Rows whose item wasn't found, by the text that named it.
    public var unmatched: [String]
    /// Rows with something other than a number in the counted column.
    public var invalid: [String]

    public static func == (a: Self, b: Self) -> Bool {
      a.counted.map(\.id) == b.counted.map(\.id) && a.counted.map(\.quantity) == b.counted.map(\.quantity)
        && a.unmatched == b.unmatched && a.invalid == b.invalid
    }
  }

  /// `key(text)`: trimmed, lower case.
  static func key(_ text: String?) -> String { WebJS.trim(text ?? "").lowercased() }

  /// `parseQuantity(text)`: nil for a blank cell, NaN for anything not a number.
  static func parseQuantity(_ text: String) -> Double? {
    let cleaned = String(
      Money.normalizeDigits(text).unicodeScalars.filter { !WebJS.isSpace($0) && $0 != "," }.map(Character.init))
    if cleaned.isEmpty { return nil }
    guard let n = jsNumber(cleaned), n.isFinite else { return .nan }
    return n
  }

  /// `Number(text)` for a trimmed text without spaces: decimal, exponent or 0x/0o/0b; nil for NaN.
  static func jsNumber(_ text: String) -> Double? {
    let lower = text.lowercased()
    for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where lower.hasPrefix(prefix) {
      let digits = lower.dropFirst(2)
      guard !digits.isEmpty, let value = UInt64(digits, radix: radix) else { return nil }
      return Double(value)
    }
    if lower == "infinity" || lower == "+infinity" { return .infinity }
    if lower == "-infinity" { return -.infinity }
    // Only what JavaScript reads as a decimal number (no "inf", "nan" or hex floats).
    let allowed = Set("0123456789.eE+-")
    guard text.allSatisfy({ allowed.contains($0) }) else { return nil }
    return Double(text)
  }

  /// `readCountRows(rows, items)`.
  public static func read(_ rows: [[String]], items: [Item]) -> Result {
    var bySku: [String: String] = [:]
    for item in items where !WebJS.trim(item.sku).isEmpty { bySku[key(item.sku)] = item.id }
    var byName: [String: String] = [:]
    for item in items {
      byName[key(item.name)] = item.id
      if !WebJS.trim(item.nameAr ?? "").isEmpty { byName[key(item.nameAr)] = item.id }
    }
    var order: [String] = []
    var counted: [String: Double] = [:]
    var unmatched: [String] = []
    var invalid: [String] = []
    let last = (rows.map(\.count).max() ?? 0) - 1
    for (index, row) in rows.enumerated() {
      let cells = row.map { WebJS.trim($0) }
      if cells.count < 2 || cells.allSatisfy({ $0.isEmpty }) { continue }
      let cell = last >= 0 && last < cells.count ? cells[last] : ""
      guard let quantity = parseQuantity(cell) else { continue }
      let label = cells[1].isEmpty ? cells[0] : cells[1]
      if quantity.isNaN {
        // The heading row.
        if index > 0 { invalid.append(label) }
        continue
      }
      let found = (cells[0].isEmpty ? nil : bySku[key(cells[0])]) ?? byName[key(cells[1])]
      guard let id = found else {
        unmatched.append(label)
        continue
      }
      if counted[id] == nil { order.append(id) }
      counted[id] = quantity
    }
    return Result(counted: order.map { ($0, counted[$0] ?? 0) }, unmatched: unmatched, invalid: invalid)
  }
}
