import Foundation

/// Who answers, and how they write dates: Maham Tasks' words in one
/// language and the reader's zone (the website's `Translator`: `t`, `tn`,
/// `tag`, `timeZone`).
public struct TasksAssistantSpeaker: Sendable {
  public let words: TasksI18n
  public let zone: TimeZone

  public init(words: TasksI18n, zone: TimeZone) {
    self.words = words
    self.zone = zone
  }

  func t(_ key: String, _ vars: [String: String] = [:]) -> String { words.t(key, vars) }
  func tn(_ stem: String, _ count: Int, _ vars: [String: String] = [:]) -> String { words.tn(stem, count, vars) }

  /// `localeTag`: en-AE, or ar-AE with Latin digits.
  var locale: Locale { Locale(identifier: words.arabic ? "ar_AE@numbers=latn" : "en_AE") }

  /// "17 Sep" (`toLocaleDateString(tag, {day: numeric, month: short})`).
  func day(_ date: Date) -> String {
    TasksAssistantDates.format(date, template: "dMMM", locale: locale, zone: zone)
  }

  /// "17 Sep, 5:00 PM", with the year when it is not this one (`formatDateTime`).
  func dateTime(_ date: Date, now: Date) -> String {
    let sameYear = TasksTimeline.officeDay(date, zone: zone).prefix(4) == TasksTimeline.officeDay(now, zone: zone).prefix(4)
    return TasksAssistantDates.format(date, template: sameYear ? "dMMMjmm" : "dMMMyjmm", locale: locale, zone: zone)
  }

  /// `new Intl.ListFormat(tag, {style: long, type: conjunction})`:
  /// "A, B, and C"; in Arabic "A وB وC".
  func list(_ names: [String]) -> String {
    if words.arabic { return names.joined(separator: " و") }
    switch names.count {
    case 0: return ""
    case 1: return names[0]
    case 2: return "\(names[0]) and \(names[1])"
    default: return names.dropLast().joined(separator: ", ") + ", and " + names[names.count - 1]
    }
  }
}

enum TasksAssistantDates {
  /// A date in the locale's own order for the fields of `template`.
  static func format(_ date: Date, template: String, locale: Locale, zone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = zone
    formatter.setLocalizedDateFormatFromTemplate(template)
    return formatter.string(from: date)
  }

  /// `isOverdue(dueAt, status)`.
  static func overdue(_ task: TasksAssistantTask, now: Date) -> Bool {
    guard let due = task.dueAt, task.status != .done else { return false }
    return due < now
  }

  /// `isDueToday(dueAt, timeZone)`: on the reader's calendar today.
  static func dueToday(_ task: TasksAssistantTask, now: Date, zone: TimeZone) -> Bool {
    guard let due = task.dueAt else { return false }
    return TasksTimeline.officeDay(due, zone: zone) == TasksTimeline.officeDay(now, zone: zone)
  }
}

/// The assistant's floor (local-brain.ts): the tracking questions that can be
/// answered by counting rows, in English and in Arabic (Kuwaiti as well as
/// standard), and a plain word when a question needs the language model.
public enum TasksAssistantBrain {
  /// `includes`, as JavaScript compares: unit by unit, no normalising.
  static func includes(_ text: [UInt16], _ word: String) -> Bool {
    let needle = Array(word.utf16)
    if needle.isEmpty { return true }
    if needle.count > text.count { return false }
    for start in 0...(text.count - needle.count) where text[start] == needle[0] {
      if Array(text[start..<(start + needle.count)]) == needle { return true }
    }
    return false
  }

  /// Every word in one of the groups appears (`matches`).
  static func matches(_ question: [UInt16], _ groups: [[String]]) -> Bool {
    groups.contains { group in group.allSatisfy { includes(question, $0) } }
  }

