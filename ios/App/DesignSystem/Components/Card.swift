import SwiftUI

/// A white group on the grey page, as the iPhone's own lists: no border and
/// no shadow, 16pt corners. Its content stacks from the top, full width.
struct Card<Content: View>: View {
  private let content: Content
  @Environment(\.palette) private var palette
  @Environment(\.cardDepth) private var depth

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: NativeMetrics.radius, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      content
    }
    .environment(\.cardDepth, depth.map { $0 + 1 })
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.surface, in: shape)
    .clipShape(shape)
  }
}

extension EnvironmentValues {
  /// How many cards a view is in, on a page (`WebPage` starts at 0); nil
  /// off a page (in a sheet or a dialog).
  @Entry var cardDepth: Int?
}

/// A card's title row, its actions at the end. On a page it stands on the
/// grey, over the white group, as a heading in the iPhone's own lists; in a
/// sheet, or a card inside another, at the top of the card.
struct CardHeader<Actions: View>: View {
  let title: String
  var description: String?
  private let actions: Actions
  @Environment(\.palette) private var palette
  @Environment(\.cardDepth) private var depth

  init(_ title: String, description: String? = nil, @ViewBuilder actions: () -> Actions) {
    self.title = title
    self.description = description
    self.actions = actions()
  }

  var body: some View {
    if depth == 1 {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.web(13, .medium))
            .foregroundStyle(palette.slate(500))
            .accessibilityAddTraits(.isHeader)
          if let description {
            Text(description).font(.web(13)).foregroundStyle(palette.slate(500))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        HStack(spacing: 16) { actions }.environment(\.plainButtons, true).environment(\.selectLook, .chipOnPage)
      }
      .padding(.horizontal, 16)
      .padding(.top, 2)
      .padding(.bottom, 7)
      // The page's grey behind the heading, rounding off the white above and below it.
      .background(palette.grouped, in: HeadingGap(radius: NativeMetrics.radius))
    } else {
      HStack(alignment: .top, spacing: 16) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title).webText(.cardTitle)
          if let description {
            Text(description).font(.web(14)).foregroundStyle(palette.slate(500))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        HStack(spacing: 16) { actions }.environment(\.plainButtons, true).environment(\.selectLook, .chipOnCard)
      }
      .padding(.horizontal, 16)
      .padding(.top, 14)
      .padding(.bottom, 8)
    }
  }
}

/// A heading's strip across a card, with the corners it takes from the white
/// under it (and over it, for a second heading in the same card).
private struct HeadingGap: Shape {
  let radius: CGFloat

  func path(in rect: CGRect) -> Path {
    var path = Path(rect)
    let r = min(radius, rect.width / 2)
    // Each corner: the square at the edge, less the quarter circle of the group.
    func corner(x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat) {
      let k = r * 0.5523
      path.move(to: CGPoint(x: x, y: y))
      path.addLine(to: CGPoint(x: x + dx * r, y: y))
      path.addCurve(
        to: CGPoint(x: x, y: y + dy * r), control1: CGPoint(x: x + dx * (r - k), y: y),
        control2: CGPoint(x: x, y: y + dy * (r - k)))
      path.closeSubpath()
    }
    corner(x: rect.minX, y: rect.maxY, dx: 1, dy: 1)
    corner(x: rect.maxX, y: rect.maxY, dx: -1, dy: 1)
    corner(x: rect.minX, y: rect.minY, dx: 1, dy: -1)
    corner(x: rect.maxX, y: rect.minY, dx: -1, dy: -1)
    return path
  }
}

extension CardHeader where Actions == EmptyView {
  init(_ title: String, description: String? = nil) {
    self.init(title, description: description) { EmptyView() }
  }
}

/// A card's body: 16pt padding.
struct CardBody<Content: View>: View {
  private let content: Content

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) { content }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(16)
  }
}
