import Foundation

/// Reads what was said or typed to the assistant, in English or Arabic, on
/// the phone: nothing is sent anywhere for it. What it doesn't know is `ask`.
public enum AssistantParser {
  /// One thing the app has: its list, and the form that makes a new one.
  struct Thing {
    let page: String
    let create: String?
    let words: [String]
    /// The words folded, each split into its parts, the longest first.
    let phrases: [[String]]

    init(_ page: String, _ create: String? = nil, _ words: String) {
      self.page = page
      self.create = create
      self.words = words.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
      phrases = self.words.map { SpokenWords.tokens($0).map(SpokenWords.bare) }.sorted { $0.count > $1.count }
    }
  }

  static let things: [Thing] = [
    // The longer names before the words in them ("credit note" before "note").
    Thing("/proformas", "proforma", "proforma invoice, proforma invoices, proforma, proformas, فاتورة مبدئية, فواتير مبدئية, فاتورة أولية"),
    Thing("/recurring", "recurring", "recurring invoice, recurring invoices, recurring, فاتورة متكررة, فواتير متكررة, الفواتير الدورية"),
    Thing(
      "/bills", "bill",
      "bill, bills, vendor bill, supplier bill, supplier invoice, vendor invoice, purchase invoice, فاتورة شراء, فاتورة مورد, فاتورة مشتريات, فواتير الموردين, فواتير المشتريات, فواتير الشراء"),
    Thing("/invoices", "invoice", "invoice, invoices, sales invoice, فاتورة, فواتير, فاتوره بيع, فواتير المبيعات"),
    Thing("/quotes", "quote", "quote, quotes, quotation, quotations, estimate, price offer, عرض سعر, عروض الأسعار, عرض اسعار, تسعيرة"),
    Thing("/sales-orders", "sales_order", "sales order, sales orders, أمر بيع, أوامر البيع, طلب بيع"),
    Thing("/delivery-notes", "delivery_note", "delivery note, delivery notes, سند تسليم, سندات التسليم, إذن تسليم"),
    Thing("/credits", "credit", "credit note, credit notes, إشعار دائن, إشعارات دائنة"),
    Thing("/purchase-orders", "purchase_order", "purchase order, purchase orders, lpo, أمر شراء, أوامر الشراء, طلب شراء"),
    Thing("/vendor-credits", "vendor_credit", "vendor credit, vendor credits, إشعار دائن من المورد"),
    Thing("/cheques?tab=issued", nil, "issued cheques, cheques issued, الشيكات الصادرة"),
    Thing("/cheques", nil, "cheque, cheques, check book, checks, post dated cheques, pdc, شيك, شيكات"),
    Thing(
      "/payments-made", "payment_out",
      "payment made, payments made, vendor payment, supplier payment, payment voucher, سند صرف, سندات الصرف, دفعة لمورد, المدفوعات للموردين"),
    Thing(
      "/payments", "payment_in",
      "payment received, payments received, payment, payments, receipt, receipts, receipt voucher, دفعة, دفعات, سند قبض, سندات القبض, المقبوضات, مدفوعات"),
    Thing("/expenses", "expense", "expense, expenses, مصروف, مصاريف, مصروفات"),
    Thing("/clients", "client", "client, clients, customer, customers, عميل, عملاء, زبون, زبائن"),
    Thing("/vendors", "vendor", "vendor, vendors, supplier, suppliers, مورد, موردين, موردون"),
    Thing("/products?filter=low", nil, "low stock, نواقص المخزون, أصناف ناقصة"),
    Thing("/products", "product", "product, products, item, items, service, صنف, أصناف, منتج, منتجات, خدمة, بضاعة"),
    Thing("/inventory/count", nil, "stock count, جرد, جرد المخزون"),
    Thing("/inventory", nil, "inventory, stock, warehouse, warehouses, المخزون, المخزن, مخازن, مستودع"),
    Thing("/banking", nil, "banking, bank, bank accounts, البنك, البنوك, الحسابات البنكية"),
    Thing("/reports/profit-and-loss", nil, "profit and loss, p l, income statement, profit, الأرباح والخسائر, الأرباح, قائمة الدخل"),
    Thing("/reports/balance-sheet", nil, "balance sheet, الميزانية, الميزانية العمومية, المركز المالي"),
    Thing("/reports/cash-flow", nil, "cash flow, التدفق النقدي, التدفقات النقدية"),
    Thing("/reports/trial-balance", nil, "trial balance, ميزان المراجعة"),
    Thing("/reports/aging", nil, "receivables aging, receivables, aging, أعمار الديون, الذمم المدينة"),
    Thing("/reports/payables", nil, "payables aging, payables, الذمم الدائنة"),
    Thing("/reports", nil, "report, reports, تقارير, تقرير"),
    Thing("/accounts", nil, "chart of accounts, شجرة الحسابات, دليل الحسابات"),
    Thing("/journals", "journal", "manual journal, journal entry, journal, journals, قيد يومية, قيد, قيود"),
    Thing("/assets", "asset", "fixed asset, fixed assets, asset, assets, أصل ثابت, الأصول الثابتة, الأصول"),
    Thing("/payroll/leave", nil, "leave, leaves, annual leave, sick leave, vacation, vacations, إجازة, إجازات"),
    Thing("/payroll/loans", nil, "staff loan, staff loans, loan, loans, سلفة, سلف, قرض, قروض"),
    Thing("/payroll", nil, "payroll, salaries, salary, pay run, pay runs, payslips, رواتب, راتب, الرواتب, مسير الرواتب, معاشات"),
    Thing("/people/letters", "letter", "employee letter, letter, letters, salary certificate, شهادة راتب, خطاب, خطابات, كتاب, كتب الموظفين"),
    Thing("/employees", "employee", "employee, employees, staff, worker, workers, موظف, موظفة, موظفين, الموظفون, عامل, عمال"),
    Thing("/compliance/vehicles", nil, "vehicle, vehicles, car, cars, مركبة, مركبات, سيارة, سيارات"),
    Thing(
      "/compliance/documents", nil,
      "expiring documents, expiring papers, licence, licences, license, licenses, papers, documents, رخصة, رخص, تراخيص, وثائق, مستندات, أوراق"),
    Thing("/compliance", nil, "compliance, deadline, deadlines, موعد, مواعيد, المواعيد النهائية"),
    Thing("/crm", nil, "pipeline, crm, deal, deals, follow ups, صفقة, صفقات, المتابعات"),
    Thing("/approvals", nil, "approval, approvals, approval requests, موافقة, موافقات, طلبات الموافقة"),
    Thing("/files", nil, "file, files, ملف, ملفات"),
    Thing("/notifications", nil, "updates, notifications, تحديثات, إشعارات, تنبيهات"),
    Thing("/settings/team", nil, "team, members, الفريق, فريق العمل"),
    Thing("/settings", nil, "settings, إعدادات, الإعدادات"),
    Thing("tasks", "task", "task, tasks, to do, todo, مهمة, مهام, تاسك"),
  ]

