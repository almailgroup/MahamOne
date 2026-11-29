import Testing

@testable import MahamKit

/// Maham Tasks' words read as the website reads them (maham-tasks/src/lib/i18n/index.ts).
@Suite struct TasksI18nTests {
  let english: [String: String] = [
    "nav.today": "Today", "count.tasks_one": "{n} task", "count.tasks_other": "{n} tasks",
    "hello": "Hello {name}, {missing}",
  ]
  let arabicWords: [String: String] = [
    "nav.today": "اليوم", "count.tasks_zero": "لا مهام", "count.tasks_one": "مهمة واحدة",
    "count.tasks_two": "مهمتان", "count.tasks_few": "{n} مهام", "count.tasks_many": "{n} مهمة",
    "count.tasks_other": "{n} مهمة",
  ]

  @Test func lookUpAndFallBack() {
    let en = TasksI18n(arabic: false, words: english, english: english)
    let ar = TasksI18n(arabic: true, words: arabicWords, english: english)
    #expect(en.t("nav.today") == "Today")
    #expect(ar.t("nav.today") == "اليوم")
    #expect(ar.t("hello", ["name": "Sara"]) == "Hello Sara, {missing}")
    #expect(ar.t("no.such.key") == "no.such.key")
    #expect(en.message("A message from the database") == "A message from the database")
  }

  @Test func plurals() {
    let en = TasksI18n(arabic: false, words: english, english: english)
    let ar = TasksI18n(arabic: true, words: arabicWords, english: english)
    #expect(en.tn("count.tasks", 1) == "1 task")
    #expect(en.tn("count.tasks", 0) == "0 tasks")
    #expect(en.tn("count.tasks", 5) == "5 tasks")
    #expect([0, 1, 2, 3, 10, 11, 99, 100, 102, 103, 111].map { ar.tn("count.tasks", $0) } == [
      "لا مهام", "مهمة واحدة", "مهمتان", "3 مهام", "10 مهام", "11 مهمة", "99 مهمة", "100 مهمة", "102 مهمة",
      "103 مهام", "111 مهمة",
    ])
    // Intl.PluralRules('ar'): 100 and 102 are "other", 103 is "few", 111 is "many".
    #expect([100, 101, 102].map { TasksI18n.category($0, arabic: true) } == ["other", "other", "other"])
  }
}
