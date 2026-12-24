import Foundation

/// The words the assistant knows, in English and Arabic (Kuwaiti too), folded
/// as `SpokenWords` folds what is said. A phrase written without "ال" is also
/// heard with it.
enum AssistantWords {
  static func set(_ words: String) -> Set<String> {
    Set(words.split(separator: ",").map { SearchNormalize.normalize($0.trimmingCharacters(in: .whitespaces)) })
  }

  /// The longest first, so that the whole of what is said is taken.
  static func phrases(_ words: String) -> [[String]] {
    words.split(separator: ",").map { SpokenWords.tokens(String($0)) }.sorted { $0.count > $1.count }
  }

  // MARK: Things

  /// One thing the app has: its list, and the form that makes a new one.
  struct Thing: Sendable {
    let page: String
    let create: String?
    /// Its names, each split into its words: for one of them ("invoice"), and for several.
    let one: [[String]]
    let many: [[String]]

    init(_ page: String, _ create: String? = nil, _ one: String, many: String = "") {
      func names(_ words: String) -> [[String]] {
        words.split(separator: ",").map { SpokenWords.tokens(String($0)).map(SpokenWords.bare) }
      }
      self.page = page
      self.create = create
      self.one = names(one)
      self.many = names(many)
    }
  }

  static let things: [Thing] = [
    Thing(
      "/proformas", "proforma", "proforma invoice, proforma, فاتورة مبدئية, فاتورة أولية",
      many: "proforma invoices, proformas, فواتير مبدئية"),
    Thing(
      "/recurring", "recurring", "recurring invoice, recurring, فاتورة متكررة, فاتورة دورية",
      many: "recurring invoices, فواتير متكررة, الفواتير الدورية"),
    Thing(
      "/bills", "bill",
      "bill, vendor bill, supplier bill, supplier invoice, vendor invoice, purchase invoice, فاتورة شراء, فاتورة مورد, فاتورة مشتريات",
      many:
        "bills, vendor bills, supplier bills, supplier invoices, purchase invoices, فواتير الموردين, فواتير المشتريات, فواتير الشراء"
    ),
    Thing(
      "/invoices", "invoice", "invoice, sales invoice, inv, فاتورة, فاتورة بيع",
      many: "invoices, sales invoices, فواتير, فواتير المبيعات, فواتير البيع"),
    Thing(
      "/quotes", "quote", "quote, quotation, estimate, price offer, عرض سعر, تسعيرة, عرض اسعار",
      many: "quotes, quotations, estimates, عروض الأسعار, عروض السعر"),
    Thing("/sales-orders", "sales_order", "sales order, أمر بيع, طلب بيع", many: "sales orders, أوامر البيع"),
    Thing(
      "/delivery-notes", "delivery_note", "delivery note, سند تسليم, إذن تسليم",
      many: "delivery notes, سندات التسليم"),
    Thing("/credits", "credit", "credit note, إشعار دائن", many: "credit notes, إشعارات دائنة"),
    Thing(
      "/purchase-orders", "purchase_order", "purchase order, lpo, أمر شراء, طلب شراء",
      many: "purchase orders, lpos, أوامر الشراء"),
    Thing("/vendor-credits", "vendor_credit", "vendor credit, إشعار دائن من المورد", many: "vendor credits"),
    Thing("/cheques?tab=issued", nil, "issued cheque", many: "issued cheques, cheques issued, الشيكات الصادرة"),
    Thing("/cheques", nil, "cheque, check book, pdc, شيك", many: "cheques, checks, post dated cheques, شيكات"),
    Thing(
      "/payments-made", "payment_out",
      "payment made, vendor payment, supplier payment, payment voucher, سند صرف, دفعة لمورد",
      many: "payments made, vendor payments, supplier payments, سندات الصرف, المدفوعات للموردين"),
    Thing(
      "/payments", "payment_in", "payment received, payment, receipt, receipt voucher, دفعة, سند قبض, قبض",
      many: "payments received, payments, receipts, دفعات, سندات القبض, المقبوضات, مدفوعات"),
    Thing("/expenses", "expense", "expense, مصروف", many: "expenses, مصاريف, مصروفات"),
    Thing("/clients", "client", "client, customer, عميل, عميلة, زبون", many: "clients, customers, عملاء, زبائن"),
    Thing("/vendors", "vendor", "vendor, supplier, مورد", many: "vendors, suppliers, موردين, موردون"),
    Thing("/products?filter=low", nil, "low stock, نواقص المخزون", many: "أصناف ناقصة"),
    Thing(
      "/products", "product", "product, item, service, صنف, منتج, خدمة, بضاعة",
      many: "products, items, services, أصناف, منتجات, خدمات"),
    Thing("/inventory/count", nil, "stock count, جرد, جرد المخزون"),
    Thing("/inventory", nil, "inventory, stock, warehouse, المخزون, المخزن, مستودع", many: "warehouses, مخازن"),
    Thing(
      "/banking", nil, "banking, bank, bank account, البنك, حساب بنكي", many: "bank accounts, البنوك, الحسابات البنكية"),
    Thing(
      "/reports/profit-and-loss", nil,
      "profit and loss, p l, income statement, profit, الأرباح والخسائر, الأرباح, الربح, قائمة الدخل"),
    Thing("/reports/balance-sheet", nil, "balance sheet, الميزانية, الميزانية العمومية, المركز المالي"),
    Thing("/reports/cash-flow", nil, "cash flow, التدفق النقدي, التدفقات النقدية"),
    Thing("/reports/trial-balance", nil, "trial balance, ميزان المراجعة"),
    Thing("/reports/aging", nil, "receivables aging, receivables, aging, أعمار الديون, الذمم المدينة"),
    Thing("/reports/payables", nil, "payables aging, payables, الذمم الدائنة"),
    Thing(
      "/reports/sales", nil,
      "sales by client, sales by customer, sales report, المبيعات حسب العميل, تقرير المبيعات"),
    Thing("/reports", nil, "report, تقرير", many: "reports, تقارير"),
    Thing("/accounts", nil, "chart of accounts, شجرة الحسابات, دليل الحسابات"),
    Thing(
      "/journals", "journal", "manual journal, journal entry, journal, قيد يومية, قيد",
      many: "journals, journal entries, قيود"),
    Thing("/assets", "asset", "fixed asset, asset, أصل ثابت", many: "fixed assets, assets, الأصول الثابتة, الأصول"),
    Thing(
      "/payroll/leave", nil, "leave, annual leave, sick leave, vacation, إجازة", many: "leaves, vacations, إجازات"),
    Thing("/payroll/loans", nil, "staff loan, loan, سلفة, قرض", many: "staff loans, loans, سلف, قروض"),
    Thing(
      "/payroll", nil, "payroll, salary, pay run, payslip, راتب, مسير الرواتب, معاش",
      many: "salaries, pay runs, payslips, رواتب, معاشات"),
    Thing(
      "/people/letters", "letter", "employee letter, letter, salary certificate, شهادة راتب, خطاب, كتاب",
      many: "employee letters, letters, salary certificates, خطابات, كتب الموظفين"),
    Thing(
      "/employees", "employee", "employee, worker, موظف, موظفة, عامل",
      many: "employees, staff, workers, موظفين, الموظفون, عمال"),
    Thing("/compliance/vehicles", nil, "vehicle, car, مركبة, سيارة", many: "vehicles, cars, مركبات, سيارات"),
    Thing(
      "/compliance/documents", nil, "licence, license, document, رخصة, مستند",
      many:
        "expiring documents, expiring papers, licences, licenses, papers, documents, رخص, تراخيص, وثائق, مستندات, أوراق"
    ),
    Thing("/compliance", nil, "compliance, deadline, موعد", many: "deadlines, مواعيد, المواعيد النهائية"),
    Thing("/crm", nil, "pipeline, crm, deal, صفقة", many: "deals, follow ups, صفقات, المتابعات"),
    Thing("/approvals", nil, "approval, موافقة", many: "approvals, approval requests, موافقات, طلبات الموافقة"),
    Thing("/files", nil, "file, ملف", many: "files, ملفات"),
    Thing("/notifications", nil, "تنبيه", many: "updates, notifications, تحديثات, إشعارات, تنبيهات"),
    Thing("/settings/team", nil, "team, members, الفريق, فريق العمل"),
    Thing("/settings", nil, "settings, إعدادات"),
    Thing("tasks", "task", "task, to do, todo, مهمة, تاسك", many: "tasks, todos, to dos, مهام"),
  ]

