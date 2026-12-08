import Foundation
import MahamKit

/// What a screen tells iOS it is showing (`.userActivity`), so Handoff can
/// open the same thing on a Mac or iPad, and Siri can suggest it again.
/// Each type is listed in Info.plist's NSUserActivityTypes.
enum ActivityType {
  static let task = "com.almailgroup.mahamone.task"
  static let invoice = "com.almailgroup.mahamone.invoice"
  static let client = "com.almailgroup.mahamone.client"

  /// The key in `userInfo` that holds the record's id.
  static let idKey = "id"
}

extension NSUserActivity {
  /// Fills in an activity for a task: its title and its link in the app. No web page: Handoff
  /// opens it in the app on another device, never the website.
  func describe(task: TaskItem) {
    title = task.title
    userInfo = [ActivityType.idKey: task.id]
    targetContentIdentifier = DeepLink.task(task.id).url.absoluteString
    isEligibleForHandoff = true
    isEligibleForSearch = false
    isEligibleForPrediction = true
  }
}
