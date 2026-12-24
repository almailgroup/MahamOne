import SwiftUI

/// The weights the app uses (400, 500, 600, 700).
enum FontWeight: Hashable, Sendable {
  case regular, medium, semibold, bold

  var system: Font.Weight {
    switch self {
    case .regular: .regular
    case .medium: .medium
    case .semibold: .semibold
    case .bold: .bold
    }
  }
}

/// The iPhone's own type (San Francisco, and its Arabic), as the rest of the
/// phone. Sizes were written as the website's; the small ones are shown one
/// step larger, which are the iPhone's own (13, 15, 17). Amounts use figures
/// of one width (`tabular: true`), so they line up.
enum WebFont {
  static func font(_ size: CGFloat, _ weight: FontWeight = .regular, tabular: Bool = false) -> Font {
    let font = Font.system(size: native(size), weight: weight.system)
    return tabular ? font.monospacedDigit() : font
  }

  /// The website's 12, 14 and 16 are the iPhone's 13, 15 and 17.
  static func native(_ size: CGFloat) -> CGFloat {
    switch size {
    case 12: 13
    case 14: 15
    case 16: 17
    case 24: 28
    default: size
    }
  }
}

extension Font {
  /// The app's font at a size and weight: `.font(.web(14, .medium))`.
  static func web(_ size: CGFloat, _ weight: FontWeight = .regular, tabular: Bool = false) -> Font {
    WebFont.font(size, weight, tabular: tabular)
  }
}

/// The text styles of `mobile-design.md`, with the web's line heights.
enum WebTextStyle: Sendable {
  /// 28, 600, slate-900.
  case pageTitle
  /// Card, dialog and sheet titles: 16/24, 600, slate-900.
  case cardTitle
  /// Home section titles: 14/20, 600, slate-500.
  case sectionTitle
  /// Body and table text: 14/20.
  case body
  /// A phone list row's title: 16, 500, slate-900.
  case listTitle
  /// 12/16, slate-500.
  case meta
  /// 12, 500, uppercase, +0.025em, slate-500.
  case tableHeader
  /// Badges and tab labels: 12, 500.
  case badge

  var size: CGFloat {
    switch self {
    case .pageTitle: 24
    case .cardTitle, .listTitle: 16
    case .sectionTitle, .body: 14
    case .meta, .tableHeader, .badge: 12
    }
  }

  var lineHeight: CGFloat {
    switch self {
    case .pageTitle: 32
    case .cardTitle, .listTitle: 24
    case .sectionTitle, .body: 20
    case .meta, .tableHeader, .badge: 16
    }
  }

  var weight: FontWeight {
    switch self {
    case .pageTitle, .cardTitle, .sectionTitle: .semibold
    case .listTitle, .tableHeader, .badge: .medium
    case .body, .meta: .regular
    }
  }

  /// Letter spacing in em; normal in Arabic, where it breaks the joins.
  var tracking: CGFloat {
    switch self {
    case .pageTitle: -0.025
    case .tableHeader: 0.025
    default: 0
    }
  }

  var color: Token? {
    switch self {
    case .pageTitle, .cardTitle, .listTitle: .slate(900)
    case .sectionTitle, .meta, .tableHeader: .slate(500)
    case .body, .badge: nil
    }
  }
}

private struct WebTextModifier: ViewModifier {
  let style: WebTextStyle
  @Environment(\.palette) private var palette
  @Environment(\.layoutDirection) private var direction

  func body(content: Content) -> some View {
    // The font's own line is about 1.2 of its size; the rest of the line
    // height goes above and below the text.
    let extra = max(0, style.lineHeight - WebFont.native(style.size) * 1.2)
    let styled =
      content
      .font(.web(style.size, style.weight))
      .tracking(direction == .rightToLeft ? 0 : style.tracking * style.size)
      .lineSpacing(extra)
      .padding(.vertical, extra / 2)
      .textCase(style == .tableHeader ? .uppercase : nil)
    if let color = style.color {
      styled.foregroundStyle(palette.color(color))
    } else {
      styled
    }
  }
}

extension View {
  /// One of the web's text styles: font, line height, tracking and colour.
  func webText(_ style: WebTextStyle) -> some View {
    modifier(WebTextModifier(style: style))
  }
}
