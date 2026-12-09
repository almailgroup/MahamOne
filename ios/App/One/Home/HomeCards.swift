import MahamKit
import SwiftUI

// The home's cards under the launcher (`src/suite/home/index.tsx`): Needs
// attention, and At a glance; and each app's status line in the launcher.
// Papers and deadlines (for those who open Maham Compliance) and the money
// topics (cheques, bills, overdue invoices) come from the company's records
// here, with the web's rules (`src/alerts/collect.ts`).

/// One line of Needs attention.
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
  let route: Route

  var id: String { key }

  /// The topic's chip label (`TOPIC_LABELS`) and its page.
  var topicLabel: String { HomeAlert.label(topic) }

  static func label(_ topic: Topic) -> String {
    switch topic {
    case .documents: t("Papers and licences")
    case .deadlines: t("Deadlines")
    case .cheques: t("Cheques")
    case .bills: t("Bills to pay")
    case .invoices: t("Overdue invoices")
    }
  }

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
          amount: format.money(payment.num("amount"), payment.text("currency")),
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
          route: .salesDocument(.invoice, id: doc.rid)))
    }
    return alerts
  }
}

/// Needs attention: the topics as chips with their counts, up to eight
/// lines (red or amber), then "And N more".
struct NeedsAttentionCard: View {
  let alerts: [HomeAlert]
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  private static let maxLines = 8

  var body: some View {
    Card {
      CardHeader(t("Needs attention"))
      // Still downloading (or the download failed): the progress or Try again, never "all clear".
      if suLoading(model, empty: alerts.isEmpty) {
        DataLoadingRow()
      } else if alerts.isEmpty {
        VStack(spacing: 12) {
          IconView(.circleCheck, size: 32).foregroundStyle(palette[.emerald(600)])
          Text(t("Nothing needs attention right now."))
            .font(.web(14, .medium))
            .foregroundStyle(palette.slate(900))
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
      } else {
        VStack(alignment: .leading, spacing: 12) {
          FlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(topics, id: \.self) { topic in
              chip(topic)
            }
          }
          VStack(spacing: 0) {
            ForEach(Array(alerts.prefix(Self.maxLines).enumerated()), id: \.element.id) { index, alert in
              line(alert, first: index == 0)
            }
          }
          if alerts.count > Self.maxLines {
            Text(tp(alerts.count - Self.maxLines, "And {count} more.", "And {count} more."))
              .font(.web(12))
              .foregroundStyle(palette.slate(500))
          }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 16)
      }
    }
  }

  private var topics: [HomeAlert.Topic] {
    HomeAlert.Topic.allCases.filter { topic in alerts.contains { $0.topic == topic } }
  }

  private func chip(_ topic: HomeAlert.Topic) -> some View {
    let count = alerts.filter { $0.topic == topic }.count
    return Button {
      Haptics.play(.tap)
      router.go(path: HomeAlert.page(topic))
    } label: {
      HStack(spacing: 6) {
        Text(HomeAlert.label(topic)).foregroundStyle(palette.slate(700))
        Text(model.one.format.count(count)).foregroundStyle(palette.slate(500))
      }
      .font(.web(12, .medium))
      .padding(.horizontal, 12)
      .frame(minHeight: 36)
      .overlay(Capsule().strokeBorder(palette.slate(200), lineWidth: 1))
      .contentShape(Capsule())
    }
    .buttonStyle(PressedScale())
  }

  private func line(_ alert: HomeAlert, first: Bool) -> some View {
    Button {
      Haptics.play(.tap)
      router.push(alert.route)
    } label: {
      HStack(alignment: .center, spacing: 10) {
        IconView(icon(alert.topic), size: 16)
          .foregroundStyle(alert.red ? palette[.red(600)] : palette[.amber(600)])
        VStack(alignment: .leading, spacing: 2) {
          Text(alert.title)
            .font(.web(14, .medium))
            .foregroundStyle(palette.slate(800))
            .lineLimit(1)
          HStack(spacing: 0) {
            Text(alert.status).foregroundStyle(alert.red ? palette[.red(700)] : palette[.amber(700)])
            if !alert.detail.isEmpty {
              Text(verbatim: " · " + alert.detail).foregroundStyle(palette.slate(500))
            }
          }
          .font(.web(12))
          .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Text(alert.amount)
          .font(.web(14, .medium, tabular: true))
          .foregroundStyle(palette.slate(800))
          .environment(\.layoutDirection, .leftToRight)
      }
      .padding(.vertical, 10)
      .frame(minHeight: 52)
      .contentShape(Rectangle())
      .overlay(alignment: .top) {
        if !first { Rectangle().fill(palette.slate(100)).frame(height: 1) }
      }
    }
    .buttonStyle(.plain)
  }

  private func icon(_ topic: HomeAlert.Topic) -> Icon {
    switch topic {
    case .documents: .fileBadge
    case .deadlines: .calendarClock
    case .cheques: .walletCards
    case .bills: .receipt
    case .invoices: .fileText
    }
  }
}

/// At a glance: what is owed to the company, its bills to pay and the
/// cheques in hand, in its own currency.
struct AtAGlanceCard: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    Card {
      CardHeader(t("At a glance"))
      // Zeros while the records are still on their way would read as nothing owed.
      if suLoading(model, empty: true) {
        DataLoadingRow()
      } else {
        VStack(spacing: 0) {
          row(.handCoins, t("Owed to you"), format.money(open("invoice")), to: "/reports/aging", first: true)
          row(.receipt, t("Bills to pay"), format.money(open("bill")), to: "/bills?status=unpaid", first: false)
          row(.walletCards, t("Cheques in hand"), format.money(inHand), to: "/cheques", first: false)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
      }
    }
  }