  /// The things by the first word of their names, in the order they are listed.
  static let thingNames: [String: [(thing: Thing, name: [String], many: Bool)]] = {
    var names: [String: [(thing: Thing, name: [String], many: Bool)]] = [:]
    for thing in things {
      for (list, many) in [(thing.one, false), (thing.many, true)] {
        for name in list { names[name.first ?? "", default: []].append((thing, name, many)) }
      }
    }
    return names
  }()

  /// Documents with a number of their own ("invoice 107").
  static let numbered: Set<String> = [
    "invoice", "quote", "proforma", "sales_order", "delivery_note", "credit", "bill", "purchase_order",
    "vendor_credit",
  ]
  /// The documents and items a price goes into.
  static let priced: Set<String> = numbered.union(["recurring", "product"])
  static let payments: Set<String> = ["payment_in", "payment_out"]
  /// Records that are a name first of all.
  static let contacts: Set<String> = ["client", "vendor", "employee", "product"]
  /// Bought from someone, or paid to them.
  static let buying: Set<String> = ["bill", "expense", "purchase_order", "payment_out", "vendor_credit"]

  // MARK: Before what is asked

  static let greetings = phrases(
    "السلام عليكم ورحمة الله وبركاته, السلام عليكم ورحمة الله, هلا مهام, هاي مهام, مرحبا مهام, سلام مهام, السلام عليكم مهام, صباح الخير مهام, مساء الخير مهام, hi, hey, hello, good morning, good afternoon, good evening, maham, hey maham, مرحبا, هلا, هلا والله, هاي, السلام عليكم, سلام عليكم, سلام, صباح الخير, صباح النور, مساء الخير, يا مهام"
  )
  /// Said before what is asked next, to what was answered.
  static let agreeing = set(
    "great, perfect, alright, good, nice, cool, fine, زين, طيب, تمام, حلو, ممتاز, اوكي, اوك, خلاص")
  /// Said alone, the day is told.
  static let dayGreetings = phrases("good morning, good afternoon, good evening, صباح الخير, صباح النور, مساء الخير")
  static let polite = phrases(
    "please, ok, okay, so, well, can you, could you, would you, will you, can you please, could you please, would you please, i want to, i wanna, we want to, i want you to, i need to, we need to, i need you to, i would like to, i d like to, id like to, we would like to, i like to, let me, let s, lets, help me, go ahead and, go and, try to, would you mind, لو سمحت, لو سمحتي, من فضلك, تكفى, ممكن, تقدر, تقدرين, ابيك, ابغاك, اريدك, ابي, ابي منك, ابغى, ابغي, اريد, اريد ان, اريد منك, نبي, نبغي, نريد, ودي, بغيت, خلني, خلنا, يلا, عفوا"
  )
  /// "I want…" before the thing itself.
  static let wanting = phrases(
    "i want, i need, we want, we need, i would like, i d like, id like, ابي, ابغى, ابغي, اريد, نبي, نبغي, نريد, ودي, بغيت"
  )
  /// A question follows, whatever its words.
  static let telling = phrases(
    "tell me, let me know, i want to know, i need to know, i would like to know, do you know, can you tell me, could you tell me, please tell me, remind me, قولي, قول لي, قل لي, تقولي, تقول لي, خبرني, تخبرني, علمني, تعلمني, ابي اعرف, ابغي اعرف, اريد اعرف, اريد ان اعرف, ودي اعرف, ذكرني"
  )
  /// "Can I see…": see.
  static let mayI = phrases("can i, could i, may i, can we, could we, اقدر, نقدر")
  static let seeing = set("see, view, have, get, look, check, اشوف, نشوف, اطالع, اخذ")

