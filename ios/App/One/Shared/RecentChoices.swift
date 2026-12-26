import MahamKit

/// What was chosen lately, newest first: the pickers of the forms show these above the whole list.
/// Read from the company's records when a picker opens, so it is the same on every device and
/// nothing is kept about the person.
@MainActor
enum RecentChoices {
  private static let most = 4

  /// The clients (or vendors) of the newest documents and payments.
  static func contacts(_ one: OneData, purchase: Bool) -> [String] {
    var last: [String: String] = [:]
    for doc in one.records(.documents) where DocType(rawValue: doc.str("type"))?.isPurchase == purchase {
      note(&last, doc.str("clientId"), doc.str("createdAt"))
    }
    let side = purchase ? "out" : "in"
    for payment in one.records(.payments) where (payment.str("direction") == "out" ? "out" : "in") == side {
      note(&last, payment.str("clientId"), payment.str("createdAt"))
    }
    if purchase {
      for expense in one.records(.expenses) { note(&last, expense.str("vendorId"), expense.str("createdAt")) }
    }
    return newest(last)
  }

  /// The items of the newest documents.
  static func products(_ one: OneData, purchase: Bool) -> [String] {
    var last: [String: String] = [:]
    for doc in one.records(.documents) where DocType(rawValue: doc.str("type"))?.isPurchase == purchase {
      let at = doc.str("createdAt")
      for line in doc.list("items") { note(&last, line.str("productId"), at) }
    }
    return newest(last)
  }

  /// The categories of the newest expenses and bills.
  static func categories(_ one: OneData) -> [String] {
    var last: [String: String] = [:]
    for expense in one.records(.expenses) { note(&last, expense.str("accountId"), expense.str("createdAt")) }
    for doc in one.records(.documents) where doc.str("type") == DocType.bill.rawValue {
      let at = doc.str("createdAt")
      for line in doc.list("items") { note(&last, line.str("accountId"), at) }
    }
    return newest(last)
  }

  private static func note(_ last: inout [String: String], _ id: String, _ at: String) {
    guard !id.isEmpty else { return }
    if let known = last[id], known >= at { return }
    last[id] = at
  }

  private static func newest(_ last: [String: String]) -> [String] {
    last.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(most).map(\.key)
  }
}
