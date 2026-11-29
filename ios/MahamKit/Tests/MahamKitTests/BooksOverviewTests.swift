import Foundation
import Testing

@testable import MahamKit

/// The Books overview gives what the web's own model gives
/// (`src/apps/books/features/dashboard/model.ts`) for the cases in
/// Fixtures/books-overview.json, written by running that model under vitest:
/// made-up ledgers (the web test's, one of edge cases, two random ones and an
/// empty one) over periods of several financial years, and the choices people
/// may have saved. Accounts in the web's outputs are written as their ids.
@Suite struct BooksOverviewTests {
  @Test func constants() throws {
    let constants = try #require(OverviewFixture.data["constants"])
    #expect(
      BooksOverview.dashboardPeriods.map { JSONValue.object(["value": .string($0.value.rawValue), "label": .string($0.label)]) }
        == constants["periods"]?.array)
    #expect(DashboardPeriod.default.rawValue == constants["defaultPeriod"]?.string)
    #expect(BooksOverview.overviewCardOrder.map(\.rawValue) == constants["overviewCards"]?.array?.compactMap(\.string))
    #expect(BooksOverview.topExpensesCount == constants["topExpenses"]?.int)
    #expect(BooksOverview.watchlistSize == constants["watchlistSize"]?.int)
    #expect(BooksOverview.prefsKey("company-123") == constants["prefsKey"]?.string)
  }

  @Test func monthSpans() throws {
    let cases = try OverviewFixture.cases("spans")
    #expect(cases.count == 8)
    for item in cases {
      let from = item["from"]?.string ?? ""
      let to = item["to"]?.string ?? ""
      #expect(.array(BooksOverview.monthSpans(from: from, to: to).map(\.webShape)) == item["out"], "\(from) – \(to)")
    }
  }

  @Test func fiscalYearStart() throws {
    let cases = try OverviewFixture.cases("fiscal")
    #expect(cases.count == 100)
    for item in cases {
      let date = item["date"]?.string ?? ""
      let end = OverviewFixture.yearEnd(item["end"])
      #expect(BooksOverview.fiscalYearStart(date, end) == item["out"]?.string, "\(date) \(end)")
    }
  }

  @Test func dashboardRange() throws {
    let cases = try OverviewFixture.cases("ranges")
    #expect(cases.count == 112)
    for item in cases {
      let range = try OverviewFixture.range(item)
      #expect(range.webShape == item["out"], "\(item["period"]?.string ?? "") \(item["now"]?.string ?? "")")
    }
  }

  @Test func ledgerFigures() throws {
    let cases = try OverviewFixture.cases("figures")
    #expect(cases.count == 74)
    for item in cases {
      let name = item["ledger"]?.string ?? ""
      let ledger = try OverviewFixture.ledger(name)
      let range = try OverviewFixture.range(item)
      let precision = try #require(item["precision"]?.int)
      let cards = (item["cards"]?.array ?? []).compactMap { $0.string.flatMap(OverviewCard.init(rawValue:)) }
      let watchlist = (item["watchlist"]?.array ?? []).compactMap(\.string)
      let figures = BooksOverview.ledgerFigures(ledger, range, cards: cards, watchlist: watchlist, precision: precision)
      let label = "\(name) \(range.period.rawValue) \(range.from)…\(range.to) p\(precision) \(cards.map(\.rawValue))"
      let out = item["out"]
      #expect((figures.cashFlow?.webShape ?? .null) == out?["cashFlow"], "cash flow: \(label)")
      #expect((figures.incomeExpense?.webShape ?? .null) == out?["incomeExpense"], "income and expense: \(label)")
      #expect((figures.topExpenses?.webShape ?? .null) == out?["topExpenses"], "top expenses: \(label)")
      #expect((figures.bankAccounts?.webShape ?? .null) == out?["bankAccounts"], "bank accounts: \(label)")
      #expect((figures.watchlist.map { JSONValue.array($0.map(\.webShape)) } ?? .null) == out?["watchlist"], "watchlist: \(label)")
    }
  }

  @Test func topExpensesWithOtherLimits() throws {
    let cases = try OverviewFixture.cases("tops")
    #expect(cases.count == 90)
    for item in cases {
      let name = item["ledger"]?.string ?? ""
      let ledger = try OverviewFixture.ledger(name)
      let range = try OverviewFixture.range(item)
      let limit = item["limit"]?.int
      let top =
        limit.map { BooksOverview.topExpenses(ledger, range, precision: 3, limit: $0) }
        ?? BooksOverview.topExpenses(ledger, range, precision: 3)
      #expect(top.webShape == item["out"], "\(name) \(range.from)…\(range.to) limit \(limit.map(String.init) ?? "default")")
    }
  }

  @Test func watchlistsOfOtherIds() throws {
    let cases = try OverviewFixture.cases("watches")
    #expect(cases.count == 36)
    for item in cases {
      let ledger = try OverviewFixture.ledger(item["ledger"]?.string ?? "")
      let range = try OverviewFixture.range(item)
      let ids = (item["ids"]?.array ?? []).compactMap(\.string)
      let rows = BooksOverview.watchlistRows(ledger, ids: ids, range, precision: 3)
      #expect(.array(rows.map(\.webShape)) == item["out"], "\(ids) \(range.from)…\(range.to)")
    }
  }

  @Test func cards() throws {
    for item in try OverviewFixture.cases("cards") {
      let peopleHidden = item["peopleHidden"]?.bool ?? false
      let hidden = (item["hidden"]?.array ?? []).compactMap(\.string)
      let cards = BooksOverview.overviewCards(peopleHidden: peopleHidden, hidden: hidden)
      #expect(cards.map(\.rawValue) == item["out"]?.array?.compactMap(\.string), "\(peopleHidden) \(hidden)")
    }
    let defaults = try #require(OverviewFixture.data["defaultCards"])
    #expect(BooksOverview.overviewCards(peopleHidden: false).map(\.rawValue) == defaults["out"]?.array?.compactMap(\.string))
    for item in try OverviewFixture.cases("isCard") {
      #expect(BooksOverview.isOverviewCard(item["value"]) == item["out"]?.bool, "\(String(describing: item["value"]))")
    }
    for item in try OverviewFixture.cases("isPeriod") {
      #expect(BooksOverview.isDashboardPeriod(item["value"]) == item["out"]?.bool, "\(String(describing: item["value"]))")
    }
  }

  @Test func savedChoices() throws {
    let cases = try OverviewFixture.cases("prefs")
    #expect(cases.count == 30)
    for item in cases {
      let raw = item["raw"]?.string
      let prefs = BooksOverview.readDashboardPrefs(raw)
      #expect(prefs.webShape == item["out"], "\(raw ?? "null")")
      // What the web would store again, to the byte.
      #expect(prefs.json == item["stored"]?.string, "\(raw ?? "null")")
      #expect(BooksOverview.readDashboardPrefs(prefs.json) == prefs)
    }
  }
}

