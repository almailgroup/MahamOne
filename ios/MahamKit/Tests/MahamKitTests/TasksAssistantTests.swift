import Foundation
import Testing

@testable import MahamKit

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

// Maham AI, Maham Tasks' assistant, as the website answers
// (maham-tasks/src/lib/assistant/*.ts, src/lib/data/assistant-*.ts and
// worker/src/index.js). Invented sample data only.

/// The words the assistant uses, as Shared/Resources/tasks-en.json and tasks-ar.json have them.
enum AssistantWords {
  static let english: [String: String] = [
    "assistant.proposeCreate": "Create this task?",
    "assistant.proposeReschedule": "Change this due date?",
    "assistant.proposeStatus": "Move this task?",
    "assistant.starter.next": "What should I work on next?",
    "assistant.starter.overdue": "What is overdue?",
    "assistant.starter.review": "What is waiting in review?",
    "assistant.starter.summary": "Give me a status summary",
    "assistant.starter.today": "What is due today?",
    "brain.andMore": "…and {n} more.",
    "brain.due": "due {date}",
    "brain.dueTodayCount_one": "{n} task is due today.",
    "brain.dueTodayCount_other": "{n} tasks are due today.",
    "brain.dueTodayHeading": "Due today — {tasks}:",
    "brain.everyoneAssigned": "Every open task has someone on it.",
    "brain.fallback":
      "I cannot answer that one yet — my language model is not connected, so for now I only handle the tracking questions I can count from the board.\n\nTry: what is overdue, what is due today, what should I work on next, what is in review, or a status summary.",
    "brain.fallbackOffline":
      "I could not reach my language model just now, so I can only answer what I can count from the board.\n\nTry: what is overdue, what is due today, what should I work on next, what is in review, or a status summary — or ask me again in a moment.",
    "brain.followUpList_one": "{n} task has a follow-up set:",
    "brain.followUpList_other": "{n} tasks have a follow-up set:",
    "brain.help":
      "I am Maham AI, the assistant for this portal. I can see exactly the tasks you can see — no more.\n\nAsk me things like:\n• {q1}\n• {q2}\n• {q3}\n• {q4}\n• {q5}\n\nAnything more open-ended needs my language model, which is not connected yet.",
    "brain.helpOffline":
      "I am Maham AI, the assistant for this portal. I can see exactly the tasks you can see — no more.\n\nAsk me things like:\n• {q1}\n• {q2}\n• {q3}\n• {q4}\n• {q5}\n\nI could not reach my language model just now, so anything more open-ended will have to wait a moment.",
    "brain.inReviewList_one": "{n} task is in review:",
    "brain.inReviewList_other": "{n} tasks are in review:",
    "brain.noAssigneeCount_one": "{n} open task has no assignee.",
    "brain.noAssigneeCount_other": "{n} open tasks have no assignee.",
    "brain.noDueDate": "no due date",
    "brain.noDueDateCount_one": "{n} open task has no due date.",
    "brain.noDueDateCount_other": "{n} open tasks have no due date.",
    "brain.noFollowUps": "No follow-ups are set. You can add one from any task.",
    "brain.noTasks":
      "There are no tasks I can see yet. Once work is assigned to you it will show up here and I can track it.",
    "brain.nothingInReview": "Nothing is waiting in review right now.",
    "brain.nothingOpen": "Nothing open — everything visible to you is done.",
    "brain.nothingOverdue": "Nothing is overdue. Every task with a due date is still inside it.",
    "brain.nothingToday": "Nothing is due today.",
    "brain.nothingTodayOrOverdue": "Nothing is due today, and nothing is overdue.",
    "brain.overdueBefore": "Overdue from before today — {tasks}:",
    "brain.overdueCount_one": "{n} task is overdue.",
    "brain.overdueCount_other": "{n} tasks are overdue.",
    "brain.overdueList_one": "{n} task is overdue:",
    "brain.overdueList_other": "{n} tasks are overdue:",
    "brain.summaryLine": "{tasks} in view, {done} done.",
    "brain.unassignedList_one": "{n} open task has nobody assigned:",
    "brain.unassignedList_other": "{n} open tasks have nobody assigned:",
    "brain.workNext": "Here is what I would take first, overdue and due-today work ahead of the rest:",
    "common.general": "General",
    "count.tasks_one": "{n} task",
    "count.tasks_other": "{n} tasks",
    "filter.unassigned": "Unassigned",
    "meta.dueDate": "Due date",
    "priority.high": "High",
    "priority.low": "Low",
    "priority.medium": "Medium",
    "priority.urgent": "Urgent",
    "resched.noDueDate": "No due date",
    "sort.priority": "Priority",
    "sort.project": "Project",
    "sort.status": "Status",
    "status.done": "Done",
    "status.in_progress": "In Progress",
    "status.in_review": "In Review",
    "status.todo": "To Do",
    "table.assignees": "Assignees",
    "table.task": "Task",
    "task.description": "Description",
    "task.fieldTitle": "Title",
  ]

