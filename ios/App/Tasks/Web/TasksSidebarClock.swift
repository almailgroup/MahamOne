import MahamKit
import SwiftUI

/// The clock at the foot of the menu (sidebar-clock.tsx), ticking to the
/// second. Tapping it opens a month with today marked: pick any day, past or
/// future, and it says how many days away it is.
struct TasksSidebarClock: View {
  @Environment(\.palette) private var palette
  @State private var open = false

  var body: some View {
    Button {
      Haptics.play(.open)
      open = true
    } label: {
      TimelineView(.periodic(from: .now, by: 1)) { context in
        let now = context.date
        HStack(spacing: 12) {
          IconView(.calendarDays, size: 16)
          VStack(alignment: .leading, spacing: 0) {
            Text(now.formatted(Self.time.locale(TasksWhen.locale)))
              .font(.web(14, .medium, tabular: true))
              .foregroundStyle(palette.slate(800))
            Text(now.formatted(Date.FormatStyle(locale: TasksWhen.locale).weekday(.abbreviated).day().month(.abbreviated)))
              .font(.web(12))
              .lineLimit(1)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(palette.slate(500))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        // No seconds here: the label is said when it is reached, not read as a ticker.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
          Text(
            tt(
              "clock.openCalendarWith",
              [
                "time": now.formatted(Date.FormatStyle(locale: TasksWhen.locale).hour().minute()),
                "date": now.formatted(Date.FormatStyle(locale: TasksWhen.locale).weekday(.wide).day().month(.wide).year()),
              ])))
      }
    }
    .buttonStyle(PressedFill(radius: WebRadius.xl, color: .slate(100)))
    .accessibilityIdentifier("tasks-clock")
    .sheet(isPresented: $open) {
      TasksDateCounter()
    }
  }

  /// Hours, minutes and seconds, two digits each.
  private static let time = Date.FormatStyle()
    .hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits).second(.twoDigits)
}

/// The clock's month: today outlined, the picked day filled, and how far
/// apart they are.
struct TasksDateCounter: View {
  @Environment(\.palette) private var palette
  @Environment(\.dismiss) private var dismiss
  @Environment(\.layoutDirection) private var direction
  @State private var month = TasksCalendar.startOfMonth(Date())
  @State private var selected: Date?

