import MahamKit
import SwiftUI

/// The company switcher card at the top of the drawer: surface, a 16pt
/// radius, the hairline ring and a soft shadow; the company's initials on
/// primary-solid (40pt), its name (15pt, 600) and currency, and
/// `ChevronsUpDown`. Its menu lists the
/// person's companies (the current one checked) and "Add company".
struct CompanySwitcher: View {
  let onNavigate: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var open = false
  /// "Discard unsaved changes?" before another company opens over a form with changes.
  @State private var confirm: AwConfirm?

  var body: some View {
    let business = model.business
    let name = ShellCompany.name(model)
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    Button {
      Haptics.play(.tap)
      open = true
    } label: {
      HStack(spacing: 12) {
        CompanyInitials(name: name, side: 40)
        VStack(alignment: .leading, spacing: 1) {
          Text(name).font(.web(15, .semibold)).foregroundStyle(palette.slate(900)).lineLimit(1)
          Text(ShellCompany.currency(model)).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        IconView(.chevronsUpDown, size: 16).foregroundStyle(palette.slate(400))
      }
      .padding(.leading, 10)
      .padding(.trailing, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 60)
      .background(palette.surface, in: shape)
      .ring(palette.hairline, in: shape)
      .boxShadow(WebShadow.sm, in: shape)
      .contentShape(shape)
    }
    .buttonStyle(PressedScale())
    .accessibilityLabel(Text(t("Switch company")))
    .dropdownPanel(isPresented: $open, alignment: .start, width: 256) {
      DropdownLabel(t("Companies"))
      ForEach(business.companies) { company in
        DropdownItem(
          ShellCompany.displayName(of: company, profile: nil),
          icon: company.id == business.company?.id ? .check : nil, reservesIcon: true
        ) {
          let open = {
            business.select(company)
            onNavigate()
            router.go(.home)
          }
          // The open company too: going home leaves the form all the same.
          if UnsavedChanges.shared.any {
            confirm = AwUnsaved.confirm {
              UnsavedChanges.shared.discardAll()
              open()
            }
          } else {
            open()
          }
        }
      }
      DropdownSeparator()
      DropdownItem(t("Add company"), icon: .plus) {
        onNavigate()
        router.open(.setup)
      }
    }
    .awConfirm($confirm)
  }
}

/// A company without a logo: its initials on primary-solid, 32pt (or
/// `side`), a quarter of its side for the radius.
struct CompanyInitials: View {
  let name: String
  var side: CGFloat = 32
  @Environment(\.palette) private var palette

  var body: some View {
    let initials = ShellCompany.initials(name)
    Group {
      if initials.isEmpty {
        IconView(.building2, size: 16)
      } else {
        Text(initials).font(.web(side > 32 ? 14 : 12, .semibold))
      }
    }
    .foregroundStyle(palette.onPrimary)
    .frame(width: side, height: side)
    .background(palette.primarySolid, in: RoundedRectangle(cornerRadius: side / 4, style: .continuous))
    .accessibilityHidden(true)
  }
}

/// The signed-in person at the bottom of the drawer: a 36pt primary-100
/// avatar with primary-800 initials, the email and the sync status, and
/// `ChevronsUpDown` for its menu: Sync now, Cloud and sync, Team, Account
/// settings, Sign out.
struct AccountCard: View {
  let onNavigate: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var open = false
  @State private var signingOut = false

