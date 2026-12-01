import Foundation

/// The cheque a request (#9) would record or is about, as the approver and
/// whoever asked see it (`ChequeSummary`).
public struct PmChequeSummary: Equatable, Sendable {
  /// Issued ("out") or received ("in").
  public var direction: String
  /// A security (guarantee) cheque rather than a payment.
  public var security: Bool
  public var clientId: String?
  public var number: String
  public var bank: String
  public var amount: Double
  public var currency: String
  /// The date it was written or received (the payment's date).
  public var date: String?
  /// The date written on the cheque.
  public var chequeDate: String?
  /// Payable to (issued) or signed by (received).
  public var drawer: String
  /// The documents it would pay.
  public var documentIds: [String]

  public init(
    direction: String, security: Bool, clientId: String?, number: String, bank: String, amount: Double,
    currency: String, date: String?, chequeDate: String?, drawer: String, documentIds: [String]
  ) {
    self.direction = direction
    self.security = security
    self.clientId = clientId
    self.number = number
    self.bank = bank
    self.amount = amount
    self.currency = currency
    self.date = date
    self.chequeDate = chequeDate
    self.drawer = drawer
    self.documentIds = documentIds
  }
}

/// One field a change of a cheque asks to change (`ChequeFieldChange`): nil
/// when the field has no value on that side.
public struct PmChequeFieldChange: Equatable, Sendable, Identifiable {
  public let field: String
  /// What the field is called (an English key).
  public let label: String
  public let before: JSONValue?
  public let after: JSONValue?
  public var id: String { field }

  public init(field: String, label: String, before: JSONValue?, after: JSONValue?) {
    self.field = field
    self.label = label
    self.before = before
    self.after = after
  }
}

/// What a cheque request says (src/features/approvals/cheque-changes.ts):
/// the cheque it would record or change, and for a change what it changes.
public enum PmChequeChanges {
  private static func text(_ value: JSONValue?) -> String { value?.string ?? "" }
  private static func amountOf(_ value: JSONValue?) -> Double { value?.double ?? 0 }
  private static func dateOf(_ value: JSONValue?) -> String? {
    guard let text = value?.string, !text.isEmpty else { return nil }
    return text
  }
  private static func nonEmpty(_ text: String) -> String? { text.isEmpty ? nil : text }

  /// `fromPayment(payment)`.
  static func fromPayment(_ payment: JSONValue) -> PmChequeSummary {
    let cheque: JSONValue = WebJS.truthy(payment["cheque"]) ? (payment["cheque"] ?? .object([:])) : .object([:])
    let allocations = payment["allocations"]?.array ?? []
    return PmChequeSummary(
      direction: payment["direction"] == .string("out") ? "out" : "in",
      security: false,
      clientId: nonEmpty(text(payment["clientId"])),
      number: text(cheque["number"]),
      bank: text(cheque["bank"]),
      amount: amountOf(payment["amount"]),
      currency: text(payment["currency"]),
      date: dateOf(payment["date"]),
      chequeDate: dateOf(cheque["date"]),
      drawer: text(cheque["drawer"]),
      documentIds: allocations.map { text($0["documentId"]) }.filter { !$0.isEmpty })
  }

  /// `fromSecurity(cheque)`.
  static func fromSecurity(_ cheque: JSONValue) -> PmChequeSummary {
    PmChequeSummary(
      direction: cheque["direction"] == .string("out") ? "out" : "in",
      security: true,
      clientId: nonEmpty(text(cheque["clientId"])),
      number: text(cheque["number"]),
      bank: text(cheque["bank"]),
      amount: amountOf(cheque["amount"]),
      currency: text(cheque["currency"]),
      date: nil,
      chequeDate: dateOf(cheque["date"]),
      drawer: text(cheque["drawer"]),
      documentIds: [])
  }

