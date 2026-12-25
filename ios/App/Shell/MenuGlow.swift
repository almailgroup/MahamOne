import Combine
import SwiftUI
import UIKit

// The light behind the menu at the bottom, and behind the assistant's chat:
// two soft glows that drift from side to side and breathe, turning between
// the theme's colour and its warm side, with a wave of small dots in them.
// It plays on and on, without a seam, and is faint: it is part of the page's
// background, under every card and word. The iPhone's own animations play it
// (`GlowLayers`), so the app does no work for it while it moves. A tab tapped draws it under the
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
        GlowLayers(tint: tint, rise: rise, still: scenePhase == .background || paused)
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

/// The light that plays: layers whose movements are handed to the iPhone once and repeat there.
private struct GlowLayers: UIViewRepresentable {
  let tint: GlowTint
  let rise: MenuGlow.Rise
  let still: Bool

  func makeUIView(context: Context) -> GlowLayersView { GlowLayersView() }

  func updateUIView(_ view: GlowLayersView, context: Context) { view.show(tint: tint, rise: rise, still: still) }
}

/// Two soft lights that drift, breathe and turn in colour, and a field of small dots seen only where
/// they shine. Each movement goes there and back at its own slow pace, counted from the iPhone's
/// clock: a page opened over another goes on where the light of the last one was.
private final class GlowLayersView: UIView {
  private struct Light {
    let glow = CAGradientLayer()
    /// The same light in the dots' mask.
    let window = CAGradientLayer()
    let width: CGFloat
    let reach: CGFloat
    let strength: Double
    let drift: CGFloat
  }

  private let lights = [
    Light(width: 0.95, reach: 0.98, strength: 0.24, drift: 0.17),
    Light(width: 0.7, reach: 0.8, strength: 0.15, drift: -0.11),
  ]
  /// The lights together, and the dots: what swells when a tab is tapped.
  private let stage = CALayer()
  private let dots = CALayer()
  private let twinkle = CALayer()
  private let mask = CALayer()

  private var tint: GlowTint?
  private var rise = MenuGlow.Rise()
  private var still = false
  private var laidOut = CGSize.zero
  private var drawing: Task<Void, Never>?

