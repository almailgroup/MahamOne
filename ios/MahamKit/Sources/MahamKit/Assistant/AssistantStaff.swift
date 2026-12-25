import Foundation

/// What was said of an employee's leave or loan, beside who it is for and how much.
public struct AssistantStaffDraft: Equatable, Sendable {
  /// A type of the law ("annual", "sick"…); nil when it wasn't said.
  public var leave: String?
  /// "2026-12-27": the first day of the leave.
  public var start: String?
  /// Its last day.
  public var end: String?
  /// "Three days": as many as the company counts, when no last day was said.
  public var days: Int?
  /// "50 a month", taken back from pay.
  public var monthly: Double?
  /// "Over five months".
  public var months: Int?

  public init(
    leave: String? = nil, start: String? = nil, end: String? = nil, days: Int? = nil, monthly: Double? = nil,
    months: Int? = nil
  ) {
    self.leave = leave
    self.start = start
    self.end = end
    self.days = days
    self.monthly = monthly
    self.months = months
  }

  public static let leaveTypes = PwLeaveCheck.typeOrder
}

// Leave and loans of the staff: "Sami is on sick leave from Sunday to Tuesday",
// "سجل سلفة ٢٠٠ دينار لسامي". Told of someone the company knows, or asked for by a
// verb; a policy, a balance, a request or a wish is something else.

extension AssistantReading {
  private typealias Day = (range: Range<Int>, date: String)

  /// Words that make it something else than a leave taken or a loan paid.
  private static let otherStaff = W.set(
    "policy, policies, balance, balances, opening, reason, reasons, request, requests, requested, approve, approval, "
      + "reject, cancel, report, list, form, template, rules, rule, entitlement, encashment, settlement, bank, back, "
      + "repaid, repay, repayment, returned, return, finished, ended, if, before, after, except, not, no, didnt, isnt, "
      + "calendar, certificate, letter, task, "
      + "رصيد, سياسة, طلب, طلبت, يطلب, تطلب, موافقة, وافق, ارفض, سبب, اسباب, تقرير, قائمة, نموذج, البنك, بنك, رجع, "
      + "رجعت, سدد, سددت, يسدد, اذا, قبل, بعد, مو, ما, مب, لا, ليس, شهادة, رسالة, كتاب, مهمة"
  ).subtracting(["بعد"])

  private static let givesVerbs = W.createVerbs.union(W.createFirst).union(W.giving).union(W.payVerbs)
    .union(W.set("put, book, mark, set, lend, advance, grant, اعط, عطي, اعطي, خل, خلي, اصرف, نصرف"))
  /// "Sami is on leave", "سامي ماخذ اجازة", "we gave Sami a loan".
  private static let tellsVerbs = W.set(
    "is, was, will, be, called, took, takes, taking, take, has, had, have, goes, going, gave, given, gets, got, paid, "
      + "lent, عنده, عندها, ماخذ, ماخذة, اخذ, اخذت, ياخذ, تاخذ, بياخذ, بتاخذ, راح, يكون, كان, كانت, طالع, طالعة, عطينا, عطيت, "
      + "عطيته, اعطينا, صرفنا, صرفت, دفعنا")
  private static let pastVerbs = W.set("was, took, had, were, last, اخذ, اخذت, كان, كانت, الماضي, فات, اللي")
  private static let sickSaid = W.set("sick, ill, unwell, medical, مريض, مريضة, مرضية, مرضي, المرضية, تعبان, تعبانة")
  private static let leaveKinds: [(type: String, words: Set<String>)] = [
    ("sick", sickSaid), ("maternity", W.set("maternity, امومة, وضع, ولادة")),
    ("hajj", W.set("hajj, haj, pilgrimage, حج, الحج")),
    ("bereavement", W.set("bereavement, وفاة, عزاء, حداد")),
    ("annual", W.set("annual, vacation, holiday, yearly, سنوية, السنوية, اعتيادية, دورية")),
  ]
  private static let unpaid = W.phrases("unpaid, without pay, no pay, بدون راتب, بدون اجر, بدون معاش")
  private static let staffWords = W.set(
    "employee, worker, staff, driver, day, days, off, time, leave, from, until, till, through, starting, start, ending, "
      + "and, on, for, out, away, salary, advance, loan, his, her, their, instalment, instalments, installment, "
      + "installments, monthly, month, per, each, every, over, him, them, "
      + "موظف, الموظف, العامل, السائق, يوم, ايام, من, لين, الى, حتى, لغاية, ابتداء, تبدا, يبدا, و, راتب, الراتب, "
      + "قسط, اقساط, بالشهر, شهريا, شهري, كل, شهر, على, لمدة, مدة, له, لها, اجازة, الاجازة, ب")

