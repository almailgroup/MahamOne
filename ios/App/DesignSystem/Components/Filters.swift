import SwiftUI

// What narrows a list or a report: small round menus beside one another
// ("All categories ⌄"), as the iPhone's own apps have them, tinted while
// they leave something out.

/// How a `Select` looks where it stands.
enum SelectLook: Sendable {
  /// A form's field, as wide as the form.
  case field
  /// A small round menu on the grey page (white).
  case chipOnPage
  /// A small round menu in a white group (grey).
  case chipOnCard
}

extension EnvironmentValues {
  @Entry var selectLook = SelectLook.field
}

/// A filter as wide as its words: it shares a line with the filters beside it.
struct HugsLineKey: LayoutValueKey {
  static let defaultValue = false
}

/// The controls over a list: each on its own line, but the small filters
/// next to one another share one (and go on to a second when it is full).
struct FilterStack: Layout {
  var spacing: CGFloat = 12
  var chipSpacing: CGFloat = 8

  /// The lines as last arranged, and for which width: the controls are measured once, not again
  /// to be placed. SwiftUI starts it afresh when the controls change.
  struct Cache {
    var width: CGFloat?
    var lines: [Line] = []
  }

  func makeCache(subviews: Subviews) -> Cache { Cache() }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
    let asked = proposal.width ?? .infinity
    let width = asked.isFinite ? asked : subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
    let lines = arranged(width: width, subviews: subviews, cache: &cache)
    return CGSize(width: width, height: lines.last.map { $0.y + $0.height } ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
    for line in arranged(width: bounds.width, subviews: subviews, cache: &cache) {
      var x = bounds.minX
      for (index, size) in line.items {
        subviews[index].place(
          at: CGPoint(x: x, y: bounds.minY + line.y + (line.height - size.height) / 2),
          proposal: ProposedViewSize(size))
        x += size.width + chipSpacing
      }
    }
  }

  struct Line {
    var items: [(index: Int, size: CGSize)] = []
    var y: CGFloat = 0
    var width: CGFloat = 0
    var height: CGFloat = 0
    var chips = false
  }

  private func arranged(width: CGFloat, subviews: Subviews, cache: inout Cache) -> [Line] {
    if cache.width == width { return cache.lines }
    cache.lines = arrange(width: width, subviews: subviews)
    cache.width = width
    return cache.lines
  }

  private func arrange(width: CGFloat, subviews: Subviews) -> [Line] {
    var lines: [Line] = []
    for index in subviews.indices {
      let chip = subviews[index][HugsLineKey.self]
      var size = subviews[index].sizeThatFits(chip ? .unspecified : ProposedViewSize(width: width, height: nil))
      size.width = min(size.width, width)
      // Something with nothing to show takes no line.
      if size.height == 0 {
        if lines.isEmpty { lines.append(Line()) }
        continue
      }
      if chip, let last = lines.last, last.chips, last.width + chipSpacing + size.width <= width {
        lines[lines.count - 1].items.append((index, size))
        lines[lines.count - 1].width += chipSpacing + size.width
        lines[lines.count - 1].height = max(last.height, size.height)
      } else if let last = lines.last, last.items.isEmpty {
        lines[lines.count - 1] = Line(items: [(index, size)], width: size.width, height: size.height, chips: chip)
      } else {
        let y = lines.last.map { $0.y + $0.height + (chip && $0.chips ? chipSpacing : spacing) } ?? 0
        lines.append(Line(items: [(index, size)], y: y, width: size.width, height: size.height, chips: chip))
      }
    }
    return lines
  }
}

/// The face of a small round menu: what is chosen, tinted when it is not the first choice (everything).
struct FilterChipLabel: View {
  let text: String
  let narrowed: Bool
  let look: SelectLook
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 5) {
      Text(text).lineLimit(1).truncationMode(.tail)
      Image(systemName: "chevron.down")
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(narrowed ? palette.primary(600) : palette.slate(400))
        .accessibilityHidden(true)
    }
    .font(.web(15, .medium))
    .foregroundStyle(narrowed ? palette.primary(700) : palette.slate(700))
    .padding(.horizontal, 14)
    .frame(minHeight: 36)
    .background(narrowed ? palette.primary(50) : look == .chipOnCard ? palette.fill : palette.surface, in: Capsule())
    // 44pt to touch.
    .padding(.vertical, 4)
    .contentShape(Rectangle())
  }
}

/// A filter that is on or off ("Documents expiring"): as round as the menus
/// beside it, tinted while it is on.
struct FilterToggle: View {
  let title: String
  @Binding var isOn: Bool
  @Environment(\.palette) private var palette

  init(_ title: String, isOn: Binding<Bool>) {
    self.title = title
    _isOn = isOn
  }

  var body: some View {
    Button {
      Haptics.play(.selection)
      isOn.toggle()
    } label: {
      HStack(spacing: 5) {
        if isOn {
          Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
        }
        Text(title).lineLimit(1)
      }
      .font(.web(15, .medium))
      .foregroundStyle(isOn ? palette.primary(700) : palette.slate(700))
      .padding(.horizontal, 14)
      .frame(minHeight: 36)
      .background(isOn ? palette.primary(50) : palette.surface, in: Capsule())
      // 44pt to touch.
      .padding(.vertical, 4)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isOn ? .isSelected : [])
    .layoutValue(key: HugsLineKey.self, value: true)
  }
}
