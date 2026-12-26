import MahamKit
import SwiftUI
import UIKit

// Settings → Team (src/pages/settings/team.tsx): everyone in the company
// with their role, the owner's limits on each (Permissions), invitations
// by link, handing the company to another member, leaving it, or deleting
// it for everyone. Each change is the database's own function, called as
// the signed-in person; the server checks who may (MahamKit CloudTeam).

struct SwTeamSection: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  /// The company's layout of apps (`useApps`): the role card and the limits name its apps.
  @Environment(SuiteState.self) private var suite
  @Environment(\.palette) private var palette
  @State private var members: [TeamMember]?
  @State private var invites: [TeamInvite] = []
  @State private var access: [MemberAccess] = []
  @State private var ownerOnly = false
  @State private var error = ""
  @State private var created: TeamInvite?
  @State private var editing: TeamMember?
  @State private var transferring = false
  @State private var confirm: AwConfirm?
  @State private var version = 0

  private var role: MemberRole? { SuRole(model).role }
  private var manage: Bool { Roles.canManageTeam(role) }
  private var owner: Bool { Roles.isSuperAdmin(role) }
  /// The Super Admin's controls, once the server has them.
  private var superAdmin: Bool { model.one.cloud?.has("super_admin") ?? false }
  private var userId: String { model.session?.user.id ?? "" }
  private var name: String { model.one.company.map { localName($0) } ?? (model.business.company?.name ?? "") }
  private var grantable: [MemberRole] { Roles.grantableRoles(role, ownerOnly: ownerOnly) }

  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      membersCard
      if superAdmin && owner { superAdminCard }
      // The owner and admins split Maham Books, or put it back.
      SwAppLayoutCard()
      SwRoleAccessCard(mine: role, layout: suite.layout)
      if manage {
        SwInviteForm(roles: grantable, ownerOnly: ownerOnly && !owner) { invite in
          created = invite
          version += 1
        }
      }
      if let created {
        SwInviteLinkCard(invite: created, url: link(created), company: name) { self.created = nil }
      }
      if manage && !invites.isEmpty { invitesCard }
      leaveCard
    }
    .task(id: version) { await load() }
    .sheet(item: $editing) { member in
      Group {
        SwMemberPermissionsSheet(
          member: member, access: accessOf(member.userId), otherApprovers: approversBesides(member.userId),
          layout: suite.layout
        ) { permissions, canApprove in
          await act(t("Permissions saved")) { api, company in
            try await api.setMemberPermissions(
              company: company, user: member.userId, permissions: permissions, canApprove: canApprove)
          }
        }
      }
      .ownPage()
    }
    .sheet(isPresented: $transferring) {
      Group {
        SwTransferSheet(members: (members ?? []).filter { $0.userId != userId }) { member in
          await act(t("{name} is now the owner", ["name": member.label])) { api, company in
            try await api.transferOwnership(company: company, user: member.userId)
          }
        }
      }
      .ownPage()
    }
    .awConfirm($confirm)
  }

  // MARK: Loading and changing

  private func load() async {
    guard let api = model.one.teamAPI, let company = model.one.companyId else { return }
    do {
      let team = try await api.companyTeam(company: company)
      let pending = manage ? try await api.listInvites(company: company) : []
      let rows = superAdmin ? try await api.teamPermissions(company: company) : nil
      let mine = superAdmin ? try await api.myPermissions(company: company) : nil
      members = team
      invites = pending
      access = rows ?? []
      ownerOnly = mine?.seniorRolesOwnerOnly ?? false
      error = ""
      // What this iPhone applies as the person works, fresh from the cloud (`notePermissions`).
      if let mine { await model.one.notePermissions(mine, companyId: company, userId: userId) }
    } catch {
      if members == nil { members = [] }
      self.error = SwTeamWords.message(error)
    }
  }

  /// `act(work, done)`: the change, its toast, and the team read again.
  @discardableResult
  private func act(_ done: String, _ work: (SupabaseCloudAPI, String) async throws -> Void) async -> Bool {
    guard let api = model.one.teamAPI, let company = model.one.companyId else { return false }
    do {
      try await work(api, company)
      model.confirm(done)
      version += 1
      return true
    } catch {
      model.toast = Toast(kind: .error, message: SwTeamWords.message(error))
      return false
    }
  }

  private func accessOf(_ id: String) -> MemberAccess? { access.first { $0.userId == id } }

  private func approversBesides(_ id: String) -> Int {
    (members ?? []).filter {
      $0.userId != id && $0.role != .owner && Roles.isApprover($0.role, accessOf($0.userId)?.canApprove)
    }.count
  }

  private func link(_ invite: TeamInvite) -> String {
    let user = model.session?.user
    let by = (user?.fullName ?? "").isEmpty ? (user?.email ?? "") : (user?.fullName ?? "")
    return InviteLinks.url(token: invite.token, company: name, by: by, email: invite.email, role: invite.role)
  }

  // MARK: Members

  private var membersCard: some View {
    SwSettingsCard(t("Team"), description: t("Everyone here works on {company} from their own device.", ["company": name])) {
      if !error.isEmpty {
        Text(error).font(.web(14)).foregroundStyle(palette[.red(700)])
      }
      if let members {
        VStack(spacing: 0) {
          ForEach(Array(members.enumerated()), id: \.element.userId) { index, member in
            if index > 0 { Divider().overlay(palette.slate(100)) }
            memberRow(member)
          }
        }
      } else {
        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
      }
    }
  }

  private func memberRow(_ member: TeamMember) -> some View {
    let me = member.userId == userId
    let memberAccess = accessOf(member.userId)
    let limited = !(memberAccess?.permissions.apps.isEmpty ?? true)
    let approves = member.role != .owner && Roles.isApprover(member.role, memberAccess?.canApprove)
    let canEdit = manage && !me && Roles.canChangeMember(role, member.role, ownerOnly: ownerOnly)
    return VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 12) {
        Avatar(email: member.fullName.isEmpty ? member.email : member.fullName)
        VStack(alignment: .leading, spacing: 2) {
          FlowLayout(spacing: 6, lineSpacing: 4) {
            Text(member.label).font(.web(16, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
            if me { Badge(t("You"), tone: .blue) }
            if approves { Badge(t("Can approve"), tone: .green) }
            if limited { Badge(t("Limited access"), tone: .amber) }
          }
          Text(member.email)
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
            .lineLimit(1)
            .environment(\.layoutDirection, .leftToRight)
        }
        Spacer(minLength: 0)
        if !canEdit {
          Badge(
            member.role == .owner && superAdmin ? t("Owner (Super Admin)") : t(member.role.title),
            tone: member.role == .owner ? .violet : .gray)
        }
      }
      if canEdit || (superAdmin && owner && member.role != .owner) {
        FlowLayout(spacing: 8, lineSpacing: 8) {
          if superAdmin && owner && member.role != .owner {
            WebButton(t("Permissions"), icon: .slidersHorizontal, variant: .outline, size: .sm) { editing = member }
              .accessibilityLabel(Text(t("Permissions of {name}", ["name": member.label])))
          }
          if canEdit {
            Select(
              selection: Binding(
                get: { member.role },
                set: { next in
                  guard next != member.role else { return }
                  Task {
                    await act(t("Role changed")) { api, company in
                      try await api.setMemberRole(company: company, user: member.userId, role: next)
                    }
                  }
                }),
              options: grantable.map { SelectOption($0, t($0.title)) }
            )
            .frame(width: 160)
            .accessibilityLabel(Text(t("Role of {name}", ["name": member.label])))
            WebButton(t("Remove"), icon: .trash2, variant: .ghost, size: .sm) { askRemove(member) }
              .accessibilityLabel(Text(t("Remove {name}", ["name": member.label])))
          }
        }
        .padding(.leading, 48)
      }
    }
    .padding(.vertical, 12)
  }

  private func askRemove(_ member: TeamMember) {
    confirm = AwConfirm(
      title: t("Remove {name}?", ["name": member.label]),
      description: t("They lose access to {company} at once. What they recorded stays.", ["company": name]),
      confirmLabel: t("Remove"), danger: true
    ) {
      Task {
        await act(t("{name} was removed", ["name": member.label])) { api, company in
          try await api.removeMember(company: company, user: member.userId)
        }
      }
    }
  }

  // MARK: The owner's rule

  private var superAdminCard: some View {
    SwSettingsCard(
      t("Super Admin"),
      description: t(
        "As the owner of {company} you are its Super Admin: you decide who does what. To make someone else Super Admin, transfer ownership to them below.",
        ["company": name])
    ) {
      Switch(
        t("Only the owner makes admins and accountants"),
        description: t(
          "Admins still invite and remove staff and viewers. Turning this on cancels invitations as admin or accountant that others made."
        ),
        isOn: Binding(
          get: { ownerOnly },
          set: { on in
            Task {
              await act(t("Team rules saved")) { api, company in
                try await api.setTeamRules(company: company, seniorRolesOwnerOnly: on)
              }
            }
          }))
      Text(
        t(
          "Use Permissions next to a member to make an app view only or turn it off for them, and to let up to two admins or accountants approve."
        )
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  // MARK: Invitations

  private var invitesCard: some View {
    SwSettingsCard(
      t("Pending invitations"),
      description: t("Links work once, for 7 days, and only for the address they were made for.")
    ) {
      VStack(spacing: 0) {
        ForEach(Array(invites.enumerated()), id: \.element.id) { index, invite in
          if index > 0 { Divider().overlay(palette.slate(100)) }
          inviteRow(invite)
        }
      }
    }
  }

  private func inviteRow(_ invite: TeamInvite) -> some View {
    let expired = (SuDates.moment(invite.expiresAt) ?? .distantFuture) < Date()
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 12) {
        IconView(.mail, size: 20).foregroundStyle(palette.slate(400))
        VStack(alignment: .leading, spacing: 2) {
          Text(invite.email)
            .font(.web(16, .medium))
            .foregroundStyle(palette.slate(900))
            .lineLimit(1)
            .environment(\.layoutDirection, .leftToRight)
          Text(
            t(invite.role.title) + " · "
              + (expired
                ? t("Expired")
                : t("Until {date}", ["date": model.one.format.date(String(invite.expiresAt.prefix(10)))]))
          )
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
        }
        Spacer(minLength: 0)
      }
      FlowLayout(spacing: 8, lineSpacing: 8) {
        if !expired {
          WebButton(t("Copy link"), icon: .copy, variant: .outline, size: .sm) {
            UIPasteboard.general.string = link(invite)
            model.confirm(t("Link copied"))
          }
        }
        // With the owner's switch on, an invitation as admin or accountant is the owner's to cancel.
        if grantable.contains(invite.role) {
          WebButton(t("Cancel invitation"), variant: .ghost, size: .sm) {
            Task {
              await act(t("Invitation cancelled")) { api, _ in try await api.revokeInvite(id: invite.id) }
            }
          }
        } else {
          Text(t("Only the owner cancels this invitation."))
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
        }
      }
      .padding(.leading, 32)
    }
    .padding(.vertical, 12)
  }

  // MARK: Leaving, handing over, deleting

  private var leaveCard: some View {
    SwSettingsCard(t("Leave or delete")) {
      if role == .owner {
        SwTeamRow(
          title: t("Transfer ownership"), description: t("Make another member the owner. You become an admin.")
        ) {
          WebButton(t("Transfer ownership"), icon: .crown, variant: .outline) { transferring = true }
            .disabled((members?.count ?? 0) < 2)
        }
        SwTeamRow(
          title: t("Delete company"),
          description: t("Deletes the company and everything in it from the cloud, for everyone.")
        ) {
          WebButton(t("Delete company"), icon: .trash2, variant: .danger) { askDelete() }
        }
      } else {
        SwTeamRow(title: t("Leave company"), description: t("You stop seeing this company. It stays with the team.")) {
          WebButton(t("Leave company"), icon: .doorOpen, variant: .outline) { askLeave() }
        }
      }
    }
  }

  /// What waits to be sent from this iPhone (`unsentWarning`).
  private var unsentWarning: String? {
    let count = model.one.unsentCount
    guard count > 0 else { return nil }
    return tp(
      count, "{count} change has not reached the cloud yet and will be lost. Sync first if you can.",
      "{count} changes have not reached the cloud yet and will be lost. Sync first if you can.")
  }

  private func askLeave() {
    let company = model.one.companyId ?? ""
    var description = t(
      "You will no longer see this company. Its copy is removed from this device; it stays in the cloud for the team.")
    if let unsentWarning { description += "\n\n" + unsentWarning }
    confirm = AwConfirm(
      title: t("Leave {company}?", ["company": name]), description: description, confirmLabel: t("Leave company"),
      danger: true
    ) {
      Task {
        guard let api = model.one.teamAPI else { return }
        let left = name
        do {
          try await api.removeMember(company: company, user: userId)
          await model.forgetCompany(company)
          model.confirm(t("You left {company}.", ["company": left]))
          // `navigate('/')`: home, in the company that opens next.
          router.push(.home)
        } catch {
          model.toast = Toast(kind: .error, message: SwTeamWords.message(error))
        }
      }
    }
  }

  private func askDelete() {
    let company = model.one.companyId ?? ""
    confirm = AwConfirm(
      title: t("Delete {company} for everyone?", ["company": name]),
      description: t(
        "The company, all its records and files are deleted from the cloud at once, for every member, and from this device. Download a backup first if you may need them. This cannot be undone."
      ),
      confirmLabel: t("Delete company"), danger: true
    ) {
      Task {
        guard let api = model.one.teamAPI, let files = model.one.storageFiles else { return }
        let deleted = name
        do {
          try await api.deleteCompany(company: company, files: files)
          await model.forgetCompany(company)
          model.confirm(t("{name} deleted", ["name": deleted]), haptic: .delete)
          router.push(.home)
        } catch {
          model.toast = Toast(kind: .error, message: SwTeamWords.message(error))
          // Refused: this device's idea of the role may be out of date (ownership moved on).
          if (error as? CloudError)?.code == .permission { await model.business.refresh() }
        }
      }
    }
  }
}