  static let overdueWords = [
    ["overdue"], ["late"], ["past", "due"], ["behind"], ["متأخر"], ["تأخر"], ["فات"], ["متأخرة"], ["مأخر"], ["طفس"],
  ]
  static let todayWords = [["due", "today"], ["today"], ["due", "now"], ["اليوم"], ["هاليوم"], ["هاللحين"]]
  static let reviewWords = [
    ["review"], ["waiting"], ["approve"], ["approval"], ["مراجعة"], ["اعتماد"], ["موافقة"], ["ينتظر"], ["مراجعه"],
    ["منتظر"],
  ]
  static let unassignedWords = [
    ["unassigned"], ["nobody"], ["no", "one"], ["not", "assigned"], ["غير مسند"], ["بدون مكلف"], ["لا أحد"], ["محد"],
    ["ماكو أحد"], ["ما عليه"],
  ]
  static let followUpWords = [["follow"], ["chase"], ["remind"], ["متابع"], ["تذكير"], ["تابع"]]
  static let nextWords = [
    ["what", "next"], ["work", "on"], ["priorit"], ["my", "task"], ["assigned", "me"], ["start"], ["أعمل"], ["أبدأ"],
    ["أولوي"], ["مهامي"], ["تالي"], ["اشتغل"], ["وش أسوي"], ["شنو أسوي"], ["شسوي"], ["الجاي"],
  ]
  static let summaryWords = [
    ["how", "many"], ["summary"], ["status"], ["overview"], ["progress"], ["count"], ["where", "we"], ["stand"], ["كم"],
    ["ملخص"], ["حالة"], ["نظرة"], ["تقدم"], ["عدد"], ["أين", "نحن"], ["چم"], ["شلون"], ["الوضع"], ["وين", "وصلنا"],
  ]
  static let helpWords = [
    ["help"], ["what", "can", "you"], ["who", "are", "you"], ["مساعدة"], ["ماذا", "تستطيع"], ["من", "أنت"],
    ["ساعدني"], ["شنو تسوي"], ["وش تسوي"], ["منو انت"],
  ]

  /// "Ship the catalogue — In Progress, due 14 Sep, Freight" (`describe`).
  static func describe(_ task: TasksAssistantTask, _ speaker: TasksAssistantSpeaker) -> String {
    var bits = [
      speaker.t("status.\(task.status.rawValue)"),
      task.dueAt.map { speaker.t("brain.due", ["date": speaker.day($0)]) } ?? speaker.t("brain.noDueDate"),
    ]
    if let project = task.project, !project.isEmpty { bits.append(project) }
    return "\(task.title) — \(bits.joined(separator: ", "))"
  }

  /// "• " lines, the first `limit`, and how many more (`list`).
  static func list(_ tasks: [TasksAssistantTask], _ speaker: TasksAssistantSpeaker, limit: Int = 8) -> String {
    var shown = tasks.prefix(limit).map { "• \(describe($0, speaker))" }
    if tasks.count > limit { shown.append(speaker.t("brain.andMore", ["n": String(tasks.count - limit)])) }
    return shown.joined(separator: "\n")
  }

  /// In order of `key`, keeping the board's order between equals (a stable sort).
  static func ordered(_ tasks: [TasksAssistantTask], by less: (TasksAssistantTask, TasksAssistantTask) -> Bool?)
    -> [TasksAssistantTask]
  {
    tasks.enumerated()
      .sorted { a, b in less(a.element, b.element) ?? (a.offset < b.offset) }
      .map(\.element)
  }

