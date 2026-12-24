import MahamKit
import SwiftUI

// Settings → Companies (src/pages/settings/companies.tsx): the companies on
// this account, switched to or added, those the person owns (and so is
// Super Admin of) with their teams and the requests waiting for approval,
// and the employee search across companies.

struct SwCompaniesSection: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite
  @Environment(\.palette) private var palette
  @State private var owned: [OwnedCompany]?
  /// The other companies where the person sees employees, with their switch; nil until read.
  @State private var searched: [PeGroupCompany]?
  /// The other companies the cloud couldn't be asked about the last time (offline, a timeout).
  @State private var unread: [String] = []
  @State private var rereading = false
  /// "Discard unsaved changes?" before another company opens over a form with changes.
  @State private var confirm: AwConfirm?

  var body: some View {
    let current = model.business.company?.id
    VStack(alignment: .leading, spacing: 24) {
      SwSettingsCard(
        t("Companies"), description: t("Run several businesses or brands, each with its own clients, numbering and branding.")
      ) {
        WebButton(t("Add company"), icon: .plus, size: .sm) { router.push(.setup) }
        VStack(spacing: 0) {
          ForEach(Array(model.business.companies.enumerated()), id: \.element.id) { index, company in
            if index > 0 { Divider().overlay(palette.slate(100)) }
            HStack(spacing: 12) {
              VStack(alignment: .leading, spacing: 2) {
                FlowLayout(spacing: 6, lineSpacing: 4) {
                  Text(company.name).font(.web(16, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
                  if company.id == current { Badge(t("Current company"), tone: .blue) }
                }
                Text(t(company.role.title)).font(.web(12)).foregroundStyle(palette.slate(500))
              }
              Spacer(minLength: 0)
              if company.id != current {
                WebButton(t("Switch"), variant: .outline, size: .sm) {
                  let open = {
                    model.business.select(company)
                    router.push(.home)
                  }
                  if UnsavedChanges.shared.any {
                    confirm = AwUnsaved.confirm {
                      UnsavedChanges.shared.discardAll()
                      open()
                    }
                  } else {
                    open()
                  }
                }
              }
            }
            .padding(.vertical, 12)
          }
        }
      }
      SwJoinCard()
      if let owned, !owned.isEmpty { ownedCard(owned) }
      employeeSearch
    }
    .task { await load() }
    .task { await loadSearch() }
    .awConfirm($confirm)
  }

  private func load() async {
    guard model.session != nil, let api = model.one.teamAPI else { return }
    // Offline: the list shows again next time.
    owned = (try? await api.ownedCompanies()) ?? nil
  }

  /// The other companies of the search across companies, as the cloud has
  /// them, and those it couldn't be asked about.
  private func loadSearch() async {
    let read = await PeGroupSearch.read(model, employees: false)
    searched = read.companies
    unread = read.failed
  }

  /// `EmployeeSearch`: each company's switch for the employee search across
  /// companies, shown only where it can find anything: with two companies or
  /// more whose employees the person sees. A company that couldn't be read
  /// counts, so a failed read doesn't hide the card; it is only said so.
  @ViewBuilder
  private var employeeSearch: some View {
    let here = PeGroupSearch.seesPeopleHere(model, suite: suite)
    if let others = searched, (here ? 1 : 0) + others.count + unread.count >= 2 {
      let included = (here && PeGroupSearch.onHere(model) ? 1 : 0) + others.filter(\.on).count
      SwSettingsCard(
        t("Employee search across companies"),
        description: t(
          "Find the employees of the companies switched on here from any of them: on People → All companies and in search. Each switch is the company’s, for everyone in it who sees employees. Salaries, IBANs and Civil IDs aren’t shown there."
        )
      ) {
        if included > 1 {
          WebButton(t("Search all companies"), icon: .search, variant: .outline, size: .sm) {
            router.push(.allCompanies)
          }
        }
        PeGroupSearchSwitches(here: here, others: others) { await loadSearch() }
        if !unread.isEmpty {
          // Not named: whether the person sees People there isn't known.
          HStack(spacing: 12) {
            Text(t("Some companies could not be read"))
              .font(.web(14))
              .foregroundStyle(palette.slate(500))
            Spacer(minLength: 0)
            WebButton(t("Try again"), icon: .rotateCcw, variant: .outline, size: .sm, loading: rereading) {
              rereading = true
              Task {
                await loadSearch()
                rereading = false
              }
            }
          }
        }
      }
    }
  }

  private func ownedCard(_ owned: [OwnedCompany]) -> some View {
    let here = Set(model.business.companies.map(\.id))
    return SwSettingsCard(
      t("Companies you own"),
      description: t(
        "You are the Super Admin of these companies in the cloud: you decide who does what in each, in Settings → Team.")
    ) {
      VStack(spacing: 0) {
        ForEach(Array(owned.enumerated()), id: \.element.id) { index, company in
          if index > 0 { Divider().overlay(palette.slate(100)) }
          HStack(spacing: 12) {
            IconView(.crown, size: 20).foregroundStyle(palette[.violet(600)])
            VStack(alignment: .leading, spacing: 2) {
              Text(company.name).font(.web(16, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
              Text(
                tp(company.members, "{count} member", "{count} members")
                  + (company.pendingApprovals > 0
                    ? " · "
                      + tp(
                        company.pendingApprovals, "{count} request waiting for approval",
                        "{count} requests waiting for approval") : "")
              )
              .font(.web(12))
              .foregroundStyle(palette.slate(500))
            }
            Spacer(minLength: 0)
            if here.contains(company.id), let listed = model.business.companies.first(where: { $0.id == company.id }) {
              WebButton(t("Open its team"), variant: .outline, size: .sm) {
                router.guarded { [model, router] in
                  model.business.select(listed)
                  router.push(.settings(section: "team"))
                }
              }
            } else {
              Text(t("Not on this device")).font(.web(12)).foregroundStyle(palette.slate(500))
            }
          }
          .padding(.vertical, 12)
        }
      }
    }
  }
}

/// Joining with an invitation link (src/pages/account/invite.tsx): the link
/// pasted here, what it invites to, and Accept, in the app.
struct SwJoinCard: View {
  /// This page's own address: a link's query is taken only when it names this page.
  @Environment(\.linkPath) private var linkPath
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var link = ""
  @State private var token: String?
  @State private var details: InviteDetails?
  @State private var error = ""
  @State private var busy = false

  var body: some View {
    SwSettingsCard(
      t("Join a company"), description: t("Paste the invitation link you were sent, to join its company here.")
    ) {
      Field(t("Invitation link")) {
        TextInput(text: $link, placeholder: "https://", keyboard: .URL, submitLabel: .go) { check() }
          .environment(\.layoutDirection, .leftToRight)
          // Another link: the invitation shown is no longer the one to accept.
          .onChange(of: link) { _, _ in
            token = nil
            details = nil
            error = ""
          }
      }
      if let details { invitation(details) }
      if !error.isEmpty {
        Text(error).font(.web(14)).foregroundStyle(palette[.red(700)])
      }
      if details == nil {
        HStack {
          Spacer(minLength: 0)
          WebButton(t("Open the invitation"), loading: busy) { check() }
            .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
    }
    // `/invite/:token` followed in the app (read as `?invite=`): its link, ready to open.
    .onAppear { takeInvite() }
    .onChange(of: ListChipRequest.shared.serial) { _, _ in takeInvite() }
  }

  private func takeInvite() {
    guard let invite = ListChipRequest.shared.takeQuery(page: linkPath)?["invite"] else { return }
    link = "\(InviteLinks.base)#/invite/\(invite)"
  }

  @ViewBuilder
  private func invitation(_ details: InviteDetails) -> some View {
    let role = t(details.role.title)
    Text(
      details.invitedByName.isEmpty
        ? t("You are invited to join {company} as {role}.", ["company": details.companyName, "role": role])
        : t(
          "{person} invited you to join {company} as {role}.",
          ["person": details.invitedByName, "company": details.companyName, "role": role])
    )
    .font(.web(14))
    .foregroundStyle(palette.slate(700))
    if details.status != "pending" {
      Text(
        details.status == "expired"
          ? t("This invitation has expired. Ask for a new one.")
          : details.status == "revoked"
            ? t("This invitation was cancelled. Ask for a new one.") : t("This invitation has already been used.")
      )
      .font(.web(14))
      .foregroundStyle(palette[.red(700)])
    } else if !details.emailMatches {
      Text(
        t(
          "It was sent to {email}, and you are signed in as {me}.",
          ["email": details.email, "me": model.session?.user.email ?? ""])
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(600))
    } else {
      HStack(alignment: .top, spacing: 8) {
        IconView(.shieldCheck, size: 16).foregroundStyle(palette.primary(600))
        Text("\(role) – \(t(SwRoles.description(details.role)))")
          .font(.web(14))
          .foregroundStyle(palette.slate(700))
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.slate(50), in: RoundedRectangle(cornerRadius: 8))
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        WebButton(t("Cancel"), variant: .outline) { reset() }
        WebButton(t("Accept and download"), loading: busy) { accept() }
      }
    }
    if details.status != "pending" || !details.emailMatches {
      FlowLayout(spacing: 8, lineSpacing: 8) {
        if details.status == "pending" && !details.emailMatches {
          // `invite.tsx`: sign in again with the address it was sent to.
          WebButton(t("Sign out and use the invited address"), variant: .outline) {
            let invited = details.email
            Task {
              model.pendingSignInEmail = invited
              await model.signOut()
            }
          }
        }
        WebButton(t("Done"), variant: .outline) { reset() }
      }
    }
  }

  private func reset() {
    link = ""
    token = nil
    details = nil
    error = ""
  }

  private func check() {
    error = ""
    guard let found = InviteLinks.token(in: link) else {
      error = t("This invitation link is not valid.")
      return
    }
    guard let api = model.one.teamAPI, !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        guard let read = try await api.inviteDetails(token: found) else {
          error = t("This invitation link is not valid.")
          return
        }
        token = found
        details = read
      } catch {
        self.error = SwTeamWords.message(error)
      }
    }
  }

  private func accept() {
    guard let api = model.one.teamAPI, let token, !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        let joined = try await api.acceptInvite(token: token)
        await model.business.refresh()
        if let company = model.business.companies.first(where: { $0.id == joined.companyId }) {
          model.business.select(company)
        }
        model.confirm(t("You joined {company}.", ["company": joined.companyName]))
        reset()
        router.push(.home)
      } catch {
        self.error = SwTeamWords.message(error)
      }
    }
  }
}