/// `Row`: a title and description, its action beside or below.
private struct SwTeamRow<Action: View>: View {
  let title: String
  let description: String
  @ViewBuilder let action: () -> Action
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.web(16, .medium)).foregroundStyle(palette.slate(900))
        Text(description).font(.web(14)).foregroundStyle(palette.slate(500)).fixedSize(horizontal: false, vertical: true)
      }
      action()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// The web's words for what the cloud answered (`cloudErrorMessage`).
enum SwTeamWords {
  static func message(_ error: Error) -> String {
    guard let cloud = error as? CloudError else { return t("Something went wrong. Try again in a moment.") }
    let own = ["Only the owner can delete the company.", "Some files could not be removed from the cloud. Try again."]
    if own.contains(cloud.detail) { return t(cloud.detail) }
    switch cloud.code {
    case .offline: return t("No connection. Changes are kept on this device and sync when you are back online.")
    case .auth: return t("Your session has ended. Sign in again to sync.")
    case .permission: return t("Your role does not allow this change.")
    case .notMember: return t("You are no longer a member of this company.")
    case .invalid: return t("The cloud did not accept this change.")
    case .limit: return t("You have reached the limit for this account.")
    case .alreadyMember: return t("This person is already a member.")
    case .inviteInvalid: return t("This invitation link is not valid.")
    case .inviteRevoked: return t("This invitation was cancelled. Ask for a new one.")
    case .inviteUsed: return t("This invitation has already been used.")
    case .inviteExpired: return t("This invitation has expired. Ask for a new one.")
    case .inviteWrongEmail: return t("This invitation is for another email address.")
    case .emailUnconfirmed: return t("Confirm your email address first.")
    case .serverOutdated:
      return t("The cloud needs the latest database script first. Ask the owner of the company to run it.")
    default: return t("The cloud is not answering right now. We will try again.")
    }
  }
}