  // MARK: Verbs

  static let createVerbs = set(
    "create, make, new, add, start, record, prepare, write, register, enter, draft, generate, log, انشئ, انشاء, اعمل, سوي, سو, اسوي, نسوي, اضف, ضف, ضيف, اضيف, نضيف, اضافة, سجل, اسجل, نسجل, تسجيل, اكتب, جديد, جديدة, حضر, جهز, اجهز, اصدر"
  )
  /// Verbs only as the first word: "raise an invoice", not "give everyone a raise".
  static let createFirst = set("raise, issue, do, حط, احط")
  /// "Set a task", but not "set the invoice number".
  static let taskVerbs = createVerbs.union(createFirst).union(["set"])
  /// After a thing's name, something else: "expense report", "payment plan", "invoice template".
  static let otherHeads = set(
    "report, reports, policy, plan, link, template, templates, list, form, sheet, system, process, summary, analysis, schedule, folder, category, categories, request, reminder, reminders, terms, settings, numbers, numbering, design, format"
  )
  /// "Draft invoices", "new clients": what they are like, when several are meant.
  static let describing = set("new, draft, record, جديد, جديدة")
  static let newWords = set("new, another, جديد, جديدة, ثاني, ثانية")
  /// One like it: copied on the record's own page.
  static let alike = set("same, duplicate, similar, نفس, مثل")
  /// "Don't send it."
  static let refusing = phrases(
    "do not, don t, dont, never, no need to, should not, shouldn t, shouldnt, must not, mustn t, will not, won t, wont, better not, rather not"
  )
  /// "Don't want to send it": between the refusal and what is not to be done.
  static let wishing = phrases("want to, need to, have to")
  /// Said of a record that exists: what it is, was or should be.
  static let stating = set(
    "was, were, should, wasnt, isnt, wrong, كان, كانت, المفروض, غلط"
  )
  static let wasSaid = set("was, were, wasnt, كان, كانت")
  /// What comes in that is no payment: "got an order", "وصلني طلب".
  static let notMoney = set(
    "order, orders, request, requests, call, calls, email, emails, message, messages, letter, complaint, inquiry, enquiry, offer, delivery, shipment, goods, package, parcel, sample, samples, items, stock, طلب, طلبية, طلبات, اتصال, مكالمة, رسالة, ايميل, شكوى, استفسار, بضاعة, شحنة, عينة, عينات"
  )
  /// Money, said by its name.
  static let moneySaid = set(
    "payment, payments, deposit, advance, money, amount, paid, cheque, check, transfer, cash, دفعة, دفعات, مبلغ, فلوس, عربون, مقدم, شيك, تحويل, حوالة"
  )
  /// After "and", they start a second request: hardly ever part of a name. "…and send it" is the same one.
  static let nextVerbs = set(
    "create, make, add, remind, delete, remove, cancel, open, show, record, pay, find, سوي, سو, اضف, ضيف, ذكر, احذف, افتح, ورني, سجل, ادفع, دور"
  )
  /// Said before or after what is asked, asking for nothing.
  static let thanks = phrases(
    "thank you very much, thank you so much, thanks a lot, thank you, thanks, thank u, cheers, شكرا جزيلا, شكرا, مشكور, مشكورة, مشكورين, الله يعافيك, يعطيك العافية, الله يعطيك العافية, جزاك الله خير, تسلم, ما قصرت, الله يخليك"
  )
  /// After what is asked, a greeting is a goodbye.
  static let closings = thanks + phrases("السلام عليكم, سلام عليكم, مع السلامة")
  /// Written down in the books: what for says that it is an expense.
  static let bookVerbs = set("record, log, enter, register, سجل, اسجل, نسجل, قيد")
  static let showVerbs = set(
    "show, open, go, see, view, list, display, take, bring, give, check, get, افتح, فتح, اعرض, اعرضلي, ورني, وريني, راوني, شوف, اشوف, نشوف, ارني, روح, ودني, اذهب, عط, عطني, اعطني, عطيني, طلع, طالع, اطالع, جيب, هات"
  )
  /// Given or taken, not looked at: only a page or a record can be.
  static let giving = set("give, get, bring, عط, عطني, اعطني, عطيني, جيب, هات")
  static let opening = set("open, start, افتح, فتح, طلع")
  static let findVerbs = set("find, search, look, lookup, ابحث, دور, دورلي, بحث, حصل")
  /// Asked where a record is, not where something is done.
  static let whereIs = phrases(
    "where is, where are, where s, wheres, where can i find, where can i see, where do i find, وين, وينه, وينها, فين, اين, وين القى, وين الاقي, وين اشوف"
  )
  static let sendVerbs = set("send, forward, share, ارسل, نرسل, دز, ابعث, طرش")
  static let channels = set("email, mail, ايميل, الايميل, بالايميل, whatsapp, واتساب, واتس")
  static let whatsapp = phrases("whatsapp, whats app, واتساب, واتس, واتس اب")
  /// Deleted for good, or only called off.
  static let deleteVerbs = set("delete, remove, erase, احذف, حذف, امسح, شيل")
  static let cancelVerbs = set("cancel, void, الغ, الغي, الغاء")
  /// A reminder by its name, and the verbs that ask for one.
  static let reminders = phrases(
    "send a reminder, send reminder, send reminders, payment reminder, payment reminders, a reminder, reminder, تذكير, تذكير بالدفع"
  )
  static let remindVerbs = set("remind, ذكر")
  /// Names too ("Chase Properties", "طالب"): only before someone who pays.
  static let chaseVerbs = set("chase, طالب")
  static let remindSelf = phrases(
    "remind me to, remind me, remind us to, remind us, remember to, don t forget to, do not forget to, ذكرني ان, ذكرني, فكرني, ذكريني, لا تنسي"
  )
  /// What only the person does, on the record's own page.
  static let otherVerbs = set(
    "edit, change, update, modify, correct, fix, rename, print, export, download, approve, reject, mark, close, reopen, convert, duplicate, copy, move, merge, translate, calculate, compute, compare, refund, import, upload, attach, scan, split, reduce, increase, decrease, apply, hire, fire, عدل, اعدل, غير, اغير, صحح, حدث, اطبع, طباعة, صدر, نزل, حمل, وافق, اعتمد, ارفض, سكر, انسخ, ترجم, احسب, قارن, ارفع, ارفق, زيد, نقص"
  )

