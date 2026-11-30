import MahamKit
import SwiftUI

extension View {
  /// "Sign out?" (`SignOutDialog`), from the drawer's account menu and
  /// Settings → Your account.
  func signOutDialog(isPresented: Binding<Bool>) -> some View {
    modifier(SignOutDialog(isPresented: isPresented))
  }
}

/// Signing out on this iPhone (`sign-out-dialog.tsx`, keeping the
/// companies): changes that haven't reached the cloud yet are pointed out,
/// with how many there are in all of the account's companies here. They
/// stay on this iPhone, for this account only (`OneData.signOut`), and are
/// sent the next time it signs in here, whichever company it opens
/// (`OneData.sendKept`). What can't be sent that way (a copy put aside, or
/// one of a company the account has left) is not counted: Settings → Cloud
/// and sync lists those.
private struct SignOutDialog: ViewModifier {
  @Binding var isPresented: Bool
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  /// Changes not sent yet, counted when the dialog opens.
  @State private var pending = 0

  func body(content: Content) -> some View {
    content
      .webDialog(isPresented: $isPresented, title: t("Sign out?")) {
        VStack(alignment: .leading, spacing: 12) {
          Text(t("You can sign in again at any time."))
            .font(.web(14))
            .foregroundStyle(palette.slate(600))
            .fixedSize(horizontal: false, vertical: true)
          if pending > 0 { warning }
        }
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { isPresented = false }
        WebButton(t("Sign out")) {
          isPresented = false
          let app = model
          Task {
            await app.signOut()
            app.confirm(t("Signed out"))
          }
        }
      }
      .task(id: isPresented) {
        guard isPresented, let userId = model.session?.user.id else { return }
        let members: Set<String>? = model.business.listed ? Set(model.business.companies.map(\.id)) : nil
        pending = await model.one.unsentEverywhere(userId: userId, members: members)
      }
  }

  private var warning: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    return HStack(alignment: .top, spacing: 8) {
      IconView(.triangleAlert, size: 16).padding(.top, 2)
      Text(
        tp(
          pending,
          "{count} change has not reached the cloud yet. It is sent the next time you sign in here.",
          "{count} changes have not reached the cloud yet. They are sent the next time you sign in here.")
      )
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .font(.web(14))
    .foregroundStyle(palette[.amber(900)])
    .padding(12)
    .background(palette[.amber(50)], in: shape)
    .ring(palette[.amber(600)].opacity(0.2), in: shape)
  }
}
