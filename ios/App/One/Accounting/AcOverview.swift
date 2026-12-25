import MahamKit
import SwiftUI

// The Books dashboard's Overview layout (src/apps/books/pages/dashboard.tsx,
// features/dashboard): chosen by owners and admins for everyone; each person
// picks the period, the accounts they watch and the cards they hide, kept on
// this iPhone (as the web keeps them in the browser). Receivables next to
// payables, cash flow, income and expense, top expenses, bank and card
// accounts and the watchlist, worked out from the books by MahamKit's
// `BooksOverview`, the port of the web's own model.

enum AcOverviewLayout {
  /// `dashboardLayout(company)`.
  @MainActor
  static func isOverview(_ one: OneData) -> Bool {
    one.company?["dashboard"]?["layout"]?.string == "overview"
  }

  /// `withDashboardLayout(company, layout)`: classic leaves the setting out, as before.
  static func with(_ company: JSONValue, overview: Bool) -> JSONValue {
    var next = company
    var dashboard = company["dashboard"]?.object ?? [:]
    dashboard["layout"] = nil
    if overview { dashboard["layout"] = .string("overview") }
    next.set("dashboard", dashboard.isEmpty ? nil : .object(dashboard))
    return next
  }
}

/// "Classic | Overview" for owners and admins (`canChooseDashboardLayout`).
struct AcLayoutPicker: View {
  @Environment(AppModel.self) private var model
  @State private var busy = false

  var body: some View {
    let role = SuRole(model)
    if role.role == .owner || role.role == .admin, !role.readOnly, SwAccess.can(.companies) {
      Segmented(
        selection: Binding(
          get: { AcOverviewLayout.isOverview(model.one) ? "overview" : "classic" },
          set: { choose($0 == "overview") }),
        options: [SegmentOption("classic", t("Classic")), SegmentOption("overview", t("Overview"))], small: true
      )
      .disabled(busy)
      .accessibilityElement(children: .contain)
      .accessibilityLabel(Text(t("Dashboard layout")))
    }
  }

  private func choose(_ overview: Bool) {
    guard overview != AcOverviewLayout.isOverview(model.one), let company = model.one.company else { return }
    busy = true
    Task {
      _ = await SwSave.run(model) { ctx in _ = SwCompany.save(ctx, AcOverviewLayout.with(company, overview: overview)) }
      busy = false
    }
  }
}

