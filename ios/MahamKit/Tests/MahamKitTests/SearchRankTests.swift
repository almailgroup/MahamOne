import Foundation
import Testing

@testable import MahamKit

/// The web's `src/features/search/rank.test.ts`, case for case: the same
/// normalisation, the same matches in the same order.
@Suite struct SearchRankTests {
  private func contact(_ id: String, _ name: String, _ nameAr: String? = nil) -> SearchEntry {
    SearchEntry(key: "contact:\(id)", kind: .client, title: name, to: "/clients/\(id)", names: [name, nameAr])
  }

  private var entries: [SearchEntry] {
    [
      contact("1", "Al Noor Trading", "شركة النور للتجارة"),
      contact("2", "Noorani Contracting"),
      contact("3", "Gulf Bank Supplies", "إمدادات الخليج"),
      SearchEntry(
        key: "document:1", kind: .document, title: "Invoice INV-2026-0001", to: "/invoices/1",
        names: ["INV-2026-0001"], terms: ["Al Noor Trading", "شركة النور للتجارة", "Invoice"],
        numbers: ["INV-2026-0001"], amounts: [1250.75], precision: 3),
      SearchEntry(
        key: "page:/invoices", kind: .page, title: "Invoices", to: "/invoices", names: ["Invoices", "الفواتير"],
        boost: 30),
    ]
  }

  private func keys(_ query: String) -> [String] { SearchRank.search(entries, query).map(\.key) }

  // MARK: normalizeSearch

  @Test func foldsTheFormsOfArabicLettersAndDropsVowelMarks() {
    #expect(SearchNormalize.normalize("أحمد") == SearchNormalize.normalize("احمد"))
    #expect(SearchNormalize.normalize("إبراهيم") == "ابراهيم")
    #expect(SearchNormalize.normalize("آمنة") == "امنه")
    #expect(SearchNormalize.normalize("مستشفى") == "مستشفي")
    #expect(SearchNormalize.normalize("مُحَمَّد") == "محمد")
    #expect(SearchNormalize.normalize("شركـــة") == "شركه")
    #expect(SearchNormalize.normalize("مؤسسة") == "موسسه")
  }

  @Test func lowercasesDropsLatinAccentsAndReadsArabicDigits() {
    #expect(SearchNormalize.normalize("  Café  DU   Golfe ") == "cafe du golfe")
    #expect(SearchNormalize.normalize("٢٠٢٦") == "2026")
    #expect(SearchNormalize.compact("INV-2026-0001") == "inv20260001")
    // Joiners and direction marks go; punctuation is a space; `.@+-` stay.
    #expect(SearchNormalize.normalize("a\u{200F}b, (c) d.e@f+g-h") == "ab c d.e@f+g-h")
    #expect(SearchNormalize.normalize("Ünïcode ÇA") == "unicode ca")
    #expect(SearchNormalize.compact("١٨/٢٠٢٤/٥٥") == "18202455")
  }

  @Test func matchesEveryWordTypedAgainstAListOfFields() {
    let fields: [String?] = ["Residency", "أحمد التجريبي", "18/2024/55", nil, nil]
    #expect(SearchNormalize.textMatches("", fields))
    #expect(SearchNormalize.textMatches("residency", fields))
    #expect(SearchNormalize.textMatches("احمد", fields))
    #expect(SearchNormalize.textMatches("RESIDENCY احمد", fields))
    #expect(SearchNormalize.textMatches("١٨/٢٠٢٤", fields))
    #expect(SearchNormalize.textMatches("18202455", fields))
    #expect(!SearchNormalize.textMatches("residency passport", fields))
    #expect(!SearchNormalize.textMatches("99", fields))
  }

  @Test func readsTypedAmounts() {
    #expect(SearchNormalize.amount("1,250.750") == "1250.750")
    #expect(SearchNormalize.amount("١٢٥٠٫٧٥") == "1250.75")
    #expect(SearchNormalize.amount("KD 300") == "300")
    #expect(SearchNormalize.amount("Noor") == nil)
    // And the rest of the web's rule: a unit at either end, a trailing point, KWD before KD.
    #expect(SearchNormalize.amount("300 kwd") == "300")
    #expect(SearchNormalize.amount("KWD 1,000") == "1000")
    #expect(SearchNormalize.amount("12.") == "12")
    #expect(SearchNormalize.amount("د.ك ٥٠٠") == "500")
    #expect(SearchNormalize.amount("1.2.3") == nil)
    #expect(SearchNormalize.amount(".5") == nil)
    #expect(SearchNormalize.amount("") == nil)
  }

  // MARK: searchEntries

  @Test func putsNamesThatStartWithTheQueryFirst() {
    let found = keys("noor")
    #expect(Array(found.prefix(2)) == ["contact:2", "contact:1"])
    #expect(found.contains("document:1"))
    #expect(keys("al noor").first == "contact:1")
  }

  @Test func findsArabicNamesWhateverTheHamzaOrTaMarbuta() {
    #expect(keys("امدادات").first == "contact:3")
    #expect(keys("النور").first == "contact:1")
    #expect(keys("شركه النور").first == "contact:1")
    #expect(keys("الفواتير").first == "page:/invoices")
  }

  @Test func findsDocumentsByNumberWithOrWithoutDashesAndByAmount() {
    #expect(keys("INV-2026-0001").first == "document:1")
    #expect(keys("inv20260001").first == "document:1")
    #expect(keys("0001").first == "document:1")
    #expect(keys("1,250.750").first == "document:1")
    #expect(keys("1250.75").first == "document:1")
  }

