import Foundation

/// What a new document, payment or expense starts with when another page
/// opens it: the web's `?client=`, `?method=` and `?vendor=` on the new
/// record's address. Set just before the page is opened; the form takes it
/// once, as it makes the new record.
@MainActor
enum NewIntent {
  private static var client: String?
  private static var method: String?
  /// When it was handed over: a form opened later some other way starts empty.
  private static var at = Date.distantPast
  private static var fresh: Bool { Date().timeIntervalSince(at) < 60 }

  /// The contact (client or vendor) and, for a payment, the way of paying.
  static func start(client: String? = nil, method: String? = nil) {
    filled = nil
    at = Date()
    self.client = client
    self.method = method
  }

  /// What the assistant was told, for the form it opens: a contact's or an item's name, the
  /// amount and its currency when that is known, what it is for, and the document a payment is for.
  struct Filled {
    var name = ""
    var amount: Double?
    var currency: String?
    var note = ""
    var document: String?
    var at = Date()
  }

  private static var filled: Filled?

  static func fill(name: String, amount: Double?, currency: String? = nil, note: String, document: String? = nil) {
    filled = Filled(name: name, amount: amount, currency: currency, note: note, document: document)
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
    at = Date()
    client = vendor
    self.items = items
  }

  static func takeItems() -> [(productId: String, quantity: Double)] {
    defer { items = [] }
    return fresh ? items : []
  }

  private static var employee: String?
  private static var letterKind: String?

  /// The employee a new letter or an issue of items is for (`?employee=`), and the
  /// kind of letter to start from (`?letter=`: its first template of that kind).
  static func start(employee: String, letterKind: String? = nil) {
    at = Date()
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
    return fresh ? employee : nil
  }

  static func takeLetterKind() -> String? {
    defer { letterKind = nil }
    return fresh ? letterKind : nil
  }

  static func take() -> (client: String?, method: String?) {
    defer {
      client = nil
      method = nil
    }
    return fresh ? (client, method) : (nil, nil)
  }

  /// All of it at once, for a form to keep: records arriving while it opens start it again, and
  /// what was handed over is there to take only once.
  struct Handed {
    var client: String?
    var method: String?
    var items: [(productId: String, quantity: Double)] = []
    var said = Filled()
  }

  static func takeAll() -> Handed {
    let items = takeItems()
    let first = take()
    return Handed(client: first.client, method: first.method, items: items, said: takeFilled())
  }
}
