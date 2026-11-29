import Foundation

/// Words of the Updates page as the web builds them with `t()` and `tp()`
/// (src/alerts/changes.ts), kept as English keys with their variables so
/// the app writes them in the interface language. A variable is itself
/// words: "Voided {thing}" holds "{thing}" = "invoice INV-0042", which is
/// the translated "Invoice", lowercased, and the number.
public indirect enum ChangeWords: Sendable, Hashable {
  /// `t(key, vars)`.
  case key(String, [String: ChangeWords])
  /// `tp(count, one, other, vars)`.
  case plural(Int, String, String, [String: ChangeWords])
  /// Text shown as it is: names, numbers, amounts and dates already written.
  case literal(String)
  /// `toLowerCase()` of the words once written (`lower` on the web; only
  /// in English, so describeChange only makes it for English).
  case lowercased(ChangeWords)
  /// The parts that aren't empty once written, with `separator` between
  /// them (`parts.filter(Boolean).join(separator)`).
  case joined([ChangeWords], String)

  /// `t(key)` without variables.
  public static func key(_ key: String) -> ChangeWords { .key(key, [:]) }

  /// Nothing to show.
  public static let empty = ChangeWords.literal("")

  /// The words written with the app's `t(key, vars)` and `tp(count, one, other, vars)`.
  public func text(
    t: (String, [String: String]) -> String, tp: (Int, String, String, [String: String]) -> String
  ) -> String {
    func vars(_ values: [String: ChangeWords]) -> [String: String] {
      values.mapValues { $0.text(t: t, tp: tp) }
    }
    switch self {
    case .key(let key, let values): return t(key, vars(values))
    case .plural(let count, let one, let other, let values): return tp(count, one, other, vars(values))
    case .literal(let text): return text
    case .lowercased(let words): return words.text(t: t, tp: tp).lowercased()
    case .joined(let parts, let separator):
      return parts.map { $0.text(t: t, tp: tp) }.filter { !$0.isEmpty }.joined(separator: separator)
    }
  }

  /// The words in a translator's language (the app's `Localization.translator`).
  public func text(_ translator: I18n.Translator) -> String {
    text(t: { translator.t($0, $1) }, tp: { translator.tp($0, $1, $2, $3) })
  }
}
