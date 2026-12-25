import Combine
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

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

/// The light holds still from a touch, or a page being opened, until a moment after: under the
/// menu's glass each of its frames has the glass drawn again, and that took from the page opening.
@MainActor
enum GlowPause {
  static let rest = 1.2
  static let began = Notification.Name("MahamGlowPause")
  private static var until = 0.0

  static func hold() {
    until = CACurrentMediaTime() + rest
    NotificationCenter.default.post(name: began, object: nil)
  }

  /// Returns once nothing has been touched or opened for that long.
  static func over() async {
    while !Task.isCancelled {
      let left = until - CACurrentMediaTime()
      guard left > 0 else { return }
      try? await Task.sleep(for: .seconds(left))
    }
  }

  /// Every touch in `window` holds the light; the touch itself goes on as if this were not there.
  static func watch(_ window: UIWindow) {
    guard window.gestureRecognizers?.contains(where: { $0 is Touches }) != true else { return }
    let touches = Touches(target: nil, action: nil)
    touches.cancelsTouchesInView = false
    touches.delaysTouchesBegan = false
    touches.delaysTouchesEnded = false
    window.addGestureRecognizer(touches)
  }

  private final class Touches: UIGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
      GlowPause.hold()
      state = .failed
    }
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
  /// The page has come in: the light starts to play only then, so it never takes from a page opening.
  @State private var ready = false

  static let height: CGFloat = 280

  /// `-MahamGlow 0`: the speed test without the light that plays.
  private static var off: Bool {
    #if DEBUG
      return PreviewMode.isOn && UserDefaults.standard.string(forKey: "MahamGlow") == "0"
    #else
      return false
    #endif
  }

  var body: some View {
    let tint = GlowTint(palette)
    let plays = shown && ready && !reduceMotion && !lowPower && !Self.off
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
    .task(id: shown) {
      ready = false
      guard shown else { return }
      try? await Task.sleep(for: .milliseconds(450))
      await GlowPause.over()
      if !Task.isCancelled { ready = true }
    }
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

/// The light that plays: pictures whose movements are handed to the iPhone once and repeat there.
private struct GlowLayers: UIViewRepresentable {
  let tint: GlowTint
  let rise: MenuGlow.Rise
  let still: Bool

  func makeUIView(context: Context) -> GlowLayersView { GlowLayersView() }

  func updateUIView(_ view: GlowLayersView, context: Context) { view.show(tint: tint, rise: rise, still: still) }
}

/// Two soft lights that drift, breathe and turn in colour, the first with a field of small dots in
/// it. All of it is drawn once, as pictures that are then only moved and faded (no mask, no gradient
/// worked out again): the menu's glass over it is work enough. Each movement goes there and back at
/// its own slow pace, counted from the iPhone's clock: a page opened over another goes on where the
/// light of the last one was.
private final class GlowLayersView: UIView {
  /// Everything: what swells when a tab is tapped.
  private let stage = CALayer()
  private let first = CALayer()
  private let second = CALayer()
  private let cool = CALayer()
  private let warm = CALayer()
  private let dots = CALayer()
  private let twinkle = CALayer()

  private var tint: GlowTint?
  private var rise = MenuGlow.Rise()
  private var still = false
  /// Something was just touched or opened (`GlowPause`).
  private var held = false
  private var laidOut = CGSize.zero
  private var drawing: Task<Void, Never>?

  /// What the light is at rest, so that it can swell.
  nonisolated fileprivate static let rest = 0.62
  private static let pace = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)

  init() {
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    clipsToBounds = true
    layer.addSublayer(stage)
    stage.opacity = Float(Self.rest)
    for light in [second, first] {
      light.anchorPoint = CGPoint(x: 0.5, y: 1)
      stage.addSublayer(light)
    }
    for part in [cool, warm, dots, twinkle] {
      part.anchorPoint = CGPoint(x: 0.5, y: 1)
      first.addSublayer(part)
    }
    // Each picture is faded by itself, not all of them put together first.
    for layer in [stage, first, second] { layer.allowsGroupOpacity = false }
    // A movement can be dropped while the app is away: they all start again as it comes back.
    NotificationCenter.default.addObserver(
      self, selector: #selector(back), name: UIApplication.willEnterForegroundNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(hold), name: GlowPause.began, object: nil)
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
    let art = GlowArt(tint: tint, size: bounds.size, scale: traitCollection.displayScale)
    quietly {
      stage.frame = bounds
      let middle = CGPoint(x: art.wide / 2, y: bounds.height)
      first.bounds = CGRect(x: 0, y: 0, width: art.wide, height: bounds.height)
      for part in [cool, warm, dots, twinkle] {
        part.bounds = first.bounds
        part.position = middle
      }
      second.bounds = first.bounds
      place()
    }
    draw(art)
    play()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if let window { GlowPause.watch(window) }
    if window != nil, laidOut != .zero { play() }
  }

  @objc private func back() {
    if window != nil, laidOut != .zero { play() }
  }

  @objc private func hold() {
    NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(wake), object: nil)
    guard window != nil else { return }
    held = true
    freeze()
    // Not while a list is being scrolled: this waits for that to end.
    perform(#selector(wake), with: nil, afterDelay: GlowPause.rest)
  }

  @objc private func wake() {
    held = false
    guard !still, window != nil, laidOut != .zero else { return }
    if first.animation(forKey: "opacity") != nil { resume() } else { play() }
  }

  // MARK: Movement

  private func play() {
    guard !still, !held else {
      freeze()
      return
    }
    let width = bounds.width
    quietly {
      stage.speed = 1
      stage.timeOffset = 0
      stage.beginTime = 0
      swing(first, "transform.translation.x", from: -0.17 * width, to: 0.17 * width, seconds: 6.5)
      swing(second, "transform.translation.x", from: 0.11 * width, to: -0.11 * width, seconds: 6.5)
      swing(first, "opacity", from: 0.72, to: 1, seconds: 3.7)
      swing(warm, "opacity", from: 0, to: 1, seconds: 7.3)
      // The dots grow and shrink in turn: one drawing of them fades into the other.
      swing(dots, "opacity", from: 1, to: 0.3, seconds: 2.3)
      swing(twinkle, "opacity", from: 0.3, to: 1, seconds: 2.3)
    }
    gather()
  }

  /// There and back, for ever, in step with the iPhone's clock.
  private func swing(_ layer: CALayer, _ key: String, from: Double, to: Double, seconds: Double) {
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
    // The light starts a moment after the tap that called it: it comes in from there.
    let since = max(0, Date().timeIntervalSince(rise.at) - GlowPause.rest)
    quietly {
      place()
      for (light, place, before) in [
        (first, rise.origin, rise.before), (second, 1 - rise.origin, 1 - rise.before),
      ] {
        light.removeAnimation(forKey: "gather")
        guard since < 0.9, before != place else { continue }
        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = bounds.width * before
        move.toValue = bounds.width * place
        move.duration = 0.9
        move.beginTime = light.convertTime(CACurrentMediaTime(), from: nil) - since
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        light.add(move, forKey: "gather")
      }
      guard since < 3 else { return }
      let swell = CAKeyframeAnimation(keyPath: "opacity")
      let top = min(1, Self.rest * (1 + 0.6 * rise.strength))
      swell.values = [Self.rest, top, Self.rest]
      swell.keyTimes = [0, 0.2, 1]
      swell.duration = 3
      swell.beginTime = stage.convertTime(CACurrentMediaTime(), from: nil) - since
      swell.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
      stage.add(swell, forKey: "swell")
    }
  }

  /// Where the lights stand.
  private func place() {
    first.position = CGPoint(x: bounds.width * rise.origin, y: bounds.height)
    second.position = CGPoint(x: bounds.width * (1 - rise.origin), y: bounds.height)
  }

  /// Covered, or the app is away: the light stays as it is.
  private func freeze() {
    guard stage.speed != 0 else { return }
    let now = stage.convertTime(CACurrentMediaTime(), from: nil)
    stage.speed = 0
    stage.timeOffset = now
  }

  /// On from where it was held.
  private func resume() {
    guard stage.speed == 0 else { return }
    let held = stage.timeOffset
    quietly {
      stage.speed = 1
      stage.timeOffset = 0
      stage.beginTime = 0
      stage.beginTime = stage.convertTime(CACurrentMediaTime(), from: nil) - held
    }
  }

  private func quietly(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
  }

  // MARK: Drawing

  /// The pictures, drawn once for a screen and a theme, away from the main thread.
  private func draw(_ art: GlowArt) {
    drawing?.cancel()
    if let ready = GlowArt.drawn, ready.art == art {
      show(ready.pictures)
      return
    }
    drawing = Task { [weak self] in
      let pictures = await Task.detached(priority: .utility) { art.pictures() }.value
      GlowArt.drawn = (art, pictures)
      if !Task.isCancelled { self?.show(pictures) }
    }
  }

  private func show(_ pictures: GlowArt.Pictures) {
    quietly {
      cool.contents = pictures.cool.cgImage
      warm.contents = pictures.warm.cgImage
      second.contents = pictures.second.cgImage
      dots.contents = pictures.dots.cgImage
      twinkle.contents = pictures.twinkle.cgImage
    }
  }
}

/// The light's pictures, each twice as wide as the screen with the light in its middle, so that it
/// covers the screen wherever it stands.
private struct GlowArt: Equatable, Sendable {
  struct Pictures: Sendable {
    let cool: UIImage
    let warm: UIImage
    let second: UIImage
    let dots: UIImage
    let twinkle: UIImage
  }

  let tint: GlowTint
  let size: CGSize
  let scale: CGFloat

  var wide: CGFloat { (size.width * 2).rounded(.up) }

  /// The last ones drawn: every page shows the same.
  @MainActor static var drawn: (art: GlowArt, pictures: Pictures)?

  func pictures() -> Pictures {
    Pictures(
      // One turns into the other: each has its share of the light.
      cool: light(warmth: 0, strength: tint.dark ? 0.16 : 0.09, width: 0.95, reach: 0.98),
      warm: light(warmth: 0.9, strength: tint.dark ? 0.12 : 0.065, width: 0.95, reach: 0.98),
      second: light(warmth: 0.45, strength: tint.dark ? 0.13 : 0.07, width: 0.7, reach: 0.8),
      dots: field(turned: 0), twinkle: field(turned: .pi))
  }

  private func picture(scale: CGFloat, _ draw: (CGContext) -> Void) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    format.opaque = false
    return UIGraphicsImageRenderer(size: CGSize(width: wide, height: size.height), format: format)
      .image { draw($0.cgContext) }
  }

  /// Half an ellipse of light standing on the bottom edge. It is soft all over: a small picture will do.
  private func light(warmth: Double, strength: Double, width: Double, reach: Double) -> UIImage {
    picture(scale: 0.5) { context in
      let full = strength / GlowLayersView.rest
      let colors = [(warmth, full), (min(1, warmth + 0.1), full * 0.45), (warmth, 0)].map {
        UIColor(tint.color(warmth: $0.0, opacity: $0.1)).cgColor
      }
      guard
        let gradient = CGGradient(
          colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.45, 1])
      else { return }
      let reach = size.height * reach
      context.translateBy(x: wide / 2, y: size.height + 20)
      context.scaleBy(x: size.width * width / reach, y: 1)
      context.drawRadialGradient(
        gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: reach, options: [])
    }
  }

  /// The field of dots: rows of small dots, largest a little above the bottom edge and gone further
  /// up, strongest in the middle of the light.
  private func field(turned phase: Double) -> UIImage {
    picture(scale: min(2, max(1, scale))) { context in
      let spacing: CGFloat = 7.5
      let rows = Int(size.height / spacing)
      guard rows > 0 else { return }
      for row in 0..<rows {
        let y = size.height - CGFloat(row) * spacing
        let height = Double(row) / Double(rows)
        let distance = (height - 0.23) / 0.3
        let band = exp(-(distance < 0 ? distance * distance * 0.55 : distance * distance * 2.6))
        guard band > 0.06 else { continue }
        for column in 0...Int(wide / spacing) {
          let x = CGFloat(column) * spacing + (row % 2 == 0 ? 0 : spacing / 2)
          let away = abs(Double((x - wide / 2) / size.width))
          let shape = (0.16 + 0.84 * exp(-(away / 0.22) * (away / 0.22))) * max(0, min(1, (0.95 - away) / 0.3))
          let dot = band * shape * (0.75 + 0.25 * sin(Double(x) * 0.045 + height * 9 + phase))
          guard dot > 0.02 else { continue }
          let side = spacing * 0.62 * CGFloat(max(0.3, dot).squareRoot())
          let color = tint.color(
            warmth: min(1, 0.25 + height * 0.35), bright: tint.dark ? 1 : min(1, tint.brightness + 0.05),
            opacity: min(1, (tint.dark ? 0.26 : 0.24) * dot * 1.25))
          context.setFillColor(UIColor(color).cgColor)
          context.fillEllipse(in: CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side))
        }
      }
    }
  }
}