  // MARK: Words

  private static func set(_ words: String) -> Set<String> {
    Set(words.split(separator: ",").map { SearchNormalize.normalize($0.trimmingCharacters(in: .whitespaces)) })
  }

  private static func phrases(_ words: String) -> [[String]] {
    words.split(separator: ",").map { SpokenWords.tokens(String($0)) }.sorted { $0.count > $1.count }
  }

  private static let createVerbs = set(
    "create, make, new, add, start, record, raise, prepare, write, register, enter, draft, generate, انشئ, أنشئ, انشاء, إنشاء, اعمل, سوي, سو, سوّي, اضف, أضف, ضيف, اضافة, إضافة, سجل, سجّل, تسجيل, اكتب, جديد, جديدة, حضر, جهز, أصدر, اصدر")
  private static let showVerbs = set(
    "show, open, go, see, view, list, display, take, bring, افتح, فتح, اعرض, ورني, وريني, شوف, أرني, ارني, روح, اذهب, عطني, اعطني, أعطني, طلع, طالع")
  private static let findVerbs = set("find, search, look, lookup, where, ابحث, دور, دوّر, بحث, وين, أين, اين")
  private static let sendVerbs = set("send, email, mail, ارسل, أرسل, دز, ابعث, طرش")
  private static let deleteVerbs = set("delete, remove, cancel, void, erase, احذف, حذف, امسح, الغ, الغي, ألغِ, إلغاء")
  private static let receivedVerbs = set("received, receive, collected, got, استلمت, استلمنا, وصلني, وصلنا, قبضت, قبضنا, حصلت")
  private static let paidVerbs = set("paid, spent, pay, bought, دفعت, دفعنا, صرفت, صرفنا, اشتريت, ادفع")
  /// Someone else paid, by the verb itself in Arabic.
  private static let theyPaidVerbs = set("دفع, دفعوا, دفعلي, دفعلنا, سدد, سددوا, حول, حولوا, حوللي")
  private static let paidUs = phrases(
    "paid me, paid us, pay me, pays me, دفع لي, دفع لنا, دفعلي, دفعلنا, دفعوا لي, دفعوا لنا, دفعت لي, دفعت لنا, حول لي, حول لنا, حوللي")
  private static let clientWords = set("client, customer, clients, customers, عميل, زبون, عملاء, زبائن")
  /// "What should I do if a client refuses to pay?" asks for advice, not for the day's list.
  private static let conditions = set("if, when, because, about, لو, اذا, إذا, لما, عن")
  /// Asked how something is done, or why: never the thing itself.
  private static let guideStarts = phrases(
    "how do i, how do you, how can i, how to, how should, what does, why, when, can i, can you explain, explain, tell me how, help me understand, do i, does, كيف, كيفية, شلون, ليش, لماذا, شنو معنى, اشرح, هل, متى")
  /// Before a price said without its currency ("at 150").
  private static let priceWords = set(
    "at, worth, amount, price, priced, cost, costing, costs, total, value, بسعر, سعر, بمبلغ, مبلغ, بقيمة, قيمة, ب, السعر, المبلغ, القيمة")
  private static let numberWords = set("number, no, رقم")
  private static let months = set(
    "january, february, march, april, may, june, july, august, september, october, november, december, jan, feb, mar, apr, jun, jul, aug, sep, sept, oct, nov, dec, يناير, فبراير, مارس, ابريل, أبريل, مايو, يونيو, يوليو, اغسطس, أغسطس, سبتمبر, اكتوبر, أكتوبر, نوفمبر, ديسمبر")
  private static let helpStarts = phrases(
    "how do i, how do you, how can i, how to, how should, what is, what are, what does, why, when, can i, can you explain, explain, tell me how, help me understand, is it, do i, does, كيف, كيفية, شلون, ليش, لماذا, ما هو, ما هي, شنو معنى, اشرح, هل, متى")
  private static let filler = set(
    "a, an, the, to, for, from, of, with, by, in, on, at, please, me, my, i, we, our, us, want, need, would, like, can, could, you, it, is, as, all, some, now, just, and, new, amount, total, worth, value, hey, hi, hello, ok, okay, maham, called, named, page, number, no, today, is, are, that, this, let, lets, against, his, her, their, about, up, has, have, had, "
      + "من, الى, إلى, على, عن, في, مع, ب, ل, لي, لنا, لو, سمحت, ابي, أبي, ابغى, أبغى, اريد, أريد, نبي, بمبلغ, مبلغ, بقيمة, قيمة, باسم, اسمه, اسمها, حق, مال, يا, مهام, رقم, كل, جميع, هذا, هذه, الان, الآن, اليوم, صفحة, قائمة, و, حساب, مرحبا, السلام, عليكم")
  /// Around who to remind: "remind late clients to pay" names nobody.
  private static let lateSaid = set(
    "late, overdue, unpaid, clients, client, customers, customer, everyone, them, who, pay, paying, payment, invoice, invoices, their, still, owe, owes, "
      + "المتأخرين, المتاخرين, المتأخر, المتأخرة, متأخر, العملاء, العميل, عملاء, عميل, الزبائن, الزبون, بالدفع, الدفع, بالسداد, السداد, يدفع, يدفعون, الفواتير, الفاتورة, فاتورة, اللي, الذين")
  private static let methods: [(method: String, words: [[String]])] = [
    ("knet", phrases("knet, k net, k-net, كي نت, كينت, الكي نت")),
    ("cash", phrases("cash, in cash, نقدا, نقد, كاش, نقدي")),
    ("cheque", phrases("cheque, check, by cheque, شيك, بشيك")),
    ("bank_transfer", phrases("bank transfer, transfer, wire, تحويل, حوالة, تحويل بنكي")),
    ("wamd", phrases("wamd, ومض")),
    ("card", phrases("credit card, visa, mastercard, فيزا, بطاقة")),
    ("link", phrases("payment link, link, رابط, رابط دفع")),
  ]