  /// Leave recorded or a loan paid, with all that was said of it; nil for anything else.
  mutating func staff() -> AssistantCommand? {
    guard !said.has(Self.otherStaff), !said.has(W.othersWish), !said.has(W.deleteVerbs), !said.has(W.showVerbs.subtracting(W.giving).subtracting(["طالع"])),
      !said.has(W.findVerbs), !said.has(W.sendVerbs), !said.has(W.cancelVerbs)
    else { return nil }
    let things = said.things()
    // An invoice, a cheque or an expense beside it is what is asked for.
    let own = ["/payroll/leave", "/payroll/loans", "/employees", "/people/directory", "/payroll", "/payroll/runs"]
    guard things.allSatisfy({ own.contains($0.thing.page) }) else { return nil }
    let who = someone([.employee])
    // "Sandline gave us a loan": of a client or a vendor, not of the staff.
    if who == nil, someone([.customer, .vendor]) != nil { return nil }
    let gives = lead.map { said.isOne($0, of: Self.givesVerbs) } ?? false
    let points = said.points
    let loan = things.first { $0.thing.page == "/payroll/loans" }?.range ?? advance(who)
    if let loan { return self.loan(loan, who, gives: gives, points: points) }
    return leave(things, who, gives: gives, points: points)
  }

  /// "An advance", "a salary advance" for one of the staff: from a client it is a payment.
  private func advance(_ who: Someone?) -> Range<Int>? {
    // "Lend Sami 300 KD."
    if who != nil, numbers.contains(where: \.money), let lent = said.place(of: W.set("lend, lent, loan, سلف, سلفنا")) {
      return lent..<(lent + 1)
    }
    guard let place = said.place(of: W.set("advance, مقدم")) else { return nil }
    let salary = said.word(place - 1) == "salary" || said.word(place + 1) == "salary" || said.has(W.set("راتبه, راتبها"))
    guard who != nil || salary, place != lead || who != nil else { return nil }
    return place..<(place + 1)
  }

  /// "Sami is on leave", "Sami's off": told, where "Sami's leave" is only named.
  private func tells(_ rest: AssistantSentence) -> Bool {
    if rest.has(Self.tellsVerbs) { return true }
    return rest.words.indices.contains { index in
      rest.words[index] == "s" && ["on", "off", "sick", "ill", "taking", "going", "away"].contains(rest.word(index + 1))
    }
  }

  // MARK: Leave

