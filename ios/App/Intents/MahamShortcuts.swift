import AppIntents

/// What Siri, Spotlight and the Shortcuts app offer without any setting up.
struct MahamShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    // The assistant first: its report of the day, and talking to it.
    AppShortcut(
      intent: OpenReportIntent(),
      phrases: [
        "My day in \(.applicationName)",
        "Show my day in \(.applicationName)",
        "Open the daily report in \(.applicationName)",
      ],
      shortTitle: "My day",
      systemImageName: "sun.max")
    AppShortcut(
      intent: TalkToAssistantIntent(),
      phrases: [
        "Talk to \(.applicationName)",
        "Ask \(.applicationName)",
      ],
      shortTitle: "Talk to Maham",
      systemImageName: "mic")
    AppShortcut(
      intent: AddTaskIntent(),
      phrases: [
        "Add a task in \(.applicationName)",
        "Add a task to \(.applicationName)",
        "New \(.applicationName) task",
      ],
      shortTitle: "Add a task",
      systemImageName: "plus.circle")
    AppShortcut(
      intent: DueTodayIntent(),
      phrases: [
        "What's due today in \(.applicationName)",
        "What's due in \(.applicationName)",
        "What are my tasks today in \(.applicationName)",
      ],
      shortTitle: "Due today",
      systemImageName: "checklist")
    AppShortcut(
      intent: CompleteTaskEntityIntent(),
      phrases: [
        "Complete a task in \(.applicationName)",
        "Mark a task done in \(.applicationName)",
      ],
      shortTitle: "Complete a task",
      systemImageName: "checkmark.circle")
    AppShortcut(
      intent: OpenTodayIntent(),
      phrases: [
        "Open today in \(.applicationName)"
      ],
      shortTitle: "Open today",
      systemImageName: "calendar")
  }
}