// MARK: Inviting

/// `InviteForm`: an address and a role; the link is made by the cloud.
private struct SwInviteForm: View {
  let roles: [MemberRole]
  let ownerOnly: Bool
  let onCreated: (TeamInvite) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var email = ""
  @State private var chosen: MemberRole = .accountant
  @State private var busy = false
  @State private var error = ""

  /// The owner's rule may arrive after the form: never offer a role they can't give.
  private var role: MemberRole { roles.contains(chosen) ? chosen : (roles.first ?? .staff) }

  var body: some View {
    SwSettingsCard(
      t("Invite someone"),
      description: t("You get a link to send them by WhatsApp or email. They sign in with this address to join.")
    ) {
      Field(t("Email")) {
        TextInput(
          text: $email, placeholder: "name@example.com", keyboard: .emailAddress, contentType: .emailAddress,
          submitLabel: .send
        ) { submit() }
        .environment(\.layoutDirection, .leftToRight)
      }
      Field(t("Role")) {
        Select(
          selection: Binding(get: { role }, set: { chosen = $0 }),
          options: roles.map { SelectOption($0, t($0.title)) })
      }
      Text(t(SwRoles.description(role))).font(.web(14)).foregroundStyle(palette.slate(500))
      if ownerOnly {
        Text(t("Only the owner invites admins and accountants.")).font(.web(14)).foregroundStyle(palette.slate(500))
      }
      if !error.isEmpty {
        Text(error).font(.web(14)).foregroundStyle(palette[.red(700)])
      }
      HStack {
        Spacer(minLength: 0)
        WebButton(t("Create invitation link"), icon: .userPlus, loading: busy) { submit() }
      }
    }
  }

