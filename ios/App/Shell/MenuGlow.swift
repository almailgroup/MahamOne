import SwiftUI
import UIKit

// The light behind the menu at the bottom: as the app opens, a tab is
// changed or the assistant listens, a glow rises from the edge through warm
// colours to the theme's own, with a wave of small dots in it, and settles.
// It is part of the page's background, under every card and word, and faint.
// At rest it is a still gradient: nothing is drawn again until the next one.

/// When the light last rose, and from where along the bottom.
@MainActor
@Observable
final class MenuGlow {
  struct Rise: Equatable {
    var id = 0
    var at = Date.distantPast
    /// Where along the width it rises from, 0 to 1 from the left.
    var origin = 0.5
    var length = 1.7
    var strength = 1.0
  }

  private(set) var rise = Rise()

  /// The app has opened, or the assistant comes up.
  func rise(from origin: Double = 0.5) { start(origin: origin, length: 1.7, strength: 1) }

  /// A tab was tapped: shorter and softer, under the finger.
  func tap(at origin: Double) { start(origin: origin, length: 1.15, strength: 0.75) }

  private func start(origin: Double, length: Double, strength: Double) {
    rise = Rise(id: rise.id + 1, at: Date(), origin: min(0.9, max(0.1, origin)), length: length, strength: strength)
  }
}

