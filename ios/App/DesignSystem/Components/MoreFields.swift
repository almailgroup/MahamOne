import SwiftUI

/// The fields of a new record that few need, folded under one tap on an iPhone, with what they are
/// written under "More details". Everything is still there and already has its usual value: the
/// form can be saved without opening it. An iPad, and a record being changed (`folds` false), show
/// them at once.
///
///     MoreFields(t("Number and reference"), folds: isNew, needs: errors["number"] != nil) { … }
struct MoreFields<Content: View>: View {
  /// What is in there.
  let about: String
  let folds: Bool
  /// Something in there wants the person's eyes (a mistake, a value filled in for them): it opens.
  let needs: Bool
  let spacing: CGFloat
  @ViewBuilder let content: () -> Content
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.palette) private var palette
  @State private var open: Bool

  init(
    _ about: String, folds: Bool, needs: Bool = false, spacing: CGFloat = 16,
    @ViewBuilder content: @escaping () -> Content
  ) {
    self.about = about
    self.folds = folds
    self.needs = needs
    self.spacing = spacing
    self.content = content
    _open = State(initialValue: needs)
  }

  var body: some View {
    if folds, sizeClass == .compact {
      VStack(alignment: .leading, spacing: spacing) {
        button
        if open { content() }
      }
      .onChange(of: needs) { _, needs in
        if needs { withAnimation(WebMotion.standard) { open = true } }
      }
    } else {
      content()
    }
  }

  private var button: some View {
    Button {
      Haptics.play(open ? .close : .open)
      withAnimation(WebMotion.standard) { open.toggle() }
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(open ? t("Fewer details") : t("More details"))
            .font(.web(16, .medium))
            .foregroundStyle(palette.primary(700))
          if !open {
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
          .rotationEffect(.degrees(open ? 180 : 0))
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(.isButton)
  }
}
