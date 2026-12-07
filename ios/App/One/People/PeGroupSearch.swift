import MahamKit
import SwiftUI

// The search across companies (src/features/people/all-companies.ts,
// hooks.ts `usePeopleCompanies`, group-search.tsx): the companies whose
// employees the person sees, each switched on or off for the search. People
// → All companies and Settings → Companies both show the switches. Only the
// company open on this iPhone has its records here: the others are read from
// the cloud, and their switch is saved there for them.

@MainActor
enum PeGroupSearch {
  /// `seesPeopleIn` for the company open here: its role sees People, the
  /// owner's limits on them are known and People isn't turned off for them.
  static func seesPeopleHere(_ model: AppModel, suite: SuiteState) -> Bool {
    model.one.company != nil && suite.opensPeople
  }

  /// The open company is switched on (`PeopleSettings.groupSearch`).
  static func onHere(_ model: AppModel) -> Bool {
    model.one.pePeopleSettings.raw?["groupSearch"]?.bool == true
  }

  /// The other companies where the person sees employees, as the cloud has
  /// them: their record, their switch and, with `employees`, the employees of
  /// those switched on (no pay, IBAN or Civil ID is shown of them). A company
  /// the cloud couldn't be asked about now is left out (see `read`).
  static func others(_ model: AppModel, employees: Bool) async -> [PeGroupCompany] {
    await read(model, employees: employees).companies
  }

  /// `others`, and the companies the cloud couldn't be asked about now
  /// (offline, a timeout, the server failing): not known, so neither taken
  /// for one whose People the person doesn't see nor for one without employees.
  static func read(_ model: AppModel, employees: Bool) async -> PeGroupRead {
    guard let api = model.one.teamAPI else { return PeGroupRead() }
    var result = PeGroupRead()
    for company in model.business.companies where company.id != model.one.companyId && company.role.seesPeople {
      do {
        // `seesPeopleIn`: not where the owner turned People off for them (the server
        // lets their role read the records, so this is the only lock). A server
        // without the owner's limits (no `my_permissions`) can't hold any: the role
        // decides, as the website's `appLimit` with no permissions.
        if let limits = try await api.myPermissions(company: company.id), limits.apps["people"] == "none" {
          continue
        }
        let settings = try await api.records(company: company.id, table: "peopleSettings")
        let on = settings.contains { $0["groupSearch"]?.bool == true }
        let record = (try? await api.records(company: company.id, table: "companies"))?.first
          ?? .object(["id": .string(company.id), "name": .string(company.name)])
        var list: [PeEmployee] = []
        if employees, on {
          list = try await api.records(company: company.id, table: "employees").map(PeEmployee.init)
        }
        result.companies.append(PeGroupCompany(id: company.id, record: record, on: on, employees: list))
      } catch {
        // Refused (no longer in the company, or its role can't read them): not
        // one whose employees the person sees, left out as before. Otherwise
        // it couldn't be read now, and is said so.
        if CloudError.from(error).retryable { result.failed.append(company.id) }
      }
    }
    return result
  }

  /// `companyTypeName(company.companyType)`: built-in types with their own names; "" for none.
  static func typeName(_ company: JSONValue) -> String {
    guard let known = SwCompany.normalizeType(company["companyType"]) else { return "" }
    let id = known["id"]?.string ?? ""
    let own = SwCompany.builtInTypes.first { $0["id"]?.string == id } ?? known
    return localName(own["name"]?.string ?? "", own["nameAr"]?.string)
  }
}

/// `GroupSearchSwitches`: a switch for each company whose employees the
/// person sees, its type under its name. The open company's is saved here
/// (by those who change People settings); another company's in the cloud
/// for it (`setGroupSearch(companyId, on)`), then the list is read again.
struct PeGroupSearchSwitches: View {
  /// The open company has a switch: the person sees its employees.
  let here: Bool
  let others: [PeGroupCompany]
  /// Reads the other companies again, once one of their switches is saved.
  let reload: () async -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var switching = false

  init(here: Bool, others: [PeGroupCompany], reload: @escaping () async -> Void) {
    self.here = here
    self.others = others
    self.reload = reload
  }

  var body: some View {
    let company = here ? model.one.company : nil
    VStack(spacing: 0) {
      if let company {
        Switch(
          localName(company), description: description(company),
          isOn: Binding(get: { PeGroupSearch.onHere(model) }, set: { switchHere($0) })
        )
        .disabled(switching || !PwKinds.can(PwKinds.peopleSettings))
        .padding(.bottom, others.isEmpty ? 0 : 12)
      }
      ForEach(Array(others.enumerated()), id: \.element.id) { index, group in
        Switch(
          localName(group.record), description: description(group.record),
          isOn: Binding(get: { group.on }, set: { on in Task { await switchOther(group, on) } })
        )
        .disabled(switching)
        .padding(.top, company == nil && index == 0 ? 0 : 12)
        .padding(.bottom, index == others.count - 1 ? 0 : 12)
        .overlay(alignment: .top) {
          if company != nil || index > 0 { Rectangle().fill(palette.slate(100)).frame(height: 1) }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(t("Companies searched"))
  }

  /// The company's type (`companyTypeName(…) || undefined`).
  private func description(_ company: JSONValue) -> String? {
    let name = PeGroupSearch.typeName(company)
    return name.isEmpty ? nil : name
  }

  private func switchHere(_ on: Bool) {
    switching = true
    Task {
      await SwSave.run(model, done: t("Settings saved")) { ctx in PwSettings.setGroupSearch(ctx, on) }
      switching = false
    }
  }

  /// `setGroupSearch(companyId, on)` for a company not open here: saved in the
  /// cloud for it, then the list read again.
  private func switchOther(_ group: PeGroupCompany, _ on: Bool) async {
    guard let api = model.one.teamAPI,
      let listed = model.business.companies.first(where: { $0.id == group.id })
    else { return }
    switching = true
    defer { switching = false }
    do {
      try await PwGroupSearch.set(
        api, company: group.id, userId: model.one.userId, userName: model.one.userName, role: listed.role, on: on)
      model.confirm(t("Settings saved"))
      await reload()
    } catch {
      model.toast = Toast(kind: .error, message: SwTeamWords.message(error))
    }
  }
}
