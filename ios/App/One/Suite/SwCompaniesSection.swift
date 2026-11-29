import MahamKit
import SwiftUI

// Settings → Companies (src/pages/settings/companies.tsx): the companies on
// this account, switched to or added, and those the person owns (and so is
// Super Admin of) with their teams and the requests waiting for approval.

struct SwCompaniesSection: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var owned: [OwnedCompany]?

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
                  model.business.select(company)
                  router.push(.home)
                }
              }
            }
            .padding(.vertical, 12)
          }
        }
      }
      if let owned, !owned.isEmpty { ownedCard(owned) }
    }
    .task { await load() }
  }

  private func load() async {
    guard model.session != nil, let api = model.one.teamAPI else { return }
    // Offline: the list shows again next time.
    owned = (try? await api.ownedCompanies()) ?? nil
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
                model.business.select(listed)
                router.push(.settings(section: "team"))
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
