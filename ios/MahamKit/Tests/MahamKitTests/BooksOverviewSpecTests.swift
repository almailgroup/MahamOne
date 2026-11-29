import Foundation
import Testing

@testable import MahamKit

/// The web's own tests of the overview (`model.test.ts`), on the same
/// made-up ledger (the fixture's "main" one).
@Suite struct BooksOverviewSpecTests {
  let now = "2026-10-21"
  let dec = FiscalYearEnd.december31
  let march = FiscalYearEnd(month: 3, day: 31)
  let june = FiscalYearEnd(month: 6, day: 15)

  func ledger(archivedPetty: Bool = false) throws -> OverviewLedger {
    var ledger = try OverviewFixture.ledger("main")
    if archivedPetty {
      ledger.accounts = ledger.accounts.map { account in
        var copy = account
        if copy.id == "petty" { copy.archived = true }
        return copy
      }
    }
    return ledger
  }

  // MARK: The period

  @Test func lastTwelveMonthsToToday() {
    let range = BooksOverview.dashboardRange(.last12Months, now: now, yearEnd: dec)
    #expect([range.from, range.to] == ["2025-11-01", now])
    #expect(range.months.count == 12)
    #expect(range.months.first?.key == "2025-11")
    #expect(range.months.last == MonthSpan(key: "2026-10", from: "2026-10-01", to: now))
  }