/// `Overview`: the period, and the cards this person shows.
struct AcOverviewSection: View {
  /// The books the dashboard's figures were worked out from.
  let books: AcBooks
  /// Kept by the dashboard, whose Invoiced vs collected follows the period.
  @Binding var prefs: DashboardPrefs?
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let one = model.one
    let format = one.format
    let companyId = one.companyId ?? ""
    let prefs = self.prefs ?? Self.load(companyId)
    let role = SuRole(model)
    // Staff and viewers never get the cards that could show salaries, nor anyone before their role is known.
    let peopleHidden = !(role.role == .owner || role.role == .admin || role.role == .accountant)
    let cards = BooksOverview.overviewCards(peopleHidden: peopleHidden, hidden: prefs.hidden)
    let hiddenCount = prefs.hidden.filter { BooksOverview.overviewCards(peopleHidden: peopleHidden).contains($0) }.count
    let range = BooksOverview.dashboardRange(
      prefs.period, now: AcDate.today,
      yearEnd: FiscalYearEnd(month: books.fiscalYearEnd.month, day: books.fiscalYearEnd.day))
    let ledger = OverviewLedger(
      lines: books.lines.map {
        OverviewLine(date: $0.date, accountId: $0.accountId, amount: $0.amount, sourceId: $0.sourceId)
      },
      accounts: books.accounts.map {
        OverviewAccount(id: $0.id, code: $0.code, name: $0.name, nameAr: $0.nameAr, type: $0.type, archived: $0.archived)
      })
    let ledgerFigures = BooksOverview.ledgerFigures(
      ledger, range, cards: cards, watchlist: prefs.watchlist, precision: books.precision)
    let period = t("{period} · {currency}", ["period": t(range.period.label), "currency": format.currency])
    VStack(alignment: .leading, spacing: 20) {
      FlowLayout(spacing: 8, lineSpacing: 8) {
        Text(t("Period")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
        Select(
          selection: Binding(get: { prefs.period }, set: { value in save(companyId) { $0.period = value } }),
          options: BooksOverview.dashboardPeriods.map { SelectOption($0.value, t($0.label)) }
        )
        .fixedSize()
        // Named by "Period" before it, as the web's `<label htmlFor>` names it.
        .environment(\.fieldLabel, t("Period"))
        Text(t("{from} – {to}", ["from": format.date(range.from), "to": format.date(range.to)]))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
        if hiddenCount > 0 {
          WebButton(
            tp(hiddenCount, "Show {count} hidden card", "Show {count} hidden cards"), icon: .eye, variant: .ghost,
            size: .sm
          ) { save(companyId) { $0.hidden = [] } }
        }
      }
      if cards.contains(.receivables) {
        AcAgingSummaryCard(side: .receivables, hide: hide(companyId, .receivables))
      }
      if cards.contains(.payables) {
        AcAgingSummaryCard(side: .payables, hide: hide(companyId, .payables))
      }
      if let flow = ledgerFigures.cashFlow {
        AcCashFlowCard(flow: flow, range: range, description: period, hide: hide(companyId, .cashFlow))
      }
      if let money = ledgerFigures.incomeExpense {
        AcIncomeExpenseCard(
          figures: money, description: t("{period} · accrual basis", ["period": period]),
          hide: hide(companyId, .incomeExpense))
      }
      if let top = ledgerFigures.topExpenses {
        AcTopExpensesCard(figures: top, range: range, description: period, hide: hide(companyId, .topExpenses))
      }
      if let banks = ledgerFigures.bankAccounts {
        AcMoneyAccountsCard(figures: banks, hide: hide(companyId, .bankAccounts))
      }
      if let rows = ledgerFigures.watchlist {
        AcWatchlistCard(
          rows: rows, watched: prefs.watchlist, all: books.accounts, range: range,
          description: t(
            "Balances on {date}; income and expenses for the period", ["date": format.date(range.to)]),
          onChange: { list in save(companyId) { $0.watchlist = list } }, hide: hide(companyId, .watchlist))
      }
    }
  }

  /// `useDashboardPrefs`: this person's choices for the company, on this iPhone.
  static func load(_ companyId: String) -> DashboardPrefs {
    BooksOverview.readDashboardPrefs(UserDefaults.standard.string(forKey: BooksOverview.prefsKey(companyId)))
  }

  private func save(_ companyId: String, _ change: (inout DashboardPrefs) -> Void) {
    var next = prefs ?? Self.load(companyId)
    change(&next)
    prefs = next
    UserDefaults.standard.set(next.json, forKey: BooksOverview.prefsKey(companyId))
  }

  private func hide(_ companyId: String, _ card: OverviewCard) -> () -> Void {
    { save(companyId) { $0.hidden.append(card) } }
  }
}

/// A card's header with its link and "Hide this card" (`CardActions`).
private struct AcOverviewHeader: View {
  let title: String
  var description: String?
  var link: String?
  var onLink: (() -> Void)?
  let hide: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    CardHeader(title, description: description) {
      HStack(spacing: 4) {
        if let link, let onLink {
          Button {
            Haptics.play(.tap)
            onLink()
          } label: {
            Text(link).font(.web(14, .medium)).foregroundStyle(palette.primary(700))
          }
          .buttonStyle(.plain)
        }
        WebButton(icon: .eyeOff, label: t("Hide {card}", ["card": title]), variant: .ghost, size: .iconSmall) {
          Haptics.play(.tap)
          hide()
        }
      }
    }
  }
}

/// Two figures side by side in small boxes ("Current", "Overdue").
private struct AcFigureBoxes: View {
  /// A box: its label and amount, both red (`text-red-700`, `tone="negative"`)
  /// for what is overdue, the amount slate-600 (`tone="muted"`) for nothing.
  struct Item {
    let label: String
    let value: String
    var danger = false
    var muted = false
  }

  let items: [Item]
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 12) {
      ForEach(items.indices, id: \.self) { index in
        VStack(alignment: .leading, spacing: 2) {
          Text(items[index].label)
            .font(.web(12, .medium))
            .foregroundStyle(items[index].danger ? palette[.red(700)] : palette.slate(500))
          Text(items[index].value)
            .font(.web(14, .semibold, tabular: true))
            .foregroundStyle(
              items[index].danger ? palette[.red(700)] : items[index].muted ? palette.slate(600) : palette.slate(900)
            )
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.slate(50), in: RoundedRectangle(cornerRadius: 8))
      }
    }
  }
}

