import Foundation
import Testing

@testable import MahamKit

/// The ports behind the Books document pages (an expired payment link in the
/// WhatsApp message, the recurring editor's placeholders, recurring invoices
/// made as the app opens), against the web's own answers for invented records
/// (src/lib/whatsapp.ts, src/lib/placeholders.ts, src/db/recurring.ts).
@Suite("Books documents: as the web shows and makes them")
struct BooksDocumentsParityTests {
  static let web = try! JSONValue.parse(Data(#"{"expired":[{"link":null,"day":"2026-11-30","expired":false},{"link":{"expiresAt":null},"day":"2026-11-30","expired":false},{"link":{"expiresAt":""},"day":"2026-11-30","expired":false},{"link":{"expiresAt":"2026-11-29"},"day":"2026-11-30","expired":true},{"link":{"expiresAt":"2026-11-30"},"day":"2026-11-30","expired":false},{"link":{"expiresAt":"2026-12-01"},"day":"2026-11-30","expired":false}],"examples":[{"date":"2026-11-01","locale":"en-KW","examples":[{"token":":MONTH","example":"November"},{"token":":MONTHYEAR","example":"November 2026"},{"token":":QUARTER","example":"Q4"},{"token":":YEAR","example":"2026"},{"token":":MONTH+1","example":"December"}]},{"date":"2026-12-15","locale":"ar-KW-u-nu-latn","examples":[{"token":":MONTH","example":"ديسمبر"},{"token":":MONTHYEAR","example":"ديسمبر 2026"},{"token":":QUARTER","example":"الربع 4"},{"token":":YEAR","example":"2026"},{"token":":MONTH+1","example":"يناير"}]},{"date":"2026-03-31","locale":"en-KW","examples":[{"token":":MONTH","example":"March"},{"token":":MONTHYEAR","example":"March 2026"},{"token":":QUARTER","example":"Q1"},{"token":":YEAR","example":"2026"},{"token":":MONTH+1","example":"April"}]}]}"#.utf8))

  @Test func paymentLinksExpireAsOnTheWeb() {
    for row in Self.web["expired"]?.array ?? [] {
      let link = row["link"].flatMap { $0.isNull ? nil : $0 }
      #expect(
        DcPaymentLinks.isExpired(link, today: row["day"]?.string ?? "") == row["expired"]?.bool,
        "\(String(describing: link))")
    }
    let company: JSONValue = ["payment": ["paymentLink": "  https://pay.example/company  "]]
    let doc: JSONValue = ["paymentLink": ["url": "https://pay.example/inv", "expiresAt": "2026-11-30"]]
    #expect(DcPaymentLinks.documentLink(doc, company: company, today: "2026-11-30") == "https://pay.example/inv")
    #expect(DcPaymentLinks.documentLink(doc, company: company, today: "2026-12-01") == "https://pay.example/company")
    #expect(DcPaymentLinks.documentLink(doc, company: nil, today: "2026-12-01") == "")
    #expect(DcPaymentLinks.documentLink(["paymentLink": ["url": ""]], company: company, today: "2026-12-01") == "https://pay.example/company")
  }

  @Test func placeholderExamplesAsOnTheWeb() {
    for row in Self.web["examples"]?.array ?? [] {
      let got = PmPlaceholders.examples(date: row["date"]?.string ?? "", locale: row["locale"]?.string ?? "")
      let want = (row["examples"]?.array ?? []).map { ($0["token"]?.string ?? "", $0["example"]?.string ?? "") }
      #expect(got.map(\.token) == want.map(\.0))
      #expect(got.map(\.example) == want.map(\.1))
    }
    #expect(PmPlaceholders.locale("en", companyLocale: "en-KW") == "en-KW")
  }

  /// The app makes each due invoice in a write of its own, as the web's
  /// `issueNow` makes it in a transaction of its own: every table ends as the
  /// web's `generateDueInvoices` leaves it.
  @Test func dueInvoicesOneWriteEachMatchTheWeb() throws {
    let scenarios = try WriteParity.scenarios("payments").filter { $0.input["action"]?.string == "generateDueInvoices" }
    #expect(!scenarios.isEmpty)
    for scenario in scenarios {
      var tables = scenario.before.mapValues { rows in
        Dictionary(rows.compactMap { row in row["id"]?.string.map { ($0, row) } }, uniquingKeysWith: { _, last in last })
      }
      var counter = scenario.idStart
      let companyId = scenario.input["companyId"]?.string ?? ""
      func context() -> WriteContext {
        let snapshot = tables
        return WriteContext(
          companyId: companyId, userId: scenario.userId, userName: scenario.userName, role: scenario.role,
          now: scenario.now, today: scenario.today,
          makeId: {
            counter += 1
            return WriteScenario.fixedId(counter)
          },
          records: { snapshot[$0] ?? [:] })
      }
      let asOf = scenario.input["asOf"]?.string ?? scenario.today
      let ids = PmRecurring.profiles(context(), companyId: companyId).map(\.dcId)
      for id in ids {
        var tries = 0
        while tries < 120 {
          tries += 1
          guard PmRecurring.isDue(context(), profileId: id, asOf: asOf) else { break }
          let write = context()
          guard (try? PmRecurring.issueNow(write, profileId: id)) != nil else { break }
          for change in write.changes {
            switch change {
            case .put(let table, let record):
              if let key = record["id"]?.string { tables[table, default: [:]][key] = record }
            case .delete(let table, let key):
              tables[table]?[key] = nil
            }
          }
        }
      }
      var result: [String: [JSONValue]] = [:]
      for (table, rows) in tables where !rows.isEmpty { result[table] = rows.keys.sorted().compactMap { rows[$0] } }
      WriteParity.assertMatches(result, scenario.after, scenario: scenario.name)
    }
  }

  @Test func aProfileGoneIsNotDue() {
    let ctx = WriteContext(companyId: "c1", userId: nil, role: .owner, today: "2026-11-30", records: { _ in [:] })
    #expect(!PmRecurring.isDue(ctx, profileId: "nope", asOf: "2026-11-30"))
  }
}
