import SwiftUI

/// The forms open with changes not saved yet (`useUnsavedGuard`'s set), so
/// what would throw them away asks first, as the web's `hasUnsavedChanges()`:
/// the language switch (the whole app is drawn again) and a company switch.
@MainActor
@Observable
final class UnsavedChanges {
  static let shared = UnsavedChanges()

  private(set) var forms: Set<UUID> = []

  /// A form on screen, or under a page pushed over it, holds changes.
  var any: Bool { !forms.isEmpty }

  func set(_ id: UUID, _ dirty: Bool) {
    if dirty { forms.insert(id) } else { forms.remove(id) }
  }

  /// After the person agreed to lose them (`discardUnsavedChanges`).
  func discardAll() { forms.removeAll() }
}

extension View {
  /// This form holds changes not saved yet while `dirty` is true, for as long as it lives.
  func unsavedChanges(_ dirty: Bool) -> some View {
    modifier(UnsavedChangesModifier(dirty: dirty))
  }
}

private struct UnsavedChangesModifier: ViewModifier {
  let dirty: Bool
  /// Lives as long as the form: when it goes, so does its mark.
  @State private var token = UnsavedToken()

  func body(content: Content) -> some View {
    content
      .onChange(of: dirty, initial: true) { _, now in UnsavedChanges.shared.set(token.id, now) }
  }
}

/// One form's mark, taken away when the form is gone.
private final class UnsavedToken {
  let id = UUID()

  deinit {
    let id = id
    Task { @MainActor in UnsavedChanges.shared.set(id, false) }
  }
}

extension AwUnsaved {
  /// "Discard your changes?" before the language is switched (`useSwitchLanguage`).
  static func language(_ go: @escaping () -> Void) -> AwConfirm {
    AwConfirm(
      title: t("Discard your changes?"),
      description: t("Switching the language reloads the page, so changes that have not been saved yet are lost."),
      confirmLabel: t("Discard changes"), cancelLabel: t("Keep editing"), danger: true, action: go)
  }
}
