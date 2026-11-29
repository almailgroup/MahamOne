import Foundation

// The changes of the team in words (`describeChange` of
// src/alerts/changes.ts), for the Updates page and the bell. Each change
// reads as what was done to what ("Voided invoice INV-0042"), with who did
// it apart. Changes about payroll and people data carry no names or
// amounts, so none are shown. The words come as English keys with their
// variables (`ChangeWords`), for the app's `t` and `tp`.

/// A change in words (`ChangeLine`).
public struct ChangeLine: Sendable, Hashable {
  /// Who made it.
  public var actor: ChangeWords
  /// What was done to what.
  public var text: ChangeWords
  /// The customer and the amount, when there are any to show; "" otherwise.
  public var detail: String
  public var important: Bool
  /// The text starts with the person it is about, who made it (or nobody
  /// did: a new owner taking over, an expiry reminder): it reads without
  /// the actor before it.
  public var named: Bool

  public init(actor: ChangeWords, text: ChangeWords, detail: String, important: Bool, named: Bool) {
    self.actor = actor
    self.text = text
    self.detail = detail
    self.important = important
    self.named = named
  }

  /// The line written with the app's `t` and `tp`.
  public func written(
    t: (String, [String: String]) -> String, tp: (Int, String, String, [String: String]) -> String
  ) -> WrittenChangeLine {
    WrittenChangeLine(
      actor: actor.text(t: t, tp: tp), text: text.text(t: t, tp: tp), detail: detail, important: important,
      named: named)
  }

  /// The line in a translator's language (the app's `Localization.translator`).
  public func written(_ translator: I18n.Translator) -> WrittenChangeLine {
    written(t: { translator.t($0, $1) }, tp: { translator.tp($0, $1, $2, $3) })
  }
}

/// A change in words, written in one language: what the web's `describeChange` returns.
public struct WrittenChangeLine: Sendable, Hashable {
  public var actor: String
  public var text: String
  public var detail: String
  public var important: Bool
  public var named: Bool

  public init(actor: String, text: String, detail: String, important: Bool, named: Bool) {
    self.actor = actor
    self.text = text
    self.detail = detail
    self.important = important
    self.named = named
  }
}

/// `describeChange(event, { money, date })`: a change in words. `language`
/// is the interface language (the web's `currentLanguage()`): Arabic reads
/// the Arabic names of customers, items and employees, and English
/// lowercases the labels it puts in the middle of a sentence. `money` and
/// `date` write amounts and `yyyy-MM-dd` days the reader's way; without
/// them an amount reads "120 KWD" and a day as it is, as on the web.
public func describeChange(
  _ event: ChangeFeedEvent, money: ((Double, String) -> String)? = nil, date: ((String) -> String)? = nil,
  language: InterfaceLanguage
) -> ChangeLine {
  ChangeWording(event: event, money: money, date: date, language: language).line()
}

/// `describeChange` with the company's formatting (`useFormat()`'s money and date).
public func describeChange(_ event: ChangeFeedEvent, format: CompanyFormat, language: InterfaceLanguage) -> ChangeLine {
  describeChange(
    event, money: { format.money($0, currency: $1) }, date: { format.date($0) }, language: language)
}

/// The helpers of src/alerts/changes.ts, for one change.
struct ChangeWording {
  let event: ChangeFeedEvent
  let money: ((Double, String) -> String)?
  let date: ((String) -> String)?
  let language: InterfaceLanguage

  private var arabic: Bool { language == .ar }
  private var summary: [String: JSONValue] { event.summary }

  /// `str(value)`: a text, trimmed; "" for anything else.
  static func str(_ value: JSONValue?) -> String {
    if case .string(let text)? = value { return WebJS.trim(text) }
    return ""
  }

  private func str(_ key: String) -> String { Self.str(summary[key]) }

  /// `a || b` for texts.
  private static func or(_ first: String, _ second: String) -> String { first.isEmpty ? second : first }

  /// `(arabic && str(s.xAr)) || str(s.x)`.
  private func local(_ fields: [String: JSONValue]?, _ key: String) -> String {
    Self.or(arabic ? Self.str(fields?[key + "Ar"]) : "", Self.str(fields?[key]))
  }

  /// `lower(text)`: lowercased in English only.
  private func lower(_ words: ChangeWords) -> ChangeWords { language == .en ? .lowercased(words) : words }

  /// `joined(...parts)`: the parts that aren't empty, with a space between them.
  private func joined(_ parts: ChangeWords...) -> ChangeWords { .joined(parts, " ") }

  // MARK: The record

  /// `documentName(summary)`: "invoice INV-0042" in the middle of a sentence.
  private func documentName() -> ChangeWords {
    let type = ChangeTables.documentTypes[str("type")]
    return joined(lower(.key(type?.one ?? "Document")), .literal(str("number")))
  }

