import Foundation

/// The web's `NumberInput` (src/components/ui/form.tsx): what a number typed
/// in a field reads as. Arabic digits and separators count, white space is
/// ignored, and a comma is a decimal comma when it can only be one ("1,5",
/// "0,250"), else a thousands separator ("12,500", "1,234.5"); "1.234,56"
/// is 1234.56.
public enum NumberInputText {
  /// `parse(raw)`: nil when the text isn't a number, and the field's value
  /// is then left as it was. An empty field, or a lone "-", "." or ",",
  /// is 0. Without `allowNegative` a number below zero is turned positive.
  public static func parse(_ raw: String, allowNegative: Bool = true) -> Double? {
    let kept = Money.normalizeDigits(raw).unicodeScalars.filter { !JSText.isWhitespace($0) }
    var s = String(String.UnicodeScalarView(kept))
    if s.isEmpty || s == "-" || s == "." || s == "," { return 0 }
    if s.contains(","), s.contains(".") {
      // "1.234,56" -> "1234.56"; "1,234.5" -> "1234.5"
      if let comma = s.lastIndex(of: ","), let dot = s.lastIndex(of: "."), comma > dot {
        s = replacingFirstComma(s.replacingOccurrences(of: ".", with: ""))
      } else {
        s = s.replacingOccurrences(of: ",", with: "")
      }
    } else if s.contains(",") {
      let parts = s.split(separator: ",", omittingEmptySubsequences: false)
      // "1,5" and "0,250" use a decimal comma; "12,500" is twelve thousand five hundred.
      let decimalComma =
        parts.count == 2 && (parts[1].utf16.count != 3 || ["", "-", "0", "-0"].contains(String(parts[0])))
      s = decimalComma ? replacingFirstComma(s) : s.replacingOccurrences(of: ",", with: "")
    }
    let n = WebJS.toNumber(.string(s))
    guard n.isFinite else { return nil }
    return allowNegative ? n : Swift.abs(n)
  }

  /// `s.replace(',', '.')`: the first comma only.
  private static func replacingFirstComma(_ s: String) -> String {
    guard let comma = s.firstIndex(of: ",") else { return s }
    var out = s
    out.replaceSubrange(comma...comma, with: ".")
    return out
  }
}
