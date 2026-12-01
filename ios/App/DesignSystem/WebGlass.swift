import SwiftUI

/// Liquid Glass (iOS 26) in the web's colours. Buttons and the floating
/// bars are glass; cards, lists, inputs and text keep the web's look.
///
/// Tinted glass shows a little of what is behind it, so on light themes it
/// is tinted one step deeper (the web's own hover shade): white on-primary
/// and white-on-red text then keeps at least 4.5:1 against the glass in
/// every theme. Dark themes keep the solid colour, which the dark page
/// behind only deepens. Pressed, the tint takes the web's active shade.
enum WebGlass {
  /// A primary button's tint: primary-solid (one step deeper on light themes).
  static func primaryTint(_ palette: Palette, pressed: Bool) -> Color {
    if pressed { return palette.color(.primarySolidActive) }
    return palette.isDark ? palette.primarySolid : palette.color(.primarySolidHover)
  }

  /// A danger button's tint: red-solid (one step deeper on light themes).
  static func dangerTint(_ palette: Palette, pressed: Bool) -> Color {
    if palette.isDark {
      return pressed ? palette.color(.redSolidHover) : palette.redSolid
    }
    return pressed ? palette[.red(800)] : palette.color(.redSolidHover)
  }

  /// Drawn over clear glass while it is pressed: a light veil of slate-900
  /// (dark on light themes, light on dark ones), as the web's pressed fills.
  static func pressedVeil(_ palette: Palette) -> Color {
    palette.slate(900).opacity(0.08)
  }

  /// A control's fill when it sits on a glass bar (glass can't sit on glass).
  static func onGlassFill(_ palette: Palette, pressed: Bool) -> Color {
    palette.slate(900).opacity(pressed ? 0.12 : 0.06)
  }

  /// How far past a button's edge its glass is drawn, to be trimmed off
  /// again: Liquid Glass lights and bends its own edge (a bright rim, with a
  /// fainter band inside it), which reads as a border round the button, and
  /// has no switch for it. All of that falls in the part trimmed away, so
  /// what shows is the glass's flat middle, with no line round it.
  static let rim: CGFloat = 8
}

private struct ButtonOnGlassKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  /// Set by a glass bar (`StickyActions`) for the buttons on it: they take
  /// a fill (their own colour, or a light veil), since glass can't sit on
  /// glass and a bar draws its buttons' glass itself, rim and all.
  var webButtonOnGlass: Bool {
    get { self[ButtonOnGlassKey.self] }
    set { self[ButtonOnGlassKey.self] = newValue }
  }
}

/// The shape of a glass button.
enum GlassButtonShape: Sendable {
  case circle
  case capsule
  case rounded(CGFloat)

  var shape: AnyShape {
    switch self {
    case .circle: AnyShape(Circle())
    case .capsule: AnyShape(Capsule())
    case .rounded(let radius): AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
  }

  /// The shape grown all round by `amount`.
  func grown(by amount: CGFloat) -> AnyShape {
    switch self {
    case .circle: AnyShape(Circle().inset(by: -amount))
    case .capsule: AnyShape(Capsule().inset(by: -amount))
    case .rounded(let radius):
      AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous).inset(by: -amount))
    }
  }
}

/// A button's glass with no border of any kind, or nothing (for a button
/// sitting on a glass bar). The glass is drawn well past the button's edge
/// and trimmed back to it, which takes off the rim Liquid Glass draws
/// (`WebGlass.rim`) and the glass's own shadow. Nothing is drawn in their
/// place: no outline, no shadow, only the glass.
struct ButtonGlass: ViewModifier {
  let glass: Glass?
  let shape: GlassButtonShape

  func body(content: Content) -> some View {
    if let glass {
      content
        .glassEffect(glass, in: shape.grown(by: WebGlass.rim))
        .clipShape(shape.shape)
    } else {
      content
    }
  }
}

/// A clear glass button's look for a label that is not a `Button` with a
/// style (a menu's or a picker's trigger): the same borderless glass, with
/// `tint` laid over it when the control is on (a filter in use); on a glass
/// bar, a light fill instead.
private struct GlassButtonLabel: ViewModifier {
  let shape: GlassButtonShape
  let tint: Color?
  @Environment(\.palette) private var palette
  @Environment(\.webButtonOnGlass) private var onGlass

  func body(content: Content) -> some View {
    content
      .background(tint ?? (onGlass ? WebGlass.onGlassFill(palette, pressed: false) : .clear), in: shape.shape)
      .modifier(ButtonGlass(glass: onGlass ? nil : Glass.regular.interactive(), shape: shape))
  }
}

extension View {
  /// Borderless glass in a button's shape, for a menu's or a picker's trigger.
  func glassButtonLabel(_ shape: GlassButtonShape = .rounded(WebRadius.md), tint: Color? = nil) -> some View {
    modifier(GlassButtonLabel(shape: shape, tint: tint))
  }
}