  private func recordLabel() -> ChangeWords {
    lower(.key(ChangeTables.recordLabels[event.tbl] ?? "Record"))
  }

  private func requestLabel() -> ChangeWords {
    lower(.key(ChangeTables.requestLabels[str("request")] ?? "Approval request"))
  }

  /// `thing(event)`: the record a change is about, in a few words.
  private func thing() -> ChangeWords {
    if event.isPrivate {
      if event.tbl == "payRuns" {
        let period = str("period")
        // A left-to-right run in Arabic, so "2026-10" doesn't read "10-2026".
        let month = arabic ? "\u{2066}\(period)\u{2069}" : period
        return period.isEmpty ? .key("a pay run") : .key("the pay run for {month}", ["month": .literal(month)])
      }
      if event.tbl == "approvals" { return requestLabel() }
      return recordLabel()
    }
    switch event.tbl {
    case "documents":
      return documentName()
    case "payments":
      if event.kind == "cheque" || summary["method"] == .string("cheque") {
        return .key("cheque {number}", ["number": .literal(Self.or(Self.or(str("cheque"), str("number")), "—"))])
      }
      return .key("payment {number}", ["number": .literal(Self.or(str("number"), "—"))])
    case "securityCheques":
      return .key("security cheque {number}", ["number": .literal(Self.or(str("cheque"), "—"))])
    case "approvals":
      return joined(requestLabel(), .literal(str("number")))
    case "clients", "products":
      let name = local(summary, "name")
      return name.isEmpty ? recordLabel() : .literal(name)
    case "expenses":
      return .key("expense {number}", ["number": .literal(Self.or(str("number"), "—"))])
    case "journals":
      return .key("journal entry {number}", ["number": .literal(Self.or(str("number"), "—"))])
    default:
      return joined(recordLabel(), .literal(str("name")))
    }
  }

  // MARK: The text

  /// `foldText(event)`: ordinary changes folded together, "12 changes to invoices".
  private func foldText() -> ChangeWords {
    let things: ChangeWords
    if event.tbl == "documents", let type = ChangeTables.documentTypes[str("type")] {
      things = lower(.key(type.many))
    } else {
      things = lower(.key(changeKindLabel(event.kind)))
    }
    return .plural(event.count, "{count} change to {things}", "{count} changes to {things}", ["things": things])
  }

  /// `selfChange(event)`: a change of the team made by the member it is about.
  private var selfChange: Bool {
    guard let actor = event.actor, !actor.isEmpty else { return false }
    return actor == str("user")
  }

  /// `teamText(event)`.
  private func teamText() -> ChangeWords {
    let subject = WebJS.trim(event.subjectName)
    let name: ChangeWords = subject.isEmpty ? .key("a member") : .literal(subject)
    let role = lower(.key(MemberRole(rawValue: str("role")).flatMap { Roles.roleLabels[$0] } ?? "Member"))
    // `switch (s.reason)`: the text exactly, not trimmed.
    switch summary["reason"]?.string {
    case "joined":
      return .key("{name} joined the team as {role}", ["name": name, "role": role])
    case "left":
      return selfChange
        ? .key("{name} left the team", ["name": name]) : .key("Removed {name} from the team", ["name": name])
    case "ownership":
      return .key("Made {name} the owner", ["name": name])
    case "succession":
      return .key("{name} took over as the owner", ["name": name])
    case "permissions":
      return .key("Changed what {name} may do", ["name": name])
    default:
      // Their own role, changed as they handed over the company.
      return selfChange
        ? .key("{name} became {role}", ["name": name, "role": role])
        : .key("Made {name} {role}", ["name": name, "role": role])
    }
  }

  /// `namedInText(event)`: a change of the team said starting with the member it is about.
  private func namedInText() -> Bool {
    let reason = str("reason")
    if reason == "joined" || reason == "succession" { return true }
    if reason == "ownership" || reason == "permissions" { return false }
    return selfChange
  }

  /// `settingsText(event, format)`.
  private func settingsText() -> ChangeWords {
    let changes = summary["changes"]?.array?.map { WebJS.string($0) } ?? []
    var parts: [ChangeWords] = []
    if changes.contains("lockDate") {
      let day = str("lockDate")
      parts.append(
        day.isEmpty
          ? .key("Removed the lock date")
          : .key("Moved the lock date to {date}", ["date": .literal(date?(day) ?? day)]))
    }
    if changes.contains("numbering") { parts.append(.key("Changed the numbering")) }
    if changes.contains("approvalRules") { parts.append(.key("Changed the approval rules")) }
    return parts.isEmpty ? .key("Changed the company settings") : .joined(parts, " · ")
  }

