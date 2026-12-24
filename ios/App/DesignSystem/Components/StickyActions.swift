import SwiftUI

extension View {
  /// A form's buttons, where the iPhone's own apps have them: the main one
  /// (Save) at the end of the title bar, always in reach, and the others
  /// ("Save and mark as sent") in the page's "⋯". Cancel is the back button,
  /// which asks first when something would be lost (`unsavedChanges`). The
  /// tab bar makes way while a form is on screen.
  ///
  ///     EditorForm()
  ///       .stickyActions {
  ///         WebButton(t("Cancel"), variant: .outline) { … }
  ///         WebButton(t("Save")) { … }
  ///       }
  func stickyActions<Buttons: View>(@ViewBuilder _ buttons: @escaping () -> Buttons) -> some View {
    modifier(FormActions(buttons: buttons))
  }
}

/// A form is on the page: the tab bar is out of the way, whatever else on
/// the page has a say in it (`unsavedChanges`).
struct FormOnPageKey: PreferenceKey {
  static var defaultValue: Bool { false }

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

private struct FormActions<Buttons: View>: ViewModifier {
  @ViewBuilder let buttons: () -> Buttons
  @Environment(ShellRouter.self) private var router: ShellRouter?
  @Environment(\.palette) private var palette
  @State private var found: [PageAction] = []
  /// The page's "⋯", which the form's other buttons join.
  @State private var menu = PageMenuParts()

  func body(content: Content) -> some View {
    let main = found.first { $0.isButton && $0.primary }
    content
      .environment(menu)
      .background { PageActionsHost(actions: $found, content: buttons) }
      .onChange(of: found) { _, now in menu.form = Self.others(now) }
      .toolbar {
        // With nothing to go back to, Cancel has its own button.
        if router?.path.isEmpty ?? true, let cancel = found.first(where: { Self.leaves($0) }) {
          ToolbarItem(placement: .cancellationAction) {
            Button(cancel.title) { cancel.run() }
          }
        }
        if let main {
          ToolbarSpacer(.fixed, placement: .topBarTrailing)
          ToolbarItem(placement: .topBarTrailing) {
            Button {
              main.run()
            } label: {
              if main.loading {
                ProgressView().tint(palette.onPrimary)
              } else {
                Text(main.title).fontWeight(.semibold).lineLimit(1)
              }
            }
            .buttonStyle(.glassProminent)
            .tint(palette.primarySolid)
            .disabled(!main.enabled || main.loading)
            .accessibilityLabel(Text(main.title))
          }
        }
      }
      .toolbarVisibility(.hidden, for: .tabBar)
      .preference(key: FormOnPageKey.self, value: true)
  }

  /// Everything but the main button and the way out.
  private static func others(_ actions: [PageAction]) -> [PageAction] {
    let main = actions.first { $0.isButton && $0.primary }
    return actions.filter { $0.id != main?.id && !leaves($0) }
  }

  private static func leaves(_ action: PageAction) -> Bool {
    action.title == t("Cancel") || action.title == t("Close")
  }
}

/// Buttons in a bar floating at the bottom of the screen where the tab bar
/// was (what to do with the tasks chosen, "You have unsaved changes"):
/// Liquid Glass, a 16pt radius, the buttons at the end.
struct StickyActions<Content: View>: View {
  private let content: Content
  @Environment(ShellChrome.self) private var chrome: ShellChrome?

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
    GlassEffectContainer(spacing: 4) {
      // One line when the buttons fit at their full width; more buttons
      // than that (a draft invoice's four) go on two lines rather than
      // having their words cut.
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          Spacer(minLength: 0)
          content
        }
        FlowLayout(spacing: 8, lineSpacing: 8) { content }
          .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(10)
      .glassEffect(.regular, in: shape)
    }
    .environment(\.webButtonOnGlass, true)
    .padding(.horizontal, 12)
    .padding(.bottom, max(0, 12 - (chrome?.safeArea.bottom ?? 0)))
  }
}
