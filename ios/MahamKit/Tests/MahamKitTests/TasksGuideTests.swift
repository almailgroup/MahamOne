import Foundation
import Testing

@testable import MahamKit

/// Ports of maham-tasks/tests/unit/guide.test.ts (without the home-screen step).
@Suite struct TasksGuideTests {
  let nothing = TasksGuide.Facts(telegramLinked: false, twoStep: false, holidays: 0, teamSize: 1, projects: 0)

  @Test func eachRoleHasItsOwnList() {
    #expect(TasksGuide.items(role: .admin, facts: nothing, ticked: []).map(\.step) == [.telegram, .twoStep, .team, .holidays, .project, .reports, .search])
    #expect(TasksGuide.items(role: .manager, facts: nothing, ticked: []).map(\.step) == [.telegram, .project, .reports, .search])
    #expect(TasksGuide.items(role: .member, facts: nothing, ticked: []).map(\.step) == [.telegram, .flow, .search])
  }

  @Test func factsDecideWhatTheyCanAndTicksTheRest() {
    let facts = TasksGuide.Facts(telegramLinked: true, twoStep: true, holidays: 3, teamSize: 4, projects: 1)
    let admin = TasksGuide.items(role: .admin, facts: facts, ticked: ["search", "telegram"])
    #expect(admin.filter(\.done).map(\.step) == [.telegram, .twoStep, .team, .holidays, .project, .search])
    // A tick can't stand in for a fact.
    #expect(TasksGuide.items(role: .admin, facts: nothing, ticked: ["team"]).first { $0.step == .team }?.done == false)
  }
}
