import Foundation
import MahamKit
import Observation

// The day as the assistant tells it: a few facts and what to do next, the
// most urgent first, each with one button that does it. Worked out on the
// phone from the company's records here; nothing is sent anywhere for it.

/// One thing the assistant offers, and what its button does.
struct AssistantStep: Identifiable {
  enum Act {
    case path(String)
    case route(Route)
    /// An invoice's page with its email, reminder or WhatsApp open, to check and send.
    case send(document: String, DcSendState.Mode)
    /// A new record's form, filled in; `contact` is the client's, vendor's or employee's id when it is known.
    case create(AssistantDraft, contact: String?)
    case task(String)
    /// An employee of another company, a file or an item, as search opens them.
    case found(SearchEntry)
    /// Said to the assistant.
    case ask(String)
    /// One step at a time.
    case guide
  }

  let id: String
  let title: String
  var detail = ""
  var button = ""
  let icon: Icon
  var tint: RowTint = .primary
  let act: Act
  /// The papers or deadlines one step stands for, by their own steps' ids.
  var covers: [String] = []

  /// What "Later" puts off: the step, or each of those it stands for, so that one that comes up
  /// after them still shows.
  var putsOff: [String] { covers.isEmpty ? [id] : covers }
}

/// What a button does. In Arabic these are other words than the statuses and names written the
/// same in English ("Open" is a status too, "Pay" a salary, "Record" a list).
@MainActor
enum AssistantVerb {
  static var open: String { LanguageStore.shared.isArabic ? "فتح" : "Open" }
  static var pay: String { LanguageStore.shared.isArabic ? "سداد" : "Pay" }
  static var record: String { LanguageStore.shared.isArabic ? "تسجيل" : "Record" }
}

/// A figure of the day, with the page it comes from.
struct AssistantFact: Identifiable {
  let id: String
  let title: String
  let value: String
  var detail: String?
  let icon: Icon
  var tint: RowTint = .primary
  var path: String?
}

/// What was done or put off, until when: kept on this iPhone for each person and company.
@MainActor
@Observable
final class AssistantLater {
  static let shared = AssistantLater()

  private static let prefix = "almail-assistant-later:"
  private var key = ""
  /// The step's id and the first day it shows again.
  private var until: [String: String] = [:]
  /// Moves with each change, for the steps worked out from what is put off.
  private(set) var version = 0

  /// Reads what this person put off in this company.
  func open(_ owner: String) {
    let next = Self.prefix + owner
    guard next != key else { return }
    key = next
    until = UserDefaults.standard.dictionary(forKey: next) as? [String: String] ?? [:]
    version += 1
  }

  func hides(_ id: String, today: String) -> Bool { until[id].map { $0 > today } ?? false }

  /// Not shown again for so many days: until tomorrow, or longer for a client just reminded.
  func putOff(_ id: String, days: Int = 1, today: String = ISODates.today()) {
    putOff([id], days: days, today: today)
  }

  /// A step put off until tomorrow.
  func putOff(_ step: AssistantStep) { putOff(step.putsOff) }

  func putOff(_ ids: [String], days: Int = 1, today: String = ISODates.today()) {
    guard !key.isEmpty, !ids.isEmpty else { return }
    until = until.filter { $0.value > today }
    let day = ISODates.addDays(today, max(1, days))
    for id in ids { until[id] = day }
    UserDefaults.standard.set(until, forKey: key)
    version += 1
  }

  /// A client was reminded: not again tomorrow morning.
  func reminded(_ clientId: String) {
    if !clientId.isEmpty { putOff("remind:\(clientId)", days: 3) }
  }

  /// Signed out: nothing of anyone's stays.
  func clear() {
    for old in UserDefaults.standard.dictionaryRepresentation().keys where old.hasPrefix(Self.prefix) {
      UserDefaults.standard.removeObject(forKey: old)
    }
    key = ""
    until = [:]
    version += 1
  }
}

