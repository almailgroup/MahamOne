import Foundation

// The part of the web's `src/lib/date-input.ts` that decides when a date
// being typed in a date field is used: at once when it has a full year,
// otherwise when the field is left.

public enum DateInput {
  /// `isCompleteDateText(input)`: typed far enough to use straight away (a
  /// full, four-digit year), rather than on leaving the field. "30/11/20" may
  /// still become 30/11/2026, so it waits.
  ///
  /// The web's test, on the text with its digits as 0-9:
  /// `/\d{4}/` and `/\d{1,2}\D+\d{1,2}|\d{4}\D+\d|\d{8}|[^\d\s]/`. That is four
  /// digits in a row, and either two numbers apart, eight digits in a row, or
  /// anything that is not a digit or a space (a month's name, a sign).
  public static func isCompleteDateText(_ input: String) -> Bool {
    var run = 0
    var longest = 0
    var numbers = 0
    var other = false
    for scalar in Money.normalizeDigits(input).unicodeScalars {
      if scalar.value >= 0x30 && scalar.value <= 0x39 {
        if run == 0 { numbers += 1 }
        run += 1
        longest = max(longest, run)
      } else {
        run = 0
        if !JSText.isWhitespace(scalar) { other = true }
      }
    }
    return longest >= 4 && (numbers >= 2 || longest >= 8 || other)
  }
}