  /// The balance still open on sent or part-paid documents of a type, in the company's currency.
  private func open(_ type: String) -> Double {
    let base = model.one.format.currency
    let amounts = model.one.records(.documents)
      .filter { doc in
        let status = doc.str("status")
        return doc.str("type") == type && (status == "sent" || status == "partial")
          && (doc.obj("totals")?.num("balance") ?? 0) > 0 && (doc.text("currency") ?? base) == base
      }
      .map { $0.obj("totals")?.num("balance") ?? 0 }
    return round(amounts)
  }

  /// Received cheques not yet taken to the bank.
  private var inHand: Double {
    let base = model.one.format.currency
    let amounts = model.one.records(.payments)
      .filter { payment in
        !payment.flag("voided") && payment.str("direction") != "out"
          && (payment.text("currency") ?? base) == base && payment.obj("cheque")?.str("status") == "held"
      }
      .map { $0.num("amount") }
    return round(amounts)
  }

  /// Sums as the web does: decimal, rounded to the currency's precision.
  private func round(_ amounts: [Double]) -> Double {
    let total = amounts.reduce(Decimal(0)) { $0 + Money.dec($1) }
    let rounded = Money.round(total, Money.precision(model.one.format.currency))
    return NSDecimalNumber(decimal: rounded).doubleValue
  }

  private func row(_ icon: Icon, _ label: String, _ value: String, to path: String, first: Bool) -> some View {
    Button {
      Haptics.play(.tap)
      router.go(path: path)
    } label: {
      HStack(spacing: 12) {
        IconView(icon, size: 16).foregroundStyle(palette.slate(400))
        Text(label)
          .font(.web(14))
          .foregroundStyle(palette.slate(700))
          .frame(maxWidth: .infinity, alignment: .leading)
        Text(value)
          .font(.web(14, .semibold, tabular: true))
          .foregroundStyle(palette.slate(900))
          .environment(\.layoutDirection, .leftToRight)
      }
      .frame(minHeight: 48)
      .contentShape(Rectangle())
      .overlay(alignment: .top) {
        if !first { Rectangle().fill(palette.slate(100)).frame(height: 1) }
      }
    }
    .buttonStyle(.plain)
  }
}

/// Each app's line in the launcher ("3 overdue invoices", "12 employees",
/// "2 need attention", "1 quote to follow up").
@MainActor
enum HomeStats {
  static func lines(_ one: OneData, suite: SuiteState, today: String = ISODates.today()) -> [SuiteAppID: String] {
    guard one.hasData else { return [:] }
    // While the company downloads (or its download failed), no "Nothing overdue" or "0 employees".
    switch one.phase {
    case .downloading, .failed: return [:]
    default: break
    }
    var result: [SuiteAppID: String] = [:]
    let overdue = one.records(.documents)
      .filter { $0.str("type") == "invoice" && DocRules.displayStatus($0, today: today) == "overdue" }
      .count
    let split = suite.apps.contains { $0.id == .sales }
    result[split ? .sales : .books] =
      overdue > 0 ? tp(overdue, "{count} overdue invoice", "{count} overdue invoices") : t("Nothing overdue")
    if suite.access(.people).canOpen {
      let staff = one.records(.employees).filter { $0.str("status") != "left" }.count
      result[.people] = tp(staff, "{count} employee", "{count} employees")
    }
    attention(one, suite: suite, split: split, today: today, into: &result)
    if split {
      let items = one.records(.products).filter { !$0.flag("archived") }.count
      result[.inventory] = tp(items, "{count} item", "{count} items")
    }
    if suite.access(.crm).canOpen {
      // `followUps(pipelineQuotes(quotes), today)`: Maham CRM's quotes to follow up.
      let waiting = SuPipeline.followUps(SuPipeline.quotes(one.records(.documents)), today: today).count
      result[.crm] =
        waiting > 0
        ? tp(waiting, "{count} quote to follow up", "{count} quotes to follow up") : t("No follow-ups due")
    }
    return result
  }

  /// The lines from Needs attention (`alerts`): Maham Compliance's papers
  /// and deadlines and, when Books is split in three, Maham Books' bills
  /// and cheques. Nothing before the role is known, and an employee's papers
  /// (or confidential ones) only for those who open People, as on the card.
  private static func attention(
    _ one: OneData, suite: SuiteState, split: Bool, today: String, into result: inout [SuiteAppID: String]
  ) {
    guard suite.roleKnown else { return }
    let compliance = suite.access(.compliance).canOpen
    let finance = split && suite.access(.books).canOpen
    guard compliance || finance else { return }
    // `access.people !== 'none'`: the role sees People, the owner's limits
    // on the person are known and People isn't turned off for them.
    let people = suite.opensPeople
    let alerts = HomeAlerts.collect(one, today: today, books: finance, compliance: compliance, people: people)
    func line(_ topics: Set<HomeAlert.Topic>) -> String {
      let due = alerts.filter { topics.contains($0.topic) }.count
      return due > 0 ? tp(due, "{count} needs attention", "{count} need attention") : t("All up to date")
    }
    if compliance { result[.compliance] = line([.documents, .deadlines]) }
    // Overdue invoices are Maham Sales' in the split layout.
    if finance { result[.books] = line([.cheques, .bills]) }
  }
}
