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
        == .create(AssistantDraft(kind: "invoice", name: "Blue Harbour Cafe", amount: 250, currency: "KWD")))
    #expect(
      parse("new invoice for Sandline 1,250.500 for design work")
        == .create(AssistantDraft(kind: "invoice", name: "Sandline Interiors", amount: 1250.5, note: "design work")))
    #expect(
      parse("Record a payment of 400 from Northwind Clinic by KNET")
        == .create(AssistantDraft(kind: "payment_in", name: "Northwind Clinic", amount: 400, method: "knet")))
    #expect(
      parse("received 400 dinars from northwind in cash")
        == .create(
          AssistantDraft(kind: "payment_in", name: "Northwind Clinic", amount: 400, currency: "KWD", method: "cash")))
    #expect(
      parse("I paid 20 dinars for fuel")
        == .create(AssistantDraft(kind: "expense", amount: 20, currency: "KWD", note: "fuel")))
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
        == .create(AssistantDraft(kind: "invoice", name: "Blue Harbour Cafe", amount: 250, currency: "KWD")))
    #expect(
      parse("استلمت ٤٠٠ دينار من بلو هاربر كاش")
        == .create(
          AssistantDraft(kind: "payment_in", name: "Blue Harbour Cafe", amount: 400, currency: "KWD", method: "cash")))
    #expect(
      parse("سجل مصروف خمسين دينار بنزين")
        == .create(AssistantDraft(kind: "expense", amount: 50, currency: "KWD", note: "بنزين")))
    #expect(
      parse("ابي عرض سعر جديد لساندلاين") == .create(AssistantDraft(kind: "quote", name: "Sandline Interiors")))
    #expect(parse("أضف عميل جديد اسمه نادي الصقر") == .create(AssistantDraft(kind: "client", name: "نادي الصقر")))
  }

  /// Who paid whom.
  @Test func payments() {
    func paid(_ kind: String, _ name: String, _ amount: Double?, currency: String? = "KWD", method: String? = nil)
      -> AssistantCommand
    {
      .create(AssistantDraft(kind: kind, name: name, amount: amount, currency: currency, method: method))
    }
    let blue = "Blue Harbour Cafe"
    #expect(parse("Blue Harbour paid me 250 KD") == paid("payment_in", blue, 250))
    #expect(parse("Blue Harbour paid us 250 KD by knet") == paid("payment_in", blue, 250, method: "knet"))
    #expect(parse("Blue Harbour has paid 250 KD by cheque") == paid("payment_in", blue, 250, method: "cheque"))
    #expect(parse("Sandline paid 100 KD by knet") == paid("payment_in", "Sandline Interiors", 100, method: "knet"))
    #expect(parse("Client paid 300 cash") == paid("payment_in", "", 300, currency: nil, method: "cash"))
    #expect(parse("بلو هاربر دفع ٢٥٠ دينار") == paid("payment_in", blue, 250))
    #expect(parse("مقهى الميناء الأزرق دفع لنا ٢٥٠ دينار") == paid("payment_in", blue, 250))
    #expect(parse("I paid Gulf Paper 540 KD") == paid("payment_out", "Gulf Paper Supplies", 540))
    #expect(parse("Pay Gulf Paper") == paid("payment_out", "Gulf Paper Supplies", nil, currency: nil))
    #expect(parse("Make a payment") == paid("payment_out", "", nil, currency: nil))
    #expect(parse("Record a payment") == paid("payment_in", "", nil, currency: nil))
    #expect(parse("Blue Harbour paid invoice 107") == paid("payment_in", blue, nil, currency: nil))
  }

  /// Only a price goes in as one: not how many, nor a day, nor a record's number.
  @Test func prices() {
    func amount(_ text: String) -> Double? {
      guard case .create(let draft) = parse(text) else { return -1 }
      return draft.amount
    }
    func note(_ text: String) -> String? {
      guard case .create(let draft) = parse(text) else { return nil }
      return draft.note
    }
    #expect(amount("new invoice for Blue Harbour for 3 chairs") == nil)
    #expect(note("new invoice for Blue Harbour for 3 chairs") == "3 chairs")
    #expect(amount("new invoice for Blue Harbour on 12 March") == nil)
    #expect(amount("new bill 4521 from Gulf Paper") == nil)
    #expect(note("new bill 4521 from Gulf Paper") == "")
    #expect(amount("new invoice for Blue Harbour for 2 consulting days at 150") == 150)
    #expect(amount("new invoice for Blue Harbour 250") == 250)
    #expect(amount("فاتورة جديدة لمقهى الميناء بخمسمية دينار") == 500)
    #expect(note("فاتورة جديدة لمقهى الميناء بخمسمية دينار") == "")
    #expect(amount("فاتورة جديدة لمقهى الميناء ب٢٥٠") == 250)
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
    "How do I create an invoice?", "كيف أسجل إجازة؟", "What is PIFSS?",
    "Write a polite apology to a customer about a late delivery",
    "شلون اسوي فاتورة", "What should I do if a client refuses to pay?", "How do I export the daily report?",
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
    // As English says hundreds without the word, and thousands by halves.
    #expect(value("two fifty kd") == 250)
    #expect(value("one fifty") == 150)
    #expect(value("one twenty five dinars") == 125)
    #expect(value("two and a half thousand dinars") == 2500)
    #expect(value("الف ونص دينار") == 1500)
    #expect(value("بالفين ونص") == 2500)
    #expect(value("خمسة الاف ونص دينار") == 5500)
    #expect(value("الف دينار ونص") == 1000.5)
    #expect(value("خمسة وعشرين دينار") == 25)
    #expect(value("خمسة عشر") == 15)
    #expect(value("12,5 kd") == 12.5)
    // As they are said in Kuwait.
    #expect(value("احدعش دينار") == 11)
    #expect(value("اثنعش دينار") == 12)
    #expect(value("ثلاثطعش دينار") == 13)
    #expect(value("اربعطعش دينار") == 14)
    #expect(value("ثمنمية دينار") == 800)
    #expect(value("ثمنية دنانير") == 8)
  }

  @Test func blocks() {
    let answer =
      "Sure.\n```maham\n{\"do\":\"create\",\"kind\":\"invoice\",\"name\":\"Blue Harbour\",\"amount\":250}\n```"
    #expect(
      AssistantReplyBlock.command(answer)
        == .create(AssistantDraft(kind: "invoice", name: "Blue Harbour", amount: 250)))
    #expect(AssistantReplyBlock.visible(answer) == "Sure.")
    #expect(AssistantReplyBlock.visible("Sure.\n```mah", written: true) == "Sure.")
    // Finished, an answer keeps all its words.
    #expect(AssistantReplyBlock.visible("Use `code`") == "Use `code`")
    #expect(AssistantReplyBlock.visible("```\ncode\n```") == "```\ncode\n```")
    #expect(AssistantReplyBlock.visible("Use `code` here") == "Use `code` here")
    #expect(AssistantReplyBlock.command("Go to **Sales**.") == nil)
    #expect(AssistantReplyBlock.command("```maham\n{\"do\":\"wipe\"}\n```") == nil)
    #expect(AssistantReplyBlock.command("```maham\n{\"do\":\"create\",\"kind\":\"company\"}\n```") == nil)
    #expect(
      AssistantReplyBlock.command(
        "```maham\n{\"do\":\"create\",\"kind\":\"bill\",\"amount\":300,\"currency\":\"usd\"}\n```")
        == .create(AssistantDraft(kind: "bill", amount: 300, currency: "USD")))
    // A currency nobody knows: the amount would be opened in another one.
    #expect(
      AssistantReplyBlock.command(
        "```maham\n{\"do\":\"create\",\"kind\":\"bill\",\"amount\":300,\"currency\":\"riyal\"}\n```")
        == .create(AssistantDraft(kind: "bill")))
    #expect(
      AssistantReplyBlock.command("```maham\n{\"do\":\"send\",\"text\":\"INV-1\",\"how\":\"reminder\"}")
        == .record("INV-1", .remind))
    #expect(
      AssistantReplyBlock.command(
        "```maham\n{\"do\":\"create\",\"kind\":\"task\",\"note\":\"Call\",\"due\":\"tomorrow\",\"amount\":-4}\n```")
        == .create(AssistantDraft(kind: "task", note: "Call")))
  }

  // MARK: Asked, or asked for

  func new(
    _ kind: String, _ name: String = "", _ amount: Double? = nil, _ currency: String? = nil, _ note: String = "",
    method: String? = nil, due: String? = nil
  ) -> AssistantCommand {
    .create(
      AssistantDraft(
        kind: kind, name: name, amount: amount, currency: currency, note: note, method: method, due: due))
  }

  private var blue: String { "Blue Harbour Cafe" }
  private var sandline: String { "Sandline Interiors" }
  private var gulf: String { "Gulf Paper Supplies" }

  func expect(_ text: String, _ command: AssistantCommand) { #expect(parse(text) == command, "\(text)") }

  /// A question, or something the app can't do: never a new record, never a wrong figure.
  @Test(arguments: [
    // Asked whether it was paid.
    "did sandline pay the 300 kd", "did we pay gulf paper the 540 kd",
    "should i pay the 500 kd deposit before the work", "which clients paid 300 kd",
    "we bought a car for 5000 kd how do we depreciate it",
    "my clients take 90 days to pay what can i do about it",
    // How something is done.
    "show me how to create an invoice", "can you show me how to make an invoice",
    "i want to know how to add a client", "teach me how to create a quote", "who can create an invoice in this app",
    "should i add vat to my invoice", "what should i write on the invoice", "is there a new law for employees",
    "what do i need for a new employee visa", "which documents do i need for a new employee",
    "i want to hire a new employee what do i need", "give every employee a raise", "شنو اكتب في الفاتورة",
    "is 500 kd a good price for a quote", "my employee asked for a loan of 200 kd is it legal",
    // Someone nobody knows paid: in or out can't be told.
    "mohammed paid 200 kd", "Mark paid 200 kd", "our tenant paid 300 kd",
    // How many, not how much.
    "i received 3 cheques from blue harbour", "received 20 boxes from gulf paper", "استلمت ٢٠ كرتون من جلف بيبر",
    "i got 2 questions about vat",
    // What a word means.
    "what's an invoice", "what is an invoice", "what's a bill", "what's the difference between a quote and an invoice",
    "what's a credit note", "what's a proforma invoice", "what's the end of service for 5 years",
    "what's the best way to collect money from late clients", "شنو الفرق بين الفاتورة وعرض السعر",
    "شنو يعني اشعار دائن",
    // General questions with a figure's word in them.
    "what is the difference between cash and accrual", "what is a cash discount", "what is sales tax",
    "what is the best way to pay salaries", "what is the penalty if a client refuses to pay",
    "what is a balance sheet", "what is cash flow", "how much do i have to pay for a commercial licence",
    "how much vat do i owe", "how much is the minimum salary in kuwait", "how much is end of service for 5 years",
    "كم مكافأة نهاية الخدمة", "كم رسوم تجديد الرخصة", "كم يوم اجازة يستحق الموظف",
    "our customer wants to pay 500 kd in two parts what do you think",
    "what is the balance between price and quality",
    // More than the day's report or the next step.
    "what is new in kuwait labour law", "whats new with blue harbour", "guide me through creating an invoice",
    "guide me to make an invoice", "what should i do to add an employee", "what can i do with this app",
    "شنو المطلوب لفتح شركة", "شنو المطلوب لتجديد الرخصة", "شنو اسوي مع عميل ما يدفع",
    "عميل دفع ٣٠٠ دينار زيادة شنو اسوي",
    // Words to write, or to send.
    "write an email to blue harbour about the late payment", "write an email to gulf paper about late delivery",
    "draft an email to a client about a price increase", "help me write an email to my supplier",
    "is email better than whatsapp for invoices", "send a message to blue harbour",
    "send happy new year to blue harbour", "ارسل رسالة لبلو هاربر اننا مسكرين باجر",
    "draft a contract for a new employee", "write a job description for a new employee",
    "write a product description for a new chair", "write terms and conditions for my quotes",
    "write a letter to a client who owes 500 kd", "اكتب عقد لموظف جديد", "اكتب وصف لمنتج جديد",
    "اكتب رسالة لعميل عليه ٣٠٠ دينار", "اكتب رسالة لعميل متأخر بالدفع",
    // Not a record to delete, nor something to search for.
    "a client wants to cancel his order what do i do", "who is my best client", "where should i advertise my shop",
    "do you think i should open a second branch in salmiya", "how long does a cheque take to clear",
    "عطني نصيحة عن التسعير", "اعطني افكار لزيادة المبيعات", "وين اقدر اجدد الرخصة",
  ])
  func notDone(_ text: String) { #expect(parse(text) == .ask) }

  /// Said with its number, a record is found, whatever else was asked of it.
  @Test(arguments: [
    ("is invoice 107 paid", "107"), ("was bill 4521 paid", "4521"), ("has invoice 107 been paid", "107"),
    ("did blue harbour pay invoice 107", "107"), ("mark invoice 107 as paid", "107"),
    ("دفعنا فاتورة ٤٥٢١ ولا لا", "٤٥٢١"),
    ("i want to add 50 kd discount to invoice 107", "107"), ("change the price of invoice 107 to 300 kd", "107"),
    ("how much is invoice 107", "107"), ("what's the total of invoice 107", "107"), ("كم قيمة فاتورة ١٠٧", "١٠٧"),
    ("edit invoice 107", "107"), ("print invoice 107", "107"), ("approve bill 4521", "4521"),
    ("اطبع فاتورة ١٠٧", "١٠٧"),
    ("find area 51 trading", "area 51 trading"), ("find invoice of 250 kd", "250 kd"),
    ("where is the payment of 300 kd from sandline", "sandline"), ("وين دفعة ساندلاين ٣٠٠ دينار", "ساندلاين"),
    ("show me the payment record of sandline", "sandline"),
  ])
  func found(_ text: String, _ wanted: String) { #expect(parse(text) == .find(wanted)) }

  /// One client's own page, for what no figure tells.
  @Test(arguments: [
    ("how much was the last invoice to blue harbour", "Blue Harbour Cafe"),
    ("how much was the last bill from gulf paper", "Gulf Paper Supplies"),
    ("how much did we sell to blue harbour", "Blue Harbour Cafe"), ("كم بعنا على بلو هاربر", "Blue Harbour Cafe"),
    ("summary of blue harbour", "Blue Harbour Cafe"), ("what's blue harbour's email", "Blue Harbour Cafe"),
    ("blue harbour email", "Blue Harbour Cafe"), ("find sami's email", "Sami Example"),
    ("whatsapp number of blue harbour", "Blue Harbour Cafe"),
  ])
  func contacts(_ text: String, _ wanted: String) { #expect(parse(text) == .find(wanted)) }

  @Test(arguments: [
    ("show draft invoices", "/invoices?status=draft"), ("draft invoices", "/invoices?status=draft"),
    ("show me my draft quotes", "/quotes?status=draft"),
    ("how many draft invoices do we have", "/invoices?status=draft"),
    ("show me new invoices", "/invoices"), ("show new clients", "/clients"), ("new payments today", "/payments"),
    ("how many new clients this month", "/clients"), ("كم عميل جديد هالشهر", "/clients"),
    ("make me a list of overdue invoices", "/invoices?status=overdue"), ("show invoices over 500 kd", "/invoices"),
    ("ورني الفواتير اكثر من ٥٠٠ دينار", "/invoices"), ("show me paid invoices from 2025", "/invoices?status=paid"),
    // Late, but not from clients.
    ("how much are the overdue bills", "/bills?status=overdue"),
    ("how much do we owe in late bills", "/bills?status=overdue"),
    ("how many late bills do we have", "/bills?status=overdue"),
    ("how much are our late bills", "/bills?status=overdue"),
    ("how many documents are overdue", "/compliance/documents"),
    // In the first person, as people ask in Kuwait.
    ("ابي اشوف الفواتير", "/invoices"), ("ابي اشوف المصاريف", "/expenses"),
    ("ابي اشوف الفواتير المتأخرة", "/invoices?status=overdue"), ("ابي أشوف الرواتب", "/payroll"),
    // How many: the list says.
    ("how many invoices did we send this month", "/invoices"), ("how many invoices do we have", "/invoices"),
    ("how many invoices this month", "/invoices"), ("كم فاتورة هذا الشهر", "/invoices"),
    ("كم فاتورة عندنا", "/invoices"),
    ("how many employees do we have", "/employees"), ("what's our profit", "/reports/profit-and-loss"),
    // Sold in another time than this month.
    ("how much did we sell last month", "/invoices"), ("كم بعنا الشهر اللي طاف", "/invoices"),
    ("how much did we sell last year", "/invoices"), ("total sales this year", "/invoices"),
    ("how much was our revenue in 2025", "/invoices"), ("how much did we sell today", "/invoices"),
    ("كم بعنا امس", "/invoices"), ("كم مبيعات اليوم", "/invoices"),
    // Someone's own leave.
    ("what is sami's leave balance", "/payroll/leave"), ("how much leave balance does sami have", "/payroll/leave"),
    ("كم رصيد اجازات سامي", "/payroll/leave"), ("كم رصيد سامي من الاجازات", "/payroll/leave"),
    ("how many leave days does sami have left", "/payroll/leave"),
    ("which clients are late", "/invoices?status=overdue"), ("overdue tasks", "tasks"),
    ("ورني المهام المتأخرة", "tasks"),
    ("pay salaries", "/payroll"), ("شنو عندي فواتير متأخرة", "/invoices?status=overdue"),
    ("invoices list", "/invoices"), ("client list", "/clients"), ("employees list", "/employees"),
  ])
  func lists(_ text: String, _ page: String) { #expect(parse(text) == .open(page: page)) }

  @Test(arguments: [
    ("how much did I invoice this month", AssistantFigure.sales), ("how much did we invoice this month", .sales),
    ("how much have I invoiced this month", .sales), ("give me a summary of sales this month", .sales),
    ("how much is unpaid on invoices this month", .owed), ("how much are my invoices", .owed),
    ("how much do clients owe me", .owed), ("who owes us money right now", .owed),
    ("how much do clients still owe us", .owed), ("منو نطلبه", .owed),
    ("how much are the late payments", .overdue), ("كم الدفعات المتأخرة", .overdue), ("what's overdue", .overdue),
    ("what's late", .overdue), ("how many overdue tasks do i have", .tasks), ("كم مهمة متأخرة عندي", .tasks),
    ("what's my tasks", .tasks),
    // In Kuwait "يطلبنا" is said of someone we owe.
    ("منو يطلبنا", .bills), ("منو يطلبنا فلوس", .bills), ("كم يطلبونا", .bills), ("كم يطلبونا الموردين", .bills),
    ("how much do we have to pay", .bills), ("what do we have to pay", .bills),
    ("how much do i have to pay this week", .bills), ("how much do we have to pay our suppliers", .bills),
    ("how many are on leave", .leave), ("good morning how much cash do we have", .cash),
    ("good morning who owes us money", .owed),
  ])
  func answered(_ text: String, _ figure: AssistantFigure) { #expect(parse(text) == .figure(figure)) }

  @Test(arguments: [
    ("كم لنا عند ساندلاين", "Sandline Interiors"), ("كم لنا عند بلو هاربر", "Blue Harbour Cafe"),
    ("كم نطلب ساندلاين", "Sandline Interiors"), ("كم على ساندلاين", "Sandline Interiors"),
    ("ساندلاين كم عليه", "Sandline Interiors"), ("كم علينا لجلف بيبر", "Gulf Paper Supplies"),
    ("كم يطلبنا جلف بيبر", "Gulf Paper Supplies"), ("how much does Mark Trading owe us", "Mark Trading"),
  ])
  func owing(_ text: String, _ name: String) { #expect(parse(text) == .balance(name: name)) }

  /// Told as it happened: who paid whom, how much, and for what.
  @Test func told() {
    expect("i have paid 20 kd for fuel", new("expense", "", 20, "KWD", "fuel"))
    expect("i have received 400 kd from northwind", new("payment_in", "Northwind Clinic", 400, "KWD"))
    expect("I have paid Gulf Paper 540 KD", new("payment_out", gulf, 540, "KWD"))
    expect("ساندلاين دفعت ٣٠٠ دينار", new("payment_in", sandline, 300, "KWD"))
    expect("شركة ساندلاين دفعت ٣٠٠ دينار كي نت", new("payment_in", sandline, 300, "KWD", method: "knet"))
    expect("Bill paid me 200 kd", new("payment_in", "Bill", 200, "KWD"))
    expect("received 200 kd from Bill", new("payment_in", "Bill", 200, "KWD"))
    expect("rent paid 300 kd", new("expense", "", 300, "KWD", "rent"))
    expect("salaries paid 5000 kd", new("expense", "", 5000, "KWD", "salaries"))
    expect("for fuel i paid 20 kd", new("expense", "", 20, "KWD", "fuel"))
    expect("استلمت فاتورة من جلف بيبر ٣٠٠ دينار", new("bill", gulf, 300, "KWD"))
    expect("دفعت لجلف بيبر ٣٠٠ دينار عن الطباعة", new("payment_out", gulf, 300, "KWD", "الطباعة"))
    // How many, and the money.
    expect("bought 2 printers for 80", new("expense", "", 80, nil, "2 printers"))
    expect("bought 3 chairs", new("expense", "", nil, nil, "3 chairs"))
    expect("we bought 10 chairs from gulf paper", new("payment_out", gulf, nil, nil, "10 chairs"))
    expect("paid 20 fuel", new("expense", "", 20, nil, "fuel"))
    expect("i spent 20 petrol", new("expense", "", 20, nil, "petrol"))
    expect("دفعت ٢٠ بنزين", new("expense", "", 20, nil, "بنزين"))
    expect("صرفت ٣٠ قهوة", new("expense", "", 30, nil, "قهوة"))
    expect("blue harbour paid me 250 yesterday", new("payment_in", blue, 250))
    expect("استلمت ٤٠٠ امس من بلو هاربر", new("payment_in", blue, 400))
    // What it was for keeps its words.
    expect("paid 100 kd for employee visa", new("expense", "", 100, "KWD", "employee visa"))
    expect("دفعت ٣٠ دينار غدا العمال", new("expense", "", 30, "KWD", "غدا العمال"))
    expect("paid 30 kd for staff lunch", new("expense", "", 30, "KWD", "staff lunch"))
    expect("paid 25 kd for product photos", new("expense", "", 25, "KWD", "product photos"))
    expect("دفعت ١٠٠ دينار اقامة موظف", new("expense", "", 100, "KWD", "اقامة موظف"))
    expect("دفعت ٢٠ دينار رسوم فيزا", new("expense", "", 20, "KWD", "رسوم فيزا"))
    expect("paid 25 kd for bank letter", new("expense", "", 25, "KWD", "bank letter"))
    expect("paid 50 kd visa", new("expense", "", 50, "KWD", method: "card"))
  }

  /// A record's number is never its amount.
  @Test func paymentsForDocuments() {
    expect("record payment for invoice 107", new("payment_in"))
    expect("record payment for invoice 107 from blue harbour", new("payment_in", blue))
    expect("received payment for invoice 107", new("payment_in"))
    expect("سجل دفعة من بلو هاربر عن فاتورة ١٠٧", new("payment_in", blue))
    expect("سجل دفعة على الفاتورة ١٠٧", new("payment_in"))
    expect("record payment to gulf paper for bill 4521", new("payment_out", gulf))
    expect("record payment from client 300", new("payment_in", "", 300))
    expect(
      "new invoice for blue harbour for maintenance service 150", new("invoice", blue, 150, nil, "maintenance service"))
    expect("record payment 250 from blue harbour", new("payment_in", blue, 250))
    expect("سجل مصروف ٢٠ بنزين", new("expense", "", 20, nil, "بنزين"))
  }

  /// A record asked for by its amount alone.
  @Test func recordsWithTheirAmount() {
    expect("250 kd expense for fuel", new("expense", "", 250, "KWD", "fuel"))
    for text in [
      "250 kd invoice for blue harbour", "blue harbour invoice 250 kd", "for blue harbour an invoice of 250 kd",
      "بلو هاربر فاتورة ٢٥٠ دينار", "do an invoice for blue harbour 250 kd",
      "good morning create an invoice for blue harbour 250 kd",
    ] {
      expect(text, new("invoice", blue, 250, "KWD"))
    }
    expect("٢٠ دينار مصروف بنزين", new("expense", "", 20, "KWD", "بنزين"))
    expect("raise an invoice", new("invoice"))
    expect("make an invoice for Blue Harbour", new("invoice", blue))
    expect("create an invoice and send it to blue harbour", new("invoice", blue))
    expect("make and send an invoice to blue harbour", new("invoice", blue))
    expect("send a new quote to sandline", new("quote", sandline))
    // What a line is for may be words, a contract or an email.
    expect(
      "prepare an invoice for sandline for a social media post 100 kd",
      new("invoice", sandline, 100, "KWD", "social media post"))
    expect(
      "prepare an invoice for blue harbour for contract work 500 kd", new("invoice", blue, 500, "KWD", "contract work"))
    expect(
      "prepare a quote for sandline for product description 300 kd",
      new("quote", sandline, 300, "KWD", "product description"))
    expect("جهز فاتورة لبلو هاربر عن عقد الصيانة ٥٠٠ دينار", new("invoice", blue, 500, "KWD", "عقد الصيانة"))
    expect("اكتب فاتورة لساندلاين عن عقد صيانة ٢٠٠ دينار", new("invoice", sandline, 200, "KWD", "عقد صيانة"))
    expect("new invoice for the cancel fee blue harbour 20 kd", new("invoice", blue, 20, "KWD", "cancel fee"))
  }

  @Test func recordsInTheFirstPerson() {
    expect("ابي أسوي عرض سعر", new("quote"))
    expect("ابي اسوي فاتورة حق بلو هاربر", new("invoice", blue))
    expect("ابي اضيف عميل اسمه نادي الصقر", new("client", "نادي الصقر"))
    expect("ابي اسجل دفعة من بلو هاربر", new("payment_in", blue))
    expect("نبي نسوي فاتورة", new("invoice"))
  }

  /// Another currency is kept as said, never read as dinars.
  @Test func currencies() {
    expect("paid $100 for hosting", new("expense", "", 100, "USD", "hosting"))
    expect("new invoice for sandline $500", new("invoice", sandline, 500, "USD"))
    expect("new bill from gulf paper $300", new("bill", gulf, 300, "USD"))
    expect("received $1000 from sandline", new("payment_in", sandline, 1000, "USD"))
    expect("paid 100 usd for hosting", new("expense", "", 100, "USD", "hosting"))
    expect("دفعت ١٠٠ دولار استضافة", new("expense", "", 100, "USD", "استضافة"))
    // A riyal says its country, or it is left to the person.
    expect("paid 100 riyals for hosting", new("expense", "", nil, nil, "100 riyals for hosting"))
    expect("دفعت ١٠٠ ريال استضافة", new("expense", "", nil, nil, "١٠٠ ريال استضافة"))
    expect("paid 100 saudi riyals for hosting", new("expense", "", 100, "SAR", "hosting"))
    expect("دفعت ١٠٠ ريال قطري استضافة", new("expense", "", 100, "QAR", "استضافة"))
    expect("دفعت ١٠٠ ريال عماني استضافة", new("expense", "", 100, "OMR", "استضافة"))
    // An item is priced in the company's currency.
    expect("new item chair 5 kd", new("product", "chair", 5, "KWD"))
    #expect(parse("new item chair 5 dollars") == new("product", "chair", nil, nil, "5 dollars"))
  }

  /// "Dinar" is the company's own; "KD" and "Kuwaiti" are always Kuwait's.
  @Test func dinars() {
    func parse(_ text: String) -> AssistantCommand {
      AssistantParser.parse(text, names: names, today: today, dinar: "BHD")
    }
    #expect(parse("I paid 20 dinars for fuel") == new("expense", "", 20, "BHD", "fuel"))
    #expect(parse("دفعت ٢٠ دينار بنزين") == new("expense", "", 20, "BHD", "بنزين"))
    #expect(parse("I paid 20 KD for fuel") == new("expense", "", 20, "KWD", "fuel"))
    #expect(parse("I paid 20 kwd for fuel") == new("expense", "", 20, "KWD", "fuel"))
    #expect(parse("I paid 20 Kuwaiti dinars for fuel") == new("expense", "", 20, "KWD", "fuel"))
    #expect(parse("دفعت ٢٠ دينار كويتي بنزين") == new("expense", "", 20, "KWD", "بنزين"))
    #expect(parse("دفعت ٢٠ د.ك بنزين") == new("expense", "", 20, "KWD", "بنزين"))
    #expect(parse("new item chair 5 dinars") == new("product", "chair", 5, "BHD"))
    #expect(parse("new item chair 5 KWD") == new("product", "chair", nil, nil, "5 KWD"))
  }

  /// A new name is kept whole, even with a verb or a small word in it.
  @Test(arguments: [
    ("new client called New Look", "client", "New Look"), ("new client Record House", "client", "Record House"),
    ("add client Go Fast Delivery", "client", "Go Fast Delivery"),
    ("add new customer Open Door Company", "client", "Open Door Company"),
    ("create a client named Paid Media Agency", "client", "Paid Media Agency"),
    ("new vendor Make Up Center", "vendor", "Make Up Center"), ("new client The Art House", "client", "The Art House"),
    ("new client called My Car", "client", "My Car"), ("ضيف عميل سجل الكويت", "client", "سجل الكويت"),
    ("add blue star as a new client", "client", "blue star"),
    ("new client Chase Properties", "client", "Chase Properties"),
    ("ضيف موظف جديد طالب العنزي", "employee", "طالب العنزي"), ("ضيف عميل جديد طالب المطيري", "client", "طالب المطيري"),
  ])
  func newNames(_ text: String, _ kind: String, _ name: String) { #expect(parse(text) == new(kind, name)) }

  @Test func namesOnDocuments() {
    expect("new invoice for New Kuwait Company 200 kd", new("invoice", "New Kuwait Company", 200, "KWD"))
    expect("new quote for Al Salam Paid Parking 700 kd", new("quote", "Al Salam Paid Parking", 700, "KWD"))
    expect("invoice for The Pay Point 100 kd", new("invoice", "The Pay Point", 100, "KWD"))
    // Without the "to" written on them in Arabic.
    expect("سوي فاتورة لمحمد ٢٠٠ دينار", new("invoice", "محمد", 200, "KWD"))
    expect("سوي فاتورة لشركة النور ٢٠٠ دينار", new("invoice", "شركة النور", 200, "KWD"))
    expect("فاتورة لنادي الصقر ٢٠٠ دينار", new("invoice", "نادي الصقر", 200, "KWD"))
    expect("سوي عرض سعر للنادي البحري", new("quote", "النادي البحري"))
    expect("أنشئ فاتورة لشركة مارس للتجارة بمبلغ ٤٠٠ دينار", new("invoice", "شركة مارس للتجارة", 400, "KWD"))
    expect("سوي فاتورة لعميل اسمه احمد ٢٠٠ دينار", new("invoice", "احمد", 200, "KWD"))
    expect("سوي فاتورة لولوة ٢٠٠ دينار", new("invoice", "لولوة", 200, "KWD"))
    expect("سوي فاتورة لليلى ٢٠٠ دينار", new("invoice", "ليلى", 200, "KWD"))
  }

  /// A task keeps its own words, whatever they would mean alone.
  @Test(
    arguments: [
      ("create a task to pay the rent on sunday", "pay the rent", "2026-12-27"),
      ("new task: pay gulf paper 540 kd", "pay gulf paper 540 kd", nil),
      ("new task open a bank account", "open a bank account", nil),
      ("add a task go to the ministry tomorrow", "go to the ministry", "2026-12-25"),
      ("add a task to write the contract", "write the contract", nil),
      ("task make a new price list", "make a new price list", nil), ("سوي مهمة ادفع الايجار", "ادفع الايجار", nil),
      ("ضيف مهمة سجل السيارة باجر", "سجل السيارة", "2026-12-25"),
      ("add call the bank to my tasks", "call the bank", nil),
      ("new task delete old files", "delete old files", nil),
      ("add a task to cancel the insurance", "cancel the insurance", nil),
      ("ضيف مهمة الغي الاشتراك", "الغي الاشتراك", nil),
      ("مهمة جديدة احذف الملفات القديمة", "احذف الملفات القديمة", nil),
      ("add a task to remind sami about the keys", "remind sami about the keys", nil),
      ("remind me to call Mark the day after tomorrow", "call Mark", "2026-12-26"),
      ("good morning remind me to call mark", "call mark", nil), ("صباح الخير ذكرني اتصل بسامي", "اتصل بسامي", nil),
    ] as [(String, String, String?)])
  func taskWords(_ text: String, _ title: String, _ due: String?) {
    #expect(parse(text) == new("task", "", nil, nil, title, due: due))
  }

  @Test func sending() {
    expect("send the 250 kd invoice to blue harbour", .record("blue harbour", .send))
    expect("invoice 107 by email", .record("107", .send))
    expect("ارسل فاتورة ١٠٧ واتساب", .record("١٠٧", .whatsapp))
    expect("ارسل فاتورة ١٠٧ على الواتساب", .record("١٠٧", .whatsapp))
    expect("ارسل فاتورة ١٠٧ بالواتساب", .record("١٠٧", .whatsapp))
    expect("remind blue harbour on whatsapp", .record("blue harbour", .whatsapp))
    expect("ذكر بلو هاربر على الواتساب", .record("بلو هاربر", .whatsapp))
    expect("invoice 107 delete", .record("107", .delete))
    expect("send sandline a payment reminder", .record("sandline", .remind))
    expect("create a payment reminder for blue harbour", .record("blue harbour", .remind))
    expect("write a payment reminder to blue harbour", .record("blue harbour", .remind))
    expect("جهز تذكير لبلو هاربر", .record("بلو هاربر", .remind))
    expect("remind me what to do today", .next)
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

  // MARK: As a microphone writes it

  private var northwind: String { "Northwind Clinic" }
  private var desert: String { "Desert Logistics" }

  @Test func spokenRecords() {
    expect(
      "create a quotation for alpha trading 1200 kd for office fit out",
      new("quote", "alpha trading", 1200, "KWD", "office fit out"))
    expect("i just paid 45 dinars for petrol in cash", new("expense", "", 45, "KWD", "petrol", method: "cash"))
    expect("northwind clinic paid me 750 by knet", new("payment_in", northwind, 750, method: "knet"))
    expect(
      "we received a transfer of 3000 usd from blue harbour",
      new("payment_in", blue, 3000, "USD", method: "bank_transfer"))
    expect("record a payment to desert logistics of 85 kd", new("payment_out", desert, 85, "KWD"))
    expect("add a new item called office chair at 35 kd", new("product", "office chair", 35, "KWD"))
    expect("new product a4 paper price 2 usd", new("product", "a4 paper", nil, nil, "2 usd"))
    expect(
      "make a purchase order for gulf paper 20 boxes of a4", new("purchase_order", gulf, nil, nil, "20 boxes of a4"))
    expect(
      "new task finish the vat return by sunday", new("task", "", nil, nil, "finish the vat return", due: "2026-12-27"))
    expect("bill blue harbour 300 kd for repairs", new("invoice", blue, 300, "KWD", "repairs"))
    expect(
      "invoice for 3 chairs at 25 kd each for sandline", new("invoice", sandline, nil, nil, "3 chairs at 25 kd each"))
    expect("new invoice for sandline 2 thousand 3 hundred and fifty kd", new("invoice", sandline, 2350, "KWD"))
    expect("expense 15 kd printing paid by card", new("expense", "", 15, "KWD", "printing", method: "card"))
    expect("new expense for client lunch 20 kd", new("expense", "", 20, "KWD", "client lunch"))
    expect("create 3 invoices", new("invoice"))
    expect("i got a bill from gulf paper for 120 kd", new("bill", gulf, 120, "KWD"))
    expect("sandline transferred 500 kd", new("payment_in", sandline, 500, "KWD"))
    expect("record a cheque from sandline 900 kd", new("payment_in", sandline, 900, "KWD", method: "cheque"))
    expect("payment to desert logistics 300", new("payment_out", desert, 300))
    expect("new payment to the landlord 600 kd", new("payment_out", "landlord", 600, "KWD"))
    expect(
      "paid the electricity 40 kd and the water 10 kd",
      new("expense", "", nil, nil, "electricity 40 kd and the water 10 kd"))
    expect("paid desert logistics cash 90", new("payment_out", desert, 90, method: "cash"))
    expect(
      "new bill from desert logistics for delivery in march 85.500", new("bill", desert, 85.5, nil, "delivery in march")
    )
    expect("make sandline an invoice for 300 kd", new("invoice", sandline, 300, "KWD"))
    expect("make another invoice for sandline", new("invoice", sandline))
    expect(
      "hey maham create an invoice for blue harbour for five hundred kd and send it", new("invoice", blue, 500, "KWD"))
    expect("سوي لي فاتورة حق ساندلاين بخمسمية دينار", new("invoice", sandline, 500, "KWD"))
    expect("ابي اسوي عرض سعر لشركة الفا بالف ومتين دينار", new("quote", "شركة الفا", 1200, "KWD"))
    expect("دفعت خمسة واربعين دينار بنزين كاش", new("expense", "", 45, "KWD", "بنزين", method: "cash"))
    expect("نورث ويند دفعوا لي سبعمية وخمسين كي نت", new("payment_in", northwind, 750, method: "knet"))
    expect("وصلنا تحويل ثلاث الاف دولار من بلو هاربر", new("payment_in", blue, 3000, "USD", method: "bank_transfer"))
    expect("سجل دفعة لديزرت لوجستكس خمسة وثمانين دينار", new("payment_out", desert, 85, "KWD"))
    expect("موظف جديد احمد براتب ٤٠٠ دينار", new("employee", "احمد"))
    expect(
      "مهمة جديدة خلص الاقرار الضريبي قبل يوم الاحد",
      new("task", "", nil, nil, "خلص الاقرار الضريبي", due: "2026-12-27"))
    expect("ذكرني اجدد الرخصة الاسبوع الجاي", new("task", "", nil, nil, "اجدد الرخصة", due: "2026-12-31"))
    expect(
      "فاتورة ٣ كراسي الواحد ب ٢٥ دينار لساندلاين", new("invoice", sandline, nil, nil, "٣ كراسي الواحد ب ٢٥ دينار"))
    expect("سجل مصروف تكسي ٣ دينار وربع", new("expense", "", 3.25, "KWD", "تكسي"))
    expect("مصروف ١٥ دينار طباعة مدفوع بالبطاقة", new("expense", "", 15, "KWD", "طباعة", method: "card"))
    expect(
      "جهز عرض سعر لنورث ويند تنظيف ثلاث شهور بميتين دينار بالشهر",
      new("quote", northwind, nil, nil, "تنظيف ثلاث شهور بميتين دينار بالشهر"))
    expect("استلمت من ساندلاين الف وخمسمية شيك", new("payment_in", sandline, 1500, method: "cheque"))
    expect("هلا مهام سوي فاتورة لبلو هاربر بخمسمية دينار وارسلها", new("invoice", blue, 500, "KWD"))
    expect("تقدر تسوي لي عرض سعر لنورث ويند ب ٩٠٠ دينار", new("quote", northwind, 900, "KWD"))
    expect("وصلتني فاتورة من جلف بيبر ب ١٢٠ دينار", new("bill", gulf, 120, "KWD"))
    expect("سجل فاتورة من مورد جديد اسمه الريان ب ٨٠ دينار", new("bill", "الريان", 80, "KWD"))
    expect("دفعت كهرباء ٤٠ دينار وماي ١٠ دنانير", new("expense", "", nil, nil, "كهرباء ٤٠ دينار وماي ١٠ دنانير"))
    expect("سوي عرض سعر للشركة الوطنية ب ٧٠٠ دينار", new("quote", "الشركة الوطنية", 700, "KWD"))
    expect("ضيف عميلة اسمها ليلى احمد", new("client", "ليلى احمد"))
    expect("سجل قبض ٢٠٠ دينار من بلو هاربر نقدا", new("payment_in", blue, 200, "KWD", method: "cash"))
    expect("سجل ٣٠ دينار بنزين", new("expense", "", 30, "KWD", "بنزين"))
    expect("سوي لشركة النور عرض سعر", new("quote", "شركة النور"))
    expect("حط تذكير اكلم البنك باجر", new("task", "", nil, nil, "اكلم البنك", due: "2026-12-25"))
  }

  @Test func spokenLookups() {
    expect("who hasn't paid us yet", .figure(.owed))
    expect("show me sales by customer", .open(page: "/reports/sales"))
    expect("show me the drafts", .open(page: "/invoices?status=draft"))
    expect("what do i have today", .report)
    expect("brief me on the day", .report)
    expect("open invoice inv 2026 0107", .find("2026 0107"))
    expect("send the last invoice to sandline", .record("sandline", .send))
    expect("send inv 2026 0107 to sandline", .record("2026 0107 to sandline", .send))
    expect("cheques due this week", .open(page: "/cheques?filter=week"))
    expect("show approvals waiting for me", .open(page: "/approvals"))
    expect("show stock levels", .open(page: "/inventory"))
    expect("call blue harbour", .find("Blue Harbour Cafe"))
    expect("delete the last invoice", .record("", .delete))
    expect("remind the late ones", .record("", .remind))
    expect("set a reminder for sandline", .record("sandline", .remind))
    expect("how many clients do we have", .open(page: "/clients"))
    expect("what were our sales last month", .open(page: "/invoices"))
    expect("convert quote 12 to an invoice", .find("12"))
    expect("كم كانت مبيعاتنا الشهر الماضي", .open(page: "/invoices"))
    expect("مبيعات هالشهر", .figure(.sales))
    expect("ورني المبيعات حسب العميل", .open(page: "/reports/sales"))
    expect("ابي اشوف مهامي", .open(page: "tasks"))
    expect("شنو مهامي اليوم", .figure(.tasks))
    expect("مساء الخير شنو اسوي اول شي", .next)
    expect("كم نطلب بلو هاربر", .balance(name: "Blue Harbour Cafe"))
    expect("ساندلاين دفعوا ولا لا", .balance(name: "Sandline Interiors"))
    expect("طرش الفاتورة حق ساندلاين على الواتس", .record("ساندلاين", .whatsapp))
    expect("ممكن تفتح فواتير الموردين", .open(page: "/bills"))
    expect("شنو الفواتير اللي ما اندفعت", .open(page: "/invoices?status=unpaid"))
    expect("في موافقات تنتظرني", .open(page: "/approvals"))
    expect("الموافقات المعلقة", .open(page: "/approvals"))
    expect("ابي تقرير الارباح والخسائر", .open(page: "/reports/profit-and-loss"))
    expect("منو مجاز اليوم", .figure(.leave))
    expect("ذكر الكل", .record("", .remind))
    expect("امسح اخر فاتورة", .record("", .delete))
    expect("ضيف خصم ١٠ بالمية لفاتورة ١٠٧", .find("١٠٧"))
    expect("كم فاتورة متأخرة عندنا", .open(page: "/invoices?status=overdue"))
  }

  /// Told, denied, or something the app can't do.
  @Test(arguments: [
    "got a call from sandline", "sandline hasn't paid the invoice", "i haven't paid 300 kd to gulf paper",
    "northwind will pay 500 kd next week", "make me an expense report", "create a payment plan for sandline",
    "set the invoice number to 200", "make a duplicate invoice", "do not create an invoice",
    "who is my biggest customer", "how did we do last month", "add vat to the invoice",
    "i sold sandline 3 chairs for 90 kd", "وصلني ايميل من ساندلاين", "استلمت ٣ كراتين", "كم سعر صرف الدولار",
    "احسب لي ١٥ بالمية من ٣٠٠ دينار", "وين وصلت الشحنة", "سوي تقرير مصاريف", "سوي رابط دفع لساندلاين ٣٠٠ دينار",
    "سوي نفس الفاتورة لساندلاين", "لا ترسل الفاتورة", "ما دفعت لجلف بيبر ٥٠٠ دينار", "ساندلاين تبي فاتورة",
    "سوي منشور للانستقرام عن منتجاتنا", "راح ادفع لجلف بيبر ٥٠٠ دينار",
  ])
  func spokenQuestions(_ text: String) { #expect(parse(text) == .ask) }

  /// A new one that is given or sent, a reminder that is a task, and questions told as "show me how much".
  @Test func spokenNearMisses() {
    let blue = "Blue Harbour Cafe"
    let sand = "Sandline Interiors"
    func new(
      _ kind: String, _ name: String = "", _ amount: Double? = nil, _ note: String = "", due: String? = nil,
      currency: String? = "KWD"
    ) -> AssistantCommand {
      .create(
        AssistantDraft(
          kind: kind, name: name, amount: amount, currency: amount == nil ? nil : currency, note: note, due: due))
    }
    #expect(parse("send sandline an invoice for 300 kd") == new("invoice", sand, 300))
    #expect(parse("send an invoice to sandline for 300 kd") == new("invoice", sand, 300))
    #expect(parse("email sandline an invoice for 300 kd") == new("invoice", sand, 300))
    #expect(parse("give me an invoice for sandline 250 kd") == new("invoice", sand, 250))
    #expect(parse("send a quote for 300 kd to sandline") == new("quote", sand, 300))
    #expect(parse("عطني فاتورة لساندلاين ٢٥٠ دينار") == new("invoice", sand, 250))
    #expect(parse("send the invoice to sandline") == .record("sandline", .send))
    #expect(parse("set a reminder to pay the rent") == new("task", "", nil, "pay the rent"))
    #expect(parse("create a reminder to pay the electricity bill") == new("task", "", nil, "pay the electricity bill"))
    #expect(parse("send a reminder to late clients to pay") == .record("", .remind))
    #expect(parse("show me how much cash we have") == .figure(.cash))
    #expect(parse("show me how much we owe") == .figure(.bills))
    #expect(parse("show me how much we sold this month") == .figure(.sales))
    #expect(parse("show me how much sandline owes") == .balance(name: sand))
    #expect(parse("show me how to add a client") == .ask)
    #expect(parse("how much do i need to pay") == .figure(.bills))
    #expect(parse("who owes us the most") == .figure(.owed))
    #expect(parse("كم ندفع للموردين") == .figure(.bills))
    #expect(parse("كم سوينا مبيعات هالشهر") == .figure(.sales))
    #expect(parse("how much vat do i need to pay") == .ask)
    #expect(parse("متى ندفع الرواتب") == .ask)
    #expect(parse("new invoice for blue harbour 10% deposit") == new("invoice", blue, nil, "10% deposit"))
    #expect(parse("invoice for interiors work for sandline 300 kd") == new("invoice", sand, 300, "interiors work"))
    if case .create(let draft) = parse("new expense 20 kd paid to gulf paper") {
      #expect(draft.kind == "expense" && draft.amount == 20)
    } else {
      Issue.record("an expense was asked for")
    }
    // Longer than any number a document has.
    #expect(parse("invoice" + String(repeating: " hundred", count: 14)) != .report)
    #expect(parse("فاتورة" + String(repeating: " مية", count: 14)) != .report)
  }

  /// One contact may be a client and a vendor, given once for each.
  @Test func clientAndVendor() {
    let both = [
      AssistantName(id: "b1", kind: .customer, names: ["Falcon Logistics"]),
      AssistantName(id: "b1", kind: .vendor, names: ["Falcon Logistics"]),
    ]
    func kind(_ text: String) -> String? {
      guard case .create(let draft) = AssistantParser.parse(text, names: both, today: today) else { return nil }
      return draft.kind
    }
    #expect(kind("falcon logistics paid 500 kd") == "payment_in")
    #expect(kind("i paid falcon 500 kd") == "payment_out")
    #expect(kind("paid 500 kd to falcon") == "payment_out")
  }

  // MARK: Names that share words

  /// Clients, vendors and employees with words in common.
  let company = [
    AssistantName(id: "s1", kind: .customer, names: ["Blue Harbour Cafe", "مقهى الميناء الأزرق"]),
    AssistantName(id: "s2", kind: .customer, names: ["Sandline Interiors", "ساندلاين للديكور"]),
    AssistantName(id: "s3", kind: .customer, names: ["Northwind Clinic", "عيادة نورث ويند"]),
    AssistantName(id: "s4", kind: .customer, names: ["Cash Store", "متجر كاش"]),
    AssistantName(id: "s5", kind: .customer, names: ["Kuwait Paint Company", "شركة الكويت للأصباغ"]),
    AssistantName(id: "s6", kind: .customer, names: ["Al Salam Trading", "السلام التجارية"]),
    AssistantName(id: "s7", kind: .customer, names: ["Al Salam Hospital", "مستشفى السلام"]),
    AssistantName(id: "s8", kind: .customer, names: ["Ahmed Al Mutairi", "أحمد المطيري"]),
    AssistantName(id: "s9", kind: .customer, names: ["Golden Falcon Contracting", "الصقر الذهبي للمقاولات"]),
    AssistantName(id: "s10", kind: .customer, names: ["First Gulf Restaurant", "مطعم الخليج الأول"]),
    AssistantName(id: "s11", kind: .customer, names: ["New Vision Media", "نيو فيجن ميديا"]),
    AssistantName(id: "s12", kind: .vendor, names: ["Gulf Paper Supplies", "الخليج للورق"]),
    AssistantName(id: "s13", kind: .vendor, names: ["Desert Logistics", "ديزرت لوجستكس"]),
    AssistantName(id: "s14", kind: .vendor, names: ["Kuwait Paint Factory", "مصنع الكويت للأصباغ"]),
    AssistantName(id: "s15", kind: .vendor, names: ["Al Salam Stationery", "قرطاسية السلام"]),
    AssistantName(id: "s16", kind: .vendor, names: ["Ahmed Hardware", "أحمد للعدد"]),
    AssistantName(id: "s17", kind: .employee, names: ["Sami Example", "سامي مثال"]),
    AssistantName(id: "s18", kind: .employee, names: ["Ahmed Hassan", "أحمد حسن"]),
  ]
  /// More of them, whose words the first share.
  let neighbours = [
    AssistantName(id: "m1", kind: .customer, names: ["Gulf Star Trading", "نجمة الخليج التجارية"]),
    AssistantName(id: "m2", kind: .customer, names: ["Blue Harbour Marine Services", "الميناء الأزرق للخدمات البحرية"]),
    AssistantName(id: "m3", kind: .vendor, names: ["Al Mutairi Transport", "المطيري للنقل"]),
    AssistantName(id: "m4", kind: .customer, names: ["Mohammed Al Ajmi", "محمد العجمي"]),
    AssistantName(id: "m5", kind: .customer, names: ["Mohammed Al Rashidi", "محمد الرشيدي"]),
    AssistantName(id: "m6", kind: .vendor, names: ["Golden Falcon Printing", "مطبعة الصقر الذهبي"]),
    AssistantName(id: "m7", kind: .customer, names: ["Al Rayan Clinic", "عيادة الريان"]),
    AssistantName(id: "m8", kind: .customer, names: ["Al Rayan Real Estate", "الريان العقارية"]),
    AssistantName(id: "m9", kind: .vendor, names: ["Knet Company", "شركة كي نت"]),
    AssistantName(id: "m10", kind: .employee, names: ["Yousef Al Mutairi", "يوسف المطيري"]),
    AssistantName(id: "m11", kind: .vendor, names: ["Zain Flowers", "زين للورود"]),
    AssistantName(id: "m12", kind: .customer, names: ["Al Noor Trading Est", "مؤسسة النور للتجارة"]),
    AssistantName(id: "m13", kind: .vendor, names: ["Al Noor Press", "مطبعة النور"]),
    AssistantName(id: "m14", kind: .customer, names: ["Al Fajr Contracting", "شركة الفجر للمقاولات"]),
    AssistantName(id: "m15", kind: .vendor, names: ["Al Fajr Building Materials", "الفجر لمواد البناء"]),
    AssistantName(id: "m16", kind: .employee, names: ["Noor Al Huda", "نور الهدى"]),
    AssistantName(id: "m17", kind: .customer, names: ["Bu Khaled Cars", "بو خالد للسيارات"]),
    AssistantName(id: "m18", kind: .customer, names: ["Khaled Al Enezi", "خالد العنزي"]),
    AssistantName(id: "m19", kind: .customer, names: ["Perfect Clean Co"]),
  ]

  func hear(_ text: String, _ command: AssistantCommand, with more: [AssistantName] = []) {
    #expect(AssistantParser.parse(text, names: company + more, today: today) == command, "\(text)")
  }

  /// A client who shares a word with a vendor or an employee paid: the form is theirs, and when the
  /// words fit a client and a vendor alike, nobody's.
  @Test func paidBySomeoneWhoSharesAWord() {
    let more = [
      AssistantName(id: "n1", kind: .customer, names: ["Sami Example Trading"]),
    ]
    hear(
      "ahmed al mutairi paid seventy five dinars cash",
      new("payment_in", "Ahmed Al Mutairi", 75, "KWD", method: "cash"))
    hear("kuwait paint company paid 500 kd", new("payment_in", "Kuwait Paint Company", 500, "KWD"))
    hear("شركة الكويت للاصباغ دفعت ٥٠٠ دينار", new("payment_in", "Kuwait Paint Company", 500, "KWD"))
    hear("al salam hospital paid 400 kd", new("payment_in", "Al Salam Hospital", 400, "KWD"))
    hear("al salam trading paid 400 kd", new("payment_in", "Al Salam Trading", 400, "KWD"))
    hear("paid ahmed hassan 300 kd salary", new("expense", "", 300, "KWD", "ahmed hassan salary"))
    hear("احمد المطيري دفع خمسة وسبعين دينار كي نت", new("payment_in", "Ahmed Al Mutairi", 75, "KWD", method: "knet"))
    hear("مطعم الخليج الاول دفع ٤٥ دينار", new("payment_in", "First Gulf Restaurant", 45, "KWD"))
    hear("paid kuwait paint company 500 kd", new("expense", "", 500, "KWD", "kuwait paint company"))
    hear("sami example paid 200 kd", new("payment_in", "Sami Example Trading", 200, "KWD"), with: more)
    hear("how much does sami example owe", .balance(name: "Sami Example Trading"), with: more)
    hear("sami example balance", .balance(name: "Sami Example Trading"), with: more)
    for text in [
      "ahmed hassan paid 20 kd for fuel", "al salam paid 400 kd", "kuwait paint paid 500 kd", "ahmed paid 200 kd",
    ] {
      hear(text, .ask)
    }
  }

  /// A company the app does not know keeps its name, though a client shares a word with it.
  @Test func companiesNobodyKnows() {
    hear("invoice for city clinic 100 kd", new("invoice", "city clinic", 100, "KWD"))
    hear("invoice for modern interiors 300 kd", new("invoice", "modern interiors", 300, "KWD"))
    hear("invoice for national paint 100 kd", new("invoice", "national paint", 100, "KWD"))
    hear("invoice for book store 20 kd", new("invoice", "book store", 20, "KWD"))
    hear("فاتورة لمستشفى دار الشفاء ٢٠٠ دينار", new("invoice", "مستشفى دار الشفاء", 200, "KWD"))
    hear("فاتورة لمتجر الامل ٥٠ دينار", new("invoice", "متجر الامل", 50, "KWD"))
    hear("invoice for the clinic", .find("clinic"))
    hear("فاتورة للمستشفى", .find("المستشفى"))
    hear("invoice for sand line 100 kd", new("invoice", "Sandline Interiors", 100, "KWD"))
    hear("فاتورة لبلو هاربر ١٠٠ دينار", new("invoice", "Blue Harbour Cafe", 100, "KWD"))
    hear("invoice for print house 50 kd", new("invoice", "print house", 50, "KWD"))
    hear("new invoice for print and copy center 50 kd", new("invoice", "print and copy center", 50, "KWD"))
    hear("invoice for north wing clinic 100 kd", new("invoice", "north wing clinic", 100, "KWD"))
    hear("invoice for sandy interiors 100 kd", new("invoice", "sandy interiors", 100, "KWD"))
    hear("invoice for gold falcon contracting 100 kd", new("invoice", "gold falcon contracting", 100, "KWD"))
    hear("invoice for knew vision media 100 kd", new("invoice", "knew vision media", 100, "KWD"))
    hear("فاتورة لشركة الكويت ١٠٠ دينار", new("invoice", "شركة الكويت", 100, "KWD"))
  }

  /// "The client promised to pay": told of one, no new contact is asked for.
  @Test func toldOfAClient() {
    hear("the supplier called about 300 kd", .find("300 kd"))
    hear("new client pearl marine", new("client", "pearl marine"))
    hear("add employee yousef salary 450 kd", new("employee", "yousef"))
    hear("new vendor al ghanim", new("vendor", "al ghanim"))
    hear("asset laptop 450 kd", new("asset", "laptop", 450, "KWD"))
    hear("journal 500 kd rent", new("journal", "rent", 500, "KWD"))
    for text in [
      "the client promised to pay 300 kd tomorrow", "the client will pay 300 kd tomorrow", "client owes 300 kd",
      "customer complained about the 300 kd invoice", "the vendor raised the price to 50 kd",
      "العميل وعد يدفع ٣٠٠ دينار باجر", "المورد رفع السعر ٥٠ دينار", "الموظف طلب سلفة ١٠٠ دينار",
      "client pearl marine 400 kd", "employee yousef 450 kd", "vendor al ghanim 200 kd",
    ] {
      hear(text, .ask)
    }
  }

  /// "السلام" is a word of names, and a greeting only with "عليكم".
  @Test func namesWithAGreetingsWord() {
    hear(
      "وصلني تحويل من السلام التجارية الف ومئتين دينار",
      new("payment_in", "Al Salam Trading", 1200, "KWD", method: "bank_transfer"))
    hear("استلمت 200 دينار من السلام التجارية", new("payment_in", "Al Salam Trading", 200, "KWD"))
    hear("فاتورة لشركة السلام ٢٠٠ دينار", new("invoice", "Al Salam Trading", 200, "KWD"))
    hear("ذكر السلام التجارية", .record("السلام التجارية", .remind))
    hear("طالب السلام التجارية بالسداد", .record("السلام التجارية", .remind))
    hear("ذكر مستشفى السلام بالدفع", .record("مستشفى السلام", .remind))
    hear("مستشفى السلام", .find("مستشفى السلام"))
    hear("كم على مستشفى السلام", .balance(name: "Al Salam Hospital"))
    hear("كم على السلام التجارية", .balance(name: "Al Salam Trading"))
    hear("السلام عليكم ورحمة الله وبركاته افتح الفواتير", .open(page: "/invoices"))
    hear("افتح الفواتير السلام عليكم", .open(page: "/invoices"))
    hear("كم على السلام", .balance(name: "Al Salam Trading"))
    for text in [
      "السلام عليكم",
    ] {
      hear(text, .ask)
    }
  }

  /// "No, don't send it" asks for nothing; "make it but don't send it" asks for the first.
  /// A vendor and a client share a word: a bill or an invoice from them is the vendor's, a spend at
  /// them too, and a method word after a short name says how it was paid.
  @Test func sharedWordsKeepTheirSides() {
    hear("got a bill from ahmed for 75 kd", new("bill", "Ahmed Hardware", 75, "KWD"))
    hear("invoice from ahmed 75 kd", new("bill", "Ahmed Hardware", 75, "KWD"))
    hear("got a bill from al salam for 75 kd", new("bill", "Al Salam Stationery", 75, "KWD"))
    hear("got a bill from gulf paper for 75 kd", new("bill", "Gulf Paper Supplies", 75, "KWD"))
    hear("invoice for ahmed 200 kd", new("invoice", "Ahmed Al Mutairi", 200, "KWD"))
    hear("make an invoice for ahmed 200 kd", new("invoice", "Ahmed Al Mutairi", 200, "KWD"))
    hear("record 30 kd fuel at ahmed", new("expense", "Ahmed Hardware", 30, "KWD", "fuel"))
    hear("record 30 kd fuel at gulf paper", new("expense", "Gulf Paper Supplies", 30, "KWD", "fuel"))
    hear("received 300 kd from sandline cash", new("payment_in", "Sandline Interiors", 300, "KWD", method: "cash"))
    hear("received 200 kd from ahmed cash", new("payment_in", "Ahmed Al Mutairi", 200, "KWD", method: "cash"))
    hear("got the order payment from sandline 500 kd", new("payment_in", "Sandline Interiors", 500, "KWD", "order"))
    hear(
      "received the delivery payment from cash store 20 kd",
      new("payment_in", "Cash Store", 20, "KWD", "delivery"))
  }

  /// Not wanted, or thanks for what was done: nothing is asked.
  @Test func notWantedAndThanked() {
    for text in [
      "i dont want to send invoice 215 now", "we don't need to send invoice 215", "you dont have to send invoice 215",
      "better not send invoice 215", "lets not send invoice 215", "let's not send invoice 215",
      "i do not want to delete invoice 44", "thanks for the invoice", "thanks for the payment", "شكرا على الفاتورة",
      "thank you for the reminder", "شكرا على التذكير",
    ] {
      hear(text, .ask)
    }
    hear("not paid invoices", .open(page: "/invoices?status=unpaid"))
    hear("lets send invoice 215 to hala bakery", .record("215 to hala bakery", .send))
  }

  @Test func refused() {
    hear(
      "make an invoice for sandline 500 kd but dont send it",
      new("invoice", "Sandline Interiors", 500, "KWD", "but dont send"))
    hear(
      "create a quote for golden falcon 1000 kd do not send it",
      new("quote", "Golden Falcon Contracting", 1000, "KWD", "do not send"))
    hear(
      "سوي فاتورة لساندلاين ٥٠٠ دينار بس لا ترسلها",
      new("invoice", "Sandline Interiors", 500, "KWD", "بس لا ترسلها"))
    hear(
      "record payment from cash store 300 kd and dont remind them again",
      new("payment_in", "Cash Store", 300, "KWD", "dont remind them again"))
    hear("open invoice 215 but dont delete it", .find("215"))
    for text in [
      "no dont send invoice 215", "no don't send invoice 215", "wait dont send invoice 215 to cash store",
      "we shouldnt send invoice 215", "no need to make a quote for golden falcon", "you should not delete invoice 215",
      "اوكي بس لا ترسل الفاتورة ٢١٥", "لا خلاص لا ترسل الفاتورة ٢١٥ لمتجر كاش", "please dont delete invoice 215",
      "i said dont pay gulf paper",
    ] {
      hear(text, .ask)
    }
  }

  /// What an invoice was or should be is no new invoice; what an expense was for is its note.
  @Test func statedOfAPaper() {
    hear("invoice 215 should be 300 kd not 250", .find("215"))
    hear(
      "invoice for sandline 500 kd must be paid by friday",
      new("invoice", "Sandline Interiors", 500, "KWD", "must be paid by friday"))
    hear(
      "create an invoice for sandline 500 kd it should be sent today",
      new("invoice", "Sandline Interiors", 500, "KWD", "should be sent"))
    hear("expense 20 kd was for lunch", new("expense", "", 20, "KWD", "was for lunch"))
    hear("expense 15 kd taxi i was late", new("expense", "", 15, "KWD", "taxi i was late"))
    hear("مصروف ٢٠ دينار كان للغداء", new("expense", "", 20, "KWD", "كان للغداء"))
    hear("payment from cash store 300 kd was cash", new("payment_in", "Cash Store", 300, "KWD", "was cash"))
    for text in [
      "sandline invoice was 500 kd", "the invoice for cash store should be 250 kd", "فاتورة ساندلاين كانت ٥٠٠ دينار",
      "no i meant 300", "make it 300 instead", "خلها ٣٠٠ مو ٢٥٠", "invoice for sandline 500 kd was due yesterday",
      "bill from gulf paper 340 kd was due last week",
    ] {
      hear(text, .ask)
    }
  }

  /// "I think Blue Harbour paid" is not money we paid.
  @Test func heardOrThought() {
    hear("i paid 20 kd for fuel", new("expense", "", 20, "KWD", "fuel"))
    hear("we paid gulf paper 340 kd", new("payment_out", "Gulf Paper Supplies", 340, "KWD"))
    hear("i paid blue harbour 250 kd", new("expense", "", 250, "KWD", "blue harbour"))
    hear("انا دفعت ٢٠ دينار بنزين", new("expense", "", 20, "KWD", "بنزين"))
    for text in [
      "i think blue harbour paid 250 kd but im not sure", "i heard northwind paid 400 kd",
      "i know blue harbour paid 250 kd", "i confirm cash store paid 300 kd", "انا اعتقد ساندلاين دفعت ٥٠٠ دينار",
      "i think we paid gulf paper 340 kd",
    ] {
      hear(text, .ask)
    }
  }

  /// An order or goods that came in are no payment; a payment for an order is.
  @Test func ordersAndGoodsReceived() {
    hear("received 300 kd from cash store", new("payment_in", "Cash Store", 300, "KWD"))
    hear(
      "received payment for order 12 from cash store 300 kd",
      new("payment_in", "Cash Store", 300, "KWD", "order 12"))
    hear(
      "received the payment for the goods from cash store 300 kd",
      new("payment_in", "Cash Store", 300, "KWD", "goods"))
    hear(
      "received a deposit for the order from golden falcon 500 kd",
      new("payment_in", "Golden Falcon Contracting", 500, "KWD", "deposit for the order"))
    hear(
      "got paid for the shipment 400 kd from sandline",
      new("payment_in", "Sandline Interiors", 400, "KWD", "shipment"))
    hear("استلمت دفعة الطلبية من متجر كاش ٣٠٠ دينار", new("payment_in", "Cash Store", 300, "KWD", "الطلبية"))
    hear(
      "وصلني مبلغ الطلب من الصقر الذهبي ٥٠٠ دينار",
      new("payment_in", "Golden Falcon Contracting", 500, "KWD", "الطلب"))
    for text in [
      "we got a new order from golden falcon worth 12000 kd", "جانا طلب جديد من الصقر الذهبي ب ١٢٠٠٠ دينار",
      "received goods from gulf paper worth 340 kd", "got a call from sandline about 300 kd",
    ] {
      hear(text, .ask)
    }
  }

  /// "Hasnt paid", as dictation writes it.
  @Test func notPaidWithoutItsApostrophe() {
    hear("show invoices not paid", .open(page: "/invoices?status=unpaid"))
    for text in [
      "cash store hasnt paid 300 kd", "i havent paid the rent yet", "cash store hasn't paid 300 kd",
      "i haven't paid the rent yet", "northwind wasnt paid", "cash store hasnt paid", "who hasnt paid",
    ] {
      hear(text, .ask)
    }
  }

  /// "Twelve point five", "٣ فاصلة ٧٥٠", "3 KD 750".
  @Test func amountsWithAPoint() {
    hear("paid 12 point 5 kd for lunch", new("expense", "", 12.5, "KWD", "lunch"))
    hear("paid twelve point five kd for lunch", new("expense", "", 12.5, "KWD", "lunch"))
    hear("received 2 point 5 thousand kd from cash store", new("payment_in", "Cash Store", 2500, "KWD"))
    hear("دفعت ١٢ فاصلة ٥ دينار غدا", new("expense", "", 12.5, "KWD", "غدا"))
    hear("paid three point seven five kd for lunch", new("expense", "", 3.75, "KWD", "lunch"))
    hear("paid 3 kd 750 for lunch", new("expense", "", 3.75, "KWD", "lunch"))
    hear("paid 3 dinars and 750 fils for lunch", new("expense", "", 3.75, "KWD", "lunch"))
    hear("received 1 200 kd", new("payment_in", "", 1200, "KWD"))
    hear("paid 12 point 05 kd for lunch", new("expense", "", 12.05, "KWD", "lunch"))
    hear("paid twelve point zero five kd for lunch", new("expense", "", 12.05, "KWD", "lunch"))
    hear("paid 3 point 2 5 0 kd for lunch", new("expense", "", 3.25, "KWD", "lunch"))
    hear("paid zero point five kd for parking", new("expense", "", 0.5, "KWD", "parking"))
    hear("paid one thousand two hundred point five kd for rent", new("expense", "", 1200.5, "KWD", "rent"))
    hear("دفعت ٣ فاصلة ٧٥٠ دينار غدا", new("expense", "", 3.75, "KWD", "غدا"))
    hear("paid 5 point of sale rolls 20 kd", new("expense", "", 20, "KWD", "5 point of sale rolls"))
    hear("paid 20 kd for 5 point plan", new("expense", "", 20, "KWD", "5 point plan"))
    hear("bought 3 point 5 kg of nails 4 kd", new("expense", "", 4, "KWD", "3 point 5 kg of nails"))
    hear("paid 12.5 kd for lunch", new("expense", "", 12.5, "KWD", "lunch"))
    hear("paid 12 and a half kd for lunch", new("expense", "", 12.5, "KWD", "lunch"))
    hear("دفعت ١٢ ونص دينار غدا", new("expense", "", 12.5, "KWD", "غدا"))
    hear("paid twelve point oh five kd for lunch", new("expense", "", 12.05, "KWD", "lunch"))
    hear("paid point 5 kd for parking", new("expense", "", 0.5, "KWD", "parking"))
    for text in [
      "at this point 5 invoices are late",
    ] {
      hear(text, .ask)
    }
  }

  /// Two requests in a sentence: the first is done, and its name and note end where the second starts.
  @Test func oneThingAtATime() {
    hear(
      "make an invoice for sandline 500 kd and then remind northwind",
      new("invoice", "Sandline Interiors", 500, "KWD"))
    hear("add client pearl marine and make an invoice for them 400 kd", new("client", "pearl marine"))
    hear("open invoices and show me the overdue ones", .open(page: "/invoices?status=overdue"))
    hear("show me overdue invoices and remind them all", .open(page: "/invoices?status=overdue"))
    hear("open payroll and then open invoices", .open(page: "/payroll"))
    hear("delete invoice 215 and create a new one for cash store", .record("215", .delete))
    hear("سجل دفعة من متجر كاش ٣٠٠ دينار وسوي له فاتورة جديدة", new("payment_in", "Cash Store", 300, "KWD"))
    hear("سوي فاتورة لساندلاين ٥٠٠ دينار وبعدين ذكر نورث ويند", new("invoice", "Sandline Interiors", 500, "KWD"))
    hear("send invoice 215 to cash store and remind sandline", .record("215 to cash store", .send))
    hear("create an invoice and send it to blue harbour", new("invoice", "Blue Harbour Cafe"))
    hear("make and send an invoice", new("invoice"))
    hear(
      "pay gulf paper 340 kd and record it as bank transfer",
      new("payment_out", "Gulf Paper Supplies", 340, "KWD", "record", method: "bank_transfer"))
    hear(
      "record payment from cash store 300 kd and make it knet",
      new("payment_in", "Cash Store", 300, "KWD", "make", method: "knet"))
    hear(
      "create invoice for sandline 500 kd and add 10 percent discount",
      new("invoice", "Sandline Interiors", 500, "KWD", "add 10 percent discount"))
    hear(
      "create invoice for sandline 500 kd and make it due friday",
      new("invoice", "Sandline Interiors", 500, "KWD", "make it due friday"))
    hear("add product lock and open door kit 5 kd", new("product", "lock and open door kit", 5, "KWD"))
    hear("سوي مصروف ٥٠ دينار رسوم رخصة وسجل تجاري", new("expense", "", 50, "KWD", "رسوم رخصة وسجل تجاري"))
  }

  /// Thanks said after what is asked, and "ال" said apart before an English word.
  @Test func thanksAndArticles() {
    let more = [
      AssistantName(id: "n1", kind: .customer, names: ["Al Salem Group", "مجموعة آل سالم"]),
      AssistantName(id: "n2", kind: .employee, names: ["Mashkoor Ahmed", "مشكور احمد"]),
    ]
    hear("open payroll thank you", .open(page: "/payroll"))
    hear("show overdue invoices thanks", .open(page: "/invoices?status=overdue"))
    hear("hey maham can you please open payroll for me thanks", .open(page: "/payroll"))
    hear("افتح الفواتير شكرا", .open(page: "/invoices"))
    hear("لو سمحت يا مهام افتح لي الفواتير الله يعافيك", .open(page: "/invoices"))
    hear("يعطيك العافية ورني المصاريف", .open(page: "/expenses"))
    hear("thank you maham open invoices", .open(page: "/invoices"))
    hear("paid 20 kd for fuel thanks", new("expense", "", 20, "KWD", "fuel"))
    hear("invoice for sandline 250 kd thank you", new("invoice", "Sandline Interiors", 250, "KWD"))
    hear("افتح ال payroll", .open(page: "/payroll"))
    hear("شنو ال next step", .next)
    hear("كم ال cash", .figure(.cash))
    hear("استلمت ٢٠٠ دينار من آل سالم", new("payment_in", "Al Salem Group", 200, "KWD"), with: more)
    hear("فاتورة ل ال سالم ٢٠٠ دينار", new("invoice", "Al Salem Group", 200, "KWD"), with: more)
    hear("ذكر آل سالم", .record("آل سالم", .remind), with: more)
    hear("راتب مشكور", .find("مشكور"), with: more)
    hear("افتح ملف مشكور", .find("مشكور"), with: more)
    for text in [
      "thank you", "thank you letter for sami",
    ] {
      hear(text, .ask)
    }
  }

  /// "Ahmed" is Ahmed Al Mutairi; "Ahmed Hassan", "Abu Ahmed" and "Mohammed" of two Mohammeds are not.
  @Test func firstNames() {
    let more = [
      AssistantName(id: "n1", kind: .customer, names: ["Mohammed Al Ajmi", "محمد العجمي"]),
      AssistantName(id: "n2", kind: .customer, names: ["Mohammed Al Rashidi"]),
    ]
    hear("make an invoice for ahmed 200 kd", new("invoice", "Ahmed Al Mutairi", 200, "KWD"))
    hear("ahmed paid me 200 kd", new("payment_in", "Ahmed Al Mutairi", 200, "KWD"))
    hear("received 200 kd from ahmed", new("payment_in", "Ahmed Al Mutairi", 200, "KWD"))
    hear("ahmed's balance", .balance(name: "ahmed"))
    hear("how much does ahmed owe", .balance(name: "ahmed"))
    hear("استلمنا من احمد ٢٠٠ دينار", new("payment_in", "Ahmed Al Mutairi", 200, "KWD"))
    hear("invoice for ahmed hassan 200 kd", new("invoice", "ahmed hassan", 200, "KWD"))
    hear("received 300 kd from ahmed hassan", new("payment_in", "ahmed hassan", 300, "KWD"))
    hear("invoice for ahmed sabah 200 kd", new("invoice", "ahmed sabah", 200, "KWD"))
    hear("invoice for ahmed consulting 200 kd", new("invoice", "ahmed consulting", 200, "KWD"))
    hear("invoice for abu ahmed 100 kd", new("invoice", "abu ahmed", 100, "KWD"))
    hear("invoice for mr ahmed 200 kd", new("invoice", "Ahmed Al Mutairi", 200, "KWD"))
    hear("spent 25 on stationery", new("expense", "", 25, nil, "stationery"))
    hear("invoice for mohammed khan 100 kd", new("invoice", "mohammed khan", 100, "KWD"), with: more)
    hear("invoice for mohammed 100 kd", new("invoice", "mohammed", 100, "KWD"), with: more)
    for text in [
      "ahmed paid 200 kd",
    ] {
      hear(text, .ask)
    }
  }

  /// "How much do we owe Kuwait Paint": the vendor; "كم على", "has to pay": the client.
  @Test func owedToAVendorOfTheSameName() {
    hear("how much do we owe kuwait paint", .balance(name: "Kuwait Paint Factory"))
    hear("how much does kuwait paint owe us", .balance(name: "Kuwait Paint Company"))
    hear("what do we owe kuwait paint", .balance(name: "Kuwait Paint Factory"))
    hear("how much do we have to pay kuwait paint", .balance(name: "Kuwait Paint Factory"))
    hear("كم علينا للكويت للاصباغ", .balance(name: "Kuwait Paint Factory"))
    hear("كم يطلبنا الكويت للاصباغ", .balance(name: "Kuwait Paint Factory"))
    hear("كم على الكويت للاصباغ", .balance(name: "Kuwait Paint Company"))
    hear("كم على احمد", .balance(name: "احمد"))
    hear("how much does kuwait paint have to pay", .balance(name: "Kuwait Paint Company"))
    hear("how much does salam company owe", .balance(name: "Al Salam Trading"))
  }

  /// "Cash Store", "متجر كاش": the word of a name is not how it was paid.
  @Test func methodWordsInNames() {
    let more = [
      AssistantName(id: "n1", kind: .customer, names: ["Visa Services Co"]),
      AssistantName(id: "n2", kind: .customer, names: ["Cheque Print House"]),
      AssistantName(id: "n3", kind: .customer, names: ["Transfer Logistics"]),
      AssistantName(id: "n4", kind: .vendor, names: ["Knet Company"]),
    ]
    hear("استلمت ٣٠٠ دينار من متجر كاش", new("payment_in", "Cash Store", 300, "KWD"))
    hear("سجل دفعة من متجر كاش ٣٠٠ دينار", new("payment_in", "Cash Store", 300, "KWD"))
    hear("cash store paid cash 300 kd", new("payment_in", "Cash Store", 300, "KWD", method: "cash"))
    hear("متجر كاش دفع ٣٠٠ دينار كاش", new("payment_in", "Cash Store", 300, "KWD", method: "cash"))
    hear("متجر كاش دفع كاش ٣٠٠ دينار", new("payment_in", "Cash Store", 300, "KWD", method: "cash"))
    hear("استلمت ٣٠٠ دينار من نورث ويند كي نت", new("payment_in", "Northwind Clinic", 300, "KWD", method: "knet"))
    hear("received 300 kd cash from cash store", new("payment_in", "Cash Store", 300, "KWD", method: "cash"))
    hear("received 300 kd from cash store by knet", new("payment_in", "Cash Store", 300, "KWD", method: "knet"))
    hear("cash paid 300 kd", new("expense", "", 300, "KWD", method: "cash"))
    hear("paid 20 kd cash for fuel", new("expense", "", 20, "KWD", "fuel", method: "cash"))
    hear("received 300 kd from cheque print house", new("payment_in", "Cheque Print House", 300, "KWD"), with: more)
    hear(
      "received 300 kd from cheque print house by cheque",
      new("payment_in", "Cheque Print House", 300, "KWD", method: "cheque"), with: more)
    hear("paid knet company 5 kd", new("payment_out", "Knet Company", 5, "KWD"), with: more)
    hear("received 300 kd from visa services", new("payment_in", "Visa Services Co", 300, "KWD"), with: more)
    hear("received 500 kd from transfer logistics", new("payment_in", "Transfer Logistics", 500, "KWD"), with: more)
  }

  /// Two contacts fit the words said: neither is picked, and the name stays as said for the person to choose.
  @Test func twoFitWhatWasSaid() {
    hear("received 150 kd from gulf", new("payment_in", "gulf", 150, "KWD"), with: neighbours)
    hear("invoice for blue harbour 300 kd", new("invoice", "blue harbour", 300, "KWD"), with: neighbours)
    hear("how much does blue harbour owe us", .balance(name: "blue harbour"), with: neighbours)
    hear("mohammed paid 100 kd", new("payment_in", "mohammed", 100, "KWD"), with: neighbours)
    hear("invoice for al rayan 400 kd", new("invoice", "al rayan", 400, "KWD"), with: neighbours)
    hear("invoice for the clinic 50 kd", new("invoice", "clinic", 50, "KWD"), with: neighbours)
    hear("what is al mutairi's balance", .balance(name: "al mutairi"), with: neighbours)
    hear("received 100 kd from the clinic", new("payment_in", "clinic", 100, "KWD"), with: neighbours)
    hear("remind the clinic", .record("clinic", .remind), with: neighbours)
    hear("invoice for khaled 50 kd", new("invoice", "khaled", 50, "KWD"), with: neighbours)
    hear("al fajr balance", .balance(name: "al fajr"), with: neighbours)
    hear("استلمنا مية وخمسين دينار من الخليج", new("payment_in", "الخليج", 150, "KWD"), with: neighbours)
    hear("سوي فاتورة حق الميناء الازرق ب ٣٠٠ دينار", new("invoice", "الميناء الازرق", 300, "KWD"), with: neighbours)
    hear("كم على الميناء الازرق", .balance(name: "الميناء الازرق"), with: neighbours)
    hear("محمد دفع مية دينار", new("payment_in", "محمد", 100, "KWD"), with: neighbours)
    hear("فاتورة حق الريان ٤٠٠ دينار", new("invoice", "الريان", 400, "KWD"), with: neighbours)
    hear("عطني رصيد المطيري", .balance(name: "المطيري"), with: neighbours)
    hear("كم على العيادة", .balance(name: "العيادة"), with: neighbours)
    hear("استلمت ٣٠٠ دينار من خالد", new("payment_in", "خالد", 300, "KWD"), with: neighbours)
    hear("شكثر باقي على الفجر", .balance(name: "الفجر"), with: neighbours)
  }

  /// One more word, or who owes whom, tells them apart.
  @Test func oneFitsWhatWasSaid() {
    hear("received 150 kd from gulf star", new("payment_in", "Gulf Star Trading", 150, "KWD"), with: neighbours)
    hear(
      "invoice for blue harbour marine 300 kd",
      new("invoice", "Blue Harbour Marine Services", 300, "KWD"), with: neighbours)
    hear(
      "invoice for blue harbour cafe 300 kd for catering",
      new("invoice", "Blue Harbour Cafe", 300, "KWD", "catering"), with: neighbours)
    hear("remind blue harbour marine about the late invoice", .record("blue harbour marine", .remind), with: neighbours)
    hear(
      "mohammed al ajmi paid 100 kd cash",
      new("payment_in", "Mohammed Al Ajmi", 100, "KWD", method: "cash"), with: neighbours)
    hear("invoice for al rayan clinic 400 kd", new("invoice", "Al Rayan Clinic", 400, "KWD"), with: neighbours)
    hear("invoice for rayan real estate 1000 kd", new("invoice", "Al Rayan Real Estate", 1000, "KWD"), with: neighbours)
    hear("how much do we owe al mutairi", .balance(name: "Al Mutairi Transport"), with: neighbours)
    hear("how much does al mutairi owe us", .balance(name: "Ahmed Al Mutairi"), with: neighbours)
    hear("bill from golden falcon 75 kd", new("bill", "Golden Falcon Printing", 75, "KWD"), with: neighbours)
    hear("invoice for golden falcon 75 kd", new("invoice", "Golden Falcon Contracting", 75, "KWD"), with: neighbours)
    hear("new bill from al salam 30 kd", new("bill", "Al Salam Stationery", 30, "KWD"), with: neighbours)
    hear("bill from al fajr 400 kd", new("bill", "Al Fajr Building Materials", 400, "KWD"), with: neighbours)
    hear("invoice for al noor 100 kd", new("invoice", "Al Noor Trading Est", 100, "KWD"), with: neighbours)
    hear("استلمت ١٥٠ دينار من نجمة الخليج", new("payment_in", "Gulf Star Trading", 150, "KWD"), with: neighbours)
    hear("دفعنا حق الخليج للورق ٩٠ دينار", new("payment_out", "Gulf Paper Supplies", 90, "KWD"), with: neighbours)
    hear(
      "سوي فاتورة حق مقهى الميناء الازرق ب ٣٠٠ دينار",
      new("invoice", "Blue Harbour Cafe", 300, "KWD"), with: neighbours)
    hear(
      "فاتورة للميناء الازرق للخدمات البحرية ٣٠٠ دينار",
      new("invoice", "Blue Harbour Marine Services", 300, "KWD"), with: neighbours)
    hear(
      "محمد العجمي دفع مية دينار كاش",
      new("payment_in", "Mohammed Al Ajmi", 100, "KWD", method: "cash"), with: neighbours)
    hear("فاتورة حق الريان العقارية الف دينار", new("invoice", "Al Rayan Real Estate", 1000, "KWD"), with: neighbours)
    hear("كم نطلب المطيري", .balance(name: "Ahmed Al Mutairi"), with: neighbours)
    hear("كم يطلبنا المطيري", .balance(name: "Al Mutairi Transport"), with: neighbours)
    hear("كم علينا حق المطيري للنقل", .balance(name: "Al Mutairi Transport"), with: neighbours)
    hear("ذكر عيادة الريان بالفاتورة", .record("عيادة الريان", .remind), with: neighbours)
    hear("فاتورة حق النور ١٠٠ دينار", new("invoice", "Al Noor Trading Est", 100, "KWD"), with: neighbours)
    hear("كم يطلبنا النور", .balance(name: "Al Noor Press"), with: neighbours)
    hear("فاتورة حق الفجر ١٠٠ دينار", new("invoice", "Al Fajr Contracting", 100, "KWD"), with: neighbours)
    hear("فاتورة حق شركة الفجر ١٠٠ دينار", new("invoice", "Al Fajr Contracting", 100, "KWD"), with: neighbours)
    hear("استلمت ٥٠ دينار من الفجر", new("payment_in", "Al Fajr Contracting", 50, "KWD"), with: neighbours)
    hear("ذكر عيادة نورث ويند", .record("عيادة نورث ويند", .remind), with: neighbours)
  }

  /// The same words name a client and a vendor: only more of a name says who paid.
  @Test func whoPaidWhom() {
    hear(
      "golden falcon contracting paid 500 kd by cheque",
      new("payment_in", "Golden Falcon Contracting", 500, "KWD", method: "cheque"), with: neighbours)
    hear(
      "paid golden falcon printing 60 kd by knet",
      new("payment_out", "Golden Falcon Printing", 60, "KWD", method: "knet"), with: neighbours)
    hear(
      "paid knet company 12 kd by knet",
      new("payment_out", "Knet Company", 12, "KWD", method: "knet"), with: neighbours)
    hear("al noor trading paid 200 kd", new("payment_in", "Al Noor Trading Est", 200, "KWD"), with: neighbours)
    hear(
      "paid al fajr building materials 400 kd by cheque",
      new("payment_out", "Al Fajr Building Materials", 400, "KWD", method: "cheque"), with: neighbours)
    hear("perfect clean paid 500 kd", new("payment_in", "Perfect Clean Co", 500, "KWD"), with: neighbours)
    hear(
      "الصقر الذهبي للمقاولات دفعوا ٥٠٠ دينار شيك",
      new("payment_in", "Golden Falcon Contracting", 500, "KWD", method: "cheque"), with: neighbours)
    hear(
      "دفعت حق مطبعة الصقر الذهبي ٦٠ دينار كي نت",
      new("payment_out", "Golden Falcon Printing", 60, "KWD", method: "knet"), with: neighbours)
    hear("دفعت لشركة كي نت ١٢ دينار", new("payment_out", "Knet Company", 12, "KWD"), with: neighbours)
    hear("مؤسسة النور دفعوا ٢٠٠ دينار", new("payment_in", "Al Noor Trading Est", 200, "KWD"), with: neighbours)
    hear("دفعنا حق مطبعة النور ٦٠ دينار", new("payment_out", "Al Noor Press", 60, "KWD"), with: neighbours)
    hear(
      "الفجر للمقاولات دفعوا الف دينار تحويل",
      new("payment_in", "Al Fajr Contracting", 1000, "KWD", method: "bank_transfer"), with: neighbours)
    hear(
      "دفعت حق الفجر لمواد البناء ٤٠٠ دينار شيك",
      new("payment_out", "Al Fajr Building Materials", 400, "KWD", method: "cheque"), with: neighbours)
    hear(
      "وصلنا شيك من الفجر للمقاولات بالف دينار",
      new("payment_in", "Al Fajr Contracting", 1000, "KWD", method: "cheque"), with: neighbours)
    hear("دفعت حق زين ٢٥ دينار ورد", new("payment_out", "Zain Flowers", 25, "KWD", "ورد"), with: neighbours)
    for text in [
      "golden falcon paid 500 kd", "al noor paid 200 kd", "al fajr paid 1000 kd", "noor al huda paid 20 kd",
      "الصقر الذهبي دفع ٥٠٠ دينار", "النور دفعوا ٢٠٠ دينار",
    ] {
      hear(text, .ask, with: neighbours)
    }
  }

  /// Someone's father, a doctor, another press: a known name is theirs only when it is.
  @Test func strangersNames() {
    hear("invoice for print shop 20 kd", new("invoice", "print shop", 20, "KWD"), with: neighbours)
    hear("invoice for abu mohammed 100 kd", new("invoice", "abu mohammed", 100, "KWD"), with: neighbours)
    hear("invoice for um ahmed 100 kd", new("invoice", "um ahmed", 100, "KWD"), with: neighbours)
    hear("received 50 kd from bu ahmed", new("payment_in", "bu ahmed", 50, "KWD"), with: neighbours)
    hear("received 300 kd from bu khaled", new("payment_in", "Bu Khaled Cars", 300, "KWD"), with: neighbours)
    hear("invoice for dr ahmed 100 kd", new("invoice", "Ahmed Al Mutairi", 100, "KWD"), with: neighbours)
    hear("invoice for mr mohammed al ajmi 100 kd", new("invoice", "Mohammed Al Ajmi", 100, "KWD"), with: neighbours)
    hear("فاتورة حق مطبعة النور الجديدة ٢٠ دينار", new("invoice", "مطبعة النور الجديدة", 20, "KWD"), with: neighbours)
    hear("فاتورة حق عيادة الشفاء ٥٠ دينار", new("invoice", "عيادة الشفاء", 50, "KWD"), with: neighbours)
    hear("وصلني ٢٠٠ دينار من بو احمد", new("payment_in", "بو احمد", 200, "KWD"), with: neighbours)
    hear("استلمت ٥٠ دينار من ابو احمد المطيري", new("payment_in", "ابو احمد المطيري", 50, "KWD"), with: neighbours)
    hear("فاتورة حق ابو محمد ١٠٠ دينار", new("invoice", "ابو محمد", 100, "KWD"), with: neighbours)
    hear("فاتورة حق ام احمد ١٠٠ دينار", new("invoice", "ام احمد", 100, "KWD"), with: neighbours)
    hear("استلمت ٣٠٠ دينار من بو خالد", new("payment_in", "Bu Khaled Cars", 300, "KWD"), with: neighbours)
    hear("فاتورة حق بو خالد للسيارات ٥٠ دينار", new("invoice", "Bu Khaled Cars", 50, "KWD"), with: neighbours)
    hear("فاتورة حق الفجر للالمنيوم ١٠٠ دينار", new("invoice", "الفجر للالمنيوم", 100, "KWD"), with: neighbours)
    hear("ضيف مورد جديد الفجر للالمنيوم", new("vendor", "الفجر للالمنيوم"), with: neighbours)
  }

  /// Remarks, questions and what the app can't carry out, as they are spoken.
  @Test func remarksAndQuestions() {
    for text in [
      "يمكن دفعنا ايجار ٣٠٠ دينار", "we paid gulf paper 340 kd i think", "i think we paid gulf paper 340 kd",
      "maybe we paid desert logistics 80 kd", "اعتقد دفعنا حق الخليج للورق ٣٤٠ دينار",
      "at this point 5 invoices are late", "has northwind paid the 400 kd",
      "sandline said they will pay 300 kd next week", "sandline wants to pay 300 kd by knet",
      "tell sandline we received 300 kd", "if sandline pays 300 kd let me know",
      "don't make an invoice for sandline yet", "never mind the invoice for sandline", "stop reminding northwind",
      "i don't want to send the quote to golden falcon", "how much did gulf star pay this month",
      "why is sandline invoice 500 kd", "sandline did not pay 300 kd", "sandline never paid",
      "sandline should pay 300 kd", "sandline might pay 300 kd tomorrow", "when will sandline pay",
      "sandline is going to pay 300 kd", "sandline paid 300 kd?", "great job", "هل دفع نورث ويند ال ٤٠٠ دينار",
      "ساندلاين قالوا بيدفعون ٣٠٠ دينار الاسبوع الياي", "ساندلاين يبون يدفعون ٣٠٠ دينار كي نت",
      "قول حق ساندلاين استلمنا ٣٠٠ دينار", "اذا دفع ساندلاين ٣٠٠ دينار خبرني", "لا تسوي فاتورة حق ساندلاين الحين",
      "خلاص لا تذكر نورث ويند", "ما ابي ارسل عرض السعر حق الصقر الذهبي", "ساندلاين ما دفعوا ٣٠٠ دينار",
      "للحين ما استلمنا شي من نجمة الخليج", "كم دفعت نجمة الخليج هالشهر", "ليش فاتورة ساندلاين ٥٠٠ دينار",
      "يوسف المطيري طلب اجازة", "ساندلاين ما حولوا شي", "ساندلاين المفروض يدفعون ٣٠٠ دينار",
      "يمكن ساندلاين يدفعون ٣٠٠ دينار باجر", "متى بيدفع ساندلاين", "ساندلاين راح يدفعون ٣٠٠ دينار",
      "ساندلاين دفعوا ٣٠٠ دينار؟", "الخليج للورق يطلبونا ٣٤٠ دينار", "ساندلاين عليهم ٥٠٠ دينار",
      "خالد العنزي يبي عرض سعر", "لا تطرش الفاتورة ٢١٥", "شلون اسوي فاتورة", "ليش ما اقدر احذف الفاتورة",
      "شكرا ما قصرت", "تمام خلاص", "حلو يعطيك العافية",
    ] {
      hear(text, .ask, with: neighbours)
    }
  }

  /// Fils, halves and quarters, as they are said in Kuwait.
  @Test func amountsAsSpoken() {
    hear("paid 12 500 kd rent", new("expense", "", 12500, "KWD", "rent"), with: neighbours)
    hear("استلمت ١ ٢٠٠ دينار من ساندلاين", new("payment_in", "Sandline Interiors", 1200, "KWD"), with: neighbours)
    hear("sandline paid invoice 215 300 kd", new("payment_in", "Sandline Interiors", 300, "KWD"), with: neighbours)
    hear("دفعت ثلاث دنانير وسبعمية وخمسين غدا", new("expense", "", 3.75, "KWD", "غدا"), with: neighbours)
    hear("paid point five kd for parking", new("expense", "", 0.5, "KWD", "parking"), with: neighbours)
    hear("expense point 75 kd tea", new("expense", "", 0.75, "KWD", "tea"), with: neighbours)
    hear("received point 5 kd from sandline", new("payment_in", "Sandline Interiors", 0.5, "KWD"), with: neighbours)
    hear("دفعت فاصلة ٥ دينار مواقف", new("expense", "", 0.5, "KWD", "مواقف"), with: neighbours)
    hear("paid 5 point of sale rolls 20 kd", new("expense", "", 20, "KWD", "5 point of sale rolls"), with: neighbours)
    hear("paid 7 point 2 5 kd for parking", new("expense", "", 7.25, "KWD", "parking"), with: neighbours)
    hear("paid 45 kd 500 fils for printer ink", new("expense", "", 45.5, "KWD", "printer ink"), with: neighbours)
    hear(
      "received one thousand and fifty kd from gulf star trading by bank transfer",
      new("payment_in", "Gulf Star Trading", 1050, "KWD", method: "bank_transfer"), with: neighbours)
    hear("expense 3 and a quarter kd tea", new("expense", "", 3.25, "KWD", "tea"), with: neighbours)
    hear("paid 250 fils for parking", new("expense", "", 0.25, "KWD", "parking"), with: neighbours)
    hear("paid half a dinar for water", new("expense", "", 0.5, "KWD", "water"), with: neighbours)
    hear("paid a dinar and a half for water", new("expense", "", 1.5, "KWD", "water"), with: neighbours)
    hear("paid quarter of a dinar for bread", new("expense", "", 0.25, "KWD", "bread"), with: neighbours)
    hear("received 500 dollars from northwind", new("payment_in", "Northwind Clinic", 500, "USD"), with: neighbours)
    hear("sandline paid three hundred", new("payment_in", "Sandline Interiors", 300), with: neighbours)
    hear("دفعت ٧ فاصلة ٢٥ دينار حق المواقف", new("expense", "", 7.25, "KWD", "المواقف"), with: neighbours)
    hear("دفعت ٤٥ دينار و ٥٠٠ فلس حبر طابعة", new("expense", "", 45.5, "KWD", "حبر طابعة"), with: neighbours)
    hear(
      "استلمت الف وخمسين دينار من نجمة الخليج التجارية تحويل",
      new("payment_in", "Gulf Star Trading", 1050, "KWD", method: "bank_transfer"), with: neighbours)
    hear("مصروف ثلاث دنانير وربع شاي", new("expense", "", 3.25, "KWD", "شاي"), with: neighbours)
    hear("دفعت دينارين ونص غدا", new("expense", "", 2.5, "KWD", "غدا"), with: neighbours)
    hear("دفعت دينار ونص ماي", new("expense", "", 1.5, "KWD", "ماي"), with: neighbours)
    hear("دفعت دينار الا ربع خبز", new("expense", "", 0.75, "KWD", "خبز"), with: neighbours)
    hear("دفعت خمسة دنانير الا ربع غدا", new("expense", "", 4.75, "KWD", "غدا"), with: neighbours)
    hear("دفعت ٢٥٠ فلس مواقف", new("expense", "", 0.25, "KWD", "مواقف"), with: neighbours)
    hear("دفعت نص دينار ماي", new("expense", "", 0.5, "KWD", "ماي"), with: neighbours)
    hear("استلمت ميتين دينار من ساندلاين", new("payment_in", "Sandline Interiors", 200, "KWD"), with: neighbours)
    hear(
      "استلمت ثلاثمية وخمسين دينار من ساندلاين كي نت",
      new("payment_in", "Sandline Interiors", 350, "KWD", method: "knet"), with: neighbours)
    hear("استلمنا ٥٠٠ دولار من نورث ويند", new("payment_in", "Northwind Clinic", 500, "USD"), with: neighbours)
    hear("سجل مصروف ١٥ دينار غدا وقهوة", new("expense", "", 15, "KWD", "غدا وقهوة"), with: neighbours)
    hear("سجل مصروف ٨ دنانير غدا العمال", new("expense", "", 8, "KWD", "غدا العمال"), with: neighbours)
    hear(
      "سو فاتورة حق الفجر للمقاولات بالف ومتين دينار عن شغل الصبغ",
      new("invoice", "Al Fajr Contracting", 1200, "KWD", "شغل الصبغ"), with: neighbours)
  }

  /// "…and send a reminder to Northwind" is a second request.
  @Test func aReminderAfterARecord() {
    hear(
      "create an invoice for sandline 500 kd and don't forget the discount",
      new("invoice", "Sandline Interiors", 500, "KWD", "don't forget the discount"), with: neighbours)
    hear("remind me not to forget the rent", new("task", "", nil, nil, "not to forget the rent"), with: neighbours)
    hear(
      "create an invoice for sandline 200 kd and send a reminder to northwind",
      new("invoice", "Sandline Interiors", 200, "KWD"), with: neighbours)
    hear(
      "make a quote for gulf star 900 kd then send a reminder to northwind",
      new("quote", "Gulf Star Trading", 900, "KWD"), with: neighbours)
    hear(
      "record payment from cash store 300 kd and send them a reminder",
      new("payment_in", "Cash Store", 300, "KWD"), with: neighbours)
    hear("send a reminder to sandline and send a reminder to northwind", .record("sandline", .remind), with: neighbours)
    hear("open the invoices then open the bills", .open(page: "/invoices"), with: neighbours)
    hear(
      "record an expense 15 kd lunch and coffee",
      new("expense", "", 15, "KWD", "lunch and coffee"), with: neighbours)
    hear("create an invoice for sandline and send it", new("invoice", "Sandline Interiors"), with: neighbours)
    hear(
      "سوي فاتورة حق ساندلاين ٢٠٠ دينار وطرش تذكير حق نورث ويند",
      new("invoice", "Sandline Interiors", 200, "KWD"), with: neighbours)
    hear(
      "سوي عرض سعر حق نجمة الخليج ٩٠٠ دينار وبعدين ارسل تذكير حق نورث ويند",
      new("quote", "Gulf Star Trading", 900, "KWD"), with: neighbours)
    hear("افتح الفواتير وبعدين افتح المصاريف", .open(page: "/invoices"), with: neighbours)
  }

  /// "Great, now…", "زين الحين…", thanks: said around what is asked.
  @Test func wordsBeforeAndAfter() {
    hear("thanks a lot open the bills", .open(page: "/bills"), with: neighbours)
    hear("open cheques please thank you so much", .open(page: "/cheques"), with: neighbours)
    hear("ok great now show me overdue invoices", .open(page: "/invoices?status=overdue"), with: neighbours)
    hear("good now open the bills", .open(page: "/bills"), with: neighbours)
    hear("perfect now open payroll", .open(page: "/payroll"), with: neighbours)
    hear("great show me the invoices", .open(page: "/invoices"), with: neighbours)
    hear("hi can you show me who owes us money", .figure(.owed), with: neighbours)
    hear("مشكور افتح فواتير الموردين", .open(page: "/bills"), with: neighbours)
    hear("افتح الشيكات لو سمحت يعطيك العافية", .open(page: "/cheques"), with: neighbours)
    hear("زين الحين ورني الفواتير المتاخرة", .open(page: "/invoices?status=overdue"), with: neighbours)
    hear("زين ورني المصاريف", .open(page: "/expenses"), with: neighbours)
    hear("طيب سوي فاتورة حق ساندلاين ٢٠٠ دينار", new("invoice", "Sandline Interiors", 200, "KWD"), with: neighbours)
    hear("تمام الحين افتح الرواتب", .open(page: "/payroll"), with: neighbours)
    hear("خلاص افتح الشيكات", .open(page: "/cheques"), with: neighbours)
    hear("هلا ممكن تقولي منو ما دفع", .figure(.owed), with: neighbours)
    hear("ممكن تقول لي كم رصيد البنك", .figure(.cash), with: neighbours)
    hear("منو ما سدد للحين", .figure(.owed), with: neighbours)
    hear("شكثر مبيعاتنا هالشهر", .figure(.sales), with: neighbours)
    hear("فاتورة مورد من زين ٢٥ دينار", new("bill", "Zain Flowers", 25, "KWD"), with: neighbours)
    hear("كم يطلبنا زين", .balance(name: "Zain Flowers"), with: neighbours)
  }

  /// The app is told when a second request was left out, to say so.
  @Test func moreWasAsked() {
    func more(_ text: String) -> Bool {
      AssistantParser.read(text, names: company + neighbours, today: today).more
    }
    #expect(more("make an invoice for sandline 500 kd and then remind northwind"))
    #expect(more("add client pearl marine and make an invoice for them 400 kd"))
    #expect(more("delete invoice 215 and create a new one for cash store"))
    #expect(more("create an invoice for sandline 200 kd and send a reminder to northwind"))
    #expect(more("سجل دفعة من متجر كاش ٣٠٠ دينار وسوي له فاتورة جديدة"))
    #expect(more("سوي فاتورة حق ساندلاين ٢٠٠ دينار وطرش تذكير حق نورث ويند"))
    // The same list, a note, a method: all of one request.
    #expect(!more("open invoices and show me the overdue ones"))
    #expect(!more("create invoice for sandline 500 kd and make it due friday"))
    #expect(!more("pay gulf paper 340 kd and record it as bank transfer"))
    #expect(!more("record an expense 15 kd lunch and coffee"))
    #expect(!more("open payroll"))
    // Nothing was done, so nothing is left to say next.
    #expect(!more("why did sandline pay and then ask for an invoice"))
  }

  /// A name said for a client or a vendor, looked for among everyone: nobody when it is all of someone
  /// else's name, everyone it fits when it is part of several.
  @Test func namesOfOneKind() {
    let all = company + neighbours
    func found(_ said: String, _ kinds: Set<AssistantName.Kind>) -> [String] {
      AssistantNames.matches(said, kinds: kinds, among: all).map(\.name).sorted()
    }
    #expect(found("kuwait paint", [.customer]) == ["Kuwait Paint Company"])
    #expect(found("kuwait paint company", [.customer]) == ["Kuwait Paint Company"])
    #expect(found("kuwait paint factory", [.customer]) == [])
    #expect(found("kuwait paint factory", [.vendor]) == ["Kuwait Paint Factory"])
    #expect(found("ahmed hassan", [.vendor]) == [])
    #expect(found("al noor trading", [.vendor]) == [])
    #expect(found("al noor", [.vendor]) == ["Al Noor Press"])
    #expect(found("ahmed", [.customer]) == ["Ahmed Al Mutairi"])
    #expect(found("ahmed sabah", [.customer]) == [])
    #expect(found("abu ahmed", [.customer]) == [])
    #expect(found("print house", [.customer]) == [])
    #expect(found("blue harbour", [.customer]) == ["Blue Harbour Cafe", "Blue Harbour Marine Services"])
    #expect(found("mohammed", [.customer]) == ["Mohammed Al Ajmi", "Mohammed Al Rashidi"])
    #expect(found("الريان", [.customer]) == ["Al Rayan Clinic", "Al Rayan Real Estate"])
    #expect(found("the clinic", [.customer]) == ["Al Rayan Clinic", "Northwind Clinic"])
    #expect(found("الفجر", [.customer]) == ["Al Fajr Contracting"])
    #expect(found("بو خالد", [.customer]) == ["Bu Khaled Cars"])
    #expect(found("al mutairi", [.customer, .vendor]) == ["Ahmed Al Mutairi", "Al Mutairi Transport"])
  }

  /// A company has thousands of contacts, many with the same words.
  @Test func thousandsOfNames() {
    let first = ["Gulf", "Kuwait", "Al Salam", "National", "United", "Golden", "Blue", "First", "New", "Arabian"]
    let second = ["Trading", "Paint", "Paper", "Clinic", "Store", "Restaurant", "Contracting", "Logistics", "Media"]
    let letters = Array("abcdefghij")
    var many = company
    for index in 0..<3000 {
      // A word of its own for each, in letters: a number would be read as an amount.
      let own = String(String(index).compactMap { $0.wholeNumberValue.map { letters[$0] } })
      let name = "\(first[index % 10]) \(second[(index / 10) % 9]) \(first[(index / 90) % 10]) \(own)"
      let kind: AssistantName.Kind = index % 3 == 0 ? .vendor : .customer
      many.append(AssistantName(id: "t\(index)", kind: kind, names: [name, "شركة \(name)"]))
    }
    func parse(_ text: String) -> AssistantCommand { AssistantParser.parse(text, names: many, today: today) }
    #expect(parse("sandline paid 300 kd") == new("payment_in", "Sandline Interiors", 300, "KWD"))
    let one = many[company.count + 2500].name
    #expect(parse("invoice for \(one.lowercased()) 100 kd") == new("invoice", one, 100, "KWD"))
    // One of hundreds that fit: none of them is picked.
    #expect(parse("invoice for gulf paint 100 kd") == new("invoice", "gulf paint", 100, "KWD"))
    #expect(
      parse("استلمت ٣٠٠ دينار من ساندلاين كي نت")
        == new("payment_in", "Sandline Interiors", 300, "KWD", method: "knet"))
  }
}
