import MahamKit
import SwiftUI

// What Today says needs you: papers and deadlines (for those who open Maham
// Compliance) and the money topics (cheques, bills, overdue invoices), from
// the company's records here, with the web's rules (`src/alerts/collect.ts`).

/// One thing that needs attention.
struct HomeAlert: Identifiable {
  /// In the web's order (`ALERT_TOPICS`).
  enum Topic: String, CaseIterable { case documents, deadlines, cheques, bills, invoices }

  let topic: Topic
  let key: String
  let date: String
  let daysLeft: Int
  let red: Bool
  let title: String
  let status: String
  let detail: String
  let amount: String
  /// The amount and its currency, to add several up; nil for a paper or a deadline.
  var value: Double?
  var currency: String?
  let route: Route

  var id: String { key }

  /// `TOPIC_PAGES`: where the whole list of a topic is.
  static func page(_ topic: Topic) -> String {
    switch topic {
    case .documents: "/compliance/documents"
    case .deadlines: Route.complianceCalendar.path
    case .cheques: "/cheques"
    case .bills: "/bills?status=unpaid"
    case .invoices: "/invoices?status=overdue"
    }
  }
}

/// The web's alert collectors for the money topics, over the mirror.
@MainActor
enum HomeAlerts {
  /// Bills and cheques due within this many days count.
  static let dueWindow = 7

  /// `homeAlerts(data, today, topics)`: the topics of the apps the person may open.
  static func collect(
    _ one: OneData, today: String = ISODates.today(), books: Bool = true, compliance: Bool = false, people: Bool = false
  ) -> [HomeAlert] {
    let format = one.format
    var alerts: [HomeAlert] = []
    if compliance {
      let register = SuRegister(one, today: today)
      alerts += documents(register, format: format, today: today, people: people)
      alerts += deadlines(register, one: one, format: format, today: today, people: people)
    }
    if books {
      alerts += cheques(one, format: format, today: today)
      alerts += bills(one, format: format, today: today)
      alerts += invoices(one, format: format, today: today)
    }
    // Red first, then by date and key (`homeAlerts`).
    return alerts.sorted { a, b in
      if a.red != b.red { return a.red }
      if a.date != b.date { return a.date < b.date }
      return a.key < b.key
    }
  }

  private static func isOpen(_ doc: JSONValue) -> Bool {
    let status = doc.str("status")
    return (status == "sent" || status == "partial") && (doc.obj("totals")?.num("balance") ?? 0) > 0
  }

  private static func daysText(_ daysLeft: Int) -> String {
    if daysLeft == 0 { return t("Today") }
    if daysLeft > 0 { return tp(daysLeft, "In {count} day", "In {count} days") }
    return tp(-daysLeft, "{count} day ago", "{count} days ago")
  }

  private static func days(_ from: String, _ to: String) -> Int {
    ISODates.daysBetween(from, to) ?? 0
  }

  /// `documentAlerts`: papers at a reminder or expired. An employee's own papers,
  /// and confidential ones, only for those who see People.
  private static func documents(_ register: SuRegister, format: CompanyFormat, today: String, people: Bool)
    -> [HomeAlert]
  {
    var alerts: [HomeAlert] = []
    // `loadHomeAlertData`: without People, no employee's papers and no stored
    // paper of an employee or kept confidential (`!d.employeeId && d.confidential !== true`).
    let hidden: Set<String> =
      people
      ? []
      : Set(
        register.documents
          .filter { !($0["employeeId"]?.string ?? "").isEmpty || $0["confidential"]?.bool == true }
          .map(\.rid))
    for entry in register.entries {
      guard let expiry = entry.expiryDate, !expiry.isEmpty else { continue }
      if !people {
        if entry.employeeId != nil { continue }
        if let id = entry.recordId, hidden.contains(id) { continue }
      }
      let info = SuCompliance.expiry(expiry, entry.reminderDays, on: today)
      guard let daysLeft = info.daysLeft else { continue }
      let owner = register.owner(entry)
      let title = [SuCompliance.title(entry), owner].filter { !$0.isEmpty }.joined(separator: " · ")
      let route: Route = people && entry.employeeId != nil ? .employee(id: entry.employeeId ?? "") : .complianceDocuments
      if info.status == .valid {
        // Renewed without its new copy (#18), once the company asks for it.
        guard let copy = register.newCopies[entry.key] else { continue }
        alerts.append(
          HomeAlert(
            topic: .documents, key: "documents:\(entry.key):\(expiry):noscan", date: copy.due,
            daysLeft: -days(copy.due, today), red: false, title: title, status: t("New copy missing"),
            detail: t("Renewed until {date}. Upload the new copy in the app.", ["date": format.date(expiry)]),
            amount: "", route: route))
        continue
      }
      let expired = info.status == .expired
      alerts.append(
        HomeAlert(
          topic: .documents, key: "documents:\(entry.key):\(expiry):\(expired ? "expired" : "soon")", date: expiry,
          daysLeft: daysLeft, red: expired || daysLeft <= 7, title: title,
          status: expired ? t("Expired") : (daysLeft == 0 ? t("Expires today") : tp(daysLeft, "Expires in {count} day", "Expires in {count} days")),
          detail: expired
            ? "\(t("Expired on {date}", ["date": format.date(expiry)])) · \(daysText(daysLeft))"
            : t("Expires on {date}", ["date": format.date(expiry)]),
          amount: "", route: route))
    }
    return alerts
  }

