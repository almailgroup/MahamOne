import Foundation

/// This company's own values that are never sent to the AI assistant, as
/// this device holds them (src/features/ai/known-values.ts): the ID numbers
/// and bank details of its employees (and of the pay runs, which keep their
/// own copies), the Civil IDs of its customers and vendors, of whoever
/// signed for a delivery and of the drawers of cheques, the numbers of
/// identity and other private papers in the register, and its own IBANs and
/// account numbers. Questions are checked against them (AIPrivacy) before
/// anything is sent. Keep them in memory only while the chat is open.
public enum AIKnownValues {
  /// `EMPLOYEE_FIELDS`
  static let employeeFields: [(String, AIHiddenKind)] = [
    ("civilId", .id), ("passportNumber", .id), ("residencyNumber", .id), ("workPermitNumber", .id),
    ("centralCardNumber", .id), ("pifssNumber", .id), ("iban", .iban), ("accountNumber", .account),
  ]

  /// `PAY_LINE_FIELDS`
  static let payLineFields: [(String, AIHiddenKind)] = [
    ("civilId", .id), ("centralCardNumber", .id), ("iban", .iban), ("accountNumber", .account),
  ]

  /// `PRIVATE_PAPERS`: papers whose number is never sent, whoever owns them.
  public static let privatePapers: Set<String> = [
    "civil_id", "passport", "residency", "work_permit", "central_agency_card", "driving_licence",
    "health_insurance", "employment_contract", "authorised_signatories", "pam_salary_certificate",
    "customer_cost",
  ]

  /// `knownValues(companyId)`, from the records as stored (`read(table)`
  /// gives every record of a table, e.g. `Mirror.records`). Records are read
  /// in the order of their ids, as the web's database lists them.
  public static func values(companyId: String, read: (String) -> [JSONValue]) -> [AIKnownValue] {
    func of(_ table: String) -> [JSONValue] {
      read(table)
        .filter { $0["companyId"]?.string == companyId }
        .sorted { WebJS.less($0["id"]?.string ?? "", $1["id"]?.string ?? "") }
    }
    let employees = of(RecordKind.employees.rawValue)
    let clients = of(RecordKind.clients.rawValue)
    let company = read(RecordKind.companies.rawValue).first { $0["id"]?.string == companyId }
    let accounts = of(RecordKind.accounts.rawValue)
    let runs = of(RecordKind.payRuns.rawValue)
    // Only delivery notes say who signed for the goods.
    let deliveries = of(RecordKind.documents.rawValue).filter { $0["type"]?.string == "delivery_note" }
    let payments = of(RecordKind.payments.rawValue)
    let cheques = of(RecordKind.securityCheques.rawValue)
    let papers = of(RecordKind.complianceDocuments.rawValue)

    var found: [AIKnownValue] = []
    // Records from older versions or other devices may miss a field, or hold another type.
    func add(_ value: JSONValue?, _ kind: AIHiddenKind) {
      if case .string(let text)? = value, !WebJS.trim(text).isEmpty { found.append(AIKnownValue(value: text, kind: kind)) }
    }
    for employee in employees {
      for (field, kind) in employeeFields { add(employee[field], kind) }
    }
    // Customers and vendors alike (vendors are clients that sell to the company).
    for client in clients { add(client["civilId"], .id) }
    add(company?["bankAccount"]?["iban"], .iban)
    add(company?["bankAccount"]?["accountNumber"], .account)
    for account in accounts {
      add(account["bank"]?["iban"], .iban)
      add(account["bank"]?["accountNumber"], .account)
    }
    for run in runs {
      for line in run["lines"]?.array ?? [] {
        for (field, kind) in payLineFields { add(line[field], kind) }
      }
    }
    for note in deliveries { add(note["receiverCivilId"], .id) }
    for payment in payments { add(payment["cheque"]?["drawerCivilId"], .id) }
    for cheque in cheques { add(cheque["drawerCivilId"], .id) }
    for paper in papers {
      if let type = paper["type"]?.string, privatePapers.contains(type) { add(paper["number"], .id) }
    }
    return found
  }

  /// The values of the company a mirror holds.
  public static func values(in mirror: Mirror) -> [AIKnownValue] {
    values(companyId: mirror.companyId, read: mirror.records)
  }
}