// MARK: Receivables and payables

/// `ReceivablesSummaryCard` and `PayablesCard` (`AgingCard`).
private struct AcAgingSummaryCard: View {
  enum Side { case receivables, payables }
  let side: Side
  let hide: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let one = model.one
    let format = one.format
    let type = side == .receivables ? "invoice" : "bill"
    let docs = one.records(.documents)
    let aging = AcReports.aging(docs, one.records(.clients), currency: format.currency, asOf: AcDate.today, type: type)
    let current = aging.totals.first ?? 0
    let overdue = acRound(aging.total - current, Money.precision(format.currency))
    let others = otherCurrencies(docs, type: type, currency: format.currency)
    let receivables = side == .receivables
    let lines = agingLines(aging, others: others, format: format)
    Card {
      AcOverviewHeader(
        title: receivables ? t("Receivables") : t("Payables"),
        description: receivables ? t("Unpaid invoices") : t("Unpaid bills"),
        link: receivables ? t("Aging report") : t("Payables aging"),
        onLink: { router.push(.report(receivables ? "aging" : "payables")) }, hide: hide)
      VStack(alignment: .leading, spacing: 12) {
        if aging.total == 0 && others.isEmpty {
          HStack(spacing: 12) {
            IconView(.circleCheck, size: 20).foregroundStyle(palette[.emerald(600)])
            Text(
              receivables
                ? t("No unpaid invoices. Everything you invoiced has been paid.")
                : t("No unpaid bills. Everything you were billed has been paid.")
            )
            .font(.web(14))
            .foregroundStyle(palette.slate(600))
          }
        } else {
          Text(format.money(aging.total))
            .font(.web(24, .semibold, tabular: true))
            .foregroundStyle(aging.total == 0 ? palette.slate(600) : palette.slate(900))
          AcFigureBoxes(items: [
            AcFigureBoxes.Item(label: t("Current"), value: format.money(current), muted: current == 0),
            AcFigureBoxes.Item(
              label: t("Overdue"), value: format.money(overdue), danger: overdue > 0, muted: overdue <= 0),
          ])
          if aging.total > 0 {
            agingBar(aging)
              .accessibilityElement()
              .accessibilityLabel(Text(receivables ? t("Unpaid invoices by age") : t("Unpaid bills by age")))
          }
          VStack(spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
              lineRow(lines[index], first: index == 0)
            }
          }
        }
      }
      .padding(20)
    }
  }

  /// A line under the bar: an age (with its colour in the bar) or another currency.
  private struct AgingLine {
    let label: String
    let value: String
    let swatch: Token?
  }

  /// The ages with something in them (`amount > 0`), then the other currencies.
  private func agingLines(
    _ aging: AcAging, others: [(currency: String, amount: Double)], format: CompanyFormat
  ) -> [AgingLine] {
    var list: [AgingLine] = []
    for index in aging.totals.indices where aging.totals[index] > 0 {
      list.append(
        AgingLine(
          label: t(AcOverviewBuckets.labels[index]), value: format.money(aging.totals[index]),
          swatch: Token.aging(index + 1)))
    }
    for other in others {
      list.append(
        AgingLine(
          label: t("In {currency}", ["currency": other.currency]), value: format.money(other.amount, other.currency),
          swatch: nil))
    }
    return list
  }

  private func lineRow(_ line: AgingLine, first: Bool) -> some View {
    HStack(spacing: 8) {
      if let swatch = line.swatch {
        RoundedRectangle(cornerRadius: 2).fill(palette.color(swatch)).frame(width: 10, height: 10)
      }
      Text(line.label).font(.web(14)).foregroundStyle(palette.slate(600))
      Spacer(minLength: 8)
      Text(line.value)
        .font(.web(14, tabular: true))
        .foregroundStyle(palette.slate(900))
        .environment(\.layoutDirection, .leftToRight)
    }
    .padding(.vertical, 6)
    .overlay(alignment: .top) {
      if !first { Rectangle().fill(palette.slate(100)).frame(height: 1) }
    }
  }

  /// The unpaid total split by age, each age its share of the bar (`AGING_COLORS`).
  private func agingBar(_ aging: AcAging) -> some View {
    GeometryReader { proxy in
      HStack(spacing: 2) {
        ForEach(aging.totals.indices, id: \.self) { index in
          if aging.totals[index] > 0 {
            Rectangle()
              .fill(palette.color(.aging(index + 1)))
              .frame(width: max(2, proxy.size.width * aging.totals[index] / aging.total))
          }
        }
      }
    }
    .frame(height: 12)
    .background(palette.slate(100))
    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
  }

  /// Unpaid documents in other currencies, totalled apart.
  private func otherCurrencies(_ docs: [JSONValue], type: String, currency: String) -> [(currency: String, amount: Double)] {
    var order: [String] = []
    var sums: [String: Double] = [:]
    for doc in docs where doc.str("type") == type && doc.str("currency") != currency {
      let status = doc.str("status")
      guard status == "sent" || status == "partial" else { continue }
      let balance = doc.obj("totals")?.num("balance") ?? 0
      guard balance > 0 else { continue }
      let code = doc.str("currency")
      if sums[code] == nil { order.append(code) }
      sums[code] = acRound((sums[code] ?? 0) + balance, Money.precision(code))
    }
    return order.map { ($0, sums[$0] ?? 0) }
  }
}

