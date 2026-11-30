import Foundation
import MahamKit
import Observation
import SwiftUI

/// The interface language, English or Arabic, switchable in the app as on
/// the web. The choice is saved (under the web's own key,
/// `almailbooks.language`); on first launch it follows the device's first
/// language, as the web follows the browser's.
///
/// Changing it also changes what `t` and `tp` return. The web remounts the
/// whole app when the language changes, so screens built with `t` should do
/// the same: key the root view on `language` (`.id(language)`) and give it
/// `layoutDirection` and `locale`.
@MainActor
@Observable
final class LanguageStore {
  static let shared = LanguageStore()

  /// English or Arabic; saved, and drives `layoutDirection`.
  var language: Language {
    didSet {
      guard language != oldValue else { return }
      defaults.set(language.rawValue, forKey: I18n.storageKey)
      Localization.use(language)
    }
  }

  /// The interface is in Arabic.
  var isArabic: Bool { language == .ar }

  /// Right to left in Arabic.
  var layoutDirection: LayoutDirection {
    language.isRightToLeft ? .rightToLeft : .leftToRight
  }

  /// The locale for SwiftUI's own text: Arabic (Kuwait) with Western
  /// digits, or English (Kuwait).
  var locale: Locale {
    Locale(identifier: isArabic ? "ar_KW@numbers=latn" : "en_KW")
  }

  /// The locale amounts, numbers and dates are written in, as the web's
  /// `interfaceLocale(company.locale)`.
  func formatLocale(companyLocale: String? = nil) -> FormatLocale {
    .interface(language, companyLocale: companyLocale)
  }

  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    let language = Localization.storedLanguage(in: defaults)
    self.language = language
    Localization.use(language)
  }

  // MARK: With the account

  /// Keeps the interface language with the account, as the web's account
  /// settings do (`saveProfile`): in the person's profile
  /// (`profiles.language`), which the emails the cloud sends them follow,
  /// and with the account itself, so a new device knows it at sign-in.
  /// Throws when the profile can't be saved.
  static func saveToAccount(_ language: Language, db: DatabaseClient, auth: AuthService, userId: String) async throws {
    // One save at a time, in the order the choices were made: of two quick
    // changes, the first can't reach the account last.
    let earlier = saving
    let save = Task { () throws -> Void in
      await earlier?.value
      let _: [JSONValue] = try await db.update(
        "profiles", schema: .maham, ["language": language.rawValue], where: [.eq("id", userId)], returning: "id")
      // Kept with the account too, so a new device knows the language at sign-in.
      try? await auth.updateUserData(["language": language.rawValue])
    }
    saving = Task { _ = await save.result }
    try await save.value
  }

  /// The save of the language under way, if any (`saveToAccount`).
  private static var saving: Task<Void, Never>?

  /// At sign-in, the account's language follows the person to this iPhone
  /// (`loadProfile` on the web's sign-in page): used here when it isn't
  /// this iPhone's already. Nothing changes when the profile can't be read.
  func followAccount(db: DatabaseClient, userId: String) async {
    struct Row: Decodable, Sendable { var language: String? }
    guard
      let rows: [Row] = try? await db.select(
        "profiles", schema: .maham, [.select("language"), .eq("id", userId), .limit(1)]),
      let row = rows.first
    else { return }
    // As the web reads it: anything but English is Arabic.
    let chosen: Language = row.language == "en" ? .en : .ar
    if chosen != language { language = chosen }
  }
}