  private func submit() {
    error = ""
    let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
    guard DcSend.isValidEmail(address) else {
      error = t("Check the email address.")
      return
    }
    guard let api = model.one.teamAPI, let company = model.one.companyId, !busy else { return }
    let as_ = role
    busy = true
    Task {
      defer { busy = false }
      do {
        let invite = try await api.createInvite(company: company, email: address, role: as_)
        email = ""
        onCreated(invite)
      } catch {
        self.error = SwTeamWords.message(error)
      }
    }
  }
}

/// `InviteLink`: the link, copied or sent by WhatsApp or email.
private struct SwInviteLinkCard: View {
  let invite: TeamInvite
  let url: String
  let company: String
  let onDone: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.openURL) private var openURL
  @Environment(\.palette) private var palette
  @State private var copied = false

  var body: some View {
    let text = t("Join {company} on Maham One as {role}:", ["company": company, "role": t(invite.role.title)])
    SwSettingsCard(
      t("Invitation link ready"),
      description: t("Send it to {email}. It works once, for 7 days.", ["email": invite.email])
    ) {
      HStack(spacing: 8) {
        IconView(.link2, size: 16).foregroundStyle(palette.slate(400))
        Text(url)
          .font(.web(14))
          .foregroundStyle(palette.slate(700))
          .lineLimit(2)
          .truncationMode(.middle)
          .textSelection(.enabled)
          .accessibilityLabel(Text(t("Invitation link")))
      }
      .environment(\.layoutDirection, .leftToRight)
      .padding(8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.slate(50), in: RoundedRectangle(cornerRadius: 8))
      .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(200), lineWidth: 1))
      FlowLayout(spacing: 8, lineSpacing: 8) {
        WebButton(copied ? t("Copied") : t("Copy link"), icon: copied ? .check : .copy) {
          UIPasteboard.general.string = url
          copied = true
          model.confirm(t("Link copied"))
        }
        WebButton(t("Send by WhatsApp"), icon: .messageCircle, variant: .outline) {
          if let link = DcSend.whatsappURL("", "\(text)\n\(url)") { openURL(link) }
        }
        WebButton(t("Send by email"), icon: .mail, variant: .outline) {
          let subject = t("Invitation to {company}", ["company": company])
          if let link = CtEmail.mailto(to: [invite.email], subject: subject, body: "\(text)\n\n\(url)") {
            openURL(link)
          }
        }
        WebButton(t("Done"), variant: .ghost) { onDone() }
      }
    }
  }
}

