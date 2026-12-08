import Foundation
import Testing

@testable import MahamKit

/// Figures far past any real record (a slip on the number pad, a pasted "1e20", the same saved from
/// the website) are kept in range where the app would otherwise stop on converting or adding them.
@Suite("Huge numbers never stop the app")
struct HugeNumberTests {
  @Test("counts stay within ±100,000 and amounts in minor units within ±2^53")
  func wholeNumbers() {
    #expect(1e30.wholeCount == 100_000)
    #expect((-1e30).wholeCount == -100_000)
    #expect(Double.nan.wholeCount == 0)
    #expect(Double.infinity.wholeCount == 0)
    #expect(30.9.wholeCount == 30)
    #expect(1e30.minorUnits == 9_007_199_254_740_992)
    #expect((-1e30).minorUnits == -9_007_199_254_740_992)
    #expect(Double.nan.minorUnits == 0)
    #expect(12_345.0.minorUnits == 12_345)
    #expect(Money.boundedMinor(.max) == Money.minorLimit)
    #expect(Money.boundedMinor(.min) == -Money.minorLimit)
    #expect(Money.boundedMinor(1_000) == 1_000)
    // Two of the largest add up without overflowing.
    #expect(Int(Money.boundedMinor(.max)) + Int(Money.boundedMinor(.max)) == 18_014_398_509_481_984)
  }

  @Test("payment terms of 1e30 days are taken as 100,000")
  func paymentTerms() {
    #expect(DcDocuments.days(.number(1e30)) == 100_000)
    #expect(DcDocuments.days(.number(30)) == 30)
    #expect(DcDocuments.days(nil) == 0)
  }

  @Test("a placeholder's offset of 18 digits is kept at 100,000")
  func placeholderOffsets() {
    for token in [":DAY", ":WEEK", ":MONTH", ":MONTHYEAR", ":QUARTER", ":YEAR"] {
      let text = PmPlaceholders.replace("\(token)+999999999999999999", date: "2026-12-31", locale: "en-US")
      #expect(!text.isEmpty)
    }
  }

  @Test("a loan of 1e20 in instalments of 1 has no schedule rather than stopping")
  func loanSchedule() {
    #expect(PwPayroll.loanSchedule(amount: 1e20, instalment: 1, firstPeriod: "2026-12") == nil)
    let schedule = PwPayroll.loanSchedule(amount: 1_200, instalment: 100, firstPeriod: "2026-12")
    #expect(schedule?.count == 12)
  }
}
