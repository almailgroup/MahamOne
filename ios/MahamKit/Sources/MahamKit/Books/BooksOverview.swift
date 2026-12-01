import Foundation

// The port of the ledger part of the web Books dashboard's overview
// (`src/apps/books/features/dashboard/model.ts`): the period, the figures of
// the cards worked out from the ledger, which cards someone sees and what they
// chose. Amounts come in as the ledger's integer minor units (fils) and leave
// in major units (dinars) as the web's numbers, through `fromMinor` and
// `round` as the web does. Text is compared as JavaScript compares it.

// MARK: Inputs

/// A line of the general ledger, with what the overview reads of the web's
/// `LedgerLine`.
public struct OverviewLine: Hashable, Sendable {
  /// `yyyy-MM-dd`.
  public var date: String
  public var accountId: String
  /// Minor units of the company currency; a debit is positive.
  public var amount: Int
  /// The record the line comes from: the cash flow counts the net of one
  /// record's lines on a day.
  public var sourceId: String

  public init(date: String, accountId: String, amount: Int, sourceId: String) {
    self.date = date
    self.accountId = accountId
    self.amount = amount
    self.sourceId = sourceId
  }
}

/// An account of the chart, with what the overview reads of the web's
/// `Account` (and its names, for the rows it hands back).
public struct OverviewAccount: Hashable, Sendable, Identifiable {
  public var id: String
  public var code: String
  public var name: String
  public var nameAr: String?
  /// An `AccountType` ("asset_cash", "liability_credit_card", "expense", …).
  public var type: String
  public var archived: Bool

  public init(id: String, code: String, name: String, nameAr: String? = nil, type: String, archived: Bool = false) {
    self.id = id
    self.code = code
    self.name = name
    self.nameAr = nameAr
    self.type = type
    self.archived = archived
  }
}

/// The ledger and the chart of accounts (the web's `{ lines, accounts }`).
public struct OverviewLedger: Hashable, Sendable {
  public var lines: [OverviewLine]
  public var accounts: [OverviewAccount]

  public init(lines: [OverviewLine], accounts: [OverviewAccount]) {
    self.lines = lines
    self.accounts = accounts
  }
}

/// The financial year's last day (`FiscalYearEnd`).
public struct FiscalYearEnd: Hashable, Sendable {
  public var month: Int
  public var day: Int

  public init(month: Int, day: Int) {
    self.month = month
    self.day = day
  }

  public static let december31 = FiscalYearEnd(month: 12, day: 31)
}

// MARK: Period

/// `DashboardPeriod`: the dates the overview covers.
public enum DashboardPeriod: String, CaseIterable, Codable, Sendable {
  case last12Months = "last-12-months"
  case last6Months = "last-6-months"
  case thisYear = "this-year"
  case lastYear = "last-year"

  /// The English label; show it with `t(_:)`.
  public var label: String {
    switch self {
    case .last12Months: "Last 12 months"
    case .last6Months: "Last 6 months"
    case .thisYear: "This financial year"
    case .lastYear: "Last financial year"
    }
  }

  /// `DEFAULT_PERIOD`: as people are used to, the chart covers 12 months.
  public static let `default`: DashboardPeriod = .last12Months
}

/// One month of a period (`MonthSpan`); the first and last can be part of a
/// month.
public struct MonthSpan: Hashable, Sendable {
  /// "2026-03"
  public var key: String
  public var from: String
  public var to: String

  public init(key: String, from: String, to: String) {
    self.key = key
    self.from = from
    self.to = to
  }
}

/// `DashboardRange`: a period's first and last days and its months.
public struct DashboardRange: Hashable, Sendable {
  public var period: DashboardPeriod
  public var from: String
  public var to: String
  public var months: [MonthSpan]

  public init(period: DashboardPeriod, from: String, to: String, months: [MonthSpan]) {
    self.period = period
    self.from = from
    self.to = to
    self.months = months
  }
}

// MARK: Cards

/// `OverviewCard`, in the order of the page.
public enum OverviewCard: String, CaseIterable, Codable, Sendable {
  case receivables
  case payables
  case cashFlow = "cash-flow"
  case incomeExpense = "income-expense"
  case topExpenses = "top-expenses"
  case bankAccounts = "bank-accounts"
  case watchlist