  @Test func needsEveryWordToMatch() {
    #expect(keys("noor bank") == [])
    #expect(keys("   ") == [])
  }

  @Test func scoresAsTheWebDoes() {
    let all = entries
    func score(_ key: String, _ query: String) -> Double {
      SearchRank.score(all.first { $0.key == key }!, SearchQuery(query))
    }
    // A name that is the query (1000), that starts with it (800), a word of a name (200).
    #expect(score("contact:1", "al noor trading") == 1000)
    #expect(score("contact:2", "noor") == 800)
    #expect(score("contact:1", "noor") == 200)
    // A term only: a word of it starts with the query (2 × 60).
    #expect(score("document:1", "noor") == 120)
    // The number with or without its dashes, its end, and the amount.
    #expect(score("document:1", "inv20260001") == 950)
    #expect(score("document:1", "0001") == 650)
    #expect(score("document:1", "1250.75") == 700)
    #expect(score("document:1", "1250") == 350)
    // A page's boost comes on top.
    #expect(score("page:/invoices", "invoices") == 1030)
    #expect(score("contact:3", "zzz") == 0)
  }

  @Test func ordersEqualMatchesByTitleAndCapsTheList() {
    let many = (0..<80).map { i in
      SearchEntry(key: "c:\(i)", kind: .client, title: String(format: "Client %02d", 79 - i), to: "", names: ["Same"])
    }
    let found = SearchRank.search(many, "same")
    #expect(found.count == 50)
    #expect(found.first?.title == "Client 00")
    #expect(found.last?.title == "Client 49")
    #expect(SearchRank.search(many, "same", limit: 5).map(\.title) == (0..<5).map { String(format: "Client %02d", $0) })
  }

  @Test func searchesSeveralListsAsOne() {
    let all = entries
    let lists = [Array(all.prefix(2)), [], Array(all.dropFirst(2))]
    for query in ["noor", "al noor", "0001", "1250.75", "الفواتير", "zzz"] {
      #expect(SearchRank.search(lists, query).map(\.key) == keys(query), "\(query)")
    }
    #expect(SearchRank.search(lists, "noor", limit: 1).map(\.key) == ["contact:2"])
  }

  @Test func staysFastAndCappedOnManyRecords() {
    let many = (0..<20_000).map { i -> SearchEntry in
      let number = "INV-2026-\(String(format: "%05d", i))"
      return SearchEntry(
        key: "document:\(i)", kind: .document, title: "Invoice \(number)", to: "/invoices/\(i)", names: [number],
        terms: [i % 2 == 1 ? "Al Noor Trading" : "شركة الخليج"], numbers: [number], amounts: [Double(i) * 1.5])
    }
    let started = Date()
    for query in ["noor", "الخليج", "inv-2026-19999", "1500", "zzz"] {
      #expect(SearchRank.search(many, query).count <= 50)
    }
    #expect(SearchRank.search(many, "INV-2026-19999").first?.key == "document:19999")
    // Five searches over 20,000 records, generous for a slow machine.
    #expect(Date().timeIntervalSince(started) < 5)
  }

  // MARK: Helpers

  @Test func writesAmountsAsToFixedDoes() {
    #expect(SearchRank.toFixed(1250.75, 3) == "1250.750")
    #expect(SearchRank.toFixed(0, 3) == "0.000")
    #expect(SearchRank.toFixed(12.5, 0) == "13")
    #expect(SearchRank.toFixed(2.5, 0) == "3")
    #expect(SearchRank.toFixed(-1.5, 0) == "-2")
    // An exact half rounds up, as `toFixed`; 1.005 is just below one.
    #expect(SearchRank.toFixed(0.0625, 3) == "0.063")
    #expect(SearchRank.toFixed(9.9995, 3) == "9.999")
    #expect(SearchRank.toFixed(0.9375, 3) == "0.938")
    #expect(SearchRank.toFixed(1.005, 2) == "1.00")
    #expect(SearchRank.toFixed(99.5, 0) == "100")
    #expect(SearchRank.toFixed(1234.5678, 2) == "1234.57")
  }

  @Test func recencyGrowsWithTheDate() {
    // 2026-11-30 is day 20,787 since 1970.
    #expect(abs(SearchRank.recency("2026-11-30") - 10_787.0 / 20_000) < 1e-12)
    #expect(SearchRank.recency("2026-11-30T10:00:00Z") == SearchRank.recency("2026-11-30"))
    #expect(SearchRank.recency("1990-01-01") == 0)
    #expect(SearchRank.recency("2090-01-01") == 1)
    #expect(SearchRank.recency("") == 0)
    #expect(SearchRank.recency(nil) == 0)
    #expect(SearchRank.recency("not a date") == 0)
    #expect(SearchRank.recency("2026-11-29") < SearchRank.recency("2026-11-30"))
  }

  @Test func entriesKeepEachValueOnceAndDropBlanks() {
    let entry = SearchEntry(
      key: "k", kind: .document, title: "T", to: "", names: ["Noor", " ", nil, "NOOR"], terms: ["a"],
      numbers: ["INV-1", "inv 1", "", nil], amounts: [12.5, 3], precision: 2)
    #expect(entry.names == ["noor"])
    #expect(entry.terms == ["a", "inv-1", "inv 1"])
    #expect(entry.compact == ["inv1"])
    #expect(entry.amounts == ["12.50", "3.00"])
  }
}
