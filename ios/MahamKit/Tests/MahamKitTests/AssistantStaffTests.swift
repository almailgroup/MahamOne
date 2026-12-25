import Testing

@testable import MahamKit

/// Leave and staff loans, told or asked for.
struct AssistantStaffTests {
  let names = [
    AssistantName(id: "c1", kind: .customer, names: ["Blue Harbour Cafe", "مقهى الميناء الأزرق"]),
    AssistantName(id: "c2", kind: .customer, names: ["Sandline Interiors", "ساندلاين للديكور"]),
    AssistantName(id: "e1", kind: .employee, names: ["Sami Example", "سامي مثال"]),
    AssistantName(id: "e2", kind: .employee, names: ["Mona Sample", "منى نموذج"]),
  ]
  /// A Thursday.
  let today = "2026-12-24"
  let sami = "Sami Example"

  func parse(_ text: String) -> AssistantCommand { AssistantParser.parse(text, names: names, today: today) }

  func leave(_ type: String? = nil, _ start: String? = nil, _ end: String? = nil, days: Int? = nil, note: String = "")
    -> AssistantCommand
  {
    .create(
      AssistantDraft(
        kind: "leave", name: sami, note: note,
        staff: AssistantStaffDraft(leave: type, start: start, end: end, days: days)))
  }

  func loan(_ amount: Double?, _ currency: String? = nil, _ staff: AssistantStaffDraft? = nil, note: String = "")
    -> AssistantCommand
  {
    .create(AssistantDraft(kind: "loan", name: sami, amount: amount, currency: currency, note: note, staff: staff))
  }

  @Test func leaveInEnglish() {
    let said: [(String, AssistantCommand)] = [
      ("Record sick leave for Sami today", leave("sick", "2026-12-24")),
      ("Sami is sick today", leave("sick", "2026-12-24")),
      ("Sami was sick yesterday", leave("sick", "2026-12-23")),
      ("Sami is on leave from Sunday to Thursday", leave(nil, "2026-12-27", "2026-12-31")),
      ("Sami is on annual leave from 28 December to 4 January", leave("annual", "2026-12-28", "2027-01-04")),
      ("record annual leave for Sami from 28 to 30 December", leave("annual", "2026-12-28", "2026-12-30")),
      ("record annual leave for Sami from 28 to 2 January", leave("annual", "2026-12-28", "2027-01-02")),
      ("record leave for sami 28/12 to 31/12", leave(nil, "2026-12-28", "2026-12-31")),
      ("record leave for sami from 2026-12-28 to 2027-01-03", leave(nil, "2026-12-28", "2027-01-03")),
      ("add 3 days sick leave for Sami from Sunday", leave("sick", "2026-12-27", days: 3)),
      ("Sami took 2 days leave", leave(nil, days: 2)),
      ("give Sami a week of leave from Sunday", leave(nil, "2026-12-27", "2027-01-02")),
      ("Sami is off tomorrow", leave(nil, "2026-12-25")),
      ("Sami is on leave until Sunday", leave(nil, "2026-12-24", "2026-12-27")),
      ("Sami called in sick", leave("sick")), ("Sami's on leave tomorrow", leave(nil, "2026-12-25")), ("sick leave Sami", leave("sick")),
      ("Sami took sick leave last Sunday", leave("sick", "2026-12-20")),
      ("hajj leave for Sami from 1 June for 2 weeks", leave("hajj", "2027-06-01", "2027-06-14")),
      ("annual leave Sami 1 january to 15 january", leave("annual", "2027-01-01", "2027-01-15")),
      ("give Sami tomorrow off", leave(nil, "2026-12-25")),
      ("record unpaid leave for Sami next week", leave("unpaid", "2026-12-27", "2026-12-31")),
      ("record emergency leave for Sami today", leave(nil, "2026-12-24", note: "emergency")),
      ("can you please record leave for Sami tomorrow?", leave(nil, "2026-12-25")),
    ]
    for (text, command) in said { #expect(parse(text) == command, "\(text)") }
  }

  @Test func leaveInArabic() {
    let said: [(String, AssistantCommand)] = [
      ("سجل اجازة مرضية لسامي اليوم", leave("sick", "2026-12-24")),
      ("سامي مريض اليوم", leave("sick", "2026-12-24")),
      ("سجل إجازة سنوية لسامي من الأحد إلى الخميس", leave("annual", "2026-12-27", "2026-12-31")),
      ("سجل اجازة حق سامي من ٢٨ ديسمبر الى ٤ يناير", leave(nil, "2026-12-28", "2027-01-04")),
      ("سامي ماخذ اجازة باجر", leave(nil, "2026-12-25")),
      ("عط سامي اجازة يومين من الاحد", leave(nil, "2026-12-27", days: 2)),
      ("سجل اجازة لسامي ٣ ايام", leave(nil, days: 3)),
      ("سجل اجازة بدون راتب لسامي اسبوع من الاحد", leave("unpaid", "2026-12-27", "2027-01-02")),
      ("سامي في اجازة لين الاحد", leave(nil, "2026-12-24", "2026-12-27")),
      ("سامي عنده اجازة من باجر الى الاحد", leave(nil, "2026-12-25", "2026-12-27")),
      ("سامي طالع اجازة باجر", leave(nil, "2026-12-25")),
      ("سامي مجاز باجر", leave(nil, "2026-12-25")),
    ]
    for (text, command) in said { #expect(parse(text) == command, "\(text)") }
  }

  @Test func loans() {
    let said: [(String, AssistantCommand)] = [
      ("give Sami a loan of 500 KD", loan(500, "KWD")), ("record a loan of 500 for Sami", loan(500)),
      ("give Sami an advance of 200 KD", loan(200, "KWD")), ("salary advance for Sami 200 kd", loan(200, "KWD")),
      ("we gave Sami a loan of 500 KD", loan(500, "KWD")), ("lend Sami 300 KD", loan(300, "KWD")),
      ("give Sami a loan of 500 KD, 50 a month", loan(500, "KWD", AssistantStaffDraft(monthly: 50))),
      ("new loan for Sami 600 kd over 6 months", loan(600, "KWD", AssistantStaffDraft(months: 6))),
      ("record a loan of 300 kd for Sami for furniture", loan(300, "KWD", note: "furniture")),
      ("سجل سلفة ٢٠٠ دينار لسامي", loan(200, "KWD")), ("عط سامي سلفة ٢٠٠ دينار", loan(200, "KWD")),
      ("سلفة لسامي ٢٠٠ دينار", loan(200, "KWD")),
      ("سجل قرض ٥٠٠ دينار لسامي ٥٠ دينار بالشهر", loan(500, "KWD", AssistantStaffDraft(monthly: 50))),
      ("سجل سلفة ٣٠٠ دينار لسامي على ٣ شهور", loan(300, "KWD", AssistantStaffDraft(months: 3))),
    ]
    for (text, command) in said { #expect(parse(text) == command, "\(text)") }
  }

  @Test func whoeverIsOnTheScreenOrUnknown() {
    #expect(
      parse("record leave for him tomorrow")
        == .create(AssistantDraft(kind: "leave", staff: AssistantStaffDraft(start: "2026-12-25"))))
    #expect(
      parse("record leave for Yousef tomorrow")
        == .create(AssistantDraft(kind: "leave", name: "Yousef", staff: AssistantStaffDraft(start: "2026-12-25"))))
    #expect(parse("سجل سلفة ليوسف ١٠٠ دينار")
      == .create(AssistantDraft(kind: "loan", name: "يوسف", amount: 100, currency: "KWD")))
    #expect(parse("record leave") == .create(AssistantDraft(kind: "leave", staff: AssistantStaffDraft())))
  }