  private mutating func leave(
    _ things: [AssistantSentence.Named], _ who: Someone?, gives: Bool, points: Bool
  ) -> AssistantCommand? {
    let named = things.first { $0.thing.page == "/payroll/leave" }
    // "Sami leaves today" is not leave.
    if let named, named.many, !gives { return nil }
    let sick = said.has(Self.sickSaid)
    let off = said.left.contains { index in
      let word = said.words[index]
      return word == "مجاز" || word == "مجازة" || (word == "off" && said.word(index - 1) != "day")
        || (word == "off" && gives)
    }
    guard named != nil || ((sick || off) && who != nil) else { return nil }
    guard gives || who != nil else { return nil }
    var draft = AssistantDraft(kind: "leave")
    var staff = AssistantStaffDraft()
    if said.says(Self.unpaid) {
      staff.leave = "unpaid"
    } else {
      staff.leave = Self.leaveKinds.first { kind in said.has(kind.words) }?.type
    }
    var rest = said
    who?.words.forEach { rest.take($0) }
    let past = said.has(Self.pastVerbs)
    let days = Self.days(in: &rest, today: today, past: past)
    // When it begins, and how long it is or when it ends.
    staff.start = days.first?.date
    // "Until Sunday": from today.
    if days.count == 1, let only = days.first, Self.toDay.contains(said.word(only.range.lowerBound - 1)) {
      guard only.date >= today else { return nil }
      staff.start = today
      staff.end = only.date
    }
    if staff.end != nil {
      // Its last day was said.
    } else if days.count > 1, let start = staff.start {
      guard days.count == 2, let end = days.last?.date, end >= start else { return nil }
      staff.end = end
    } else if let length = Self.length(in: &rest) {
      if length.weeks {
        staff.end = ISODates.addDays(staff.start ?? today, length.count - 1)
        staff.start = staff.start ?? today
      } else {
        staff.days = length.count
      }
    }
    // "Sami, leave": nothing says it was taken.
    guard gives || sick || !days.isEmpty || staff.days != nil || staff.end != nil || tells(rest) else { return nil }
    if let named { rest.take(named.range) }
    rest.take(all: Self.unpaid)
    for kind in Self.leaveKinds { rest.take(kind.words) }
    rest.take(W.set("مجاز, مجازة"))
    draft.staff = staff
    return finish(&draft, who, rest, gives: gives, points: points)
  }

  // MARK: Loans

  private mutating func loan(
    _ place: Range<Int>, _ who: Someone?, gives: Bool, points: Bool
  ) -> AssistantCommand? {
    // "Sami paid the loan": taken back, which the pay run does.
    if let who, let paid = said.place(of: W.set("paid, دفع, دفعت")), who.words.allSatisfy({ $0 < paid }) { return nil }
    guard gives || (who != nil && (said.has(Self.tellsVerbs) || !numbers.isEmpty)) else { return nil }
    guard gives || !said.has(W.set("we, us")) || said.has(W.set("gave, lent, paid, عطينا, صرفنا, دفعنا")) else { return nil }
    var draft = AssistantDraft(kind: "loan")
    var staff = AssistantStaffDraft()
    var rest = said
    who?.words.forEach { rest.take($0) }
    rest.take(place)
    // The word for the loan may be "salary advance": both are of it.
    rest.take(W.set("advance, مقدم"))
    for number in numbers {
      guard !number.range.contains(where: { rest.used[$0] }) else { continue }
      let before = rest.word(number.range.lowerBound - 1)
      let next = rest.word(number.range.upperBound)
      let then = rest.word(number.range.upperBound + 1)
      let counts = ["months", "month", "شهور", "اشهر", "شهر", "instalments", "installments", "اقساط"].contains(next)
      if !number.money, counts, number.value == number.value.rounded(), (1...120).contains(number.value) {
        staff.months = Int(number.value)
        rest.take(number.range.upperBound)
      } else if ["monthly", "شهريا", "شهري", "بالشهر"].contains(next)
        || (["a", "per", "every", "each", "كل", "في"].contains(next) && ["month", "شهر", "الشهر"].contains(then))
        || ["instalment", "installment", "قسط", "monthly"].contains(before)
        || (["of", "شهري"].contains(before)
          && W.set("instalment, instalments, installment, installments, قسط").contains(
            rest.word(number.range.lowerBound - 2)))
      {
        staff.monthly = number.value
      } else if draft.amount == nil {
        // Riyals of no country: nobody can tell how much that is.
        if number.unit == .unclear { return nil }
        draft.amount = number.value
        switch number.unit {
        case .dinar: draft.currency = dinar
        case .code(let code): draft.currency = code
        default: break
        }
      } else {
        // A third number says something not understood.
        return nil
      }
      rest.take(number.range)
    }
    if said.says(W.phrases("شهرين")) {
      staff.months = 2
      rest.take(all: W.phrases("شهرين"))
    }
    let days = Self.days(in: &rest, today: today, past: true)
    guard days.count <= 1 else { return nil }
    staff.start = days.first?.date
    draft.staff = staff == AssistantStaffDraft() ? nil : staff
    return finish(&draft, who, rest, gives: gives, points: points)
  }

