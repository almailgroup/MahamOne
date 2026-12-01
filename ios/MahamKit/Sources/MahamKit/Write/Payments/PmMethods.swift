import Foundation

// How people pay in Kuwait and where each kind of payment is booked
// (src/lib/payment-methods.ts), the cheque register's rules the writes use
// (src/lib/cheques.ts, the print record of src/lib/cheque-print.ts) and the
// payment link check (src/lib/whatsapp.ts `isValidPaymentLink`).

/// A way of paying (`PaymentMethodInfo`).
public struct PmMethod: Sendable, Equatable {
  public let value: String
  /// English label (show it with `t`).
  public let label: String
  /// Offered for new payments received.
  public let inward: Bool
  /// Offered for new payments made.
  public let outward: Bool
  /// Providers that can be named ("link", "bnpl").
  public let providers: String?
  /// The provider may keep a fee (payments received only).
  public let fee: Bool
  /// Cash in hand: the cash rules of the business activity apply.
  public let cash: Bool

  init(
    _ value: String, _ label: String, inward: Bool, outward: Bool, providers: String? = nil, fee: Bool = false,
    cash: Bool = false
  ) {
    self.value = value
    self.label = label
    self.inward = inward
    self.outward = outward
    self.providers = providers
    self.fee = fee
    self.cash = cash
  }
}

/// A provider of payment links or buy-now-pay-later (`PAYMENT_PROVIDERS`).
public struct PmProvider: Sendable, Equatable {
  public let value: String
  public let label: String
  /// "link", "bnpl" or "any".
  public let kind: String
}

/// One of the accounts payments post to (`PAYMENT_ACCOUNTS`).
public struct PmAccountSpec: Sendable, Equatable {
  public let code: String
  public let name: String
  public let nameAr: String
  public let type: String
}

public enum PmMethods {
  /// `PAYMENT_METHODS`, in the web's order.
  public static let all: [PmMethod] = [
    PmMethod("bank_transfer", "Bank transfer", inward: true, outward: true),
    PmMethod("knet", "KNET", inward: true, outward: true, fee: true),
    PmMethod("cash", "Cash", inward: true, outward: true, cash: true),
    PmMethod("wamd", "WAMD", inward: true, outward: true),
    PmMethod("cheque", "Cheque", inward: true, outward: true),
    PmMethod("link", "Payment link", inward: true, outward: false, providers: "link", fee: true),
    PmMethod("card", "Credit card", inward: true, outward: true, fee: true),
    PmMethod("bnpl", "Buy now, pay later", inward: true, outward: false, providers: "bnpl", fee: true),
    PmMethod("cod", "Cash on delivery", inward: true, outward: false, cash: true),
    PmMethod("credit_note", "Credit note", inward: true, outward: true),
    PmMethod("other", "Other", inward: true, outward: true),
    // Kept for payments recorded before; not offered any more.
    PmMethod("paypal", "PayPal", inward: false, outward: false),
    PmMethod("stripe", "Stripe", inward: false, outward: false),
    PmMethod("mobile_money", "Mobile money", inward: false, outward: false),
  ]

  /// `methodInfo(method)`.
  public static func info(_ method: String) -> PmMethod {
    all.first { $0.value == method } ?? PmMethod(method, method, inward: false, outward: false)
  }

  /// `offeredMethods(direction, { current, creditNotes })`.
  public static func offered(_ direction: String, current: String? = nil, creditNotes: Bool = true) -> [PmMethod] {
    all.filter { m in
      m.value == current
        || ((direction == "in" ? m.inward : m.outward) && (m.value != "credit_note" || creditNotes))
    }
  }

  /// `isCashMethod`.
  public static func isCash(_ method: String) -> Bool { info(method).cash }

  /// `takesFee(method, direction)`: payments received by KNET, card, link or buy-now-pay-later.
  public static func takesFee(_ method: String, _ direction: String) -> Bool {
    direction == "in" && info(method).fee
  }

  /// `PAYMENT_PROVIDERS`.
  public static let providers: [PmProvider] = [
    PmProvider(value: "myfatoorah", label: "MyFatoorah", kind: "link"),
    PmProvider(value: "tap", label: "Tap", kind: "link"),
    PmProvider(value: "upayments", label: "UPayments", kind: "link"),
    PmProvider(value: "hesabe", label: "Hesabe", kind: "link"),
    PmProvider(value: "ottu", label: "Ottu", kind: "link"),
    PmProvider(value: "bank", label: "Bank payment link", kind: "link"),
    PmProvider(value: "taly", label: "Taly", kind: "bnpl"),
    PmProvider(value: "deema", label: "Deema", kind: "bnpl"),
    PmProvider(value: "tabby", label: "Tabby", kind: "bnpl"),
    PmProvider(value: "other", label: "Other", kind: "any"),
  ]