  /// `deadlineAlerts`: statutory deadlines overdue or due within two weeks.
  private static func deadlines(
    _ register: SuRegister, one: OneData, format: CompanyFormat, today: String, people: Bool
  ) -> [HomeAlert] {
    let marks = Set(one.records(.complianceMarks).map { $0.str("key") })
    let since = SuDeadlines.overdueSince(register.company?.str("createdAt") ?? "", from: today)
    var context = SuDeadlines.context(register)
    if !people {
      // `loadHomeAlertData` reads no employee without People: PIFSS is due
      // only for a registered employer, never for the insured staff it can't see.
      let employer = KuwaitRules.kuwaitProfile(register.company).str("pifssEmployerNumber")
      context.pifss = !employer.trimmingCharacters(in: .whitespaces).isEmpty
    }
    let items = SuDeadlines.calendar(
      context, entries: [], marks: marks, from: today, days: 14, overdueSince: since)
    return items.compactMap { item -> HomeAlert? in
      guard let deadline = item.deadline, item.status == .overdue || item.status == .dueSoon else { return nil }
      let overdue = item.status == .overdue
      let period: String
      if deadline.monthly {
        let pattern: Format.DateFormat = "MMMM yyyy"
        period = t("For {month}", ["month": Format.date("\(deadline.period)-01", format: pattern, locale: format.locale)])
      } else {
        period = t("Year ended {date}", ["date": format.date(deadline.period)])
      }
      return HomeAlert(
        topic: .deadlines, key: "deadlines:\(item.key):\(overdue ? "overdue" : "soon")", date: item.dueDate,
        daysLeft: item.daysLeft, red: overdue, title: t(deadline.title, deadline.vars),
        status: overdue ? t("Overdue") : daysText(item.daysLeft),
        detail: "\(t("Due {date}", ["date": format.date(item.dueDate)])) · \(period)", amount: "",
        route: .complianceCalendar)
    }
  }

  private static func cheques(_ one: OneData, format: CompanyFormat, today: String) -> [HomeAlert] {
    let windowEnd = ISODates.addDays(today, dueWindow - 1)
    var alerts: [HomeAlert] = []
    for payment in one.records(.payments) {
      guard !payment.flag("voided"), payment.str("method") == "cheque", let cheque = payment.obj("cheque") else {
        continue
      }
      let status = cheque.str("status")
      guard status == "held" || status == "deposited" else { continue }
      let received = payment.str("direction") != "out"
      let date = cheque.str("date")
      let late = received && status == "held" && date < today
      let due = date >= today && date <= windowEnd && (!received || status == "held")
      guard late || due else { continue }
      let daysLeft = days(today, date)
      let number = cheque.text("number") ?? "—"
      let name = cheque.text("drawer") ?? one.contactName(payment.text("clientId"))
      let title =
        name.isEmpty
        ? t("Cheque {number}", ["number": number])
        : (received
          ? t("Cheque {number} from {name}", ["number": number, "name": name])
          : t("Cheque {number} to {name}", ["number": number, "name": name]))
      var detail: [String] = []
      if !late { detail.append(received ? t("To deposit") : t("To be cashed")) }
      if let bank = cheque.text("bank") { detail.append(bank) }
      detail.append(t("Dated {date}", ["date": format.date(date)]))
      alerts.append(
        HomeAlert(
          topic: .cheques, key: "cheques:\(payment.rid):\(date):\(late ? "late" : "due")", date: date,
          daysLeft: daysLeft, red: late || date == today, title: title,
          status: late ? t("Not deposited yet") : daysText(daysLeft), detail: detail.joined(separator: " · "),
          amount: format.money(payment.num("amount"), payment.text("currency")), value: payment.num("amount"),
          currency: payment.text("currency") ?? format.currency,
          route: .payment(received ? .received : .made, id: payment.rid)))
    }
    return alerts
  }