  /// What the app can be asked to do.
  static let commands = createVerbs.union(createFirst).union(showVerbs).union(findVerbs).union(sendVerbs)
    .union(deleteVerbs).union(cancelVerbs).union(remindVerbs).union(otherVerbs).union(["ذكرني"])

  // MARK: Money that moved

  static let receivedVerbs = set(
    "received, receive, collected, got, استلمت, استلمنا, وصلني, وصلنا, وصلتني, وصلتنا, جاني, جانا, قبضت, قبضنا, حصلت, حصلنا"
  )
  static let paidVerbs = set(
    "paid, spent, bought, transferred, دفعت, دفعنا, صرفت, صرفنا, اشتريت, اشترينا, سددت, سددنا, حولت, حولنا")
  /// Said of oneself, or of a client: "دفعت" is also what a company did.
  static let paidBySomeone = set("paid, transferred, دفعت, سددت, حولت")
  static let paidByUs = set("دفعنا, صرفنا, اشترينا, سددنا, حولنا")
  static let boughtVerbs = set("bought, اشتريت, اشترينا")
  /// Asked for, only at the start: "The Pay Point" is a name.
  static let payVerbs = set("pay, spend, buy, ادفع, سدد, حول")
  /// Someone else paid, by the verb itself in Arabic.
  static let theyPaidVerbs = set("دفع, دفعوا, دفعلي, دفعلنا, سدد, سددوا, حول, حولوا, حوللي, حوللنا")
  static let paidUs = phrases(
    "paid me, paid us, pay me, pays me, got paid, i was paid, we were paid, دفع لي, دفع لنا, دفعلي, دفعلنا, دفعوا لي, دفعوا لنا, دفعت لي, دفعت لنا, دفعتلي, دفعتلنا, حول لي, حول لنا, حولت لي, حولت لنا, حوللي, حوللنا"
  )
  static let weWords = set("i, we, انا, احنا, نحن")
  /// Said of what the person is not sure of.
  static let guessing = set("think, guess, believe, suppose, maybe, perhaps, probably, اعتقد, اظن, يمكن, اتوقع")
  /// Said of someone else's wish: told, not asked for.
  static let othersWish = set(
    "wants, asked, asks, asking, said, says, told, refused, refuses, يبي, يبون, يبغي, يريد, قال, يقول")
  /// What money is spent on, for a sentence with no other sign.
  static let spending = set(
    "rent, fuel, petrol, gas, electricity, water, internet, phone, salary, salaries, wages, fee, fees, tax, insurance, visa, lunch, dinner, breakfast, coffee, food, parking, taxi, delivery, shipping, maintenance, cleaning, stationery, hosting, subscription, renewal, ايجار, بنزين, كهرباء, ماي, انترنت, تلفون, راتب, رواتب, رسوم, تامين, غدا, عشا, فطور, قهوة, اكل, توصيل, صيانة, تنظيف, قرطاسية, اشتراك, مواقف, تكسي, ضيافة, اقامة, ديزل"
  )
  static let methods: [(method: String, words: [[String]])] = [
    ("knet", phrases("knet, k net, k-net, كي نت, كينت")), ("cash", phrases("cash, in cash, نقدا, نقد, كاش, نقدي")),
    ("cheque", phrases("cheque, check, شيك, بشيك")),
    ("bank_transfer", phrases("bank transfer, transfer, wire, تحويل, حوالة, تحويل بنكي")),
    ("wamd", phrases("wamd, ومض")),
    ("card", phrases("credit card, visa, mastercard, card, فيزا, بطاقة")),
    ("link", phrases("payment link, link, رابط, رابط دفع")),
  ]
  /// Before how it was paid.
  static let paidBefore = set("paid, مدفوع, مدفوعة, اندفع, اندفعت")
  /// Methods that are also what is paid for ("visa fees", "a check up").
  static let looseMethods = set("cash, check, transfer, wire, visa, card, link, فيزا, بطاقة, رابط, فيزة")

