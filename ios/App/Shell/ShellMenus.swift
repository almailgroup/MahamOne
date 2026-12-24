import MahamKit
import SwiftUI

// The menus at the top of the main screens: the company at the start, "+"
// at the end.

/// Another company, or a new one: the rows of the company menu.
struct CompanyMenuItems: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let business = model.business
    Section(t("Companies")) {
      ForEach(business.companies) { company in
        let name = ShellCompany.displayName(of: company, profile: nil)
        Button {
          Haptics.play(.change)
          // A form with changes asks first (`ShellLeaveGuard`).
          router.guarded {
            if company.id != business.company?.id {
              business.select(company)
              router.reset()
            }
          }
        } label: {
          if company.id == business.company?.id {
            Label(name, systemImage: "checkmark")
          } else {
            Text(name)
          }
        }
      }
    }
    Button {
      Haptics.play(.tap)
      router.open(.setup)
    } label: {
      Label(t("Add company"), systemImage: "plus")
    }
  }
}

/// The company's name at the top of Today; a tap lists the others.
struct CompanyTitleMenu: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    let name = ShellCompany.name(model)
    if !name.isEmpty {
      Menu {
        CompanyMenuItems()
      } label: {
        HStack(spacing: 5) {
          Text(name).font(.web(16, .semibold)).lineLimit(1).truncationMode(.tail)
          Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
        }
        .frame(maxWidth: 210)
      }
      .accessibilityLabel(Text(verbatim: "\(name), \(t("Switch company"))"))
    }
  }
}

/// "+": what this screen makes. One thing opens at once; several are a
/// menu, the first ones in it and `rest` behind "More".
struct CreateButton: View {
  let actions: [CreateAction]
  var rest: [CreateGroup] = []
  @Environment(ShellRouter.self) private var router

  var body: some View {
    if actions.count == 1, rest.isEmpty, let only = actions.first {
      Button {
        make(only)
      } label: {
        Image(systemName: "plus")
      }
      .accessibilityLabel(Text(t(only.command)))
    } else if !actions.isEmpty {
      Menu {
        ForEach(actions) { row($0) }
        if !rest.isEmpty {
          Menu(t("More")) {
            ForEach(rest, id: \.label) { group in
              Section(t(group.label)) {
                ForEach(group.actions) { row($0) }
              }
            }
          }
        }
      } label: {
        Image(systemName: "plus")
      }
      .accessibilityLabel(Text(t("Create new")))
    }
  }

  private func row(_ action: CreateAction) -> some View {
    Button {
      make(action)
    } label: {
      Label {
        Text(t(action.command))
      } icon: {
        Image(action.icon.rawValue).renderingMode(.template)
      }
    }
  }

  private func make(_ action: CreateAction) {
    Haptics.play(.press)
    router.openHere(path: action.to)
  }
}

/// What Today's "+" makes: the most used first, everything else behind "More".
enum QuickCreate {
  private static let most = ["invoice", "quote", "expense", "payment_in", "bill", "client", "employee"]
  private static let shown = 6

  @MainActor
  static func actions(_ suite: SuiteState) -> (first: [CreateAction], rest: [CreateGroup]) {
    let groups = suite.createGroups(current: suite.currentApp(path: Route.home.path).id)
    let all = groups.flatMap(\.actions)
    let first = Array(most.compactMap { id in all.first { $0.id == id } }.prefix(shown))
    let taken = Set(first.map(\.id))
    let rest = groups.map { CreateGroup(label: $0.label, actions: $0.actions.filter { !taken.contains($0.id) }) }
      .filter { !$0.actions.isEmpty }
    return (first, rest)
  }
}

/// The Updates bell (`NotificationBell`): the team's changes not read yet, counted on it.
struct UpdatesBell: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let unread = model.changes.unread(model.one)
    Button {
      Haptics.play(.tap)
      router.push(.notifications)
    } label: {
      Image(systemName: unread > 0 ? "bell.badge" : "bell")
        .symbolRenderingMode(unread > 0 ? .multicolor : .monochrome)
    }
    .accessibilityLabel(
      Text(unread > 0 ? tp(unread, "Updates: {count} unread", "Updates: {count} unread") : t("Updates")))
  }
}

/// Switches the whole app between English and Arabic, asking first while a form holds changes.
@MainActor
enum ShellLanguage {
  static func choose(_ language: Language, router: ShellRouter) {
    guard LanguageStore.shared.language != language else { return }
    Haptics.play(.change)
    router.guarded { LanguageStore.shared.language = language }
  }
}

/// The company on screen, as the shell shows it: its name from the list of
/// companies (`AppModel.business`), and its Arabic name and currency from
/// its company record (`details`).
enum ShellCompany {
  @MainActor
  static func name(_ model: AppModel) -> String {
    guard let company = model.business.company else { return "" }
    return displayName(of: company, nameAr: details(model, of: company).nameAr)
  }

  /// The company on screen's currency ("KWD" until its record is here).
  @MainActor
  static func currency(_ model: AppModel) -> String {
    guard let company = model.business.company else { return "KWD" }
    return details(model, of: company).currency ?? "KWD"
  }

  @MainActor
  static func displayName(of company: Company, profile: CompanyProfile?) -> String {
    displayName(of: company, nameAr: profile?.nameAr)
  }

  @MainActor
  private static func displayName(of company: Company, nameAr: String?) -> String {
    let arabic = LanguageStore.shared.isArabic
    if arabic, let nameAr, !nameAr.trimmingCharacters(in: .whitespaces).isEmpty { return nameAr }
    return company.name
  }

  /// The company record's Arabic name and currency: from the company's copy
  /// on this iPhone once it has the record (the sync keeps it up to date),
  /// else as asked of the cloud until then (`BusinessStore.profile`).
  @MainActor
  private static func details(_ model: AppModel, of company: Company) -> (nameAr: String?, currency: String?) {
    let one = model.one
    if one.companyId == company.id, let record = one.company {
      return (record["nameAr"]?.string, record["currency"]?.string)
    }
    guard let profile = model.business.profile, profile.id == company.id else { return (nil, nil) }
    return (profile.nameAr, profile.currency)
  }

  /// Up to two initials, for a company without a logo.
  static func initials(_ name: String) -> String {
    name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap { $0.first.map { String($0).uppercased() } }
      .joined()
  }
}
