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

  private static var items: [(productId: String, quantity: Double)] = []

  /// The items a new purchase order starts with, and how many of each (the low stock report's order).
  static func start(vendor: String?, items: [(productId: String, quantity: Double)]) {
    client = vendor
    self.items = items
  }

  static func takeItems() -> [(productId: String, quantity: Double)] {
    defer { items = [] }
    return items
  }

  private static var employee: String?

  /// The employee a new letter or an issue of items is for (`?employee=`).
  static func start(employee: String) { self.employee = employee }

  static func takeEmployee() -> String? {
    defer { employee = nil }
    return employee
  }

  static func take() -> (client: String?, method: String?) {
    defer {
      client = nil
      method = nil
    }
    return (client, method)
  }
}