  // MARK: Numbers that are not amounts

  static let months = set(
    "january, february, march, april, may, june, july, august, september, october, november, december, jan, feb, mar, apr, jun, jul, aug, sep, sept, oct, nov, dec, يناير, فبراير, مارس, ابريل, مايو, يونيو, يوليو, اغسطس, سبتمبر, اكتوبر, نوفمبر, ديسمبر"
  )
  static let numberWords = set("number, no, رقم")
  /// Counted, not paid: "3 months", "10 percent", "5 pm".
  static let measures = set(
    "percent, day, days, week, weeks, month, months, year, years, hour, hours, minutes, times, pm, am, o, يوم, ايام, اسبوع, اسابيع, شهر, شهور, اشهر, سنة, سنين, سنوات, ساعة, ساعات, دقيقة, مرات, بالمية, بالمئة"
  )
  static let clock = set("الساعة, ساعة, year, month, day, page, floor, سنة, عام, شهر, يوم, الدور")
  static let yearly = set("in, for, of, from, since, year, during, في, سنة, لسنة, عام, لعام, من, منذ")
  /// Before a price said without its currency ("at 150").
  static let priceWords = set(
    "at, worth, amount, price, priced, cost, costing, costs, total, value, بسعر, سعر, بمبلغ, مبلغ, بقيمة, قيمة, ب")
  static let totals = set("total, totalling, totaling, مجموع, المجموع, اجمالي, الاجمالي, بمجموع, باجمالي")
  /// Before an amount, saying that it is one.
  static let priceSaid = set("at, worth, بسعر, بمبلغ, بقيمة, ب")
  static let each = set(
    "each, apiece, per, monthly, للواحد, للواحدة, للحبة, الواحد, الواحدة, الحبة, بالشهر, شهريا, للشهر, بالساعة, باليوم, للقطعة, القطعة"
  )
  static let forWords = set("for, عن, مقابل")
  static let fromWords = set("from, by, من")
  static let toWords = set("to, الى, حق, ل")

  // MARK: Words that say nothing by themselves

  static let filler = set(
    "a, an, the, to, for, from, of, with, by, in, on, at, please, me, my, i, we, our, us, want, need, would, like, can, could, you, it, is, as, all, some, now, just, and, amount, total, worth, value, hey, hi, hello, ok, okay, maham, called, named, page, number, no, today, are, that, this, let, lets, against, his, her, their, them, about, up, has, have, had, been, s, "
      + "من, الى, على, عن, في, مع, ب, ل, لي, لنا, لو, سمحت, ابي, ابغى, اريد, نبي, بمبلغ, مبلغ, بقيمة, قيمة, باسم, اسمه, اسمها, حق, مال, يا, رقم, كل, جميع, هذا, هذه, هذي, الان, الحين, اليوم, صفحة, قائمة, و, حساب, مرحبا, انا, احنا"
  )
  /// "Abu Ahmed" is someone else than Ahmed.
  static let kunya = set("abu, bu, um, بو, ابو, ام")
  /// How someone is called, before their name.
  static let honorifics = set(
    "mr, mrs, ms, miss, mister, dr, doctor, eng, engineer, sheikh, السيد, السيدة, دكتور, الدكتور, الدكتورة, استاذ, الاستاذ, المهندس, الشيخ"
  )
  /// Before a name: who someone is, not part of another name.
  static let titles = honorifics.union(kunya)
  private static let aroundNameWords: Set<String> = filler.union(commands).union(payVerbs).union(paidVerbs)
    .union(receivedVerbs).union(theyPaidVerbs).union(forWords).union(fromWords).union(toWords).union(days)
    .union(titles).union(newWords).union(numberWords).union(clientWords).union(vendorWords).union(namers)