  /// `actionText(event, what, name)`: what was done, as a sentence around the record.
  private func actionText(_ what: String, _ name: ChangeWords) -> ChangeWords {
    let thing = ["thing": name]
    switch what {
    case "added": return .key("Added {thing}", thing)
    case "deleted": return .key("Deleted {thing}", thing)
    case "voided": return .key("Voided {thing}", thing)
    case "restored": return .key("Restored {thing} from void", thing)
    case "issued": return .key("Issued {thing}", thing)
    case "edited":
      return event.tbl == "documents"
        ? .key("Edited {thing} after it was issued", thing) : .key("Changed {thing}", thing)
    case "deposited": return .key("Deposited {thing}", thing)
    case "cleared": return .key("Cleared {thing}", thing)
    case "returned": return .key("Marked {thing} as returned", thing)
    case "cancelled":
      return event.tbl == "approvals" ? .key("Took back the request: {thing}", thing) : .key("Cancelled {thing}", thing)
    case "cashed": return .key("Cashed {thing}", thing)
    case "held": return .key("Put {thing} back as held", thing)
    case "requested": return .key("Asked for approval: {thing}", thing)
    case "approved": return .key("Approved {thing}", thing)
    case "rejected": return .key("Turned down {thing}", thing)
    case "applied": return .key("Carried out {thing}", thing)
    case "paid": return .key("Marked {thing} as paid", thing)
    default: return .key("Changed {thing}", thing)
    }
  }

  /// `detailText(event, format)`: the customer and the amount of a change
  /// about a document, payment or cheque.
  private func detailText() -> String {
    if event.isPrivate || event.count > 1 { return "" }
    let client = local(summary, "client")
    // `typeof s.total === 'number' ? s.total : typeof s.amount === 'number' ? s.amount : null`.
    let amount = summary["total"]?.double ?? summary["amount"]?.double
    let currency = str("currency")
    var written = ""
    if let amount, !currency.isEmpty {
      written = money?(amount, currency) ?? "\(WebJS.numberString(amount)) \(currency)"
    }
    return [client, written].filter { !$0.isEmpty }.joined(separator: " · ")
  }

  /// `expiryText(event, format)`: an expiry reminder of the morning alerts,
  /// what is due, by nobody. Employees' papers and confidential ones say
  /// whose they are only through their link.
  private func expiryText() -> ChangeWords {
    let type = ChangeWords.key(SwDocTypes.info(str("type")).label)
    let title = str("title")
    let name = str("name")
    let paper: ChangeWords
    if event.isPrivate {
      paper =
        summary["employee"] == .bool(true)
        ? .key("An employee’s {document}", ["document": lower(type)]) : .key("A confidential document")
    } else {
      paper = joined(title.isEmpty ? type : .literal(title), .literal(name.isEmpty ? "" : "· \(name)"))
    }
    let rawDate = str("date")
    let day = ChangeWords.literal(!rawDate.isEmpty ? date?(rawDate) ?? rawDate : rawDate)
    switch summary["what"]?.string {
    case "expired": return .key("{document} expired on {date}", ["document": paper, "date": day])
    case "noscan": return .key("{document}: the new copy is not uploaded yet", ["document": paper])
    default: return .key("{document} expires on {date}", ["document": paper, "date": day])
    }
  }

  /// `issuedItems(s)`: who receives items issued, and what, from a change's
  /// summary: "1 Trouser, 2 T-shirts" and "Mohammed Ahmed (Security Guard)".
  private func issuedItems() -> (items: String, name: String) {
    let items = (summary["items"]?.array ?? []).map { item -> String in
      let fields = item.object
      // `String(i?.quantity ?? '')`.
      let quantity = WebJS.present(fields?["quantity"]).map { WebJS.string($0) } ?? ""
      return [quantity, local(fields, "name")].filter { !$0.isEmpty }.joined(separator: " ")
    }
    .filter { !$0.isEmpty }
    .joined(separator: arabic ? "، " : ", ")
    let person = local(summary, "name")
    let title = local(summary, "jobTitle")
    return (items, title.isEmpty ? person : "\(person) (\(title))")
  }

  /// `issueText(event)`: items issued to an employee, asked for or kept, in
  /// words; nil for any other change.
  private func issueText() -> ChangeWords? {
    let asked = event.tbl == "approvals" && str("request") == "stock_issue"
    if event.isPrivate || event.count > 1 || !(asked || event.tbl == "stockIssues") { return nil }
    let (items, name) = issuedItems()
    if name.isEmpty || items.isEmpty { return nil }
    let vars: [String: ChangeWords] = ["items": .literal(items), "name": .literal(name)]
    switch str("what") {
    case "requested": return .key("Issued {items} to {name}, waiting for approval", vars)
    case "approved", "applied": return .key("Confirmed the items issued to {name}: {items}", vars)
    case "rejected": return .key("Turned down the items to issue to {name}: {items}", vars)
    case "cancelled": return .key("Took back the items to issue to {name}: {items}", vars)
    case "added": return .key("Recorded {items} issued to {name}", vars)
    default: return nil
    }
  }

