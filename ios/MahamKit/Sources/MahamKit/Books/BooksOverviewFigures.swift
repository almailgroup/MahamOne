import Foundation

// The figures of the Books overview's cards, worked out from the ledger
// (`monthlyCashFlow`, `incomeExpenseByMonth`, `topExpenses`,
// `moneyAccountRows`, `watchlistRows` and `ledgerFigures` of the web's
// `src/apps/books/features/dashboard/model.ts`).

// MARK: Outputs

/// `CashFlowMonth`: money into and out of the bank and cash accounts in a
/// month, in major units.
public struct CashFlowMonth: Hashable, Sendable {
  public var key: String
  public var opening: Double
  public var incoming: Double
  public var outgoing: Double
  public var closing: Double
}

/// What `monthlyCashFlow` returns (`CashFlowFigures`).
public struct CashFlowFigures: Hashable, Sendable {
  public var months: [CashFlowMonth]
  public var opening: Double
  public var incoming: Double
  public var outgoing: Double
  public var closing: Double
}

/// `IncomeExpenseMonth`: a month of the profit and loss, in major units.
public struct IncomeExpenseMonth: Hashable, Sendable {
  public var key: String
  public var income: Double
  public var expense: Double
  public var profit: Double
}

/// What `incomeExpenseByMonth` returns (`IncomeExpenseFigures`).
public struct IncomeExpenseFigures: Hashable, Sendable {
  public var months: [IncomeExpenseMonth]
  public var income: Double
  public var expense: Double
  public var profit: Double
}

/// An expense account of the top expenses and what was spent on it.
public struct TopExpenseRow: Hashable, Sendable {
  public var account: OverviewAccount
  public var amount: Double
}

/// What `topExpenses` returns (`TopExpenseFigures`): the accounts with the
/// most spent, and the rest together in `other`.
public struct TopExpenseFigures: Hashable, Sendable {
  public var rows: [TopExpenseRow]
  public var other: Double
  /// How many accounts `other` adds up.
  public var otherCount: Int
  public var total: Double
}

/// `MoneyAccountRow`: a bank, cash or card account and its balance today.
public struct MoneyAccountRow: Hashable, Sendable {
  public enum Kind: String, Hashable, Sendable {
    case bank, card
  }

  public var account: OverviewAccount
  public var kind: Kind
  /// What a bank or cash account holds; for a card, what is owed on it.
  public var balance: Double
}

/// What `moneyAccountRows` returns (`MoneyAccountFigures`).
public struct MoneyAccountFigures: Hashable, Sendable {
  public var rows: [MoneyAccountRow]
  /// What the bank and cash accounts hold together.
  public var cash: Double
  /// What is owed on the cards together.
  public var owed: Double
}

/// `WatchRow`: an account someone watches.
public struct WatchRow: Hashable, Sendable {
  public enum Kind: String, Hashable, Sendable {
    /// Income and expense accounts: the period's total.
    case period
    /// Other accounts: the balance at the period's end.
    case balance
  }

  public var account: OverviewAccount
  public var kind: Kind
  /// On the account's normal side: positive is a debit balance for assets
  /// and expenses, a credit balance for the others.
  public var amount: Double
}

/// What `ledgerFigures` returns (`LedgerFigures`): nil for a card that is
/// not shown.
public struct LedgerFigures: Hashable, Sendable {
  public var cashFlow: CashFlowFigures?
  public var incomeExpense: IncomeExpenseFigures?
  public var topExpenses: TopExpenseFigures?
  public var bankAccounts: MoneyAccountFigures?
  public var watchlist: [WatchRow]?
}

// MARK: From the ledger

extension BooksOverview {
  /// `monthlyCashFlow(ledger, range, precision)`: money into and out of the
  /// bank and cash accounts in use, month by month (those of the Cash and
  /// bank figure, so the last closing of a period that runs to today is what
  /// they hold, entries dated later aside). A transfer between two of them is
  /// neither: what goes in and out is the net of each entry on a day.
  public static func monthlyCashFlow(_ ledger: OverviewLedger, _ range: DashboardRange, precision: Int)
    -> CashFlowFigures
  {
    // The accounts of the Cash and bank figure (cashAccounts): those in use.
    let cash = Set(ledger.accounts.filter { $0.type == "asset_cash" && !$0.archived }.map(\.id))
    var opening = 0
    var entries: [String: (date: String, amount: Int)] = [:]
    for line in ledger.lines {
      guard cash.contains(line.accountId), !WebJS.less(range.to, line.date) else { continue }
      if WebJS.less(line.date, range.from) {
        opening += line.amount
        continue
      }
      entries[line.sourceId + "|" + line.date, default: (line.date, 0)].amount += line.amount
    }
    let index = monthIndex(range)
    var incoming = range.months.map { _ in 0 }
    var outgoing = incoming
    for (date, amount) in entries.values {
      guard let i = index[WebJS.prefix(date, 7)] else { continue }
      if amount > 0 { incoming[i] += amount } else { outgoing[i] -= amount }
    }
    var running = opening
    let months = range.months.enumerated().map { i, month in
      let start = running
      running += incoming[i] - outgoing[i]
      return CashFlowMonth(
        key: month.key, opening: major(start, precision), incoming: major(incoming[i], precision),
        outgoing: major(outgoing[i], precision), closing: major(running, precision))
    }
    return CashFlowFigures(
      months: months, opening: major(opening, precision), incoming: major(incoming.reduce(0, +), precision),
      outgoing: major(outgoing.reduce(0, +), precision), closing: major(running, precision))
  }