  private static let reportSaid = phrases(
    "daily report, report of the day, today s report, todays report, morning report, my day, the day, what s new, whats new, what is new, brief me, briefing, daily brief, good morning, what happened, how are we doing, how is business, how s business, summary, تقرير اليوم, التقرير اليومي, ملخص اليوم, ملخص, صباح الخير, مساء الخير, شنو الجديد, ما الجديد, شنو صار, شنو عندي اليوم, ماذا لدي اليوم, وش عندي اليوم, شنو عندي")
  private static let nextSaid = phrases(
    "what should i do, what do i do, what to do, what can i do, what next, what s next, whats next, next step, next steps, what needs me, what needs attention, needs my attention, do first, guide me, help me start, start my day, what is urgent, what s urgent, anything urgent, شنو اسوي, شنو أسوي, ماذا افعل, ماذا أفعل, وش اسوي, الخطوة التالية, الخطوات التالية, ما التالي, شنو المطلوب, ما المطلوب, شنو الحين, ابدأ يومي, ساعدني ابدأ, ارشدني, شنو المستعجل")
  private static let muchSaid = phrases("how much, how many, what do, what s, whats, what is, total, كم, شكثر, قد ايش, مجموع, اجمالي, إجمالي")
  private static let cashSaid = phrases(
    "cash, in the bank, bank balance, money do we have, money do i have, cash balance, balance, رصيد البنك, الرصيد, رصيد, النقد, بالبنك, في البنك, الكاش, فلوس عندنا, الفلوس")
  private static let owedSaid = phrases(
    "owe us, owe me, owes us, owes me, owed to us, owed to me, who owes, clients owe, customers owe, unpaid invoices total, receivable, لنا عند العملاء, على العملاء, يطلبونا, نطلب, نطلبهم, منو يطلبنا, منو ما دفع, من لم يدفع, المستحقات, ديون العملاء, لنا عند")
  private static let weOweSaid = phrases(
    "we owe, do i owe, i owe, bills to pay, to pay, علينا, للموردين, نطلع حق الموردين, المستحق علينا")
  private static let salesSaid = phrases(
    "sales, sold, sell, revenue, invoiced, turnover, بعنا, مبيعاتنا, المبيعات, مبيعات, الايراد, الإيرادات, دخلنا")
  private static let leaveSaid = phrases(
    "who is off, who s off, whos off, on leave, who is away, off today, من في اجازة, منو باجازة, منو بإجازة, منو في إجازة, المجازين")
  private static let remindSelf = phrases("remind me to, remind me, remember to, ذكرني ان, ذكرني أن, ذكرني, فكرني")
  private static let remindThem = phrases(
    "send a reminder, send reminder, send reminders, payment reminder, remind, chase, تذكير, ارسل تذكير, أرسل تذكير, ذكر, ذكّر, طالب")
  private static let balanceSaid = phrases("balance, owe, owes, owed, statement, رصيد, عليه, عليها, يطلب, باقي على, كشف حساب, كم على, المتبقي")
  private static let whatsappSaid = phrases("whatsapp, whats app, on whatsapp, واتساب, واتس, الواتس, واتس اب")