  /// `answerLocally(question, snapshot, i18n, modelConfigured)`.
  public static func answer(
    _ question: String, snapshot: TasksAssistantSnapshot, speaker: TasksAssistantSpeaker,
    modelConfigured: Bool = false, now: Date = Date()
  ) -> TasksAssistantAnswer {
    func say(_ text: String) -> TasksAssistantAnswer { TasksAssistantAnswer(text: text, source: .local) }
    let q = Array(JSText.trim(question.lowercased()).utf16)
    let counts = snapshot.counts
    let tasks = snapshot.tasks
    let open = tasks.filter { $0.status != .done }
    let zone = speaker.zone

    if tasks.isEmpty { return say(speaker.t("brain.noTasks")) }

    // Overdue
    if matches(q, overdueWords) {
      let overdue = tasks.filter { TasksAssistantDates.overdue($0, now: now) }
      if overdue.isEmpty { return say(speaker.t("brain.nothingOverdue")) }
      return say("\(speaker.tn("brain.overdueList", overdue.count))\n\n\(list(overdue, speaker))")
    }

    // Due today: a task due this morning is both, and belongs under today once.
    if matches(q, todayWords) {
      let today = open.filter { TasksAssistantDates.dueToday($0, now: now, zone: zone) }
      let todayIds = Set(today.map(\.id))
      let earlier = tasks.filter { TasksAssistantDates.overdue($0, now: now) && !todayIds.contains($0.id) }
      if today.isEmpty && earlier.isEmpty { return say(speaker.t("brain.nothingTodayOrOverdue")) }
      var parts = [
        today.isEmpty
          ? speaker.t("brain.nothingToday")
          : "\(speaker.t("brain.dueTodayHeading", ["tasks": speaker.tn("count.tasks", today.count)]))\n\n\(list(today, speaker))"
      ]
      if !earlier.isEmpty {
        parts.append(
          "\n\(speaker.t("brain.overdueBefore", ["tasks": speaker.tn("count.tasks", earlier.count)]))\n\n\(list(earlier, speaker))"
        )
      }
      return say(parts.joined(separator: "\n"))
    }

    // Review queue
    if matches(q, reviewWords) {
      let inReview = tasks.filter { $0.status == .inReview }
      if inReview.isEmpty { return say(speaker.t("brain.nothingInReview")) }
      return say("\(speaker.tn("brain.inReviewList", inReview.count))\n\n\(list(inReview, speaker))")
    }

    // Unassigned
    if matches(q, unassignedWords) {
      let unassigned = open.filter { $0.assignees.isEmpty }
      if unassigned.isEmpty { return say(speaker.t("brain.everyoneAssigned")) }
      return say("\(speaker.tn("brain.unassignedList", unassigned.count))\n\n\(list(unassigned, speaker))")
    }

    // Follow-ups, the soonest first
    if matches(q, followUpWords) {
      let followUps = ordered(open.filter { $0.followUpAt != nil }) { a, b in
        let x = a.followUpAt ?? .distantPast, y = b.followUpAt ?? .distantPast
        return x == y ? nil : x < y
      }
      if followUps.isEmpty { return say(speaker.t("brain.noFollowUps")) }
      return say("\(speaker.tn("brain.followUpList", followUps.count))\n\n\(list(followUps, speaker))")
    }

    // What should I work on: late, then today, then urgent, high, dated, undated.
    if matches(q, nextWords) {
      func weight(_ task: TasksAssistantTask) -> Int {
        if TasksAssistantDates.overdue(task, now: now) { return 0 }
        if TasksAssistantDates.dueToday(task, now: now, zone: zone) { return 1 }
        if task.priority == .urgent { return 2 }
        if task.priority == .high { return 3 }
        return task.dueAt != nil ? 4 : 5
      }
      let next = ordered(open) { a, b in
        let x = weight(a), y = weight(b)
        if x != y { return x < y }
        let p = a.dueAt ?? .distantFuture, r = b.dueAt ?? .distantFuture
        return p == r ? nil : p < r
      }
      if next.isEmpty { return say(speaker.t("brain.nothingOpen")) }
      return say("\(speaker.t("brain.workNext"))\n\n\(list(next, speaker, limit: 6))")
    }

    // Summary and counts
    if matches(q, summaryWords) {
      var lines = [
        speaker.t("brain.summaryLine", ["tasks": speaker.tn("count.tasks", counts.total), "done": String(counts.done)]),
        [
          "\(speaker.t("status.todo")) \(counts.todo)", "\(speaker.t("status.in_progress")) \(counts.inProgress)",
          "\(speaker.t("status.in_review")) \(counts.inReview)", "\(speaker.t("status.done")) \(counts.done)",
        ].joined(separator: " · "),
      ]
      if counts.overdue > 0 { lines.append(speaker.tn("brain.overdueCount", counts.overdue)) }
      if counts.dueToday > 0 { lines.append(speaker.tn("brain.dueTodayCount", counts.dueToday)) }
      if counts.unassigned > 0 { lines.append(speaker.tn("brain.noAssigneeCount", counts.unassigned)) }
      if counts.noDueDate > 0 { lines.append(speaker.tn("brain.noDueDateCount", counts.noDueDate)) }
      return say(lines.joined(separator: "\n"))
    }

    // What it can do
    if matches(q, helpWords) {
      return say(
        speaker.t(
          modelConfigured ? "brain.helpOffline" : "brain.help",
          [
            "q1": speaker.t("assistant.starter.overdue"), "q2": speaker.t("assistant.starter.today"),
            "q3": speaker.t("assistant.starter.next"), "q4": speaker.t("assistant.starter.review"),
            "q5": speaker.t("assistant.starter.summary"),
          ]))
    }

    return say(speaker.t(modelConfigured ? "brain.fallbackOffline" : "brain.fallback"))
  }
}