/// `ROLE_DESCRIPTIONS`.
enum SwRoles {
  static func description(_ role: MemberRole) -> String {
    switch role {
    case .owner: "Everything, including the team and deleting the company."
    case .admin: "Everything except deleting the company. Manages the team."
    case .accountant: "All books and payroll. No team management."
    case .staff: "Sales, purchases, cheques and stock. No payroll or accounting setup."
    case .viewer: "Can look at everything except payroll, and change nothing."
    }
  }

  /// `roleAccess(app, role)`: what a role may do in an app before any limits.
  static func access(_ app: Roles.CoreApp, _ role: MemberRole?) -> Roles.AppAccess {
    let manifest: SuiteApp =
      switch app {
      case .books: SuiteManifests.books
      case .people: SuiteManifests.people
      case .crm: SuiteManifests.crm
      case .compliance: SuiteManifests.compliance
      }
    switch manifest.access[AccessKey(role)] ?? .hidden {
    case .hidden: return .noAccess
    case .view: return .view
    case .edit: return .edit
    case .manage: return .manage
    }
  }

  /// `ACCESS_LABELS`.
  static func label(_ access: Roles.AppAccess) -> String {
    switch access {
    case .noAccess: t("No access")
    case .view: t("View only")
    case .edit: t("Works in it")
    case .manage: t("Full access")
    }
  }
}