  /// Whether a word said next to a name is surely no part of one: a verb, a thing, a number, "for".
  static func aroundNames(_ word: String) -> Bool {
    let bare = SpokenWords.bare(word)
    return aroundNameWords.contains(word) || aroundNameWords.contains(bare) || word.contains(where: \.isNumber)
      || AssistantNumbers.isCurrency(word) || thingNames[bare] != nil
      || SpokenWords.variants(word).contains { aroundNameWords.contains($0) || thingNames[$0] != nil }
  }

  /// Whether a name said before it is over: an amount, "for", "from", "to".
  static func endsName(_ word: String) -> Bool {
    word.contains(where: \.isNumber) || AssistantNumbers.isCurrency(word) || forWords.contains(word)
      || fromWords.contains(word) || toWords.contains(word)
  }

  /// At either end of a note: when it was, not what it was for.
  static let days = set("yesterday, today, tomorrow, tonight, امس, البارح, البارحة, اليوم, باجر, غدا, الليلة")
  /// "Workers' lunch" is written as "tomorrow" is.
  static let meals = set("غدا")
  /// Around who to remind: "remind late clients to pay" names nobody.
  static let lateSaid = set(
    "late, overdue, unpaid, one, ones, clients, client, customers, customer, everyone, them, who, pay, paying, payment, payments, invoice, invoices, their, still, owe, owes, "
      + "المتأخرين, المتأخر, المتأخرة, متأخر, متأخرين, العملاء, العميل, عملاء, عميل, الزبائن, الزبون, بالدفع, الدفع, بالسداد, السداد, يدفع, يدفعون, الفواتير, الفاتورة, فاتورة, فواتير, اللي, الذين, الكل, الجميع"
  )
  static let namers = set("called, named, اسمه, اسمها, باسم, اسم, يسمى")
  /// After a new name: its details, which have their own fields.
  static let details = set(
    "phone, mobile, tel, telephone, email, salary, address, price, رقمه, رقمها, تلفون, تلفونه, موبايل, ايميل, ايميله, راتب, راتبه, راتبها, براتب, عنوانه, بسعر, سعره, سعر"
  )

  // MARK: Questions

  static let questionStarts = phrases(
    "is, are, was, were, am, does, did, has, will, would, should, do i, do we, do you, do they, do clients, do customers, do our, do my, do suppliers, have i, have we, have you, have they, have clients, have our, what, whats, who, whos, whose, whom, which, when, where, why, how, any, "
      + "هل, شنو, وش, ايش, شو, شنهي, منو, مين, متى, ليش, ليه, لماذا, كيف, شلون, كم, شكثر, ماذا, اي, ما هو, ما هي, ما المطلوب, ما الفرق, من اللي, من ما, من لم, من في, من علي, من عليه, من يدين"
  )
  /// Anywhere in the sentence.
  static let questionWords = phrases(
    "how to, how do, how can, how should, how does, how much, how many, what do i, what do we, what can i, what can we, what should, what is, do you think, do i need, do we need, should i, should we, is it, or not, "
      + "كيف, شلون, شنو, وش, ليش, هل, كم, شكثر, منو, متى, ولا لا, ام لا, او لا")
  /// How something is done, or why: explained, never looked up.
  static let guides = phrases(
    "how, why, explain, what does, can i, can we, could i, could we, may i, should, do i need, do we need, do i have to, is it, help me understand, understand, teach me, guide me, walk me, show me how, "
      + "كيف, كيفية, شلون, ليش, ليه, لماذا, اشرح, اشرحلي, شنو معنى, شنو يعني, شنو الفرق, ما معنى, ما الفرق, ارشدني")
  /// "How" that asks for a figure, not for an explanation.
  static let figureHow = phrases(
    "how much, how many, how are we, how is business, how s business, how is my, how is our")

  // MARK: The day

  static let reportSaid = phrases(
    "daily report, what do i have today, what do we have today, report of the day, report of today, report for today, today s report, today report, todays report, morning report, my day, the day, what s new, whats new, what is new, brief me, briefing, daily brief, what happened, how are we doing, how is business, how s business, summary, تقرير اليوم, التقرير اليومي, ملخص اليوم, ملخص, شنو الجديد, ما الجديد, شنو صار, شنو عندي اليوم, ماذا لدي اليوم, وش عندي اليوم, شنو عندي, شخبار الشغل, شلون الشغل"
  )
  static let nextSaid = phrases(
    "what should i do, what do i do, what to do, what can i do, what next, what s next, whats next, next step, next steps, what needs me, what needs attention, needs my attention, do first, guide me, help me start, start my day, what is urgent, what s urgent, anything urgent, شنو اسوي, ماذا افعل, وش اسوي, الخطوة التالية, الخطوات التالية, ما التالي, شنو المطلوب, وش المطلوب, ايش المطلوب, ما المطلوب, شنو الحين, ابدأ يومي, ساعدني ابدأ, ارشدني, شنو المستعجل"
  )
  /// What may stand around those: anything else is asked about something of its own.
  static let dayFiller = filler.union(
    set(
      "give, tell, read, show, going, what, s, first, morning, evening, so, far, here, there, yesterday, next, then, maham, week, month, this, day, open, see, do, هي, هو, ما, شنو, وش, اول, شي, شيء, هالاسبوع, امس, مني, عطني, اعطني, ورني, افتح, شوف, اشوف"
    ))

