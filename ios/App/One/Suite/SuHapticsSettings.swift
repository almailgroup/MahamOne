import MahamKit
import SwiftUI

/// Settings → Haptics: how strong they are on this iPhone, and each kind to feel, with what it says.
struct SuHapticsSettings: View {
  @State private var level = Haptics.level
  /// The one just played: its row answers the touch.
  @State private var felt: Haptic?
  @Environment(\.palette) private var palette

  var body: some View {
    GroupedSection(
      t("Strength"),
      note: t("If you feel nothing, also check Settings → Sounds & Haptics → System Haptics on your iPhone.")
    ) {
      VStack(alignment: .leading, spacing: 0) {
        Segmented(
          selection: Binding(
            get: { level },
            set: { chosen in
              level = chosen
              Haptics.level = chosen
              // Felt at the strength just chosen.
              Task {
                try? await Task.sleep(for: .milliseconds(180))
                Haptics.play(.success)
              }
            }),
          options: [
            SegmentOption(.strong, t("Strong")), SegmentOption(.light, t("Light")), SegmentOption(.off, t("Off")),
          ])
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    ForEach(Self.groups, id: \.title) { group in
      GroupedSection(t(group.title), note: group.title == Self.groups.last?.title ? t("Tap one to feel it.") : nil) {
        ForEach(group.kinds) { kind in row(kind) }
      }
    }
    .disabled(level == .off)
    .opacity(level == .off ? 0.5 : 1)
  }

  private func row(_ kind: Haptic) -> some View {
    Button {
      Haptics.play(kind)
      withAnimation(.snappy(duration: 0.15)) { felt = kind }
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(kind.name).font(.web(17)).foregroundStyle(palette.slate(900))
          Text(kind.meaning).font(.web(14)).foregroundStyle(palette.slate(500))
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "waveform")
          .font(.system(size: 17, weight: .medium))
          .foregroundStyle(felt == kind ? palette.primary(600) : palette.slate(300))
          .symbolEffect(.bounce, value: felt == kind)
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .frame(minHeight: 56)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressedFill(radius: 0, color: .slate(100)))
    .overlay(alignment: .top) { RowSeparator() }
  }

  private static let groups: [(title: String, kinds: [Haptic])] = [
    ("Touching", [.tap, .press, .selection, .tick, .on, .off, .increase, .decrease]),
    ("Moving around", [.open, .close, .back, .change, .refresh, .refreshed, .limit]),
    ("Holding and dragging", [.lift, .align, .ready, .drop, .drawn]),
    ("Results", [.success, .warning, .error, .delete, .send, .money, .unlock]),
    ("The assistant", [.start, .stop, .think, .write, .knock]),
  ]
}

extension Haptic {
  var name: String {
    switch self {
    case .tap: t("Tap")
    case .press: t("Firm tap")
    case .selection: t("Choice")
    case .tick: t("Tick")
    case .on: t("Switch on")
    case .off: t("Switch off")
    case .increase: t("Step up")
    case .decrease: t("Step down")
    case .open: t("Opening")
    case .close: t("Closing")
    case .back: t("Going back")
    case .change: t("New look")
    case .refresh: t("Pull to refresh")
    case .refreshed: t("Refreshed")
    case .limit: t("The end")
    case .lift: t("Picked up")
    case .align: t("Lined up")
    case .ready: t("Ready to let go")
    case .drop: t("Put down")
    case .drawn: t("Signed")
    case .success: t("Done")
    case .warning: t("Careful")
    case .error: t("Not accepted")
    case .delete: t("Deleted")
    case .send: t("Sent")
    case .money: t("Money recorded")
    case .unlock: t("Unlocked")
    case .start: t("Listening")
    case .stop: t("Heard")
    case .think: t("Thinking")
    case .write: t("Writing")
    case .knock: t("Your daily report")
    }
  }

  var meaning: String {
    switch self {
    case .tap: t("A row or an everyday button.")
    case .press: t("The main button of a page, such as Save.")
    case .selection: t("A tab, a filter or a day.")
    case .tick: t("Small steps close together.")
    case .on, .off: t("A switch in a form or in Settings.")
    case .increase: t("A number goes up.")
    case .decrease: t("A number goes down.")
    case .open: t("A menu or the assistant opens.")
    case .close: t("It closes again.")
    case .back: t("Back to the page before.")
    case .change: t("The colours or the language change.")
    case .refresh: t("You pulled far enough.")
    case .refreshed: t("The newest figures are in.")
    case .limit: t("Nothing more that way.")
    case .lift: t("A card held until it moves.")
    case .align: t("It is over a place where it fits.")
    case .ready: t("Swiped far enough: let go to do it.")
    case .drop: t("A card in its new place.")
    case .drawn: t("Your signature is taken.")
    case .success: t("Saved.")
    case .warning: t("It asks you before it deletes.")
    case .error: t("Something needs correcting.")
    case .delete: t("Something was deleted.")
    case .send: t("An invoice, a reminder or a request went out.")
    case .money: t("A payment or an expense is in the books.")
    case .unlock: t("Face ID let you in.")
    case .start: t("The microphone is on.")
    case .stop: t("It has what you said.")
    case .think: t("The assistant is working on it.")
    case .write: t("The answer is being written.")
    case .knock: t("The assistant has your day ready.")
    }
  }
}
