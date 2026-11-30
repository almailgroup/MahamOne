import Foundation
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

@testable import MahamKit

@Suite(.serialized) struct TasksAssignedNoticeTests {
  @Test func asksTheServerAsThePersonForOneTask() throws {
    let request = TasksAssignedNotice.request(taskId: "t-1", token: "abc")
    #expect(request.url?.absoluteString == "https://tasks.mahamone.com/api/reminders/assigned")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    let body = try #require(request.httpBody)
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
    #expect(json == ["taskId": "t-1"])
  }

  @Test func goesThroughTheAppsSenderAndNothingWithoutOne() {
    final class Seen: @unchecked Sendable {
      let lock = NSLock()
      var ids: [String] = []
    }
    let seen = Seen()
    TasksAssignedNotice.setSender { id in
      seen.lock.lock()
      seen.ids.append(id)
      seen.lock.unlock()
    }
    TasksAssignedNotice.assigned("t-2")
    TasksAssignedNotice.setSender(nil)
    TasksAssignedNotice.assigned("t-3")
    #expect(seen.ids == ["t-2"])
  }
}
