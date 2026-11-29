import Foundation

/// "Getting started" on Home (maham-tasks/src/lib/guide.ts): a short list
/// per role, each step done by what is true of the workspace or ticked by
/// hand on this device. The website's "Put the portal on your home screen"
/// is the app itself here, so it isn't listed.
public enum TasksGuide {
  public enum Step: String, CaseIterable, Sendable {
    case telegram, twoStep, team, holidays, project, flow, reports, search
  }

  public struct Facts: Sendable {
    public var telegramLinked: Bool
    public var twoStep: Bool
    public var holidays: Int
    public var teamSize: Int
    public var projects: Int

    public init(telegramLinked: Bool, twoStep: Bool, holidays: Int, teamSize: Int, projects: Int) {
      self.telegramLinked = telegramLinked
      self.twoStep = twoStep
      self.holidays = holidays
      self.teamSize = teamSize
      self.projects = projects
    }
  }

  public struct Item: Sendable, Equatable {
    public var step: Step
    public var done: Bool
  }

  static func roles(_ step: Step) -> Set<TasksRole> {
    switch step {
    case .telegram, .search: [.admin, .manager, .member]
    case .twoStep, .team, .holidays: [.admin]
    case .project, .reports: [.admin, .manager]
    case .flow: [.member]
    }
  }

  /// `guideFor`.
  public static func items(role: TasksRole, facts: Facts, ticked: Set<String>) -> [Item] {
    Step.allCases.filter { roles($0).contains(role) }.map { step in
      let known: Bool? =
        switch step {
        case .telegram: facts.telegramLinked
        case .twoStep: facts.twoStep
        case .team: facts.teamSize > 1
        case .holidays: facts.holidays > 0
        case .project: facts.projects > 0
        default: nil
        }
      return Item(step: step, done: known ?? ticked.contains(step.rawValue))
    }
  }
}