  /// Who it is for, and what is left as the note. Told of someone, every word must be understood.
  private func finish(
    _ draft: inout AssistantDraft, _ who: Someone?, _ given: AssistantSentence, gives: Bool, points: Bool
  ) -> AssistantCommand? {
    var rest = given
    for index in rest.left
    where rest.isOne(index, of: Self.givesVerbs.union(Self.tellsVerbs)) || Self.staffWords.contains(rest.words[index])
      || rest.isOnly(index, in: W.filler) || W.pointing.contains(rest.words[index]) || W.weWords.contains(rest.words[index])
      || rest.raw[index].isEmpty && !rest.words[index].contains(where: \.isNumber)
    {
      // Small words inside a name or a note stay with it.
      let inside = rest.left.contains { $0 < index && !isSmall(rest, $0) } && rest.left.contains { $0 > index && !isSmall(rest, $0) }
      if !inside { rest.take(index) }
    }
    let left = rest.left
    // A time that wasn't understood ("next month") must not open the form on another day.
    let times = W.months.union(W.measures).union(W.set("next, last, end, القادم, الجاي, الماضي, نهاية"))
    if left.contains(where: { times.contains(said.words[$0]) || said.words[$0].contains(where: \.isNumber) }) {
      return gives ? .open(page: draft.kind == "leave" ? "/payroll/leave" : "/payroll/loans") : nil
    }
    if let who {
      draft.name = who.only?.name ?? said.text(who.words, plain: true)
      if !left.isEmpty {
        guard gives else { return nil }
        draft.note = said.text(left)
      }
    } else if let first = left.first {
      guard gives, left.count <= 4 else { return nil }
      draft.name = Self.withoutTo(said.text(left, plain: true), said.words[first])
    }
    guard !draft.name.isEmpty || gives || points else { return nil }
    return .create(draft)
  }

  private func isSmall(_ rest: AssistantSentence, _ index: Int) -> Bool {
    rest.isOne(index, of: Self.givesVerbs.union(Self.tellsVerbs)) || Self.staffWords.contains(rest.words[index])
      || rest.isOnly(index, in: W.filler) || W.pointing.contains(rest.words[index]) || rest.raw[index].isEmpty
  }

  // MARK: Days

  /// The days said, in order, their words taken: the second one is on or after the first.
  private static func days(in rest: inout AssistantSentence, today: String, past: Bool) -> [Day] {
    var found: [Day] = []
    // "Next week": its working days, Sunday to Thursday.
    if rest.take(first: W.phrases("next week, الاسبوع القادم, الاسبوع الجاي")) {
      let weekday = AssistantParser.weekday(today) ?? 1
      let sunday = ISODates.addDays(today, 8 - weekday)
      return [(0..<0, sunday), (0..<0, ISODates.addDays(sunday, 4))]
    }
    var index = 0
    while index < rest.words.count {
      guard !rest.used[index], let day = day(at: index, in: rest, today: today, after: found.last?.date, past: past)
      else {
        index += 1
        continue
      }
      // "From 28 to 30 December": the first has the month of the second.
      if found.isEmpty, let opening = opening(before: day, in: rest) {
        found.append(opening)
        rest.take(opening.range)
      }
      found.append(day)
      rest.take(day.range)
      index = day.range.upperBound
    }
    return found
  }

  private static let toDay = W.set("to, until, till, through, الى, لين, حتى, لغاية")

