import Foundation
import Testing

@testable import MahamKit

/// maham-tasks/tests/unit/chat-grouping.test.ts.
@Suite struct TasksChatTests {
  let start = ISO8601DateFormatter().date(from: "2026-11-29T08:00:00Z")!
  func message(_ id: String, by author: String, after minutes: Double) -> TasksChatMessage {
    TasksChatMessage(id: id, authorId: author, body: id, createdAt: start.addingTimeInterval(minutes * 60))
  }

  @Test func runsOfTheSameAuthorWithinFiveMinutes() {
    let a = message("a", by: "u1", after: 0)
    #expect(!TasksChatGrouping.continues(nil, a))
    #expect(TasksChatGrouping.continues(a, message("b", by: "u1", after: 4.9)))
    #expect(!TasksChatGrouping.continues(a, message("c", by: "u1", after: 5)))
    #expect(!TasksChatGrouping.continues(a, message("d", by: "u2", after: 1)))
    #expect(!TasksChatGrouping.continues(a, message("e", by: "u1", after: -1)))
  }

  @Test func newDays() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Kuwait")!
    let a = message("a", by: "u1", after: 0)
    #expect(TasksChatGrouping.startsNewDay(nil, a, calendar: calendar))
    #expect(!TasksChatGrouping.startsNewDay(a, message("b", by: "u1", after: 60), calendar: calendar))
    // 08:00Z is 11:00 in Kuwait; 13 hours on is the next day there.
    #expect(TasksChatGrouping.startsNewDay(a, message("c", by: "u1", after: 13 * 60), calendar: calendar))
  }

  @Test func messagesAreCheckedBeforeSending() throws {
    #expect(throws: TasksActionError("chat.emptyMessage")) { try TasksRepository.checked("   ") }
    #expect(throws: TasksActionError("chat.tooLong")) {
      try TasksRepository.checked(String(repeating: "x", count: 4001))
    }
    #expect(try TasksRepository.checked("  hello ") == "hello")
  }
}
