import Foundation

/// The day's briefings that the old Home tab's card had Apple Intelligence
/// write and kept on this iPhone ("dayBriefing.<account>.<language>.<day>").
/// The card went with that tab (the app shows Maham One's phone shell,
/// `WebShell`); what earlier versions saved still goes on signing out.
enum BriefingCache {
  private static let prefix = "dayBriefing."

  /// Every saved briefing (on signing out).
  static func clear() {
    let defaults = UserDefaults.standard
    for old in defaults.dictionaryRepresentation().keys where old.hasPrefix(prefix) {
      defaults.removeObject(forKey: old)
    }
  }
}
