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
    var forInvoice = AssistantDraft(kind: "payment_in", name: blue)
    forInvoice.reference = "107"
    #expect(parse("Blue Harbour paid invoice 107") == .create(forInvoice))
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
    method: String? = nil, due: String? = nil, reference: String? = nil
  ) -> AssistantCommand {
    .create(
      AssistantDraft(
        kind: kind, name: name, amount: amount, currency: currency, note: note, method: method, due: due,
        reference: reference))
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
    ("did blue harbour pay invoice 107", "107"),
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
    ("how many employees do we have", "/employees"),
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

  /// A record's number is never its amount: it says which invoice or bill the payment is for.
  @Test func paymentsForDocuments() {
    expect("record payment for invoice 107", new("payment_in", reference: "107"))
    expect("record payment for invoice 107 from blue harbour", new("payment_in", blue, reference: "107"))
    expect("received payment for invoice 107", new("payment_in", reference: "107"))
    expect("سجل دفعة من بلو هاربر عن فاتورة ١٠٧", new("payment_in", blue, reference: "١٠٧"))
    expect("سجل دفعة على الفاتورة ١٠٧", new("payment_in", reference: "١٠٧"))
    expect("record payment to gulf paper for bill 4521", new("payment_out", gulf, reference: "4521"))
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
    expect("convert quote 12 to an invoice", .record("12", .convert))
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

  /// Two papers named are no amount, what they would do is not done, and a payment for a bill is ours.
  @Test func papersAndPayersKeptApart() {
    hear("invoices 212 and 213 were paid", .find("212"))
    hear("mark invoices 212 and 213 as paid", .find("212"))
    hear("الفاتورة ٢١٢ و ٢١٣ اندفعت", .find("٢١٢"))
    hear("pay bill 4521 and 4522", .find("4521"))
    hear("they want to pay invoice 212", .find("212"))
    hear("invoice 212 paid 250", new("payment_in", "", 250, reference: "212"))
    hear("pay bill 4521 120 kd", new("payment_out", "", 120, "KWD", reference: "4521"))
    hear("paid 250 for bill 4521", new("payment_out", "", 250, reference: "4521"))
    hear("record a payment for bill 4521", new("payment_out", reference: "4521"))
    hear("record payment of 250 for bill 4521", new("payment_out", "", 250, reference: "4521"))
    hear("سجل دفعة لفاتورة المورد ٤٥٢١", new("payment_out", reference: "٤٥٢١"))
    hear(
      "record payment for invoice 107 from blue harbour", new("payment_in", "Blue Harbour Cafe", reference: "107"))
    hear("pay them 200", new("payment_out", "", 200))
    hear("they paid 250", new("payment_in", "", 250))
    hear("they paid 250 kd by knet", new("payment_in", "", 250, "KWD", method: "knet"))
    for text in [
      "they want to pay 100", "they want to buy 10 chairs", "she spent 20 kd on lunch", "he paid the supplier 200",
      "he paid gulf paper 200", "they paid the rent 500",
    ] {
      hear(text, .ask)
    }
  }

  /// The sentences the app itself offers to tap, as written in both languages.
  @Test func offeredSentences() {
    for text in ["What should I do next?", "ما الخطوة التالية؟"] { hear(text, .next) }
    for text in ["What is expiring soon?", "ما الذي ينتهي قريباً؟"] { hear(text, .papers("")) }
    for text in ["What is low on stock?", "ما الناقص بالمخزن؟"] { hear(text, .open(page: "/products?filter=low")) }
    for text in ["What are my tasks today?", "ما مهامي اليوم؟"] { hear(text, .figure(.tasks)) }
    for text in ["Record a payment for this", "سجّل دفعة لهذه الفاتورة"] { hear(text, new("payment_in")) }
    for text in ["Send it on WhatsApp", "أرسلها على واتساب"] { hear(text, .record("", .whatsapp)) }
    for text in ["Remind them to pay", "ذكّرهم بالدفع"] { hear(text, .record("", .remind)) }
    for text in ["What do they owe?", "كم عليهم؟", "Send them their statement", "أرسل لهم كشف الحساب"] {
      hear(text, .balance(name: ""))
    }
    for text in ["New invoice for them", "أنشئ فاتورة جديدة لهم"] { hear(text, new("invoice")) }
    for text in [
      "Record a payment for this", "سجّل دفعة لهذه الفاتورة", "Send it on WhatsApp", "أرسلها على واتساب",
      "Remind them to pay", "ذكّرهم بالدفع", "What do they owe?", "كم عليهم؟", "New invoice for them",
      "أنشئ فاتورة جديدة لهم", "Send them their statement", "أرسل لهم كشف الحساب",
    ] {
      #expect(AssistantParser.points(text), "\(text)")
    }
  }

  /// What the review of build 70 found misheard.
  @Test func severalPapersAndParts() {
    let sand = "Sandline Interiors"
    // Two papers: the second number is never the amount, and the money is put on neither.
    for text in ["sandline paid invoice 107 and 108", "sandline paid invoice 107 & 108", "record payment for invoices 107 and 108"] {
      hear(text, .find("107"))
    }
    hear("received 500 from sandline for invoices 107 and 108", new("payment_in", sand, 500))
    hear("sandline paid invoice 107 250", new("payment_in", sand, 250, reference: "107"))
    hear("سجل دفعة ٢٠٠ دينار على فاتورة ١٠٧ و ١٠٨", new("payment_in", "", 200, "KWD"))
    // How much isn't said.
    for text in ["sandline partially paid invoice 107", "sandline paid half of invoice 107"] {
      hear(text, .find("107"))
    }
    // To an invoice, not to someone.
    for text in ["add payment to invoice 107", "سجل دفعة حق فاتورة ١٠٧", "سجل دفعة الى الفاتورة ١٠٧"] {
      guard case .create(let draft) = parse(text) else { Issue.record("\(text)"); continue }
      #expect(draft.kind == "payment_in" && draft.reference != nil && draft.amount == nil, "\(text)")
    }
    // Paid, and by how much and what way.
    guard case .create(let paid) = parse("الفاتورة ١٠٧ اندفعت كاش ٢٥٠ دينار") else { Issue.record("paid"); return }
    #expect(paid.kind == "payment_in" && paid.amount == 250 && paid.method == "cash" && paid.reference != nil)
    guard case .create(let bill) = parse("we paid bill 4521 cheque 300 kd") else { Issue.record("bill"); return }
    #expect(bill.kind == "payment_out" && bill.amount == 300 && bill.method == "cheque" && bill.reference == "4521")
    #expect(parse("invoice 2 cash registers 400 kd") == new("invoice", "", 400, "KWD", "2 cash registers"))
  }

  @Test func whoeverIsOnTheScreen() {
    hear("new invoice for them 250 kd for consulting", new("invoice", "", 250, "KWD", "consulting"))
    hear("سوي له فاتورة ٢٥٠ دينار حق تصميم", new("invoice", "", 250, "KWD", "تصميم"))
    hear("new invoice for sandline for design 250 kd", new("invoice", "Sandline Interiors", 250, "KWD", "design"))
    hear("استلمنا منهم ٣٠٠ دينار", new("payment_in", "", 300, "KWD"))
    hear("سوي فاتورة لهالعميل ٢٥٠ دينار", new("invoice", "", 250, "KWD"))
    hear("سجل دفعة لهالفاتورة", new("payment_in"))
    for text in ["استلمنا منهم ٣٠٠ دينار", "سوي فاتورة لهالعميل ٢٥٠ دينار", "سجل دفعة لهالفاتورة"] {
      #expect(AssistantParser.points(text), "\(text)")
    }
    // Asked for, not sent.
    for text in ["his email", "their whatsapp number"] { hear(text, .ask) }
    hear("email him", .record("", .send))
  }

  @Test func quotesIntoInvoices() {
    for text in ["make it an invoice", "make this an invoice", "make this quote an invoice", "سويها فاتورة", "convert this to an invoice"] {
      hear(text, .record("", .convert))
    }
    hear("make quote 12 into an invoice", .record("12", .convert))
    hear("make them an invoice", new("invoice"))
  }

  @Test func scansAndPermissions() {
    hear("scan the bill and save it", new("bill"))
    hear("صور الفاتورة واحفظها", new("bill"))
    for text in ["ما عندي صلاحية", "شنو صلاحية سامي", "how many dinars do we have"] { hear(text, .ask) }
    for text in ["متى تنتهي صلاحية الرخصة", "صلاحية الرخصة", "صلاحية الجواز"] {
      guard case .papers = parse(text) else { Issue.record("\(text)"); continue }
    }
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
    hear(
      "sandline paid invoice 215 300 kd", new("payment_in", "Sandline Interiors", 300, "KWD", reference: "215"),
      with: neighbours)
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

  // MARK: A payment for a named invoice or bill

  /// The number said is kept for the app to find the record: the payment's form opens on it.
  @Test func paidPapers() {
    expect("invoice 107 was paid by transfer", new("payment_in", method: "bank_transfer", reference: "107"))
    expect("mark invoice 107 as paid", new("payment_in", reference: "107"))
    expect("record invoice 107 as paid", new("payment_in", reference: "107"))
    expect("invoice 107 paid", new("payment_in", reference: "107"))
    expect("invoice 107 has been paid in full", new("payment_in", reference: "107"))
    expect("invoice 107 got paid today by knet", new("payment_in", method: "knet", reference: "107"))
    expect("invoice 107 paid 250 kd cash", new("payment_in", "", 250, "KWD", method: "cash", reference: "107"))
    expect("Sandline paid invoice 107", new("payment_in", sandline, reference: "107"))
    expect("the invoice 107 was paid by Sandline", new("payment_in", sandline, reference: "107"))
    expect(
      "received 250 from Blue Harbour by transfer for invoice 107",
      new("payment_in", blue, 250, method: "bank_transfer", reference: "107"))
    expect("Blue Harbour paid INV-0107 by transfer", new("payment_in", blue, method: "bank_transfer", reference: "INV-0107"))
    expect("invoice INV-0107 was paid", new("payment_in", reference: "INV-0107"))
    expect("they paid invoice 107", new("payment_in", reference: "107"))
    expect("الفاتورة ١٠٧ اندفعت", new("payment_in", reference: "١٠٧"))
    expect("فاتورة ١٠٧ مدفوعة", new("payment_in", reference: "١٠٧"))
    expect("سجل الفاتورة ١٠٧ مدفوعة", new("payment_in", reference: "١٠٧"))
    expect("خل الفاتورة ١٠٧ مدفوعة", new("payment_in", reference: "١٠٧"))
    expect("علم فاتورة ١٠٧ مدفوعة", new("payment_in", reference: "١٠٧"))
    expect("اندفعت فاتورة ١٠٧ تحويل", new("payment_in", method: "bank_transfer", reference: "١٠٧"))
    expect("الفاتورة رقم ١٠٧ اندفعت كاش", new("payment_in", method: "cash", reference: "١٠٧"))
    expect("ساندلاين دفعوا فاتورة ١٠٧", new("payment_in", sandline, reference: "١٠٧"))
    expect(
      "استلمت ٢٥٠ من بلو هاربر تحويل عن فاتورة ١٠٧",
      new("payment_in", blue, 250, method: "bank_transfer", reference: "١٠٧"))
    expect("بلو هاربر حولوا ٢٥٠ دينار عن الفاتورة ١٠٧", new("payment_in", blue, 250, "KWD", reference: "١٠٧"))
  }

  /// A bill is ours to pay, and so is an invoice we say we paid.
  @Test func paidBills() {
    expect("bill 4521 paid", new("payment_out", reference: "4521"))
    expect("pay bill 4521", new("payment_out", reference: "4521"))
    expect("paid bill 4521", new("payment_out", reference: "4521"))
    expect("mark bill 4521 as paid", new("payment_out", reference: "4521"))
    expect("we paid bill 4521 by cheque", new("payment_out", method: "cheque", reference: "4521"))
    expect("I paid invoice 107", new("payment_out", reference: "107"))
    expect("paid 250 for bill 4521", new("payment_out", "", 250, reference: "4521"))
    expect(
      "we paid 300 kd for bill 4521 by transfer",
      new("payment_out", "", 300, "KWD", method: "bank_transfer", reference: "4521"))
    expect(
      "bill 4521 from Gulf Paper was paid by cheque", new("payment_out", gulf, method: "cheque", reference: "4521"))
    expect("pay bill 4521 from Gulf Paper 120 kd", new("payment_out", gulf, 120, "KWD", reference: "4521"))
    expect("دفعنا فاتورة ٤٥٢١", new("payment_out", reference: "٤٥٢١"))
    expect("ادفع فاتورة ٤٥٢١", new("payment_out", reference: "٤٥٢١"))
    expect("سددنا فاتورة ٤٥٢١ بشيك", new("payment_out", method: "cheque", reference: "٤٥٢١"))
    expect("سدد فاتورة ٤٥٢١ من جلف بيبر ١٢٠ دينار", new("payment_out", gulf, 120, "KWD", reference: "٤٥٢١"))
  }

  /// Not paid, partly paid, asked about, or who paid is not said: the record is shown, nothing is filled in.
  @Test(arguments: [
    ("paid invoice 107", "107"), ("invoice 107 is not paid", "107"), ("invoice 107 hasn't been paid", "107"),
    ("invoice 107 was partially paid", "107"), ("is invoice 107 paid?", "107"), ("invoice 107 paid?", "107"),
    ("if invoice 107 is paid tell me", "107"), ("has invoice 107 been paid", "107"), ("invoice 107 is unpaid", "107"),
    ("invoice 107 was sent", "107"), ("mark invoice 107 as sent", "107"), ("quote 12 was paid", "12"),
    ("bill 4521 was paid twice", "4521"), ("invoice 107 was paid on 12 March", "107"),
    ("الفاتورة ١٠٧ ما اندفعت", "١٠٧"), ("الفاتورة ١٠٧ اندفعت نصها", "١٠٧"), ("الفاتورة ١٠٧ اندفعت ولا لا", "١٠٧"),
    ("هل اندفعت الفاتورة ١٠٧", "١٠٧"), ("دفعت فاتورة ١٠٧", "١٠٧"), ("الفاتورة ١٠٧ متأخرة", "١٠٧"),
  ])
  func notPaidPapers(_ text: String, _ number: String) { expect(text, .find(number)) }

  @Test func paidPapersAreNotGuessed() {
    expect("don't mark invoice 107 as paid", .ask)
    expect("INV-0107 was paid", .ask)
    expect("فاتورة جلف بيبر ٤٥٢١ اندفعت", .ask)
    // What was repaired is no record's number.
    expect("received 300 from Sandline for iphone15 repair", new("payment_in", sandline, 300, nil, "repair"))
    expect("paid 300 kd for the trade licence", new("expense", "", 300, "KWD", "trade licence"))
  }

  // MARK: A client on the phone

  @Test(arguments: [
    ("what did Blue Harbour pay last", "Blue Harbour Cafe"), ("when did Blue Harbour last pay", "Blue Harbour Cafe"),
    ("last payment from Blue Harbour", "Blue Harbour Cafe"), ("Blue Harbour's last payment", "Blue Harbour Cafe"),
    ("when was Sandline's last payment", "Sandline Interiors"), ("when did sandline last pay", "Sandline Interiors"),
    ("اخر دفعة من بلو هاربر", "Blue Harbour Cafe"), ("متى اخر مرة دفع ساندلاين", "Sandline Interiors"),
    ("شنو اخر دفعة لساندلاين", "Sandline Interiors"),
    ("send Blue Harbour their statement", "Blue Harbour Cafe"), ("send Sandline a statement", "Sandline Interiors"),
    ("email Blue Harbour their statement of account", "Blue Harbour Cafe"),
    ("whatsapp Sandline their statement", "Sandline Interiors"),
    ("ارسل كشف حساب مقهى الميناء", "Blue Harbour Cafe"), ("ارسل كشف حساب لبلو هاربر", "Blue Harbour Cafe"),
    ("دز كشف حساب ساندلاين واتساب", "Sandline Interiors"), ("طرش لبلو هاربر كشف الحساب", "Blue Harbour Cafe"),
    ("statement for Blue Harbour", "Blue Harbour Cafe"), ("كشف حساب مقهى الميناء", "Blue Harbour Cafe"),
    ("what does Blue Harbour owe", "Blue Harbour Cafe"), ("did Blue Harbour pay", "Blue Harbour Cafe"),
    ("when did we last pay Gulf Paper", "Gulf Paper Supplies"),
    ("what was our last payment to Gulf Paper", "Gulf Paper Supplies"),
    ("show the statement of Sandline", "Sandline Interiors"), ("ابي كشف حساب بلو هاربر", "Blue Harbour Cafe"),
  ])
  func clientOnThePhone(_ text: String, _ name: String) { expect(text, .balance(name: name)) }

  @Test func clientOnThePhoneOthers() {
    expect("what invoices are open for Sandline", .find("Sandline Interiors"))
    expect("call Blue Harbour", .find("Blue Harbour Cafe"))
    expect("how much was the last invoice to blue harbour", .find("Blue Harbour Cafe"))
    expect("Sandline's last invoice", .find("Sandline Interiors"))
    // Whose is not said, or it is the bank's.
    for text in ["send a statement", "statement", "bank statement", "last payment", "كشف حساب", "اخر دفعة"] {
      expect(text, .ask)
    }
  }

  // MARK: Someone new, and what the assistant can do

  @Test(arguments: [
    "how do I start", "where do I begin", "where do I start", "set up my company", "what is left to set up",
    "how do I get started", "getting started", "get started", "help me start", "let's start",
    "كيف ابدأ", "من وين ابدأ", "شلون ابدأ", "خلنا نبدأ", "شنو باقي على التجهيز",
  ])
  func firstSteps(_ text: String) { expect(text, .next) }

  @Test(arguments: [
    "help", "Help!", "what can you do", "What can you do?", "hi, what can you do?", "help me", "i need help",
    "can you help me", "what can I ask you", "ساعدني", "شنو تقدر تسوي", "شنو تقدر تسوي؟", "ابي مساعدة",
    "مرحبا شنو تقدر تسوي",
  ])
  func help(_ text: String) { expect(text, .help) }

  /// Help with something is that thing, or a question.
  @Test func helpWithSomething() {
    expect("help me make an invoice", new("invoice"))
    expect("help me write an email to my supplier", .ask)
    expect("what can you do with invoices", .ask)
    expect("what can i do with this app", .ask)
    expect("ساعدني اسوي فاتورة", .ask)
    expect("شنو تقدر تسوي بالفواتير", .ask)
    // "Never", as much as "start".
    expect("ابدا", .ask)
  }

  // MARK: What is on the screen

  /// "This", "it", "them": never a name. The command comes with no name, and the app fills it from the page.
  @Test func pointing() {
    expect("send it", .record("", .send))
    expect("send this invoice", .record("", .send))
    expect("send this quote", .record("", .send))
    expect("email it", .record("", .send))
    expect("send them the invoice", .record("", .send))
    expect("send her the quote", .record("", .send))
    expect("send it on whatsapp", .record("", .whatsapp))
    expect("whatsapp this invoice", .record("", .whatsapp))
    expect("ارسلها", .record("", .send))
    expect("ارسل هالفاتورة", .record("", .send))
    expect("طرشها بالايميل", .record("", .send))
    expect("دز له عرض سعر", .record("", .send))
    expect("دزها واتساب", .record("", .whatsapp))
    expect("remind them", .record("", .remind))
    expect("remind him", .record("", .remind))
    expect("remind this client", .record("", .remind))
    expect("remind those clients", .record("", .remind))
    expect("send them a reminder", .record("", .remind))
    expect("ذكرهم", .record("", .remind))
    expect("ذكره بالدفع", .record("", .remind))
    expect("ذكرهم بالفاتورة", .record("", .remind))
    expect("delete it", .record("", .delete))
    expect("delete this invoice", .record("", .delete))
    // Who it goes to is said: the page says what.
    expect("send it to Sandline", .record("Sandline", .send))
    expect("send this to Blue Harbour", .record("Blue Harbour", .send))
    expect("ارسلها لساندلاين", .record("ساندلاين", .send))
    expect("دز هالفاتورة لبلو هاربر", .record("بلو هاربر", .send))
    expect("email them invoice 107", .record("107", .send))
  }

  @Test(arguments: [
    "what do they owe", "what does this client owe", "how much do they owe us", "how much does he owe",
    "their balance", "what's their balance", "did they pay", "send them their statement",
    "كم عليه", "كم عليهم", "كم باقي عليهم", "كم باقي عليه", "شنو عليهم", "هالعميل كم عليه", "دفعوا ولا لا",
    "ارسل لهم كشف حساب",
  ])
  func pointingAtAClient(_ text: String) { expect(text, .balance(name: "")) }

  @Test func pointingNewRecords() {
    expect("new invoice for them", new("invoice"))
    expect("new invoice for this client", new("invoice"))
    expect("new quote for him", new("quote"))
    expect("record a payment for this", new("payment_in"))
    expect("record a payment for this invoice", new("payment_in"))
    expect("pay this bill", new("payment_out"))
    expect("pay this", new("payment_out"))
    expect("pay it by cheque", new("payment_out", method: "cheque"))
    expect("pay them 200", new("payment_out", "", 200))
    expect("pay this supplier 200", new("payment_out", "", 200))
    expect("they paid 250 kd by knet", new("payment_in", "", 250, "KWD", method: "knet"))
    expect("he paid 100 cash", new("payment_in", "", 100, method: "cash"))
    expect("they paid", new("payment_in"))
    expect("سجل دفعة لهذي الفاتورة", new("payment_in"))
    expect("سجل دفعة لهم ٣٠٠ دينار", new("payment_in", "", 300, "KWD"))
    expect("سويلهم فاتورة", new("invoice"))
    expect("سوي لهم فاتورة ب ٢٠٠", new("invoice", "", 200))
    expect("سوي له فاتورة ب ٥٠ دينار", new("invoice", "", 50, "KWD"))
    expect("ادفعها", new("payment_out"))
    expect("ادفعها كاش", new("payment_out", method: "cash"))
    expect("ادفع هالفاتورة", new("payment_out"))
    expect("ادفع لهم ٢٠٠ دينار", new("payment_out", "", 200, "KWD"))
    expect("دفعوا ٢٥٠ دينار", new("payment_in", "", 250, "KWD"))
    expect("حولوا ٥٠٠", new("payment_in", "", 500))
    // The paper on the screen was paid.
    expect("it was paid", new("payment_in"))
    expect("this invoice was paid by transfer", new("payment_in", method: "bank_transfer"))
    expect("this bill was paid by cheque", new("payment_out", method: "cheque"))
    expect("mark it as paid", new("payment_in"))
    expect("it has been paid in full 250 kd", new("payment_in", "", 250, "KWD"))
    expect("هالفاتورة اندفعت", new("payment_in"))
    expect("هذي الفاتورة مدفوعة", new("payment_in"))
    expect("سجلها مدفوعة", new("payment_in"))
  }

  /// A name said with a pointing word in it is still the name, and pointing alone asks for nothing.
  @Test func pointingIsNotGuessed() {
    expect("new invoice for This And That Trading 50 kd", new("invoice", "This And That Trading", 50, "KWD"))
    expect("make an invoice and send it to Blue Harbour", new("invoice", blue))
    expect("pay this month's rent 300 kd", new("expense", "", 300, "KWD", "month's rent"))
    for text in [
      "this is wrong", "what is this", "is this right", "this is a test", "show them", "call him", "what did they buy",
      "it was not paid", "it was paid?", "is it paid", "it was paid for by the company", "he paid the rent",
      "I paid it", "هذا غلط", "شنو هذا", "حول هالمبلغ", "لا تدفعها", "اندفعت",
    ] {
      expect(text, .ask)
    }
  }

  @Test func pointingWords() {
    for text in [
      "send it", "send this invoice", "what do they owe", "pay this bill", "new invoice for them", "remind him",
      "that one", "ارسلها", "ذكرهم", "ادفعها", "سجل دفعة لهذي الفاتورة", "هالفاتورة اندفعت", "كم عليه", "سويلهم فاتورة",
      "دفعوا ٢٥٠ دينار", "هذي الفاتورة",
    ] {
      #expect(AssistantParser.points(text), "\(text)")
    }
    for text in [
      "send invoice 107", "sales this month", "this month", "مبيعات هالشهر", "هذا الشهر", "new invoice for Sandline",
      "what should I do", "اضافة عميل", "دورة تدريبية", "pay salaries", "",
    ] {
      #expect(!AssistantParser.points(text), "\(text)")
    }
  }

  // MARK: Papers that expire

  @Test(arguments: [
    ("when does the trade licence expire", "trade licence"), ("is the trade licence expired", "trade licence"),
    ("which residencies expire this month", "residencies"), ("whose residency expires this month", "residency"),
    ("what is expiring", ""), ("what expires this week", ""), ("anything expiring soon", ""),
    ("which papers expire next month", ""), ("which documents need renewal", ""), ("what needs renewing", ""),
    ("expiring documents", ""), ("documents expiring this month", ""), ("what expires within 30 days", ""),
    ("any licences expiring in 60 days", "licences"), ("whose passport is expiring", "passport"),
    ("Sami's residency", "Sami residency"), ("when does Sami's residency expire", "Sami residency"),
    ("does Sami have a residency", "Sami residency"), ("Sami's passport", "Sami passport"),
    ("civil id expiry for Sami", "civil id Sami"), ("renew the licence", "licence"),
    ("renew Sami's residency", "Sami residency"), ("renew the car insurance", "car insurance"),
    ("when is the car insurance due for renewal", "car insurance"),
    ("when does the lease contract expire", "lease contract"), ("when does my passport expire", "passport"),
    ("when does Ahmed's passport expire", "Ahmed passport"), ("passport of Ahmed expires when", "passport Ahmed"),
    ("when does the contract with Sandline expire", "contract Sandline"),
    ("متى تنتهي الرخصة", "الرخصة"), ("شنو بينتهي هالشهر", ""), ("شنو منتهي", ""), ("شنو الاوراق اللي بتنتهي", ""),
    ("اقامة سامي متى تنتهي", "اقامة سامي"), ("اقامة سامي", "اقامة سامي"), ("جواز سامي", "جواز سامي"),
    ("متى ينتهي جواز سامي", "جواز سامي"), ("اقامة احمد متى تنتهي", "اقامة احمد"),
    ("متى ينتهي عقد سامي", "عقد سامي"), ("البطاقة المدنية مال سامي متى تنتهي", "البطاقة المدنية سامي"),
    ("منو اقامته بتنتهي هالشهر", "اقامته"), ("منو جوازه بينتهي", "جوازه"),
    ("اقامات الموظفين اللي بتنتهي هالشهر", "اقامات"), ("الرخص اللي بتنتهي خلال ٦٠ يوم", "الرخص"),
    ("شنو الرخص اللي بتنتهي", "الرخص"), ("متى تجديد الرخصة التجارية", "الرخصة التجارية"),
    ("تجديد الرخصة", "الرخصة"), ("اجدد الرخصة", "الرخصة"), ("جدد اقامة سامي", "اقامة سامي"),
    ("ابي اجدد دفتر السيارة", "دفتر السيارة"), ("متى ينتهي تأمين السيارة", "تأمين السيارة"),
    ("متى تخلص اقامة سامي", "اقامة سامي"), ("اقامة سامي خلصت", "اقامة سامي"), ("في شي بينتهي", ""),
    ("شنو لازم اجدد", ""), ("الاوراق المنتهية", ""), ("عقد الايجار متى ينتهي", "عقد الايجار"),
    ("متى تنتهي الاقامات", "الاقامات"), ("what should I renew this month", ""), ("what do I have to renew", ""),
    ("is anything about to expire", ""), ("do we have any expired documents", ""),
    ("which cars need insurance renewal", "cars insurance"), ("vehicle registration expiry", "vehicle registration"),
    ("remind me when the trade licence expires", "trade licence"),
  ])
  func papers(_ text: String, _ words: String) { expect(text, .papers(words)) }

  /// How or where it is renewed is explained; what it cost is an expense; another record has its own page.
  @Test func papersAreNotGuessed() {
    for text in [
      "how do I renew the licence", "كم رسوم تجديد الرخصة", "شنو المطلوب لتجديد الرخصة", "وين اقدر اجدد الرخصة",
      "when does the offer expire", "when does the warranty expire", "insurance for Blue Harbour",
      "write a contract for Sami", "passport", "licence fees 300 kd", "رسوم الرخصة ٣٠٠ دينار", "when is the rent due",
      "send Sami his passport", "upload Sami's passport", "new contract for Sami", "جددنا الرخصة", "شنو خلص",
      "شنو خلص من المخزن", "متى يخلص الدوام", "تأمين السيارات",
    ] {
      expect(text, .ask)
    }
    expect("open expiring documents", .open(page: "/compliance/documents"))
    expect("expired quotes", .open(page: "/quotes?status=expired"))
    expect("when does invoice 107 expire", .find("107"))
    expect("متى ينتهي عرض السعر ١٢", .find("١٢"))
    expect("paid 100 kd for licence renewal", new("expense", "", 100, "KWD", "licence renewal"))
    expect("new expense passport renewal 30 kd", new("expense", "", 30, "KWD", "passport renewal"))
    expect("دفعت ٣٠٠ دينار تجديد الرخصة التجارية", new("expense", "", 300, "KWD", "تجديد الرخصة التجارية"))
    expect("remind me to renew the licence tomorrow", new("task", "", nil, nil, "renew the licence", due: "2026-12-25"))
    expect("set a reminder to renew the trade licence", new("task", "", nil, nil, "renew the trade licence"))
    // Pay is not a paper.
    expect("how much is Sami's salary", .find("Sami Example"))
  }

  /// Which papers the words of `.papers` mean.
  @Test func papersFit() {
    func fits(_ said: String, _ type: String, _ names: [String]) -> Bool {
      AssistantPapers.fits(said, type: type, names: names)
    }
    let sami = ["Residency", "Sami Example", "سامي مثال"]
    #expect(fits("", "passport", ["Passport"]))
    #expect(fits("trade licence", "commercial_licence", ["Commercial licence"]))
    #expect(!fits("trade licence", "municipality_licence", ["Municipality licence"]))
    #expect(!fits("trade licence", "residency", sami))
    #expect(fits("licence", "fire_licence", ["Fire licence"]))
    #expect(fits("الرخصة", "commercial_licence", ["Commercial licence"]))
    #expect(fits("الرخص", "municipality_licence", ["Municipality licence"]))
    #expect(!fits("الرخصة", "residency", sami))
    #expect(fits("الرخصة التجارية", "commercial_licence", ["Commercial licence"]))
    #expect(!fits("الرخصة التجارية", "fire_licence", ["Fire licence"]))
    #expect(fits("Sami residency", "residency", sami))
    #expect(fits("residencies", "residency", sami))
    #expect(!fits("Sami residency", "passport", ["Passport", "Sami Example"]))
    #expect(!fits("Sami residency", "residency", ["Residency", "Omar Sample"]))
    // The name as it is written in the other language.
    #expect(fits("اقامة سامي", "residency", ["Residency", "Sami Example"]))
    #expect(!fits("اقامة سامي", "residency", ["Residency", "Omar Sample"]))
    #expect(fits("اقامته", "residency", sami))
    #expect(fits("جوازه", "passport", ["Passport", "Sami Example"]))
    #expect(fits("Sami", "passport", ["Passport", "Sami Example"]))
    #expect(!fits("Sami", "commercial_licence", ["Commercial licence"]))
    #expect(fits("passport Ahmed", "passport", ["Passport", "Ahmed Sample"]))
    #expect(!fits("Ahmed passport", "passport", ["Passport", "Sami Example"]))
    #expect(fits("البطاقة المدنية سامي", "civil_id", ["Civil ID", "Sami Example"]))
    #expect(fits("car insurance", "vehicle_insurance", ["Vehicle insurance", "White Van 12345"]))
    #expect(!fits("car insurance", "health_insurance", ["Health insurance", "Sami Example"]))
    #expect(fits("insurance", "health_insurance", ["Health insurance", "Sami Example"]))
    #expect(fits("cars insurance", "vehicle_insurance", ["Vehicle insurance", "White Van 12345"]))
    #expect(!fits("cars insurance", "vehicle_registration", ["Vehicle registration", "White Van 12345"]))
    #expect(fits("تأمين السيارة", "vehicle_insurance", ["Vehicle insurance"]))
    #expect(fits("دفتر السيارة", "vehicle_registration", ["Vehicle registration"]))
    #expect(fits("lease contract", "lease_contract", ["Lease contract", "Office in Salmiya"]))
    #expect(!fits("lease contract", "employment_contract", ["Employment contract", "Sami Example"]))
    #expect(fits("contract Sandline", "client_contract", ["Client contract", "Sandline Interiors"]))
    #expect(!fits("contract Sandline", "client_contract", ["Client contract", "Blue Harbour Cafe"]))
    // A paper kept as an other document, called by its own title.
    #expect(fits("licence", "other", ["Shop licence"]))
    #expect(!fits("licence", "other", ["Health card"]))
  }

  // MARK: An answer to the assistant

  @Test(arguments: [
    ("yes", AssistantControl.yes), ("Yes.", .yes), ("yes please", .yes), ("yeah", .yes), ("ok yes", .yes), ("ok", .yes),
    ("open it", .yes), ("do it", .yes), ("نعم", .yes), ("ايه", .yes), ("اي نعم", .yes), ("يلا", .yes), ("سوها", .yes),
    ("تمام", .yes), ("طيب", .yes),
    ("no", .no), ("no thanks", .no), ("nope", .no), ("cancel", .no), ("never mind", .no), ("لا", .no),
    ("لا شكرا", .no),
    ("the first one", .choose(1)), ("the second one", .choose(2)), ("the third one", .choose(3)), ("third", .choose(3)),
    ("the first", .choose(1)), ("number 2", .choose(2)), ("number two", .choose(2)), ("option two", .choose(2)),
    ("الأول", .choose(1)), ("الثاني", .choose(2)), ("الثانية", .choose(2)), ("ثاني واحد", .choose(2)),
    ("رقم ٣", .choose(3)), ("رقم واحد", .choose(1)), ("الخيار الاول", .choose(1)), ("one", .choose(1)),
    ("two", .choose(2)), ("واحد", .choose(1)), ("اثنين", .choose(2)), ("first", .choose(1)),
    ("number one please", .choose(1)),
    ("next", .next), ("next one", .next), ("next please", .next), ("continue", .next), ("go on", .next),
    ("التالي", .next),
    ("later", .later), ("skip", .later), ("skip this one", .later), ("not now", .later), ("بعدين", .later),
    ("مو الحين", .later),
    ("back", .back), ("go back", .back), ("go back please", .back), ("ارجع", .back),
    ("repeat", .repeat), ("say that again", .repeat), ("again", .repeat), ("pardon", .repeat), ("عيد", .repeat),
    ("كرر", .repeat), ("مرة ثانية", .repeat),
    ("stop", .stop), ("stop talking", .stop), ("enough", .stop), ("hey maham stop", .stop), ("وقف", .stop),
    ("بس", .stop), ("خلاص", .stop),
  ])
  func controls(_ text: String, _ control: AssistantControl) { expect(text, .control(control)) }

  /// Only the whole sentence: with anything else, it is what it was.
  @Test func controlsAreWholeSentences() {
    for text in [
      "next invoice", "yes send it", "no don't", "back to invoices", "stop the recurring invoice", "first invoice",
      "the first invoice", "next week", "later today", "later this week", "no invoice for Sandline yet",
      "first invoice of the month", "back up my data", "stop sending reminders to Sandline",
      "repeat the last invoice for Blue Harbour", "اي ارسلها", "الاول من الشهر", "وقف التذكيرات",
      "كرر فاتورة بلو هاربر",
      "ارجع للفواتير", "بعدين اذكرك", "ok thanks", "the last one", "none", "both", "all of them", "go", "what", "never",
      "start over", "it", "this", "them", "هذي", "كلهم", "شكرا",
    ] {
      expect(text, .ask)
    }
    expect("next steps", .next)
    // A bare number is still looked for.
    expect("1", .find("1"))
    expect("number 107", .find("107"))
    expect("رقم ١٠٧", .find("١٠٧"))
    expect("ok send invoice 107", .record("107", .send))
    // Someone called just that is looked for.
    let more = [AssistantName(id: "x1", kind: .customer, names: ["Next"])]
    #expect(AssistantParser.parse("next", names: names + more, today: today) != .control(.next))
  }

  /// Nothing is saved by the assistant, so nothing is taken back: the app says so in words.
  @Test func undo() {
    for text in ["undo", "undo that", "Undo.", "تراجع"] {
      expect(text, .ask)
      #expect(AssistantParser.undoes(text), "\(text)")
    }
    #expect(!AssistantParser.undoes("undo the last payment from Sandline"))
    #expect(!AssistantParser.undoes("ارجع"))
  }

  // MARK: The month's figures

  @Test(arguments: [
    ("profit this month", AssistantFigure.profit), ("how much profit did we make", .profit),
    ("what's our profit", .profit), ("what is my profit this month", .profit), ("net profit", .profit),
    ("net profit this month", .profit), ("كم الربح هذا الشهر", .profit), ("كم الربح", .profit),
    ("كم ربحنا هالشهر", .profit), ("الارباح هالشهر", .profit), ("صافي الربح", .profit),
    ("how much did we spend this month", .spent), ("how much did we spend", .spent), ("total expenses", .spent),
    ("total expenses this month", .spent), ("what are our expenses this month", .spent),
    ("كم صرفنا هذا الشهر", .spent), ("كم صرفنا", .spent), ("كم المصاريف", .spent), ("كم المصاريف هالشهر", .spent),
    ("شكثر صرفنا هالشهر", .spent), ("are we making a profit", .profit), ("did we make a profit this month", .profit),
  ])
  func monthFigures(_ text: String, _ figure: AssistantFigure) { expect(text, .figure(figure)) }

  /// Another month is on the page; a part of it, or a question about it, is not this figure.
  @Test func monthFiguresAreNotGuessed() {
    expect("how much profit last month", .open(page: "/reports/profit-and-loss"))
    expect("كم ربحنا السنة اللي فاتت", .open(page: "/reports/profit-and-loss"))
    expect("profit and loss", .open(page: "/reports/profit-and-loss"))
    expect("show me the profit", .open(page: "/reports/profit-and-loss"))
    expect("how much did we spend last month", .open(page: "/expenses"))
    expect("how many expenses this month", .open(page: "/expenses"))
    expect("expenses", .open(page: "/expenses"))
    expect("how much profit did we make on invoice 107", .find("107"))
    expect("صرفنا ٣٠ دينار قهوة", new("expense", "", 30, "KWD", "قهوة"))
    for text in [
      "what is profit", "profit margin", "how much did we spend on fuel", "how much did Sandline spend",
      "how much have we spent with Gulf Paper", "كم ربحنا من ساندلاين", "كم صرفنا على البنزين", "كم صرف ساندلاين",
      "how much VAT do I owe", "should i add vat to my invoice", "how much tax do we pay", "close the month",
      "month end", "اقفال الشهر", "export the trial balance", "send the reports to my accountant",
    ] {
      expect(text, .ask)
    }
    // Pay is told by the app, to those who may see it.
    expect("pay salaries", .open(page: "/payroll"))
    expect("how much is payroll this month", .open(page: "/payroll"))
  }

  @Test(arguments: [
    ("vat return", "/vat"), ("vat", "/vat"), ("open vat", "/vat"), ("open vat returns", "/vat"),
    ("ضريبة القيمة المضافة", "/vat"), ("year end", "/year-end"), ("open year end", "/year-end"),
    ("year-end close", "/year-end"), ("اقفال السنة", "/year-end"), ("افتح اقفال السنة", "/year-end"),
    ("auditor pack", "/reports/auditor-pack"), ("show the auditor pack", "/reports/auditor-pack"),
    ("ملف المدقق", "/reports/auditor-pack"), ("bank reconciliation", "/banking"),
    ("open bank reconciliation", "/banking"), ("تسوية البنك", "/banking"),
    ("low stock", "/products?filter=low"), ("what is low on stock", "/products?filter=low"),
    ("what needs reordering", "/products?filter=low"), ("what's running low", "/products?filter=low"),
    ("which items are running low", "/products?filter=low"), ("what do we need to reorder", "/products?filter=low"),
    ("stock is low", "/products?filter=low"), ("شنو ناقص بالمخزن", "/products?filter=low"),
    ("شنو النواقص", "/products?filter=low"), ("ورني نواقص المخزون", "/products?filter=low"),
    ("شنو الاصناف الناقصة", "/products?filter=low"), ("المخزون ناقص", "/products?filter=low"),
    ("what is waiting for my approval", "/approvals"), ("what needs my approval", "/approvals"),
    ("anything waiting for me to approve", "/approvals"), ("what's waiting for approval", "/approvals"),
    ("شنو ينتظر موافقتي", "/approvals"), ("شنو يحتاج موافقتي", "/approvals"), ("في شي ينتظر موافقتي", "/approvals"),
    ("شنو ينتظر الموافقة", "/approvals"), ("pending approvals", "/approvals"),
    ("low stock items", "/products?filter=low"), ("show low stock products", "/products?filter=low"),
    ("is anything low on stock", "/products?filter=low"), ("المخزون الناقص", "/products?filter=low"),
    ("anything overdue", "/invoices?status=overdue"),
  ])
  func monthEndPages(_ text: String, _ page: String) { expect(text, .open(page: page)) }

  // MARK: Beyond the new forms

  /// Converting is done by the person on the quote's own page: the quote is found by its number or client.
  @Test func converting() {
    expect("convert quote 12 to an invoice", .record("12", .convert))
    expect("make an invoice from quote 12", .record("12", .convert))
    expect("create an invoice from quote 12", .record("12", .convert))
    expect("turn quote 12 into an invoice", .record("12", .convert))
    expect("convert quote Q-0012 to an invoice", .record("Q-0012", .convert))
    expect("turn the quote for Sandline into an invoice", .record("Sandline", .convert))
    expect("create invoice from Sandline's quote", .record("Sandline", .convert))
    expect("make an invoice from quote 12 for Sandline", .record("12", .convert))
    expect("حول عرض السعر ١٢ الى فاتورة", .record("١٢", .convert))
    expect("حول عرض السعر ١٢ لفاتورة", .record("١٢", .convert))
    expect("سوي فاتورة من عرض السعر ١٢", .record("١٢", .convert))
    expect("حول عرض ساندلاين الى فاتورة", .record("ساندلاين", .convert))
    // The quote on the screen, or the one to be asked for.
    expect("حول عرض السعر الى فاتورة", .record("", .convert))
    expect("convert this quote to an invoice", .record("", .convert))
    expect("convert it to an invoice", .record("", .convert))
    expect("make an invoice from the quote", .record("", .convert))
    expect("حول هالعرض الى فاتورة", .record("", .convert))
    expect("حولها لفاتورة", .record("", .convert))
    expect("حولها فاتورة", .record("", .convert))
    expect("turn it into an invoice", .record("", .convert))
    // Into what is chosen on the quote's page.
    expect("convert quote 12", .record("12", .convert))
    expect("convert quote 12 for Sandline", .record("12", .convert))
    expect("convert Sandline's quote", .record("Sandline", .convert))
    expect("convert the quote", .record("", .convert))
    expect("حول العرض ١٢", .record("١٢", .convert))
    expect("حول العرض", .record("", .convert))
  }

  @Test func convertingIsNotGuessed() {
    expect("convert invoice 12 to a quote", .find("12"))
    expect("convert quote 12 to a sales order", .find("12"))
    expect("make a quote from invoice 107", .find("107"))
    expect("duplicate quote 12", .find("12"))
    expect("convert 500 usd to kd", .ask)
    expect("حول دولار الى دينار", .ask)
    expect("حول ٥٠٠", new("expense", "", 500))
    for text in ["change the invoice", "change it", "change the quote", "switch to arabic", "غير الفاتورة", "غير العرض"] {
      expect(text, .ask)
    }
    expect("change quote 12", .find("12"))
    expect("حول ٥٠٠ دينار لجلف بيبر", new("payment_out", gulf, 500, "KWD"))
    expect("make an invoice for Sandline from yesterday", new("invoice", sandline))
    for text in ["deposit the cheque from Sandline", "approve it", "order more paper"] { expect(text, .ask) }
    expect(
      "record leave for Sami",
      .create(AssistantDraft(kind: "leave", name: "Sami Example", staff: AssistantStaffDraft())))
  }

  /// How many of an item there are: the item is shown.
  @Test(arguments: [
    ("how many chairs do we have", "chairs"), ("how many chairs are left", "chairs"),
    ("how many chairs do we have in stock", "chairs"), ("how many printers in stock", "printers"),
    ("how many a4 paper boxes do we have", "a4 paper boxes"), ("how many laptops are left", "laptops"),
    ("كم كرسي عندنا", "كرسي"), ("كم كرسي عندنا بالمخزن", "كرسي"), ("كم عندنا من الورق", "الورق"),
    ("كم طابعة بالمخزن", "طابعة"), ("كم باقي من الورق", "الورق"), ("كم لابتوب باقي عندنا", "لابتوب"),
  ])
  func onHand(_ text: String, _ item: String) { expect(text, .find(item)) }

  @Test func onHandIsNotGuessed() {
    expect("how many invoices do we have", .open(page: "/invoices"))
    expect("how many clients do we have", .open(page: "/clients"))
    expect("how many invoices did we send", .open(page: "/invoices"))
    expect("كم عندنا فلوس", .figure(.cash))
    for text in [
      "how many days do we have left", "how many people do we have", "how many do we have", "do we have enough paper",
      "شكثر باقي على الفجر", "كم مكافأة نهاية الخدمة",
    ] {
      expect(text, .ask)
    }
  }

  // MARK: A bill or a receipt in front of the camera

  /// Its form opens with what was said; the person adds the picture there.
  @Test func scanning() {
    expect("scan a bill", new("bill"))
    expect("scan this bill", new("bill"))
    expect("take a picture of the bill", new("bill"))
    expect("can you scan a bill", new("bill"))
    expect("scan a bill from Gulf Paper 120 KD", new("bill", gulf, 120, "KWD"))
    expect("take a photo of the invoice from Desert Logistics", new("bill", "Desert Logistics"))
    expect("scan a receipt", new("expense"))
    expect("scan the receipt", new("expense"))
    expect("take a photo of a receipt", new("expense"))
    expect("snap a receipt", new("expense"))
    expect("i want to scan a receipt", new("expense"))
    expect("photograph this receipt 5 kd fuel", new("expense", "", 5, "KWD", "fuel"))
    expect("take a photo of the receipt for lunch 4.500 kd", new("expense", "", 4.5, "KWD", "lunch"))
    expect("صور فاتورة", new("bill"))
    expect("صور الفاتورة", new("bill"))
    expect("اخذ صورة فاتورة", new("bill"))
    expect("صور فاتورة جلف بيبر ١٢٠ دينار", new("bill", gulf, 120, "KWD"))
    expect("صور الرسيت", new("expense"))
    expect("صور ايصال البنزين ٥ دينار", new("expense", "", 5, "KWD", "البنزين"))
    expect("صور ايصال الغدا ٤ دنانير ونص", new("expense", "", 4.5, "KWD", "الغدا"))
    expect("new bill from Gulf Paper 120 KD", new("bill", gulf, 120, "KWD"))
    for text in ["scan a bill", "take a photo of a receipt", "صور فاتورة", "scan this bill"] {
      #expect(AssistantParser.scans(text), "\(text)")
    }
    for text in ["new bill from Gulf Paper 120 KD", "scan", "show bills", "صور"] {
      #expect(!AssistantParser.scans(text), "\(text)")
    }
  }

  @Test func scanningIsNotGuessed() {
    expect("scan invoice 107", .find("107"))
    for text in [
      "scan", "scan bills", "scan the document", "scan my passport", "scan a quote", "take a photo", "scan this",
      "scan and send", "photo of the bill", "upload a bill", "attach the receipt", "صور", "صور المنتجات", "صور عرض سعر",
      "صور وارسل", "صورة الفاتورة",
    ] {
      expect(text, .ask)
    }
    // One thing at a time: what comes after is left for the person.
    #expect(AssistantParser.read("scan a bill and pay it", names: names, today: today) == (new("bill"), true))
    #expect(AssistantParser.read("صور الفاتورة وادفعها", names: names, today: today) == (new("bill"), true))
    expect("scan a bill for paper and ink 20 kd", new("bill", "", 20, "KWD", "paper and ink"))
    expect("scan receipt 12 kd taxi", new("expense", "", 12, "KWD", "taxi"))
    expect("صور ايصال تاكسي ١٢ دينار", new("expense", "", 12, "KWD", "تاكسي"))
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
    // Hundreds are called "First…" and "New…": an answer is still an answer, and "it" is nobody.
    #expect(parse("the first one") == .control(.choose(1)))
    #expect(parse("first") == .control(.choose(1)))
    #expect(parse("send it") == .record("", .send))
    #expect(parse("what do they owe") == .balance(name: ""))
    #expect(parse("invoice 107 was paid by transfer") == new("payment_in", method: "bank_transfer", reference: "107"))
    #expect(parse("send Sandline their statement") == .balance(name: "Sandline Interiors"))
  }
}
