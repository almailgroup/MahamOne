import CoreHaptics
import UIKit

/// The app's own patterns, made of Core Haptics' two events: a tap (transient) and a hum
/// (continuous), each with how strong and how sharp it is, and a hum's rise and fall.
struct HapticPattern: Sendable {
  struct Event: Sendable {
    /// Seconds after the start.
    var at: Double
    var intensity: Float
    var sharpness: Float
    /// A hum this long; a tap without one.
    var lasting: Double?
  }

  /// How strong the hum is at a moment, between which it slides.
  struct Point: Sendable {
    var at: Double
    var intensity: Float
  }

  var events: [Event]
  var curve: [Point] = []

  static func tap(_ at: Double, _ intensity: Float, _ sharpness: Float) -> Event {
    Event(at: at, intensity: intensity, sharpness: sharpness, lasting: nil)
  }

  static func hum(_ at: Double, _ lasting: Double, _ intensity: Float, _ sharpness: Float) -> Event {
    Event(at: at, intensity: intensity, sharpness: sharpness, lasting: lasting)
  }

  static func of(_ haptic: Haptic) -> HapticPattern {
    switch haptic {
    // A light step, then a firmer, sharper one above it; and the other way down.
    case .increase: HapticPattern(events: [tap(0, 0.55, 0.45), tap(0.055, 0.95, 0.9)])
    case .decrease: HapticPattern(events: [tap(0, 0.9, 0.7), tap(0.055, 0.5, 0.25)])
    // The new figures land: soft, then settled.
    case .refreshed: HapticPattern(events: [tap(0, 0.5, 0.3), tap(0.09, 0.85, 0.6)])
    // It swells under the finger, then gives.
    case .lift:
      HapticPattern(
        events: [hum(0, 0.12, 0.7, 0.2), tap(0.12, 1, 0.55)],
        curve: [Point(at: 0, intensity: 0.1), Point(at: 0.12, intensity: 1)])
    case .align: HapticPattern(events: [tap(0, 0.8, 1)])
    // A pen lifted from the paper.
    case .drawn:
      HapticPattern(
        events: [hum(0, 0.16, 0.6, 0.5), tap(0.17, 0.9, 0.8)],
        curve: [Point(at: 0, intensity: 0.8), Point(at: 0.16, intensity: 0.1)])
    // Dropped in the bin: heavy, with a short roll after it.
    case .delete:
      HapticPattern(
        events: [tap(0, 1, 0.1), hum(0.02, 0.22, 0.7, 0.05), tap(0.16, 0.5, 0.1)],
        curve: [Point(at: 0, intensity: 1), Point(at: 0.24, intensity: 0)])
    // It gathers speed and is gone.
    case .send:
      HapticPattern(
        events: [hum(0, 0.2, 0.8, 0.45), tap(0.21, 1, 0.9)],
        curve: [Point(at: 0, intensity: 0.1), Point(at: 0.2, intensity: 1)])
    // Coins on a counter: three, quicker and brighter, then a full stop.
    case .money:
      HapticPattern(events: [tap(0, 0.6, 0.6), tap(0.09, 0.75, 0.8), tap(0.165, 0.9, 1), tap(0.3, 1, 0.45)])
    // A key turned: two clicks.
    case .unlock: HapticPattern(events: [tap(0, 0.65, 0.9), tap(0.1, 1, 0.55)])
    // Listening opens upwards, and closes downwards.
    case .start:
      HapticPattern(
        events: [hum(0, 0.14, 0.7, 0.3), tap(0.15, 1, 0.75)],
        curve: [Point(at: 0, intensity: 0), Point(at: 0.14, intensity: 0.9)])
    case .stop:
      HapticPattern(
        events: [tap(0, 0.9, 0.6), hum(0.03, 0.16, 0.6, 0.2)],
        curve: [Point(at: 0, intensity: 0.8), Point(at: 0.19, intensity: 0)])
    case .think: HapticPattern(events: [tap(0, 0.35, 0.1), tap(0.14, 0.25, 0.1)])
    case .write: HapticPattern(events: [tap(0, 0.3, 0.7)])
    // Two knuckles on a door.
    case .knock: HapticPattern(events: [tap(0, 0.8, 0.35), tap(0.15, 1, 0.35)])
    default: HapticPattern(events: [tap(0, 1, 0.5)])
    }
  }

  /// Success, warning and error as UIKit plays them, for the light setting (UIKit's have one strength).
  static func gentle(_ type: UINotificationFeedbackGenerator.FeedbackType) -> HapticPattern {
    switch type {
    case .success: HapticPattern(events: [tap(0, 0.7, 0.5), tap(0.15, 1, 0.6)])
    case .warning: HapticPattern(events: [tap(0, 1, 0.5), tap(0.2, 0.7, 0.4)])
    default: HapticPattern(events: [tap(0, 0.8, 0.6), tap(0.1, 0.8, 0.6), tap(0.2, 1, 0.6), tap(0.32, 0.6, 0.3)])
    }
  }