  /// What the light is at rest, so that it can swell.
  private static let rest: Float = 0.62
  private static let pace = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)

  init() {
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    clipsToBounds = true
    layer.addSublayer(stage)
    stage.opacity = Self.rest
    for light in lights {
      for part in [light.glow, light.window] {
        part.type = .radial
        part.startPoint = CGPoint(x: 0.5, y: 0.5)
        part.endPoint = CGPoint(x: 1, y: 1)
      }
      light.window.colors = [1, 0.5, 0].map { UIColor(white: 0, alpha: $0).cgColor }
      stage.addSublayer(light.glow)
      mask.addSublayer(light.window)
    }
    mask.backgroundColor = UIColor(white: 0, alpha: 0.28).cgColor
    dots.mask = mask
    dots.addSublayer(twinkle)
    stage.addSublayer(dots)
    // A movement can be dropped while the app is away: they all start again as it comes back.
    NotificationCenter.default.addObserver(
      self, selector: #selector(back), name: UIApplication.willEnterForegroundNotification, object: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Made in code only") }

  func show(tint: GlowTint, rise: MenuGlow.Rise, still: Bool) {
    let moved = rise != self.rise
    let drawn = tint != self.tint
    let stopped = still != self.still
    self.rise = rise
    self.tint = tint
    self.still = still
    if drawn { laidOut = .zero }
    if laidOut == .zero {
      setNeedsLayout()
    } else if stopped {
      if still { freeze() } else { play() }
    } else if moved, !still {
      gather()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let tint, bounds.width > 0, bounds.height > 0, laidOut != bounds.size else { return }
    laidOut = bounds.size
    quietly {
      stage.frame = bounds
      dots.frame = bounds
      twinkle.frame = bounds
      mask.frame = bounds
      for light in lights {
        let reach = bounds.height * light.reach
        let size = CGSize(width: bounds.width * light.width * 2, height: reach * 2)
        light.glow.bounds = CGRect(origin: .zero, size: size)
        light.window.bounds = CGRect(origin: .zero, size: CGSize(width: size.width * 0.6, height: size.height * 1.2))
        light.glow.colors = Self.colors(tint, warmth: 0.1, strength: light.strength)
      }
      place()
    }
    drawDots(tint)
    play()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil, laidOut != .zero { play() }
  }

  @objc private func back() {
    if window != nil, laidOut != .zero { play() }
  }

  // MARK: Movement

  private func play() {
    guard !still, let tint else {
      freeze()
      return
    }
    stage.speed = 1
    stage.timeOffset = 0
    let width = bounds.width
    quietly {
      for light in lights {
        for part in [light.glow, light.window] {
          swing(part, "transform.translation.x", from: -light.drift * width, to: light.drift * width, seconds: 6.5)
        }
        swing(light.window, "transform.translation.y", from: 18, to: -14, seconds: 3.7)
        swing(light.glow, "opacity", from: 0.7, to: 1, seconds: 3.7)
        swing(
          light.glow, "colors", from: Self.colors(tint, warmth: 0, strength: light.strength),
          to: Self.colors(tint, warmth: 0.9, strength: light.strength), seconds: light.drift > 0 ? 7.3 : 8.9)
      }
      // The dots grow and shrink in turn: one drawing of them fades into the other.
      swing(twinkle, "opacity", from: 0, to: 1, seconds: 2.3)
    }
    gather()
  }

  /// There and back, for ever, in step with the iPhone's clock.
  private func swing(_ layer: CALayer, _ key: String, from: Any, to: Any, seconds: Double) {
    let swing = CABasicAnimation(keyPath: key)
    swing.fromValue = from
    swing.toValue = to
    swing.duration = seconds
    swing.autoreverses = true
    swing.repeatCount = .infinity
    swing.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    swing.preferredFrameRateRange = Self.pace
    swing.isRemovedOnCompletion = false
    let now = layer.convertTime(CACurrentMediaTime(), from: nil)
    swing.beginTime = now - now.truncatingRemainder(dividingBy: seconds * 2)
    layer.add(swing, forKey: key)
  }

  /// To where the light was called, with a swell that comes quickly and goes slowly.
  private func gather() {
    let since = max(0, Date().timeIntervalSince(rise.at))
    quietly {
      place()
      for (index, light) in lights.enumerated() {
        let place = index == 0 ? rise.origin : 1 - rise.origin
        let before = index == 0 ? rise.before : 1 - rise.before
        for part in [light.glow, light.window] {
          part.removeAnimation(forKey: "gather")
          guard since < 0.9, before != place else { continue }
          let move = CABasicAnimation(keyPath: "position.x")
          move.fromValue = bounds.width * before
          move.toValue = bounds.width * place
          move.duration = 0.9
          move.beginTime = part.convertTime(CACurrentMediaTime(), from: nil) - since
          move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
          part.add(move, forKey: "gather")
        }
      }
      guard since < 3 else { return }
      let swell = CAKeyframeAnimation(keyPath: "opacity")
      let top = min(1, Self.rest * Float(1 + 0.6 * rise.strength))
      swell.values = [Self.rest, top, Self.rest]
      swell.keyTimes = [0, 0.12, 1]
      swell.duration = 3
      swell.beginTime = stage.convertTime(CACurrentMediaTime(), from: nil) - since
      swell.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
      stage.add(swell, forKey: "swell")
    }
  }

  /// Where the lights stand, just under the bottom edge.
  private func place() {
    for (index, light) in lights.enumerated() {
      let x = bounds.width * (index == 0 ? rise.origin : 1 - rise.origin)
      for part in [light.glow, light.window] { part.position = CGPoint(x: x, y: bounds.height + 20) }
    }
  }

  /// Covered, or the app is away: the light stays as it is.
  private func freeze() {
    guard stage.speed != 0 else { return }
    let now = stage.convertTime(CACurrentMediaTime(), from: nil)
    stage.speed = 0
    stage.timeOffset = now
  }

  private func quietly(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
  }

  // MARK: Drawing

  /// Made up for the light being `rest` strong when nothing is tapped.
  private static func colors(_ tint: GlowTint, warmth: Double, strength: Double) -> [CGColor] {
    let full = strength * (tint.dark ? 1 : 0.55) / Double(rest)
    return [(warmth, full), (min(1, warmth + 0.1), full * 0.45), (warmth, 0)].map {
      UIColor(tint.color(warmth: $0.0, opacity: $0.1)).cgColor
    }
  }

  /// The dots, drawn once for a screen and a theme, away from the main thread.
  private func drawDots(_ tint: GlowTint) {
    let field = GlowDots(tint: tint, size: bounds.size, scale: traitCollection.displayScale)
    drawing?.cancel()
    if let ready = GlowDots.drawn, ready.field == field {
      show(ready.images)
      return
    }
    drawing = Task { [weak self] in
      let images = await Task.detached(priority: .utility) { () -> [UIImage] in
        let first = field.image(turned: 0)
        return [first, field.image(turned: .pi)]
      }.value
      GlowDots.drawn = (field, images)
      if !Task.isCancelled { self?.show(images) }
    }
  }

  private func show(_ images: [UIImage]) {
    quietly {
      dots.contents = images[0].cgImage
      twinkle.contents = images[1].cgImage
    }
  }
}

/// The field of dots: rows of small dots, largest a little above the bottom edge and gone further up.
private struct GlowDots: Equatable, Sendable {
  let tint: GlowTint
  let size: CGSize
  let scale: CGFloat

  /// The last field drawn: every page shows the same one.
  @MainActor static var drawn: (field: GlowDots, images: [UIImage])?

  private static let spacing: CGFloat = 7.5

  func image(turned phase: Double) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = max(1, scale)
    format.opaque = false
    return UIGraphicsImageRenderer(size: size, format: format).image { drawing in
      let context = drawing.cgContext
      let spacing = Self.spacing
      let rows = Int(size.height / spacing)
      let columns = Int(size.width / spacing) + 1
      guard rows > 0 else { return }
      for row in 0..<rows {
        let y = size.height - CGFloat(row) * spacing
        let height = Double(row) / Double(rows)
        let distance = (height - 0.23) / 0.3
        let band = exp(-(distance < 0 ? distance * distance * 0.55 : distance * distance * 2.6))
        guard band > 0.06 else { continue }
        for column in 0...columns {
          let x = CGFloat(column) * spacing + (row % 2 == 0 ? 0 : spacing / 2)
          let dot = band * (0.75 + 0.25 * sin(Double(x) * 0.045 + height * 9 + phase))
          let side = spacing * 0.62 * CGFloat(dot.squareRoot())
          let colour = tint.color(
            warmth: min(1, 0.35 + height * 0.35), bright: tint.dark ? 1 : min(1, tint.brightness + 0.05),
            opacity: min(1, (tint.dark ? 0.32 : 0.22) * dot * 1.5 / 0.62))
          context.setFillColor(UIColor(colour).cgColor)
          context.fillEllipse(in: CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side))
        }
      }
    }
  }
}
