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

  /// Reads what this person put off in this company.
  func open(_ owner: String) {
    let next = Self.prefix + owner
    guard next != key else { return }
    key = next
    until = UserDefaults.standard.dictionary(forKey: next) as? [String: String] ?? [:]
  }

  func hides(_ id: String, today: String) -> Bool { until[id].map { $0 > today } ?? false }

  /// Not shown again for so many days: until tomorrow, or longer for a client just reminded.
  func putOff(_ id: String, days: Int = 1, today: String = ISODates.today()) {
    guard !key.isEmpty else { return }
    until = until.filter { $0.value > today }
    until[id] = ISODates.addDays(today, max(1, days))
    UserDefaults.standard.set(until, forKey: key)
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

  static func summary(_ steps: [AssistantStep]) -> String {
    steps.isEmpty
      ? t("Nothing needs you right now. Everything is up to date.")
      : tp(steps.count, "{count} thing needs you today.", "{count} things need you today.")
  }

  // MARK: What to do next

  /// What to do next, without what was done today or put off.
  static func steps(_ model: AppModel, _ suite: SuiteState) -> [AssistantStep] {
    let today = ISODates.today()
    let later = AssistantLater.shared
    let tasks = taskSteps(model)
    let company = hasCompany(model) ? companySteps(model, suite, today: today) : ([], [])
    return (company.0 + tasks.late + company.1 + tasks.today).filter { !later.hides($0.id, today: today) }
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
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    return one.memo("assistant.steps|\(today)|\(books)|\(compliance)|\(people)|\(edits)|\(papers)|\(staff)|\(language)") {
      var red: [AssistantStep] = []
      var rest: [AssistantStep] = []
      let waiting = approvals(model)
      if waiting > 0 {
        red.append(
          AssistantStep(
            id: "approvals:\(today)",
            title: tp(waiting, "{count} request waiting for your approval", "{count} requests waiting for your approval"),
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
          // Many papers or deadlines are one step: their list.
          let same = topics[alert.topic] ?? []
          if same.count > 2 {
            guard counted.insert(alert.topic).inserted, let line = NeedsYouLine.lines(same, format: one.format).first
            else { continue }
            step = AssistantStep(
              id: "\(alert.topic.rawValue):\(same.count)", title: line.title, detail: line.subtitle, button: AssistantVerb.open,
              icon: line.icon, tint: line.red ? .red : .amber, act: .path(line.path))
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
    if same.count > 1, let currency = alert.currency, same.allSatisfy({ $0.currency == currency }) {
      let total = one.format.money(HomeMoney.sum(same.compactMap(\.value), currency: currency), currency)
      detail = joined(total, tp(same.count, "{count} overdue invoice", "{count} overdue invoices"))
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
  static func approvals(_ model: AppModel) -> Int {
    guard let link = model.one.writeLink, DcApprovals.approverOf(link) else { return 0 }
    let closed = !OwnerLimits.opensPeople(model)
    return model.one.records(.approvals).filter {
      $0.str("status") == "pending" && PmApprovals.requestShownTo($0, peopleClosed: closed)
    }.count
  }

  private static func taskSteps(_ model: AppModel) -> (late: [AssistantStep], today: [AssistantStep]) {
    guard model.tasks.me != nil else { return ([], []) }
    let plan = model.tasks.plan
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
    return (plan.overdue.prefix(5).map { step($0, late: true) }, plan.today.prefix(5).map { step($0, late: false) })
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
      let money = one.memo("assistant.money|\(one.day)") { DayMoney(one) }
      if money.receivedCount > 0 {
        facts.append(
          AssistantFact(
            id: "received", title: t("Received since yesterday"), value: format.money(money.received),
            detail: tp(money.receivedCount, "{count} payment", "{count} payments"), icon: .banknote, tint: .green,
            path: "/payments"))
      }
      facts.append(
        AssistantFact(
          id: "owed", title: t("Clients owe you"), value: format.money(money.owed),
          detail: money.late > 0 ? t("{amount} of it is late", ["amount": format.money(money.late)]) : nil,
          icon: .arrowDownLeft, tint: .primary, path: "/reports/aging"))
      if money.bills > 0 {
        facts.append(
          AssistantFact(
            id: "bills", title: t("Bills to pay"), value: format.money(money.bills), icon: .arrowUpRight, tint: .amber,
            path: "/bills?status=unpaid"))
      }
      facts.append(
        AssistantFact(
          id: "sales", title: t("Invoiced this month"), value: format.money(money.sales),
          detail: money.salesBefore > 0
            ? t("{amount} by this day last month", ["amount": format.money(money.salesBefore)]) : nil,
          icon: .chartColumn, tint: .blue, path: "/invoices"))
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

  /// The company's money on a day, in its own currency.
  struct DayMoney {
    var owed = 0.0
    var late = 0.0
    var bills = 0.0
    var received = 0.0
    var receivedCount = 0
    var sales = 0.0
    var salesBefore = 0.0

    @MainActor
    init(_ one: OneData, today: String = ISODates.today()) {
      let base = one.format.currency
      let yesterday = ISODates.addDays(today, -1)
      let month = String(today.prefix(7))
      let before = String(ISODates.addDays("\(month)-01", -1).prefix(7))
      let day = String(today.suffix(2))
      var lates: [Double] = []
      var sold: [Double] = []
      var soldBefore: [Double] = []
      for doc in one.records(.documents) where doc.str("type") == "invoice" && (doc.text("currency") ?? base) == base {
        let status = doc.str("status")
        guard status != "draft", status != "void", status != "cancelled" else { continue }
        let balance = doc.obj("totals")?.num("balance") ?? 0
        if status == "sent" || status == "partial", balance > 0, let due = doc.text("dueDate"), due < today {
          lates.append(balance)
        }
        let issued = doc.str("issueDate")
        if issued.hasPrefix(month), issued <= today { sold.append(doc.obj("totals")?.num("total") ?? 0) }
        // As far into last month as today is into this one.
        if issued.hasPrefix(before), issued.suffix(2) <= day { soldBefore.append(doc.obj("totals")?.num("total") ?? 0) }
      }
      var taken: [Double] = []
      for payment in one.records(.payments)
      where !payment.flag("voided") && payment.str("direction") != "out" && payment.str("method") != "credit_note"
        && (payment.text("currency") ?? base) == base
      {
        let date = payment.str("date")
        if date >= yesterday, date <= today { taken.append(payment.num("amount")) }
      }
      owed = HomeMoney.open("invoice", one)
      bills = HomeMoney.open("bill", one)
      late = HomeMoney.sum(lates, currency: base)
      received = HomeMoney.sum(taken, currency: base)
      receivedCount = taken.count
      sales = HomeMoney.sum(sold, currency: base)
      salesBefore = HomeMoney.sum(soldBefore, currency: base)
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
  static func spoken(_ model: AppModel, facts: [AssistantFact], steps: [AssistantStep]) -> String {
    var lines = [greeting(model)]
    for fact in facts where fact.value != "…" {
      lines.append([fact.title, fact.value, fact.detail].compactMap { $0 }.joined(separator: ", "))
    }
    lines.append(summary(steps))
    lines += steps.prefix(3).map { [$0.title, $0.detail].filter { !$0.isEmpty }.joined(separator: ", ") }
    return lines.joined(separator: ".\n")
  }
}
