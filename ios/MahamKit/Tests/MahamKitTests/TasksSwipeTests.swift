import Foundation
import Testing

@testable import MahamKit

/// A task card's swipe (maham-tasks/src/lib/swipe.ts) and the board card's
/// age badge (`compactAge`, `formatElapsed` in src/lib/dates.ts).
@Suite struct TasksSwipeTests {
  let manager = TasksPermissions(role: .manager, userId: "m")
  let member = TasksPermissions(role: .member, userId: "u")
  let both = TasksSwipe.Actions(forward: .status(.done), back: .nextWorkingDay)

  func task(_ status: TaskStatus, assignees: [String] = ["u"]) -> TaskItem {
    TaskItem(id: "t", title: "Check the gate", status: status, createdBy: "m", assigneeIds: assignees)
  }

  /// `swipeActionsFor`: a manager closes and puts off; a member moves their own work on, and never sets dates.
  @Test func actions() {
    #expect(TasksSwipe.actions(for: task(.todo), can: manager) == both)
    #expect(TasksSwipe.actions(for: task(.done), can: manager) == TasksSwipe.Actions())
    #expect(!TasksSwipe.actions(for: task(.done), can: manager).any)
    #expect(TasksSwipe.actions(for: task(.todo), can: member) == TasksSwipe.Actions(forward: .status(.inProgress)))
    #expect(TasksSwipe.actions(for: task(.inProgress), can: member).forward?.status == .inReview)
    #expect(!TasksSwipe.actions(for: task(.inReview), can: member).any)
    #expect(TasksSwipe.Action.nextWorkingDay.status == nil)
  }

  /// `isSideways`: twelve points across, and well more across than down.
  @Test func sideways() {
    #expect(TasksSwipe.isSideways(dx: 12, dy: 0))
    #expect(TasksSwipe.isSideways(dx: -20, dy: 10))
    #expect(!TasksSwipe.isSideways(dx: 11, dy: 0))
    #expect(!TasksSwipe.isSideways(dx: 15, dy: 10))
    #expect(!TasksSwipe.isSideways(dx: 30, dy: 20))
  }

  /// `cardOffset`: follows the finger to the line, then more slowly, at most 80% of the card.
  @Test func offset() {
    #expect(TasksSwipe.offset(50, width: 300, actions: both) == 50)
    #expect(TasksSwipe.offset(-114, width: 300, actions: both) == -114)
    // 114 to the line, then a third of the rest.
    #expect(abs(TasksSwipe.offset(214, width: 300, actions: both) - 149) < 0.0001)
    #expect(TasksSwipe.offset(2000, width: 300, actions: both) == 240)
    #expect(TasksSwipe.offset(-2000, width: 300, actions: both) == -240)
    // A direction with nothing to do does not move.
    #expect(TasksSwipe.offset(80, width: 300, actions: TasksSwipe.Actions(back: .nextWorkingDay)) == 0)
    #expect(TasksSwipe.offset(-80, width: 300, actions: TasksSwipe.Actions(forward: .status(.done))) == 0)
    #expect(TasksSwipe.offset(0, width: 300, actions: both) == 0)
  }

  /// `releasedAction`: past 38% of the card, the action of that side.
  @Test func released() {
    #expect(TasksSwipe.released(at: 114, width: 300, actions: both) == .status(.done))
    #expect(TasksSwipe.released(at: -120, width: 300, actions: both) == .nextWorkingDay)
    #expect(TasksSwipe.released(at: 113, width: 300, actions: both) == nil)
    #expect(TasksSwipe.released(at: 200, width: 0, actions: both) == nil)
    #expect(TasksSwipe.released(at: 200, width: 300, actions: TasksSwipe.Actions(back: .nextWorkingDay)) == nil)
    #expect(TasksSwipe.armed(114, width: 300) && !TasksSwipe.armed(100, width: 300) && !TasksSwipe.armed(5, width: 0))
    #expect(TasksSwipe.progress(57, width: 300) == 0.5)
    #expect(TasksSwipe.progress(-500, width: 300) == 1)
    #expect(TasksSwipe.progress(50, width: 0) == 0)
  }

  /// `compactAge`: seconds, minutes, hours, days, then weeks.
  @Test func compactAge() {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func age(_ seconds: TimeInterval) -> TasksAge.Compact {
      TasksAge.compact(from: start, now: start.addingTimeInterval(seconds))
    }
    #expect(age(-5) == TasksAge.Compact(key: "compact.seconds", n: 0))
    #expect(age(59.9) == TasksAge.Compact(key: "compact.seconds", n: 59))
    #expect(age(60) == TasksAge.Compact(key: "compact.minutes", n: 1))
    #expect(age(3599) == TasksAge.Compact(key: "compact.minutes", n: 59))
    #expect(age(3600 * 23 + 59) == TasksAge.Compact(key: "compact.hours", n: 23))
    #expect(age(86_400 * 3 + 7200) == TasksAge.Compact(key: "compact.days", n: 3))
    #expect(age(86_400 * 6) == TasksAge.Compact(key: "compact.days", n: 6))
    #expect(age(86_400 * 7) == TasksAge.Compact(key: "compact.weeks", n: 1))
    #expect(age(86_400 * 20) == TasksAge.Compact(key: "compact.weeks", n: 2))
  }

  /// The badge is redrawn when its words change, and never misses one: every
  /// second in the first minute, every minute to the hour, then every hour.
  @Test func nextChange() {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func next(_ seconds: TimeInterval) -> TimeInterval {
      TasksAge.nextChange(from: start, after: start.addingTimeInterval(seconds)).timeIntervalSince(start)
    }
    #expect(next(0) == 1)
    #expect(next(12.4) == 13)
    #expect(next(59.5) == 60)
    #expect(next(60) == 120)
    #expect(next(61) == 120)
    #expect(next(3599) == 3600)
    #expect(next(3600) == 7200)
    #expect(next(86_400 * 3 + 7200) == 86_400 * 3 + 10_800)
    // A start ahead of this clock: "0s" until a second past it.
    #expect(next(-30) == 1)
    // Between two redraws the words stay the same; within the first day they
    // change at each one (past it, on the hours a day or a week turns).
    let ages: [TimeInterval] = [-30, 0, 5, 59.9, 60, 61, 300, 3599, 3600, 3601, 86_399, 86_400 * 6 + 3599, 86_400 * 8]
    for seconds in ages {
      let now = start.addingTimeInterval(seconds)
      let change = TasksAge.nextChange(from: start, after: now)
      #expect(change > now)
      let justBefore = change.addingTimeInterval(-0.001)
      #expect(TasksAge.compact(from: start, now: justBefore) == TasksAge.compact(from: start, now: now))
      if seconds >= 0 && seconds < 86_400 {
        #expect(TasksAge.compact(from: start, now: change) != TasksAge.compact(from: start, now: now))
      }
    }
  }

  /// `formatElapsed`: hours not folded into days.
  @Test func elapsed() {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(TasksAge.elapsed(from: start, now: start.addingTimeInterval(73 * 3600 + 4 * 60 + 11)) == "73:04:11")
    #expect(TasksAge.elapsed(from: start, now: start.addingTimeInterval(9)) == "0:00:09")
    #expect(TasksAge.elapsed(from: start, now: start.addingTimeInterval(-30)) == "0:00:00")
  }
}
