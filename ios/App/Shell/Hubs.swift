import MahamKit
import SwiftUI

// The first page of each tab but Today: Sales, People and More, and the
// lists behind More's bigger rows. Plain grouped lists, as the iPhone's own
// Settings: an icon, a name, a chevron.

/// The sections of a menu, each row opening its page over this one.
struct MenuSections: View {
  let sections: [MenuSection]
  @Environment(ShellRouter.self) private var router

  var body: some View {
    ForEach(sections) { section in
      GroupedSection(section.title.isEmpty ? nil : t(section.title)) {
        ForEach(section.links) { link in
          GroupedRow(t(link.label), subtitle: link.note.map { t($0) }, icon: link.icon, tint: link.tint) {
            router.push(path: link.to)
          }
        }
      }
    }
  }
}

/// A tab that needs a company: its page, or the welcome page until there is one.
private struct NeedsCompany<Content: View>: View {
  @ViewBuilder let content: () -> Content
  @Environment(AppModel.self) private var model

  var body: some View {
    if model.business.loadedOnce && model.business.companies.isEmpty {
      FirstRunPage()
    } else {
      content()
    }
  }
}

/// The Sales tab: invoices, quotes, clients and payments first.
struct SalesHub: View {
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite

  var body: some View {
    NeedsCompany {
      WebPage(spacing: 24, refresh: { [model] in await model.one.sync() }) {
        MenuSections(sections: suite.visible(ShellMenu.sales))
      }
      .pageTitle(t("Sales"), large: true)
      .toolbar {
        let creates = suite.allowed(ShellMenu.salesCreates)
        if !creates.isEmpty {
          ToolbarItem(placement: .topBarTrailing) { CreateButton(actions: creates) }
        }
      }
    }
  }
}

/// The People tab, for those Maham People is open to.
struct PeopleHub: View {
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite

  var body: some View {
    NeedsCompany {
      // Closed to them, or not known yet: the page says so in the menu's place.
      AppGateView(route: .employees) {
        WebPage(spacing: 24, refresh: { [model] in await model.one.sync() }) {
          MenuSections(sections: suite.visible(ShellMenu.people))
        }
      }
      .pageTitle(t("People"), large: true)
      .toolbar {
        let creates = suite.allowed(ShellMenu.peopleCreates)
        if !creates.isEmpty {
          ToolbarItem(placement: .topBarTrailing) { CreateButton(actions: creates) }
        }
      }
    }
  }
}

/// `/menu/:group`: Purchases, Items and stock, Accounting, Compliance.
struct MenuGroupPage: View {
  let group: ShellMenu.Group
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite

  var body: some View {
    WebPage(spacing: 24, refresh: { [model] in await model.one.sync() }) {
      MenuSections(sections: suite.visible([MenuSection(links: group.links)]))
    }
    .pageTitle(t(group.title), large: true)
    .toolbar {
      let creates = suite.allowed(group.creates)
      if !creates.isEmpty {
        ToolbarItem(placement: .topBarTrailing) { CreateButton(actions: creates) }
      }
    }
  }
}

/// More: the company, the rest of its books, the office, this app and you.
struct MoreHub: View {
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite
  @Environment(ShellRouter.self) private var router
  @Environment(ShellChrome.self) private var chrome
  @Environment(\.openURL) private var openURL
  @Environment(\.palette) private var palette
  @State private var iPhoneSettings = false
  @State private var signingOut = false

  var body: some View {
    let hasCompany = !model.business.companies.isEmpty
    WebPage(spacing: 24, refresh: { [model] in await model.refreshAll() }) {
      if hasCompany {
        SearchFieldButton(prompt: t("Search")) { chrome.searchOpen = true }
      }
      company
      if hasCompany {
        MenuSections(sections: suite.visible([MenuSection(links: ShellMenu.money)]))
        office
        links
      }
      app
      you
    }
    .pageTitle(t("More"), large: true)
    .sheet(isPresented: $iPhoneSettings) {
      SettingsView().systemDesign().environment(model)
    }
    .signOutDialog(isPresented: $signingOut)
  }