  /// As Core Haptics plays it, every event at `strength` of itself.
  func made(_ strength: Float) throws -> CHHapticPattern {
    let events = self.events.map { event -> CHHapticEvent in
      let parameters = [
        CHHapticEventParameter(parameterID: .hapticIntensity, value: event.intensity * strength),
        CHHapticEventParameter(parameterID: .hapticSharpness, value: event.sharpness),
      ]
      if let lasting = event.lasting {
        return CHHapticEvent(
          eventType: .hapticContinuous, parameters: parameters, relativeTime: event.at, duration: lasting)
      }
      return CHHapticEvent(eventType: .hapticTransient, parameters: parameters, relativeTime: event.at)
    }
    // The curve holds its last value for the rest of the pattern: back to full for a tap at the end.
    var points = curve.map { CHHapticParameterCurve.ControlPoint(relativeTime: $0.at, value: $0.intensity) }
    if let end = curve.last {
      points.append(CHHapticParameterCurve.ControlPoint(relativeTime: end.at + 0.004, value: 1))
    }
    let curves = points.isEmpty
      ? []
      : [CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: points, relativeTime: 0)]
    return try CHHapticPattern(events: events, parameterCurves: curves)
  }
}

/// Core Haptics' engine: started when first needed, asleep when idle, started again when the
/// iPhone stops it (a call, the app left).
@MainActor
final class HapticEngine {
  static let shared = HapticEngine()

  private let supported = CHHapticEngine.capabilitiesForHardware().supportsHaptics
  private var engine: CHHapticEngine?
  private var running = false
  /// The hum under a finger that is dragging (`hold`).
  private var held: (any CHHapticAdvancedPatternPlayer)?

  /// Ready to play without delay.
  func wake() {
    guard supported, !running else { return }
    do {
      let engine = try engine ?? make()
      self.engine = engine
      try engine.start()
      running = true
    } catch {
      self.engine = nil
      running = false
    }
  }

  private func make() throws -> CHHapticEngine {
    let engine = try CHHapticEngine()
    // Never touches the sound: a call, music or the microphone goes on.
    engine.playsHapticsOnly = true
    engine.isAutoShutdownEnabled = true
    // Both are called off the main thread.
    engine.stoppedHandler = { @Sendable reason in
      // Asleep by itself, it wakes by itself.
      if reason == .idleTimeout { return }
      Task { @MainActor in HapticEngine.shared.lost() }
    }
    engine.resetHandler = { @Sendable in
      Task { @MainActor in HapticEngine.shared.lost() }
    }
    return engine
  }

  private func lost() {
    running = false
    held = nil
  }

  /// False when it can't be played here (an iPad, a test Mac).
  func play(_ pattern: HapticPattern, strength: Float) -> Bool {
    guard supported else { return false }
    // Once more with the engine started again, when it had stopped without saying so.
    for _ in 0..<2 {
      wake()
      guard let engine else { return false }
      do {
        try engine.makePlayer(with: pattern.made(strength)).start(atTime: CHHapticTimeImmediate)
        return true
      } catch {
        lost()
      }
    }
    return false
  }

  // MARK: Under a dragging finger

  /// A hum that grows with `pull` (0 to 1), as a spring pulled further; call as the finger moves.
  func hold(_ pull: Double, strength: Float) {
    guard supported, strength > 0 else { return }
    let amount = Float(min(1, max(0, pull)))
    do {
      if held == nil {
        wake()
        guard let engine else { return }
        let hum = HapticPattern(events: [HapticPattern.hum(0, 30, 0.45, 0.15)])
        let player = try engine.makeAdvancedPlayer(with: hum.made(strength))
        try player.sendParameters([intensity(0)], atTime: CHHapticTimeImmediate)
        try player.start(atTime: CHHapticTimeImmediate)
        held = player
      }
      try held?.sendParameters(
        [
          intensity(amount * amount),
          CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: amount * 0.5, relativeTime: 0),
        ], atTime: CHHapticTimeImmediate)
    } catch {
      // Asleep without saying so: started again at the next move.
      lost()
    }
  }

  func letGo() {
    try? held?.stop(atTime: CHHapticTimeImmediate)
    held = nil
  }

  private func intensity(_ value: Float) -> CHHapticDynamicParameter {
    CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: value, relativeTime: 0)
  }
}

extension Haptics {
  /// The pull felt while a row is dragged sideways: `pull` from 0 to 1, where letting go does it.
  static func pull(_ pull: Double) {
    guard level != .off else { return }
    HapticEngine.shared.hold(pull, strength: level.strength)
  }

  static func pullEnded() { HapticEngine.shared.letGo() }
}
