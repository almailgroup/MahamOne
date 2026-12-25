import Testing

@testable import MahamKit

@Suite("Said and done, or more to come")
struct AssistantWholeTests {
  @Test(
    "a question that is whole is answered sooner",
    arguments: [
      "what is our profit", "how much do clients owe me", "what should I do next", "yes", "help", "كم رصيد البنك",
      "كم المستحق على العملاء",
    ])
  func whole(said: String) { #expect(AssistantParser.isWhole(said)) }

  @Test(
    "what may go on is waited for",
    arguments: [
      "", "new invoice for blue harbour", "blue harbour paid", "how much does", "what is our", "how much do we owe to",
      "فاتورة جديدة", "سجل سلفة ليوسف", "كم",
    ])
  func goesOn(said: String) { #expect(!AssistantParser.isWhole(said)) }
}
