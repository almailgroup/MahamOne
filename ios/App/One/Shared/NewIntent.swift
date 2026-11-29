import Foundation

/// What a new document, payment or expense starts with when another page
/// opens it: the web's `?client=`, `?method=` and `?vendor=` on the new
/// record's address. Set just before the page is opened; the form takes it
/// once, as it makes the new record.
@MainActor
enum NewIntent {
  private static var client: String?
  private static var method: String?

  /// The contact (client or vendor) and, for a payment, the way of paying.
  static func start(client: String? = nil, method: String? = nil) {
    self.client = client
    self.method = method
  }

  static func take() -> (client: String?, method: String?) {
    defer {
      client = nil
      method = nil
    }
    return (client, method)
  }
}
