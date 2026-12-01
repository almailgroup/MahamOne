import Foundation

/// Settings → Language & wording (src/pages/settings/labels.tsx) over the
/// printed words (src/pdf/labels.ts): the sets of words a document language
/// prints, the built-in words shown as placeholders, where a custom word is
/// kept in `company.labels`, and a field's change as the page makes it.
public enum SwDocumentLabels {
  /// `LABEL_KEYS`: every printed word, in the web's order.
  public static var keys: [String] { SwLabelWords.keys }

  /// `wordingLanguages(language)`: the sets of words a document language
  /// prints (bilingual documents print two, Arabic first).
  public static func wordingLanguages(_ language: String) -> [String] {
    language == "ar-en" ? ["ar", "en"] : [language]
  }

  /// `defaultLabels(language)`: the built-in words, without custom ones;
  /// English for a language without its own.
  public static func defaults(_ language: String) -> [String: String] {
    SwLabelWords.words(language) ?? SwLabelWords.words("en") ?? [:]
  }

  /// `overrideKey(language, key)`: Arabic words are kept under
  /// "ar.<key>", the other languages' under the plain key, so a bilingual
  /// document can change both halves.
  public static func overrideKey(_ language: String, _ key: String) -> String {
    language == "ar" ? "ar.\(key)" : key
  }

  /// The custom word a field shows (`draft.labels[stored] ?? ''`).
  public static func custom(_ company: JSONValue, language: String, key: String) -> String {
    company["labels"]?[overrideKey(language, key)]?.string ?? ""
  }

  /// A field typed in: `{ ...draft.labels }` with the word as typed (never
  /// trimmed), or without the key once the field is empty; every other
  /// word, and the rest of the company, as it was.
  public static func withCustom(_ company: JSONValue, language: String, key: String, word: String) -> JSONValue {
    var fields = SwField.fields(company)
    var labels = WebJS.spread(fields["labels"])
    let stored = overrideKey(language, key)
    if word.isEmpty {
      labels.removeValue(forKey: stored)
    } else {
      labels[stored] = .string(word)
    }
    fields["labels"] = .object(labels)
    return .object(fields)
  }
}