  private static func opening(before day: Day, in rest: AssistantSentence) -> Day? {
    let join = day.range.lowerBound - 1
    guard toDay.contains(rest.word(join)), let first = number(rest.word(join - 1)), (1...31).contains(first),
      !rest.used[join - 1], rest.words[day.range.lowerBound..<day.range.upperBound].contains(where: { W.months.contains($0) })
    else { return nil }
    let month = String(day.date.prefix(8))
    let own = iso(month + pad(first))
    if let own, own <= day.date { return (join - 1..<join, own) }
    // "From 28 to 2 January."
    let before = String(ISODates.addDays(month + "01", -1).prefix(8))
    return iso(before + pad(first)).map { (join - 1..<join, $0) }
  }

  private static func day(
    at index: Int, in rest: AssistantSentence, today: String, after: String?, past: Bool
  ) -> Day? {
    let near: [(words: [[String]], ahead: Int)] = [
      (W.phrases("the day after tomorrow, day after tomorrow, بعد غد, بعد باجر, بعد بكرة"), 2),
      (W.phrases("tomorrow, باجر, بكرة, غدا"), 1), (W.phrases("today, tonight, اليوم"), 0),
      (W.phrases("yesterday, امس, البارح, البارحة"), -1),
    ]
    for each in near {
      if let range = rest.phrase(each.words, at: index) { return (range, ISODates.addDays(today, each.ahead)) }
    }
    for weekday in W.weekdays {
      guard let range = rest.phrase(weekday.words, at: index) else { continue }
      let next = rest.word(index - 1) == "next" || ["القادم", "الجاي"].contains(rest.word(range.upperBound))
      let last = rest.word(index - 1) == "last" || ["الماضي"].contains(rest.word(range.upperBound))
      var taken = range
      if rest.word(index - 1) == "next" || rest.word(index - 1) == "last" { taken = index - 1..<range.upperBound }
      if ["القادم", "الجاي", "الماضي"].contains(rest.word(range.upperBound)) {
        taken = taken.lowerBound..<range.upperBound + 1
      }
      let from = after ?? today
      let ahead: [Int]
      if after != nil { ahead = Array(0...6) } else if last { ahead = (1...7).map { -$0 } } else if next {
        ahead = Array(1...7)
      } else if past { ahead = (0...6).map { -$0 } } else { ahead = Array(0...6) }
      for step in ahead {
        let date = ISODates.addDays(from, step)
        if AssistantParser.weekday(date) == weekday.day { return (taken, date) }
      }
    }
    return written(at: index, in: rest, today: today, after: after)
  }

  /// "28/12", "28/12/2026", "2026-12-28", "28 December", "December 28th", "٢٨ ديسمبر".
  private static func written(at index: Int, in rest: AssistantSentence, today: String, after: String?) -> Day? {
    let word = rest.word(index)
    func free(_ range: Range<Int>) -> Bool { range.upperBound <= rest.words.count && !range.contains { rest.used[$0] } }
    // "28/12" is heard as two words, the later ones with nothing written of their own; "28-12" as one.
    var parts = word.split(whereSeparator: { $0 == "-" || $0 == "." }).map(String.init)
    var last = index + 1
    if parts.count == 1, rest.counted[index].isEmpty, !rest.raw[index].isEmpty {
      while last < rest.words.count, rest.raw[last].isEmpty, number(rest.words[last]) != nil { last += 1 }
      parts = Array(rest.words[index..<last])
    }
    if parts.count > 1 {
      let values = parts.compactMap(number)
      // A time ("5:30") and an amount ("28.500") are no days.
      guard values.count == parts.count, free(index..<last), !rest.raw[index].contains(":"),
        values.count == 3 || !word.contains(".")
      else { return nil }
      if values.count == 3 {
        if values[0] > 999 { return iso("\(values[0])-\(pad(values[1]))-\(pad(values[2]))").map { (index..<last, $0) } }
        let year = values[2] < 100 ? 2000 + values[2] : values[2]
        return iso("\(year)-\(pad(values[1]))-\(pad(values[0]))").map { (index..<last, $0) }
      }
      guard values.count == 2 else { return nil }
      return nearest(day: values[0], month: values[1], today: today, after: after).map { (index..<last, $0) }
    }
    var end = index + 2
    var day: Int?
    var month: Int?
    if let first = number(word) {
      if rest.word(end - 1) == "of" { end += 1 }
      day = first
      month = months[rest.word(end - 1)]
    } else if let named = months[word] {
      month = named
      day = number(rest.word(index + 1))
    }
    guard let day, let month, (1...31).contains(day), free(index..<end) else { return nil }
    if let year = number(rest.word(end)), (2000...2100).contains(year), free(index..<end + 1) {
      return iso("\(year)-\(pad(month))-\(pad(day))").map { (index..<end + 1, $0) }
    }
    return nearest(day: day, month: month, today: today, after: after).map { (index..<end, $0) }
  }