  @Test func financialYearNotEndingInDecember() {
    let this = BooksOverview.dashboardRange(.thisYear, now: now, yearEnd: march)
    #expect([this.from, this.to] == ["2026-04-01", now])
    #expect(this.months.count == 7)
    let last = BooksOverview.dashboardRange(.lastYear, now: now, yearEnd: march)
    #expect([last.from, last.to] == ["2025-04-01", "2026-03-31"])
    #expect(
      last.months.map(\.key) == [
        "2025-04", "2025-05", "2025-06", "2025-07", "2025-08", "2025-09", "2025-10", "2025-11", "2025-12",
        "2026-01", "2026-02", "2026-03",
      ])
    // A year ending mid-month cuts its first and last months.
    let mid = BooksOverview.dashboardRange(.lastYear, now: now, yearEnd: june)
    #expect([mid.from, mid.to] == ["2025-06-16", "2026-06-15"])
    #expect(mid.months.first == MonthSpan(key: "2025-06", from: "2025-06-16", to: "2025-06-30"))
    #expect(mid.months.last == MonthSpan(key: "2026-06", from: "2026-06-01", to: "2026-06-15"))
    #expect(mid.months.count == 13)
    let thisMid = BooksOverview.dashboardRange(.thisYear, now: now, yearEnd: june)
    #expect(thisMid.months.first == MonthSpan(key: "2026-06", from: "2026-06-16", to: "2026-06-30"))
  }

  @Test func sixMonths() {
    let range = BooksOverview.dashboardRange(.last6Months, now: "2026-02-10", yearEnd: dec)
    #expect(range.from == "2025-09-01")
    #expect(range.months.map(\.key) == ["2025-09", "2025-10", "2025-11", "2025-12", "2026-01", "2026-02"])
  }

  // MARK: Cash flow

  @Test func cashFlowClosesAtTheCashInTheBank() throws {
    let range = BooksOverview.dashboardRange(.last12Months, now: now, yearEnd: dec)
    let flow = BooksOverview.monthlyCashFlow(try ledger(), range, precision: 3)
    for i in 1..<flow.months.count { #expect(flow.months[i].opening == flow.months[i - 1].closing) }
    #expect(flow.months.first?.opening == flow.opening)
    #expect(flow.months.last?.closing == flow.closing)
    #expect(flow.closing == 14_909.5)
    #expect(flow.closing == BooksOverview.moneyAccountRows(try ledger(), precision: 3).cash)
  }

  @Test func transferBetweenBankAndCashIsNeitherInNorOut() throws {
    let range = BooksOverview.dashboardRange(.last12Months, now: now, yearEnd: dec)
    let months = BooksOverview.monthlyCashFlow(try ledger(), range, precision: 3).months
    let april = try #require(months.first { $0.key == "2026-04" })
    #expect([april.incoming, april.outgoing] == [0, 0])
    let july = try #require(months.first { $0.key == "2026-07" })
    #expect([july.incoming, july.outgoing] == [0, 292.25])
  }

  @Test func cashFlowCountsTheAccountsInUse() throws {
    let books = try ledger(archivedPetty: true)
    let range = BooksOverview.dashboardRange(.last12Months, now: now, yearEnd: dec)
    let flow = BooksOverview.monthlyCashFlow(books, range, precision: 3)
    #expect(flow.closing == BooksOverview.moneyAccountRows(books, precision: 3).cash)
    #expect(flow.closing == 14_751.75)
  }

  @Test func cashFlowForAYearEndingInMarch() throws {
    let range = BooksOverview.dashboardRange(.lastYear, now: now, yearEnd: march)
    let flow = BooksOverview.monthlyCashFlow(try ledger(), range, precision: 3)
    // The capital came in during that year.
    #expect(flow.opening == 0)
    #expect(flow.closing == 10_600)
  }

  // MARK: Income and expense

  @Test func incomeOnTheAccrualBasis() throws {
    let range = BooksOverview.dashboardRange(.last12Months, now: now, yearEnd: dec)
    let months = BooksOverview.incomeExpenseByMonth(try ledger(), range, precision: 3).months
    #expect(months.first { $0.key == "2025-11" }?.income == 3000)
    #expect(months.first { $0.key == "2025-12" }?.income == 0)
  }

  // MARK: Top expenses

  @Test func topExpensesAndTheRestTogether() throws {
    let range = BooksOverview.dashboardRange(.last12Months, now: now, yearEnd: dec)
    let top = BooksOverview.topExpenses(try ledger(), range, precision: 3)
    #expect(top.rows.map(\.account.id) == ["salaries", "rent", "cogs", "travel", "fuel"])
    #expect(top.rows.map(\.amount) == [1800, 600, 400, 250, 75.5])
    #expect(top.other == 92.25)
    #expect(top.otherCount == 3)
    #expect(top.total == 3217.75)
    let six = BooksOverview.topExpenses(
      try ledger(), BooksOverview.dashboardRange(.last6Months, now: now, yearEnd: dec), precision: 3, limit: 2)
    #expect(six.rows.map(\.account.id) == ["cogs", "travel"])
  }

  // MARK: Bank and card accounts

  @Test func bankAndCardAccounts() throws {
    let figures = BooksOverview.moneyAccountRows(try ledger(), precision: 3)
    #expect(figures.rows.map(\.account.id) == ["bank", "petty", "card"])
    #expect(figures.rows.map(\.kind) == [.bank, .bank, .card])
    #expect(figures.rows.map(\.balance) == [14_751.75, 157.75, 75.5])
    // Spending on the card is a credit on the liability: it shows as owed, positive.
    #expect(figures.owed == 75.5)
    #expect(figures.cash == 14_909.5)
    let archived = BooksOverview.moneyAccountRows(try ledger(archivedPetty: true), precision: 3)
    #expect(archived.rows.map(\.account.id) == ["bank", "card"])
  }

  // MARK: The watchlist

  @Test func watchlistBalancesAndPeriodTotals() throws {
    let range = BooksOverview.dashboardRange(.last6Months, now: now, yearEnd: dec)
    let rows = BooksOverview.watchlistRows(
      try ledger(), ids: ["card", "missing", "sales", "capital", "travel"], range, precision: 3)
    #expect(rows.map(\.account.id) == ["card", "sales", "capital", "travel"])
    #expect(rows.map(\.kind) == [.balance, .period, .balance, .period])
    #expect(rows.map(\.amount) == [75.5, 5000, 10_050, 250])
    let all = BooksOverview.watchlistRows(try ledger(), ids: try ledger().accounts.map(\.id), range, precision: 3)
    #expect(all.count == BooksOverview.watchlistSize)
  }

  // MARK: Who sees which card

  @Test func staffSeeNoCardThatCouldShowSalaries() throws {
    #expect(BooksOverview.overviewCards(peopleHidden: true) == [.receivables, .payables, .cashFlow, .bankAccounts])
    #expect(BooksOverview.overviewCards(peopleHidden: false).count == 7)
    #expect(!BooksOverview.overviewCards(peopleHidden: false, hidden: [.watchlist, .payables]).contains(.watchlist))
    let range = BooksOverview.dashboardRange(.last12Months, now: now, yearEnd: dec)
    let seen = BooksOverview.ledgerFigures(
      try ledger(), range, cards: BooksOverview.overviewCards(peopleHidden: true), watchlist: ["salaries", "rent"],
      precision: 3)
    #expect(seen.incomeExpense == nil)
    #expect(seen.topExpenses == nil)
    #expect(seen.watchlist == nil)
    #expect(seen.cashFlow != nil && seen.bankAccounts != nil)
    #expect(!String(describing: seen).contains("salaries"))
    let all = BooksOverview.ledgerFigures(
      try ledger(), range, cards: BooksOverview.overviewCards(peopleHidden: false), watchlist: ["salaries"],
      precision: 3)
    #expect(all.watchlist?.map(\.account.id) == ["salaries"])
    #expect(all.topExpenses?.rows.first?.account.id == "salaries")
  }

  // MARK: What each person chose

  @Test func choicesStartAtTheDefaults() {
    for raw in [nil, "", "not json", "[]", "{\"period\":\"next-century\"}"] {
      #expect(BooksOverview.readDashboardPrefs(raw) == DashboardPrefs(period: .last12Months, watchlist: [], hidden: []))
    }
  }

  @Test func choicesKeepWhatCanBeRead() {
    let raw =
      #"{"period":"last-year","watchlist":["a","a",3,"b","c","d","e","f","g","h","i"],"hidden":["payables","a-newer-card","payables"]}"#
    let prefs = BooksOverview.readDashboardPrefs(raw)
    #expect(prefs == DashboardPrefs(period: .lastYear, watchlist: ["a", "b", "c", "d", "e", "f", "g", "h"], hidden: [.payables]))
    #expect(prefs.json == #"{"period":"last-year","watchlist":["a","b","c","d","e","f","g","h"],"hidden":["payables"]}"#)
    #expect(BooksOverview.prefsKey("co") == "dashboard:co")
  }
}
