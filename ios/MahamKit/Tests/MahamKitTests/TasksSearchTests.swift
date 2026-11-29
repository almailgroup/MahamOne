import Foundation
import Testing

@testable import MahamKit

/// maham-tasks/src/lib/search.ts and `around` in search-actions.ts.
@Suite struct TasksSearchTests {
  @Test func needsTwoCharacters() {
    #expect(!TasksSearchText.isSearchable(" a "))
    #expect(TasksSearchText.isSearchable("ab"))
  }

  @Test func patternsMatchTheWordsAsThemselves() {
    #expect(TasksSearchText.pattern(" 50% off ") == "*50\\% off*")
    #expect(TasksSearchText.pattern("a_b") == "*a\\_b*")
    #expect(TasksSearchText.quoted("say \"hi\", then") == "\"*say \\\"hi\\\", then*\"")
  }

  @Test func aroundTheMatch() {
    let text = String(repeating: "word ", count: 30) + "INVOICE due " + String(repeating: "more ", count: 30)
    let cut = TasksSearchText.around(text, "invoice", width: 30)
    #expect(cut.hasPrefix("…") && cut.hasSuffix("…"))
    #expect(cut.contains("INVOICE"))
    #expect(TasksSearchText.around("  short\n text ", "text") == "short text")
  }
}