  static let arabic: [String: String] = [
    "assistant.proposeCreate": "إنشاء هذه المهمة؟",
    "assistant.proposeReschedule": "تغيير تاريخ الاستحقاق؟",
    "assistant.proposeStatus": "نقل هذه المهمة؟",
    "assistant.starter.next": "على ماذا أعمل تالياً؟",
    "assistant.starter.overdue": "ما المتأخر؟",
    "assistant.starter.review": "ما الذي ينتظر المراجعة؟",
    "assistant.starter.summary": "أعطني ملخص الحالة",
    "assistant.starter.today": "ما المستحق اليوم؟",
    "brain.andMore": "…و{n} أخرى.",
    "brain.due": "تستحق {date}",
    "brain.dueTodayCount_two": "مهمتان مستحقتان اليوم.",
    "brain.dueTodayCount_other": "{n} مهمة مستحقة اليوم.",
    "brain.dueTodayHeading": "مستحقة اليوم — {tasks}:",
    "brain.everyoneAssigned": "كل مهمة مفتوحة مسندة إلى شخص.",
    "brain.fallback":
      "لا أستطيع الإجابة عن هذا بعد — نموذجي اللغوي غير متصل، لذا أتعامل حالياً مع أسئلة المتابعة التي يمكنني عدّها من اللوحة فقط.\n\nجرّب: ما المتأخر، ما المستحق اليوم، على ماذا أعمل تالياً، ما الذي قيد المراجعة، أو ملخص الحالة.",
    "brain.fallbackOffline":
      "تعذّر الوصول إلى نموذجي اللغوي الآن، لذا لا يمكنني الإجابة إلا عمّا أستطيع عدّه من اللوحة.\n\nجرّب: ما المتأخر، ما المستحق اليوم، على ماذا أعمل تالياً، ما الذي قيد المراجعة، أو ملخص الحالة — أو اسألني مرة أخرى بعد قليل.",
    "brain.followUpList_two": "مهمتان لهما متابعة محددة:",
    "brain.followUpList_other": "{n} مهمة لها متابعة محددة:",
    "brain.help":
      "أنا Maham AI، مساعد هذه البوابة. أرى تماماً المهام التي تراها — لا أكثر.\n\nاسألني أشياء مثل:\n• {q1}\n• {q2}\n• {q3}\n• {q4}\n• {q5}\n\nأي سؤال أكثر انفتاحاً يحتاج إلى نموذجي اللغوي، وهو غير متصل بعد.",
    "brain.inReviewList_one": "مهمة واحدة قيد المراجعة:",
    "brain.inReviewList_other": "{n} مهمة قيد المراجعة:",
    "brain.noAssigneeCount_two": "مهمتان مفتوحتان بلا مكلّف.",
    "brain.noAssigneeCount_other": "{n} مهمة مفتوحة بلا مكلّف.",
    "brain.noDueDate": "بدون تاريخ استحقاق",
    "brain.noDueDateCount_one": "مهمة مفتوحة واحدة بلا تاريخ استحقاق.",
    "brain.noDueDateCount_other": "{n} مهمة مفتوحة بلا تاريخ استحقاق.",
    "brain.overdueBefore": "متأخرة من قبل اليوم — {tasks}:",
    "brain.overdueCount_two": "مهمتان متأخرتان.",
    "brain.overdueCount_other": "{n} مهمة متأخرة.",
    "brain.overdueList_two": "مهمتان متأخرتان:",
    "brain.overdueList_other": "{n} مهمة متأخرة:",
    "brain.summaryLine": "{tasks} في العرض، {done} منجزة.",
    "brain.unassignedList_two": "مهمتان مفتوحتان غير مسندتين:",
    "brain.unassignedList_other": "{n} مهمة مفتوحة غير مسندة:",
    "brain.workNext": "هذا ما سأبدأ به أولاً، المتأخر والمستحق اليوم قبل الباقي:",
    "common.general": "عام",
    "count.tasks_few": "{n} مهام",
    "count.tasks_one": "مهمة واحدة",
    "count.tasks_other": "{n} مهمة",
    "count.tasks_two": "مهمتان",
    "filter.unassigned": "غير مسندة",
    "meta.dueDate": "تاريخ الاستحقاق",
    "sort.status": "الحالة",
    "status.done": "منجزة",
    "status.in_progress": "قيد التنفيذ",
    "status.in_review": "قيد المراجعة",
    "status.todo": "للتنفيذ",
    "table.assignees": "المكلفون",
    "table.task": "المهمة",
  ]

  static let en = TasksI18n(arabic: false, words: english, english: english)
  static let ar = TasksI18n(arabic: true, words: arabic, english: english)
}

/// An invented board in the office's zone, read at noon in Kuwait on 29 November 2026.
enum AssistantBoard {
  static let zone = TimeZone(identifier: "Asia/Kuwait")!
  static let now = date("2026-11-29T09:00:00Z")

  static func date(_ text: String) -> Date { TasksAssistantRun.instant(text)! }
  static func id(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }

  static let memberA = TasksAssistantSnapshot.Named(id: id(101), name: "Team member A")
  static let memberB = TasksAssistantSnapshot.Named(id: id(102), name: "Team member B")
  static let warehouse = TasksAssistantSnapshot.Named(id: id(201), name: "Warehouse move")
  static let website = TasksAssistantSnapshot.Named(id: id(202), name: "Website refresh")

  /// Late two days; late since 09:00 today; due this evening; in review;
  /// undated with a follow-up; high and due in a fortnight.
  static let tasks = [
    TasksAssistantTask(
      id: id(1), title: "Draft the price list", status: .inProgress, priority: .high, project: "Warehouse move",
      dueAt: date("2026-11-27T10:00:00Z"), assignees: ["Team member A"]),
    TasksAssistantTask(id: id(2), title: "Book the meeting room", dueAt: date("2026-11-29T06:00:00Z")),
    TasksAssistantTask(
      id: id(3), title: "Order packing tape", priority: .urgent, dueAt: date("2026-11-29T15:00:00Z"),
      assignees: ["Team member B"]),
    TasksAssistantTask(
      id: id(4), title: "Check the floor plan", status: .inReview, priority: .low, project: "Website refresh",
      dueAt: date("2026-12-05T09:00:00Z"), followUpAt: date("2026-11-30T06:00:00Z"),
      assignees: ["Team member A", "Team member B"]),
    TasksAssistantTask(
      id: id(5), title: "Write the welcome note", followUpAt: date("2026-11-29T12:00:00Z"), assignees: ["Team member A"]),
    TasksAssistantTask(id: id(6), title: "Label the shelves", priority: .high, dueAt: date("2026-12-10T09:00:00Z")),
  ]

  static func snapshot(
    manager: Bool = true, tasks: [TasksAssistantTask] = tasks, locale: InterfaceLanguage = .en,
    replyIn: InterfaceLanguage? = nil
  ) -> TasksAssistantSnapshot {
    TasksAssistantSnapshot(
      viewer: .init(name: "Team lead", role: manager ? "manager" : "member", canManage: manager),
      projects: [warehouse, website], team: [memberA, memberB], locale: locale, replyIn: replyIn, timeZone: zone,
      takenAt: now, tasks: tasks,
      counts: .init(
        total: 10, todo: 4, inProgress: 1, inReview: 1, done: 4, overdue: 2, dueToday: 2, unassigned: 2, noDueDate: 1))
  }

