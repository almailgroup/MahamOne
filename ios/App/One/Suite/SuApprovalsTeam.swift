import MahamKit
import SwiftUI

/// `useMemberNames(companyId, link)`: the names of the company's members by
/// account (`fullName || email`), from the cloud's `company_team`, asked as
/// the signed-in person, as the approval cards name who asked and who
/// decided. The cards on screen share one question; the answer is kept a
/// few minutes. None when the cloud can't be asked (the cards then name
/// who asked by the name kept with the request).
@MainActor
enum SuMemberNames {
  private struct Answer {
    let at: Date
    let names: [String: String]
    /// The cloud answered (else: what was known before, asked again sooner).
    let answered: Bool
  }

  private static var kept: [String: Answer] = [:]
  private static var asking: [String: Task<[String: String]?, Never>] = [:]

  /// How long an answer is kept, and a failure before asking again.
  private static let keptFor: TimeInterval = 300
  private static let retryAfter: TimeInterval = 30

  static func names(_ model: AppModel) async -> [String: String] {
    let one = model.one
    guard let link = one.writeLink, let userId = model.session?.user.id, link.userId == userId,
      let api = one.teamAPI, let company = one.companyId
    else { return [:] }
    let key = "\(userId)/\(company)"
    if let found = kept[key], Date().timeIntervalSince(found.at) < (found.answered ? keptFor : retryAfter) {
      return found.names
    }
    if let task = asking[key] { return await task.value ?? kept[key]?.names ?? [:] }
    let task = Task { () -> [String: String]? in
      guard let team = try? await api.companyTeam(company: company) else { return nil }
      return Dictionary(team.map { ($0.userId, $0.label) }, uniquingKeysWith: { first, _ in first })
    }
    asking[key] = task
    let names = await task.value
    asking[key] = nil
    let known = names ?? kept[key]?.names ?? [:]
    kept[key] = Answer(at: Date(), names: known, answered: names != nil)
    return known
  }

  /// `nameOf(id, names, kept)`: who someone is, by the team's names, the
  /// name kept with the request, or the person's own when it is them; else
  /// "A team member".
  static func nameOf(_ id: String?, _ names: [String: String], kept: String? = nil, model: AppModel) -> String {
    if let id, !id.isEmpty, let name = names[id], !name.isEmpty { return name }
    if let kept, !kept.isEmpty { return kept }
    if let id, let user = model.session?.user, user.id == id, !user.authorName.isEmpty { return user.authorName }
    return t("A team member")
  }
}
