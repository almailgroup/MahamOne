import Foundation

// Whole numbers read from records and typed fields. Swift stops the app on a
// conversion past `Int`'s range or an overflowing sum, where the website's
// JavaScript only gets a large number; these keep such figures in a range
// that no real record reaches, so a mistyped amount or count never stops it.

extension Double {
  /// `Math.trunc(x)` as a count of days, months or the like: past ±100,000
  /// it stays at ±100,000 (beyond every date, as the website's larger figure
  /// is) and something not a number is 0, so a stored figure too large for
  /// a whole number never stops the app.
  public var wholeCount: Int {
    guard isFinite else { return 0 }
    return Int(Swift.min(100_000, Swift.max(-100_000, rounded(.towardZero))))
  }

  /// `Math.trunc(x)` as an amount in minor units (fils, cents) a record holds:
  /// past ±2^53 (the largest whole number the website holds exactly) it stays
  /// there, and something not a number is 0.
  public var minorUnits: Int {
    guard isFinite else { return 0 }
    let limit = Double(Money.minorLimit)
    return Int(Swift.min(limit, Swift.max(-limit, rounded(.towardZero))))
  }
}

extension Money {
  /// 2^53: the largest whole number the website's numbers hold exactly.
  public static let minorLimit: Int64 = 9_007_199_254_740_992

  /// Minor units kept within ±`minorLimit`, so that sums of them can't overflow.
  public static func boundedMinor(_ minor: Int64) -> Int64 {
    Swift.min(minorLimit, Swift.max(-minorLimit, minor))
  }
}
