import MahamKit
import SwiftUI

/// Team (team/page.tsx): everyone in Maham Tasks. An admin adds people,
/// sets roles and positions, removes a lost phone's two-step sign-in and
/// withdraws invites; everyone else sees the roles.
struct TasksTeamPage: View {
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var invites: [TasksInvite] = []
  @State private var adding = false
  @State private var person: TasksProfile?
  @State private var confirm: AwConfirm?
  @State private var customFor: TasksProfile?
  /// The invite being withdrawn (`pending-invites.tsx`'s pending: the buttons wait).
  @State private var withdrawing: String?

  private var isAdmin: Bool { model.tasks.can.isAdmin }
  private var twoStep: Bool { model.session?.signedInWithSecondStep ?? false }

  var body: some View {
    // `getTeam`: by full name, people without one last.
    let team = model.tasks.team.sorted { a, b in
      let x = a.fullName.flatMap { $0.isEmpty ? nil : $0 }, y = b.fullName.flatMap { $0.isEmpty ? nil : $0 }
      switch (x, y) {
      case let (x?, y?): return x.localizedCaseInsensitiveCompare(y) == .orderedAscending
      case (.some, nil): return true
      default: return false
      }
    }
    WebPage(spacing: 16, refresh: { await load() }) {
      TasksPageHeader(
        title: tt("nav.team"),
        description: tt("team.membersIn", ["members": ttn("count.members", team.count)]) + " "
          + (isAdmin ? tt("team.adminHint") : tt("team.memberHint"))
      ) {
        // Shown without two-step too: inviting then says it's needed (`requireAdmin`).
        if isAdmin {
          WebButton(tt("team.add"), icon: .userPlus) { adding = true }
        }
      }
      if isAdmin && !twoStep {
        Card {
          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
              IconView(.shieldCheck, size: 16).foregroundStyle(palette[.amber(600)])
              Text(tt("twoStep.neededTitle")).font(.web(15, .semibold)).foregroundStyle(palette.slate(900))
            }
            Text(tt("twoStep.neededBody")).font(.web(14)).foregroundStyle(palette.slate(500))
            // two-step-needed.tsx: the way to it, on Profile.
            WebButton(tt("twoStep.setUp"), size: .sm) {
              Haptics.play(.tap)
              TasksProfilePage.jumpToTwoStep = true
              router.go(.profile)
            }
            .padding(.top, 4)
          }
          .padding(16)
        }
      }
      let shape = RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous)
      VStack(spacing: 0) {
        ForEach(Array(team.enumerated()), id: \.element.id) { index, profile in
          row(profile)
            .overlay(alignment: .top) {
              if index > 0 { Rectangle().fill(palette.slate(100)).frame(height: 1) }
            }
        }
      }
      .background(palette.surface, in: shape)
      .overlay(shape.strokeBorder(palette.slate(200), lineWidth: 1))
      .clipShape(shape)
      if isAdmin && !invites.isEmpty {
        Card {
          CardHeader(tt("team.invitedList"))
          VStack(spacing: 0) {
            ForEach(invites) { invite in
              HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                  // pending-invites.tsx: the name (else the email), then the email, role and expiry.
                  Text(invite.fullName.flatMap { $0.isEmpty ? nil : $0 } ?? invite.email)
                    .font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
                  Text(
                    [
                      invite.email, tt("role.\(invite.role.rawValue)"),
                      invite.expiresAt.map { tt("team.inviteOpenUntil", ["date": TasksWhen.dayWithYear($0)]) },
                    ].compactMap { $0 }.joined(separator: " · ")
                  )
                  .font(.web(12))
                  .foregroundStyle(palette.slate(500))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                WebButton(tt("team.withdraw"), variant: .outline, size: .sm, loading: withdrawing == invite.email) {
                  Task { await withdraw(invite) }
                }
                .disabled(withdrawing != nil)
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 10)
              .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
            }
          }
        }
      }
    }
    .task(id: router.reloadTick) { await load() }
    .sheet(isPresented: $adding, onDismiss: { Task { await load() } }) {
      TasksAddTeammateSheet().environment(model)
    }
    .sheet(item: $person) { profile in
      TasksPersonSheet(profile: profile).environment(model).environment(router)
    }
    .sheet(item: $customFor) { profile in
      TasksCustomPositionSheet(profile: profile) { title in
        Task { await setPosition(profile, title) }
      }
    }
    .awConfirm($confirm)
  }

  private func row(_ profile: TasksProfile) -> some View {
    let me = profile.id == model.tasks.me?.id
    return HStack(spacing: 10) {
      Button {
        Haptics.play(.tap)
        person = profile
      } label: {
        HStack(spacing: 10) {
          AvatarView(profile: profile, size: 36)
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
              Text(profile.displayName).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
              if me { Text(tt("common.you")).font(.web(12)).foregroundStyle(palette.slate(500)) }
            }
            Text(profile.email).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
            if let job = profile.jobTitle, !job.isEmpty {
              Text(job).font(.web(12)).foregroundStyle(palette.slate(600)).lineLimit(1)
            } else if isAdmin {
              // The admin's position control without one (position-select.tsx).
              Text(tt("position.none")).font(.web(12)).foregroundStyle(palette.slate(400)).lineLimit(1)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(tt("person.open", ["name": profile.displayName])))
      // Positions don't wait for two-step sign-in; roles and two-step do
      // (profile-actions.ts), so an admin without it still sets positions.
      if isAdmin {
        adminMenu(profile, me: me)
      } else {
        Badge(tt("role.\(profile.role.rawValue)"), tone: profile.role == .admin ? .violet : profile.role == .manager ? .blue : .gray)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
  }

  /// An admin's controls: the role (not your own), the position, and two-step.
  private func adminMenu(_ profile: TasksProfile, me: Bool) -> some View {
    Menu {
      // Your own role is shown but can't be changed (a last admin can't demote themselves).
      Picker(
        tt("team.role"),
        selection: Binding(
          get: { profile.role },
          set: { role in
            Haptics.play(.selection)
            Task { await setRole(profile, role) }
          })
      ) {
        ForEach([TasksRole.admin, .manager, .member], id: \.self) { role in
          Text(tt("role.\(role.rawValue)")).tag(role)
        }
      }
      .pickerStyle(.menu)
      .disabled(me)
      Menu(tt("position.label")) {
        ForEach(TasksPositions.presets, id: \.self) { preset in
          Button {
            Task { await setPosition(profile, preset) }
          } label: {
            if profile.jobTitle == preset { Label(preset, systemImage: "checkmark") } else { Text(preset) }
          }
        }
        Button(tt("position.custom")) { customFor = profile }
        if profile.jobTitle?.isEmpty == false {
          Button(tt("position.clear"), role: .destructive) { Task { await setPosition(profile, nil) } }
        }
      }
      if !me {
        Button(tt("team.removeTwoStep"), role: .destructive) { askRemoveTwoStep(profile) }
      }
    } label: {
      HStack(spacing: 4) {
        Text(tt("role.\(profile.role.rawValue)"))
        IconView(.chevronDown, size: 12)
      }
      .font(.web(12, .medium))
      .foregroundStyle(palette.slate(700))
      .padding(.horizontal, 10)
      .frame(height: 30)
      .glassButtonLabel(.capsule)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .accessibilityLabel(Text(tt("team.actionsFor", ["name": profile.displayName])))
  }

  private func load() async {
    await model.tasks.refresh()
    guard isAdmin, let repo = model.tasks.repository else { return }
    invites = (try? await repo.invites()) ?? invites
  }

  private func setRole(_ profile: TasksProfile, _ role: TasksRole) async {
    guard role != profile.role, let repo = model.tasks.repository else { return }
    // `requireAdmin`: roles wait for two-step sign-in, as on the website.
    guard twoStep else {
      model.show(TasksActionError("action.needsTwoStep"))
      return
    }
    do {
      try await repo.setRole(userId: profile.id, role: role)
      Haptics.play(.success)
      model.confirm(tt("team.roleUpdated"))
      await model.tasks.refresh()
    } catch {
      model.show(error)
    }
  }

  private func setPosition(_ profile: TasksProfile, _ title: String?) async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.setPosition(userId: profile.id, jobTitle: title)
      Haptics.play(.success)
      model.confirm(title?.isEmpty == false ? tt("position.updated") : tt("position.cleared"))
      await model.tasks.refresh()
    } catch {
      model.show(error)
    }
  }

  private func askRemoveTwoStep(_ profile: TasksProfile) {
    confirm = AwConfirm(
      title: tt("team.removeTwoStepTitle"), description: tt("team.removeTwoStepBody", ["name": profile.displayName]),
      confirmLabel: tt("team.removeTwoStep"), cancelLabel: tt("common.cancel"), danger: true
    ) {
      Task {
        guard let repo = model.tasks.repository else { return }
        guard twoStep else {
          model.show(TasksActionError("action.needsTwoStep"))
          return
        }
        do {
          let removed = try await repo.removeTwoStep(userId: profile.id)
          model.confirm(
            removed > 0
              ? tt("team.twoStepRemoved", ["name": profile.displayName])
              : tt("team.twoStepNone", ["name": profile.displayName]))
        } catch {
          model.show(error)
        }
      }
    }
  }

  private func withdraw(_ invite: TasksInvite) async {
    guard let repo = model.tasks.repository, withdrawing == nil else { return }
    // `requireAdmin`: managing the team waits for two-step sign-in, as on the website.
    guard twoStep else {
      model.show(TasksActionError("action.needsTwoStep"))
      return
    }
    withdrawing = invite.email
    defer { withdrawing = nil }
    do {
      try await repo.withdrawInvite(email: invite.email)
      invites.removeAll { $0.email == invite.email }
      model.confirm(tt("team.withdrawn", ["email": invite.email]))
    } catch {
      model.show(error)
    }
  }
}

/// "Add a teammate": their name, Maham One email and role; then Invited, or
/// Already on the team.
private struct TasksAddTeammateSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var name = ""
  @State private var email = ""
  @State private var role: TasksRole = .member
  @State private var sending = false
  @State private var result: (status: String, email: String)?
  /// `FormError` and each field's `FieldError`, shown in the form as the website's dialog does.
  @State private var formError: String?
  @State private var fieldErrors: [String: String] = [:]

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if let result {
            WebEmptyState(
              icon: result.status == "already" ? .userRoundCheck : .mailCheck,
              title: result.status == "already" ? tt("team.already") : tt("team.invited"),
              description: result.status == "already"
                ? tt("team.alreadyDesc", ["email": result.email]) : tt("team.invitedDesc", ["email": result.email])
            ) {
              HStack(spacing: 8) {
                WebButton(tt("team.addAnother"), variant: .outline) {
                  self.result = nil
                  name = ""
                  email = ""
                  role = .member
                  formError = nil
                  fieldErrors = [:]
                }
                WebButton(tt("common.done")) { dismiss() }
              }
            }
          } else {
            Text(tt("team.addDesc")).font(.web(14)).foregroundStyle(palette.slate(500))
            if let formError { AwFormError(text: formError) }
            Field(tt("auth.fullName"), error: fieldErrors["fullName"].map { tt($0) }) {
              TextInput(text: $name, placeholder: tt("team.namePlaceholder"), contentType: .name)
            }
            Field(tt("auth.email"), error: fieldErrors["email"].map { tt($0) }) {
              TextInput(
                text: $email, placeholder: tt("team.emailPlaceholder"), keyboard: .emailAddress,
                contentType: .emailAddress)
            }
            Field(tt("team.role")) {
              VStack(spacing: 8) {
                // `USER_ROLES`' order.
                ForEach([TasksRole.admin, .manager, .member], id: \.self) { option in
                  Button {
                    Haptics.play(.selection)
                    role = option
                  } label: {
                    HStack(alignment: .top, spacing: 10) {
                      IconView(role == option ? .circleDot : .circle, size: 18)
                        .foregroundStyle(role == option ? palette.primary(600) : palette.slate(400))
                      VStack(alignment: .leading, spacing: 2) {
                        Text(tt("role.\(option.rawValue)")).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
                        Text(tt("role.\(option.rawValue).description")).font(.web(12)).foregroundStyle(palette.slate(500))
                      }
                      .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(
                      role == option ? palette.primary(50) : palette.surface,
                      in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
                    )
                    .overlay(
                      RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
                        .strokeBorder(role == option ? palette.primary(300) : palette.slate(200)))
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .accessibilityAddTraits(role == option ? .isSelected : [])
                }
              }
            }
            WebButton(sending ? tt("team.inviting") : tt("team.invite"), loading: sending) {
              Task { await invite() }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
          }
        }
        .padding(20)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(tt("team.addTitle"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(tt("common.cancel")) { dismiss() }
        }
      }
    }
  }

  private func invite() async {
    guard let repo = model.tasks.repository, !sending else { return }
    // `addTeamMember`: the fields first ("Check the fields below." and each field's problem),
    // then two-step sign-in (`requireAdmin`), then the server.
    let problems = TasksNewMember.problems(fullName: name, email: email)
    fieldErrors = problems
    guard problems.isEmpty else {
      formError = tt("action.checkFields")
      return
    }
    guard model.session?.signedInWithSecondStep ?? false else {
      formError = tt("action.needsTwoStep")
      return
    }
    formError = nil
    sending = true
    defer { sending = false }
    do {
      let status = try await repo.addTeammate(email: email, fullName: name, role: role)
      Haptics.play(.success)
      result = (status, email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    } catch {
      formError = model.message(for: error)
    }
  }
}

/// A position typed in full (up to 60 characters).
private struct TasksCustomPositionSheet: View {
  let profile: TasksProfile
  let onSave: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var text = ""

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 16) {
        Field(tt("position.typeCustom")) {
          TextInput(text: $text, placeholder: tt("position.typePlaceholder"))
        }
        Spacer(minLength: 0)
      }
      .padding(20)
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(profile.displayName)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(tt("common.cancel")) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(tt("common.save")) {
            onSave(String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(TasksPositions.maxLength)))
            dismiss()
          }
          .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .presentationDetents([.height(220)])
    .onAppear { text = profile.jobTitle ?? "" }
  }
}