/// `AGING_BUCKETS`.
enum AcOverviewBuckets {
  static let labels = AcReports.agingBuckets
}

// MARK: Charts

/// Two series a month, as columns (`ColumnChart`).
private struct AcMonthColumns: View {
  let keys: [String]
  let first: [Double]
  let second: [Double]
  @Environment(\.palette) private var palette

  var body: some View {
    let peak = max(1, (first + second).map(abs).max() ?? 1)
    HStack(alignment: .bottom, spacing: 3) {
      ForEach(keys.indices, id: \.self) { index in
        VStack(spacing: 4) {
          HStack(alignment: .bottom, spacing: 1) {
            bar(index < first.count ? first[index] : 0, peak: peak, token: .chart1)
            bar(index < second.count ? second[index] : 0, peak: peak, token: .chart2)
          }
          .frame(height: 110, alignment: .bottom)
          Text(AcOverviewMonths.label(keys[index]))
            .font(.web(10))
            .foregroundStyle(palette.slate(500))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
      }
    }
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityHidden(true)
  }

  private func bar(_ value: Double, peak: Double, token: Token) -> some View {
    RoundedRectangle(cornerRadius: 2, style: .continuous)
      .fill(palette.color(token))
      .frame(height: max(value != 0 ? 2 : 0, 110 * abs(value) / peak))
      .frame(maxWidth: .infinity)
  }
}

/// One series a month, as a line (`LineChart`, src/components/charts/line-chart.tsx):
/// a balance that can go below zero. Time runs left to right in both
/// languages, each month's point in the middle of its column; the scale
/// always holds zero (`niceRange`), drawn as the axis line, and the last
/// month is marked with a dot.
private struct AcMonthLine: View {
  let keys: [String]
  let values: [Double]
  @Environment(\.palette) private var palette

  /// Room above and below the line for its width and the last month's dot.
  private var inset: CGFloat { 5 }

  var body: some View {
    VStack(spacing: 4) {
      GeometryReader { proxy in
        let line = self.points(in: proxy.size)
        let zero = self.level(0, height: proxy.size.height)
        ZStack(alignment: .topLeading) {
          Path { path in
            path.move(to: CGPoint(x: 0, y: zero))
            path.addLine(to: CGPoint(x: proxy.size.width, y: zero))
          }
          .stroke(palette.color(.chartAxis), lineWidth: 1)
          Path { path in
            path.addLines(line)
          }
          .stroke(palette.color(.chart1), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
          if let last = line.last {
            Circle()
              .fill(palette.color(.chart1))
              .overlay(Circle().stroke(palette.surface, lineWidth: 2))
              .frame(width: 8, height: 8)
              .position(last)
          }
        }
      }
      .frame(height: 110)
      HStack(spacing: 0) {
        ForEach(keys.indices, id: \.self) { index in
          Text(AcOverviewMonths.label(keys[index]))
            .font(.web(10))
            .foregroundStyle(palette.slate(500))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity)
        }
      }
    }
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityHidden(true)
  }

  /// The scale: the lowest and highest values, zero always in it.
  private var bounds: (low: Double, high: Double) {
    (min(0, values.min() ?? 0), max(0, values.max() ?? 0))
  }

