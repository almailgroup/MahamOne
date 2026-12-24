import SwiftUI

// Lists as the iPhone's own apps have them (Settings, Mail): white groups
// on a grey page, a small grey heading over each, one line per row, and a
// chevron where a row opens a page. Every screen of the app is made of
// these, so they all read the same way.

enum NativeMetrics {
  /// A group's corners.
  static let radius: CGFloat = 16
  /// A row's icon, in its coloured square.
  static let icon: CGFloat = 30
}

extension Palette {
  /// The page behind the groups: grey on light themes, the theme's own dark
  /// page on dark ones, so a group stands out without a border.
  var grouped: Color { isDark ? page : slate(100) }
  /// The line between two rows.
  var separator: Color { slate(200).opacity(isDark ? 0.7 : 0.9) }
  /// A small filled control on the page (a search field, a filter).
  var fill: Color { slate(900).opacity(isDark ? 0.1 : 0.06) }
}

/// The colour of a row's icon square.
enum RowTint: Sendable {
  case primary, red, amber, green, blue, violet, teal, gray

  func color(_ palette: Palette) -> Color {
    switch self {
    case .primary: palette.primarySolid
    case .red: palette[.red(500)]
    case .amber: palette[.amber(500)]
    case .green: palette[.emerald(500)]
    case .blue: palette[.sky(500)]
    case .violet: palette[.violet(500)]
    case .teal: palette[.teal(500)]
    case .gray: palette.slate(400)
    }
  }
}

/// A group of rows with its heading above and a note below.
///
///     GroupedSection(t("Needs you")) {
///       GroupedRow(t("Invoices"), icon: .fileText, tint: .primary) { … }
///     }
struct GroupedSection<Content: View>: View {
  var title: String?
  var note: String?
  private let content: Content
  @Environment(\.palette) private var palette

  init(_ title: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
    self.title = title
    self.note = note
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let title {
        GroupedTitle(title).padding(.bottom, 7)
      }
      GroupedCard { content }
      if let note {
        Text(note)
          .font(.web(13))
          .foregroundStyle(palette.slate(500))
          .padding(.horizontal, 16)
          .padding(.top, 7)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// The heading over a group: 13pt grey.
struct GroupedTitle: View {
  let text: String
  @Environment(\.palette) private var palette

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(.web(13, .medium))
      .foregroundStyle(palette.slate(500))
      .padding(.horizontal, 16)
      .accessibilityAddTraits(.isHeader)
  }
}

/// The white group itself. Each row draws the line above it; the first
/// one's is cut off.
struct GroupedCard<Content: View>: View {
  private let content: Content
  @Environment(\.palette) private var palette

  init(@ViewBuilder content: () -> Content) { self.content = content() }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: NativeMetrics.radius, style: .continuous)
    VStack(spacing: 0) { content }
      .padding(.top, -1)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.surface)
      .clipShape(shape)
  }
}

/// What stands at the end of a row.
enum RowAccessory: Sendable {
  case none
  /// Opens a page.
  case chevron
  /// Opens a menu.
  case menu
  /// Opens something outside the app.
  case outside
  case check
}

