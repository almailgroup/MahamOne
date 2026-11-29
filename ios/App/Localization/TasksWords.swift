import Foundation
import MahamKit

/// Maham Tasks' words in the language being read: the website's own
/// dictionaries (maham-tasks/src/lib/i18n), written to
/// Shared/Resources/tasks-en.json and tasks-ar.json by
/// scripts/tasks_dictionaries.mjs. Keys are the website's ("nav.today").
@MainActor
enum TasksWords {
  private static let english = load("tasks-en")
  private static let arabicWords = load("tasks-ar")
  private static let inEnglish = TasksI18n(arabic: false, words: english, english: english)
  private static let inArabic = TasksI18n(arabic: true, words: arabicWords, english: english)

  /// The translator for the language being read.
  static var current: TasksI18n { LanguageStore.shared.isArabic ? inArabic : inEnglish }

  private static func load(_ name: String) -> [String: String] {
    guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url),
      let words = try? JSONDecoder().decode([String: String].self, from: data)
    else {
      assertionFailure("Shared/Resources/\(name).json is missing; run scripts/tasks_dictionaries.mjs")
      return [:]
    }
    return words
  }
}

/// A Maham Tasks word (`t(key, vars)` on the website).
@MainActor
func tt(_ key: String, _ vars: [String: String] = [:]) -> String {
  TasksWords.current.t(key, vars)
}

/// A counted Maham Tasks phrase (`tn(stem, count, vars)`): `{n}` is the count.
@MainActor
func ttn(_ stem: String, _ count: Int, _ vars: [String: String] = [:]) -> String {
  TasksWords.current.tn(stem, count, vars)
}
