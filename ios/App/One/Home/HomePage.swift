import MahamKit
import SwiftUI

/// Today, the app's first screen: search, what needs you (one row for each
/// matter, with how many and how much), and the money. Everything else is
/// in the other tabs. Pulling down syncs again.
struct TodayPage: View {
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite
  @Environment(ShellChrome.self) private var chrome

  var body: some View {
    if model.business.loadedOnce && model.business.companies.isEmpty {
      FirstRunPage()
    } else {
      // The banner of someone who may only look at the company.
      AppGateView(route: .home) { today }
    }
  }

  private var today: some View {
    let create = QuickCreate.actions(suite)
    return WebPage(spacing: 24, refresh: { [model] in await model.refreshAll() }) {
      SearchFieldButton(prompt: t("Search invoices, clients, people")) { chrome.searchOpen = true }
      if AssistantDay.hasCompany(model) { AssistantCard() }
      NeedsYouSection()
      // A new company's first steps, until they are done or put away.
      if suite.access(.books).canOpen, !suLoading(model, empty: true) { AcSetupChecklist() }
      if suite.access(.books).canOpen {
        MoneySection()
      }
    }
    .pageTitle(t("Today"), large: true)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) { CompanyTitleMenu() }
      // Scrolled, the bar keeps the company's name alone: there is no room for both.
      ToolbarItem(placement: .principal) { Text(verbatim: "").accessibilityHidden(true) }
      ToolbarItemGroup(placement: .topBarTrailing) {
        if model.changes.shows(model.one) { UpdatesBell() }
        if !create.first.isEmpty { CreateButton(actions: create.first, rest: create.rest) }
      }
    }
    // `ApprovalsCard`'s effect: requests that waited longer than the rules
    // allow are cancelled on approvers' iPhones from here too, not only once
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
