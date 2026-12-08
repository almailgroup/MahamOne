import MahamKit
import SwiftUI

/// The sticky top bar (`src/features/shell/header.tsx`): 56pt tall, surface
/// at 85% with a blur and no border, a soft shadow once the page scrolls.
/// From the start: the menu, the Maham One mark (a link home; hidden below
/// 360pt), a divider, the company's name, then search, the language switch,
/// the updates bell (owners and approvers who turned it on) and the app
/// switcher. Its buttons are Liquid Glass, 44pt.
struct TopBar: View {
  let onMenu: () -> Void
  let onSearch: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite
  @Environment(ShellRouter.self) private var router
  @Environment(ShellChrome.self) private var chrome
  @Environment(\.palette) private var palette
  @Environment(\.scenePhase) private var scenePhase
  @State private var narrow = false

  var body: some View {
    HStack(spacing: 8) {
      WebButton(icon: .menu, label: t("Open menu"), variant: .ghost, haptic: .open, action: onMenu)
        .padding(.leading, -4)
      if !narrow {
        Button {
          Haptics.play(.tap)
          router.open(.home)
        } label: {
          Image("SuiteMark")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: 32, height: 32)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: LanguageStore.shared.isArabic ? "مهام ون" : "Maham One"))
        Rectangle().fill(palette.slate(200)).frame(width: 1, height: 20)
      }
      Text(ShellCompany.name(model))
        .font(.web(14, .semibold))
        .foregroundStyle(palette.slate(900))
        .lineLimit(1)
        .truncationMode(.tail)
        .layoutPriority(-1)
      Spacer(minLength: 0)
      WebButton(icon: .search, label: t("Search"), variant: .ghost, action: onSearch)
      LanguageSwitch()
      if model.changes.shows(model.one) {
        UpdatesBell()
      }
      AppSwitcherButton()
    }
    .padding(.horizontal, 12)
    .frame(height: 56)
    .frame(maxWidth: .infinity)
    .background {
      ZStack {
        Rectangle().fill(.ultraThinMaterial)
        palette.surface.opacity(0.85)
      }
      .ignoresSafeArea(edges: .top)
    }
    .boxShadow(chrome.scrolled ? WebShadow.topBar : [], in: Rectangle())
    .animation(.easeInOut(duration: 0.2), value: chrome.scrolled)
    .onGeometryChange(for: Bool.self) { $0.size.width < 360 } action: { narrow = $0 }
    // The team's changes (`useChangeFeedStatus`): asked for the company open,
    // every two minutes while the app is in view (the web's timer asks only
    // while the page is visible), when the app comes back (the loop starts
    // again, asking first) and after each sync. The bell shows only once the
    // cloud says the changes are on.
    .task(id: feedKey) {
      guard scenePhase == .active else { return }
      while !Task.isCancelled {
        await model.changes.refresh(model.one)
        try? await Task.sleep(for: ChangeFeedStore.recheck)
      }
    }
    .onChange(of: model.one.syncing) { _, now in
      if !now { Task { await model.changes.refresh(model.one) } }
    }
  }

  /// Whose changes are asked for (another company or person starts again),
  /// and whether the app is in view.
  private var feedKey: String {
    "\(model.changes.access(model.one)?.key ?? "") \(scenePhase == .active)"
  }
}

/// Switches the interface between English and Arabic: Liquid Glass with an
/// 8pt radius, 14pt weight 500 slate-600, the `Languages` icon and the other
/// language, short ("ع" / "EN"), so the company's name keeps its room on a
/// phone (VoiceOver reads the full name); 44pt tall like the bar's other
/// buttons (a phone's touch size).
struct LanguageSwitch: View {
  @Environment(\.palette) private var palette
  /// `useSwitchLanguage`: "Discard your changes?" first while a form holds changes, since the
  /// whole app is drawn again in the other language.
  @State private var confirm: AwConfirm?

  var body: some View {
    let arabic = LanguageStore.shared.isArabic
    Button {
      Haptics.play(.change)
      let other: Language = arabic ? .en : .ar
      if UnsavedChanges.shared.any {
        confirm = AwUnsaved.language {
          UnsavedChanges.shared.discardAll()
          LanguageStore.shared.language = other
        }
      } else {
        LanguageStore.shared.language = other
      }
    } label: {
      HStack(spacing: 4) {
        IconView(.languages, size: 16)
        Text(verbatim: arabic ? "EN" : "ع")
          .lineLimit(1)
          .fixedSize()
      }
      .font(.web(14, .medium))
      .foregroundStyle(palette.slate(600))
      .padding(.horizontal, 8)
      .frame(minWidth: 44, minHeight: 44)
    }
    .buttonStyle(.webGlass(.rounded(WebRadius.md)))
    .accessibilityLabel(Text(verbatim: arabic ? "English" : "العربية"))
    .awConfirm($confirm)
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

/// The Updates bell (`NotificationBell`): the team's changes not read yet
/// counted on it, asked again every two minutes while it is on screen.
private struct UpdatesBell: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let unread = model.changes.unread(model.one)
    WebButton(
      icon: .bell, label: unread > 0 ? tp(unread, "Updates: {count} unread", "Updates: {count} unread") : t("Updates"),
      variant: .ghost
    ) { router.open(.notifications) }
    .overlay(alignment: .topTrailing) {
      if unread > 0 {
        Text(verbatim: unread > 99 ? "99+" : String(unread))
          .font(.web(10, .semibold, tabular: true))
          .foregroundStyle(.white)
          .padding(.horizontal, 4)
          .frame(minWidth: 16, minHeight: 16)
          .background(palette.redSolid, in: Capsule())
          .offset(x: -4, y: 6)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
  }
}