  private static func bills(_ one: OneData, format: CompanyFormat, today: String) -> [HomeAlert] {
    let windowEnd = ISODates.addDays(today, dueWindow - 1)
    var alerts: [HomeAlert] = []
    for doc in one.records(.documents) where doc.str("type") == "bill" && isOpen(doc) {
      let due = doc.text("dueDate") ?? doc.str("issueDate")
      guard due <= windowEnd else { continue }
      let overdue = due < today
      let daysLeft = days(today, due)
      let number = doc.text("vendorReference") ?? doc.str("number")
      let vendor = one.contactName(doc.text("clientId"))
      alerts.append(
        HomeAlert(
          topic: .bills, key: "bills:\(doc.rid):\(due):\(overdue ? "overdue" : "due")", date: due,
          daysLeft: daysLeft, red: overdue,
          title: vendor.isEmpty
            ? t("Bill {number}", ["number": number])
            : t("Bill {number} · {vendor}", ["number": number, "vendor": vendor]),
          status: overdue ? tp(-daysLeft, "{count} day late", "{count} days late") : daysText(daysLeft),
          detail: t("Due {date}", ["date": format.date(due)]),
          amount: format.money(doc.obj("totals")?.num("balance") ?? 0, doc.text("currency")),
          value: doc.obj("totals")?.num("balance") ?? 0, currency: doc.text("currency") ?? format.currency,
          route: .purchaseDocument(.bill, id: doc.rid)))
    }
    return alerts
  }

  private static func invoices(_ one: OneData, format: CompanyFormat, today: String) -> [HomeAlert] {
    var alerts: [HomeAlert] = []
    for doc in one.records(.documents) where doc.str("type") == "invoice" && isOpen(doc) {
      guard let due = doc.text("dueDate"), due < today else { continue }
      let daysLeft = days(today, due)
      let client = one.contactName(doc.text("clientId"))
      let number = doc.str("number")
      alerts.append(
        HomeAlert(
          topic: .invoices, key: "invoices:\(doc.rid):\(due)", date: due, daysLeft: daysLeft, red: true,
          title: client.isEmpty
            ? t("Invoice {number}", ["number": number])
            : t("Invoice {number} · {client}", ["number": number, "client": client]),
          status: tp(-daysLeft, "{count} day overdue", "{count} days overdue"),
          detail: t("Due {date}", ["date": format.date(due)]),
          amount: format.money(doc.obj("totals")?.num("balance") ?? 0, doc.text("currency")),
          value: doc.obj("totals")?.num("balance") ?? 0, currency: doc.text("currency") ?? format.currency,
          route: .salesDocument(.invoice, id: doc.rid)))
    }
    return alerts
  }
}

/// One row of "Needs you": a matter with everything in it.
struct NeedsYouLine: Identifiable {
  let topic: HomeAlert.Topic
  let title: String
  let subtitle: String
  let red: Bool
  /// The record itself when there is one, else the list.
  let route: Route?
  let path: String

  var id: String { topic.rawValue }

  var icon: Icon {
    switch topic {
    case .documents: .fileBadge
    case .deadlines: .calendarClock
    case .cheques: .walletCards
    case .bills: .receipt
    case .invoices: .fileText
    }
  }

