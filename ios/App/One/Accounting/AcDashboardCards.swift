import MahamKit
import SwiftUI

// The dashboard's "Deadlines and renewals" and "Payroll" cards
// (`ComplianceCard` and `PayrollCard` of src/apps/books/pages/dashboard.tsx),
// with the web's gates (MahamKit `BooksDashboardCards`): the payroll card
// only for someone who may open Maham People, never staff or viewers; an
// employee's papers and confidential ones only for them too, never for a
// member the owner closed People to (whose copy of the company holds them).

/// The role the cards are shown for: a viewer's until it is known, so no
/// people data shows on a guess.
@MainActor
private func acCardsRole(_ suite: SuiteState?, _ model: AppModel) -> MemberRole {
  if let suite { return suite.roleKnown ? (suite.role ?? .viewer) : .viewer }
  return model.one.writeLink?.role ?? .viewer
}

/// `useAppAccess().people !== 'none'`: whether the person may open Maham
/// People (their role, and the owner's limits on them once those are known).
/// Nothing of People before the role or the limits are known.
@MainActor
private func acPeopleOpens(_ suite: SuiteState?, _ model: AppModel) -> Bool {
  if let suite { return suite.opensPeople }
  return OwnerLimits.opensPeople(model)
}

/// `ComplianceCard`: statutory deadlines and papers that expire in the next
/// 30 days, and anything late, five at most.
struct AcDeadlinesCard: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite: SuiteState?
  @Environment(\.palette) private var palette

  var body: some View {
    let days = BooksDashboardCards.complianceDays
    let open = Array(items.filter { $0.status != .done }.prefix(BooksDashboardCards.complianceRows))
    Card {
      AcCardHeader(
        title: t("Deadlines and renewals"),
        description: tp(days, "Next {count} day and anything late", "Next {count} days and anything late"),
        link: t("Calendar"), onLink: { router.push(.complianceCalendar) })
      VStack(alignment: .leading, spacing: 0) {
        if open.isEmpty {
          Text(tp(days, "Nothing due in the next {count} day.", "Nothing due in the next {count} days."))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        } else {
          ForEach(open.indices, id: \.self) { index in
            row(open[index], first: index == 0)
          }
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 8)
    }
  }

  /// `upcomingCompliance(company, today, 30)`: the register's papers this
  /// person may see (an employee's and confidential ones only with Maham
  /// People open to them) and the company's statutory deadlines.
  private var items: [SuCalendarItem] {
    let one = model.one
    let register = SuRegister(one)
    let today = DocRules.today
    let papers = SuPaperGate(role: acCardsRole(suite, model), people: acPeopleOpens(suite, model))
    let entries = register.entries.filter { papers.shows($0) }
    let marks = Set(one.records(.complianceMarks).map { $0.str("key") })
    let since = SuDeadlines.overdueSince(register.company?.str("createdAt") ?? "", from: today)
    return SuDeadlines.calendar(
      SuDeadlines.context(register), entries: entries, marks: marks, from: today,
      days: BooksDashboardCards.complianceDays, overdueSince: since)
  }

  private func row(_ item: SuCalendarItem, first: Bool) -> some View {
    let format = model.one.format
    let late = item.status == .overdue
    let title = item.deadline.map { t($0.title, $0.vars) } ?? item.entry.map { SuCompliance.title($0) } ?? ""
    let tone: StatusTone = late ? .red : item.status == .dueSoon ? .amber : .gray
    return Button {
      Haptics.play(.tap)
      router.push(item.entry != nil ? .complianceDocuments : .complianceCalendar)
    } label: {
      HStack(spacing: 12) {
        HStack(alignment: .top, spacing: 10) {
          IconView(.calendarClock, size: 16)
            .foregroundStyle(late ? palette[.red(600)] : palette.slate(400))
            .padding(.top, 2)
          VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.web(14, .medium)).foregroundStyle(palette.slate(800)).lineLimit(1)
            Text("\(format.date(item.dueDate)) · \(suDaysText(item.daysLeft))")
              .font(.web(12))
              .foregroundStyle(palette.slate(500))
              .lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Badge(t(item.status.label), tone: tone)
      }
      .frame(minHeight: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .overlay(alignment: .top) {
      if !first { Rectangle().fill(palette.slate(100)).frame(height: 1) }
    }
  }
}

/// `PayrollCard`: the earliest month not paid yet, this month's pay day
/// while it has no pay run, or that it is paid. Only for someone who may
/// open Maham People (the role and the owner's limits), with employees.
struct AcPayrollCard: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite: SuiteState?
  @Environment(\.palette) private var palette

  var body: some View {
    let one = model.one
    let role = acCardsRole(suite, model)
    // `useAppAccess().people !== 'none'`: nothing of People before the role
    // and the owner's limits are known.
    let peopleOpens = acPeopleOpens(suite, model)
    let employees = peopleOpens && Roles.canSeePeople(role) ? one.peEmployees.filter(\.isCurrent).count : 0
    if BooksDashboardCards.showsPayroll(role: role, peopleOpens: peopleOpens, currentEmployees: employees) {
      Card {
        AcCardHeader(
          title: t("Payroll"), description: tp(employees, "{count} employee", "{count} employees"),
          link: t("Pay runs"), onLink: { router.push(.payroll) })
        content(one)
          .padding(.horizontal, 20)
          .padding(.vertical, 8)
      }
    }
  }

  @ViewBuilder
  private func content(_ one: OneData) -> some View {
    let format = one.format
    let runs = one.records(.payRuns).map { raw in
      let run = PePayRun(raw)
      return BooksDashboardCards.PayRun(id: run.id, period: run.period, status: run.status, payDate: run.payDate)
    }
    let payDay = one.pePayrollSettings.raw?.number("payDay") ?? 31
    switch BooksDashboardCards.payrollState(runs, today: AcDate.today, payDay: payDay) {
    case .unpaid(let run, let late):
      let lines = one.record(.payRuns, run.id).map { PePayRun($0).lines } ?? []
      let net = PePayroll.totals(lines, Money.precision(format.currency)).net
      let stage = run.status == "draft" ? t("Draft, not approved") : t("Approved, not paid")
      line(
        title: PePayroll.formatPeriod(run.period, format),
        detail: "\(stage) · \(t("pay by {date}", ["date": format.date(run.payDate)]))", late: late
      ) {
        Text(format.money(net))
          .font(.web(14, .semibold, tabular: true))
          .foregroundStyle(palette.slate(900))
          .environment(\.layoutDirection, .leftToRight)
      } action: {
        router.push(.payRun(id: run.id))
      }
    case .notPrepared(let month, let date):
      line(
        title: PePayroll.formatPeriod(month, format),
        detail: "\(t("Not prepared yet")) · \(t("pay day {date}", ["date": format.date(date)]))", late: false
      ) {
        IconView(.arrowRight, size: 16)
          .foregroundStyle(palette.slate(400))
          .flipsForRightToLeftLayoutDirection(true)
      } action: {
        router.push(.payroll)
      }
    case .paid(let month):
      HStack(spacing: 8) {
        IconView(.circleCheck, size: 16).foregroundStyle(palette[.emerald(600)])
        Text(t("{month} is paid.", ["month": PePayroll.formatPeriod(month, format)]))
          .font(.web(14))
          .foregroundStyle(palette.slate(600))
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 8)
    }
  }

  /// A month and what is left to do, the whole row a link.
  private func line<Trailing: View>(
    title: String, detail: String, late: Bool, @ViewBuilder trailing: () -> Trailing,
    action: @escaping () -> Void
  ) -> some View {
    Button {
      Haptics.play(.tap)
      action()
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title).font(.web(14, .medium)).foregroundStyle(palette.slate(800)).lineLimit(1)
          Text(detail).font(.web(12)).foregroundStyle(late ? palette[.red(700)] : palette.slate(500)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        trailing()
      }
      .frame(minHeight: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}