@MainActor
enum AssistantDay {
  /// "user:company", whose conversation and day it is.
  static func owner(_ model: AppModel) -> String { "\(model.one.userId ?? ""):\(model.one.companyId ?? "")" }

  /// A company is open here, so there is something to help with.
  static func hasCompany(_ model: AppModel) -> Bool { model.one.companyId != nil && model.one.company != nil }

  /// The records are here (not still on their way, which would read as nothing to do).
  static func ready(_ model: AppModel) -> Bool { model.one.hasData && !suLoading(model, empty: true) }

  // MARK: Words

  static func greeting(_ model: AppModel, now: Date = Date()) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = MahamDates.kuwait
    let hour = calendar.component(.hour, from: now)
    let hello = hour < 12 ? t("Good morning") : hour < 17 ? t("Good afternoon") : t("Good evening")
    let first = model.session?.user.fullName?.split(separator: " ").first.map(String.init) ?? ""
    return first.isEmpty ? hello : t("{greeting}, {name}", ["greeting": hello, "name": first])
  }

  /// How much there is to do. With nothing left but `later` things put off, or done and due again
  /// another day, it says so: not everything is up to date.
  static func summary(_ steps: [AssistantStep], later: Int = 0) -> String {
    if !steps.isEmpty { return tp(steps.count, "{count} thing needs you today.", "{count} things need you today.") }
    if later > 0 {
      return tp(
        later, "Nothing else for now. {count} thing will come back later.",
        "Nothing else for now. {count} things will come back later.")
    }
    return t("Nothing needs you right now. Everything is up to date.")
  }

  /// How many things to do are not among the `shown` ones: put off, or done and due again another day.
  static func later(_ model: AppModel, _ suite: SuiteState, shown: Int) -> Int {
    max(0, steps(model, suite, all: true).count - shown)
  }

  // MARK: What to do next

  /// What to do next, without what was done today or put off, unless `all` of it is asked for.
  static func steps(_ model: AppModel, _ suite: SuiteState, all: Bool = false) -> [AssistantStep] {
    let today = ISODates.today()
    let later = AssistantLater.shared
    let tasks = taskSteps(model)
    let company = hasCompany(model) ? companySteps(model, suite, today: today) : ([], [])
    return (company.0 + tasks.late + company.1 + tasks.today).filter { all || !later.hides($0.id, today: today) }
  }

  /// The company's: the urgent ones, then the rest.
  private static func companySteps(_ model: AppModel, _ suite: SuiteState, today: String)
    -> ([AssistantStep], [AssistantStep])
  {
    let one = model.one
    let books = suite.access(.books).canOpen
    let compliance = suite.access(.compliance).canOpen
    let people = suite.opensPeople
    let edits = suite.access(.books).canEdit
    let papers = suite.access(.compliance).canEdit
    let staff = people && suite.access(.people).canEdit
    // May change without any record changing.
    let approver = one.writeLink.map { DcApprovals.approverOf($0) } ?? false
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    let access = "\(books)|\(compliance)|\(people)|\(edits)|\(papers)|\(staff)|\(approver)"
    // Papers put off are left out of their one step, so it is worked out again when one is.
    let later = AssistantLater.shared
    return one.memo("assistant.steps|\(today)|\(access)|\(language)|\(later.version)") {
      var red: [AssistantStep] = []
      var rest: [AssistantStep] = []
      let waiting = pending(model)
      if !waiting.isEmpty {
        // Named by the newest request: put off, it shows again when another one comes.
        let newest = waiting.map { $0.str("requestedAt") }.max() ?? ""
        red.append(
          AssistantStep(
            id: "approvals:\(newest)",
            title: tp(
              waiting.count, "{count} request waiting for your approval", "{count} requests waiting for your approval"),
            detail: t("Approve or refuse each one."), button: t("Review"), icon: .clipboardCheck, tint: .green,
            act: .path("/approvals")))
      }
      let alerts = HomeAlerts.collect(one, books: books, compliance: compliance, people: people)
      // Each once: a company may have thousands of them.
      let topics = Dictionary(grouping: alerts, by: \.topic)
      let overdue = Dictionary(grouping: topics[.invoices] ?? []) { client(of: $0, one) }
      var clients = Set<String>()
      var counted = Set<HomeAlert.Topic>()
      for alert in alerts {
        var step: AssistantStep?
        switch alert.topic {
        case .invoices: step = invoice(alert, overdue, one: one, edits: edits, seen: &clients)
        case .bills: step = bill(alert, one: one, edits: edits)
        case .cheques:
          step = AssistantStep(
            id: alert.key, title: alert.title, detail: joined(alert.amount, alert.status), button: AssistantVerb.open,
            icon: .walletCards, tint: alert.red ? .red : .amber, act: .route(alert.route))
        case .documents, .deadlines:
          // Many papers or deadlines are one step: their list. Those put off stay out of it, so it
          // neither comes back when one of them is renewed nor hides one that comes up after.
          let same = (topics[alert.topic] ?? []).filter { !later.hides($0.key, today: today) }
          if same.count > 2 {
            guard counted.insert(alert.topic).inserted, let line = NeedsYouLine.lines(same, format: one.format).first
            else { continue }
            step = AssistantStep(
              id: "\(alert.topic.rawValue):many", title: line.title, detail: line.subtitle, button: AssistantVerb.open,
              icon: line.icon, tint: line.red ? .red : .amber, act: .path(line.path), covers: same.map(\.key))
          } else {
            let paper = alert.topic == .documents
            var renews = paper && papers
            if case .employee = alert.route { renews = paper && staff }
            step = AssistantStep(
              id: alert.key, title: alert.title, detail: alert.status, button: renews ? t("Renew") : AssistantVerb.open,
              icon: paper ? .fileBadge : .calendarClock, tint: alert.red ? .red : .amber, act: .route(alert.route))
          }
        }
        guard let step else { continue }
        if alert.red { red.append(step) } else { rest.append(step) }
      }
      return (red, rest)
    }
  }

  private static func joined(_ parts: String...) -> String { parts.filter { !$0.isEmpty }.joined(separator: " · ") }

  /// Whose invoice an alert is about; "" when it has no client.
  private static func client(of alert: HomeAlert, _ one: OneData) -> String {
    guard case .salesDocument(_, let id) = alert.route else { return "" }
    return one.record(.documents, id)?.str("clientId") ?? ""
  }

  /// A client's overdue invoices are one step: a reminder for the oldest.
  private static func invoice(
    _ alert: HomeAlert, _ overdue: [String: [HomeAlert]], one: OneData, edits: Bool, seen: inout Set<String>
  ) -> AssistantStep? {
    guard case .salesDocument(_, let id) = alert.route, let doc = one.record(.documents, id) else { return nil }
    let clientId = doc.str("clientId")
    guard clientId.isEmpty || seen.insert(clientId).inserted else { return nil }
    let name = one.contactName(clientId)
    let same = clientId.isEmpty ? [alert] : overdue[clientId] ?? [alert]
    var detail = joined(alert.amount, alert.status)
    if same.count > 1 {
      var amounts: [String: [Double]] = [:]
      for each in same { amounts[each.currency ?? one.format.currency, default: []].append(each.value ?? 0) }
      detail = joined(
        written(sums(amounts), one) ?? "", tp(same.count, "{count} overdue invoice", "{count} overdue invoices"))
    }
    let title = name.isEmpty ? alert.title : t("Remind {name} to pay", ["name": name])
    return AssistantStep(
      id: clientId.isEmpty ? alert.key : "remind:\(clientId)", title: title, detail: detail,
      button: edits ? t("Send reminder") : AssistantVerb.open, icon: .bellRing, tint: .red,
      act: edits ? .send(document: id, .email(reminder: true)) : .route(alert.route))
  }

  private static func bill(_ alert: HomeAlert, one: OneData, edits: Bool) -> AssistantStep {
    var act = AssistantStep.Act.route(alert.route)
    var button = AssistantVerb.open
    if edits, case .purchaseDocument(_, let id) = alert.route, let doc = one.record(.documents, id),
      let vendor = doc.text("clientId"), let amount = alert.value
    {
      act = .create(
        AssistantDraft(
          kind: "payment_out", name: one.contactName(vendor), amount: amount,
          currency: alert.currency ?? one.format.currency, document: id), contact: vendor)
      button = AssistantVerb.pay
    }
    return AssistantStep(
      id: alert.key, title: alert.title, detail: joined(alert.amount, alert.status), button: button, icon: .receipt,
      tint: alert.red ? .red : .amber, act: act)
  }

  /// Requests this person may decide.
  static func approvals(_ model: AppModel) -> Int { pending(model).count }

  private static func pending(_ model: AppModel) -> [JSONValue] {
    guard let link = model.one.writeLink, DcApprovals.approverOf(link) else { return [] }
    let closed = !OwnerLimits.opensPeople(model)
    return model.one.records(.approvals).filter {
      $0.str("status") == "pending" && PmApprovals.requestShownTo($0, peopleClosed: closed)
    }
  }

  private static func taskSteps(_ model: AppModel) -> (late: [AssistantStep], today: [AssistantStep]) {
    guard model.tasks.me != nil else { return ([], []) }
    let plan = model.tasks.plan
    let later = AssistantLater.shared
    let today = ISODates.today()
    // The first few of those not put off, so the ones after them get their turn.
    func shown(_ tasks: [TaskItem]) -> [TaskItem] {
      Array(tasks.filter { !later.hides("task:\($0.id)", today: today) }.prefix(5))
    }
    func step(_ task: TaskItem, late: Bool) -> AssistantStep {
      let due = task.dueAt.map {
        $0.formatted(
          Date.FormatStyle(date: late ? .abbreviated : .omitted, time: .shortened, locale: LanguageStore.shared.locale))
      }
      return AssistantStep(
        id: "task:\(task.id)", title: task.title,
        detail: due.map {
          late ? t("Task, was due {when}", ["when": $0]) : t("Task, due at {when}", ["when": $0])
        } ?? t("Task"),
        button: AssistantVerb.open, icon: .listChecks, tint: late ? .red : .blue, act: .task(task.id))
    }
    return (shown(plan.overdue).map { step($0, late: true) }, shown(plan.today).map { step($0, late: false) })
  }

  // MARK: The figures

  /// The day's facts; the bank and cash come from the whole ledger, worked out after (`cash`).
  static func facts(_ model: AppModel, _ suite: SuiteState, cash: Int?) -> [AssistantFact] {
    let one = model.one
    let format = one.format
    var facts: [AssistantFact] = []
    if suite.access(.books).canOpen {
      facts.append(
        AssistantFact(
          id: "cash", title: t("Cash and bank"), value: cash.map { format.acMoney($0) } ?? "…", icon: .landmark,
          tint: .green, path: "/banking"))
      // A row for each currency there is: just the company's own, for most.
      func currencies(_ amounts: [String: Double]) -> [String] {
        amounts.isEmpty ? [format.currency] : inOrder(amounts.keys, one)
      }
      let money = dayMoney(one)
      for currency in inOrder(money.received.keys, one) {
        facts.append(
          AssistantFact(
            id: "received:\(currency)", title: t("Received since yesterday"),
            value: format.money(money.received[currency] ?? 0, currency),
            detail: tp(money.payments[currency] ?? 0, "{count} payment", "{count} payments"), icon: .banknote,
            tint: .green, path: "/payments"))
      }
      let owed = open("invoice", one)
      let late = open("invoice", one, late: true)
      for currency in currencies(owed) {
        facts.append(
          AssistantFact(
            id: "owed:\(currency)", title: t("Clients owe you"), value: format.money(owed[currency] ?? 0, currency),
            detail: late[currency].map { t("{amount} of it is late", ["amount": format.money($0, currency)]) },
            icon: .arrowDownLeft, tint: .primary, path: "/reports/aging"))
      }
      let bills = open("bill", one)
      for currency in inOrder(bills.keys, one) {
        facts.append(
          AssistantFact(
            id: "bills:\(currency)", title: t("Bills to pay"), value: format.money(bills[currency] ?? 0, currency),
            icon: .arrowUpRight, tint: .amber, path: "/bills?status=unpaid"))
      }
      for currency in currencies(money.sales.merging(money.salesBefore) { now, _ in now }) {
        facts.append(
          AssistantFact(
            id: "sales:\(currency)", title: t("Invoiced this month"),
            value: format.money(money.sales[currency] ?? 0, currency),
            detail: money.salesBefore[currency].map {
              t("{amount} by this day last month", ["amount": format.money($0, currency)])
            },
            icon: .chartColumn, tint: .blue, path: "/invoices"))
      }
    }
    if suite.opensPeople {
      let away = onLeave(one)
      if !away.isEmpty {
        facts.append(
          AssistantFact(
            id: "leave", title: t("On leave today"), value: "\(away.count)",
            detail: away.prefix(4).joined(separator: LanguageStore.shared.isArabic ? "، " : ", "), icon: .calendarOff,
            tint: .violet, path: "/payroll/leave"))
      }
    }
    if model.tasks.me != nil {
      let plan = model.tasks.plan
      if !plan.today.isEmpty || !plan.overdue.isEmpty {
        facts.append(
          AssistantFact(
            id: "tasks", title: t("Your tasks today"), value: "\(plan.today.count)",
            detail: plan.overdue.isEmpty ? nil : tp(plan.overdue.count, "{count} is late", "{count} are late"),
            icon: .listChecks, tint: .teal, path: "tasks"))
      }
    }
    return facts
  }

  /// What is open with one contact in one currency.
  struct Owing: Hashable {
    let id: String
    let currency: String
    var amount = 0.0
  }

  /// Who owes the most ("invoice"), or is owed the most ("bill"): the company's own currency first,
  /// then the others.
  static func debtors(_ type: String, _ one: OneData, late: Bool = false) -> [Owing] {
    let base = one.format.currency
    let today = one.day
    return one.memo("assistant.debtors|\(type)|\(late)|\(today)") {
      var sums: [Owing: [Double]] = [:]
      for doc in one.records(.documents) where doc.str("type") == type {
        let status = doc.str("status")
        let balance = doc.obj("totals")?.num("balance") ?? 0
        guard status == "sent" || status == "partial", balance > 0 else { continue }
        if late, (doc.text("dueDate") ?? "9999") >= today { continue }
        sums[Owing(id: doc.str("clientId"), currency: doc.text("currency") ?? base), default: []].append(balance)
      }
      return sums.map {
        Owing(id: $0.key.id, currency: $0.key.currency, amount: HomeMoney.sum($0.value, currency: $0.key.currency))
      }
      .sorted { a, b in
        if a.currency != b.currency { return a.currency == base || (b.currency != base && a.currency < b.currency) }
        return a.amount == b.amount ? a.id < b.id : a.amount > b.amount
      }
    }
  }

  /// What is still to be paid on invoices or bills in each currency, of everyone or of one contact.
  static func open(_ type: String, _ one: OneData, late: Bool = false, of contact: String? = nil) -> [String: Double] {
    var amounts: [String: [Double]] = [:]
    for each in debtors(type, one, late: late) where contact == nil || each.id == contact {
      amounts[each.currency, default: []].append(each.amount)
    }
    return sums(amounts)
  }

  /// Each currency added up by itself; one that comes to nothing is left out.
  static func sums(_ amounts: [String: [Double]]) -> [String: Double] {
    var sums: [String: Double] = [:]
    for (currency, values) in amounts {
      let sum = HomeMoney.sum(values, currency: currency)
      if sum != 0 { sums[currency] = sum }
    }
    return sums
  }

  /// The company's own currency first, then the others by their code.
  static func inOrder(_ currencies: some Sequence<String>, _ one: OneData) -> [String] {
    let own = one.format.currency
    return currencies.sorted { a, b in
      if a == own || b == own { return a == own && b != own }
      return a < b
    }
  }

  /// "KD 1,250.000 + US$ 300.00"; nil when there is nothing.
  static func written(_ sums: [String: Double], _ one: OneData) -> String? {
    guard !sums.isEmpty else { return nil }
    let format = one.format
    return inOrder(sums.keys, one).map { format.money(sums[$0] ?? 0, $0) }.joined(separator: " + ")
  }

  static func dayMoney(_ one: OneData) -> DayMoney {
    one.memo("assistant.money|\(one.day)") { DayMoney(one) }
  }

  /// What came in and what was invoiced, in each currency.
  struct DayMoney {
    var received: [String: Double] = [:]
    /// How many payments that was.
    var payments: [String: Int] = [:]
    var sales: [String: Double] = [:]
    var salesBefore: [String: Double] = [:]

    @MainActor
    init(_ one: OneData, today: String = ISODates.today()) {
      let base = one.format.currency
      let yesterday = ISODates.addDays(today, -1)
      let month = String(today.prefix(7))
      let before = String(ISODates.addDays("\(month)-01", -1).prefix(7))
      let day = String(today.suffix(2))
      var sold: [String: [Double]] = [:]
      var soldBefore: [String: [Double]] = [:]
      for doc in one.records(.documents) where doc.str("type") == "invoice" {
        let status = doc.str("status")
        guard status != "draft", status != "void", status != "cancelled" else { continue }
        let currency = doc.text("currency") ?? base
        let total = doc.obj("totals")?.num("total") ?? 0
        let issued = doc.str("issueDate")
        if issued.hasPrefix(month), issued <= today { sold[currency, default: []].append(total) }
        // As far into last month as today is into this one.
        if issued.hasPrefix(before), issued.suffix(2) <= day { soldBefore[currency, default: []].append(total) }
      }
      var taken: [String: [Double]] = [:]
      for payment in one.records(.payments)
      where !payment.flag("voided") && payment.str("direction") != "out" && payment.str("method") != "credit_note" {
        let date = payment.str("date")
        guard date >= yesterday, date <= today else { continue }
        taken[payment.text("currency") ?? base, default: []].append(payment.num("amount"))
      }
      received = AssistantDay.sums(taken)
      payments = taken.mapValues(\.count)
      sales = AssistantDay.sums(sold)
      salesBefore = AssistantDay.sums(soldBefore)
    }
  }

  /// Who is on approved leave today, by name.
  static func onLeave(_ one: OneData) -> [String] {
    one.memo("assistant.leave|\(LanguageStore.shared.isArabic)") {
      let away = PeDirectory.awayOn(one.records(.leaveRecords).map(PeLeaveRecord.init), ISODates.today())
      return away.keys.compactMap { id in
        one.record(.employees, id).map { localName($0.str("name"), $0.text("nameAr")) }
      }.sorted()
    }
  }

  // MARK: Read aloud

  /// The report as it is read aloud: the greeting, the figures, then the first things to do.
  static func spoken(_ model: AppModel, facts: [AssistantFact], steps: [AssistantStep], later: Int = 0) -> String {
    var lines = [greeting(model)]
    for fact in facts where fact.value != "…" {
      lines.append([fact.title, fact.value, fact.detail].compactMap { $0 }.joined(separator: ", "))
    }
    lines.append(summary(steps, later: later))
    lines += steps.prefix(3).map { [$0.title, $0.detail].filter { !$0.isEmpty }.joined(separator: ", ") }
    return lines.joined(separator: ".\n")
  }
}