/// `glassButtonLabel()` for a label SwiftUI builds off the main actor (a
/// `PhotosPicker`'s), where the modifier can't be called: the label is
/// drawn in this view's own body instead.
struct GlassLabel<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View { content.glassButtonLabel() }
}

/// Liquid Glass behind a button's own label (icon buttons, a menu's
/// trigger, the language switch): interactive glass, optionally tinted, a
/// veil while pressed. The label sets its own size (at least 44pt).
///
///     Button { … } label: { IconView(.x, size: 20).frame(width: 44, height: 44) }
///       .buttonStyle(.webGlass(.circle))
struct WebGlassButtonStyle: ButtonStyle {
  var shape: GlassButtonShape = .rounded(WebRadius.md)
  var tint: Color?

  func makeBody(configuration: Configuration) -> some View {
    WebGlassButtonBody(configuration: configuration, kind: shape, tint: tint)
  }
}

private struct WebGlassButtonBody: View {
  let configuration: ButtonStyleConfiguration
  let kind: GlassButtonShape
  let tint: Color?
  @Environment(\.palette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.webButtonOnGlass) private var onGlass

  var body: some View {
    let pressed = configuration.isPressed
    let shape = kind.shape
    configuration.label
      .background(veil(pressed), in: shape)
      .contentShape(shape)
      .modifier(ButtonGlass(glass: onGlass ? nil : Glass.regular.tint(tint).interactive(), shape: kind))
      .opacity(isEnabled ? 1 : 0.5)
      .animation(WebMotion.standard, value: pressed)
      .onChange(of: pressed) { _, now in
        if now { Haptics.prepare() }
      }
  }

  private func veil(_ pressed: Bool) -> Color {
    if onGlass { return WebGlass.onGlassFill(palette, pressed: pressed) }
    return pressed ? WebGlass.pressedVeil(palette) : .clear
  }
}

extension ButtonStyle where Self == WebGlassButtonStyle {
  /// Liquid Glass behind the button's own label.
  static func webGlass(_ shape: GlassButtonShape = .rounded(WebRadius.md), tint: Color? = nil) -> WebGlassButtonStyle {
    WebGlassButtonStyle(shape: shape, tint: tint)
  }
}

/// The sign-in and lock screens' buttons, in place of the system's `.glass`
/// and `.glassProminent`: the same capsule of Liquid Glass (tinted with the
/// accent colour when prominent), without the rim the system's draw.
struct CapsuleGlassButtonStyle: ButtonStyle {
  var prominent = false

  func makeBody(configuration: Configuration) -> some View {
    CapsuleGlassButtonBody(configuration: configuration, prominent: prominent)
  }
}

private struct CapsuleGlassButtonBody: View {
  let configuration: ButtonStyleConfiguration
  let prominent: Bool
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    let glass = prominent ? Glass.regular.tint(Color.accentColor) : Glass.regular
    configuration.label
      .foregroundStyle(prominent ? Color.white : Color.accentColor)
      .padding(.horizontal, 20)
      .padding(.vertical, 8)
      .frame(minHeight: 50)
      .contentShape(Capsule())
      .modifier(ButtonGlass(glass: glass.interactive(), shape: .capsule))
      .opacity(isEnabled ? 1 : 0.5)
      .animation(WebMotion.standard, value: configuration.isPressed)
  }
}

extension ButtonStyle where Self == CapsuleGlassButtonStyle {
  /// A capsule of Liquid Glass with no rim (`prominent`: in the accent colour).
  static func capsuleGlass(prominent: Bool = false) -> CapsuleGlassButtonStyle {
    CapsuleGlassButtonStyle(prominent: prominent)
  }
}

/// A 44pt glass button with an icon (close buttons, the theme button),
/// named for VoiceOver.
struct GlassIconButton: View {
  let icon: Icon
  let label: String
  var iconSize: CGFloat = 20
  var color: Token = .slate(500)
  var shape: GlassButtonShape = .circle
  var haptic: Haptic? = .tap
  let action: () -> Void
  @Environment(\.palette) private var palette

  init(
    _ icon: Icon, label: String, iconSize: CGFloat = 20, color: Token = .slate(500),
    shape: GlassButtonShape = .circle, haptic: Haptic? = .tap, action: @escaping () -> Void
  ) {
    self.icon = icon
    self.label = label
    self.iconSize = iconSize
    self.color = color
    self.shape = shape
    self.haptic = haptic
    self.action = action
  }

  var body: some View {
    Button {
      if let haptic { Haptics.play(haptic) }
      action()
    } label: {
      IconView(icon, size: iconSize)
        .foregroundStyle(palette.color(color))
        .frame(width: 44, height: 44)
    }
    .buttonStyle(.webGlass(shape))
    .accessibilityLabel(Text(label))
  }
}
