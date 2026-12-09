import MahamKit
import SwiftUI

/// Maham One's home, `/` (`src/suite/home/index.tsx`): the greeting, the
/// company and the date, the launcher (each app with its line: "3 overdue
/// invoices", "12 employees"), then Needs attention, Approval requests and
/// At a glance, in the web's order on a phone. Sections are 20pt apart.
/// Pulling down syncs again.
struct HomePage: View {
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite
  @Environment(\.palette) private var palette

  var body: some View {
    if model.business.loadedOnce && model.business.companies.isEmpty {
      FirstRunPage()
    } else {
      home
    }
  }

  private var home: some View {
    let company = ShellCompany.name(model)
    return WebPage(spacing: 20, refresh: { [model] in await model.refreshAll() }) {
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
          // `fmt.date(today)`: in the company's date format.
          Text(model.one.format.date(CalendarDay.today.iso)).fixedSize()
        }
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
      }
      Launcher(stats: HomeStats.lines(model.one, suite: suite))
      let books = suite.access(.books).canOpen
      let compliance = suite.access(.compliance).canOpen
      if books || compliance {
        // Once per day, access and change of the records, not at each draw (a sync's tick).
        let people = suite.opensPeople
        let language = LanguageStore.shared.isArabic ? "ar" : "en"
        let one = model.one
        NeedsAttentionCard(
          alerts: one.memo("home.alerts|\(ISODates.today())|\(books)|\(compliance)|\(people)|\(language)") {
            HomeAlerts.collect(one, books: books, compliance: compliance, people: people)
          })
      }
      // The web's column beside Needs attention: Approval requests, then At a glance.
      HomeApprovalsCard()
      if books {
        AtAGlanceCard()
      }
    }
    // `ApprovalsCard`'s effect: requests that waited longer than the rules
    // allow are cancelled on approvers' iPhones from Home too, not only once
    // Approvals itself is opened (again once the company's records are here,
    // and once a sync goes through after one failed).
    .task(id: expiryKey) { await SuApprovals.expirePending(model) }
  }

  /// The company, whether the person approves in it, whether its records
  /// are here and whether the last sync went through: what the expiry runs
  /// again for. Syncs that keep failing (offline) leave it as it is, so
  /// nothing runs again until one goes through.
  private var expiryKey: String {
    let one = model.one
    let approver = one.writeLink.map { DcApprovals.approverOf($0) } ?? false
    return "\(one.companyId ?? "")|\(approver)|\(one.phase == .ready)|\(one.engineStatus?.error == nil)"
  }

  /// Before 12:00, before 18:00, after.
  static func greeting(hour: Int) -> String {
    if hour < 12 { return t("Good morning") }
    if hour < 18 { return t("Good afternoon") }
    return t("Good evening")
  }
}

/// No company yet (`<SetupPage firstRun />`, src/app/route-shell.tsx): the
/// welcome, Create company, and joining a company with the invitation link
/// that was sent (src/pages/account/invite.tsx), in the app.
struct FirstRunPage: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    WebPage(spacing: 20, refresh: { [model] in await model.refreshAll() }) {
      VStack(spacing: 12) {
        BrandMark(size: 64)
        Text(t("Welcome to {app}", ["app": Localization.language == .ar ? "مهام ون" : "Maham One"]))
          .font(.web(28, .semibold))
          .foregroundStyle(palette.slate(900))
          .multilineTextAlignment(.center)
          .accessibilityAddTraits(.isHeader)
        Text(t("Invoices, payments and accounts for your business in Kuwait. Set up takes a minute."))
          .font(.web(16))
          .foregroundStyle(palette.slate(600))
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity)
      .padding(.top, 12)
      Card {
        CardHeader(t("Your business"), description: t("Start your own company, or join one you were invited to."))
        CardBody {
          WebButton(t("Create company"), icon: .plus, size: .lg, haptic: .press) { router.push(.setup) }
            .environment(\.webButtonFullWidth, true)
          Text(t("Only the company name is needed to start."))
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
            .frame(maxWidth: .infinity)
        }
      }
      SwJoinCard()
    }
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
      // `requestShownTo(request, link)`: a pay run's or a letter's request
      // isn't counted for someone Maham People isn't open to (their role, or
      // the owner turned it off for them), as Approvals leaves it out.
      let closed = !OwnerLimits.opensPeople(model)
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
