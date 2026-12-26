import SwiftUI

/// Every plain button of the app: SwiftUI's own, that is always felt. In this app `Button` means
/// this one, wherever it stands (a menu, a title bar, a question before deleting), so no button is
/// left without its haptic. When the action plays one of its own (`Haptics.play(.success)`),
/// that is the one felt; otherwise a tap, or the warning when the button deletes.
struct Button<Face: View>: View {
  private let role: ButtonRole?
  private let action: @MainActor () -> Void
  private let face: Face

  init(role: ButtonRole? = nil, action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Face) {
    self.role = role
    self.action = action
    face = label()
  }

  var body: some View {
    SwiftUI.Button(role: role) {
      let before = Haptics.played
      Haptics.pressedAt = ProcessInfo.processInfo.systemUptime
      action()
      if Haptics.played == before { Haptics.play(role == .destructive ? .warning : .tap) }
    } label: {
      face
    }
  }
}

extension Button where Face == Text {
  init(_ title: LocalizedStringKey, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
    self.init(role: role, action: action) { Text(title) }
  }

  @_disfavoredOverload
  init(_ title: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
    self.init(role: role, action: action) { Text(title) }
  }
}

extension Button where Face == Label<Text, Image> {
  init(
    _ title: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil,
    action: @escaping @MainActor () -> Void
  ) {
    self.init(role: role, action: action) { Label(title, systemImage: systemImage) }
  }

  @_disfavoredOverload
  init(
    _ title: String, systemImage: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void
  ) {
    self.init(role: role, action: action) { Label(title, systemImage: systemImage) }
  }
}
