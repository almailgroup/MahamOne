import MahamKit
import Observation
import SwiftUI

/// The Maham One department's list of companies: the ones the signed-in
/// person is in (`my_companies`), the one on screen, and, until that
/// company's copy on this iPhone has it, its company record. Everything
/// else of the company (invoices, clients, people, papers, the team's
/// changes) is read from that copy (`OneData`), which the sync engine keeps
/// in step with the cloud: nothing of it is asked for here.
@MainActor
@Observable
final class BusinessStore {
  private(set) var companies: [Company] = []
  /// The company record of the company on screen (its Arabic name and
  /// currency, for the top bar and the company switcher: `ShellCompany`),
  /// asked of the cloud only while its copy on this iPhone hasn't got it
  /// yet: a first download, a company just opened.
  private(set) var profile: CompanyProfile?
  private(set) var isLoading = false
  private(set) var loadedOnce = false
  /// `companies` is the signed-in account's list as the cloud just gave it
  /// (not the copy kept from an earlier run): false again once signed out.
  private(set) var listed = false
  /// Moves when the account's data is let go of (`reset`, signing out): an
  /// answer asked for before that is dropped, never shown to the next person.
  @ObservationIgnored private var generation = 0

  var onError: (@MainActor (Error) -> Void)?
  /// Whether the copy of the company open on this iPhone already holds its
  /// company record (`OneData.company`), which the sync keeps up to date:
  /// then it isn't asked of the cloud.
  @ObservationIgnored var hasCompanyRecord: (@MainActor (String) -> Bool)?

  /// The company on screen, remembered on this iPhone.
  var selectedCompanyId: String? {
    didSet {
      guard oldValue != selectedCompanyId else { return }
      UserDefaults.standard.set(selectedCompanyId, forKey: "selectedCompanyId")
      profile = nil
      Task { await refreshCompany() }
    }
  }

  private let services: AppServices?

  init(services: AppServices?) {
    self.services = services
    selectedCompanyId = UserDefaults.standard.string(forKey: "selectedCompanyId")
    if let companies = services?.cache.load([Company].self, as: "companies") {
      self.companies = companies
    }
    // Earlier versions kept each company's invoices, clients, employees and
    // papers here (`company-<id>`), employees also for an admin or accountant
    // the owner closed Maham People to: none of it stays on this iPhone.
    services?.cache.remove(keysStartingWith: "company-")
    // And the day briefings the old Home card saved (tasks and invoice totals).
    BriefingCache.clear()
  }

  // MARK: What screens read

  var company: Company? {
    companies.first { $0.id == selectedCompanyId } ?? companies.first
  }

  // MARK: Loading

  func refresh() async {
    guard let one = services?.one else { return }
    let asked = generation
    do {
      let list = try await one.companies()
      // Signed out meanwhile: this answer is the last account's.
      guard asked == generation else { return }
      companies = list
      listed = true
      services?.cache.save(companies, as: "companies")
      if companies.isEmpty {
        profile = nil
        loadedOnce = true
        return
      }
      if company == nil || !companies.contains(where: { $0.id == selectedCompanyId }) {
        if let first = companies.first {
          selectedCompanyId = first.id
          return  // didSet loads it
        }
      }
      await refreshCompany()
    } catch MahamError.offline {
    } catch {
      onError?(error)
    }
  }

  func select(_ company: Company) {
    // What was meant for a form of the company left fills none of this one's.
    if company.id != selectedCompanyId { NewIntent.clear() }
    selectedCompanyId = company.id
  }

  /// A company just made here ("Add company"): listed and opened at once,
  /// before the cloud's list is asked again.
  func added(_ company: Company) {
    if !companies.contains(where: { $0.id == company.id }) {
      companies.append(company)
      services?.cache.save(companies, as: "companies")
    }
    selectedCompanyId = company.id
  }

  /// The company record of the company on screen, only while its copy on
  /// this iPhone hasn't got it (one row; the copy brings every change to it).
  func refreshCompany() async {
    guard let one = services?.one, let id = company?.id else { return }
    let asked = generation
    if hasCompanyRecord?(id) == true {
      if !loadedOnce { loadedOnce = true }
      return
    }
    isLoading = true
    defer {
      isLoading = false
      if asked == generation { loadedOnce = true }
    }
    do {
      let record = try await one.profile(company: id)
      // Signed out meanwhile, or another company opened: not for this one.
      guard asked == generation, id == company?.id else { return }
      profile = record
    } catch MahamError.offline {
    } catch {
      onError?(error)
    }
  }

  func reset() {
    generation &+= 1
    companies = []
    listed = false
    profile = nil
    loadedOnce = false
  }
}
