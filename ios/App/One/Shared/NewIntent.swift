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
    filled = nil
    self.client = client
    self.method = method
  }

  /// What the assistant was told, for the form it opens: a contact's or an item's name, the
  /// amount, and what it is for.
  struct Filled {
    var name = ""
    var amount: Double?
    var note = ""
    var at = Date()
  }

  private static var filled: Filled?

  static func fill(name: String, amount: Double?, note: String) {
    filled = Filled(name: name, amount: amount, note: note)
  }

  static func takeFilled() -> Filled {
    defer { filled = nil }
    // Only for the form it opened, never one opened later some other way.
    guard let filled, Date().timeIntervalSince(filled.at) < 20 else { return Filled() }
    return filled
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
  private static var letterKind: String?

  /// The employee a new letter or an issue of items is for (`?employee=`), and the
  /// kind of letter to start from (`?letter=`: its first template of that kind).
  static func start(employee: String, letterKind: String? = nil) {
    self.employee = employee
    self.letterKind = letterKind
  }

  /// Nothing waiting: a link followed starts from what its own address hands over.
  static func clear() {
    client = nil
    method = nil
    items = []
    employee = nil
    letterKind = nil
    filled = nil
  }

  static func takeEmployee() -> String? {
    defer { employee = nil }
    return employee
  }

  static func takeLetterKind() -> String? {
    defer { letterKind = nil }
    return letterKind
  }

  static func take() -> (client: String?, method: String?) {
    defer {
      client = nil
      method = nil
    }
    return (client, method)
  }
}
