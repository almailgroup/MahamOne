import Testing

@testable import MahamKit

/// Each case's answers are the website's `NumberInput` parse, run in node.
@Suite("A number typed in a field")
struct NumberInputTextTests {
  static let cases: [(String, Double?, Double?)] = [
    ("", 0, 0),
    ("-", 0, 0),
    (".", 0, 0),
    (",", 0, 0),
    ("0.", 0, 0),
    ("1,5", 1.5, 1.5),
    ("0,250", 0.25, 0.25),
    ("12,500", 12500, 12500),
    ("-12,500", -12500, 12500),
    ("-0,250", -0.25, 0.25),
    (",250", 0.25, 0.25),
    ("1,234.5", 1234.5, 1234.5),
    ("1.234,56", 1234.56, 1234.56),
    ("1.234.567,8", 1234567.8, 1234567.8),
    ("1,234,567", 1234567, 1234567),
    ("1,2,3", 123, 123),
    ("١٢٣٫٥", 123.5, 123.5),
    ("١٬٢٣٤", 1234, 1234),
    (" 1 234 ", 1234, 1234),
    ("-12.5", -12.5, 12.5),
    ("+3", 3, 3),
    ("+", nil, nil),
    ("1e3", 1000, 1000),
    (".5", 0.5, 0.5),
    ("5.", 5, 5),
    ("abc", nil, nil),
    ("1.2.3", nil, nil),
    ("1.234,5,6", nil, nil),
    ("Infinity", nil, nil),
    ("-0", 0, 0),
    ("12,5000", 12.5, 12.5),
    ("٠٫٢٥٠", 0.25, 0.25),
    ("1,234.5,6", nil, nil),
  ]

  @Test("reads as the website's NumberInput, with and without negatives")
  func asTheWebsite() {
    for (typed, signed, positive) in Self.cases {
      #expect(NumberInputText.parse(typed) == signed, "\(typed)")
      #expect(NumberInputText.parse(typed, allowNegative: false) == positive, "\(typed)")
    }
  }
}