  /// `providersFor(method)`: none for a method without providers.
  public static func providersFor(_ method: String) -> [PmProvider] {
    guard let kind = info(method).providers else { return [] }
    return providers.filter { $0.kind == kind || $0.kind == "any" }
  }

  /// `providerLabel(provider)` (English).
  public static func providerLabel(_ provider: String) -> String {
    providers.first { $0.value == provider }?.label ?? provider
  }

  /// `defaultDestination(method, direction, hasCheque)`: "cash", "bank", "clearing" or "cheques".
  public static func defaultDestination(_ method: String, _ direction: String, hasCheque: Bool = true) -> String {
    if method == "cheque" && hasCheque { return "cheques" }
    if isCash(method) { return "cash" }
    if direction == "in" && (method == "knet" || method == "card" || method == "link" || method == "bnpl") {
      return "clearing"
    }
    return "bank"
  }

  /// `PAYMENT_ACCOUNTS`: created when a company lacks them.
  public static let accounts: [String: PmAccountSpec] = [
    "clearing": PmAccountSpec(
      code: "1020", name: "KNET and card settlements", nameAr: "تسويات كي نت والبطاقات", type: "asset_current"),
    "chequesReceived": PmAccountSpec(
      code: "1150", name: "Post-dated cheques received", nameAr: "شيكات آجلة مستلمة", type: "asset_current"),
    "chequesIssued": PmAccountSpec(
      code: "2150", name: "Post-dated cheques issued", nameAr: "شيكات آجلة صادرة", type: "liability_current"),
    "cardFees": PmAccountSpec(code: "6180", name: "KNET and card fees", nameAr: "عمولات كي نت والبطاقات", type: "expense"),
  ]

  /// `findPaymentAccount(accounts, key, template)`: in the Kuwait chart the
  /// code decides; other charts must match the name too.
  public static func findAccount(_ accounts: [JSONValue], _ key: String, template: String) -> JSONValue? {
    guard let spec = PmMethods.accounts[key] else { return nil }
    func named(_ a: JSONValue) -> Bool {
      WebJS.trim(a.dcText("name")).lowercased() == spec.name.lowercased()
        || a["nameAr"]?.string.map(WebJS.trim) == spec.nameAr
    }
    let usable = accounts.filter { !WebJS.truthy($0["archived"]) && $0["type"] == .string(spec.type) }
    return usable.first { $0["code"] == .string(spec.code) && (template == "kw" || named($0)) }
      ?? usable.first(where: named)
  }

  /// `freeAccountCode(accounts, wanted)`: the wanted code, or the next free number after it.
  public static func freeAccountCode(_ accounts: [JSONValue], _ wanted: String) -> String {
    let taken = Set(accounts.map { WebJS.string($0["code"]) })
    if !taken.contains(wanted) { return wanted }
    let width = wanted.utf16.count
    guard var n = Int(wanted) else { return wanted }
    while true {
      n += 1
      let code = WebJS.padStart(String(n), width)
      if !taken.contains(code) { return code }
    }
  }

  // MARK: Cash rules

  /// `kwdValue(amount, currency, companyCurrency, rate)`.
  public static func kwdValue(_ amount: Double, _ currency: String, _ companyCurrency: String, _ rate: Double?) -> Double? {
    if currency == "KWD" { return amount }
    if companyCurrency == "KWD", let rate, rate > 0 { return Money.toNumber(Money.dec(amount) * Money.dec(rate)) }
    return nil
  }

  /// What the cash rules say of a payment received (`CashCheck`).
  public enum CashCheck: Equatable, Sendable {
    case ok
    case banned
    case overLimit(Double)
    case limited(Double)
  }

  /// `checkCash(activity, method, direction, amountKwd)`.
  public static func checkCash(_ activity: String?, _ method: String, _ direction: String, _ amountKwd: Double?)
    -> CashCheck
  {
    if direction != "in" || !isCash(method) { return .ok }
    guard let limit = KuwaitRules.cashLimit(activity) else { return .ok }
    if limit == 0 { return .banned }
    guard let amountKwd else { return .limited(limit) }
    return Money.toMinor(amountKwd, 3) > Money.toMinor(limit, 3) ? .overLimit(limit) : .ok
  }

  /// `cashAllowed(activity)`.
  public static func cashAllowed(_ activity: String?) -> Bool { KuwaitRules.cashLimit(activity) != 0 }

  // MARK: Links

  /// `isValidPaymentLink(value)`: http(s) with a host name.
  public static func isValidLink(_ value: String) -> Bool {
    let text = WebJS.trim(value)
    let lower = text.lowercased()
    let rest: Substring
    if lower.hasPrefix("https://") {
      rest = text.dropFirst(8)
    } else if lower.hasPrefix("http://") {
      rest = text.dropFirst(7)
    } else {
      return false
    }
    if rest.isEmpty || rest.unicodeScalars.contains(where: WebJS.isSpace) { return false }
    guard let host = URLComponents(string: text)?.host?.lowercased(), !host.isEmpty else { return false }
    return host.contains(".") || host == "localhost"
  }
}

