import Combine
import SwiftUI
import UIKit

// The light behind the menu at the bottom, and behind the assistant's chat:
// two soft glows that drift from side to side and breathe, turning between
// the theme's colour and its warm side, with a wave of small dots in them.
// It plays on and on, without a seam, and is faint: it is part of the page's
// background, under every card and word. A tab tapped draws it under the
// finger and lets it swell for a moment. With Reduce Motion or Low Power
// Mode, and while the app is not in front, it is a still gradient.

/// Where the light gathers, and when it was last drawn there.
@MainActor
@Observable
final class MenuGlow {
  struct Rise: Equatable {
    var id = 0
    var at = Date.distantPast
    /// Where along the width it gathers, 0 to 1 from the left, and where it was before.
    var origin = 0.5
    var before = 0.5
    /// How much it swells as it comes.
    var strength = 1.0
  }

  private(set) var rise = Rise()

  /// The app has opened, or is back after a while.
  func rise(from origin: Double = 0.5) { start(origin: origin, strength: 1) }

  /// A tab was tapped: softer, under the finger.
  func tap(at origin: Double) { start(origin: origin, strength: 0.7) }

  private func start(origin: Double, strength: Double) {
    rise = Rise(
      id: rise.id + 1, at: Date(), origin: min(0.9, max(0.1, origin)), before: rise.origin, strength: strength)
  }
}

/// The glow itself, at the bottom of what it is laid over; it takes no taps.
struct MenuGlowView: View {
  var rise = MenuGlow.Rise()
  /// Not on screen (another tab, a form without the menu): nothing is drawn.
  var shown = true
  /// Covered by something over it (the assistant's panel): it keeps the frame it has and draws no more.
  var paused = false
  @Environment(\.palette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase
  @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

  static let height: CGFloat = 280

  var body: some View {
    let tint = GlowTint(palette)
    let plays = shown && !reduceMotion && !lowPower
    ZStack(alignment: .bottom) {
      if shown {
        LinearGradient(
          stops: [
            .init(color: tint.color(warmth: 0, opacity: 0), location: 0),
            .init(color: tint.color(warmth: 0, opacity: tint.still * 0.38), location: 0.55),
            .init(color: tint.color(warmth: 0, opacity: tint.still), location: 1),
          ], startPoint: .top, endPoint: .bottom
        )
        .frame(height: 170)
      }
      if plays {
        // Thirty times a second is smooth for something this slow, and half the work.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: scenePhase != .active || paused)) { timeline in
          let now = timeline.date
          Canvas { context, size in
            GlowDrawing(tint: tint, rise: rise, now: now).draw(&context, size: size)
          }
        }
        .frame(height: Self.height)
        .transition(.opacity)
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: Self.height, alignment: .bottom)
    .animation(.easeInOut(duration: 0.6), value: plays)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .onReceive(
      NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)
    ) { _ in
      lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    }
  }
}

extension EnvironmentValues {
  /// This page is the one on screen, with the menu under it: its background has the light.
  @Entry var hasMenuGlow = false
}

/// A page's background: grey, and the light at the bottom of the page on screen.
struct PageBackdrop: View {
  @Environment(\.palette) private var palette
  @Environment(\.hasMenuGlow) private var hasGlow
  @Environment(MenuGlow.self) private var glow: MenuGlow?
  @Environment(AppModel.self) private var model: AppModel?
  @Environment(\.horizontalSizeClass) private var width

  var body: some View {
    palette.grouped
      .overlay(alignment: .bottom) {
        // An iPad has its menu at the top. The assistant's panel covers the light and has its own.
        if let glow, width == .compact {
          MenuGlowView(rise: glow.rise, shown: hasGlow, paused: model?.ai.isOpen == true)
        }
      }
      .ignoresSafeArea()
  }
}

/// The theme's colour as the glow uses it: its own at rest, turned towards the warm side as it rises.
struct GlowTint: Equatable {
  var hue = 0.675
  var saturation = 0.7
  var brightness = 0.95
  var dark = false

  init(_ palette: Palette) {
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    dark = palette.isDark
    // A theme in greys keeps the glow blue.
    if UIColor(palette.primary(500)).getHue(&h, saturation: &s, brightness: &b, alpha: &a), s > 0.2 {
      hue = Double(h)
      saturation = min(1, max(0.45, Double(s)))
      brightness = min(1, max(0.6, Double(b)))
    }
  }

  /// How strong a still glow is: behind listening, and the fainter one under the light that plays on.
  var rest: Double { dark ? 0.34 : 0.15 }
  var still: Double { dark ? 0.2 : 0.09 }

  func color(warmth: Double, bright: Double? = nil, opacity: Double) -> Color {
    var turned = hue + 0.27 * warmth
    if turned >= 1 { turned -= 1 }
    return Color(hue: turned, saturation: saturation, brightness: bright ?? brightness, opacity: opacity)
  }
}