  static let english = TasksAssistantSpeaker(words: AssistantWords.en, zone: zone)
  static let arabic = TasksAssistantSpeaker(words: AssistantWords.ar, zone: zone)

  static func local(
    _ question: String, speaker: TasksAssistantSpeaker = english, snapshot: TasksAssistantSnapshot = snapshot(),
    configured: Bool = false
  ) -> String {
    TasksAssistantBrain.answer(question, snapshot: snapshot, speaker: speaker, modelConfigured: configured, now: now).text
  }

  /// A task's line as the brain writes it.
  static func line(_ n: Int, _ speaker: TasksAssistantSpeaker = english) -> String {
    "• " + TasksAssistantBrain.describe(tasks[n - 1], speaker)
  }
}

@Suite struct TasksAssistantLanguageTests {
  @Test("the script the question starts in decides; with no letters the interface does")
  func language() {
    #expect(TasksAssistant.answerLanguage("What is overdue?", ui: .ar) == .en)
    #expect(TasksAssistant.answerLanguage("شنو المتأخر؟", ui: .en) == .ar)
    #expect(TasksAssistant.answerLanguage("3?", ui: .ar) == .ar)
    #expect(TasksAssistant.answerLanguage("٣؟", ui: .en) == .en)
    #expect(TasksAssistant.answerLanguage("", ui: .ar) == .ar)
    // An Arabic question about an English title, and the known limit.
    #expect(TasksAssistant.answerLanguage("شنو حالة Draft the price list؟", ui: .en) == .ar)
    #expect(TasksAssistant.answerLanguage("Draft the price list شنو حالته؟", ui: .ar) == .en)
    #expect(TasksAssistant.answerLanguage("  «ما المتأخر» please", ui: .en) == .ar)
  }

  @Test("arabicShare counts letters only")
  func share() {
    #expect(TasksAssistant.arabicShare("abc") == 0)
    #expect(TasksAssistant.arabicShare("شنو") == 1)
    #expect(TasksAssistant.arabicShare("ab شن") == 0.5)
    #expect(TasksAssistant.arabicShare("123 ٣") == 0)
  }
}

@Suite struct TasksAssistantBrainTests {
  typealias B = AssistantBoard

  @Test("overdue: late work, oldest first as the board has it")
  func overdue() {
    let expected = "2 tasks are overdue:\n\n\(B.line(1))\n\(B.line(2))"
    #expect(B.local("What is overdue?") == expected)
    #expect(B.local("anything LATE?") == expected)
    #expect(B.local("what is past its due date") == expected)
    #expect(B.line(1).hasPrefix("• Draft the price list — In Progress, due "))
    #expect(B.line(1).hasSuffix(", Warehouse move"))
    #expect(B.line(5) == "• Write the welcome note — To Do, no due date")
    let none = B.snapshot(tasks: [B.tasks[5]])
    #expect(B.local("what's overdue", snapshot: none) == AssistantWords.english["brain.nothingOverdue"])
  }

  @Test("today: due today once, then what was late before it")
  func today() {
    #expect(
      B.local("What is due today?")
        == "Due today — 2 tasks:\n\n\(B.line(2))\n\(B.line(3))\n\nOverdue from before today — 1 task:\n\n\(B.line(1))")
    #expect(B.local("today?", snapshot: B.snapshot(tasks: [B.tasks[5]])) == "Nothing is due today, and nothing is overdue.")
    #expect(
      B.local("today?", snapshot: B.snapshot(tasks: [B.tasks[0], B.tasks[5]]))
        == "Nothing is due today.\n\nOverdue from before today — 1 task:\n\n\(B.line(1))")
  }

  @Test("review, unassigned and follow-ups")
  func queues() {
    #expect(B.local("What is waiting in review?") == "1 task is in review:\n\n\(B.line(4))")
    #expect(B.local("which tasks have nobody on them") == "2 open tasks have nobody assigned:\n\n\(B.line(2))\n\(B.line(6))")
    #expect(B.local("unassigned?") == "2 open tasks have nobody assigned:\n\n\(B.line(2))\n\(B.line(6))")
    // The soonest follow-up first.
    #expect(B.local("What should I chase?") == "2 tasks have a follow-up set:\n\n\(B.line(5))\n\(B.line(4))")
    #expect(B.local("approval?", snapshot: B.snapshot(tasks: [B.tasks[0]])) == "Nothing is waiting in review right now.")
    #expect(B.local("reminders", snapshot: B.snapshot(tasks: [B.tasks[0]])) == AssistantWords.english["brain.noFollowUps"])
    #expect(
      B.local("nobody?", snapshot: B.snapshot(tasks: [B.tasks[0]])) == AssistantWords.english["brain.everyoneAssigned"])
  }

  @Test("what next: late, today, urgent, high, dated, undated; six at most")
  func next() {
    let order = [1, 2, 3, 6, 4, 5].map { B.line($0) }.joined(separator: "\n")
    #expect(B.local("What should I work on next?") == "\(AssistantWords.english["brain.workNext"]!)\n\n\(order)")
    let more = B.snapshot(tasks: B.tasks + [TasksAssistantTask(id: B.id(7), title: "Sweep the loading bay")])
    #expect(B.local("my tasks", snapshot: more).hasSuffix("\(B.line(5))\n…and 1 more."))
    let done = B.snapshot(tasks: [TasksAssistantTask(id: B.id(8), title: "Finished thing", status: .done)])
    #expect(B.local("where do I start", snapshot: done) == AssistantWords.english["brain.nothingOpen"])
  }

  @Test("summary from the counts")
  func summary() {
    #expect(
      B.local("Give me a status summary")
        == """
        10 tasks in view, 4 done.
        To Do 4 · In Progress 1 · In Review 1 · Done 4
        2 tasks are overdue.
        2 tasks are due today.
        2 open tasks have no assignee.
        1 open task has no due date.
        """)
  }

  @Test("help, the fallback, and saying which of the two is true")
  func helpAndFallback() {
    let help = B.local("help")
    #expect(help.contains("• What is overdue?\n• What is due today?\n• What should I work on next?"))
    #expect(help.hasSuffix("which is not connected yet."))
    #expect(B.local("who are you", configured: true).hasSuffix("will have to wait a moment."))
    #expect(B.local("Tell me a joke") == AssistantWords.english["brain.fallback"])
    #expect(B.local("Tell me a joke", configured: true) == AssistantWords.english["brain.fallbackOffline"])
    #expect(B.local("help", snapshot: B.snapshot(tasks: [])) == AssistantWords.english["brain.noTasks"])
  }

  @Test("Arabic and Kuwaiti questions, answered in Arabic")
  func arabic() {
    let ar = B.arabic
    #expect(B.local("شنو المتأخر؟", speaker: ar) == "مهمتان متأخرتان:\n\n\(B.line(1, ar))\n\(B.line(2, ar))")
    #expect(B.local("ما المتأخر؟", speaker: ar).hasPrefix("مهمتان متأخرتان:"))
    #expect(B.line(1, ar).hasPrefix("• Draft the price list — قيد التنفيذ, تستحق "))
    #expect(
      B.local("ما المستحق اليوم؟", speaker: ar)
        == "مستحقة اليوم — مهمتان:\n\n\(B.line(2, ar))\n\(B.line(3, ar))\n\nمتأخرة من قبل اليوم — مهمة واحدة:\n\n\(B.line(1, ar))")
    #expect(B.local("ما الذي ينتظر المراجعة؟", speaker: ar) == "مهمة واحدة قيد المراجعة:\n\n\(B.line(4, ar))")
    #expect(B.local("شي محد ماسكه؟", speaker: ar).hasPrefix("مهمتان مفتوحتان غير مسندتين:"))
    #expect(B.local("منو عليه متابعة", speaker: ar).hasPrefix("مهمتان لهما متابعة محددة:"))
    #expect(B.local("شنو أسوي الحين؟", speaker: ar).hasPrefix(AssistantWords.arabic["brain.workNext"]!))
    #expect(B.local("على ماذا أعمل تالياً؟", speaker: ar).hasPrefix(AssistantWords.arabic["brain.workNext"]!))
    #expect(B.local("شلون الوضع؟", speaker: ar).hasPrefix("10 مهام في العرض، 4 منجزة.\nللتنفيذ 4 · قيد التنفيذ 1"))
    #expect(B.local("أعطني ملخص الحالة", speaker: ar).hasPrefix("10 مهام في العرض"))
    #expect(B.local("منو انت", speaker: ar).hasPrefix("أنا Maham AI"))
    #expect(B.local("كيف الجو", speaker: ar) == AssistantWords.arabic["brain.fallback"])
  }
}

