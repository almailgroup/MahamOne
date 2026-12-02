import Testing

@testable import MahamKit

/// Each address's answer is zod 3's `.email()`, run in node.
@Suite("Tasks forms' rules")
struct TasksValidationTests {
  static let emails: [(String, Bool)] = [
    ("sara.ali@maham", false), ("sara@maham.com", true), ("a@b.co", true), ("x..y@a.com", false),
    (".x@a.com", false), ("x.@a.com", false), ("x@a.c", false), ("x@-a.com", false),
    ("x_y+z@a-b.co.kw", true), ("x@a.com.", false), ("مها@a.com", false), ("X@A.COM", true),
    ("a@b.c0m", false),
  ]

  @Test("an email is valid as zod finds it")
  func emails() {
    for (address, valid) in Self.emails {
      let refused = (try? TasksValidation.checkEmail(address)) == nil
      #expect(refused == !valid, "\(address)")
    }
    #expect(throws: TasksActionError("validation.emailRequired")) { try TasksValidation.checkEmail("") }
    #expect(throws: TasksActionError("validation.emailInvalid")) { try TasksValidation.checkEmail("sara.ali@maham") }
  }

  @Test("names: 2 to 120 characters, with the website's words")
  func names() {
    #expect(throws: TasksActionError("validation.enterTheirName")) {
      try TasksValidation.checkName("A", short: "validation.enterTheirName")
    }
    #expect(throws: TasksActionError("validation.nameMax")) {
      try TasksValidation.checkName(String(repeating: "x", count: 121), short: "validation.enterFullName")
    }
    #expect((try? TasksValidation.checkName("Sara Ali", short: "validation.enterFullName")) != nil)
  }
}
