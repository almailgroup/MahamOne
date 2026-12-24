import SwiftUI

// The numbers at the top of a page (what is owed, what is late, how many),
// as the iPhone's own apps show them: one white group, a line per number,
// its name at the start and the number at the end.

/// A group of `FigureRow`s.
///
///     FigureGroup {
///       FigureRow(t("Balance due"), value: "KD 174.200")
///       FigureRow(t("Overdue"), value: "KD 12.000", color: palette[.red(600)])
///     }
struct FigureGroup<Content: View>: View {
  private let content: Content

  init(@ViewBuilder content: () -> Content) { self.content = content() }

  var body: some View { GroupedCard { content } }
}

/// One number: its name with a small grey line under it, the number, and a
/// chevron when a tap opens what is behind it.
struct FigureRow: View {
  let label: String
  let value: String
  var hint: String?
  /// The small line in red: part of the number is late.
  var hintDanger = false
  /// The number's colour when it calls for attention.
  var color: Color?
  /// How full something is, from 0 to 1 (a credit limit), as a thin bar under the line.
  var share: Double?
  var shareColor: Color?
  /// A mark on the bar (a target), from 0 to 1.
  var target: Double?
  var action: (() -> Void)?
  @Environment(\.palette) private var palette

  init(
    _ label: String, value: String, hint: String? = nil, hintDanger: Bool = false, color: Color? = nil, share: Double? = nil,
    shareColor: Color? = nil, target: Double? = nil, action: (() -> Void)? = nil
  ) {
    self.label = label
    self.value = value
    self.hint = hint
    self.hintDanger = hintDanger
    self.color = color
    self.share = share
    self.shareColor = shareColor
    self.target = target
    self.action = action
  }

  var body: some View {
    if let action {
      Button {
        Haptics.play(.tap)
        action()
      } label: {
        line
      }
      .buttonStyle(PressedFill(radius: 0, color: .slate(100)))
    } else {
      line.accessibilityElement(children: .combine)
    }
  }

  private var line: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(label)
            .font(.web(16))
            .foregroundStyle(palette.slate(900))
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
          Text(value)
            .font(.web(17, .semibold, tabular: true))
            .foregroundStyle(color ?? palette.slate(900))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .environment(\.layoutDirection, .leftToRight)
            .layoutPriority(1)
        }
        if let hint, !hint.isEmpty {
          Text(hint)
            .font(.web(13))
            .foregroundStyle(hintDanger ? palette[.red(700)] : palette.slate(500))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        if let share {
          bar(share).padding(.top, 5).padding(.bottom, 2)
        }
      }
      if action != nil { RowChevron() }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .frame(minHeight: 48)
    .contentShape(Rectangle())
    .overlay(alignment: .top) { RowSeparator() }
  }

  private func bar(_ share: Double) -> some View {
    GeometryReader { proxy in
      ZStack(alignment: .leading) {
        Capsule().fill(palette.slate(100))
        Capsule()
          .fill(shareColor ?? palette[.emerald(500)])
          .frame(width: proxy.size.width * min(1, max(0, share)))
        if let target {
          Rectangle()
            .fill(palette.slate(700))
            .frame(width: 2)
            .padding(.leading, max(0, proxy.size.width * min(1, max(0, target)) - 2))
        }
      }
    }
    .frame(height: 6)
    .clipShape(Capsule())
    .accessibilityHidden(true)
  }
}