/// The person menu's "View profile" (person-menu.tsx): role, position and
/// email; copy the email, write to them, or see their open tasks.
struct TasksPersonSheet: View {
  let profile: TasksProfile
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @Environment(\.palette) private var palette
  @State private var starting = false

  /// Their private conversation (started if new), over the messages list.
  private func message() async {
    guard let repo = model.tasks.repository, let me = model.tasks.me, !starting else { return }
    starting = true
    defer { starting = false }
    do {
      let id = try await repo.startConversation(with: profile.id, me: me.id)
      dismiss()
      router.go(.messages)
      router.push(.thread(id))
    } catch {
      model.show(error)
    }
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          HStack(spacing: 12) {
            AvatarView(profile: profile, size: 56)
            VStack(alignment: .leading, spacing: 2) {
              Text(profile.displayName).font(.web(18, .semibold)).foregroundStyle(palette.slate(900))
              if profile.id == model.tasks.me?.id {
                Text(tt("person.you")).font(.web(12)).foregroundStyle(palette.slate(500))
              }
            }
          }
          VStack(alignment: .leading, spacing: 10) {
            line(tt("person.role"), tt("role.\(profile.role.rawValue)"))
            line(tt("person.position"), profile.jobTitle?.isEmpty == false ? profile.jobTitle! : tt("person.noPosition"))
            line(tt("person.email"), profile.email)
            // person-profile-dialog.tsx: a day, not a moment ("1 December 2026").
            if let joined = profile.createdAt {
              line(
                tt("person.joined"),
                joined.formatted(Date.FormatStyle(locale: TasksWhen.locale).day().month(.wide).year()))
            }
          }
          .padding(16)
          .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous).strokeBorder(palette.slate(200)))
          FlowLayout(spacing: 8, lineSpacing: 8) {
            // person-menu.tsx's "Message privately": the conversation with them, here.
            if profile.id != model.tasks.me?.id {
              WebButton(tt("person.messagePrivately"), icon: .messageSquare, size: .sm, loading: starting) {
                Task { await message() }
              }
            }
            WebButton(tt("person.copyEmail"), icon: .copy, variant: .outline, size: .sm) {
              UIPasteboard.general.string = profile.email
              Haptics.play(.success)
              model.confirm(tt("person.emailCopied"))
            }
            WebButton(tt("person.emailThem"), icon: .mail, variant: .outline, size: .sm) {
              if let url = URL(string: "mailto:\(profile.email)") { openURL(url) }
            }
          }
        }
        .padding(20)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(tt("person.viewProfile"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(tt("common.close")) { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }

  private func line(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.web(12)).foregroundStyle(palette.slate(500))
      Text(value).font(.web(14)).foregroundStyle(palette.slate(900)).textSelection(.enabled)
    }
  }
}