// MARK: The fixture

enum OverviewFixture {
  static let data: JSONValue = {
    guard let url = Bundle.module.url(forResource: "books-overview", withExtension: "json", subdirectory: "Fixtures"),
      let bytes = try? Data(contentsOf: url), let value = try? JSONValue.parse(bytes)
    else { return .null }
    return value
  }()

  struct Missing: Error {
    let what: String
  }

  static func cases(_ key: String) throws -> [JSONValue] {
    guard let list = data[key]?.array else { throw Missing(what: key) }
    return list
  }

  /// A made-up ledger of the fixture; its lines are [date, accountId, amount, sourceId].
  static func ledger(_ name: String) throws -> OverviewLedger {
    guard let ledger = data["ledgers"]?[name] else { throw Missing(what: "ledger \(name)") }
    let lines = (ledger["lines"]?.array ?? []).map { line in
      OverviewLine(
        date: line[0]?.string ?? "", accountId: line[1]?.string ?? "", amount: line[2]?.int ?? 0,
        sourceId: line[3]?.string ?? "")
    }
    let accounts = (ledger["accounts"]?.array ?? []).map { account in
      OverviewAccount(
        id: account["id"]?.string ?? "", code: account["code"]?.string ?? "", name: account["name"]?.string ?? "",
        nameAr: account["nameAr"]?.string, type: account["type"]?.string ?? "",
        archived: account["archived"]?.bool ?? false)
    }
    return OverviewLedger(lines: lines, accounts: accounts)
  }

  static func yearEnd(_ value: JSONValue?) -> FiscalYearEnd {
    FiscalYearEnd(month: value?["month"]?.int ?? 12, day: value?["day"]?.int ?? 31)
  }

  /// The range of a case's `period`, `now` and `yearEnd`.
  static func range(_ item: JSONValue) throws -> DashboardRange {
    guard let text = item["period"]?.string, let period = DashboardPeriod(rawValue: text),
      let now = item["now"]?.string
    else { throw Missing(what: "period") }
    return BooksOverview.dashboardRange(period, now: now, yearEnd: yearEnd(item["yearEnd"]))
  }
}

// MARK: The web's shapes

extension MonthSpan {
  var webShape: JSONValue { ["key": .string(key), "from": .string(from), "to": .string(to)] }
}

extension DashboardRange {
  var webShape: JSONValue {
    ["period": .string(period.rawValue), "from": .string(from), "to": .string(to), "months": .array(months.map(\.webShape))]
  }
}

extension CashFlowFigures {
  var webShape: JSONValue {
    [
      "months": .array(
        months.map {
          [
            "key": .string($0.key), "opening": .number($0.opening), "incoming": .number($0.incoming),
            "outgoing": .number($0.outgoing), "closing": .number($0.closing),
          ]
        }),
      "opening": .number(opening), "incoming": .number(incoming), "outgoing": .number(outgoing),
      "closing": .number(closing),
    ]
  }
}

extension IncomeExpenseFigures {
  var webShape: JSONValue {
    [
      "months": .array(
        months.map {
          ["key": .string($0.key), "income": .number($0.income), "expense": .number($0.expense), "profit": .number($0.profit)]
        }),
      "income": .number(income), "expense": .number(expense), "profit": .number(profit),
    ]
  }
}

extension TopExpenseFigures {
  var webShape: JSONValue {
    [
      "rows": .array(rows.map { ["account": .string($0.account.id), "amount": .number($0.amount)] }),
      "other": .number(other), "otherCount": .number(Double(otherCount)), "total": .number(total),
    ]
  }
}

extension MoneyAccountFigures {
  var webShape: JSONValue {
    [
      "rows": .array(
        rows.map { ["account": .string($0.account.id), "kind": .string($0.kind.rawValue), "balance": .number($0.balance)] }),
      "cash": .number(cash), "owed": .number(owed),
    ]
  }
}

extension WatchRow {
  var webShape: JSONValue { ["account": .string(account.id), "kind": .string(kind.rawValue), "amount": .number(amount)] }
}

extension DashboardPrefs {
  var webShape: JSONValue {
    [
      "period": .string(period.rawValue), "watchlist": .array(watchlist.map(JSONValue.string)),
      "hidden": .array(hidden.map { .string($0.rawValue) }),
    ]
  }
}