  /// The company on screen; a tap lists the others and Add company.
  private var company: some View {
    let name = ShellCompany.name(model)
    return GroupedSection {
      Menu {
        CompanyMenuItems()
      } label: {
        HStack(spacing: 12) {
          CompanyInitials(name: name, side: 44)
          VStack(alignment: .leading, spacing: 2) {
            Text(name.isEmpty ? t("Add company") : name)
              .font(.web(17, .semibold))
              .foregroundStyle(palette.slate(900))
              .lineLimit(1)
            if !name.isEmpty {
              Text(t("Switch company")).font(.web(13)).foregroundStyle(palette.slate(500)).lineLimit(1)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(palette.slate(400))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(verbatim: "\(name), \(t("Switch company"))"))
    }
  }

  /// Approvals, Compliance, the team's changes and Ask AI, whichever the company has.
  @ViewBuilder
  private var office: some View {
    let links = ShellMenu.office.filter { suite.shows($0) }
    let updates = model.changes.shows(model.one)
    let ai = AssistantDay.hasCompany(model)
    if !links.isEmpty || updates || ai {
      GroupedSection {
        ForEach(links) { link in
          GroupedRow(t(link.label), subtitle: link.note.map { t($0) }, icon: link.icon, tint: link.tint) {
            router.push(path: link.to)
          }
        }
        if updates {
          GroupedRow(t("Updates"), icon: .bell, tint: .amber, badge: model.changes.unread(model.one)) {
            router.push(.notifications)
          }
        }
        if ai {
          GroupedRow(t("AI assistant"), icon: .sparkles, tint: .violet, accessory: .none) { model.ai.open() }
        }
      }
    }
  }

  /// The company's own tools and its integrations (`CompanyLinks`), never a
  /// row that would open nothing (`MahamLinks.opens`).
  @ViewBuilder
  private var links: some View {
    let shown = MahamLinks.tappable(
      CompanyLinks.shown(model.one.company?["links"]?.array, open: suite.visibleApps.map(\.id.rawValue)))
    let sections = CompanyLinks.sections(shown)
    linkSection(t("Company tools"), sections.links, icon: .externalLink)
    linkSection(t("Integrations"), sections.integrations, icon: .plug)
  }

  @ViewBuilder
  private func linkSection(_ title: String, _ links: [JSONValue], icon: Icon) -> some View {
    if !links.isEmpty {
      GroupedSection(title) {
        ForEach(Array(links.enumerated()), id: \.offset) { _, link in
          GroupedRow(localName(link, key: "label"), icon: icon, tint: .gray, accessory: .outside) {
            MahamLinks.open(link["url"]?.string ?? "", router: router, suite: suite, openURL: openURL)
          }
          .accessibilityHint(Text(t("Opens in the browser")))
        }
      }
    }
  }

  private var app: some View {
    let arabic = LanguageStore.shared.isArabic
    return GroupedSection {
      // Without a company too: the copies kept on this iPhone are in its Cloud and sync.
      GroupedRow(t("Settings"), icon: .settings, tint: .gray) { router.push(.settings(section: nil)) }
      if !model.business.companies.isEmpty, suite.access(.books).canOpen {
        GroupedRow(t("Templates"), subtitle: t("How your documents look"), icon: .palette, tint: .violet) {
          router.push(.templates)
        }
      }
      Menu {
        Button {
          ShellLanguage.choose(.en, router: router)
        } label: {
          if arabic { Text(verbatim: "English") } else { Label("English", systemImage: "checkmark") }
        }
        Button {
          ShellLanguage.choose(.ar, router: router)
        } label: {
          if arabic { Label("العربية", systemImage: "checkmark") } else { Text(verbatim: "العربية") }
        }
      } label: {
        GroupedRowLabel(
          title: t("Language"), value: arabic ? "العربية" : "English", icon: .languages, tint: .blue, accessory: .menu)
      }
      .buttonStyle(.plain)
      GroupedRow(t("Appearance"), subtitle: t("Light, dark and colours"), icon: .sun, tint: .amber) {
        router.push(.settings(section: "appearance"))
      }
      GroupedRow(
        t("This iPhone"), subtitle: t("Lock, reminders and Siri"), icon: .smartphone, tint: .teal
      ) { iPhoneSettings = true }
    }
  }

  private var you: some View {
    let status = ShellSync.status(model)
    return GroupedSection(t("Account")) {
      GroupedRow(
        model.session?.user.email ?? "", subtitle: t(status.label.key, status.label.vars), icon: .userRound,
        tint: .primary
      ) { router.push(.settings(section: "account")) }
      GroupedRow(t("Sync now"), icon: .refreshCw, tint: .green, accessory: .none) {
        Task {
          await model.refreshAll()
          model.confirm(t("Sync finished"))
        }
      }
      GroupedRow(t("Sign out"), icon: .logOut, tint: .red, danger: true, accessory: .none) { signingOut = true }
    }
  }
}