/// The glow itself, at the bottom of what it is laid over; it takes no taps.
struct MenuGlowView: View {
  let rise: MenuGlow.Rise
  /// Not on screen (another tab, a form without the menu): nothing is drawn.
  var shown = true
  @Environment(\.palette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The rise being drawn, and since when.
  @State private var playing: Playing?
  @State private var played = 0
  @State private var settled = false

  static let height: CGFloat = 280

  private struct Playing {
    let since: Date
  }

  var body: some View {
    let tint = GlowTint(palette)
    ZStack(alignment: .bottom) {
      LinearGradient(
        stops: [
          .init(color: tint.color(warmth: 0, opacity: 0), location: 0),
          .init(color: tint.color(warmth: 0, opacity: tint.rest * 0.38), location: 0.55),
          .init(color: tint.color(warmth: 0, opacity: tint.rest), location: 1),
        ], startPoint: .top, endPoint: .bottom
      )
      .frame(height: 170)
      .opacity(settled || reduceMotion ? 1 : 0)
      if let playing, !reduceMotion {
        TimelineView(.animation) { timeline in
          // A frame may be dated a moment before it began.
          let progress = min(1, max(0, timeline.date.timeIntervalSince(playing.since) / rise.length))
          Canvas { context, size in
            GlowDrawing(tint: tint, rise: rise, progress: progress).draw(&context, size: size)
          }
        }
        .frame(height: Self.height)
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: Self.height, alignment: .bottom)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .task(id: shown ? rise.id : -1) {
      playing = nil
      // A page opened after the light rose has it at rest from the start.
      guard shown, rise.id > 0, played != rise.id, Date().timeIntervalSince(rise.at) < 0.5 else {
        if shown { settled = true }
        return
      }
      played = rise.id
      // From now, not from the tap: a page that took a moment to build still sees the whole rise.
      if !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled { playing = Playing(since: Date()) }
      withAnimation(.easeInOut(duration: rise.length * 0.6).delay(rise.length * 0.3)) { settled = true }
      try? await Task.sleep(for: .seconds(rise.length + 0.05))
      if !Task.isCancelled { playing = nil }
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
  @Environment(\.horizontalSizeClass) private var width

  var body: some View {
    palette.grouped
      .overlay(alignment: .bottom) {
        // An iPad has its menu at the top.
        if let glow, width == .compact { MenuGlowView(rise: glow.rise, shown: hasGlow) }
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

  /// How strong the still glow is.
  var rest: Double { dark ? 0.34 : 0.15 }

  func color(warmth: Double, bright: Double? = nil, opacity: Double) -> Color {
    var turned = hue + 0.27 * warmth
    if turned >= 1 { turned -= 1 }
    return Color(hue: turned, saturation: saturation, brightness: bright ?? brightness, opacity: opacity)
  }
}

/// One moment of the rise: the glow, and the dots growing and shrinking in it.
private struct GlowDrawing {
  let tint: GlowTint
  let rise: MenuGlow.Rise
  let progress: Double

  private static let spacing: CGFloat = 7.5
  /// The dots of a row are drawn together by how strong they are.
  private static let steps = 5

  private func smooth(_ from: Double, _ to: Double, _ x: Double) -> Double {
    let t = min(1, max(0, (x - from) / (to - from)))
    return t * t * (3 - 2 * t)
  }

  func draw(_ context: inout GraphicsContext, size: CGSize) {
    guard size.width > 0, size.height > 0 else { return }
    let up = 1 - pow(1 - min(1, progress / 0.55), 3)
    let warmth = 1 - smooth(0.05, 0.62, progress)
    let gone = smooth(0.62, 1, progress)

    let center = CGPoint(x: size.width * rise.origin, y: size.height + 20)
    let light = (tint.dark ? 0.46 : 0.24) * up * (1 - gone) * rise.strength
    // An ellipse as wide as the screen, that ends below the top of the drawing.
    let reach = size.height * 0.98
    let wide = max(1, size.width * 0.95 / reach)
    var glow = context
    glow.translateBy(x: center.x, y: center.y)
    glow.scaleBy(x: wide, y: 1)
    glow.fill(
      Path(CGRect(x: -reach, y: -reach, width: reach * 2, height: reach)),
      with: .radialGradient(
        Gradient(stops: [
          .init(color: tint.color(warmth: warmth, opacity: light), location: 0),
          .init(color: tint.color(warmth: min(1, warmth + 0.1), opacity: light * 0.45), location: 0.45),
          .init(color: tint.color(warmth: warmth, opacity: 0), location: 1),
        ]), center: .zero, startRadius: 0, endRadius: reach))

    let strength = up * (1 - smooth(0.5, 0.98, progress)) * rise.strength
    guard strength > 0.05 else { return }
    let spacing = Self.spacing
    let rows = Int(size.height / spacing)
    let columns = Int(size.width / spacing) + 1
    for row in 0..<rows {
      let y = size.height - CGFloat(row) * spacing
      let height = Double(row) / Double(rows)
      let distance = (height - up * 0.7) / 0.3
      let band = exp(-(distance < 0 ? distance * distance * 0.55 : distance * distance * 2.6))
      let across = band * (1 - smooth(0.7, 1, height)) * strength
      guard across > 0.06 else { continue }
      var paths = [Path](repeating: Path(), count: Self.steps)
      for column in 0...columns {
        let x = CGFloat(column) * spacing + (row % 2 == 0 ? 0 : spacing / 2)
        let aside = Double(x / size.width) - rise.origin
        let left = (aside + 0.2) / 0.17
        let right = (aside - 0.2) / 0.17
        let shape = 0.3 + 0.7 * max(exp(-left * left), exp(-right * right))
        let wave = 0.86 + 0.14 * sin(Double(x) * 0.045 + height * 9 - progress * 11)
        let power = across * shape * wave
        guard power > 0.06 else { continue }
        let side = spacing * 0.62 * CGFloat(min(1, power).squareRoot())
        paths[min(Self.steps - 1, Int(power * Double(Self.steps)))]
          .addEllipse(in: CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side))
      }
      let turned = min(1, max(0, warmth * 1.15 + height * 0.35 - 0.18))
      for (step, path) in paths.enumerated() where !path.isEmpty {
        let power = (Double(step) + 0.5) / Double(Self.steps)
        context.fill(
          path,
          with: .color(
            tint.color(
              warmth: turned, bright: tint.dark ? 1 : min(1, tint.brightness + 0.05),
              opacity: (tint.dark ? 0.6 : 0.42) * min(1, power * 1.5))))
      }
    }
  }
}