  /// The matters, the urgent ones first: one alert is said as it is, several
  /// are counted, with what they come to when it is money of one currency.
  @MainActor
  static func lines(_ alerts: [HomeAlert], format: CompanyFormat) -> [NeedsYouLine] {
    var order: [HomeAlert.Topic] = []
    for alert in alerts where !order.contains(alert.topic) { order.append(alert.topic) }
    return order.map { topic in
      let found = alerts.filter { $0.topic == topic }
      let red = found.contains { $0.red }
      if found.count == 1, let only = found.first {
        let words = [only.amount, only.status].filter { !$0.isEmpty }.joined(separator: " · ")
        return NeedsYouLine(
          topic: topic, title: only.title, subtitle: words, red: red, route: only.route, path: HomeAlert.page(topic))
      }
      let first = found.first.map { "\($0.title) · \($0.status)" } ?? ""
      return NeedsYouLine(
        topic: topic, title: count(topic, found.count), subtitle: total(found, format: format) ?? first, red: red,
        route: nil, path: HomeAlert.page(topic))
    }
  }

  private static func count(_ topic: HomeAlert.Topic, _ n: Int) -> String {
    switch topic {
    case .documents: tp(n, "{count} paper to renew", "{count} papers to renew")
    case .deadlines: tp(n, "{count} deadline", "{count} deadlines")
    case .cheques: tp(n, "{count} cheque to see to", "{count} cheques to see to")
    case .bills: tp(n, "{count} bill to pay", "{count} bills to pay")
    case .invoices: tp(n, "{count} overdue invoice", "{count} overdue invoices")
    }
  }

  /// What the alerts come to, decimal and rounded as the website does; nil
  /// for papers, or when they are in more than one currency. Cheques go both
  /// ways, so theirs are not added up.
  @MainActor
  private static func total(_ alerts: [HomeAlert], format: CompanyFormat) -> String? {
    guard alerts.first?.topic != .cheques, let currency = alerts.first?.currency,
      alerts.allSatisfy({ $0.currency == currency })
    else { return nil }
    return format.money(HomeMoney.sum(alerts.compactMap(\.value), currency: currency), currency)
  }
}

/// "Needs you": one row for each matter, or that nothing does.
struct NeedsYouSection: View {
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let one = model.one
    let books = suite.access(.books).canOpen
    let compliance = suite.access(.compliance).canOpen
    let people = suite.opensPeople
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    // Once per day, access and change of the records, not at each draw (a sync's tick).
    let lines = one.memo("today.lines|\(ISODates.today())|\(books)|\(compliance)|\(people)|\(language)") {
      NeedsYouLine.lines(
        HomeAlerts.collect(one, books: books, compliance: compliance, people: people), format: one.format)
    }
    let approvals = self.approvals
    GroupedSection(t("Needs you")) {
      // Still downloading (or the download failed): the progress or Try again, never "all clear".
      if suLoading(model, empty: lines.isEmpty && approvals.count == 0) {
        DataLoadingRow()
      } else if lines.isEmpty && approvals.count == 0 {
        GroupedRowLabel(title: t("Nothing needs attention right now."), icon: .circleCheck, tint: .green)
          .accessibilityElement(children: .combine)
      } else {
        if approvals.count > 0 {
          GroupedRow(
            approvals.approver ? t("Waiting for your approval") : t("Your requests still waiting"),
            icon: .clipboardCheck, tint: .green, badge: approvals.count
          ) { router.push(.approvals) }
        }
        ForEach(lines) { line in
          GroupedRow(line.title, subtitle: line.subtitle, icon: line.icon, tint: line.red ? .red : .amber) {
            if let route = line.route { router.push(route) } else { router.push(path: line.path) }
          }
        }
      }
    }
  }

  /// Requests waiting for this approver, or this person's own still waiting
  /// (`approvalsWaiting(requests.filter(requestShownTo), { approver, userId })`).
  private var approvals: (count: Int, approver: Bool) {
    let one = model.one
    guard let link = one.writeLink else { return (0, false) }
    let approver = DcApprovals.approverOf(link)
    // `requestShownTo(request, link)`: a pay run's or a letter's request
    // isn't counted for someone Maham People isn't open to (their role, or
    // the owner turned it off for them), as Approvals leaves it out.
    let closed = !OwnerLimits.opensPeople(model)
    let count = one.records(.approvals).filter { request in
      request.str("status") == "pending" && PmApprovals.requestShownTo(request, peopleClosed: closed)
        && (approver || request.str("requestedBy") == link.userId)
    }.count
    return (count, approver)
  }
}

