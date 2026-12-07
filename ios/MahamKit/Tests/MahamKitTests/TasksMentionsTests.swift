import Foundation
import Testing

@testable import MahamKit

/// Ports of mentions.test.ts and reactions.test.ts.
@Suite struct TasksMentionsTests {
  let team = [
    TasksProfile.sample(id: "1", name: "Noor Ali"), TasksProfile.sample(id: "2", name: "Noor"),
    TasksProfile.sample(id: "3", name: nil, email: "omar.k@example.com"),
  ]

  @Test func theLongestNameWins() {
    let segments = TasksMentions.parse("Ask @Noor Ali and @omar.k today", team: team)
    #expect(segments.map(\.text) == ["Ask ", "@Noor Ali", " and ", "@omar.k", " today"])
    #expect(segments[1].mentioned?.id == "1" && segments[3].mentioned?.id == "3")
  }

  @Test func plainTextAndStrayAts() {
    #expect(TasksMentions.parse("no one here", team: team) == [.init(text: "no one here")])
    #expect(TasksMentions.parse("email me @ home", team: team).map(\.text) == ["email me @ home"])
    #expect(TasksMentions.parse("@Noor", team: team).map(\.text) == ["@Noor"])
  }

  @Test func suggestionsAndCompletion() {
    #expect(TasksMentions.suggestions(for: "Thanks @no", team: team).map(\.id) == ["1", "2"])
    #expect(TasksMentions.suggestions(for: "no at sign", team: team).isEmpty)
    // Anywhere in the name, as the website's suggestions match.
    #expect(TasksMentions.suggestions(for: "Ask @ali", team: team).map(\.id).contains("1"))
    #expect(TasksMentions.complete("Thanks @no", with: team[0]) == "Thanks @Noor Ali ")
  }

  @Test func reactions() {
    let rows = [TasksReactions.Row(emoji: "🎉", userId: "a"), .init(emoji: "👍", userId: "me"), .init(emoji: "👍", userId: "b")]
    #expect(TasksReactions.summary(rows, me: "me") == [.init(emoji: "👍", count: 2, mine: true), .init(emoji: "🎉", count: 1, mine: false)])
    #expect(TasksReactions.toggled(rows, emoji: "👍", me: "me").count == 2)
    #expect(TasksReactions.toggled(rows, emoji: "👀", me: "me").count == 4)
  }
}

extension TasksProfile {
  static func sample(id: String, name: String?, email: String = "person@example.com") -> TasksProfile {
    let json = """
      {"id":"\(id)","email":"\(email)","full_name":\(name.map { "\"\($0)\"" } ?? "null"),"role":"member"}
      """
    return try! MahamJSON.decoder().decode(TasksProfile.self, from: Data(json.utf8))
  }
}
