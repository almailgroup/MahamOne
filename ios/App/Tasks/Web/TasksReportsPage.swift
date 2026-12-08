import Charts
import MahamKit
import SwiftUI

/// Reports (report-view.tsx; managers): what was finished and added, how
/// much on time, who has what open, and where each project stands, over the
/// last 4 or 12 weeks or this year.
struct TasksReportsPage: View {
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var period: TasksReportPeriod = .fourWeeks
  @State private var report: TasksWorkReport?
  /// The period `report` is of: another one's figures never show under this one's names.
  @State private var reportPeriod: TasksReportPeriod?
  /// No report to show: the database hasn't the report yet, or reading it
  /// failed (`getWorkReport` answers null for both, and the page says the same).
  @State private var missing = false
  /// Its read had no connection: "No connection" (the website's offline
  /// page), not figures kept from before.
  @State private var offline = false
  @State private var loading = true
  /// Bumped by Try again, to read the report again.
  @State private var attempt = 0
  @State private var bucketsAsTable = false
  @State private var peopleAsTable = false

  private var locale: Locale {
    Locale(identifier: LanguageStore.shared.isArabic ? "ar-AE@numbers=latn" : "en-AE")
  }

  var body: some View {
    WebPage(spacing: 16, refresh: { await load() }) {
      TasksPageHeader(icon: .chartColumn, title: tt("reports.title"), description: tt("reports.description"))
      Segmented(
        selection: $period,
        options: TasksReportPeriod.allCases.map { SegmentOption($0, tt($0.key)) })
      if offline {
        needsConnection
      } else if missing {
        notYet
      } else if let report, let shown = reportPeriod, shown == period {
        Group {
          tiles(report, period: shown)
          bucketsCard(report, range: TasksReportRange(shown))
          peopleCard(report)
          projectsCard(report)
        }
        .opacity(loading ? 0.7 : 1)
      } else {
        // A new period loading: none of the last one's figures under its names.
        Spinner().frame(maxWidth: .infinity).padding(.vertical, 40)
      }
    }
    .task(id: "\(period.rawValue)-\(router.reloadTick)-\(attempt)") { await load() }
  }