  private static let months: [String: Int] = {
    var months: [String: Int] = [:]
    let written = [
      "january, jan, يناير", "february, feb, فبراير", "march, mar, مارس", "april, apr, ابريل", "may, مايو",
      "june, jun, يونيو", "july, jul, يوليو", "august, aug, اغسطس", "september, sep, sept, سبتمبر",
      "october, oct, اكتوبر", "november, nov, نوفمبر", "december, dec, ديسمبر",
    ]
    for (index, words) in written.enumerated() { for word in W.set(words) { months[word] = index + 1 } }
    return months
  }()

  /// "28", "28th", "1st".
  private static func number(_ word: String) -> Int? {
    var digits = word
    for ending in ["st", "nd", "rd", "th"] where word.hasSuffix(ending) { digits = String(word.dropLast(2)) }
    guard !digits.isEmpty, digits.count <= 4, digits.allSatisfy({ $0.isNumber }) else { return nil }
    return Int(digits)
  }

  private static func pad(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }

  /// A date that is one: the 31st of a month that has it.
  private static func iso(_ text: String) -> String? {
    guard ISODates.daysBetween("2000-01-01", text) != nil, ISODates.addDays(text, 0) == text else { return nil }
    return text
  }

  /// Without its year: the one closest to today, or the first on or after the day the leave begins.
  private static func nearest(day: Int, month: Int, today: String, after: String?) -> String? {
    guard (1...12).contains(month), let year = Int(today.prefix(4)) else { return nil }
    let dates = (year - 1...year + 2).compactMap { iso("\($0)-\(pad(month))-\(pad(day))") }
    if let after { return dates.first { $0 >= after } }
    return dates.min { abs(ISODates.daysBetween(today, $0) ?? 9999) < abs(ISODates.daysBetween(today, $1) ?? 9999) }
  }

  /// "3 days", "a week", "يومين", "اسبوعين": the days as the company counts them, or whole weeks.
  private static func length(in rest: inout AssistantSentence) -> (count: Int, weeks: Bool)? {
    let written: [(words: [[String]], count: Int, weeks: Bool)] = [
      (W.phrases("two weeks, 2 weeks, اسبوعين, ٢ اسبوع"), 14, true), (W.phrases("a week, one week, 1 week, اسبوع"), 7, true),
      (W.phrases("يومين"), 2, false), (W.phrases("a day, one day, 1 day, يوم واحد"), 1, false),
    ]
    for each in written where rest.take(first: each.words) { return (each.count, each.weeks) }
    for number in AssistantNumbers.find(rest.counted) where !number.range.contains(where: { rest.used[$0] }) {
      let next = rest.word(number.range.upperBound)
      let weeks = ["week", "weeks", "اسابيع", "اسبوع"].contains(next)
      guard weeks || ["day", "days", "يوم", "ايام"].contains(next)
        || (["working", "calendar"].contains(next) && rest.word(number.range.upperBound + 1).hasPrefix("day")),
        !number.money, let count = Int(exactly: number.value), (1...366).contains(weeks ? count * 7 : count)
      else { continue }
      rest.take(number.range.lowerBound..<number.range.upperBound + 1)
      if ["working", "calendar"].contains(next) { rest.take(number.range.upperBound + 1) }
      return weeks ? (count * 7, true) : (count, false)
    }
    return nil
  }
}