  /// Cards that could show what salaries cost when they are entered as
  /// bills or journals (D16): only owners, admins and accountants see them.
  public var isPeopleCard: Bool {
    self == .incomeExpense || self == .topExpenses || self == .watchlist
  }
}

// MARK: What each person chose

/// `DashboardPrefs`: kept on this device under `prefsKey`; never synced or
/// backed up (D3).
public struct DashboardPrefs: Hashable, Sendable {
  public var period: DashboardPeriod
  public var watchlist: [String]
  public var hidden: [OverviewCard]

  public init(period: DashboardPeriod = .default, watchlist: [String] = [], hidden: [OverviewCard] = []) {
    self.period = period
    self.watchlist = watchlist
    self.hidden = hidden
  }

  /// `JSON.stringify(prefs)`: the text the web keeps in localStorage.
  public var json: String {
    "{\"period\":" + WebJS.quote(period.rawValue) + ",\"watchlist\":["
      + watchlist.map(WebJS.quote).joined(separator: ",") + "],\"hidden\":["
      + hidden.map { WebJS.quote($0.rawValue) }.joined(separator: ",") + "]}"
  }
}

// MARK: The model

public enum BooksOverview {
  /// `DASHBOARD_PERIODS`, in the web's order; show each label with `t(_:)`.
  public static let dashboardPeriods: [(value: DashboardPeriod, label: String)] =
    DashboardPeriod.allCases.map { ($0, $0.label) }

  /// `OVERVIEW_CARDS`, in the order of the page.
  public static let overviewCardOrder: [OverviewCard] = OverviewCard.allCases

  /// `TOP_EXPENSES`: how many expense accounts the top expenses list.
  public static let topExpensesCount = 5

  /// `WATCHLIST_SIZE`: the most accounts a watchlist holds.
  public static let watchlistSize = 8

  /// `isDashboardPeriod(value)`.
  public static func isDashboardPeriod(_ value: JSONValue?) -> Bool {
    guard let text = value?.string else { return false }
    return DashboardPeriod(rawValue: text) != nil
  }

  /// `isOverviewCard(value)`.
  public static func isOverviewCard(_ value: JSONValue?) -> Bool {
    guard let text = value?.string else { return false }
    return OverviewCard(rawValue: text) != nil
  }

  // MARK: Period

  /// `monthSpans(from, to)`: the months from `from` to `to`, each cut to the
  /// period.
  public static func monthSpans(from: String, to: String) -> [MonthSpan] {
    var spans: [MonthSpan] = []
    var start = monthStart(from)
    // `start <= to`; the web never stops on text that is not a date, here a
    // thousand years is the most.
    while !WebJS.less(to, start), spans.count < 12_000 {
      let next = monthStart(start, 1)
      let end = ISODates.addDays(next, -1)
      spans.append(
        MonthSpan(
          key: WebJS.prefix(start, 7),
          from: WebJS.less(start, from) ? from : start,
          to: WebJS.less(to, end) ? to : end))
      start = next
    }
    return spans
  }

  /// `dashboardRange(period, now, yearEnd)`: the dates a period covers.
  /// Periods that are still running end today, so the last month's closing
  /// cash is what the bank accounts hold now.
  public static func dashboardRange(_ period: DashboardPeriod, now: String, yearEnd: FiscalYearEnd) -> DashboardRange {
    var from: String
    var to = now
    switch period {
    case .last6Months:
      from = monthStart(now, -5)
    case .thisYear:
      from = fiscalYearStart(now, yearEnd)
    case .lastYear:
      to = ISODates.addDays(fiscalYearStart(now, yearEnd), -1)
      from = fiscalYearStart(to, yearEnd)
    case .last12Months:
      from = monthStart(now, -11)
    }
    return DashboardRange(period: period, from: from, to: to, months: monthSpans(from: from, to: to))
  }

