import MahamKit
import SwiftUI

// An answer being written: three dots until its first words are there, then
// the words as if by a quick hand, each letter fading in after the one before
// it. A short answer is out in half a second. Its buttons can be tapped from
// the start, and nothing waits for the writing: not what the app opens, nor
// what is read aloud.

/// Writes `text` out, once: `content` is given how far it is, or nil when it is all there.
struct AnswerWriter<Content: View>: View {
  let text: String
  /// Nothing more of it comes.
  let ended: Bool
  @ViewBuilder let content: (WritingPace?) -> Content
  /// Nil when it isn't written out: seen before, or with Reduce Motion or VoiceOver.
  @State private var pace: WritingPace?

  init(
    text: String, ended: Bool, writes: Bool, @ViewBuilder content: @escaping (WritingPace?) -> Content
  ) {
    self.text = text
    self.ended = ended
    self.content = content
    _pace = State(initialValue: writes ? WritingPace() : nil)
  }

  private struct Known: Equatable {
    let count: Int
    let ended: Bool
  }

  var body: some View {
    let known = Known(count: text.count, ended: ended)
    content(shown(known))
      .task(id: known) { await write(known) }
  }

  private func shown(_ known: Known) -> WritingPace? {
    #if DEBUG
      if let part = PreviewMode.options.writing { return WritingPace(shown: Double(known.count) * part) }
    #endif
    guard let pace, !(known.ended && pace.isDone(count: known.count, ended: true)) else { return nil }
    return pace
  }

  /// On to the last letter known; again when more of the answer has come.
  private func write(_ known: Known) async {
    guard var now = pace else { return }
    let clock = ContinuousClock()
    var last = clock.now
    var felt = clock.now
    while !now.isDone(count: known.count, ended: known.ended) {
      try? await Task.sleep(for: .milliseconds(24))
      if Task.isCancelled { return }
      let time = clock.now
      let passed = last.duration(to: time).components
      last = time
      now.advance(
        by: Double(passed.seconds) + Double(passed.attoseconds) / 1e18, count: known.count, ended: known.ended)
      pace = now
      // A faint grain under the fingers while the words come.
      if felt.duration(to: time) > .milliseconds(95) {
        felt = time
        Haptics.play(.write)
      }
    }
  }
}

/// Draws a text whose last letters are still coming: `hidden` of them are not out yet, and the
/// ones before those fade in.
struct WritingTail: TextRenderer {
  let hidden: Double

  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    // The letters from the end that are not fully there; every line before them is drawn whole.
    let fading = Int((hidden + WritingPace.tail).rounded(.up))
    var fromEnd = 0
    for line in layout.reversed() {
      guard fromEnd < fading else {
        context.draw(line)
        continue
      }
      // In the order they are read: a line of Arabic, or with numbers in it, is laid out in another.
      let letters = line.flatMap { run in run.map { $0 } }
        .sorted { first, second in
          guard let one = first.characterIndices.min(), let other = second.characterIndices.min() else { return false }
          return one > other
        }
      for letter in letters {
        let strength = WritingPace.strength(fromEnd: fromEnd, hidden: hidden)
        fromEnd += 1
        guard strength > 0 else { continue }
        var faded = context
        faded.opacity = strength
        faded.draw(letter)
      }
    }
  }
}

extension View {
  /// This text as the one being written; nil: it is all there.
  @ViewBuilder
  func written(_ hidden: Double?) -> some View {
    if let hidden { textRenderer(WritingTail(hidden: hidden)) } else { self }
  }
}

/// An answer's rows come in just after its first words.
struct ComesIn: ViewModifier {
  let animated: Bool
  @State private var isIn: Bool

  init(animated: Bool) {
    self.animated = animated
    _isIn = State(initialValue: !animated)
  }

  func body(content: Content) -> some View {
    content
      .opacity(isIn ? 1 : 0)
      .offset(y: isIn ? 0 : 10)
      .onAppear {
        guard !isIn else { return }
        withAnimation(.smooth(duration: 0.35).delay(0.1)) { isIn = true }
      }
  }
}

/// The answer is on its way: three dots, one after the other, in the theme's colour.
struct AssistantWritingDots: View {
  /// Seconds before they show: what is answered sooner never flashes them.
  var after = 0.0
  @State private var isShown = false
  @Environment(\.palette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
      let time = timeline.date.timeIntervalSinceReferenceDate
      HStack(spacing: 6) {
        ForEach(0..<3, id: \.self) { index in
          let wave = reduceMotion ? 0.5 : (sin(time * 5.2 - Double(index) * 0.9) + 1) / 2
          Circle()
            .fill(palette.primarySolid)
            .frame(width: 8, height: 8)
            .scaleEffect(0.7 + 0.3 * wave)
            .opacity(0.3 + 0.7 * wave)
            .offset(y: -3 * wave)
        }
      }
    }
    .padding(.horizontal, 14)
    .frame(height: 36)
    .background(palette.fill, in: Capsule())
    .opacity(isShown ? 1 : 0)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement()
    .accessibilityLabel(Text(t("Writing the answer…")))
    .onAppear { withAnimation(.easeOut(duration: 0.2).delay(after)) { isShown = true } }
    // A slow heartbeat while it thinks; an answer that comes at once has none.
    .task {
      try? await Task.sleep(for: .milliseconds(700))
      while !Task.isCancelled {
        Haptics.play(.think)
        try? await Task.sleep(for: .milliseconds(1100))
      }
    }
  }
}