  /// How far down a value sits (the top is the highest, the bottom the lowest).
  private func level(_ value: Double, height: CGFloat) -> CGFloat {
    let (low, high) = bounds
    let usable = max(0, height - inset * 2)
    guard high > low else { return inset + usable }
    return inset + usable * CGFloat((high - value) / (high - low))
  }

  /// Each month's point, in the middle of its column.
  private func points(in size: CGSize) -> [CGPoint] {
    guard !keys.isEmpty else { return [] }
    let band = size.width / CGFloat(keys.count)
    return keys.indices.map { index in
      CGPoint(
        x: band * CGFloat(index) + band / 2, y: level(index < values.count ? values[index] : 0, height: size.height))
    }
  }
}

/// A card of the overview with nothing to show (the web's centred icon in
/// a primary-50 circle, then the message).
private struct AcOverviewEmpty: View {
  let icon: Icon
  let text: String
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(spacing: 12) {
      EmojiIcon(icon, size: 22)
        .foregroundStyle(palette.primary(600))
        .frame(width: 44, height: 44)
        .background(palette.primary(50), in: Circle())
      Text(text)
        .font(.web(14, .medium))
        .foregroundStyle(palette.slate(900))
        .multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 20)
  }
}

@MainActor
enum AcOverviewMonths {
  /// "Mar", with the year on January ("Jan ’26") (`monthLabels`).
  static func label(_ key: String) -> String {
    let pieces = key.split(separator: "-")
    guard pieces.count == 2, let month = Int(pieces[1]) else { return key }
    let name = AcDate.monthName(month, arabic: LanguageStore.shared.isArabic, short: true)
    return month == 1 ? "\(name) ’\(pieces[0].suffix(2))" : name
  }
}

private struct AcLegend: View {
  let items: [(label: String, token: Token)]
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 16) {
      ForEach(items.indices, id: \.self) { index in
        HStack(spacing: 6) {
          RoundedRectangle(cornerRadius: 2).fill(palette.color(items[index].token)).frame(width: 10, height: 10)
          Text(items[index].label).font(.web(12)).foregroundStyle(palette.slate(600))
        }
      }
    }
  }
}

// MARK: Cash flow, income and expense

/// `CashFlowCard` (cards/cash-flow-card.tsx): the cash in the bank and cash
/// accounts at the end of each month, as a line, then the cash at the start
/// of the period, what came in, what went out and the cash at its end, all
/// from the ledger (`monthlyCashFlow`). Only the message when all four are
/// nothing; cash that sat in the bank all period is still shown.
private struct AcCashFlowCard: View {
  let flow: CashFlowFigures
  let range: DashboardRange
  let description: String
  let hide: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    let quiet = flow.opening == 0 && flow.incoming == 0 && flow.outgoing == 0 && flow.closing == 0
    Card {
      AcOverviewHeader(
        title: t("Cash flow"), description: description, link: t("Statement of cash flows"),
        onLink: { router.push(.report("cash-flow")) }, hide: hide)
      VStack(alignment: .leading, spacing: 12) {
        if quiet {
          AcOverviewEmpty(
            icon: .landmark, text: t("No money in or out of your bank and cash accounts in this period."))
        } else {
          AcMonthLine(keys: flow.months.map(\.key), values: flow.months.map(\.closing))
          // The chart's table (`Show table`): each month's closing cash.
          DisclosureGroup(t("Cash at the end of each month")) {
            VStack(spacing: 0) {
              ForEach(flow.months, id: \.key) { month in
                AcLineRow(label: AcOverviewMonths.label(month.key), value: format.money(month.closing))
              }
            }
          }
          .font(.web(14))
          .tint(palette.slate(700))
          VStack(spacing: 0) {
            AcLineRow(
              label: t("Cash on {date}", ["date": format.date(range.from)]), value: format.money(flow.opening),
              divider: false)
            AcLineRow(label: t("Incoming"), value: format.money(flow.incoming), tone: Token.emerald(700))
            // `-flow.outgoing`, never "-0" when nothing went out.
            AcLineRow(
              label: t("Outgoing"), value: format.money(flow.outgoing == 0 ? 0 : -flow.outgoing),
              tone: flow.outgoing == 0 ? nil : Token.red(700))
            AcLineRow(
              label: t("Cash on {date}", ["date": format.date(range.to)]), value: format.money(flow.closing),
              strong: true)
          }
        }
      }
      .padding(20)
    }
  }
}

