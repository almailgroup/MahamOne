import Foundation

/// When a change happened, as the Updates page and the bell write it
/// (`useChangeTime` of src/features/notifications/change-row.tsx): "Just
/// now", "12 minutes ago", "Today at 9:40 AM", "Yesterday at 11:59 PM", or
/// the date and time.
public enum ChangeTime: Sendable, Hashable {
  /// Not a moment: nothing is shown.
  case unknown
  /// Less than half a minute ago, or later than now.
  case justNow
  /// 1 to 59 minutes ago.
  case minutesAgo(Int)
  /// An hour or more ago, today (on the device's calendar).
  case today(Date)
  case yesterday(Date)
  /// Before yesterday.
  case earlier(Date)

  /// `when(at)` at `now`; `zone` is the device's, as on the web.
  public init(_ at: String, now: Date, zone: TimeZone = .current) {
    guard !at.isEmpty, let time = Format.moment(at) else {
      self = .unknown
      return
    }
    // `Math.round((Date.now() - time) / 60_000)`.
    let minutes = (now.timeIntervalSince(time) / 60 + 0.5).rounded(.down)
    if minutes < 1 {
      self = .justNow
    } else if minutes < 60 {
      self = .minutesAgo(Int(minutes))
    } else {
      let day = ISODates.string(from: time, in: zone)
      let today = ISODates.today(in: zone, now: now)
      if day == today {
        self = .today(time)
      } else if day == ISODates.addDays(today, -1) {
        self = .yesterday(time)
      } else {
        self = .earlier(time)
      }
    }
  }

  /// The words, with `clock` writing the time of day ("9:40 AM") and
  /// `dateTime` the date and time (`fmt.dateTime(at)`).
  public func words(clock: (Date) -> String, dateTime: (Date) -> String) -> ChangeWords {
    switch self {
    case .unknown: return .empty
    case .justNow: return .key("Just now")
    case .minutesAgo(let minutes): return .plural(minutes, "{count} minute ago", "{count} minutes ago", [:])
    case .today(let time): return .key("Today at {time}", ["time": .literal(clock(time))])
    case .yesterday(let time): return .key("Yesterday at {time}", ["time": .literal(clock(time))])
    case .earlier(let time): return .literal(dateTime(time))
    }
  }

  /// The words with the company's formatting: the clock in `format`'s
  /// locale, the date and time as `fmt.dateTime` writes them.
  public func words(_ format: CompanyFormat, zone: TimeZone = .current) -> ChangeWords {
    words(
      clock: { Self.clock($0, locale: format.locale, zone: zone) },
      dateTime: { Format.dateTime($0, locale: format.locale, dateFormat: format.dateFormat, zone: zone) })
  }

  /// `new Intl.DateTimeFormat(locale, { hour: 'numeric', minute: '2-digit' })`:
  /// "9:40 AM", "9:40 م", or "9:40" where the day has 24 hours (the hour
  /// not padded, unlike `timeStyle: 'short'`).
  public static func clock(_ time: Date, locale: FormatLocale, zone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: time)
    let fields = DateFields(
      day: CivilDay(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1), hour: parts.hour ?? 0,
      minute: parts.minute ?? 0)
    let data = locale.data
    switch data.clock {
    case .twelveHour: return DatePattern.format("h:mm a", fields, names: .intl(data))
    case .twentyFourHour: return DatePattern.format("H:mm", fields, names: .intl(data))
    }
  }
}

/// `useChangeTime()(at)`: when a change happened, in words, at `now`.
public func changeTime(_ at: String, now: Date = Date(), format: CompanyFormat, zone: TimeZone = .current)
  -> ChangeWords
{
  ChangeTime(at, now: now, zone: zone).words(format, zone: zone)
}