@Suite struct TasksAssistantPreviewTests {
  typealias B = AssistantBoard

  @Test("a new task in names: project, people, the date, as given")
  func create() {
    let preview = TasksAssistantPreviewer.preview(
      name: "create_task",
      arguments: [
        "title": "Count the chairs", "projectId": .string(B.warehouse.id),
        "assigneeIds": [.string(B.memberA.id), .string(B.memberB.id), "not-on-the-team"],
        "dueAt": "2026-12-01T10:00:00.000Z", "priority": "high",
      ], snapshot: B.snapshot(), speaker: B.english, now: B.now)
    #expect(preview?.heading == "Create this task?")
    #expect(preview?.rows.map(\.label) == ["Title", "Project", "Assignees", "Due date", "Priority"])
    #expect(preview?.rows[0].value == "Count the chairs")
    #expect(preview?.rows[1].value == "Warehouse move")
    #expect(preview?.rows[2].value == "Team member A and Team member B")
    #expect(preview?.rows[3].value == B.english.dateTime(B.date("2026-12-01T10:00:00Z"), now: B.now))
    #expect(preview?.rows[4].value == "High")

    let bare = TasksAssistantPreviewer.preview(
      name: "create_task", arguments: ["title": "Count the chairs", "description": "Both floors"],
      snapshot: B.snapshot(), speaker: B.english, now: B.now)
    #expect(
      bare?.rows.map(\.value) == ["Count the chairs", "Both floors", "General", "Unassigned"])
    #expect(
      TasksAssistantPreviewer.preview(
        name: "create_task", arguments: ["title": ""], snapshot: B.snapshot(), speaker: B.english) == nil)
  }

  @Test("status and due date name the task; one not on the board is no proposal")
  func change() {
    let status = TasksAssistantPreviewer.preview(
      name: "set_task_status", arguments: ["taskId": .string(B.id(3)), "status": "in_progress"],
      snapshot: B.snapshot(), speaker: B.english)
    #expect(status == TasksAssistantPreview(heading: "Move this task?", rows: [
      .init(label: "Task", value: "Order packing tape"), .init(label: "Status", value: "In Progress"),
    ]))
    let cleared = TasksAssistantPreviewer.preview(
      name: "reschedule_task", arguments: ["taskId": .string(B.id(3))], snapshot: B.snapshot(), speaker: B.english)
    #expect(cleared?.rows.last == .init(label: "Due date", value: "No due date"))
    let unknown = TasksAssistantPreviewer.preview(
      name: "set_task_status", arguments: ["taskId": .string(B.id(99)), "status": "done"], snapshot: B.snapshot(),
      speaker: B.english)
    #expect(unknown == nil)
    #expect(
      TasksAssistantPreviewer.preview(name: "delete_task", arguments: [:], snapshot: B.snapshot(), speaker: B.english)
        == nil)
  }

  @Test("lists of people join as each language does")
  func lists() {
    #expect(B.english.list(["A"]) == "A")
    #expect(B.english.list(["A", "B", "C"]) == "A, B, and C")
    #expect(B.arabic.list(["A", "B", "C"]) == "A وB وC")
  }
}

@Suite struct TasksAssistantRequestTests {
  typealias B = AssistantBoard

  static let history: [TasksAssistantMessage] = [
    .init(role: .user, text: "What is overdue?"),
    .init(role: .assistant, text: "2 tasks are overdue."),
    .init(role: .assistant, text: "", action: .init(name: "set_task_status")),
    .init(role: .user, text: "Move the tape to in progress"),
  ]

