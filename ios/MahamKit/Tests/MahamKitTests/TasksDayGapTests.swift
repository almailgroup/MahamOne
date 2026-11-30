import Foundation
import Testing

@testable import MahamKit

@Suite struct TasksDayGapTests {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Dubai")!
    return calendar
  }()

  private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
  }

  private let t: (String) -> String = { key in
    ["gap.today": "Today", "gap.tomorrow": "Tomorrow", "gap.yesterday": "Yesterday", "gap.join": ", "][key] ?? key
  }
  private let tn: (String, Int) -> String = { stem, n in
    let words = ["gap.inDays": "In %d day", "gap.daysAgo": "%d day ago", "gap.weeks": "%d week", "gap.days": "%d day"]
    let base = String(format: words[stem] ?? stem, n)
    guard n != 1 else { return base }
    return stem == "gap.daysAgo" ? base.replacingOccurrences(of: "day ago", with: "days ago") : base + "s"
  }

  @Test func countsCalendarDaysWhateverTheHour() {
    #expect(TasksDayGap.days(from: day(2026, 11, 30, hour: 23), to: day(2026, 12, 1, hour: 0), calendar: calendar) == 1)
    #expect(TasksDayGap.days(from: day(2026, 11, 30, hour: 1), to: day(2026, 11, 30, hour: 23), calendar: calendar) == 0)
    #expect(TasksDayGap.days(from: day(2026, 11, 30), to: day(2026, 11, 21), calendar: calendar) == -9)
    #expect(TasksDayGap.days(from: day(2026, 11, 30), to: day(2027, 11, 30), calendar: calendar) == 365)
  }

  @Test func countsAcrossAClockChange() {
    var london = Calendar(identifier: .gregorian)
    london.timeZone = TimeZone(identifier: "Europe/London")!
    let before = london.date(from: DateComponents(year: 2026, month: 3, day: 28, hour: 12))!
    let after = london.date(from: DateComponents(year: 2026, month: 3, day: 30, hour: 0))!
    #expect(TasksDayGap.days(from: before, to: after, calendar: london) == 2)
  }

  @Test func saysTheGapInWords() {
    #expect(TasksDayGap.describe(0, t: t, tn: tn) == "Today")
    #expect(TasksDayGap.describe(1, t: t, tn: tn) == "Tomorrow")
    #expect(TasksDayGap.describe(-1, t: t, tn: tn) == "Yesterday")
    #expect(TasksDayGap.describe(12, t: t, tn: tn) == "In 12 days")
    #expect(TasksDayGap.describe(-9, t: t, tn: tn) == "9 days ago")
  }

  @Test func breaksAFortnightOrMoreIntoWeeks() {
    #expect(TasksDayGap.detail(13, t: t, tn: tn) == nil)
    #expect(TasksDayGap.detail(-13, t: t, tn: tn) == nil)
    #expect(TasksDayGap.detail(14, t: t, tn: tn) == "2 weeks")
    #expect(TasksDayGap.detail(-15, t: t, tn: tn) == "2 weeks, 1 day")
    #expect(TasksDayGap.detail(26, t: t, tn: tn) == "3 weeks, 5 days")
  }
}