  var body: some View {
    let calendar = TasksWorkWeek.gregorian
    let today = calendar.startOfDay(for: Date())
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          header
          grid(today: today, calendar: calendar)
          answer(today: today)
          HStack(spacing: 8) {
            WebButton(tt("nav.today"), variant: .outline, size: .sm) {
              Haptics.play(.tap)
              withAnimation(WebMotion.fade) { month = TasksCalendar.startOfMonth(Date()) }
            }
            .environment(\.webButtonFullWidth, true)
            .disabled(calendar.isDate(month, equalTo: today, toGranularity: .month) && selected == nil)
            if selected != nil {
              WebButton(tt("common.clear"), icon: .x, variant: .ghost, size: .sm) {
                Haptics.play(.selection)
                withAnimation(WebMotion.fade) { selected = nil }
              }
              .accessibilityLabel(Text(tt("clock.clearSelected")))
            }
          }
        }
        .padding(16)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(tt("clock.chooseDate"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(tt("common.close")) { dismiss() }
        }
      }
    }
    .presentationDetents([.fraction(0.8), .large])
  }

  /// "November 2026" and the year and month arrows.
  private var header: some View {
    HStack(spacing: 2) {
      Text(month.formatted(Date.FormatStyle(locale: TasksWhen.locale).month(.wide).year()))
        .font(.web(16, .semibold))
        .foregroundStyle(palette.slate(900))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
      arrow(.chevronsLeft, tt("clock.prevYear")) { shift(years: -1) }
      arrow(.chevronLeft, tt("cal.prevMonth")) { shift(months: -1) }
      arrow(.chevronRight, tt("cal.nextMonth")) { shift(months: 1) }
      arrow(.chevronsRight, tt("clock.nextYear")) { shift(years: 1) }
    }
  }

  private func arrow(_ icon: Icon, _ label: String, _ action: @escaping () -> Void) -> some View {
    WebButton(icon: icon, label: label, variant: .ghost, size: .iconSmall) {
      Haptics.play(.selection)
      action()
    }
    .flipsForRightToLeftLayoutDirection(true)
  }

  private func grid(today: Date, calendar: Calendar) -> some View {
    VStack(spacing: 2) {
      HStack(spacing: 2) {
        ForEach(Array(weekdays.enumerated()), id: \.offset) { _, day in
          Text(day.initial)
            .font(.web(11, .medium))
            .foregroundStyle(palette.slate(500))
            .frame(maxWidth: .infinity)
            .padding(.bottom, 4)
            .accessibilityLabel(Text(day.name))
        }
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
        ForEach(TasksCalendar.grid(month), id: \.self) { day in
          cell(
            day, today: calendar.isDate(day, inSameDayAs: today),
            inMonth: calendar.isDate(day, equalTo: month, toGranularity: .month),
            chosen: selected.map { calendar.isDate($0, inSameDayAs: day) } ?? false)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel(Text(tt("clock.chooseDate")))
    }
    .padding(8)
    .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette.slate(200)))
    // A sideways swipe turns the month, as the arrows do; an up-and-down one
    // still scrolls.
    .simultaneousGesture(
      DragGesture(minimumDistance: 24).onEnded { drag in
        let across = drag.translation.width
        guard abs(across) > 60, abs(across) > abs(drag.translation.height) else { return }
        let forward = direction == .rightToLeft ? across > 0 : across < 0
        Haptics.play(.selection)
        shift(months: forward ? 1 : -1)
      })
  }

  private func cell(_ day: Date, today: Bool, inMonth: Bool, chosen: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous)
    return Button {
      Haptics.play(.selection)
      withAnimation(WebMotion.fade) { selected = chosen ? nil : day }
    } label: {
      Text(String(TasksWorkWeek.gregorian.component(.day, from: day)))
        .font(.web(14, today || chosen ? .semibold : .regular, tabular: true))
        .foregroundStyle(
          chosen ? Color.white : today ? palette.primary(700) : inMonth ? palette.slate(900) : palette.slate(400))
        .frame(maxWidth: .infinity, minHeight: 40)
        // Today is outlined, the pick is filled, so both show at once.
        .background(chosen ? palette.primarySolid : today ? palette.primary(50) : Color.clear, in: shape)
        .overlay(shape.strokeBorder(today && !chosen ? palette.primary(600).opacity(0.2) : Color.clear))
        .contentShape(shape)
    }
    .buttonStyle(PressedFill(radius: WebRadius.md, color: .slate(100)))
    .accessibilityLabel(Text(day.formatted(Date.FormatStyle(locale: TasksWhen.locale).weekday(.wide).day().month(.wide).year())))
    .accessibilityValue(Text(today ? tt("gap.today") : ""))
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  /// The answer to "how far away is that?", or how to ask it.
  private func answer(today: Date) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      if let selected {
        let gap = TasksDayGap.days(from: today, to: selected)
        let detail = TasksDayGap.detail(gap, t: { tt($0) }, tn: { ttn($0, $1) })
        Text(TasksDayGap.describe(gap, t: { tt($0) }, tn: { ttn($0, $1) }))
          .font(.web(18, .semibold))
          .foregroundStyle(palette.slate(900))
        Text(
          [
            selected.formatted(Date.FormatStyle(locale: TasksWhen.locale).weekday(.wide).day().month(.wide).year()),
            detail,
          ].compactMap { $0 }.joined(separator: " · ")
        )
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
        .lineLimit(2)
      } else {
        Text(tt("clock.pickHint"))
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous).strokeBorder(palette.slate(200)))
    .accessibilityElement(children: .combine)
  }

  /// Sunday to Saturday: the one-letter heading and the name it stands for.
  private var weekdays: [(initial: String, name: String)] {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = TasksWhen.locale
    let start = TasksCalendar.firstWeekday - 1
    let initials = Array(calendar.veryShortWeekdaySymbols[start...] + calendar.veryShortWeekdaySymbols[..<start])
    let names = Array(calendar.weekdaySymbols[start...] + calendar.weekdaySymbols[..<start])
    return zip(initials, names).map { (initial: $0, name: $1) }
  }

  private func shift(months: Int = 0, years: Int = 0) {
    withAnimation(WebMotion.fade) {
      month = TasksCalendar.adding(months: months + years * 12, to: month)
    }
  }
}