  @Test("the system prompt, the three proposals and the turns")
  func body() throws {
    let body = TasksAssistantGemini.requestBody(messages: Self.history, snapshot: B.snapshot())
    let system = try #require(body["systemInstruction"]?["parts"]?[0]?["text"]?.string)
    #expect(system.hasPrefix("You are the assistant inside the Maham Tasks portal. You answer questions\n"))
    #expect(system.contains("\nAnswer in English.\nThe reader is Team lead (manager). It is now "))
    #expect(system.contains(" in Asia/Kuwait;\nthat clock decides what counts as today, overdue and this week.\nRules:\n"))
    #expect(system.contains("- You can create a task, move one to another status, and change a due date,"))
    #expect(system.contains("\nto do 4, in progress 1,\nin review 1, done 4,\noverdue 2,\ndue today 2,\nunassigned 2, no due date 1,\ntotal 10.\n"))
    #expect(system.contains("\nThe board (6 of 6 tasks):\nid | title | status | priority | due | project | assignees\n"))
    #expect(system.contains("\n- \(B.id(4)) | Check the floor plan | in review | low priority | "))
    #expect(system.contains(" | Website refresh | Team member A، Team member B | follow up "))
    #expect(system.contains("\n- \(B.id(2)) | Book the meeting room | to do | medium priority | "))
    #expect(system.contains("| General | unassigned\n"))
    #expect(system.contains("\n- \(B.id(5)) | Write the welcome note | to do | medium priority | no due date | General |"))
    #expect(system.hasSuffix("Projects (id | name):\n- \(B.warehouse.id) | Warehouse move\n- \(B.website.id) | Website refresh\nPeople (id | name):\n- \(B.memberA.id) | Team member A\n- \(B.memberB.id) | Team member B"))
    #expect(!system.contains("\n\n"))

    let names = body["tools"]?[0]?["functionDeclarations"]?.array?.compactMap { $0["name"]?.string }
    #expect(names == ["create_task", "set_task_status", "reschedule_task"])
    let create = body["tools"]?[0]?["functionDeclarations"]?[0]
    #expect(create?["parameters"]?["required"] == ["title"])
    #expect(create?["parameters"]?["properties"]?["priority"]?["enum"] == ["low", "medium", "high", "urgent"])
    #expect(body["tools"]?[0]?["functionDeclarations"]?[1]?["parameters"]?["required"] == ["taskId", "status"])
    #expect(body["tools"]?[0]?["functionDeclarations"]?[2]?["parameters"]?["required"] == ["taskId"])

    // The turn that only proposed something is not sent back.
    #expect(
      body["contents"]
        == [
          ["role": "user", "parts": [["text": "What is overdue?"]]],
          ["role": "model", "parts": [["text": "2 tasks are overdue."]]],
          ["role": "user", "parts": [["text": "Move the tape to in progress"]]],
        ])
    #expect(body["generationConfig"] == ["temperature": 0.2, "maxOutputTokens": 4096])
    #expect(body.object?.keys.contains("toolConfig") == false)
  }

  @Test("a member is told no and given no tools")
  func member() throws {
    let body = TasksAssistantGemini.requestBody(messages: Self.history, snapshot: B.snapshot(manager: false))
    #expect(body.object?.keys.contains("tools") == false)
    let system = try #require(body["systemInstruction"]?["parts"]?[0]?["text"]?.string)
    #expect(system.contains("- You can read and count. You cannot create, edit, assign or delete anything;"))
    #expect(!system.contains("Projects (id | name):"))
    #expect(!system.contains("People (id | name):"))
  }

  @Test("an Arabic question gets the board in Arabic and the Kuwaiti brief")
  func arabic() {
    let system = TasksAssistantGemini.brief(B.snapshot(replyIn: .ar))
    #expect(system.contains("Answer in Kuwaiti Arabic — the everyday spoken Arabic of Kuwait, not"))
    #expect(!system.contains("Answer in English."))
    #expect(system.contains("\nللتنفيذ 4, قيد التنفيذ 1,\nقيد المراجعة 1, منجزة 4,\nمتأخرة 2,\nتستحق اليوم 2,\n"))
    #expect(system.contains("\nالبورد (6 من 6 مهمة):\nالمعرّف | العنوان | الحالة | الأولوية | الموعد | المشروع | المكلفون\n"))
    #expect(system.contains("| Write the welcome note | للتنفيذ | أولوية متوسطة | بدون موعد | المهام العامة |"))
    #expect(system.contains("\nالمشاريع (المعرّف | الاسم):\n"))
    // The interface language when the question did not say.
    #expect(TasksAssistantGemini.brief(B.snapshot(locale: .ar)).contains("Answer in Kuwaiti Arabic"))
  }

  @Test("at most 200 tasks and the last 12 turns")
  func limits() {
    let many = (1...205).map { TasksAssistantTask(id: B.id($0), title: "Task \($0)") }
    let system = TasksAssistantGemini.brief(B.snapshot(tasks: many))
    #expect(system.contains("The board (200 of 205 tasks):"))
    #expect(system.contains("…and 5 more not listed. Say so if it matters."))
    #expect(!system.contains("| Task 201 |"))
    let turns = (1...15).map { TasksAssistantMessage(role: $0 % 2 == 1 ? .user : .assistant, text: "Turn \($0)") }
    let contents = TasksAssistantGemini.requestBody(messages: turns, snapshot: B.snapshot())["contents"]?.array ?? []
    #expect(contents.count == 12)
    #expect(contents.first?["parts"]?[0]?["text"] == "Turn 4")
  }
}

@Suite struct TasksAssistantReplyTests {
  @Test("text parts, not thoughts, trimmed")
  func text() throws {
    let reply = try TasksAssistantGemini.read([
      "candidates": [
        ["content": ["parts": [["text": "thinking…", "thought": true], ["text": "  Two tasks "], ["text": "are late. "]]]]
      ]
    ])
    #expect(reply.text == "Two tasks are late.")
    #expect(reply.call == nil)
  }

