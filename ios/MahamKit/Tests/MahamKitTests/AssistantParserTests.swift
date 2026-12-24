import Testing

@testable import MahamKit

@Suite("Assistant commands")
struct AssistantParserTests {
  let names = [
    AssistantName(id: "c1", kind: .customer, names: ["Blue Harbour Cafe", "مقهى الميناء الأزرق"]),
    AssistantName(id: "c2", kind: .customer, names: ["Sandline Interiors"]),
    AssistantName(id: "c3", kind: .customer, names: ["Northwind Clinic"]),
    AssistantName(id: "v1", kind: .vendor, names: ["Gulf Paper Supplies"]),
    AssistantName(id: "v2", kind: .vendor, names: ["Desert Logistics"]),
    AssistantName(id: "e1", kind: .employee, names: ["Sami Example", "سامي مثال"]),
  ]
  /// A Thursday.
  let today = "2026-12-24"

  func parse(_ text: String) -> AssistantCommand { AssistantParser.parse(text, names: names, today: today) }

  @Test(arguments: [
    ("Give me my daily report", AssistantCommand.report), ("Good morning", .report), ("What's new?", .report),
    ("تقرير اليوم", .report), ("صباح الخير", .report), ("شنو عندي اليوم؟", .report),
    ("What should I do next?", .next), ("what needs my attention", .next), ("guide me", .next),
    ("شنو أسوي الحين؟", .next), ("ما هي الخطوة التالية؟", .next),
  ])
  func day(_ text: String, _ command: AssistantCommand) { #expect(parse(text) == command) }

  @Test(arguments: [
    ("Show overdue invoices", "/invoices?status=overdue"), ("open the unpaid bills", "/bills?status=unpaid"),
    ("invoices", "/invoices"), ("Open payroll", "/payroll"), ("go to settings", "/settings"),
    ("show me the balance sheet", "/reports/balance-sheet"), ("open tasks", "tasks"),
    ("cheques this week", "/cheques?filter=week"), ("افتح الرواتب", "/payroll"),
    ("ورني الفواتير المتأخرة", "/invoices?status=overdue"), ("اعرض العملاء", "/clients"),
    ("افتح فواتير الموردين", "/bills"), ("open purchase orders", "/purchase-orders"),
    ("show approvals", "/approvals"), ("المصاريف", "/expenses"),
  ])
  func pages(_ text: String, _ page: String) { #expect(parse(text) == .open(page: page)) }

  @Test(arguments: [
    ("How much cash do we have?", AssistantFigure.cash), ("what is our bank balance", .cash),
    ("Who owes us money?", .owed), ("how much do clients owe us", .owed), ("what do we owe", .bills),
    ("how much are the overdue invoices", .overdue), ("how much did we sell this month", .sales),
    ("who is on leave today?", .leave), ("كم رصيد البنك؟", .cash), ("منو ما دفع؟", .owed), ("كم المبيعات؟", .sales),
    ("منو في إجازة اليوم؟", .leave),
  ])
  func figures(_ text: String, _ figure: AssistantFigure) { #expect(parse(text) == .figure(figure)) }

  @Test func balances() {
    #expect(parse("How much does Blue Harbour owe?") == .balance(name: "Blue Harbour Cafe"))
    #expect(parse("كم على مقهى الميناء؟") == .balance(name: "Blue Harbour Cafe"))
  }

  @Test func newRecords() {
    #expect(
      parse("Create an invoice for Blue Harbour for 250 KD")
        == .create(AssistantDraft(kind: "invoice", name: "Blue Harbour Cafe", amount: 250)))
    #expect(
      parse("new invoice for Sandline 1,250.500 for design work")
        == .create(AssistantDraft(kind: "invoice", name: "Sandline Interiors", amount: 1250.5, note: "design work")))
    #expect(
      parse("Record a payment of 400 from Northwind Clinic by KNET")
        == .create(AssistantDraft(kind: "payment_in", name: "Northwind Clinic", amount: 400, method: "knet")))
    #expect(
      parse("received 400 dinars from northwind in cash")
        == .create(AssistantDraft(kind: "payment_in", name: "Northwind Clinic", amount: 400, method: "cash")))
    #expect(
      parse("I paid 20 dinars for fuel") == .create(AssistantDraft(kind: "expense", amount: 20, note: "fuel")))
    #expect(
      parse("Record payment to Gulf Paper 540 by cheque")
        == .create(AssistantDraft(kind: "payment_out", name: "Gulf Paper Supplies", amount: 540, method: "cheque")))
    #expect(parse("Add a new client called Falcon Gym") == .create(AssistantDraft(kind: "client", name: "Falcon Gym")))
    #expect(
      parse("make a quote for Alpha Marine for painting")
        == .create(AssistantDraft(kind: "quote", name: "Alpha Marine", note: "painting")))
    #expect(parse("new expense") == .create(AssistantDraft(kind: "expense")))
  }

  @Test func newRecordsInArabic() {
    #expect(
      parse("سوي فاتورة لمقهى الميناء الأزرق بمبلغ ٢٥٠ دينار")
        == .create(AssistantDraft(kind: "invoice", name: "Blue Harbour Cafe", amount: 250)))
    #expect(
      parse("استلمت ٤٠٠ دينار من بلو هاربر كاش")
        == .create(AssistantDraft(kind: "payment_in", name: "Blue Harbour Cafe", amount: 400, method: "cash")))
    #expect(
      parse("سجل مصروف خمسين دينار بنزين") == .create(AssistantDraft(kind: "expense", amount: 50, note: "بنزين")))
    #expect(
      parse("ابي عرض سعر جديد لساندلاين") == .create(AssistantDraft(kind: "quote", name: "Sandline Interiors")))
    #expect(parse("أضف عميل جديد اسمه نادي الصقر") == .create(AssistantDraft(kind: "client", name: "نادي الصقر")))
  }

  @Test func tasks() {
    #expect(
      parse("Remind me to call the bank tomorrow")
        == .create(AssistantDraft(kind: "task", note: "call the bank", due: "2026-12-25")))
    #expect(
      parse("new task: renew the shop licence on Sunday")
        == .create(AssistantDraft(kind: "task", note: "renew the shop licence", due: "2026-12-27")))
    #expect(
      parse("ذكرني أتصل بالبنك باجر") == .create(AssistantDraft(kind: "task", note: "أتصل بالبنك", due: "2026-12-25")))
  }

  @Test func records() {
    #expect(parse("Send a reminder to Blue Harbour") == .record("Blue Harbour", .remind))
    #expect(parse("remind Sandline Interiors") == .record("Sandline Interiors", .remind))
    #expect(parse("remind Blue Harbour to pay") == .record("Blue Harbour", .remind))
    #expect(parse("send invoice INV-0107") == .record("INV-0107", .send))
    #expect(parse("send INV-0107 on WhatsApp") == .record("INV-0107", .whatsapp))
    #expect(parse("delete invoice 107") == .record("107", .delete))
    #expect(parse("Blue Harbour") == .find("Blue Harbour"))
    #expect(parse("find northwind") == .find("northwind"))
    #expect(parse("open invoice 107") == .find("107"))
    #expect(parse("INV-0107") == .find("INV-0107"))
  }

  @Test(arguments: [
    "How do I create an invoice?", "كيف أسجل إجازة؟", "What is PIFSS?", "Write a polite apology to a customer about a late delivery",
    "شلون اسوي فاتورة",
  ])
  func questions(_ text: String) { #expect(parse(text) == .ask) }

  @Test func amounts() {
    func value(_ text: String) -> Double? {
      AssistantNumbers.find(SpokenWords.tokens(AssistantNumbers.joinDigits(text))).first?.value
    }
    #expect(value("two hundred and fifty dinars") == 250)
    #expect(value("one thousand two hundred") == 1200)
    #expect(value("مئتين وخمسين دينار") == 250)
    #expect(value("الف وخمسمية") == 1500)
    #expect(value("ثلاثة الاف") == 3000)
    #expect(value("٤٠٠") == 400)
    #expect(value("١٬٢٥٠٫٥ دينار") == 1250.5)
    #expect(value("5 dinars and 250 fils") == 5.25)
    #expect(value("خمسة دنانير ونص") == 5.5)
    #expect(value("250kd") == 250)
  }

  @Test func blocks() {
    let answer = "Sure.\n```maham\n{\"do\":\"create\",\"kind\":\"invoice\",\"name\":\"Blue Harbour\",\"amount\":250}\n```"
    #expect(
      AssistantReplyBlock.command(answer)
        == .create(AssistantDraft(kind: "invoice", name: "Blue Harbour", amount: 250)))
    #expect(AssistantReplyBlock.visible(answer) == "Sure.")
    #expect(AssistantReplyBlock.visible("Sure.\n```mah") == "Sure.")
    #expect(AssistantReplyBlock.visible("Use `code` here") == "Use `code` here")
    #expect(AssistantReplyBlock.command("Go to **Sales**.") == nil)
    #expect(AssistantReplyBlock.command("```maham\n{\"do\":\"wipe\"}\n```") == nil)
    #expect(AssistantReplyBlock.command("```maham\n{\"do\":\"create\",\"kind\":\"company\"}\n```") == nil)
    #expect(
      AssistantReplyBlock.command("```maham\n{\"do\":\"send\",\"text\":\"INV-1\",\"how\":\"reminder\"}")
        == .record("INV-1", .remind))
    #expect(
      AssistantReplyBlock.command(
        "```maham\n{\"do\":\"create\",\"kind\":\"task\",\"note\":\"Call\",\"due\":\"tomorrow\",\"amount\":-4}\n```")
        == .create(AssistantDraft(kind: "task", note: "Call")))
  }

  /// What the app itself offers to ask is understood in both languages.
  @Test func suggestions() {
    for text in ["How much do clients owe me?", "كم المستحق على العملاء؟"] {
      #expect(AssistantParser.parse(text, names: [], today: "2026-12-24") == .figure(.owed), "\(text)")
    }
    for text in ["Make a new invoice", "أنشئ فاتورة جديدة"] {
      #expect(
        AssistantParser.parse(text, names: [], today: "2026-12-24") == .create(AssistantDraft(kind: "invoice")),
        "\(text)")
    }
    for text in ["Remind late clients to pay", "ذكّر العملاء المتأخرين بالدفع"] {
      #expect(AssistantParser.parse(text, names: [], today: "2026-12-24") == .record("", .remind), "\(text)")
    }
    for text in ["Who is on leave today?", "من في إجازة اليوم؟"] {
      #expect(AssistantParser.parse(text, names: [], today: "2026-12-24") == .figure(.leave), "\(text)")
    }
  }
}