  /// "Reports are not switched on yet…", in a card, as the website says it.
  private var notYet: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    return Text(tt("reports.notYet"))
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(16)
      .background(palette.surface, in: shape)
      .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
  }

  /// Everyone's work, which only a connection can read (as Home's "No connection" card).
  private var needsConnection: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    return WebEmptyState(icon: .cloudOff, title: tt("offline.heading"), description: tt("offline.body")) {
      WebButton(tt("offline.retry"), variant: .outline) { attempt += 1 }
    }
    .background(palette.surface, in: shape)
    .overlay(shape.strokeBorder(palette.slate(200)))
  }

  // MARK: Tiles

  /// How a tile's figure moved: its amount (for the arrow) and what it says.
  private struct TileChange {
    let amount: Int
    let text: String
  }

  private func tiles(_ report: TasksWorkReport, period: TasksReportPeriod) -> some View {
    let rate = TasksWorkReport.onTimeRate(report.onTime, report.withDue)
    let before = TasksWorkReport.onTimeRate(report.onTimeBefore, report.withDueBefore)
    return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
      // `toLocaleString(tag)`: thousands grouped ("1,234").
      tile(
        tt("reports.finished"), grouped(report.finished),
        change: change(report.finished - report.finishedBefore, period: period))
      tile(
        tt("reports.added"), grouped(report.added), change: change(report.added - report.addedBefore, period: period))
      tile(
        tt("reports.onTime"), rate.map { "\($0)%" } ?? "—",
        change: rate.flatMap { now in before.map { change(now - $0, period: period, points: true) } })
      tile(tt("reports.overdueNow"), grouped(report.overdueNow), change: nil, late: report.overdueNow > 0)
    }
  }

  /// "+1,234 on the 4 weeks before" (`delta`): a true minus for a fall.
  private func change(_ delta: Int, period: TasksReportPeriod, points: Bool = false) -> TileChange {
    let signed = (delta > 0 ? "+" : delta < 0 ? "−" : "") + grouped(abs(delta)) + (points ? tt("reports.points") : "")
    return TileChange(amount: delta, text: tt("reports.change.\(period.rawValue)", ["change": signed]))
  }

  private func tile(_ label: String, _ value: String, change: TileChange?, late: Bool = false) -> some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        if late { IconView(.clock, size: 14).foregroundStyle(palette[.amber(600)]).accessibilityHidden(true) }
        Text(label).font(.web(13, .medium)).foregroundStyle(palette.slate(500)).lineLimit(1)
      }
      Text(value).font(.web(26, .semibold, tabular: true)).foregroundStyle(palette.slate(900))
      if let change {
        // Up, down or flat (`ArrowUpRight`, `ArrowDownRight`, `Minus`).
        HStack(spacing: 4) {
          IconView(arrow(change.amount), size: 14).accessibilityHidden(true)
          Text(change.text).font(.web(11)).lineLimit(2)
        }
        .foregroundStyle(palette.slate(500))
      }
    }
    .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
    .padding(14)
    .background(palette.surface, in: shape)
    .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
    .accessibilityElement(children: .combine)
  }

  /// Up, down or flat (`ArrowUpRight`, `ArrowDownRight`, `Minus`).
  private func arrow(_ amount: Int) -> Icon {
    if amount > 0 { return .arrowUpRight }
    if amount < 0 { return .arrowDownRight }
    return .minus
  }

  /// A count as the website writes it (`toLocaleString(tag)`).
  private func grouped(_ n: Int) -> String {
    n.formatted(IntegerFormatStyle<Int>(locale: locale))
  }

  // MARK: Week by week

  private func bucketsCard(_ report: TasksWorkReport, range: TasksReportRange) -> some View {
    card(
      title: tt(range.grain == "month" ? "reports.byMonth" : "reports.byWeek"), subtitle: tt("reports.byWeekHint"),
      asTable: $bucketsAsTable
    ) {
      if bucketsAsTable {
        // The month in full here ("January"), as report-view.tsx's table.
        table(
          [tt(range.grain == "month" ? "reports.month" : "reports.week"), tt("reports.finished"), tt("reports.added")],
          report.buckets.map {
            [
              TasksReportDates.name($0.starts, grain: range.grain, long: true, locale: locale), String($0.finished),
              String($0.added),
            ]
          })
      } else {
        legend([
          (palette.primarySolid, tt("reports.finished"), false), (palette.slate(400), tt("reports.added"), false),
        ])
        TasksReportBucketChart(buckets: report.buckets, grain: range.grain, locale: locale)
      }
    }
  }

  // MARK: Open work by person

  private func peopleCard(_ report: TasksWorkReport) -> some View {
    card(title: tt("reports.byPerson"), subtitle: tt("reports.byPersonHint"), asTable: $peopleAsTable) {
      if peopleAsTable {
        // Nobody: just its header, as the website's empty table.
        table(
          [tt("reports.person"), tt("reports.open"), tt("reports.overdue")],
          report.people.map { [$0.name, String($0.open), String($0.overdue)] })
      } else {
        legend([
          (palette.primarySolid, tt("reports.onTrack"), false), (palette[.amber(500)], tt("reports.overdue"), true),
        ])
        if report.people.isEmpty {
          Text(tt("reports.nobodyOpen")).font(.web(14)).foregroundStyle(palette.slate(500))
        } else {
          let longest = max(1, report.people.map(\.open).max() ?? 1)
          VStack(alignment: .leading, spacing: 4) {
            ForEach(report.people) { person in
              personRow(person, longest: longest)
            }
          }
        }
      }
    }
  }

  /// A person (people-chart.tsx): the name, one thin bar as long as their
  /// open work against the longest, and the total at its end.
  private func personRow(_ person: TasksWorkReport.Person, longest: Int) -> some View {
    let onTrack = max(0, person.open - person.overdue)
    let share = Double(person.open) / Double(longest)
    // "{name}: {n} open, {n} overdue", as the website's row says it.
    let said =
      person.name + ": " + tt("reports.openCount", ["n": String(person.open)]) + ", "
      + tt("reports.overdueCount", ["n": String(person.overdue)])
    return HStack(spacing: 12) {
      Text(person.name)
        .font(.web(14))
        .foregroundStyle(palette.slate(700))
        .lineLimit(1)
        .frame(width: 120, alignment: .leading)
      GeometryReader { proxy in
        HStack(spacing: 8) {
          personBar(onTrack: onTrack, overdue: person.overdue)
            .frame(maxWidth: proxy.size.width * share)
            .frame(height: 12)
            .layoutPriority(1)
          Text(String(person.open))
            .font(.web(12, .semibold, tabular: true))
            .foregroundStyle(palette.slate(900))
            .fixedSize()
          Spacer(minLength: 0)
        }
        .frame(height: proxy.size.height)
      }
      .frame(height: 20)
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(said))
  }

  /// On track in the accent, then overdue in amber after a 2pt gap: a
  /// square foot at the start, the end rounded.
  private func personBar(onTrack: Int, overdue: Int) -> some View {
    GeometryReader { proxy in
      let gap: CGFloat = onTrack > 0 && overdue > 0 ? 2 : 0
      let late = (proxy.size.width - gap) * CGFloat(overdue) / CGFloat(max(1, onTrack + overdue))
      HStack(spacing: gap) {
        if onTrack > 0 {
          UnevenRoundedRectangle(
            cornerRadii: RectangleCornerRadii(bottomTrailing: overdue == 0 ? 4 : 0, topTrailing: overdue == 0 ? 4 : 0)
          )
          .fill(palette.primarySolid)
        }
        if overdue > 0 {
          UnevenRoundedRectangle(cornerRadii: RectangleCornerRadii(bottomTrailing: 4, topTrailing: 4))
            .fill(palette[.amber(500)])
            .frame(width: max(0, late))
        }
      }
    }
  }

  // MARK: Projects

  private func projectsCard(_ report: TasksWorkReport) -> some View {
    Card {
      CardHeader(tt("reports.byProject"), description: tt("reports.byProjectHint"))
      VStack(alignment: .leading, spacing: 14) {
        if report.projects.isEmpty {
          Text(tt("reports.noProjects")).font(.web(13)).foregroundStyle(palette.slate(500))
        }
        ForEach(report.projects) { project in
          let share = project.total == 0 ? 0 : Double(project.done) / Double(project.total)
          Button {
            Haptics.play(.tap)
            // A link inside the page: Back returns to Reports.
            router.push(.project(project.id))
          } label: {
            VStack(alignment: .leading, spacing: 6) {
              HStack(spacing: 12) {
                Text(project.name).font(.web(14, .medium)).foregroundStyle(palette.primary(700)).lineLimit(1)
                Spacer(minLength: 0)
                // "x of y done", and beside it the overdue with its clock.
                HStack(spacing: 8) {
                  Text(tt("reports.doneOf", ["done": String(project.done), "total": String(project.total)]))
                    .foregroundStyle(palette.slate(500))
                  if project.overdue > 0 {
                    HStack(spacing: 4) {
                      IconView(.clock, size: 12).foregroundStyle(palette[.amber(600)]).accessibilityHidden(true)
                      Text(tt("reports.overdueCount", ["n": String(project.overdue)]))
                        .foregroundStyle(palette.slate(900))
                    }
                  }
                }
                .font(.web(12, tabular: true))
                .fixedSize()
              }
              GeometryReader { proxy in
                ZStack(alignment: .leading) {
                  Capsule().fill(palette.slate(100))
                  Capsule().fill(palette.primarySolid).frame(width: proxy.size.width * share)
                }
              }
              .frame(height: 8)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(16)
    }
  }

  // MARK: Pieces

  private func card<Content: View>(
    title: String, subtitle: String, asTable: Binding<Bool>, @ViewBuilder content: () -> Content
  ) -> some View {
    Card {
      CardHeader(title, description: subtitle) {
        Segmented(
          selection: asTable, options: [SegmentOption(false, tt("reports.showChart")), SegmentOption(true, tt("reports.showTable"))],
          small: true)
      }
      VStack(alignment: .leading, spacing: 12) { content() }
        .padding(16)
    }
  }

  /// The chart's keys (`LegendKey`): a swatch, a status's icon too, and its name.
  private func legend(_ keys: [(Color, String, Bool)]) -> some View {
    HStack(spacing: 14) {
      ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
        HStack(spacing: 6) {
          RoundedRectangle(cornerRadius: 3).fill(key.0).frame(width: 14, height: 10)
          if key.2 { IconView(.clock, size: 12).foregroundStyle(palette[.amber(600)]) }
          Text(key.1).font(.web(12)).foregroundStyle(palette.slate(600))
        }
      }
    }
  }

  private func table(_ head: [String], _ rows: [[String]]) -> some View {
    VStack(spacing: 0) {
      HStack {
        ForEach(Array(head.enumerated()), id: \.offset) { index, cell in
          Text(cell).font(.web(12, .semibold)).foregroundStyle(palette.slate(500))
            .frame(maxWidth: .infinity, alignment: index == 0 ? .leading : .trailing)
        }
      }
      .padding(.vertical, 6)
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        HStack {
          ForEach(Array(row.enumerated()), id: \.offset) { index, cell in
            Text(cell).font(.web(13, tabular: index > 0)).foregroundStyle(palette.slate(800))
              .frame(maxWidth: .infinity, alignment: index == 0 ? .leading : .trailing)
          }
        }
        .padding(.vertical, 6)
        .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
      }
    }
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    let asked = period
    loading = true
    // A newer period's read says when it is done.
    defer { if asked == period { loading = false } }
    do {
      let next = try await repo.workReport(TasksReportRange(asked))
      guard asked == period else { return }
      if let next {
        report = next
        reportPeriod = asked
        missing = false
      } else {
        missing = true
      }
      offline = false
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      guard asked == period, !Task.isCancelled else { return }
      if (error as? MahamError) == .offline {
        // The website's offline page: "No connection", not what was read before.
        offline = true
      } else {
        // `getWorkReport` answers null for any failure: "not switched on yet".
        offline = false
        missing = true
      }
    }
  }
}

/// Finished and added, period by period (week-chart.tsx): two columns a week
/// (or month), finished in the accent and added in grey; one axis at 0, half
/// and the top; fewer names under the columns when they are narrow; the
/// latest one's finished count on its column; left to right in either
/// language. A tap on a week shows its figures over it (again to hide them).
private struct TasksReportBucketChart: View {
  let buckets: [TasksWorkReport.Bucket]
  let grain: String
  let locale: Locale
  @Environment(\.palette) private var palette
  /// The bucket tapped (its `starts`), its figures shown over the chart.
  @State private var chosen: String?
  @State private var width: CGFloat = 0

  var body: some View {
    let top = Int(TasksWorkReport.niceMax(Double(buckets.map { max($0.added, $0.finished) }.max() ?? 0)))
    // `[0, max / 2, max]`, the half only when it is a whole number.
    let ticks = top % 2 == 0 ? [0, top / 2, top] : [0, top]
    // Names about 48pt wide: some skipped when the columns are narrower.
    let band = buckets.isEmpty || width <= 0 ? 48 : max(1, width - 34) / CGFloat(buckets.count)
    let every = max(1, Int((48 / band).rounded(.up)))
    let named = buckets.indices.filter { $0 % every == 0 }.map { buckets[$0].starts }
    let latest = buckets.last?.starts
    Chart {
      ForEach(buckets, id: \.starts) { bucket in
        let said = describe(bucket)
        BarMark(x: .value(tt("reports.week"), bucket.starts), y: .value(tt("reports.finished"), bucket.finished))
          .foregroundStyle(by: .value("", tt("reports.finished")))
          .position(by: .value("", tt("reports.finished")))
          .cornerRadius(4)
          .annotation(position: .top, spacing: 4) {
            // The latest period's finished count, on its cap.
            if bucket.starts == latest && bucket.finished > 0 {
              Text(String(bucket.finished))
                .font(.web(11, .semibold, tabular: true))
                .foregroundStyle(palette.slate(900))
            }
          }
          .accessibilityLabel(Text(said))
          .accessibilityValue(Text(tt("reports.finishedCount", ["n": String(bucket.finished)])))
        BarMark(x: .value(tt("reports.week"), bucket.starts), y: .value(tt("reports.added"), bucket.added))
          .foregroundStyle(by: .value("", tt("reports.added")))
          .position(by: .value("", tt("reports.added")))
          .cornerRadius(4)
          .accessibilityLabel(Text(said))
          .accessibilityValue(Text(tt("reports.addedCount", ["n": String(bucket.added)])))
      }
    }
    .chartForegroundStyleScale([
      tt("reports.finished"): palette.primarySolid, tt("reports.added"): palette.slate(400),
    ])
    .chartLegend(.hidden)
    .chartYScale(domain: 0...top)
    .chartYAxis {
      AxisMarks(position: .leading, values: ticks) { value in
        AxisGridLine().foregroundStyle(palette.slate(100))
        AxisValueLabel {
          if let tick = value.as(Int.self) {
            Text(String(tick)).font(.web(10, tabular: true)).foregroundStyle(palette.slate(500))
          }
        }
      }
    }
    .chartXAxis {
      AxisMarks(values: named) { value in
        AxisValueLabel {
          if let starts = value.as(String.self) {
            Text(TasksReportDates.name(starts, grain: grain, locale: locale))
              .font(.web(10))
              .foregroundStyle(palette.slate(500))
          }
        }
      }
    }
    // The tapped week's band, behind its columns.
    .chartBackground { proxy in
      GeometryReader { geometry in
        if let chosen, let anchor = proxy.plotFrame, let x = proxy.position(forX: chosen) {
          let plot = geometry[anchor]
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(palette.slate(100))
            .frame(width: max(0, plot.width / CGFloat(max(1, buckets.count)) - 2), height: plot.height + 6)
            .position(x: plot.minX + x, y: plot.midY - 3)
        }
      }
    }
    .chartOverlay { proxy in
      GeometryReader { geometry in
        let plot = proxy.plotFrame.map { geometry[$0] } ?? CGRect(origin: .zero, size: geometry.size)
        let middles = centres(proxy, plot: plot)
        let room = geometry.size.width
        // Each week's whole band answers a tap, not only its two thin columns.
        Rectangle()
          .fill(Color.clear)
          .contentShape(Rectangle())
          .gesture(SpatialTapGesture().onEnded { tap in choose(at: tap.location.x, centres: middles) })
          .accessibilityHidden(true)
        if let index = buckets.firstIndex(where: { $0.starts == chosen }), index < middles.count {
          let centre = middles[index]
          ZStack(alignment: .topLeading) {
            Color.clear
            tooltip(buckets[index])
              .fixedSize()
              // Centred on its week, kept inside the chart.
              .alignmentGuide(.leading) { box in
                box.width / 2 - min(max(centre, box.width / 2), room - box.width / 2)
              }
          }
          .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
      }
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    .frame(height: 200)
    // Time runs left to right in either language, as on any calendar strip.
    .environment(\.layoutDirection, .leftToRight)
  }

  /// Where each bucket's band is centred across the chart.
  private func centres(_ proxy: ChartProxy, plot: CGRect) -> [CGFloat] {
    let band = plot.width / CGFloat(max(1, buckets.count))
    return buckets.indices.map { (index: Int) -> CGFloat in
      if let x = proxy.position(forX: buckets[index].starts) { return plot.minX + x }
      return plot.minX + band * (CGFloat(index) + 0.5)
    }
  }

  /// A tap: the nearest week's figures shown, or hidden when they were.
  private func choose(at x: CGFloat, centres: [CGFloat]) {
    guard let nearest = centres.indices.min(by: { abs(centres[$0] - x) < abs(centres[$1] - x) }),
      nearest < buckets.count
    else { return }
    let starts = buckets[nearest].starts
    Haptics.play(.selection)
    chosen = chosen == starts ? nil : starts
  }

  /// "Week of 29 Nov", or the month ("Jan").
  private func describe(_ bucket: TasksWorkReport.Bucket) -> String {
    tt(
      grain == "month" ? "reports.monthOf" : "reports.weekOf",
      ["date": TasksReportDates.name(bucket.starts, grain: grain, locale: locale)])
  }

  /// A week's figures over the chart: its name, then finished and added.
  private func tooltip(_ bucket: TasksWorkReport.Bucket) -> some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    return VStack(alignment: .leading, spacing: 2) {
      Text(describe(bucket)).foregroundStyle(palette.slate(500)).padding(.bottom, 2)
      figure(palette.primarySolid, bucket.finished, tt("reports.finished"))
      figure(palette.slate(400), bucket.added, tt("reports.added"))
    }
    .font(.web(12))
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .frame(minWidth: 144, alignment: .leading)
    .background(palette.surface, in: shape)
    .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
    .boxShadow(WebShadow.lg, in: shape)
  }

  private func figure(_ colour: Color, _ n: Int, _ label: String) -> some View {
    HStack(spacing: 8) {
      Capsule().fill(colour).frame(width: 12, height: 2)
      Text(String(n)).font(.web(12, .semibold, tabular: true)).foregroundStyle(palette.slate(900))
      Text(label).foregroundStyle(palette.slate(500))
    }
  }
}

/// A bucket's day ("2026-10-11") and its name.
enum TasksReportDates {
  /// The day at noon.
  static func day(_ text: String) -> Date? {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return TasksWorkWeek.gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
  }

  /// "29 Nov" week by week; a month short on the chart ("Jan",
  /// week-chart.tsx), in full in the table ("January", report-view.tsx).
  static func name(_ starts: String, grain: String, long: Bool = false, locale: Locale) -> String {
    guard let date = day(starts) else { return starts }
    let style = Date.FormatStyle(locale: locale)
    return grain == "month"
      ? date.formatted(style.month(long ? .wide : .abbreviated))
      : date.formatted(style.day().month(.abbreviated))
  }
}
