import MahamKit
import SwiftUI

/// "Create an account", as the website's sign-up asks for it
/// (src/pages/account/auth.tsx, `SignUp`): the name, the email and a
/// password of at least 8 characters, checked as there, then "Check your
/// email" until the address is confirmed. The link in the email opens the
/// website, which confirms the address; the person then signs in here. When
/// Supabase asks for no confirmation, the new account signs in straight away.
struct SignUpSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State var email: String
  /// Back to signing in, with the address used.
  let onSignIn: (String) -> Void
  @State private var name = ""
  @State private var password = ""
  @State private var working = false
  @State private var problem: String?
  @State private var sent = false
  @FocusState private var focus: Field?

  private enum Field { case name, email, password }

  var body: some View {
    NavigationStack {
      Group {
        if sent {
          CheckEmailForm(email: email, onStartAgain: { sent = false }, onSignIn: signIn)
        } else {
          form
        }
      }
      .mahamScreen()
      .navigationTitle(sent ? t("Check your email") : t("Create an account"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", systemImage: "xmark") { dismiss() }
        }
        // The language the account is made in, and its emails come in, as the website's switch.
        ToolbarItem(placement: .primaryAction) { LanguageSwitch() }
      }
    }
    .animation(.smooth, value: sent)
    .haptic(.error, trigger: problem) { _, new in new != nil }
  }

  private var form: some View {
    Form {
      Section {
        TextField(t("Full name"), text: $name)
          .textContentType(.name)
          .submitLabel(.next)
          .focused($focus, equals: .name)
          .onSubmit { focus = .email }
      } header: {
        Text(
          t(
            "Keep your books safe in the cloud, use them on every device and work with your team. They still work offline."
          )
        )
        .textCase(nil)
      }
      Section {
        TextField(t("Email"), text: $email)
          .textContentType(.username)
          .keyboardType(.emailAddress)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.next)
          .focused($focus, equals: .email)
          .onSubmit { focus = .password }
      } footer: {
        Text(t("We send a link to confirm it."))
      }
      Section {
        SecureField(t("Password"), text: $password)
          .textContentType(.newPassword)
          .submitLabel(.go)
          .focused($focus, equals: .password)
          .onSubmit(submit)
      } footer: {
        Text(t("At least {count} characters.", ["count": String(AuthWords.minPassword)]))
      }
      if let problem {
        Section {
          Label(problem, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
        }
      }
      Section {
        Button(action: submit) {
          Group {
            if working {
              ProgressView()
            } else {
              Text(t("Create an account")).fontWeight(.semibold)
            }
          }
          .frame(maxWidth: .infinity)
        }
        .disabled(working)
      } footer: {
        Button {
          signIn()
        } label: {
          Text(AuthLinkLine.make(t("Already have an account? {link}"), link: t("Sign in")))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.top, 8)
      }
    }
    .onAppear { focus = .name }
  }

  /// `submit`: checked as the website checks it, then sent.
  private func submit() {
    guard !working else { return }
    problem = nil
    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      problem = t("Enter your name.")
      return
    }
    if !DcSend.isValidEmail(email) {
      problem = t("Check the email address.")
      return
    }
    // `password.length`: counted as JavaScript counts it.
    if password.utf16.count < AuthWords.minPassword {
      problem = t("Choose a password of at least {count} characters.", ["count": String(AuthWords.minPassword)])
      return
    }
    guard let auth = model.services?.auth else {
      problem = t(AuthWords.general)
      return
    }
    working = true
    focus = nil
    let language = Localization.language.rawValue
    let (email, password, name) = (self.email, self.password, self.name)
    Task {
      defer { working = false }
      do {
        switch try await auth.signUp(email: email, password: password, fullName: name, language: language) {
        case .confirmEmail:
          self.password = ""
          sent = true
        case .ready:
          try await model.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
          dismiss()
        }
      } catch {
        problem = t(AuthWords.message(error))
      }
    }
  }

  private func signIn() {
    onSignIn(email.trimmingCharacters(in: .whitespacesAndNewlines))
    dismiss()
  }
}

/// After signing up: open the link in the email to finish (the website's
/// `CheckEmail`), with the link sent again after a minute's wait.
private struct CheckEmailForm: View {
  let email: String
  let onStartAgain: () -> Void
  let onSignIn: () -> Void
  @Environment(AppModel.self) private var model
  @State private var wait = 60
  @State private var sending = false
  @State private var problem: String?

  var body: some View {
    Form {
      Section {
        Text(sentLine)
        Text(t("Open the link on this device. Check the spam folder if it has not arrived."))
          .font(.subheadline)
          .foregroundStyle(.secondary)
        // The link confirms the address on the website's page: the account is then used here.
        Text(t("Once it is confirmed, come back here and sign in."))
          .font(.subheadline.weight(.medium))
      }
      if let problem {
        Section {
          Label(problem, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
        }
      }
      Section {
        Button(wait > 0 ? t("Send again in {seconds} s", ["seconds": String(wait)]) : t("Send the link again")) {
          resend()
        }
        .disabled(wait > 0 || sending)
        Button(t("Back to sign in"), action: onSignIn)
          .fontWeight(.semibold)
      } footer: {
        Button(t("Wrong address? Start again"), action: onStartAgain)
          .buttonStyle(.plain)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .padding(.top, 8)
      }
    }
    .task(id: wait) {
      guard wait > 0 else { return }
      try? await Task.sleep(for: .seconds(1))
      if !Task.isCancelled { wait -= 1 }
    }
  }

  /// "We sent a link to **{email}**. Open it to confirm your address and finish."
  private var sentLine: AttributedString {
    let line = t("We sent a link to {email}. Open it to confirm your address and finish.")
    var address = AttributedString(email)
    address.inlinePresentationIntent = .stronglyEmphasized
    let parts = line.components(separatedBy: "{email}")
    var text = AttributedString(parts[0])
    for part in parts.dropFirst() {
      text += address
      text += AttributedString(part)
    }
    return text
  }

  private func resend() {
    guard let auth = model.services?.auth else { return }
    problem = nil
    sending = true
    Task {
      defer { sending = false }
      do {
        try await auth.resendConfirmation(email: email)
        wait = 60
        model.toast = Toast(kind: .success, message: t("We sent the link again."))
      } catch {
        problem = t(AuthWords.message(error))
      }
    }
  }
}

/// A line of the sign-in screens with a link in it ("New to {app}? {link}"):
/// the link's words stand out.
enum AuthLinkLine {
  static func make(_ line: String, link: String) -> AttributedString {
    var linked = AttributedString(link)
    linked.foregroundColor = Color.accentColor
    linked.inlinePresentationIntent = .stronglyEmphasized
    let parts = line.components(separatedBy: "{link}")
    var text = AttributedString(parts[0])
    for part in parts.dropFirst() {
      text += linked
      text += AttributedString(part)
    }
    return text
  }
}