  private static let states: [(state: String, words: [[String]])] = [
    ("overdue", phrases("overdue, late, past due, متأخر, متأخرة, المتأخرة, المتاخرين, متاخرات, فات موعدها")),
    ("unpaid", phrases("unpaid, not paid, outstanding, open, غير مدفوعة, غير المدفوعة, ما اندفعت, المستحقة, لم تدفع")),
    ("draft", phrases("draft, drafts, مسودة, مسودات, المسودات")),
    ("paid", phrases("paid, مدفوعة, المدفوعة")),
    ("accepted", phrases("accepted, مقبولة, المقبولة")),
    ("expired", phrases("expired, منتهية, المنتهية")),
  ]
  /// The states each list can be opened on.
  private static let listStates: [String: Set<String>] = [
    "/invoices": ["overdue", "unpaid", "draft", "paid"], "/bills": ["overdue", "unpaid", "draft", "paid"],
    "/quotes": ["draft", "accepted", "expired"], "/proformas": ["draft", "accepted", "expired"],
    "/sales-orders": ["draft"], "/purchase-orders": ["draft"], "/credits": ["draft"], "/vendor-credits": ["draft"],
    "/delivery-notes": ["draft"],
  ]

  // MARK: Reading

  /// A sentence as it is worked through: which words have been understood.
  private struct Sentence {
    let raw: [String]
    let words: [String]
    let bare: [String]
    var used: [Bool]

    init(_ text: String) {
      var raw: [String] = []
      var words: [String] = []
      for piece in AssistantNumbers.joinDigits(text).split(whereSeparator: \.isWhitespace) {
        let folded = SpokenWords.tokens(String(piece))
        for (index, token) in folded.enumerated() {
          // A word of several parts ("what's") keeps its spelling on the first.
          raw.append(folded.count == 1 ? Self.clean(piece) : (index == 0 ? Self.clean(piece) : ""))
          words.append(token)
        }
      }
      self.raw = raw
      self.words = words
      bare = words.map(SpokenWords.bare)
      used = [Bool](repeating: false, count: words.count)
    }