  var body: some View {
    let email = model.session?.user.email ?? ""
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    Button {
      Haptics.play(.tap)
      open = true
    } label: {
      HStack(spacing: 10) {
        Avatar(email: email)
        VStack(alignment: .leading, spacing: 0) {
          Text(email)
            .font(.web(14, .medium))
            .foregroundStyle(palette.slate(900))
            .lineLimit(1)
            .environment(\.layoutDirection, .leftToRight)
          SyncStatusLine(status: ShellSync.status(model))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        IconView(.chevronsUpDown, size: 16).foregroundStyle(palette.slate(400))
      }
      .padding(.leading, 8)
      .padding(.trailing, 14)
      .padding(.vertical, 8)
      .frame(minHeight: 52)
      .contentShape(shape)
    }
    .buttonStyle(PressedFill(radius: WebRadius.xl, color: .slate(100)))
    .accessibilityLabel(Text(t("Account: {name}", ["name": email])))
    .dropdownPanel(isPresented: $open, alignment: .start, width: 288) {
      HStack(spacing: 10) {
        Avatar(email: email)
        Text(email)
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
          .lineLimit(1)
          .environment(\.layoutDirection, .leftToRight)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      DropdownSeparator()
      DropdownItem(t("Sync now"), icon: .refreshCw) {
        Task {
          await model.refreshAll()
          model.confirm(t("Sync finished"))
        }
      }
      DropdownItem(t("Cloud and sync"), icon: .cloud) { go(.settings(section: "cloud")) }
      DropdownItem(t("Team"), icon: .usersRound) { go(.settings(section: "team")) }
      DropdownItem(t("Account settings"), icon: .userRound) { go(.settings(section: "account")) }
      DropdownSeparator()
      DropdownItem(t("Sign out"), icon: .logOut) { signingOut = true }
    }
    .signOutDialog(isPresented: $signingOut)
  }

  private func go(_ route: Route) {
    onNavigate()
    router.open(route)
  }
}

/// The person's initials on primary-100.
struct Avatar: View {
  let email: String
  @Environment(\.palette) private var palette

  var body: some View {
    Text(email.first.map { String($0).uppercased() } ?? "?")
      .font(.web(12, .semibold))
      .foregroundStyle(palette.primary(800))
      .frame(width: 36, height: 36)
      .background(palette.primary(100), in: Circle())
      .accessibilityHidden(true)
  }
}

/// The sync status of the company on screen (`useCloudStatus`), as the
/// drawer and Settings → Cloud and sync show it.
@MainActor
enum ShellSync {
  static func status(_ model: AppModel) -> CloudStatusView {
    let one = model.one
    if one.link != nil { return one.cloudStatus(signedIn: model.session?.user.id) }
    // No copy open yet: the companies list loading, or the company's first download.
    switch one.phase {
    case .failed: return CloudStatusView(kind: .problem)
    case .downloading: return CloudStatusView(kind: .syncing)
    default: return CloudStatusView(kind: model.business.isLoading ? .syncing : .synced)
    }
  }
}

/// The status in a line (`SyncStatusLine`): a dot and its words ("Synced",
/// "Offline – changes will sync", "Sync problem"…), the cloud crossed out
/// when offline, a spinner while a download or an upload counts up; with
/// `showPending`, the changes waiting to be sent.
struct SyncStatusLine: View {
  let status: CloudStatusView
  var showPending = false
  var size: CGFloat = 12
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 6) {
      if status.kind == .offline {
        IconView(.cloudOff, size: 14).foregroundStyle(palette[.amber(600)])
      } else if status.kind == .syncing, status.progress != nil {
        SpinningIcon(size: 14).foregroundStyle(palette[.sky(600)])
      } else {
        SyncDot(kind: status.kind)
      }
      Text(t(status.label.key, status.label.vars))
        .lineLimit(1)
      if showPending, status.pending > 0, status.kind != .syncing {
        Text(verbatim: "· " + tp(status.pending, "{count} change waiting", "{count} changes waiting"))
          .foregroundStyle(palette.slate(500))
          .lineLimit(1)
      }
    }
    .font(.web(size))
    .foregroundStyle(palette.slate(600))
  }
}

/// A coloured dot for a sync status (`SyncDot`); it pulses while syncing.
struct SyncDot: View {
  let kind: CloudStatusKind
  @Environment(\.palette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let color = self.color
    ZStack {
      if kind == .syncing && !reduceMotion {
        TimelineView(.animation) { context in
          let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
          Circle().fill(color).scaleEffect(1 + phase).opacity(0.6 * (1 - phase))
        }
      }
      Circle().fill(color)
    }
    .frame(width: 8, height: 8)
    .accessibilityHidden(true)
  }

  private var color: Color {
    switch kind {
    case .local: palette.slate(400)
    case .synced: palette[.emerald(500)]
    case .syncing: palette[.sky(500)]
    case .offline, .signedOut: palette[.amber(500)]
    case .problem, .removed: palette[.red(500)]
    }
  }
}