  @Test("a function call is a proposal")
  func call() throws {
    let reply = try TasksAssistantGemini.read([
      "candidates": [
        [
          "content": [
            "parts": [
              ["functionCall": ["name": "set_task_status", "args": ["taskId": "x", "status": "done"]]],
              ["functionCall": ["name": "reschedule_task"]],
            ]
          ]
        ]
      ]
    ])
    #expect(reply.text == "")
    #expect(reply.call == .init(name: "set_task_status", arguments: ["taskId": "x", "status": "done"]))
    let bare = try TasksAssistantGemini.read(["candidates": [["content": ["parts": [["functionCall": ["name": "x"]]]]]]])
    #expect(bare.call?.arguments == [:])
  }

  @Test("blocked, empty and error replies are failures")
  func failures() {
    #expect(throws: AIError.self) { try TasksAssistantGemini.read(["promptFeedback": ["blockReason": "SAFETY"]]) }
    #expect(throws: AIError.self) {
      try TasksAssistantGemini.read(["candidates": [["content": ["parts": [["text": "  "]]], "finishReason": "MAX_TOKENS"]]])
    }
    #expect(throws: AIError.self) { try TasksAssistantGemini.read(["candidates": []]) }
    #expect(throws: AIError.self) { try TasksAssistantGemini.read(["error": ["code": "upstream_error", "status": 502]]) }
  }
}

@Suite struct TasksAssistantRunTests {
  typealias B = AssistantBoard

  func command(_ name: String, _ args: [String: JSONValue]) throws -> TasksAssistantCommand {
    try TasksAssistantRun.validate(TasksAssistantAction(name: name, arguments: args))
  }

  func refused(_ name: String, _ args: [String: JSONValue]) -> String? {
    do {
      _ = try command(name, args)
      return nil
    } catch {
      return (error as? TasksActionError)?.key ?? "?"
    }
  }

  @Test("a new task: trimmed, defaults filled, ids and the date checked")
  func create() throws {
    let made = try command(
      "create_task",
      [
        "title": "  Count the chairs  ", "description": " Both floors ", "projectId": .string(B.warehouse.id),
        "assigneeIds": [.string(B.memberA.id)], "dueAt": "2026-12-01T13:00:00+03:00", "status": "in_progress",
      ])
    var draft = TaskDraft(
      title: "Count the chairs", description: "Both floors", status: .inProgress, priority: .medium,
      dueAt: B.date("2026-12-01T10:00:00Z"), projectId: B.warehouse.id, assigneeIds: [B.memberA.id])
    #expect(made == .create(draft))
    draft = TaskDraft(title: "Count the chairs")
    #expect(try command("create_task", ["title": "Count the chairs", "projectId": nil]) == .create(draft))

    let bad = "assistant.badProposal"
    #expect(refused("create_task", [:]) == bad)
    #expect(refused("create_task", ["title": "   "]) == bad)
    #expect(refused("create_task", ["title": .string(String(repeating: "x", count: 201))]) == bad)
    #expect(refused("create_task", ["title": .string(String(repeating: "x", count: 200))]) == nil)
    #expect(refused("create_task", ["title": "A", "description": nil]) == bad)
    #expect(refused("create_task", ["title": "A", "projectId": "warehouse"]) == bad)
    #expect(refused("create_task", ["title": "A", "assigneeIds": .string(B.memberA.id)]) == bad)
    #expect(refused("create_task", ["title": "A", "assigneeIds": .array((1...21).map { .string(B.id($0)) })]) == bad)
    #expect(refused("create_task", ["title": "A", "assigneeIds": ["someone"]]) == bad)
    #expect(refused("create_task", ["title": "A", "priority": "critical"]) == bad)
    #expect(refused("create_task", ["title": "A", "status": "archived"]) == bad)
    #expect(refused("create_task", ["title": "A", "dueAt": "2026-12-01"]) == bad)
    #expect(refused("create_task", ["title": "A", "dueAt": "tomorrow"]) == bad)
  }

  @Test("instants as zod reads them")
  func instants() {
    let ten = B.date("2026-12-01T10:00:00Z")
    #expect(TasksAssistantRun.instant("2026-12-01T10:00Z") == ten)
    #expect(TasksAssistantRun.instant("2026-12-01T10:00:00.000Z") == ten)
    #expect(TasksAssistantRun.instant("2026-12-01T13:00:00+0300") == ten)
    #expect(TasksAssistantRun.instant("2026-12-01T07:30:00-02:30") == ten)
    #expect(TasksAssistantRun.instant("2026-12-01T10:00:00.5Z") == ten.addingTimeInterval(0.5))
    #expect(TasksAssistantRun.instant("2024-02-29T00:00:00Z") != nil)
    for wrong in [
      "2025-02-29T00:00:00Z", "2026-12-01T24:00:00Z", "2026-12-01T10:60Z", "2026-13-01T10:00Z", "2026-12-01T10:00:00",
      "2026-12-01 10:00:00Z", "2026-12-01T10:00:00.Z", "2026-12-01T10:00:00Zjunk",
    ] {
      #expect(TasksAssistantRun.instant(wrong) == nil, "\(wrong)")
    }
  }

