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
  @State private var missing = false
  @State private var loading = true
  /// The period `report` is of: another one's figures never show under this one's names.
  @State private var reportPeriod: TasksReportPeriod?
  @State private var failed = false
  @State private var offline = false
  @State private var bucketsAsTable = false
  @State private var peopleAsTable = false

  private var locale: Locale {
    Locale(identifier: LanguageStore.shared.isArabic ? "ar-AE@numbers=latn" : "en-AE")
  }

  var body: some View {
    let range = TasksReportRange(period)
    WebPage(spacing: 16, refresh: { await load() }) {
      TasksPageHeader(icon: .chartColumn, title: tt("reports.title"), description: tt("reports.description"))
      Segmented(
        selection: $period,
        options: TasksReportPeriod.allCases.map { SegmentOption($0, tt($0.key)) })
      if missing {
        WebEmptyState(icon: .chartColumn, title: tt("reports.title"), description: tt("reports.notYet"))
      } else if let report, reportPeriod == period || !failed {
        tiles(report)
        bucketsCard(report, range: range)
        peopleCard(report)
        projectsCard(report)
      } else if failed {
        WebEmptyState(
          icon: offline ? .wifiOff : .triangleAlert, title: offline ? tt("offline.heading") : tt("error.title"),
          description: offline ? tt("offline.body") : tt("error.body")
        ) {
          WebButton(tt("error.retry"), variant: .outline) { Task { await load() } }
        }
      } else {
        Spinner().frame(maxWidth: .infinity).padding(.vertical, 40)
      }
    }
    .opacity(loading && report != nil ? 0.7 : 1)
    .task(id: "\(period.rawValue)-\(router.reloadTick)") { await load() }
  }

  // MARK: Tiles

  private func tiles(_ report: TasksWorkReport) -> some View {
    let rate = TasksWorkReport.onTimeRate(report.onTime, report.withDue)
    let before = TasksWorkReport.onTimeRate(report.onTimeBefore, report.withDueBefore)
    return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
      // `toLocaleString(tag)`: thousands grouped ("1,234").
      tile(tt("reports.finished"), grouped(report.finished), change: change(report.finished - report.finishedBefore))
      tile(tt("reports.added"), grouped(report.added), change: change(report.added - report.addedBefore))
      tile(
        tt("reports.onTime"), rate.map { "\($0)%" } ?? "—",
        change: rate.flatMap { now in before.map { change(now - $0, points: true) } })
      tile(tt("reports.overdueNow"), grouped(report.overdueNow), change: nil, late: report.overdueNow > 0)
    }
  }

  /// "+3 on the 4 weeks before".
  private func change(_ delta: Int, points: Bool = false) -> String {
    let signed = (delta > 0 ? "+" : delta < 0 ? "−" : "") + String(abs(delta)) + (points ? tt("reports.points") : "")
    return tt("reports.change.\(period.rawValue)", ["change": signed])
  }

  private func tile(_ label: String, _ value: String, change: String?, late: Bool = false) -> some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 4) {
        Text(label).font(.web(13, .medium)).foregroundStyle(palette.slate(500)).lineLimit(1)
        if late { IconView(.clock, size: 12).foregroundStyle(palette[.amber(600)]) }
      }
      Text(value).font(.web(26, .semibold, tabular: true)).foregroundStyle(palette.slate(900))
      if let change {
        Text(change).font(.web(11)).foregroundStyle(palette.slate(500)).lineLimit(2)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
    .padding(14)
    .background(palette.surface, in: shape)
    .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
    .accessibilityElement(children: .combine)
  }

  /// A count as the website writes it (`toLocaleString(tag)`).
  private func grouped(_ n: Int) -> String {
    n.formatted(IntegerFormatStyle<Int>(locale: locale))
  }

  // MARK: Week by week

  private func bucketName(_ starts: String, grain: String) -> String {
    guard let date = TasksReportDates.day(starts) else { return starts }
    return grain == "month"
      // `{ month: "long" }` in the year's view ("January"), as the website.
      ? date.formatted(Date.FormatStyle(locale: locale).month(.wide))
      : date.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated))
  }

  private func bucketsCard(_ report: TasksWorkReport, range: TasksReportRange) -> some View {
    card(
      title: tt(range.grain == "month" ? "reports.byMonth" : "reports.byWeek"), subtitle: tt("reports.byWeekHint"),
      asTable: $bucketsAsTable
    ) {
      legend([(palette.primarySolid, tt("reports.finished")), (palette.slate(400), tt("reports.added"))])
      if bucketsAsTable {
        table(
          [tt(range.grain == "month" ? "reports.month" : "reports.week"), tt("reports.finished"), tt("reports.added")],
          report.buckets.map { [bucketName($0.starts, grain: range.grain), String($0.finished), String($0.added)] })
      } else {
        let top = TasksWorkReport.niceMax(Double(report.buckets.map { max($0.added, $0.finished) }.max() ?? 0))
        Chart {
          ForEach(report.buckets, id: \.starts) { bucket in
            let name = bucketName(bucket.starts, grain: range.grain)
            BarMark(x: .value(tt("reports.week"), name), y: .value(tt("reports.finished"), bucket.finished))
              .foregroundStyle(by: .value("", tt("reports.finished")))
              .position(by: .value("", tt("reports.finished")))
              .cornerRadius(4)
            BarMark(x: .value(tt("reports.week"), name), y: .value(tt("reports.added"), bucket.added))
              .foregroundStyle(by: .value("", tt("reports.added")))
              .position(by: .value("", tt("reports.added")))
              .cornerRadius(4)
          }
        }
        .chartForegroundStyleScale([
          tt("reports.finished"): palette.primarySolid, tt("reports.added"): palette.slate(400),
        ])
        .chartLegend(.hidden)
        .chartYScale(domain: 0...top)
        .chartYAxis {
          AxisMarks(position: .leading) { _ in
            AxisGridLine().foregroundStyle(palette.slate(100))
            AxisValueLabel().font(.web(10)).foregroundStyle(palette.slate(500))
          }
        }
        .chartXAxis {
          AxisMarks { _ in
            AxisValueLabel().font(.web(10)).foregroundStyle(palette.slate(500))
          }
        }
        .frame(height: 200)
      }
    }
  }

  // MARK: Open work by person

  private func peopleCard(_ report: TasksWorkReport) -> some View {
    card(title: tt("reports.byPerson"), subtitle: tt("reports.byPersonHint"), asTable: $peopleAsTable) {
      legend([(palette.primarySolid, tt("reports.onTrack")), (palette[.amber(500)], tt("reports.overdue"))])
      if report.people.isEmpty {
        Text(tt("reports.nobodyOpen")).font(.web(13)).foregroundStyle(palette.slate(500))
      } else if peopleAsTable {
        table(
          [tt("reports.person"), tt("reports.open"), tt("reports.overdue")],
          report.people.map { [$0.name, String($0.open), String($0.overdue)] })
      } else {
        let most = max(1, report.people.map(\.open).max() ?? 1)
        VStack(alignment: .leading, spacing: 12) {
          ForEach(report.people) { person in
            VStack(alignment: .leading, spacing: 4) {
              HStack {
                Text(person.name).font(.web(13, .medium)).foregroundStyle(palette.slate(800)).lineLimit(1)
                Spacer(minLength: 0)
                Text(tt("reports.openCount", ["n": String(person.open)]))
                  .font(.web(12, tabular: true))
                  .foregroundStyle(palette.slate(500))
                if person.overdue > 0 {
                  Text(tt("reports.overdueCount", ["n": String(person.overdue)]))
                    .font(.web(12, .medium, tabular: true))
                    .foregroundStyle(palette[.amber(700)])
                }
              }
              GeometryReader { proxy in
                let width = proxy.size.width * Double(person.open) / Double(most)
                let late = person.open == 0 ? 0 : width * Double(person.overdue) / Double(person.open)
                HStack(spacing: 2) {
                  if width - late > 0 {
                    UnevenRoundedRectangle(cornerRadii: .init(topLeading: 4, bottomLeading: 4))
                      .fill(palette.primarySolid)
                      .frame(width: max(0, width - late - (late > 0 ? 2 : 0)))
                  }
                  if late > 0 {
                    UnevenRoundedRectangle(cornerRadii: .init(bottomTrailing: 4, topTrailing: 4))
                      .fill(palette[.amber(500)])
                      .frame(width: late)
                  }
                }
              }
              .frame(height: 10)
            }
            .accessibilityElement(children: .combine)
          }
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
            router.go(.project(project.id))
          } label: {
            VStack(alignment: .leading, spacing: 6) {
              HStack {
                Text(project.name).font(.web(14, .medium)).foregroundStyle(palette.primary(700)).lineLimit(1)
                Spacer(minLength: 0)
                Text(tt("reports.doneOf", ["done": String(project.done), "total": String(project.total)]))
                  .font(.web(12, tabular: true))
                  .foregroundStyle(palette.slate(500))
              }
              GeometryReader { proxy in
                ZStack(alignment: .leading) {
                  Capsule().fill(palette.slate(100))
                  Capsule().fill(palette.primarySolid).frame(width: proxy.size.width * share)
                }
              }
              .frame(height: 8)
              if project.overdue > 0 {
                Text(tt("reports.overdueCount", ["n": String(project.overdue)]))
                  .font(.web(12, .medium))
                  .foregroundStyle(palette[.amber(700)])
              }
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

  private func legend(_ keys: [(Color, String)]) -> some View {
    HStack(spacing: 14) {
      ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
        HStack(spacing: 6) {
          RoundedRectangle(cornerRadius: 2).fill(key.0).frame(width: 10, height: 10)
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
    loading = true
    defer { loading = false }
    let asked = period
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
      failed = false
    } catch is CancellationError {
      // A newer load took over.
    } catch {
      guard asked == period else { return }
      offline = (error as? MahamError) == .offline
      failed = true
      // Another period's figures don't stay under this one's names (the
      // website loads each period as a page of its own).
      if reportPeriod != asked { report = nil }
    }
  }
}

/// "2026-10-11" as a date at noon, for naming a bucket.
enum TasksReportDates {
  static func day(_ text: String) -> Date? {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return TasksWorkWeek.gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
  }
}