  /// `chequeSummary(request)`: the cheque a request would record (a new
  /// one, a replacement, a cashed one) or is about; nil for a request that
  /// isn't about a cheque.
  public static func summary(_ request: JSONValue) -> PmChequeSummary? {
    guard PmConfirm.isChequeRequest(request) else { return nil }
    let after = WebJS.present(request["after"]) ?? .object([:])
    let before = WebJS.present(request["before"]) ?? .object([:])
    if let proposal = PmConfirm.proposedPayment(request) { return fromPayment(proposal) }
    let kind = request.dcText("kind")
    if kind == "cheque_replace" || kind == "security_cheque_cash" {
      return PmChequeSummary(
        direction: after["direction"] == .string("out") ? "out" : "in",
        security: kind == "security_cheque_cash",
        clientId: nonEmpty(text(after["clientId"])),
        number: text(after["number"]),
        bank: text(after["bank"]),
        amount: amountOf(after["amount"]),
        currency: text(after["currency"]),
        date: dateOf(after["date"]),
        chequeDate: dateOf(after["chequeDate"]),
        drawer: text(after["drawer"]),
        documentIds: [])
    }
    if request["subjectTbl"] == .string("securityCheques") {
      return fromSecurity(kind == "cheque_delete" ? before : after)
    }
    return fromPayment(before)
  }

  /// `FIELD_LABELS`: what each field a cheque request changes is called (English keys).
  public static let fieldLabels: [String: String] = [
    "method": "Method", "direction": "Direction", "clientId": "Contact", "date": "Date", "amount": "Amount",
    "currency": "Currency", "exchangeRate": "Exchange rate", "accountId": "Account", "provider": "Provider",
    "fee": "Fee", "feeAccountId": "Fee account", "creditId": "Credit", "reference": "Reference", "notes": "Notes",
    "allocations": "Documents it pays", "purpose": "Purpose", "cheque.number": "Cheque number",
    "cheque.bank": "Bank", "cheque.date": "Cheque date", "cheque.drawer": "Payee or drawer",
    "cheque.drawerCivilId": "Civil ID", "number": "Cheque number", "bank": "Bank", "drawer": "Payee or drawer",
    "drawerCivilId": "Civil ID",
  ]

  /// The order the web lists the fields in: as `paymentParts` and
  /// `securityParts` write them, the cheque's own fields after the payment's.
  /// (A stored request keeps no order of its fields.)
  static let paymentOrder =
    PmChequeApprovals.paymentFields + PmChequeApprovals.chequeFields.map { "cheque.\($0)" }
  static let securityOrder = PmChequeApprovals.securityFields

  /// `flat(parts)`: a payment's cheque fields as `cheque.number`, … (none for no cheque).
  static func flat(_ parts: JSONValue) -> [String: JSONValue] {
    var out: [String: JSONValue] = [:]
    for (key, value) in WebJS.spread(parts) {
      if key == "cheque" {
        switch value {
        case .object, .array:
          for (sub, inner) in WebJS.spread(value) { out["cheque.\(sub)"] = inner }
        default:
          break
        }
      } else {
        out[key] = value
      }
    }
    return out
  }

  /// `chequeFieldChanges(request)`: the fields a change of a cheque asks to
  /// change, as they are and as asked (none for other requests).
  public static func fieldChanges(_ request: JSONValue) -> [PmChequeFieldChange] {
    guard request["kind"] == .string("cheque_edit") else { return [] }
    let before = WebJS.present(request["before"]) ?? .object([:])
    let after = WebJS.present(request["after"]) ?? .object([:])
    let payments = request["subjectTbl"] == .string("payments")
    let asked = payments ? PmChequeApprovals.paymentParts(after) : PmChequeApprovals.securityParts(after)
    let a = flat(before)
    let b = flat(asked)
    let order = payments ? paymentOrder : securityOrder
    // `new Set([...keys(a), ...keys(b)])`: what is now, then what is only asked for.
    func ordered(_ keys: some Sequence<String>) -> [String] {
      keys.sorted { left, right in
        let l = order.firstIndex(of: left) ?? order.count
        let r = order.firstIndex(of: right) ?? order.count
        return l != r ? l < r : left < right
      }
    }
    let fields = ordered(a.keys) + ordered(b.keys.filter { a[$0] == nil })
    return fields.filter { !Roles.sameData(a[$0], b[$0]) }.map { field in
      PmChequeFieldChange(field: field, label: fieldLabels[field] ?? "Changed", before: a[field], after: b[field])
    }
  }
}