  @Test("a status or a due date for one task")
  func change() throws {
    #expect(
      try command("set_task_status", ["taskId": .string(B.id(3)), "status": "in_review"])
        == .setStatus(taskId: B.id(3), status: .inReview))
    #expect(refused("set_task_status", ["taskId": .string(B.id(3))]) == "assistant.badProposal")
    #expect(refused("set_task_status", ["taskId": "3", "status": "done"]) == "assistant.badProposal")
    #expect(refused("set_task_status", ["taskId": .string(B.id(3)), "status": "closed"]) == "assistant.badProposal")
    #expect(try command("reschedule_task", ["taskId": .string(B.id(3))]) == .reschedule(taskId: B.id(3), dueAt: nil))
    #expect(
      try command("reschedule_task", ["taskId": .string(B.id(3)), "dueAt": nil]) == .reschedule(taskId: B.id(3), dueAt: nil))
    #expect(
      try command("reschedule_task", ["taskId": .string(B.id(3)), "dueAt": "2026-12-01T10:00:00Z"])
        == .reschedule(taskId: B.id(3), dueAt: B.date("2026-12-01T10:00:00Z")))
    #expect(refused("reschedule_task", ["taskId": .string(B.id(3)), "dueAt": 5]) == "assistant.badProposal")
    #expect(refused("delete_task", ["taskId": .string(B.id(3))]) == "assistant.unknownAction")
    #expect(TasksAssistantRun.isUUID("ABCDEF00-0000-4000-8000-000000000001"))
    #expect(!TasksAssistantRun.isUUID("abcdef00-0000-4000-8000-00000000000g"))
  }

  @Test("what a member may not do by hand is refused before it is sent")
  func refusals() {
    let member = TasksPermissions(role: .member, userId: "me")
    let manager = TasksPermissions(role: .manager, userId: "lead")
    let mine = TaskItem(id: B.id(3), title: "Order packing tape", assigneeIds: ["me"])
    let theirs = TaskItem(id: B.id(4), title: "Check the floor plan", assigneeIds: ["someone"])
    var finished = mine
    finished.status = .done
    let create = TasksAssistantCommand.create(TaskDraft(title: "A"))
    #expect(TasksAssistantRun.refusal(create, task: nil, can: member) == "db.noPermission")
    #expect(TasksAssistantRun.refusal(create, task: nil, can: manager) == nil)
    let start = TasksAssistantCommand.setStatus(taskId: mine.id, status: .inProgress)
    #expect(TasksAssistantRun.refusal(start, task: mine, can: member) == nil)
    #expect(TasksAssistantRun.refusal(start, task: theirs, can: member) == "action.noPermissionUpdateTask")
    #expect(TasksAssistantRun.refusal(start, task: nil, can: manager) == "action.noPermissionUpdateTask")
    let finish = TasksAssistantCommand.setStatus(taskId: mine.id, status: .done)
    #expect(TasksAssistantRun.refusal(finish, task: mine, can: member) == "kanban.doneGate")
    #expect(TasksAssistantRun.refusal(finish, task: mine, can: manager) == nil)
    #expect(TasksAssistantRun.refusal(start, task: finished, can: member) == "kanban.reopenGate")
    let move = TasksAssistantCommand.reschedule(taskId: mine.id, dueAt: nil)
    #expect(TasksAssistantRun.refusal(move, task: mine, can: member) == "action.noPermissionReschedule")
    #expect(TasksAssistantRun.refusal(move, task: mine, can: manager) == nil)
    #expect(TasksAssistantRun.refusal(move, task: nil, can: manager) == "action.noPermissionReschedule")
  }
}

@Suite struct TasksAssistantTurnTests {
  typealias B = AssistantBoard

  func ask(
    _ question: String, network: AIFakeNetwork?, snapshot: TasksAssistantSnapshot = B.snapshot(),
    tokens: AITokens = .fake()
  ) async -> TasksAssistantAnswer {
    let messages = [TasksAssistantMessage(role: .user, text: question)]
    return await TasksAssistant.answer(
      question: question, messages: messages, snapshot: snapshot, english: AssistantWords.en,
      arabic: AssistantWords.ar, client: network.map { AIClient(baseURL: "https://ai.example.test", network: $0) },
      token: tokens, now: B.now)
  }

  static func reply(_ parts: [JSONValue]) -> AIFakeNetwork.Reply {
    let body: JSONValue = ["candidates": [["content": ["role": "model", "parts": .array(parts)]]]]
    return .text(status: 200, String(decoding: (try? body.data()) ?? Data(), as: UTF8.self))
  }

  @Test("the question is checked first")
  func question() throws {
    func key(_ messages: [TasksAssistantMessage]) -> String? {
      do {
        _ = try TasksAssistant.question(in: messages)
        return nil
      } catch {
        return (error as? TasksActionError)?.key
      }
    }
    #expect(key([]) == "action.askSomething")
    #expect(key([.init(role: .user, text: "  \n ")]) == "action.askSomething")
    #expect(key([.init(role: .user, text: String(repeating: "q", count: 2001))]) == "action.questionTooLong")
    #expect(key([.init(role: .user, text: String(repeating: "q", count: 2000))]) == nil)
    let latest = [TasksAssistantMessage(role: .user, text: "first"), .init(role: .assistant, text: "answer"), .init(role: .user, text: "second")]
    #expect(try TasksAssistant.question(in: latest) == "second")
  }

