import Foundation

/// `parseAmount(value)` of src/lib/banking/statement.ts: an amount as banks
/// write it on a statement (currency signs, thousands separators, decimal
/// commas, a minus before or after, brackets, CR/DR and مدين/دائن); nil when
/// it isn't one.
public enum StatementAmount {
  public static func parse(_ value: String) -> Double? {
    var v = String(
      Money.normalizeDigits(value).unicodeScalars.filter { scalar in
        !(JSText.isWhitespace(scalar) || scalar == "\u{00A0}" || scalar == "\u{200E}" || scalar == "\u{200F}"
          || scalar == "\u{061C}")
      })
    if v.isEmpty { return nil }
    var negative = false
    // Arabic statements mark debits and credits with words: مدين (debit) / دائن (credit).
    if v.contains("مدين") { negative = true }
    v = v.replacingOccurrences(of: "مدين", with: "").replacingOccurrences(of: "دائن", with: "")
    if v.uppercased().hasSuffix("DR") {
      negative.toggle()
      v = String(v.dropLast(2))
    } else if v.uppercased().hasSuffix("CR") {
      v = String(v.dropLast(2))
    }
    // Kuwaiti dinar signs contain dots ("د.ك.", "K.D."); they go before the
    // dots are read as separators.
    v = v.replacingOccurrences(
      of: #"د\.?ك\.?|دينار(?:كويتي)?|فلس|K\.D\.?"#, with: "", options: [.regularExpression, .caseInsensitive])
    // Other currency signs and codes (KWD, KD, $, AED…).
    v = String(
      v.unicodeScalars.filter { scalar in
        ("0"..."9").contains(scalar) || ".,()+-".unicodeScalars.contains(scalar)
      }.map(Character.init))
    if v.count >= 2, v.hasPrefix("("), v.hasSuffix(")") {
      negative.toggle()
      v = String(v.dropFirst().dropLast())
    }
    if v.hasSuffix("-") {
      negative.toggle()
      v = String(v.dropLast())
    }
    if v.hasPrefix("-") {
      negative.toggle()
      v = String(v.dropFirst())
    } else if v.hasPrefix("+") {
      v = String(v.dropFirst())
    }
    guard v.range(of: #"^(\d[\d.,]*|[.,]\d+)$"#, options: .regularExpression) != nil else { return nil }
    let lastDot = v.lastIndex(of: ".")
    let lastComma = v.lastIndex(of: ",")
    var normal: String
    if let dot = lastDot, let comma = lastComma {
      // The separator that comes last is the decimal one.
      normal =
        comma > dot
        ? replacingFirst(v.replacingOccurrences(of: ".", with: ""), ",", ".")
        : v.replacingOccurrences(of: ",", with: "")
    } else if let comma = lastComma {
      let decimals = v.distance(from: comma, to: v.endIndex) - 1
      let commas = v.filter { $0 == "," }.count
      // "0,250" is a decimal comma; "12,500" is twelve thousand five hundred.
      let decimalComma = commas == 1 && (decimals != 3 || v.hasPrefix(",") || v.hasPrefix("0,"))
      normal = decimalComma ? replacingFirst(v, ",", ".") : v.replacingOccurrences(of: ",", with: "")
    } else {
      normal = v.filter { $0 == "." }.count > 1 ? v.replacingOccurrences(of: ".", with: "") : v
    }
    // `Number(normal)`: "5." and ".5" read as numbers there too.
    if normal.hasPrefix(".") { normal = "0" + normal }
    if normal.hasSuffix(".") { normal += "0" }
    guard let number = Double(normal), number.isFinite else { return nil }
    return negative ? -number : number
  }

  private static func replacingFirst(_ text: String, _ target: Character, _ with: Character) -> String {
    guard let index = text.firstIndex(of: target) else { return text }
    var out = text
    out.replaceSubrange(index...index, with: String(with))
    return out
  }
}