/// `IncomeExpenseCard`: income and expenses each month, and the profit.
private struct AcIncomeExpenseCard: View {
  let figures: IncomeExpenseFigures
  let description: String
  let hide: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    // `figures.months.every((m) => m.income === 0 && m.expense === 0)`.
    let empty = figures.months.allSatisfy { $0.income == 0 && $0.expense == 0 }
    Card {
      AcOverviewHeader(
        title: t("Income and expense"), description: description, link: t("Profit and loss"),
        onLink: { router.push(.report("profit-and-loss")) }, hide: hide)
      VStack(alignment: .leading, spacing: 12) {
        if empty {
          // Only the message, as the web: no figures of nothing.
          AcOverviewEmpty(icon: .chartNoAxesColumn, text: t("No income or expenses in this period."))
        } else {
          AcFigureBoxes(items: [
            AcFigureBoxes.Item(label: t("Income"), value: format.money(figures.income)),
            AcFigureBoxes.Item(label: t("Expenses"), value: format.money(figures.expense)),
          ])
          AcLineRow(
            label: figures.profit < 0 ? t("Net loss") : t("Net profit"), value: format.money(abs(figures.profit)),
            strong: true, tone: figures.profit < 0 ? .red(700) : .emerald(700))
          AcLegend(items: [(t("Income"), .chart1), (t("Expenses"), .chart2)])
          AcMonthColumns(
            keys: figures.months.map(\.key), first: figures.months.map(\.income),
            second: figures.months.map(\.expense))
        }
      }
      .padding(20)
    }
  }
}

// MARK: Expenses, accounts and the watchlist

/// `TopExpensesCard` (cards/top-expenses-card.tsx): the expense accounts
/// that cost the most in the period, each a bar opening its ledger, and the
/// other accounts together as a last bar (`BarList`). Only Hide in the
/// header, as on the web: no link, no total.
private struct AcTopExpensesCard: View {
  let figures: TopExpenseFigures
  let range: DashboardRange
  let description: String
  let hide: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    let top = peak
    Card {
      AcOverviewHeader(title: t("Top expenses"), description: description, hide: hide)
      VStack(alignment: .leading, spacing: 10) {
        if figures.rows.isEmpty && figures.otherCount == 0 {
          Text(t("No expenses in this period.")).font(.web(14)).foregroundStyle(palette.slate(500))
        } else {
          ForEach(figures.rows, id: \.account.id) { row in
            Button {
              Haptics.play(.tap)
              router.push(AcLinks.ledger(row.account.id, AcRange(from: range.from, to: range.to)))
            } label: {
              bar(localName(row.account.name, row.account.nameAr), amount: row.amount, peak: top, format: format)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
          if figures.otherCount > 0 {
            bar(
              tp(figures.otherCount, "{count} other account", "{count} other accounts"), amount: figures.other,
              peak: top, format: format)
          }
        }
      }
      .padding(20)
    }
  }

  /// The longest bar's amount (`BarList`'s `max`, the other accounts' too).
  private var peak: Double {
    var amounts = figures.rows.map(\.amount)
    if figures.otherCount > 0 { amounts.append(figures.other) }
    return max(0, amounts.max() ?? 0)
  }

  private func bar(_ label: String, amount: Double, peak: Double, format: CompanyFormat) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(label).font(.web(14)).foregroundStyle(palette.slate(800)).lineLimit(1)
        Spacer(minLength: 8)
        Text(format.money(amount)).font(.web(14, .medium, tabular: true)).foregroundStyle(palette.slate(900))
      }
      GeometryReader { proxy in
        RoundedRectangle(cornerRadius: 2)
          .fill(palette.color(.chart1))
          .frame(width: proxy.size.width * share(amount, peak: peak))
      }
      .frame(height: 4)
    }
  }

  private func share(_ amount: Double, peak: Double) -> CGFloat {
    peak > 0 ? CGFloat(max(0, min(1, amount / peak))) : 0
  }
}

