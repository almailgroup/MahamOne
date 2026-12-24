import MahamKit
import SwiftUI

// Small parts the shell's screens share.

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
/// More tab and Settings → Cloud and sync show it.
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

/// A round swatch: the theme's backdrop with its accent in the middle.
struct ThemeSwatch: View {
  let theme: ThemeID
  var checked = false

  var body: some View {
    let colors = Palette.of(theme)
    Circle()
      .fill(colors.shell)
      .frame(width: 28, height: 28)
      .border(Color.black.opacity(0.15), in: Circle())
      .overlay {
        ZStack {
          Circle().fill(colors.primarySolid).frame(width: 16, height: 16)
          if checked {
            IconView(.checkBold, size: 12).foregroundStyle(colors.onPrimary)
          }
        }
      }
      .accessibilityHidden(true)
  }
}