  /// The AI service says the same with its block.
  @Test func fromTheService() {
    func block(_ json: String) -> AssistantCommand? { AssistantReplyBlock.command("```maham\n\(json)\n```") }
    #expect(
      block(#"{"do":"create","kind":"leave","name":"Sami Example","leave":"sick","start":"2026-12-27","end":"2026-12-29"}"#)
        == leave("sick", "2026-12-27", "2026-12-29"))
    #expect(
      block(#"{"do":"create","kind":"leave","name":"Sami Example","leave":"party","start":"2026-12-27","end":"2026-12-01"}"#)
        == leave(nil, "2026-12-27"))
    #expect(
      block(#"{"do":"create","kind":"loan","name":"Sami Example","amount":500,"monthly":50}"#)
        == loan(500, nil, AssistantStaffDraft(monthly: 50)))
  }

  @Test func notRecorded() {
    // Asked about, asked for by someone, or undone: no form opens.
    for text in [
      "is Sami on leave today?", "who is on leave today", "Sami's leave balance", "Sami's leave", "Sami's loan", "show Sami's leave",
      "cancel Sami's leave", "approve Sami's leave", "Sami asked for leave tomorrow", "Sami wants a loan of 200",
      "Sami paid back his loan 200", "Sami leaves the office at 5", "create a leave policy", "سامي طلب اجازة باجر",
      "الغ اجازة سامي", "كم رصيد اجازات سامي", "منو في اجازة اليوم", "سامي سدد السلفة", "don't record leave for Sami",
      "Sami is not on leave tomorrow", "Sandline paid an advance of 200 KD", "record leave for Sami next month",
      "دفعة مقدمة من ساندلاين ٢٠٠ دينار", "we took a bank loan of 5000 KD", "Sami made an invoice", "leave it", "leave",
      "loans", "advance payment from Blue Harbour 300 kd", "invoice Sandline 200 kd in advance",
    ] {
      if case .create(let draft) = parse(text) {
        #expect(!["leave", "loan"].contains(draft.kind), "\(text) => \(draft)")
      }
    }
  }
}