  /// `incomeExpenseByMonth(ledger, range, precision)`: income and expenses
  /// month by month as the profit and loss counts them (accrual basis: when
  /// invoiced or billed, not when paid).
  public static func incomeExpenseByMonth(_ ledger: OverviewLedger, _ range: DashboardRange, precision: Int)
    -> IncomeExpenseFigures
  {
    var groups: [String: String] = [:]
    for account in ledger.accounts { groups[account.id] = accountGroup(account.type) }
    let index = monthIndex(range)
    var income = range.months.map { _ in 0 }
    var expense = income
    for line in ledger.lines {
      if WebJS.less(line.date, range.from) || WebJS.less(range.to, line.date) { continue }
      let group = groups[line.accountId]
      guard group == "income" || group == "expense" else { continue }
      guard let i = index[WebJS.prefix(line.date, 7)] else { continue }
      if group == "income" { income[i] -= line.amount } else { expense[i] += line.amount }
    }
    let months = range.months.enumerated().map { i, month in
      IncomeExpenseMonth(
        key: month.key, income: major(income[i], precision), expense: major(expense[i], precision),
        profit: major(income[i] - expense[i], precision))
    }
    let totalIncome = income.reduce(0, +)
    let totalExpense = expense.reduce(0, +)
    return IncomeExpenseFigures(
      months: months, income: major(totalIncome, precision), expense: major(totalExpense, precision),
      profit: major(totalIncome - totalExpense, precision))
  }

  /// `topExpenses(ledger, range, precision, limit)`: the expense accounts
  /// with the most spent in the period, largest first (then by code); the
  /// rest add up to `other`.
  public static func topExpenses(
    _ ledger: OverviewLedger, _ range: DashboardRange, precision: Int, limit: Int = topExpensesCount
  ) -> TopExpenseFigures {
    var amounts: [String: Int] = [:]
    for line in ledger.lines {
      if WebJS.less(line.date, range.from) || WebJS.less(range.to, line.date) { continue }
      amounts[line.accountId, default: 0] += line.amount
    }
    let spent = ledger.accounts
      .filter { accountGroup($0.type) == "expense" }
      .map { (account: $0, minor: amounts[$0.id] ?? 0) }
      .filter { $0.minor > 0 }
    let rows = stableSorted(spent) { a, b in
      if a.minor != b.minor { return a.minor > b.minor ? .orderedAscending : .orderedDescending }
      return codeOrder(a.account.code, b.account.code)
    }
    let total = rows.reduce(0) { $0 + $1.minor }
    // `rows.slice(0, limit)`: a negative limit leaves that many off the end.
    let end = limit < 0 ? max(rows.count + limit, 0) : min(limit, rows.count)
    let top = rows[..<end]
    return TopExpenseFigures(
      rows: top.map { TopExpenseRow(account: $0.account, amount: major($0.minor, precision)) },
      other: major(total - top.reduce(0) { $0 + $1.minor }, precision),
      otherCount: rows.count - top.count,
      total: major(total, precision))
  }

  /// `moneyAccountRows(ledger, precision)`: bank, cash and card accounts in
  /// use with their balances today, by code, the cards last. A card's
  /// balance is what is owed on it, so spending on the card makes it larger.
  public static func moneyAccountRows(_ ledger: OverviewLedger, precision: Int) -> MoneyAccountFigures {
    var balances: [String: Int] = [:]
    for line in ledger.lines { balances[line.accountId, default: 0] += line.amount }
    let money = stableSorted(ledger.accounts.filter { isMoneyAccount($0.type) && !$0.archived }) {
      codeOrder($0.code, $1.code)
    }
    let ordered =
      money.filter { $0.type == "asset_cash" } + money.filter { $0.type == "liability_credit_card" }
    let rows = ordered.map { account in
      let minor = balances[account.id] ?? 0
      return account.type == "liability_credit_card"
        ? MoneyAccountRow(account: account, kind: .card, balance: major(-minor, precision))
        : MoneyAccountRow(account: account, kind: .bank, balance: major(minor, precision))
    }
    // The web adds the rows' numbers, then rounds the sum to the currency.
    func total(_ kind: MoneyAccountRow.Kind) -> Double {
      let sum = rows.filter { $0.kind == kind }.reduce(0.0) { $0 + $1.balance }
      return Money.toNumber(Money.round(sum, precision))
    }
    return MoneyAccountFigures(rows: rows, cash: total(.bank), owed: total(.card))
  }

