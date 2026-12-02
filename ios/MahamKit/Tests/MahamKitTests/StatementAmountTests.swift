import Testing

@testable import MahamKit

/// `parseAmount` of src/lib/banking/statement.ts, case by case.
@Suite struct StatementAmountTests {
  @Test func readsAmountsAsBanksWriteThem() {
    let cases: [(String, Double?)] = [
      ("1,250.500", 1250.5),
      ("(1,200.000)", -1200),
      ("250.000 DR", -250),
      ("250.000dr", -250),
      ("250.000 CR", 250),
      ("100-", -100),
      ("-100", -100),
      ("+75.5", 75.5),
      ("1.234,50", 1234.5),
      ("0,250", 0.25),
      ("12,500", 12500),
      ("12,5", 12.5),
      ("1.234.567", 1234567),
      ("KD 1,250.500", 1250.5),
      ("KWD 10", 10),
      ("د.ك. 100", 100),
      ("K.D. 3.250", 3.25),
      ("مدين 50", -50),
      ("دائن 50", 50),
      ("٥٠٠٫٢٥", 500.25),
      (".5", 0.5),
      ("(50) DR", 50),
      ("", nil),
      ("-", nil),
      ("abc", nil),
      ("1,2,3", 123),
    ]
    for (text, expected) in cases {
      #expect(StatementAmount.parse(text) == expected, "\(text)")
    }
  }
}
