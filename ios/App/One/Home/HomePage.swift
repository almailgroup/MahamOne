import MahamKit
import SwiftUI

/// Maham One's home, `/` (`src/suite/home/index.tsx`): the greeting, the
/// company and the date, the launcher (each app with its line: "3 overdue
/// invoices", "12 employees"), Needs attention and At a glance. Sections
/// are 20pt apart. Pulling down syncs again.
struct HomePage: View {
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite
  @Environment(\.palette) private var palette

  var body: some View {
    let company = ShellCompany.name(model.business)
    WebPage(spacing: 20, refresh: { [model] in await model.refreshAll() }) {
      VStack(alignment: .leading, spacing: 4) {
        Text(Self.greeting(hour: Calendar.current.component(.hour, from: Date())))
          .webText(.pageTitle)
          .accessibilityAddTraits(.isHeader)
        HStack(spacing: 0) {
          if !company.isEmpty {
            Text(company).lineLimit(1)
            // Spaced by padding, not spaces: spaces around a lone dot swap
            // sides in Arabic.
            Text(verbatim: "·").fixedSize().padding(.horizontal, 4)
          }
          Text(CalendarDay.today.display).fixedSize()
        }
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
      }
      Launcher(stats: HomeStats.lines(model.one, suite: suite))
      HomeApprovalsCard()
      let books = suite.access(.books).canOpen
      let compliance = suite.access(.compliance).canOpen
      if books || compliance {
        NeedsAttentionCard(
          alerts: HomeAlerts.collect(
            model.one, books: books, compliance: compliance, people: SuRole(model).seesPeople))
      }
      if books {
        AtAGlanceCard()
      }
    }
  }

  /// Before 12:00, before 18:00, after.
  static func greeting(hour: Int) -> String {
    if hour < 12 { return t("Good morning") }
    if hour < 18 { return t("Good afternoon") }
    return t("Good evening")
  }
}

/// `ApprovalsCard`: requests waiting for this approver, or this person's own still waiting.
struct HomeApprovalsCard: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let one = model.one
    if let link = one.writeLink {
      let approver = DcApprovals.approverOf(link)
      let closed = !Roles.canSeePeople(model.business.company?.role)
      // `approvalsWaiting(requests.filter(requestShownTo), { approver, userId })`.
      let count = one.records(.approvals).filter { request in
        request.str("status") == "pending" && PmApprovals.requestShownTo(request, peopleClosed: closed)
          && (approver || request.str("requestedBy") == link.userId)
      }.count
      if count > 0 {
        ListCard {
          Text(t("Approval requests")).font(.web(16, .semibold))
        } rows: {
          ListRow(
            title: approver ? t("Waiting for your approval") : t("Your requests still waiting"),
            amount: one.format.quantity(Double(count)), action: { router.push(.approvals) })
        }
      }
    }
  }
}