    private static func clean(_ piece: Substring) -> String {
      piece.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?؟،؛\"“”'()"))
    }

    /// Where a phrase is said, its words not yet taken.
    func place(of phrase: [String], bare folded: Bool = false, attached: Bool = false) -> Range<Int>? {
      let list = folded ? bare : words
      guard !phrase.isEmpty, phrase.count <= list.count else { return nil }
      for start in 0...(list.count - phrase.count) {
        let range = start..<(start + phrase.count)
        if range.contains(where: { used[$0] }) { continue }
        let same = zip(range, phrase).allSatisfy { index, word in
          list[index] == word
            || (attached && index == start && SpokenWords.variants(words[index]).contains(word))
        }
        if same { return range }
      }
      return nil
    }

    func says(_ phrases: [[String]]) -> Bool { phrases.contains { place(of: $0) != nil } }

    mutating func take(_ range: Range<Int>) { for index in range { used[index] = true } }

    @discardableResult
    mutating func take(first phrases: [[String]]) -> Bool {
      for phrase in phrases {
        if let range = place(of: phrase) {
          take(range)
          return true
        }
      }
      return false
    }

    func has(_ set: Set<String>) -> Bool { words.indices.contains { !used[$0] && set.contains(words[$0]) } }

    mutating func take(_ set: Set<String>) {
      for index in words.indices where !used[index] && set.contains(words[index]) { used[index] = true }
    }

    /// The words left, as they were written.
    var rest: String {
      raw.indices.filter { !used[$0] && !raw[$0].isEmpty }.map { raw[$0] }.joined(separator: " ")
    }

    /// The words left, without those that say nothing at either end.
    func trimmed(_ filler: Set<String>) -> String {
      var indices = raw.indices.filter { !used[$0] && !raw[$0].isEmpty }
      while let last = indices.last, filler.contains(words[last]) { indices.removeLast() }
      while let first = indices.first, filler.contains(words[first]) { indices.removeFirst() }
      return indices.map { raw[$0] }.joined(separator: " ")
    }
  }

  /// What was asked. `names`: the clients, vendors and employees the person may see; `today`: "2026-12-24".
  public static func parse(_ text: String, names: [AssistantName] = [], today: String = ISODates.today())
    -> AssistantCommand
  {
    var said = Sentence(text)
    guard !said.words.isEmpty else { return .ask }
    let help = starts(said, with: helpStarts)

    let guide = starts(said, with: guideStarts)

    // Asked about the day, or what to do.
    if !guide, said.words.count <= 9, !said.has(conditions), said.says(nextSaid) { return .next }
    var asked = said
    if !guide, said.words.count <= 9, asked.take(first: reportSaid), !asked.has(createVerbs) {
      if thing(in: asked, creating: false).map({ $0.thing.page == "/reports" }) ?? true { return .report }
    }
    if help { return .ask }

    // "Remind me to call the bank tomorrow": a task.
    if said.take(first: remindSelf) { return .create(task(&said, today: today)) }

    let deleting = said.has(deleteVerbs)
    let sending = said.has(sendVerbs)
    let onWhatsapp = said.says(whatsappSaid)

    // "Send a reminder to Blue Harbour."
    if !deleting, said.says(remindThem) {
      said.take(first: remindThem)
      drop(&said, verbs: [sendVerbs, showVerbs])
      _ = takeThing(&said, creating: false)
      return .record(said.trimmed(filler.union(lateSaid)), .remind)
    }
    if deleting {
      drop(&said, verbs: [deleteVerbs])
      _ = takeThing(&said, creating: false)
      return .record(said.trimmed(filler), .delete)
    }

    // "How much…" (a page's own name, "balance sheet", is not a question)
    let page = thing(in: said, creating: false)
    if (page?.range.count ?? 0) < 2, said.says(muchSaid) || said.says(owedSaid) || said.says(leaveSaid) || said.says(balanceSaid) {
      if !said.has(createVerbs), let figure = figure(said, names: names) { return figure }
    }

    // A new record: asked for in so many words, or told as it happened ("paid 20 KD for fuel").
    // "Write a polite apology…" is for the AI service: a record is named close to its verb, or with an amount.
    let creating = said.has(createVerbs) && !writesText(said)
    let received = said.has(receivedVerbs) || theyPaid(said, names)
    let paid = said.has(paidVerbs)
    let amounts = AssistantNumbers.find(said.words)
    let named = thing(in: said, creating: true)
    if creating || paysVendor(said, names) || ((received || paid) && !amounts.isEmpty) || (named?.thing.create != nil && amounts.contains { $0.money })
    {
      if let draft = draft(&said, names: names, today: today, received: received, paid: paid, creating: creating) {
        return .create(draft)
      }
    }

    if sending || onWhatsapp {
      drop(&said, verbs: [sendVerbs, showVerbs])
      said.take(first: whatsappSaid)
      _ = takeThing(&said, creating: false)
      let who = said.trimmed(filler)
      return who.isEmpty ? .ask : .record(who, onWhatsapp ? .whatsapp : .send)
    }

    // "Show overdue invoices", "open payroll", "find Blue Harbour".
    let showing = said.has(showVerbs) || said.has(findVerbs)
    drop(&said, verbs: [showVerbs, findVerbs])
    let whole = said
    if let thing = takeThing(&said, creating: false) {
      var page = thing.page
      let allowed = listStates[thing.page] ?? []
      if let state = states.first(where: { allowed.contains($0.state) && said.says($0.words) }) {
        said.take(first: state.words)
        page += "?status=\(state.state)"
      } else if page == "/cheques", said.says(phrases("this week, week, هذا الاسبوع, الاسبوع")) {
        said.take(first: phrases("this week, week, هذا الاسبوع, الاسبوع"))
        page += "?filter=week"
      }
      let rest = said.trimmed(filler)
      if rest.isEmpty { return .open(page: page) }
      // "Invoice 107", "Blue Harbour's invoices".
      if showing || rest.split(separator: " ").count <= 4 { return .find(rest) }
      return .ask
    }
    if let state = states.first(where: { $0.state == "overdue" }), whole.says(state.words), showing || whole.words.count <= 3 {
      return .open(page: "/invoices?status=overdue")
    }
    let rest = said.trimmed(filler)
    if rest.isEmpty { return .ask }
    if showing { return .find(rest) }
    // A name or a number on its own.
    if said.words.count <= 5, !AssistantNames.matches(rest, among: names).isEmpty { return .find(rest) }
    if said.words.count <= 2, rest.contains(where: \.isNumber) { return .find(rest) }
    return .ask
  }

  /// Where something is done, for a question the AI service can't be asked: the thing it is about.
  public static func subject(of text: String) -> (page: String, create: String?)? {
    thing(in: Sentence(text), creating: true).map { ($0.thing.page, $0.thing.create) }
  }

  // MARK: Parts

  private static func starts(_ said: Sentence, with phrases: [[String]]) -> Bool {
    var words = said.words[...]
    // "Hi, how do I…", "please, …".
    while let first = words.first, ["hi", "hey", "hello", "please", "ok", "okay", "maham", "مرحبا", "لو", "سمحت"].contains(first) {
      words = words.dropFirst()
    }
    return phrases.contains { phrase in
      words.starts(with: phrase)
        && !(phrase == ["what", "is"] && AssistantParser.asksFigure(said)) && !AssistantParser.asksWhoOwes(said)
    }
  }

  private static func asksFigure(_ said: Sentence) -> Bool {
    said.says(cashSaid) || said.says(owedSaid) || said.says(weOweSaid) || said.says(salesSaid) || said.says(balanceSaid)
  }

  private static func asksWhoOwes(_ said: Sentence) -> Bool { said.says(owedSaid) || said.says(leaveSaid) }

  /// "Write a message to a customer": words are wanted, not a record.
  private static func writesText(_ said: Sentence) -> Bool {
    guard said.has(set("write, draft, prepare, اكتب, حضر, جهز")) else { return false }
    return said.says(phrases(
      "message, email, reply, apology, text, note to, paragraph, post, announcement, رسالة, رد, اعتذار, نص, ايميل, إعلان, منشور"))
  }

  private static func drop(_ said: inout Sentence, verbs: [Set<String>]) { for set in verbs { said.take(set) } }

  /// The thing named, the one with the most words; the earliest of those as long.
  private static func thing(in said: Sentence, creating: Bool) -> (thing: Thing, range: Range<Int>)? {
    var best: (thing: Thing, range: Range<Int>)?
    for thing in things where !creating || thing.create != nil {
      for phrase in thing.phrases {
        guard let range = said.place(of: phrase, bare: true, attached: true) else { continue }
        if let found = best, found.range.count > range.count { continue }
        if let found = best, found.range.count == range.count, found.range.lowerBound <= range.lowerBound { continue }
        best = (thing, range)
      }
    }
    return best
  }

  private static func takeThing(_ said: inout Sentence, creating: Bool) -> Thing? {
    guard let found = thing(in: said, creating: creating) else { return nil }
    said.take(found.range)
    return found.thing
  }

  private static func figure(_ said: Sentence, names: [AssistantName]) -> AssistantCommand? {
    if said.says(leaveSaid) { return .figure(.leave) }
    // Someone's own balance before everyone's.
    if said.says(balanceSaid) || said.says(owedSaid) {
      var left = said
      left.take(first: balanceSaid)
      left.take(first: muchSaid)
      left.take(filler)
      let who = AssistantNames.matches(left.rest, among: names.filter { $0.kind != .employee })
      if let first = who.first { return .balance(name: who.count == 1 ? first.name : left.trimmed(filler)) }
    }
    if said.says(states[0].words) { return .figure(.overdue) }
    if said.says(owedSaid) { return .figure(.owed) }
    if said.says(weOweSaid) { return .figure(.bills) }
    if said.says(salesSaid) { return .figure(.sales) }
    if said.says(cashSaid) { return .figure(.cash) }
    guard let thing = thing(in: said, creating: false)?.thing else { return nil }
    switch thing.page {
    case "/bills": return .figure(.bills)
    case "/invoices": return .figure(.owed)
    case "/banking": return .figure(.cash)
    case "tasks": return .figure(.tasks)
    case "/payroll/leave": return .figure(.leave)
    default: return .open(page: thing.page)
    }
  }

  /// "Blue Harbour paid me 250", "client paid 300 cash": the money came in.
  private static func theyPaid(_ said: Sentence, _ names: [AssistantName]) -> Bool {
    if said.says(paidUs) { return true }
    func client(_ words: some Sequence<String>) -> Bool {
      // Without the verb and the amount, which are no part of a name.
      let words = words.filter {
        !filler.contains($0) && !theyPaidVerbs.contains($0) && !AssistantNumbers.currency.contains($0)
          && AssistantNumbers.digits($0) == nil
      }
      if words.contains(where: { clientWords.contains(SpokenWords.bare($0)) }) { return true }
      let text = words.joined(separator: " ")
      return !AssistantNames.matches(text, among: names.filter { $0.kind == .customer }).isEmpty
        && AssistantNames.matches(text, among: names.filter { $0.kind == .vendor }).isEmpty
    }
    if said.has(theyPaidVerbs) { return client(said.words) }
    // Who is said before "paid" paid; who is said after it was paid.
    guard let verb = said.words.firstIndex(of: "paid") else { return false }
    return client(said.words[..<verb])
  }

  /// "Pay Gulf Paper": a payment to them, whatever the amount.
  private static func paysVendor(_ said: Sentence, _ names: [AssistantName]) -> Bool {
    guard let first = said.words.first(where: { !filler.contains($0) }), ["pay", "ادفع", "سدد"].contains(first)
    else { return false }
    let rest = said.words.filter { !filler.contains($0) }.dropFirst().joined(separator: " ")
    return !AssistantNames.matches(rest, among: names.filter { $0.kind == .vendor }).isEmpty
  }

  /// Whether a number said without its currency is an amount: not a quantity ("3 chairs"), a day
  /// ("12 March") or a record's number ("bill 4521").
  private static func isAmount(
    _ found: AssistantNumbers.Found, _ said: Sentence, after thing: Range<Int>?, oneLine: Bool
  ) -> Bool {
    let start = found.range.lowerBound
    let end = found.range.upperBound
    if end < said.words.count, months.contains(said.words[end]) { return false }
    if start > 0, months.contains(said.words[start - 1]) || numberWords.contains(said.words[start - 1]) { return false }
    if let thing, thing.upperBound == start, found.value == found.value.rounded() { return false }
    guard oneLine else { return true }
    // A document's line: only what is said as its price, or last.
    if start > 0, priceWords.contains(said.words[start - 1]) || said.words[start].hasPrefix("ب") { return true }
    return end == said.words.count || ["for", "عن", "مقابل"].contains(said.words[end])
  }

  /// The documents and items a price goes into.
  private static let priced: Set<String> = [
    "invoice", "quote", "proforma", "sales_order", "delivery_note", "credit", "recurring", "bill", "purchase_order",
    "vendor_credit", "product",
  ]

  private static func draft(
    _ said: inout Sentence, names: [AssistantName], today: String, received: Bool, paid: Bool, creating: Bool
  ) -> AssistantDraft? {
    let makes = said.words.contains("make")
    drop(&said, verbs: [createVerbs, receivedVerbs, paidVerbs, showVerbs])
    if received { said.take(theyPaidVerbs) }
    var draft = AssistantDraft(kind: "")
    let vendors = names.filter { $0.kind == .vendor }
    let customers = names.filter { $0.kind == .customer }
    func says(_ names: [AssistantName]) -> Bool {
      var trial = said
      return named(&trial, names) != nil
    }
    let found = thing(in: said, creating: true)
    if let found {
      said.take(found.range)
      draft.kind = found.thing.create ?? ""
    }
    if draft.kind == "task" { return task(&said, today: today) }
    if received || paid, !creating {
      // Told as it happened: the word says what was paid, or who, not what to make.
      switch draft.kind {
      case "client", "vendor", "employee", "product": draft.kind = ""
      case "invoice": draft.kind = !received ? "" : says(vendors) && !says(customers) ? "bill" : "payment_in"
      case "bill": if !received { draft.kind = "" }
      default: break
      }
    }

    let amounts = AssistantNumbers.find(said.words).filter { found in !found.range.contains { said.used[$0] } }
    let making = ["client", "vendor", "employee", "product", "letter"].contains(draft.kind)
    let plain = amounts.first {
      isAmount($0, said, after: found?.range, oneLine: priced.contains(draft.kind))
    }
    if let amount = amounts.first(where: \.money) ?? (making && draft.kind != "product" ? nil : plain) {
      draft.amount = amount.value
      if amount.money { draft.currency = "KWD" }
      let start = amount.range.lowerBound
      let from = start > 0 && AssistantNumbers.currency.contains(said.words[start - 1]) ? start - 1 : start
      said.take(from..<amount.range.upperBound)
    }
    if draft.kind.hasPrefix("payment") || draft.kind == "expense" || received || paid {
      for method in methods where said.says(method.words) {
        said.take(first: method.words)
        draft.method = method.method
        break
      }
    }
    if making {
      // A new contact's own name is what is left, whoever it sounds like.
      if draft.kind == "letter" {
        draft.name = named(&said, names.filter { $0.kind == .employee }) ?? said.trimmed(filler)
      } else {
        draft.name = said.trimmed(filler)
      }
      return draft
    }

    if draft.kind.isEmpty {
      if received {
        draft.kind = "payment_in"
      } else if paid {
        // Paid a vendor, or paid for something.
        var trial = said
        let vendor = named(&trial, vendors)
        draft.kind = vendor == nil ? "expense" : "payment_out"
      } else {
        return nil
      }
    } else if draft.kind == "payment_in", paid, !received {
      var trial = said
      if named(&trial, customers) == nil, named(&trial, vendors) != nil { draft.kind = "payment_out" }
    }
    if draft.kind == "payment_in", !received {
      // "Payment to Gulf Paper" goes out.
      var trial = said
      if named(&trial, customers) == nil, let vendor = named(&trial, vendors) {
        draft.kind = "payment_out"
        draft.name = vendor
        said = trial
      } else if makes, !says(customers) {
        // "Make a payment": to someone; one received is recorded.
        draft.kind = "payment_out"
      }
    }
    let buying = ["bill", "expense", "purchase_order", "payment_out", "vendor_credit"].contains(draft.kind)
    if draft.name.isEmpty { draft.name = named(&said, buying ? vendors : customers) ?? "" }
    said.take(phrases("tomorrow, today, اليوم, باجر, غدا").reduce(into: Set<String>()) { $0.formUnion($1) })
    let rest = said.trimmed(filler)
    if draft.name.isEmpty, !rest.isEmpty, draft.kind != "expense" {
      // Someone not known: the words after "for" or "to", else all of them.
      let parts = splitName(said)
      draft.name = parts.name
      draft.note = parts.note
    } else {
      draft.note = rest
    }
    // A number alone says nothing of what it is for.
    if draft.note.allSatisfy({ $0.isNumber || $0.isPunctuation || $0.isWhitespace }) { draft.note = "" }
    return draft
  }

  /// The one of `names` said, by its own name, its words taken; nil when none is, or several are as likely.
  private static func named(_ said: inout Sentence, _ names: [AssistantName]) -> String? {
    let left = said.words.indices.filter { !said.used[$0] && !filler.contains(said.words[$0]) }
    let text = left.map { said.words[$0] }.joined(separator: " ")
    let found = AssistantNames.matches(text, among: names)
    guard found.count == 1, let name = found.first else { return nil }
    let tokens = name.tokens.flatMap { $0 }
    var took = false
    for index in left where tokens.contains(where: { SpokenWords.close(said.words[index], $0) }) {
      said.used[index] = true
      took = true
    }
    if !took {
      // Heard in the other language's letters: the words that sound like part of the name.
      for index in left {
        // As said, or without the "to" written on it.
        let heard = [said.words[index], SpokenWords.variants(said.words[index]).last ?? ""].map(SpokenWords.sound)
        if heard.contains(where: { sound in !sound.isEmpty && name.sounds.contains { $0.contains(sound) } }) {
          said.used[index] = true
        }
      }
    }
    return name.name
  }

  /// "Alpha Trading for cleaning": who, and what for.
  private static func splitName(_ said: Sentence) -> (name: String, note: String) {
    let forWords: Set<String> = ["for", "عن", "مقابل"]
    let indices = said.raw.indices.filter { !said.used[$0] && !said.raw[$0].isEmpty }
    var groups: [[Int]] = [[]]
    for index in indices {
      if forWords.contains(said.words[index]) { groups.append([]) } else { groups[groups.count - 1].append(index) }
    }
    let texts = groups.map { group -> String in
      var group = group[...]
      while let first = group.first, filler.contains(said.words[first]) { group = group.dropFirst() }
      while let last = group.last, filler.contains(said.words[last]) { group = group.dropLast() }
      return group.map { said.raw[$0] }.joined(separator: " ")
    }.filter { !$0.isEmpty }
    return (texts.first ?? "", texts.dropFirst().joined(separator: " "))
  }

  // MARK: Tasks and days

  private static let weekdays: [(day: Int, words: [[String]])] = [
    (1, phrases("on sunday, sunday, يوم الاحد, الأحد")), (2, phrases("on monday, monday, يوم الاثنين, الاثنين")),
    (3, phrases("on tuesday, tuesday, يوم الثلاثاء, الثلاثاء")),
    (4, phrases("on wednesday, wednesday, يوم الاربعاء, الأربعاء")),
    (5, phrases("on thursday, thursday, يوم الخميس, الخميس")), (6, phrases("on friday, friday, يوم الجمعة, الجمعة")),
    (7, phrases("on saturday, saturday, يوم السبت, السبت")),
  ]

  private static func task(_ said: inout Sentence, today: String) -> AssistantDraft {
    var draft = AssistantDraft(kind: "task")
    draft.due = day(&said, today: today)
    draft.note = said.trimmed(set("to, a, an, the, please, for, called, named, me, ان, أن, اني, باسم, عنوانها, من, فضلك, لي"))
    return draft
  }

  /// The day said, its words taken: "tomorrow", "next week", "on Sunday".
  private static func day(_ said: inout Sentence, today: String) -> String? {
    if said.take(first: phrases("the day after tomorrow, day after tomorrow, after tomorrow, بعد غد, بعد باجر, بعد بكرة")) {
      return ISODates.addDays(today, 2)
    }
    if said.take(first: phrases("tomorrow, باجر, بكرة, بكره, غدا, غداً")) { return ISODates.addDays(today, 1) }
    if said.take(first: phrases("next week, in a week, الاسبوع القادم, الاسبوع الجاي, الأسبوع القادم")) {
      return ISODates.addDays(today, 7)
    }
    for weekday in weekdays where said.take(first: weekday.words) {
      for ahead in 1...7 {
        let date = ISODates.addDays(today, ahead)
        if self.weekday(date) == weekday.day { return date }
      }
    }
    if said.take(first: phrases("today, tonight, اليوم, الليلة")) { return today }
    return nil
  }

  /// 1 for Sunday to 7 for Saturday.
  static func weekday(_ date: String) -> Int? {
    // 4 January 1970 was a Sunday.
    ISODates.daysBetween("1970-01-04", date).map { (($0 % 7) + 7) % 7 + 1 }
  }
}