  /// `watchlistRows(ledger, ids, range, precision)`: the accounts someone
  /// watches, in their order; accounts no longer there are skipped (the
  /// first `watchlistSize` ids are read, found or not).
  public static func watchlistRows(
    _ ledger: OverviewLedger, ids: [String], _ range: DashboardRange, precision: Int
  ) -> [WatchRow] {
    var byId: [String: OverviewAccount] = [:]
    for account in ledger.accounts { byId[account.id] = account }
    let watched = ids.prefix(watchlistSize).compactMap { byId[$0] }
    var periodAccounts: [String: Bool] = [:]
    for account in watched { periodAccounts[account.id] = isProfitAndLoss(account.type) }
    var sums: [String: Int] = [:]
    for line in ledger.lines {
      guard let inPeriod = periodAccounts[line.accountId], !WebJS.less(range.to, line.date) else { continue }
      if inPeriod && WebJS.less(line.date, range.from) { continue }
      sums[line.accountId, default: 0] += line.amount
    }
    return watched.map { account in
      let minor = sums[account.id] ?? 0
      return WatchRow(
        account: account, kind: periodAccounts[account.id] == true ? .period : .balance,
        amount: major(isDebitNormal(account.type) ? minor : -minor, precision))
    }
  }

  /// `ledgerFigures(ledger, range, cards, watchlist, precision)`: the
  /// figures of the cards shown only, so a card that is hidden from someone
  /// is never worked out for them.
  public static func ledgerFigures(
    _ ledger: OverviewLedger, _ range: DashboardRange, cards: [OverviewCard], watchlist: [String], precision: Int
  ) -> LedgerFigures {
    LedgerFigures(
      cashFlow: cards.contains(.cashFlow) ? monthlyCashFlow(ledger, range, precision: precision) : nil,
      incomeExpense: cards.contains(.incomeExpense) ? incomeExpenseByMonth(ledger, range, precision: precision) : nil,
      topExpenses: cards.contains(.topExpenses) ? topExpenses(ledger, range, precision: precision) : nil,
      bankAccounts: cards.contains(.bankAccounts) ? moneyAccountRows(ledger, precision: precision) : nil,
      watchlist: cards.contains(.watchlist) ? watchlistRows(ledger, ids: watchlist, range, precision: precision) : nil)
  }

  // MARK: Helpers

  /// `fromMinor(minor, precision)` as a JavaScript number.
  static func major(_ minor: Int, _ precision: Int) -> Double {
    Money.toNumber(Money.fromMinor(Int64(minor), precision))
  }

  /// `new Map(range.months.map((m, i) => [m.key, i]))`.
  static func monthIndex(_ range: DashboardRange) -> [String: Int] {
    var index: [String: Int] = [:]
    for (i, month) in range.months.enumerated() { index[month.key] = i }
    return index
  }

  /// `accountGroup(type)`. A type this version doesn't know (the web has no
  /// such accounts) counts by its prefix, as the app's chart does, else as
  /// equity.
  static func accountGroup(_ type: String) -> String {
    if let group = AwAccountTypes.group(type) { return group }
    for group in ["asset", "liability", "income", "expense"] where type.hasPrefix(group) { return group }
    return "equity"
  }

  /// `isMoneyAccount(type)`: bank, cash and card accounts.
  static func isMoneyAccount(_ type: String) -> Bool {
    type == "asset_cash" || type == "liability_credit_card"
  }

  /// Income and expense accounts: their figure is the period's total.
  static func isProfitAndLoss(_ type: String) -> Bool {
    let group = accountGroup(type)
    return group == "income" || group == "expense"
  }

  /// `isDebitNormal(type)`: assets and expenses.
  static func isDebitNormal(_ type: String) -> Bool {
    let group = accountGroup(type)
    return group == "asset" || group == "expense"
  }

  /// `a.localeCompare(b, undefined, { numeric: true })` for account codes:
  /// runs of digits by their value, the rest in the root collation.
  static func codeOrder(_ a: String, _ b: String) -> ComparisonResult {
    a.compare(b, options: [.numeric], range: nil, locale: codeLocale)
  }

  private static let codeLocale = Locale(identifier: "en")

  /// A stable sort, as JavaScript's `Array.prototype.sort` is.
  static func stableSorted<T>(_ items: [T], by order: (T, T) -> ComparisonResult) -> [T] {
    items.enumerated().sorted { left, right in
      switch order(left.element, right.element) {
      case .orderedAscending: true
      case .orderedDescending: false
      case .orderedSame: left.offset < right.offset
      }
    }.map(\.element)
  }
}
