import Testing

@testable import MahamKit

/// Who may do what in Maham Tasks (the website's gates; maham-tasks/src/lib/swipe.ts for swipes).
@Suite struct TasksPermissionsTests {
  let manager = TasksPermissions(role: .manager, userId: "m")
  let member = TasksPermissions(role: .member, userId: "u")

  func task(_ status: TaskStatus, assignees: [String] = ["u"]) -> TaskItem {
    TaskItem(id: "t", title: "Check the gate", status: status, createdBy: "m", assigneeIds: assignees)
  }

  @Test func membersMoveTheirWorkUpToReview() {
    #expect(member.canChangeStatus(task(.todo), to: .inProgress))
    #expect(member.canChangeStatus(task(.inProgress), to: .inReview))
    #expect(member.canChangeStatus(task(.inReview), to: .todo))
    #expect(!member.canChangeStatus(task(.inReview), to: .done))
    #expect(!member.canChangeStatus(task(.done), to: .todo))
    #expect(!member.canChangeStatus(task(.todo, assignees: ["x"]), to: .inProgress))
    #expect(manager.canChangeStatus(task(.done), to: .todo))
    #expect(manager.canChangeStatus(task(.todo), to: .done))
    #expect(!member.canCreate && !member.canEditDetails && !member.canReschedule && !member.canDelete)
    #expect(manager.canCreate && manager.canEditDetails && manager.canReschedule && manager.canDelete)
    #expect(!manager.canEditHolidays && TasksPermissions(role: .admin, userId: "a").canEditHolidays)
  }

  /// `swipeActionsFor`.
  @Test func swipes() {
    #expect(manager.forward(task(.todo)) == .done)
    #expect(manager.forward(task(.inReview)) == .done)
    #expect(manager.forward(task(.done)) == nil)
    #expect(member.forward(task(.todo)) == .inProgress)
    #expect(member.forward(task(.inProgress)) == .inReview)
    #expect(member.forward(task(.inReview)) == nil)
    #expect(member.forward(task(.done)) == nil)
    #expect(manager.canPutOff(task(.todo)) && !manager.canPutOff(task(.done)) && !member.canPutOff(task(.todo)))
  }
}
