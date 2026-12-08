import Foundation
import Testing

@testable import MahamKit

/// src/lib/date-input.test.ts, "knows when a typed date is complete": the rule
/// the date field uses a date by while it is typed (MahamKit/Foundation/DateInput.swift).
@Suite("date-input.test: a typed date is complete")
struct DateInputTests {
  @Test("knows when a typed date is complete")
  func knowsWhenATypedDateIsComplete() {
    #expect(DateInput.isCompleteDateText("2024-01-01"))
    #expect(DateInput.isCompleteDateText("03/10/2026"))
    #expect(DateInput.isCompleteDateText("3 Oct 2026"))
    #expect(!DateInput.isCompleteDateText("3/10/20"))
    #expect(!DateInput.isCompleteDateText("2026"))
  }

  /// A pay date typed a character at a time: used once, when its year is whole.
  @Test("waits for the whole year while a date is typed")
  func waitsForTheWholeYear() {
    let typed = "30/11/2026"
    let used = (1...typed.count).map { String(typed.prefix($0)) }.filter(DateInput.isCompleteDateText)
    #expect(used == ["30/11/2026"])
    // The two that were read as 2020 and as the year 202.
    #expect(!DateInput.isCompleteDateText("30/11/20"))
    #expect(!DateInput.isCompleteDateText("30/11/202"))
    #expect(!DateInput.isCompleteDateText("05/12/202"))
    // A two-digit year is used on leaving the field, as on the web.
    #expect(!DateInput.isCompleteDateText("03/10/26"))
    #expect(DateInput.isCompleteDateText("3/1/2026"))
    #expect(DateInput.isCompleteDateText("3.10.2026"))
    #expect(DateInput.isCompleteDateText("3-10-2026"))
  }

  /// What waits for the field to be left. On the web a click on a button
  /// leaves it; in the app the button's action uses the typed date first
  /// (`DateFieldTyping`), so none of these is lost on Save.
  @Test("a two-digit year, or no year, waits for the field to be left")
  func waitsForTheFieldToBeLeft() {
    for typed in ["30/11/26", "05.12.26", "10/12/26", "1/12/26", "3/10", "٣٠/١١/٢٦"] {
      #expect(!DateInput.isCompleteDateText(typed), "\(typed)")
    }
  }

  @Test("reads Arabic digits as the web's normalizeDigits does")
  func arabicDigits() {
    #expect(DateInput.isCompleteDateText("٠٣/١٠/٢٠٢٦"))
    #expect(DateInput.isCompleteDateText("۰۳/۱۰/۲۰۲۶"))
    #expect(DateInput.isCompleteDateText("٣ اكتوبر ٢٠٢٦"))
    #expect(!DateInput.isCompleteDateText("٠٣/١٠/٢٠"))
    #expect(!DateInput.isCompleteDateText("٢٠٢٦"))
  }

  /// Each branch of the web's second test, and what neither test lets through.
  @Test("follows each part of the web's rule")
  func eachPartOfTheRule() {
    // Eight digits in a row.
    #expect(DateInput.isCompleteDateText("03102026"))
    #expect(!DateInput.isCompleteDateText("0310202"))
    #expect(!DateInput.isCompleteDateText("031020"))
    // Four digits, then another number.
    #expect(DateInput.isCompleteDateText("2026 1"))
    #expect(DateInput.isCompleteDateText("2026-10-3"))
    // Anything that is not a digit or a space, beside four digits.
    #expect(DateInput.isCompleteDateText("+2000"))
    #expect(DateInput.isCompleteDateText("2026-"))
    #expect(DateInput.isCompleteDateText("Oct 2026"))
    // Spaces alone are not enough, whichever space it is.
    #expect(!DateInput.isCompleteDateText(" 2026 "))
    #expect(!DateInput.isCompleteDateText("2026\u{00A0}"))
    #expect(!DateInput.isCompleteDateText("\t2026\u{2003}"))
    // No full year.
    #expect(!DateInput.isCompleteDateText(""))
    #expect(!DateInput.isCompleteDateText("3/10"))
    #expect(!DateInput.isCompleteDateText("+7"))
    #expect(!DateInput.isCompleteDateText("today"))
    #expect(!DateInput.isCompleteDateText("3 Oct"))
    #expect(!DateInput.isCompleteDateText("12/12/12"))
  }
}