/// A proposal written out for the person who has to agree to it
/// (preview.ts): names rather than ids, the reader's dates rather than
/// instants. nil when the snapshot cannot make sense of it.
public enum TasksAssistantPreviewer {
  public static func preview(
    name: String, arguments args: [String: JSONValue], snapshot: TasksAssistantSnapshot,
    speaker: TasksAssistantSpeaker, now: Date = Date()
  ) -> TasksAssistantPreview? {
    typealias Row = TasksAssistantPreview.Row
    func text(_ key: String) -> String? { args[key]?.string }
    func taskTitle(_ id: String?) -> String? {
      guard let id, let title = snapshot.tasks.first(where: { $0.id == id })?.title, !title.isEmpty else { return nil }
      return title
    }
    func when(_ iso: String?) -> String? {
      guard let iso, !iso.isEmpty else { return nil }
      guard let date = TasksAssistantRun.instant(iso) ?? TasksAssistantRun.looseInstant(iso) else { return iso }
      return speaker.dateTime(date, now: now)
    }
    func row(_ label: String, _ value: String?) -> [Row] {
      guard let value, !value.isEmpty else { return [] }
      return [Row(label: label, value: value)]
    }
    // `statusMeta` and `priorityMeta`: an unknown value reads as the first.
    func statusLabel(_ raw: String) -> String {
      speaker.t("status.\((TaskStatus(rawValue: raw) ?? .todo).rawValue)")
    }
    func priorityLabel(_ raw: String) -> String {
      speaker.t("priority.\((TaskPriority(rawValue: raw) ?? .low).rawValue)")
    }

    switch name {
    case "create_task":
      guard let title = text("title"), !title.isEmpty else { return nil }
      let projectId = text("projectId")
      let people = (args["assigneeIds"]?.array ?? []).compactMap { id in
        snapshot.team.first(where: { $0.id == id.string })?.name
      }.filter { !$0.isEmpty }
      let priority = text("priority").flatMap { $0.isEmpty ? nil : $0 }
      let status = text("status").flatMap { $0.isEmpty ? nil : $0 }
      var rows = [Row(label: speaker.t("task.fieldTitle"), value: title)]
      rows += row(speaker.t("task.description"), text("description"))
      rows.append(
        Row(
          label: speaker.t("sort.project"),
          value: snapshot.projects.first(where: { $0.id == projectId })?.name ?? speaker.t("common.general")))
      rows.append(
        Row(
          label: speaker.t("table.assignees"),
          value: people.isEmpty ? speaker.t("filter.unassigned") : speaker.list(people)))
      rows += row(speaker.t("meta.dueDate"), when(text("dueAt")))
      rows += row(speaker.t("sort.priority"), priority.map(priorityLabel))
      rows += row(speaker.t("sort.status"), status.map(statusLabel))
      return TasksAssistantPreview(heading: speaker.t("assistant.proposeCreate"), rows: rows)

    case "set_task_status":
      guard let title = taskTitle(text("taskId")), let status = text("status"), !status.isEmpty else { return nil }
      return TasksAssistantPreview(
        heading: speaker.t("assistant.proposeStatus"),
        rows: [
          Row(label: speaker.t("table.task"), value: title), Row(label: speaker.t("sort.status"), value: statusLabel(status)),
        ])

    case "reschedule_task":
      guard let title = taskTitle(text("taskId")) else { return nil }
      return TasksAssistantPreview(
        heading: speaker.t("assistant.proposeReschedule"),
        rows: [
          Row(label: speaker.t("table.task"), value: title),
          Row(label: speaker.t("meta.dueDate"), value: when(text("dueAt")) ?? speaker.t("resched.noDueDate")),
        ])

    default:
      return nil
    }
  }
}