  // MARK: Figures

  static let much = phrases(
    "how much, how many, what do, what is, what are, what s, whats, total, كم, شكثر, قد ايش, مجموع, اجمالي")
  static let cashSaid = phrases(
    "cash, in the bank, in bank, bank balance, money do we have, money do i have, money we have, cash balance, balance, رصيد البنك, رصيد, نقد, نقدي, بالبنك, في البنك, كاش, فلوس عندنا, عندنا فلوس, فلوس"
  )
  static let owedSaid = phrases(
    "owe us, owe me, owes us, owes me, owed to us, owed to me, who owes, who hasn t paid, who has not paid, who haven t paid, who didn t pay, who did not pay, clients have not paid, clients haven t paid, customers have not paid, customers haven t paid, clients owe, customers owe, unpaid invoices total, receivable, receivables, المستحق على العملاء, المستحق لنا, المستحق, لنا عند العملاء, على العملاء, نطلب, نطلبه, نطلبهم, منو ما دفع, منو ما سدد, منو اللي ما دفع, منو اللي ما سدد, من لم يدفع, المستحقات, ديون العملاء, لنا عند"
  )
  /// In Kuwait "يطلبنا" is said of someone we owe.
  static let weOweSaid = phrases(
    "we owe, do i owe, i owe, bills to pay, to pay, ندفع, علينا, نطلع حق الموردين, المستحق علينا, كم علي, company owe, company owes, يطلبنا, يطلبني, يطلبونا, يطلبوني"
  )
  static let salesSaid = phrases(
    "sales, sold, sell, revenue, invoiced, i invoice, we invoice, turnover, بعنا, بعت, مبيعاتنا, مبيعات, ايراد, ايرادات, دخلنا"
  )
  static let leaveSaid = phrases(
    "who is off, who s off, whos off, on leave, who is away, who s away, off today, من في اجازة, منو باجازة, منو في اجازة, باجازة, في اجازة, المجازين, مجاز, مجازين"
  )
  static let balanceSaid = phrases(
    "balance, owe, owes, owed, statement, statement of account, رصيد, عليه, عليها, يطلب, نطلب, باقي على, كشف حساب, كم على, المتبقي, على"
  )
  static let paySaid = phrases("pay, paid, payed, دفع, دفعت, دفعوا, سدد, سددت, سددوا, حول, حولت")
  static let leftSaid = set("balance, left, remaining, remain, رصيد, متبقي, المتبقي, باقي, الباقي, بقى")
  static let contactSaid = phrases(
    "email address, email, phone number, phone, mobile, whatsapp number, whatsapp, number, address, contact, contact details, ايميل, رقم تلفون, رقم, تلفون, موبايل, عنوان, واتساب, رقم الواتساب, call, اتصل, كلم, دق على"
  )
  static let summarySaid = phrases("summary, summary of, update, overview, details, ملخص, تفاصيل")
  static let lastSaid = set("last, latest, recent, اخر, الاخيرة, الاخير")
  /// Words of any question about the company, which say nothing of what is asked.
  static let quiet = set(
    "a, an, the, of, in, on, at, to, for, from, by, with, and, or, our, my, we, i, us, me, you, your, it, its, is, are, was, were, be, been, am, do, does, did, have, has, had, there, this, that, these, those, any, some, all, every, much, many, how, what, which, who, whose, s, whats, whos, tell, know, let, money, amount, amounts, total, totals, sum, value, worth, altogether, overall, currently, still, yet, far, so, exactly, anything, something, please, also, just, as, their, they, them, his, her, he, she, company, business, figure, doing, going, made, make, each, "
      + "من, الى, في, علي, على, عن, ب, ل, لي, لنا, هو, هي, هم, احنا, انا, اللي, هذا, هذي, هذه, هاذي, كل, جميع, مجموع, اجمالي, كم, شكثر, شنو, وش, ايش, قد, منو, من, هل, ما, عندي, عندنا, عند, فلوس, مبلغ, المبلغ, قيمة, القيمة, لحد, للحين, باقي, الباقي, فيه, في, اكو, صار, كان, كانت, عدد, يا, و, ان, حق, لدينا, لدي, الشركة, شركتنا"
  )
  /// Around a list asked for: "how many invoices did we send".
  static let actions = set(
    "send, sent, issue, issued, create, created, make, made, receive, received, get, got, add, added, left, waiting, pending, need, attention, ارسلنا, سوينا, استلمنا, باقي"
  )
  static let newestFirst = phrases("last, latest, recent, اخر")
  /// Around a list, saying nothing it can be opened on.
  static let listWords = set(
    "list, page, screen, section, level, levels, waiting, pending, due, records, ones, تنتظر, تنتظرني, ناطرتني, صفحة, قائمة, شاشة, قسم, المنتظرة, المعلقة, المستحقة, مستحقة"
  )
  /// "Delete everything": no one record.
  static let allOfIt = set("everything, all, it, this, that, these, those, them, thing, things, شي, شيء, هذا, هذي, هذه")
  static let dueWords = set("due, now, long, very, already, جدا")
  static let clientWords = set(
    "client, customer, clients, customers, عميل, عميلة, زبون, عملاء, زبائن, العملاء, الزبائن, العميل, الزبون")
  static let vendorWords = set(
    "vendor, vendors, supplier, suppliers, bill, bills, invoice, invoices, مورد, موردين, الموردين, للموردين, للمورد, المورد, فواتير, الفواتير, فاتورة, الفاتورة"
  )
  static let everyone = set("everyone, everybody, anyone, anybody, people, person, الناس, احد, واحد, شخص")