  @Test("the model's answer, sent with the person's token to /v1/generate")
  func model() async throws {
    let network = AIFakeNetwork(Self.reply([["text": "Two tasks are late."]]))
    let answer = await ask("What is late?", network: network)
    #expect(answer == TasksAssistantAnswer(text: "Two tasks are late.", source: .gemini))
    let request = try #require(network.seen.first)
    #expect(request.url?.absoluteString == "https://ai.example.test/v1/generate")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(AIClientTests.bearer)")
    let body = try JSONValue.parse(try #require(request.httpBody))
    #expect(body["tools"]?[0]?["functionDeclarations"]?.array?.count == 3)
    #expect(body["contents"] == [["role": "user", "parts": [["text": "What is late?"]]]])
  }

  @Test("a proposal comes back worded, in the interface's language")
  func proposal() async {
    let network = AIFakeNetwork(
      Self.reply([
        ["text": "I can move it for you."],
        ["functionCall": ["name": "set_task_status", "args": ["taskId": .string(B.id(3)), "status": "in_progress"]]],
      ]))
    let answer = await ask("Start the tape order", network: network)
    #expect(answer.source == .gemini)
    #expect(answer.text == "I can move it for you.")
    #expect(answer.action?.name == "set_task_status")
    #expect(answer.action?.arguments == ["taskId": .string(B.id(3)), "status": "in_progress"])
    #expect(answer.action?.preview?.heading == "Move this task?")
  }

  @Test("a proposal about a task not on the board, with nothing said, falls back")
  func unreadableProposal() async {
    let network = AIFakeNetwork(
      Self.reply([["functionCall": ["name": "set_task_status", "args": ["taskId": .string(B.id(99)), "status": "done"]]]]))
    let answer = await ask("What is overdue?", network: network)
    #expect(answer.source == .local)
    #expect(answer.action == nil)
    #expect(answer.text.hasPrefix("2 tasks are overdue:"))
  }

  @Test("any failure answers locally, saying the model could not be reached")
  func failures() async {
    let refused = AIFakeNetwork(
      .text(status: 401, #"{"error":{"code":"unauthorized"}}"#), .text(status: 401, #"{"error":{"code":"unauthorized"}}"#))
    let answer = await ask("Tell me a joke", network: refused)
    #expect(answer == TasksAssistantAnswer(text: AssistantWords.english["brain.fallbackOffline"]!, source: .local))
    #expect(refused.seen.count == 2)

    let offline = await ask("What is overdue?", network: AIFakeNetwork(.failure(URLError(.notConnectedToInternet))))
    #expect(offline.source == .local)
    #expect(offline.text.hasPrefix("2 tasks are overdue:"))

    let signedOut = await ask("help", network: AIFakeNetwork(), tokens: .fake(current: nil))
    #expect(signedOut.text.hasSuffix("will have to wait a moment."))

    let forbidden = await ask("help", network: AIFakeNetwork(.text(status: 403, #"{"error":{"code":"forbidden"}}"#)))
    #expect(forbidden.source == .local)

    let garbled = await ask("help", network: AIFakeNetwork(.text(status: 200, "<html>")))
    #expect(garbled.source == .local)
  }

  @Test("a busy model is asked once more")
  func busy() async {
    let network = AIFakeNetwork(
      .text(status: 503, #"{"error":{"code":"upstream_error","message":"busy","status":503}}"#),
      Self.reply([["text": "Back again."]]))
    let answer = await ask("Anything?", network: network)
    #expect(answer == TasksAssistantAnswer(text: "Back again.", source: .gemini))
    #expect(network.seen.count == 2)
  }

  @Test("no model at all says so; an Arabic question is answered in Arabic")
  func local() async {
    let none = await ask("Tell me a joke", network: nil)
    #expect(none == TasksAssistantAnswer(text: AssistantWords.english["brain.fallback"]!, source: .local))
    let arabic = await ask("شنو المتأخر؟", network: AIFakeNetwork(.failure(URLError(.timedOut))))
    #expect(arabic.text.hasPrefix("مهمتان متأخرتان:"))
  }
}

@Suite struct TasksAssistantSnapshotTests {
  @Test("built from the board as the website builds it")
  func build() throws {
    let zone = AssistantBoard.zone
    let now = AssistantBoard.now
    let lead = TasksProfile(id: "lead", email: "lead@example.test", fullName: "Team lead", avatarURL: nil, role: .manager, jobTitle: nil)
    let helper = TasksProfile(id: "helper", email: "helper@example.test", fullName: nil, avatarURL: nil, role: .member, jobTitle: nil)
    let project = TasksProject(id: "p1", name: "Warehouse move", description: nil, archivedAt: nil, createdAt: nil, createdBy: nil)
    let open = [
      TaskItem(id: "t1", projectId: "p1", title: "Draft the price list", dueAt: AssistantBoard.date("2026-11-30T09:00:00Z"), assigneeIds: ["lead", "helper"]),
      TaskItem(id: "t2", projectId: "archived", title: "Book the meeting room"),
    ]
    var counts = TaskCounts()
    counts.total = 5
    counts.done = 3
    counts.todo = 2
    let snapshot = TasksAssistantSnapshot.build(
      viewer: lead, open: open, counts: counts, projects: [project], team: [lead, helper], locale: .ar, zone: zone, now: now)
    #expect(snapshot.viewer == .init(name: "Team lead", role: "manager", canManage: true))
    #expect(snapshot.team.map(\.name) == ["Team lead", "helper@example.test"])
    #expect(snapshot.tasks.map(\.project) == ["Warehouse move", nil])
    #expect(snapshot.tasks[0].assignees == ["Team lead", "helper@example.test"])
    #expect(snapshot.counts == .init(total: 5, todo: 2, done: 3, unassigned: 1, noDueDate: 1))

    let json = try JSONValue.parse(try JSONEncoder().encode(snapshot))
    #expect(json["timeZone"] == "Asia/Kuwait")
    #expect(json["locale"] == "ar")
    #expect(json.object?.keys.contains("replyIn") == false)
    #expect(json["takenAt"] == "2026-11-29T09:00:00.000Z")
    #expect(json["tasks"]?[0]?["dueAt"] == "2026-11-30T09:00:00.000Z")
    #expect(json["tasks"]?[1]?["dueAt"] == .null)
    #expect(json["counts"]?["noDueDate"] == 1)
  }
}

@Suite struct TasksAssistantTextTests {
  @Test("plain lines run together, bullets become a list")
  func blocks() {
    #expect(
      TasksAssistantText.blocks("Two are late.\nBoth today.\n\n• Draft the price list\n• Book the room\nThat is all.")
        == [.paragraph("Two are late.\nBoth today."), .bullets(["Draft the price list", "Book the room"]), .paragraph("That is all.")])
    #expect(TasksAssistantText.blocks("") == [])
    #expect(TasksAssistantText.blocks("•not a bullet") == [.paragraph("•not a bullet")])
  }
}

@Suite struct TasksAssistantReturnTests {
  @Test("Return at the end, in the middle or over a selection sends the question as it was")
  func plainReturn() {
    #expect(TasksAssistant.returnPressed(before: "What is late?", after: "What is late?\n") == "What is late?")
    #expect(TasksAssistant.returnPressed(before: "ab", after: "a\nb") == "ab")
    #expect(TasksAssistant.returnPressed(before: "hello world", after: "hello \n") == "hello world")
    #expect(TasksAssistant.returnPressed(before: "a\n", after: "a\n\n") == "a\n")
  }

  @Test("Return with the keyboard's correction of the last word sends the corrected words")
  func correctedReturn() {
    #expect(TasksAssistant.returnPressed(before: "dont", after: "don't\n") == "don't")
    #expect(TasksAssistant.returnPressed(before: "fix teh", after: "fix the\n") == "fix the")
  }

  @Test("typing, a paste with a line break inside, and deleting don't send")
  func notReturn() {
    #expect(TasksAssistant.returnPressed(before: "a", after: "ab") == nil)
    #expect(TasksAssistant.returnPressed(before: "a", after: "ax\ny") == nil)
    #expect(TasksAssistant.returnPressed(before: "a\nb", after: "ab") == nil)
    #expect(TasksAssistant.returnPressed(before: "", after: "x\ny\n") == nil)
  }
}