  /// `fiscalYearStart(date, end)` of `src/lib/accounting/statements.ts`: the
  /// first day of the financial year containing `date`.
  public static func fiscalYearStart(_ date: String, _ end: FiscalYearEnd) -> String {
    guard let day = ISODates.parse(date) else { return ISODates.invalid }
    let endThisYear = yearEndIn(day.year, end)
    return !WebJS.less(endThisYear, date)
      ? ISODates.addDays(yearEndIn(day.year - 1, end), 1) : ISODates.addDays(endThisYear, 1)
  }

  /// `fiscalYearEnd(date, end)` of `src/lib/accounting/statements.ts`: the
  /// last day of the financial year containing `date`.
  public static func fiscalYearEnd(_ date: String, _ end: FiscalYearEnd) -> String {
    guard let day = ISODates.parse(date) else { return ISODates.invalid }
    let endThisYear = yearEndIn(day.year, end)
    return !WebJS.less(endThisYear, date) ? endThisYear : yearEndIn(day.year + 1, end)
  }

  /// Last day of the financial year that ends in `year` (Feb 29 clamps to
  /// Feb 28), with `new Date(…)`'s roll-over of months and days.
  static func yearEndIn(_ year: Int, _ end: FiscalYearEnd) -> String {
    let lastDay = CivilDay(javaScriptYear: year, month: end.month + 1, day: 0).day
    return CivilDay(javaScriptYear: year, month: end.month, day: min(end.day, lastDay)).text
  }

  /// First day of the month `offset` months after the one `date` is in.
  static func monthStart(_ date: String, _ offset: Int = 0) -> String {
    // `date.split('-').map(Number)`: the year and the month.
    let parts = date.split(separator: "-", maxSplits: 2, omittingEmptySubsequences: false)
    guard parts.count >= 2, let year = wholeNumber(parts[0]), let month = wholeNumber(parts[1]) else {
      return "NaN-NaN-01"
    }
    let index = year * 12 + (month - 1) + offset
    return String(CivilDay.floorDivide(index, 12)) + "-" + WebJS.padStart(String(index % 12 + 1), 2) + "-01"
  }

  private static func wholeNumber(_ text: Substring) -> Int? {
    guard !text.isEmpty, text.count <= 9, text.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
    return Int(text)
  }

  // MARK: Cards

  /// `overviewCards(peopleHidden, hidden)`: the cards someone sees, none of
  /// the people cards for staff and viewers and none they hid.
  public static func overviewCards(peopleHidden: Bool, hidden: [String] = []) -> [OverviewCard] {
    overviewCardOrder.filter { card in
      !hidden.contains(card.rawValue) && !(peopleHidden && card.isPeopleCard)
    }
  }

  /// `overviewCards(peopleHidden, hidden)` with the hidden cards as saved.
  public static func overviewCards(peopleHidden: Bool, hidden: [OverviewCard]) -> [OverviewCard] {
    overviewCards(peopleHidden: peopleHidden, hidden: hidden.map(\.rawValue))
  }

  // MARK: What each person chose

  /// `prefsKey(companyId)`: where the web keeps a person's choices for a
  /// company in localStorage.
  public static func prefsKey(_ companyId: String) -> String { "dashboard:" + companyId }

  /// `readDashboardPrefs(raw)`: what was saved, with anything unreadable (an
  /// older or newer shape, or text that is not JSON) left at its default.
  public static func readDashboardPrefs(_ raw: String?) -> DashboardPrefs {
    var saved: [String: JSONValue] = [:]
    if let raw, !raw.isEmpty, let parsed = try? SyncJSON.parse(raw), case .object(let fields) = parsed {
      saved = fields
    }
    func list(_ value: JSONValue?) -> [JSONValue] { value?.array ?? [] }
    var seen = Set<String>()
    let watchlist = list(saved["watchlist"]).compactMap(\.string).filter { seen.insert($0).inserted }
    var shown = Set<OverviewCard>()
    let hidden = list(saved["hidden"]).compactMap { $0.string.flatMap(OverviewCard.init(rawValue:)) }
      .filter { shown.insert($0).inserted }
    return DashboardPrefs(
      period: saved["period"]?.string.flatMap(DashboardPeriod.init(rawValue:)) ?? .default,
      watchlist: Array(watchlist.prefix(watchlistSize)),
      hidden: hidden)
  }
}