/// `BankAccountsCard`: what each bank and card account holds or owes today.
private struct AcMoneyAccountsCard: View {
  let figures: MoneyAccountFigures
  let hide: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    Card {
      AcOverviewHeader(
        title: t("Bank and card accounts"), description: t("In your books today"), link: t("Banking"),
        onLink: { router.push(.banking) }, hide: hide)
      VStack(alignment: .leading, spacing: 0) {
        if figures.rows.isEmpty {
          Text(t("No bank accounts yet")).font(.web(14)).foregroundStyle(palette.slate(500))
        } else {
          ForEach(figures.rows, id: \.account.id) { row in
            Button {
              Haptics.play(.tap)
              router.push(.bankAccount(id: row.account.id))
            } label: {
              VStack(alignment: .leading, spacing: 0) {
                AcLineRow(label: localName(row.account.name, row.account.nameAr), value: format.money(row.balance))
                if row.kind == .card {
                  Text(t("Owed on the card")).font(.web(12)).foregroundStyle(palette.slate(500)).padding(.bottom, 4)
                }
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
          AcLineRow(label: t("Total in bank and cash"), value: format.money(figures.cash), strong: true)
          if figures.owed != 0 {
            AcLineRow(label: t("Owed on cards"), value: format.money(figures.owed), divider: false)
          }
        }
      }
      .padding(20)
    }
  }
}

/// `WatchlistCard`: up to eight accounts this person follows.
private struct AcWatchlistCard: View {
  let rows: [WatchRow]
  let watched: [String]
  /// The chart of accounts, to pick from.
  let all: [AcAccount]
  let range: DashboardRange
  let description: String
  let onChange: ([String]) -> Void
  let hide: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    // Accounts that are gone are dropped when the list next changes.
    let kept = watched.filter { id in rows.contains { $0.account.id == id } }
    let accounts = all.filter { !$0.archived && !kept.contains($0.id) }
    Card {
      AcOverviewHeader(title: t("Watchlist"), description: description, hide: hide)
      VStack(alignment: .leading, spacing: 10) {
        if rows.isEmpty {
          Text(
            t(
              "Pick up to {count} accounts to keep an eye on, such as a deposit, a loan or a cost.",
              ["count": String(BooksOverview.watchlistSize)])
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
        }
        ForEach(rows, id: \.account.id) { row in
          HStack(spacing: 8) {
            Button {
              Haptics.play(.tap)
              router.push(AcLinks.ledger(row.account.id, AcRange(from: range.from, to: range.to)))
            } label: {
              VStack(alignment: .leading, spacing: 2) {
                Text(localName(row.account.name, row.account.nameAr))
                  .font(.web(14, .medium))
                  .foregroundStyle(palette.slate(800))
                  .lineLimit(1)
                Text(detail(row, format: format))
                  .font(.web(12))
                  .foregroundStyle(palette.slate(500))
                  .lineLimit(1)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // `tone`: muted for nothing, red below zero.
            Text(format.money(row.amount))
              .font(.web(14, .semibold, tabular: true))
              .foregroundStyle(
                row.amount == 0 ? palette.slate(600) : row.amount < 0 ? palette[.red(700)] : palette.slate(900))
            WebButton(
              icon: .x, label: t("Remove {name} from the watchlist", ["name": localName(row.account.name, row.account.nameAr)]),
              variant: .ghost, size: .iconSmall
            ) { onChange(kept.filter { $0 != row.account.id }) }
          }
        }
        if rows.count >= BooksOverview.watchlistSize {
          Text(t("The watchlist holds {count} accounts. Remove one to add another.", ["count": String(BooksOverview.watchlistSize)]))
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
        } else {
          Combobox(
            selection: Binding<String?>(get: { nil }, set: { id in if let id { onChange(kept + [id]) } }),
            options: accounts.map { account in
              ComboOption(
                value: account.id, label: localName(account.name, account.nameAr), detail: account.code,
                keywords: account.name + " " + (account.nameAr ?? "") + " " + account.code)
            }, placeholder: t("Add an account…")
          )
          .accessibilityLabel(Text(t("Add an account to the watchlist")))
        }
      }
      .padding(20)
    }
  }

  /// "{code} · In the period" or "{code} · Balance on {date}": the account's
  /// code first, as the web's row (`{account.code} · …`).
  private func detail(_ row: WatchRow, format: CompanyFormat) -> String {
    let kind = row.kind == .period ? t("In the period") : t("Balance on {date}", ["date": format.date(range.to)])
    return "\(row.account.code) · \(kind)"
  }
}