/// Sums of the company's records, decimal and rounded to the currency's precision, as the web's.
@MainActor
enum HomeMoney {
  static func sum(_ amounts: [Double], currency: String) -> Double {
    let total = amounts.reduce(Decimal(0)) { $0 + Money.dec($1) }
    return NSDecimalNumber(decimal: Money.round(total, Money.precision(currency))).doubleValue
  }

  /// The balance still open on sent or part-paid documents of a type, in the company's currency.
  static func open(_ type: String, _ one: OneData) -> Double {
    let base = one.format.currency
    let amounts = one.records(.documents)
      .filter { doc in
        let status = doc.str("status")
        return doc.str("type") == type && (status == "sent" || status == "partial")
          && (doc.obj("totals")?.num("balance") ?? 0) > 0 && (doc.text("currency") ?? base) == base
      }
      .map { $0.obj("totals")?.num("balance") ?? 0 }
    return sum(amounts, currency: base)
  }

  /// Received cheques not yet taken to the bank.
  static func inHand(_ one: OneData) -> Double {
    let base = one.format.currency
    let amounts = one.records(.payments)
      .filter { payment in
        !payment.flag("voided") && payment.str("direction") != "out"
          && (payment.text("currency") ?? base) == base && payment.obj("cheque")?.str("status") == "held"
      }
      .map { $0.num("amount") }
    return sum(amounts, currency: base)
  }

  /// The bank and cash accounts in use, together, from the ledger (in its smallest unit).
  static func cash(_ one: OneData) -> Int { cash(one.acBooks) }

  /// The same, with the ledger worked out off the main thread.
  static func cashPrepared(_ one: OneData) async -> Int { cash(await AcBooksCache.prepared(one)) }

  private static func cash(_ books: AcBooks) -> Int {
    let accounts = Set(books.accounts.filter { $0.type == "asset_cash" && !$0.archived }.map(\.id))
    return books.lines.reduce(0) { accounts.contains($1.accountId) ? $0 + $1.amount : $0 }
  }
}

/// "Money": the bank and cash, what is owed to the company, its bills to pay
/// and the cheques in hand, in its own currency.
struct MoneySection: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  /// The bank and cash, worked out from the whole ledger once the screen is up.
  @State private var cash: Int?

  var body: some View {
    let one = model.one
    let format = one.format
    GroupedSection(t("Money")) {
      // Zeros while the records are still on their way would read as nothing owed.
      if suLoading(model, empty: true) {
        DataLoadingRow()
      } else {
        let owed = one.memo("today.owed") { HomeMoney.open("invoice", one) }
        let bills = one.memo("today.bills") { HomeMoney.open("bill", one) }
        let cheques = one.memo("today.cheques") { HomeMoney.inHand(one) }
        GroupedRow(t("Cash and bank"), value: cash.map { format.acMoney($0) } ?? "…", icon: .landmark, tint: .green) {
          router.push(.banking)
        }
        GroupedRow(t("Owed to you"), value: format.money(owed), icon: .arrowDownLeft, tint: .primary) {
          router.push(path: "/reports/aging")
        }
        GroupedRow(t("Bills to pay"), value: format.money(bills), icon: .arrowUpRight, tint: .amber) {
          router.push(path: "/bills?status=unpaid")
        }
        if cheques > 0 {
          GroupedRow(t("Cheques in hand"), value: format.money(cheques), icon: .walletCards, tint: .teal) {
            router.push(path: "/cheques")
          }
        }
      }
    }
    // After the first drawing, and once changes stop coming in for a moment (a sync brings many).
    .task(id: "\(one.companyId ?? "")#\(one.revision)#\(one.phase == .ready)") {
      guard one.hasData else { return }
      try? await Task.sleep(for: .milliseconds(cash == nil ? 150 : 700))
      guard !Task.isCancelled else { return }
      let now = await HomeMoney.cashPrepared(one)
      if !Task.isCancelled { cash = now }
    }
    // Another company's cash is never shown for this one.
    .onChange(of: one.companyId) { _, _ in cash = nil }
  }
}
