import Foundation

/// Maham Tasks' words (`createTranslator`, maham-tasks/src/lib/i18n/index.ts):
/// flat, namespaced keys ("nav.today") looked up in the reader's language,
/// then English, then the key itself; `{name}` placeholders filled. Counted
/// phrases are stored as `key_one`, `key_other` and, where Arabic needs
/// them, `key_zero`, `key_two`, `key_few`, `key_many`; the plural rules of
/// the language pick, and anything missing falls back to `_other`.
public struct TasksI18n: Sendable {
  public let arabic: Bool
  private let words: [String: String]
  private let english: [String: String]

  public init(arabic: Bool, words: [String: String], english: [String: String]) {
    self.arabic = arabic
    self.words = words
    self.english = english
  }

  /// `t(key, vars)`.
  public func t(_ key: String, _ vars: [String: String] = [:]) -> String {
    Self.interpolate(words[key] ?? english[key] ?? key, vars)
  }

  /// `tn(stem, count, vars)`: `{n}` is the count.
  public func tn(_ stem: String, _ count: Int, _ vars: [String: String] = [:]) -> String {
    let category = Self.category(count, arabic: arabic)
    let template =
      words["\(stem)_\(category)"] ?? words["\(stem)_other"] ?? english["\(stem)_\(category)"]
      ?? english["\(stem)_other"] ?? stem
    var all = vars
    if all["n"] == nil { all["n"] = String(count) }
    return Self.interpolate(template, all)
  }

  /// `message(text)`: a message that may be a key; one that isn't (the database's own) shows as it is.
  public func message(_ text: String) -> String {
    words[text] ?? english[text] ?? text
  }

  /// `Intl.PluralRules` for whole numbers: English one/other; Arabic zero,
  /// one, two, few (3–10 in the hundred), many (11–99 in the hundred), other.
  public static func category(_ count: Int, arabic: Bool) -> String {
    let n = abs(count)
    guard arabic else { return n == 1 ? "one" : "other" }
    switch n {
    case 0: return "zero"
    case 1: return "one"
    case 2: return "two"
    default:
      let hundred = n % 100
      if (3...10).contains(hundred) { return "few" }
      if (11...99).contains(hundred) { return "many" }
      return "other"
    }
  }

  /// `interpolate`: `{name}` filled when it is given; others stay as they are.
  public static func interpolate(_ template: String, _ vars: [String: String]) -> String {
    guard !vars.isEmpty, template.contains("{") else { return template }
    var out = ""
    var rest = template[...]
    while let open = rest.firstIndex(of: "{") {
      out += rest[..<open]
      let after = rest.index(after: open)
      guard let close = rest[after...].firstIndex(of: "}") else {
        out += rest[open...]
        return out
      }
      let name = rest[after..<close]
      if !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }), let value = vars[String(name)] {
        out += value
      } else {
        out += rest[open...close]
      }
      rest = rest[rest.index(after: close)...]
    }
    out += rest
    return out
  }
}
