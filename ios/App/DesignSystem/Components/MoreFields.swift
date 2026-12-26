import SwiftUI

/// The fields of a new record that few need, folded under one tap on an iPhone, with what they are
/// written under "More details". Everything is still there and already has its usual value: the
/// form can be saved without opening it. An iPad, and a record being changed (`folds` false), show
/// them at once.
///
///     MoreFields(t("Number and reference"), folds: isNew, wrong: errors["number"] != nil) { … }
struct MoreFields<Content: View>: View {
  /// What is in there.
  let about: String
  let folds: Bool
  /// Something in there was filled in for the person: it opens for them to see.
  let needs: Bool
  /// A mistake to correct is in there: it is open until it is.
  let wrong: Bool
  let spacing: CGFloat
  @ViewBuilder let content: () -> Content
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.palette) private var palette
  @State private var open: Bool

  init(
    _ about: String, folds: Bool, needs: Bool = false, wrong: Bool = false, spacing: CGFloat = 16,
    @ViewBuilder content: @escaping () -> Content
  ) {
    self.about = about
    self.folds = folds
    self.needs = needs
    self.wrong = wrong
    self.spacing = spacing
    self.content = content
    _open = State(initialValue: needs)
  }

  private var shown: Bool { open || wrong }

  var body: some View {
    if folds, sizeClass == .compact {
      VStack(alignment: .leading, spacing: spacing) {
        button
        if shown { content() }
      }
      .onChange(of: needs || wrong) { _, now in
        // Corrected, it stays open: the field is still being typed in.
        if now { withAnimation(WebMotion.standard) { open = true } }
      }
    } else {
      content()
    }
  }

  private var button: some View {
    Button {
      guard !wrong else {
        Haptics.play(.error)
        return
      }
      Haptics.play(open ? .close : .open)
      withAnimation(WebMotion.standard) { open.toggle() }
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(shown ? t("Fewer details") : t("More details"))
            .font(.web(16, .medium))
            .foregroundStyle(palette.primary(700))
          if !shown {
            Text(about)
              .font(.web(14))
              .foregroundStyle(palette.slate(500))
              .multilineTextAlignment(.leading)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        IconView(.chevronDown, size: 18)
          .foregroundStyle(palette.slate(400))
          .rotationEffect(.degrees(shown ? 180 : 0))
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(.isButton)
  }
}
