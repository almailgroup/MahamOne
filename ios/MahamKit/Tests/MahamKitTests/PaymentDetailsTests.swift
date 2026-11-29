import Foundation
import Testing

@testable import MahamKit

/// The company's payment details (SwPaymentDetails) against the web's own
/// answers (src/features/company/bank.ts and bank-fields.tsx, in WebFixtures).
@Suite("Payment details: as the web prints them")
struct PaymentDetailsTests {
  @Test func bankDetailsArePrintedAsOnTheWeb() {
    let cases = WebFixtures["bankDetails"].array ?? []
    #expect(!cases.isEmpty)
    for item in cases {
      #expect(SwPaymentDetails.compose(item[0] ?? .null) == item[1]?.string, "\(item[0] ?? .null)")
      #expect(
        SwPaymentDetails.compose(item[0] ?? .null, wamd: " 96550000000 ") == item[2]?.string, "\(item[0] ?? .null)")
    }
  }

  @Test func aNewAccountRewritesThePrintedText() {
    let cases = WebFixtures["withBankAccount"].array ?? []
    #expect(!cases.isEmpty)
    for item in cases {
      let made = SwPaymentDetails.withAccount(item[0] ?? .null, item[1] ?? .null)
      #expect(made.sameData(item[2] ?? .null), "\(item[1] ?? .null)")
    }
  }

  @Test func theAccountIsReadAsOnTheWeb() {
    for item in WebFixtures["bankAccountOf"].array ?? [] {
      #expect(SwPaymentDetails.accountOf(item[0] ?? .null).sameData(item[1] ?? .null), "\(item[0] ?? .null)")
    }
  }

  @Test func ibansAreCheckedAsOnTheWeb() {
    let cases = WebFixtures["ibanProblem"].array ?? []
    #expect(!cases.isEmpty)
    for item in cases {
      let problem = SwPaymentDetails.ibanProblem(item[0]?.string ?? "").map { I18n.interpolate($0.key, $0.vars) }
      #expect(problem == item[1]?.string, "\(item[0] ?? .null)")
    }
  }

  @Test func chequePrintingOffLeavesTheSettingOut() {
    let on = SwPaymentDetails.withChequePrinting(["name": "A", "chequePrinting": false], true)
    #expect(on["chequePrinting"] == true)
    let off = SwPaymentDetails.withChequePrinting(on, false)
    #expect(off["chequePrinting"] == nil)
    #expect(SwPaymentDetails.linkInvalid("tap.company/pay"))
    #expect(!SwPaymentDetails.linkInvalid(" https://pay.example.com/x "))
    #expect(!SwPaymentDetails.linkInvalid(""))
  }
}