  // MARK: When

  static let now = phrases("now, right now, at the moment, today, currently, اليوم, الحين, الان, حاليا")
  static let thisMonth = phrases("this month, هذا الشهر, هالشهر, هذا الشهر, الشهر هذا, الشهر الحالي")
  /// Not over yet: what is to be paid by then is the same.
  static let ahead = phrases(
    "this week, next week, tomorrow, next month, هالاسبوع, هذا الاسبوع, الاسبوع القادم, الاسبوع الجاي, الشهر الجاي, باجر, بكرة"
  )
  static let otherTimes = phrases(
    "last month, last year, this year, last week, yesterday, this quarter, last quarter, quarter, year, week, last 30 days, before, الشهر الماضي, الشهر اللي طاف, الشهر اللي فات, الشهر اللي راح, الشهر السابق, السنة, هالسنة, هذه السنة, هذي السنة, السنة الماضية, السنة اللي طافت, السنة اللي فاتت, السنة اللي راحت, العام, هذا العام, العام الماضي, امس, البارح, البارحة, الاسبوع, الاسبوع الماضي, الاسبوع اللي طاف, الاسبوع اللي راح, الاسبوع اللي فات"
  )
  static let weekSaid = phrases("this week, week, هذا الاسبوع, هالاسبوع, الاسبوع")

  static let states: [(state: String, words: [[String]])] = [
    ("overdue", phrases("overdue, late, past due, متأخر, متأخرة, متأخرين, متاخرات, فات موعدها, فايت موعدها")),
    (
      "unpaid",
      phrases(
        "unpaid, not paid, outstanding, open, due, غير مدفوعة, غير المدفوعة, ما اندفعت, مو مدفوعة, المستحقة, مستحقة, لم تدفع"
      )
    ),
    ("draft", phrases("draft, drafts, مسودة, مسودات")), ("paid", phrases("paid, مدفوعة")),
    ("accepted", phrases("accepted, مقبولة")), ("expired", phrases("expired, منتهية")),
  ]
  static let late = states[0].words
  /// Before a verb, it didn't happen ("hasn't paid").
  static let negations = set(
    "not, never, t, cannot, been, be, hasnt, havent, hadnt, didnt, doesnt, dont, wasnt, werent, isnt, arent, wont, cant, couldnt, wouldnt, shouldnt, ما, لم, مو, مب, غير"
  )
  /// The states each list can be opened on.
  static let listStates: [String: Set<String>] = [
    "/invoices": ["overdue", "unpaid", "draft", "paid"], "/bills": ["overdue", "unpaid", "draft", "paid"],
    "/quotes": ["draft", "accepted", "expired"], "/proformas": ["draft", "accepted", "expired"],
    "/sales-orders": ["draft"], "/purchase-orders": ["draft"], "/credits": ["draft"], "/vendor-credits": ["draft"],
    "/delivery-notes": ["draft"],
  ]
  /// "Over 500 KD", "from last month": a list can't be asked for it, it is opened as it is.
  static let comparing = set(
    "over, above, under, below, more, less, than, between, since, اكثر, اكبر, اقل, اصغر, فوق, تحت, بين")

  // MARK: Words to write

  static let writeVerbs = set(
    "write, draft, prepare, compose, make, create, send, اكتب, اكتبلي, حضر, جهز, سوي, ارسل, دز, طرش")
  static let texts = phrases(
    "message, email, e-mail, reply, apology, text, note to, paragraph, post, announcement, contract, agreement, description, job description, terms, terms and conditions, policy, speech, caption, رسالة, رد, اعتذار, نص, ايميل, إعلان, منشور, عقد, وصف, شروط, سياسة, اتفاقية"
  )

  // MARK: Days

  static let weekdays: [(day: Int, words: [[String]])] = [
    (1, phrases("on sunday, sunday, يوم الاحد, الأحد")), (2, phrases("on monday, monday, يوم الاثنين, الاثنين")),
    (3, phrases("on tuesday, tuesday, يوم الثلاثاء, الثلاثاء")),
    (4, phrases("on wednesday, wednesday, يوم الاربعاء, الأربعاء")),
    (5, phrases("on thursday, thursday, يوم الخميس, الخميس")), (6, phrases("on friday, friday, يوم الجمعة, الجمعة")),
    (7, phrases("on saturday, saturday, يوم السبت, السبت")),
  ]
}
