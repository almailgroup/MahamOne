import AppIntents
import Foundation

/// Opens the app on a new task: the Control Center control, Shortcuts.
/// It is in the app and the widget extension both, so the system runs it in
/// the app, where AppModel answers Navigator.
struct OpenNewTaskIntent: AppIntent {
  static var title: LocalizedStringResource { "New task" }

  static var description: IntentDescription {
    IntentDescription("Opens Maham One on a new task.")
  }

  static var openAppWhenRun: Bool { true }

  @MainActor
  func perform() async throws -> some IntentResult {
    Navigator.open(.newTask)
    return .result()
  }
}

/// Opens the app on today's tasks: the Control Center control, Siri.
struct OpenTodayIntent: AppIntent {
  static var title: LocalizedStringResource { "Open today" }

  static var description: IntentDescription {
    IntentDescription("Opens Maham One on your tasks for today.")
  }

  static var openAppWhenRun: Bool { true }

  @MainActor
  func perform() async throws -> some IntentResult {
    Navigator.open(.today)
    return .result()
  }
}

/// Opens the app on the assistant's report of the day: Siri, Shortcuts.
/// Nothing of the company is said or shown outside the app.
struct OpenReportIntent: AppIntent {
  static var title: LocalizedStringResource { "Open the daily report" }

  static var description: IntentDescription {
    IntentDescription("Opens Maham One on the assistant's report of your day.")
  }

  static var openAppWhenRun: Bool { true }

  @MainActor
  func perform() async throws -> some IntentResult {
    Navigator.open(.report)
    return .result()
  }
}

/// Opens the app with the assistant listening: the Control Center control,
/// Siri. What is said is heard in the app, once it is unlocked.
struct TalkToAssistantIntent: AppIntent {
  static var title: LocalizedStringResource { "Talk to Maham" }

  static var description: IntentDescription {
    IntentDescription("Opens Maham One with the assistant listening.")
  }

  static var openAppWhenRun: Bool { true }

  @MainActor
  func perform() async throws -> some IntentResult {
    Navigator.open(.ask)
    return .result()
  }
}