  // MARK: The line

  /// `describeChange(event, format)`.
  func line() -> ChangeLine {
    let who = WebJS.trim(event.actorName)
    let actor: ChangeWords = who.isEmpty ? .key("Someone in the team") : .literal(who)
    if event.kind == "document_expiry" {
      // Nobody did it: it reads without anyone before it.
      return ChangeLine(actor: actor, text: expiryText(), detail: "", important: event.important, named: true)
    }
    let text: ChangeWords
    if event.kind == "member" {
      text = teamText()
    } else if event.count > 1 {
      text = foldText()
    } else if event.tbl == "companies" {
      text = settingsText()
    } else {
      text = issueText() ?? actionText(str("what"), thing())
    }
    return ChangeLine(
      actor: actor, text: text, detail: detailText(), important: event.important,
      named: event.kind == "member" && namedInText())
  }
}

/// The labels describeChange and changeLink read, as the web has them
/// (English keys).
enum ChangeTables {
  /// `DOCUMENT_TYPES` of src/alerts/changes.ts: types of document, as the app names them.
  static let documentTypes: [String: (one: String, many: String)] = [
    "invoice": ("Invoice", "Invoices"),
    "quote": ("Quote", "Quotes"),
    "credit": ("Credit note", "Credit notes"),
    "bill": ("Bill", "Bills"),
    "vendor_credit": ("Vendor credit", "Vendor credits"),
    "proforma": ("Proforma invoice", "Proforma invoices"),
    "sales_order": ("Sales order", "Sales orders"),
    "purchase_order": ("Purchase order", "Purchase orders"),
    "delivery_note": ("Delivery note", "Delivery notes"),
  ]

  /// `RECORD_LABELS` (src/cloud/labels.ts): what a synced record is, in words.
  static let recordLabels: [String: String] = [
    "companies": "Company settings",
    "clients": "Contact",
    "products": "Item",
    "taxRates": "Tax rate",
    "documents": "Document",
    "payments": "Payment",
    "recurring": "Recurring invoice",
    "activities": "Activity entry",
    "accounts": "Account",
    "journals": "Journal",
    "expenses": "Expense",
    "attachments": "File",
    "vatReturns": "Tax return",
    "bankTransactions": "Bank statement line",
    "employees": "Employee",
    "complianceDocuments": "Document in the register",
    "renewals": "Renewal",
    "complianceMarks": "Compliance item",
    "peopleSettings": "People settings",
    "securityCheques": "Security cheque",
    "assets": "Fixed asset",
    "depreciationRuns": "Depreciation run",
    "yearEnds": "Year-end close",
    "payRuns": "Pay run",
    "payrollSettings": "Payroll settings",
    "leaveRecords": "Leave",
    "staffLoans": "Staff loan",
    "finalSettlements": "Final settlement",
    "warehouses": "Warehouse",
    "stockMovements": "Stock movement",
    "stockEntries": "Stock entry",
    "landedCosts": "Landed cost",
    "chequeLayouts": "Cheque layout",
    "vehicles": "Vehicle",
    "approvals": "Approval request",
    "letterTemplates": "Letter template",
    "employeeLetters": "Employee letter",
    "staffingCostings": "Manpower costing",
    "stockIssues": "Items issued",
  ]

  /// `KIND_LABELS` (src/features/approvals/labels.ts): what each kind of request asks for.
  static let requestLabels: [String: String] = [
    "invoice_edit": "Change to an issued document",
    "invoice_void": "Void",
    "invoice_unvoid": "Restore from void",
    "cheque_create": "New cheque",
    "cheque_edit": "Change to a cheque",
    "cheque_delete": "Cheque deleted",
    "cheque_replace": "Cheque replaced",
    "security_cheque_cash": "Security cheque cashed",
    "payroll": "Pay run",
    "letter": "Employee letter",
    "stock_issue": "Items issued",
  ]

  /// `DOCUMENT_ROUTES` (src/app/company.tsx): where each type of document is listed.
  static let documentRoutes: [String: String] = [
    "invoice": "/invoices",
    "quote": "/quotes",
    "credit": "/credits",
    "bill": "/bills",
    "vendor_credit": "/vendor-credits",
    "proforma": "/proformas",
    "sales_order": "/sales-orders",
    "purchase_order": "/purchase-orders",
    "delivery_note": "/delivery-notes",
  ]
}