// MARK: The owner's limits

/// `MemberPermissionsDialog`: app by app, the role's access or less, and whether they approve.
private struct SwMemberPermissionsSheet: View {
  let member: TeamMember
  let access: MemberAccess?
  let otherApprovers: Int
  /// In the split layout, Books' limit is also Maham Sales' and Maham Inventory's.
  let layout: SuiteLayout
  let onSave: (Roles.Permissions, Bool) async -> Bool
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var chosen: [Roles.CoreApp: Roles.AppAccess] = [:]
  @State private var approve = false
  @State private var busy = false
  @State private var loaded = false

  private var mayApprove: Bool { member.role == .admin || member.role == .accountant }
  private var full: Bool {
    otherApprovers >= Roles.maxApprovers && !Roles.isApprover(member.role, access?.canApprove)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(
            t(
              "As {role}, with the limits you set here. Limits only take away from the role, and the cloud applies them to what they save.",
              ["role": t(member.role.title)])
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          VStack(spacing: 0) {
            ForEach(Roles.limitApps, id: \.self) { app in
              appRow(app)
              Divider().overlay(palette.slate(100))
            }
          }
          Text(t("Settings, files and activity follow the role. What is already on their device stays there."))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
          if mayApprove {
            Switch(
              t("Can approve"),
              description: full && !approve
                ? t("Two members already approve besides you. Turn one of them off first.")
                : t("Decides approval requests besides you, and sees what they are about. Up to two members."),
              isOn: $approve
            )
            .disabled(full && !approve)
          }
          HStack(spacing: 8) {
            Spacer(minLength: 0)
            WebButton(t("Cancel"), variant: .outline) { dismiss() }
            WebButton(t("Save"), loading: busy) { save() }
          }
        }
        .padding(20)
      }
      .navigationTitle(t("What {name} can do", ["name": member.label]))
      .navigationBarTitleDisplayMode(.inline)
    }
    .onAppear {
      guard !loaded else { return }
      loaded = true
      chosen = access?.permissions.apps ?? [:]
      approve = Roles.isApprover(member.role, access?.canApprove)
    }
  }

  private func appRow(_ app: Roles.CoreApp) -> some View {
    let base = SwRoles.access(app, member.role)
    let choices = Roles.limitChoices(app, base)
    let current = chosen[app].flatMap { choices.contains($0) ? $0 : nil }
    let shown = Roles.lowerAccess(base, current)
    return HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(SwAppTitles.title(app, layout: layout)).font(.web(16, .medium)).foregroundStyle(palette.slate(900))
        Text(SwRoles.label(shown)).font(.web(12)).foregroundStyle(palette.slate(500))
      }
      Spacer(minLength: 0)
      if choices.isEmpty {
        Text(t("As the role")).font(.web(14)).foregroundStyle(palette.slate(500))
      } else {
        Select(
          selection: Binding(
            get: { current?.rawValue ?? "role" },
            set: { chosen[app] = $0 == "role" ? nil : Roles.AppAccess(rawValue: $0) }),
          options: [SelectOption("role", t("As the role: {access}", ["access": SwRoles.label(base)]))]
            + choices.map { SelectOption($0.rawValue, SwRoles.label($0)) }
        )
        .frame(maxWidth: 220)
        .accessibilityLabel(Text(t("Access to {app}", ["app": SwAppTitles.title(app, layout: layout)])))
      }
    }
    .padding(.vertical, 12)
  }

  /// `chosenPermissions(role, chosen)`: only limits below the role's own access.
  private func save() {
    var apps: [Roles.CoreApp: Roles.AppAccess] = [:]
    for app in Roles.limitApps {
      if let limit = chosen[app], Roles.limitChoices(app, SwRoles.access(app, member.role)).contains(limit) {
        apps[app] = limit
      }
    }
    busy = true
    Task {
      let saved = await onSave(Roles.Permissions(apps: apps), mayApprove && approve)
      busy = false
      if saved { dismiss() }
    }
  }
}