/// One moment of the light: the two glows, and the dots growing and shrinking in them. Everything
/// moves by the clock alone, each part at its own slow pace, so it never begins again.
private struct GlowDrawing {
  let tint: GlowTint
  let rise: MenuGlow.Rise
  let now: Date

  private static let spacing: CGFloat = 7.5
  /// The dots of a row are drawn together by how strong they are.
  private static let steps = 5

  private func smooth(_ from: Double, _ to: Double, _ x: Double) -> Double {
    let t = min(1, max(0, (x - from) / (to - from)))
    return t * t * (3 - 2 * t)
  }

  func draw(_ context: inout GraphicsContext, size: CGSize) {
    guard size.width > 0, size.height > 0 else { return }
    let time = now.timeIntervalSinceReferenceDate
    let breath = 0.5 + 0.5 * sin(time * 2 * .pi / 7)
    let drift = 0.2 * sin(time * 2 * .pi / 11)
    let warmth = 0.5 + 0.5 * sin(time * 2 * .pi / 13 + 1)

    // Drawn to where it was called, with a swell that comes quickly and goes slowly.
    let since = max(0, now.timeIntervalSince(rise.at))
    let origin = rise.before + (rise.origin - rise.before) * smooth(0, 0.9, since)
    let swell = 1 + 0.6 * rise.strength * smooth(0, 0.3, since) * exp(-since / 1.1)

    let first = min(0.92, max(0.08, origin + drift))
    let second = min(0.92, max(0.08, 1 - origin - drift * 0.6))
    let power = (0.72 + 0.28 * breath) * swell
    light(
      &context, size, at: first, warmth: warmth * 0.9, opacity: (tint.dark ? 0.24 : 0.13) * power, reach: 0.98,
      width: 0.95)
    light(
      &context, size, at: second, warmth: (1 - warmth) * 0.9, opacity: (tint.dark ? 0.15 : 0.085) * power,
      reach: 0.8, width: 0.7)

    // The wave of dots stands higher as the light breathes in.
    let level = 0.16 + 0.14 * breath
    let strength = min(1.3, swell)
    let spacing = Self.spacing
    let rows = Int(size.height / spacing)
    let columns = Int(size.width / spacing) + 1
    guard rows > 0 else { return }
    for row in 0..<rows {
      let y = size.height - CGFloat(row) * spacing
      let height = Double(row) / Double(rows)
      let distance = (height - level) / 0.3
      let band = exp(-(distance < 0 ? distance * distance * 0.55 : distance * distance * 2.6))
      let across = band * (1 - smooth(0.7, 1, height)) * strength
      guard across > 0.06 else { continue }
      var paths = [Path](repeating: Path(), count: Self.steps)
      for column in 0...columns {
        let x = CGFloat(column) * spacing + (row % 2 == 0 ? 0 : spacing / 2)
        let place = Double(x / size.width)
        let left = (place - first) / 0.17
        let right = (place - second) / 0.17
        let shape = 0.3 + 0.7 * max(exp(-left * left), exp(-right * right))
        let wave = 0.8 + 0.2 * sin(Double(x) * 0.045 + height * 9 - time * 1.4)
        let dot = across * shape * wave
        guard dot > 0.06 else { continue }
        let side = spacing * 0.62 * CGFloat(min(1, dot).squareRoot())
        paths[min(Self.steps - 1, Int(dot * Double(Self.steps)))]
          .addEllipse(in: CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side))
      }
      let turned = min(1, max(0, warmth * 0.9 + height * 0.35 - 0.1))
      for (step, path) in paths.enumerated() where !path.isEmpty {
        let dot = (Double(step) + 0.5) / Double(Self.steps)
        context.fill(
          path,
          with: .color(
            tint.color(
              warmth: turned, bright: tint.dark ? 1 : min(1, tint.brightness + 0.05),
              opacity: (tint.dark ? 0.32 : 0.22) * min(1, dot * 1.5))))
      }
    }
  }

  /// One glow: half an ellipse standing on the bottom edge, `width` of the screen wide.
  private func light(
    _ context: inout GraphicsContext, _ size: CGSize, at place: Double, warmth: Double, opacity: Double,
    reach: Double, width: Double
  ) {
    let reach = size.height * reach
    var glow = context
    glow.translateBy(x: size.width * place, y: size.height + 20)
    glow.scaleBy(x: max(1, size.width * width / reach), y: 1)
    glow.fill(
      Path(CGRect(x: -reach, y: -reach, width: reach * 2, height: reach)),
      with: .radialGradient(
        Gradient(stops: [
          .init(color: tint.color(warmth: warmth, opacity: opacity), location: 0),
          .init(color: tint.color(warmth: min(1, warmth + 0.1), opacity: opacity * 0.45), location: 0.45),
          .init(color: tint.color(warmth: warmth, opacity: 0), location: 1),
        ]), center: .zero, startRadius: 0, endRadius: reach))
  }
}
