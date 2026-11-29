import MahamKit
import SwiftUI

/// "Choose your password" (set-password/page.tsx): an account an admin made
/// signs in with a one-time password, and Maham Tasks asks for one of the
/// person's own before anything else, as its website does.
struct TasksSetPasswordCover: View {
  let onDone: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var password = ""
  @State private var confirmPassword = ""
  @State private var saving = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          VStack(alignment: .leading, spacing: 6) {
            Text(tt("auth.setPassword.title")).font(.web(22, .semibold)).foregroundStyle(palette.slate(900))
            Text(tt("auth.setPassword.subtitle")).font(.web(14)).foregroundStyle(palette.slate(500))
          }
          Field(tt("auth.newPassword")) {
            TextInput(text: $password, secure: true, contentType: .newPassword)
          }
          Text(tt("auth.passwordHint")).font(.web(12)).foregroundStyle(palette.slate(500))
          Field(tt("auth.confirmNewPassword")) {
            TextInput(text: $confirmPassword, secure: true, contentType: .newPassword, submitLabel: .go) {
              Task { await save() }
            }
          }
          WebButton(tt("auth.setPassword.title"), size: .lg, loading: saving) { Task { await save() } }
            .frame(maxWidth: .infinity)
          HStack(spacing: 6) {
            Text(tt("auth.setPassword.prompt")).foregroundStyle(palette.slate(500))
            Button(tt("shell.signOut")) { Task { await model.signOut() } }
              .foregroundStyle(palette.primary(600))
          }
          .font(.web(14))
        }
        .padding(24)
      }
      .background(palette.page.ignoresSafeArea())
      .interactiveDismissDisabled()
    }
  }

  private func save() async {
    guard let auth = model.services?.auth, !saving else { return }
    if password.count < 8 || password.count > 72 { return model.show(TasksActionError("action.checkFields")) }
    if password != confirmPassword { return model.show(TasksActionError("action.passwordsMismatch")) }
    saving = true
    defer { saving = false }
    do {
      try await auth.updatePassword(password, clearsOneTimeFlag: true)
      Haptics.play(.success)
      model.confirm(tt("password.wasChanged"))
      onDone()
    } catch {
      model.show(error)
    }
  }
}
