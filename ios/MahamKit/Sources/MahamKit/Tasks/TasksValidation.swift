import Foundation

/// The website's form rules (maham-tasks/src/lib/validation.ts), with their
/// messages' keys, so the app names the problem as the website does.
enum TasksValidation {
  /// zod 3's `.email()`.
  private static let email = try? NSRegularExpression(
    pattern: #"^(?!\.)(?!.*\.\.)([A-Z0-9_'+\-\.]*)[A-Z0-9_+-]@([A-Z0-9][A-Z0-9\-]*\.)+[A-Z]{2,}$"#,
    options: [.caseInsensitive])

  /// `emailSchema`: required, then a valid address.
  static func checkEmail(_ address: String) throws {
    if address.isEmpty { throw TasksActionError("validation.emailRequired") }
    let range = NSRange(address.startIndex..., in: address)
    guard email?.firstMatch(in: address, range: range) != nil else { throw TasksActionError("validation.emailInvalid") }
  }

  /// A person's name: 2 to 120 characters (`short` for one too short).
  static func checkName(_ name: String, short: String) throws {
    if name.utf16.count < 2 { throw TasksActionError(short) }
    if name.utf16.count > 120 { throw TasksActionError("validation.nameMax") }
  }
}