/// `limitTitle(app, apps, language)`: the apps of the company's layout
/// that follow a limit (of the owner, or a company link's box), by name:
/// in the split layout Books' is "Maham Sales · Maham Books · Maham
/// Inventory"; each app its own name otherwise.
enum SwAppTitles {
  @MainActor static func title(_ app: Roles.CoreApp, layout: SuiteLayout) -> String {
    SuiteManifests.apps(layout)
      .filter { Roles.limitApp(of: Roles.App($0.id)) == app }
      .map { localName($0.name, $0.nameAr) }
      .joined(separator: " · ")
  }
}

// MARK: Handing over

/// `TransferDialog`: the new owner, picked from the other members.
private struct SwTransferSheet: View {
  let members: [TeamMember]
  let onTransfer: (TeamMember) async -> Bool
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var chosen = ""
  @State private var busy = false

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 16) {
        Text(t("The new owner can delete the company and manage everyone. You become an admin."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
        Field(t("New owner")) {
          Select(
            selection: $chosen,
            options: [SelectOption("", t("Select…"))]
              + members.map { SelectOption($0.userId, $0.fullName.isEmpty ? $0.email : "\($0.fullName) (\($0.email))") })
        }
        HStack(spacing: 8) {
          Spacer(minLength: 0)
          WebButton(t("Cancel"), variant: .outline) { dismiss() }
          WebButton(t("Transfer ownership"), loading: busy) {
            guard let member = members.first(where: { $0.userId == chosen }) else { return }
            busy = true
            Task {
              _ = await onTransfer(member)
              busy = false
              dismiss()
            }
          }
          .disabled(chosen.isEmpty)
        }
        Spacer(minLength: 0)
      }
      .padding(20)
      .navigationTitle(t("Transfer ownership"))
      .navigationBarTitleDisplayMode(.inline)
    }
    .presentationDetents([.medium])
  }
}

// MARK: What each role opens

/// `AccessGrid`: which apps each role opens, and what it can do there, in
/// the company's layout (six apps once it split Books).
struct SwRoleAccessCard: View {
  let mine: MemberRole?
  let layout: SuiteLayout
  @Environment(\.palette) private var palette

  private static let roles: [MemberRole] = [.owner, .admin, .accountant, .staff, .viewer]

  var body: some View {
    SwSettingsCard(t("What each role can open"), description: t("Which apps each role opens, and what it can do there.")) {
      VStack(spacing: 0) {
        ForEach(Array(SuiteManifests.apps(layout).enumerated()), id: \.element.id) { index, app in
          if index > 0 { Divider().overlay(palette.slate(100)) }
          VStack(alignment: .leading, spacing: 6) {
            Text(localName(app.name, app.nameAr)).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
            FlowLayout(spacing: 6, lineSpacing: 6) {
              ForEach(Self.roles, id: \.self) { role in
                // `appAccess(app.id, role)`: the role's own, with no limits of the owner.
                let access = OwnerLimits.access(app.id, role: role, limits: Roles.Permissions()).appAccess
                Text("\(t(role.title)): \(SwRoles.label(access))")
                  .font(.web(12, role == mine ? .semibold : .regular))
                  .foregroundStyle(access == .noAccess ? palette.slate(400) : palette.slate(700))
                  .padding(.horizontal, 8)
                  .padding(.vertical, 3)
                  .background(role == mine ? palette.primary(50) : palette.slate(50), in: Capsule())
              }
            }
          }
          .padding(.vertical, 10)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
  }
}