/// The rest of `src/lib/date-input.test.ts`: the field's text, placeholder and reading what is typed.
@Suite("Date fields: the company's format and order, as the web's")
struct DateFieldInputTests {
  private let today = "2026-10-03"

  @Test func showsTheCompanyFormat() {
    #expect(DateInput.fieldText("2026-10-03", format: "dd/MM/yyyy", locale: "en-US") == "03/10/2026")
    #expect(DateInput.fieldText("2026-10-03", format: "MM/dd/yyyy", locale: "en-KW") == "10/03/2026")
    #expect(DateInput.fieldText("2026-10-03", format: "d MMM yyyy", locale: "en-KW") == "3 Oct 2026")
    #expect(DateInput.fieldText("", format: "dd/MM/yyyy", locale: "en-KW") == "")
  }

  @Test func arabicMonthNamesAndPlaceholder() {
    #expect(DateInput.fieldText("2026-10-03", format: "d MMM yyyy", locale: "ar-KW-u-nu-latn") == "3 أكتوبر 2026")
    #expect(DateInput.fieldText("2026-10-03", format: "dd/MM/yyyy", locale: "ar-KW-u-nu-latn") == "03/10/2026")
    #expect(DateInput.placeholder("dd/MM/yyyy", locale: "ar-KW-u-nu-latn") == "يوم/شهر/سنة")
    #expect(DateInput.placeholder("dd/MM/yyyy", locale: "en-KW") == "dd/mm/yyyy")
    #expect(DateInput.placeholder("MM/dd/yyyy", locale: "en-KW") == "mm/dd/yyyy")
  }

  @Test func basedOnLocaleIsNumeric() {
    #expect(DateInput.order("locale", locale: "en-US") == .mdy)
    #expect(DateInput.order("locale", locale: "en-GB") == .dmy)
    #expect(DateInput.order("dd/MM/yyyy", locale: "en-US") == .dmy)
    #expect(DateInput.fieldText("2026-10-03", format: "locale", locale: "en-GB") == "03/10/2026")
  }

  @Test func readsDayFirst() {
    for (typed, expected) in [
      ("03/10/2026", "2026-10-03"), ("3/10/26", "2026-10-03"), ("3.10.2026", "2026-10-03"),
      ("3-10-2026", "2026-10-03"), ("03102026", "2026-10-03"), ("3/10", "2026-10-03"), ("15", "2026-10-15"),
    ] {
      #expect(DateInput.parse(typed, order: .dmy, today: today) == expected, "\(typed)")
    }
  }

  @Test func readsMonthFirstAndISO() {
    #expect(DateInput.parse("10/03/2026", order: .mdy, today: today) == "2026-10-03")
    #expect(DateInput.parse("2026-10-03", order: .dmy, today: today) == "2026-10-03")
    #expect(DateInput.parse("2026-10-03", order: .mdy, today: today) == "2026-10-03")
  }

  @Test func readsMonthNames() {
    for (typed, expected) in [
      ("3 Oct 2026", "2026-10-03"), ("Oct 3, 2026", "2026-10-03"), ("3 october", "2026-10-03"),
      ("3 أكتوبر 2026", "2026-10-03"), ("٣ اكتوبر ٢٠٢٦", "2026-10-03"), ("٠٣/١٠/٢٠٢٦", "2026-10-03"),
      ("1 تشرين الثاني 2026", "2026-11-01"), ("1 كانون الثاني 2027", "2027-01-01"),
    ] {
      #expect(DateInput.parse(typed, order: .dmy, today: today) == expected, "\(typed)")
    }
  }

  @Test func todayAndRelative() {
    #expect(DateInput.parse("today", order: .dmy, today: today) == today)
    #expect(DateInput.parse("اليوم", order: .dmy, today: today) == today)
    #expect(DateInput.parse("+7", order: .dmy, today: today) == "2026-10-10")
    #expect(DateInput.parse("+1m", order: .dmy, today: today) == "2026-11-03")
    #expect(DateInput.parse("+2w", order: .dmy, today: today) == "2026-10-17")
    #expect(DateInput.parse("tomorrow", order: .dmy, today: today) == "2026-10-04")
    #expect(DateInput.addMonths("2026-01-31", 1) == "2026-02-28")
  }

  @Test func rejectsWhatIsNotADate() {
    for typed in ["31/02/2026", "13/13/2026", "hello", ""] {
      #expect(DateInput.parse(typed, order: .dmy, today: today) == nil, "\(typed)")
    }
  }
}