/// The cheque register's rules the writes use (src/lib/cheques.ts and the
/// print record of src/lib/cheque-print.ts).
public enum PmChequeRules {
  /// `paymentMinor(payment, companyCurrency, precision)`: in company-currency minor units.
  public static func paymentMinor(_ payment: JSONValue, _ companyCurrency: String, _ precision: Int) -> Int64 {
    let rate: Decimal
    if payment.dcText("currency") == companyCurrency {
      rate = 1
    } else if let r = payment["exchangeRate"]?.double, r > 0 {
      rate = Money.dec(r)
    } else {
      rate = 1
    }
    return Money.toMinor(DcJS.dec(payment["amount"]) * rate, precision)
  }

  /// `isOpenCheque(status)`: in hand (or issued) or deposited.
  public static func isOpen(_ status: String) -> Bool { status == "held" || status == "deposited" }

  /// `bankName(value, language)`: a bank's name from its code, or the text as entered.
  public static func bankName(_ value: String, arabic: Bool) -> String {
    let text = WebJS.trim(value)
    guard let bank = Kuwait.banks.first(where: { $0.code == text.uppercased() }) else { return text }
    return arabic ? bank.name.ar : bank.name.en
  }

  /// `printedLeafNumber(cheque)`.
  public static func printedLeafNumber(_ cheque: JSONValue) -> String {
    let printed = WebJS.trim(cheque["printedText"]?["number"]?.string ?? "")
    return printed.isEmpty ? WebJS.trim(cheque.dcText("number")) : printed
  }

  /// `lostChequeLeaves(before, after)`: the cheque leaves recorded on
  /// `before` (the one printed, the spoiled ones) that `after` no longer
  /// records: a device on an older version of the app changed a printed
  /// cheque into another way of paying, or deleted it.
  public static func lostChequeLeaves(_ before: JSONValue?, _ after: JSONValue?) -> [String] {
    func recorded(_ payment: JSONValue?) -> [String] {
      guard let cheque = WebJS.present(payment?["cheque"]) else { return [] }
      var numbers: [String] = []
      if WebJS.truthy(cheque["printedAt"]) { numbers.append(printedLeafNumber(cheque)) }
      numbers += cheque.dcList("spoiledLeaves").map { WebJS.trim($0.dcText("number")) }
      return numbers.filter { !$0.isEmpty }
    }
    let kept = Set(recorded(after))
    var seen = Set<String>()
    return recorded(before).filter { !kept.contains($0) && seen.insert($0).inserted }
  }

  /// `onSpoiledLeaf(cheque)`.
  public static func onSpoiledLeaf(_ cheque: JSONValue) -> Bool {
    let number = WebJS.trim(cheque.dcText("number"))
    return cheque.dcList("spoiledLeaves").contains { WebJS.trim($0.dcText("number")) == number }
  }

  /// `printedFaceChanged(before, after)`: a printed cheque no longer says what its leaf says.
  static func printedFaceChanged(_ before: JSONValue, _ after: JSONValue) -> Bool {
    guard let a = WebJS.present(before["cheque"]), WebJS.truthy(a["printedAt"]) else { return false }
    guard let b = WebJS.present(after["cheque"]) else { return true }
    let drawer = WebJS.trim(a.dcText("drawer"))
    return WebJS.trim(a.dcText("number")) != WebJS.trim(b.dcText("number"))
      || WebJS.trim(a.dcText("bank")).uppercased() != WebJS.trim(b.dcText("bank")).uppercased()
      || a["date"] != b["date"]
      || drawer != WebJS.trim(b.dcText("drawer"))
      || (drawer.isEmpty && before["clientId"] != after["clientId"])
      || Money.toMinor(DcJS.dec(before["amount"]), 3) != Money.toMinor(DcJS.dec(after["amount"]), 3)
      || before["currency"] != after["currency"]
  }

  /// `spoilPrintedLeaf(printed, next, reason, at)`: the print taken off and its leaf added to the spoiled ones.
  static func spoilPrintedLeaf(_ printed: JSONValue, _ next: JSONValue, reason: String, at: String) -> JSONValue {
    var rest = WebJS.spread(next)
    for key in ["printedAt", "printedLayoutId", "printedText", "crossed"] { rest.removeValue(forKey: key) }
    var leaf: [String: JSONValue] = [
      "number": .string(WebJS.truthy(printed["printedAt"]) ? printedLeafNumber(printed) : printed.dcText("number")),
      "at": .string(at), "reason": .string(WebJS.trim(reason)),
    ]
    if WebJS.truthy(printed["printedText"]) { leaf["printedText"] = printed["printedText"] }
    rest["spoiledLeaves"] = .array(printed.dcList("spoiledLeaves") + [.object(leaf)])
    return .object(rest)
  }
}