/// How a row looks: an icon in a coloured square, its name with a grey
/// line under it, a grey value, and a chevron. For a `Button` or a `Menu`'s label.
struct GroupedRowLabel: View {
  let title: String
  var subtitle: String?
  var value: String?
  var icon: Icon?
  var tint: RowTint = .primary
  /// A count in a red (or grey) pill at the end.
  var badge: Int = 0
  var danger = false
  /// The word of what a tap does, in a pill at the end ("Send reminder").
  var pill: String?
  var accessory: RowAccessory = .none
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 12) {
      if let icon {
        IconView(icon, size: 18)
          .foregroundStyle(.white)
          .frame(width: NativeMetrics.icon, height: NativeMetrics.icon)
          .background(tint.color(palette), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          .accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.web(17))
          .foregroundStyle(danger ? palette[.red(600)] : palette.slate(900))
          .lineLimit(2)
          .multilineTextAlignment(.leading)
        if let subtitle, !subtitle.isEmpty {
          Text(subtitle)
            .font(.web(13))
            .foregroundStyle(palette.slate(500))
            // Beside a button's word there is less room.
            .lineLimit(pill == nil ? 1 : 2)
            .multilineTextAlignment(.leading)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let value, !value.isEmpty {
        Text(value)
          .font(.web(17, tabular: true))
          .foregroundStyle(palette.slate(500))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
          .layoutPriority(1)
      }
      if badge > 0 {
        Text(verbatim: badge > 99 ? "99+" : String(badge))
          .font(.web(13, .semibold, tabular: true))
          .foregroundStyle(.white)
          .padding(.horizontal, 7)
          .frame(minWidth: 22, minHeight: 22)
          .background(palette.redSolid, in: Capsule())
      }
      if let pill, !pill.isEmpty {
        Text(pill)
          .font(.web(14, .semibold))
          .foregroundStyle(palette.primary(700))
          .lineLimit(1)
          .padding(.horizontal, 12)
          .frame(minHeight: 30)
          .background(palette.fill, in: Capsule())
          .fixedSize(horizontal: true, vertical: false)
          .layoutPriority(1)
      }
      switch accessory {
      case .none: EmptyView()
      case .chevron: RowChevron()
      case .menu:
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(palette.slate(400))
          .accessibilityHidden(true)
      case .outside:
        Image(systemName: "arrow.up.forward")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(palette.slate(400))
          .accessibilityHidden(true)
      case .check:
        Image(systemName: "checkmark")
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(palette.primary(600))
          .accessibilityHidden(true)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .frame(minHeight: 52)
    .contentShape(Rectangle())
    .overlay(alignment: .top) { RowSeparator(inset: icon == nil ? 16 : 16 + NativeMetrics.icon + 12) }
  }
}

/// A row that does something when tapped.
struct GroupedRow: View {
  let title: String
  var subtitle: String?
  var value: String?
  var icon: Icon?
  var tint: RowTint
  var badge: Int
  var danger: Bool
  var accessory: RowAccessory
  let action: () -> Void

  init(
    _ title: String, subtitle: String? = nil, value: String? = nil, icon: Icon? = nil, tint: RowTint = .primary,
    badge: Int = 0, danger: Bool = false, accessory: RowAccessory = .chevron, action: @escaping () -> Void
  ) {
    self.title = title
    self.subtitle = subtitle
    self.value = value
    self.icon = icon
    self.tint = tint
    self.badge = badge
    self.danger = danger
    self.accessory = accessory
    self.action = action
  }

  var body: some View {
    Button {
      Haptics.play(.tap)
      action()
    } label: {
      GroupedRowLabel(
        title: title, subtitle: subtitle, value: value, icon: icon, tint: tint, badge: badge, danger: danger,
        accessory: accessory)
    }
    .buttonStyle(PressedFill(radius: 0, color: .slate(100)))
  }
}

/// The chevron at the end of a row that opens a page (it turns with the
/// reading direction).
struct RowChevron: View {
  @Environment(\.palette) private var palette

  var body: some View {
    Image(systemName: "chevron.forward")
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(palette.slate(400).opacity(0.8))
      .accessibilityHidden(true)
  }
}

/// The line above a row, from where its words start to the group's end.
struct RowSeparator: View {
  var inset: CGFloat = 16
  @Environment(\.palette) private var palette

  var body: some View {
    Rectangle()
      .fill(palette.separator)
      .frame(height: 1)
      .padding(.leading, inset)
  }
}

/// The search field of a screen, which opens the search over everything.
struct SearchFieldButton: View {
  let prompt: String
  let action: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    Button {
      Haptics.play(.tap)
      action()
    } label: {
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium))
        Text(prompt).font(.web(17)).lineLimit(1)
        Spacer(minLength: 0)
      }
      .foregroundStyle(palette.slate(500))
      .padding(.horizontal, 12)
      .frame(minHeight: 44)
      .background(palette.fill, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(PressedScale())
    .accessibilityLabel(Text(t("Search")))
  }
}
