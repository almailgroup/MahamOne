import SwiftUI

/// The page for a web address (`src/app/routes.tsx`): Home and the
/// documents here, every other area's pages from `AreaPages`; an app's
/// pages through its gate (`AppGate`: view only, or shut).
struct RouteView: View {
  let route: Route
  @Environment(AppModel.self) private var model

  var body: some View {
    Group {
      // No company yet: every company page is the welcome page with Add company and Join (the
      // website shows its setup on every address), not a page that waits for a company forever.
      if Self.needsCompany(route) && model.business.loadedOnce && model.business.companies.isEmpty {
        FirstRunPage()
      } else {
        AppGateView(route: route) { page }
      }
    }
    // Each page knows its own address, so a link's query (`?tab=`, `?open=`)
    // is taken by the page it names, never by one left underneath.
    .environment(\.pagePath, route.path)
    // Elsewhere the assistant's bar is over the tabs; a form has none.
    .environment(\.asksAI, route.isForm && AssistantDay.hasCompany(model))
  }

  /// Pages of a company's records (all but Today, Add company, Settings, the bell and Not found).
  static func needsCompany(_ route: Route) -> Bool {
    switch route {
    case .home, .setup, .settings, .notifications, .notFound: false
    default: true
    }
  }

  @ViewBuilder
  private var page: some View {
    switch route {
    case .home:
      TodayPage()
    case .menu(let group):
      MenuGroupPage(group: group)
    case .notFound:
      NotFoundPage()
    case .setup:
      SwSetupPage()
    case .salesDocuments(let kind):
      DocumentListPage(type: DocType(kind))
    case .salesDocument(let kind, let id):
      DocumentPage(type: DocType(kind), id: id)
    case .purchaseDocuments(let kind):
      DocumentListPage(type: DocType(kind))
    case .purchaseDocument(let kind, let id):
      DocumentPage(type: DocType(kind), id: id)
    default:
      if let page = AreaPages.page(for: route) {
        page
      } else {
        PlaceholderPage(title: t(route.titleKey))
      }
    }
  }
}

/// A screen of the web not built natively yet: its title, and the web's
/// empty state saying it is coming.
struct PlaceholderPage: View {
  let title: String

  var body: some View {
    WebPage {
      PageHeader(title)
      Card {
        WebEmptyState(icon: .hourglass, title: t("This screen is coming in the next update."))
      }
    }
  }
}

/// The web's "Page not found", with the way home.
struct NotFoundPage: View {
  @Environment(ShellRouter.self) private var router

  var body: some View {
    WebPage {
      Card {
        WebEmptyState(
          icon: .fileQuestion, title: t("Page not found"),
          description: t("The page you were looking for doesn't exist or has moved.")
        ) {
          WebButton(t("Go to the home page")) { router.go(.home) }
        }
      }
    }
  }
}

extension EnvironmentValues {
  /// The address of the shell page a view is on (`Route.path`), "" outside one.
  @Entry var pagePath = ""
  /// The same, but only while it is the page in front, on the tab on screen, else empty: what a
  /// link's query (`?status=`, `?tab=`) is taken by, never by the same page left in another tab.
  @Entry var linkPath = ""
}
