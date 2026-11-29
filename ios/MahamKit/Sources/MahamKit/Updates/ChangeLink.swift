import Foundation

/// `changeLink(event)` (src/features/notifications/links.ts): where a change
/// of the team opens, as the web app's path ("/invoices/abc"): the record
/// when it has a page of its own, otherwise its list or its settings. A fold
/// of several changes opens the list. Nil when there is nothing to open (a
/// deleted record has only its list). The app maps the path to its own route.
public func changeLink(_ event: ChangeFeedEvent) -> String? {
  let summary = event.summary
  let one = event.count == 1 && event.op != "delete" && event.op != "mixed"
  let id = encodeURIComponent(event.recordId)
  // An expiry reminder: the paper, or the employee whose paper it is.
  if event.kind == "document_expiry" {
    if event.tbl == "employees" { return "/employees/\(id)" }
    return event.recordId.isEmpty ? "/compliance/documents" : "/compliance/documents?doc=\(id)"
  }
  /// `one ? `${base}/${id}` : base`.
  func page(_ base: String) -> String { one ? "\(base)/\(id)" : base }
  switch event.tbl {
  case "documents":
    // `String(s.type ?? '')`, not trimmed.
    let type = WebJS.present(summary["type"]).map { WebJS.string($0) } ?? ""
    guard let base = ChangeTables.documentRoutes[type] else { return nil }
    return page(base)
  case "payments":
    return page(summary["direction"] == .string("out") ? "/payments-made" : "/payments")
  case "securityCheques":
    return "/cheques"
  case "approvals":
    return "/approvals"
  case "company_members":
    return "/settings/team"
  case "companies":
    let changes = summary["changes"]?.array?.map { WebJS.string($0) } ?? []
    if changes.contains("approvalRules") { return "/settings/approvals" }
    if changes.contains("lockDate") { return "/settings/accounting" }
    if changes.contains("numbering") { return "/settings/numbering" }
    return "/settings/company"
  case "clients":
    return page(summary["vendor"] == .bool(true) ? "/vendors" : "/clients")
  case "products", "warehouses":
    return "/products"
  case "stockMovements", "stockEntries", "landedCosts":
    return "/inventory"
  case "stockIssues":
    return page("/inventory/issues")
  case "expenses":
    return "/expenses"
  case "journals":
    return page("/journals")
  case "accounts":
    return "/accounts"
  case "employees":
    return page("/employees")
  case "payRuns":
    return one ? "/payroll/runs/\(id)" : "/payroll"
  case "leaveRecords":
    return "/payroll/leave"
  case "staffLoans":
    return "/payroll/loans"
  case "employeeLetters":
    return "/people/letters"
  case "letterTemplates":
    return "/people/letters/templates"
  case "staffingCostings":
    return page("/people/costing")
  case "complianceDocuments", "renewals", "complianceMarks":
    return "/compliance/documents"
  case "vehicles":
    return "/compliance/vehicles"
  default:
    return nil
  }
}

/// JavaScript's `encodeURIComponent`: everything but `A–Z a–z 0–9 - _ . ! ~ * ' ( )`
/// written as the percent-escapes of its UTF-8 bytes.
private func encodeURIComponent(_ text: String) -> String {
  var out = ""
  for byte in text.utf8 {
    switch byte {
    case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
      UInt8(ascii: "0")...UInt8(ascii: "9"):
      out.unicodeScalars.append(Unicode.Scalar(byte))
    case UInt8(ascii: "-"), UInt8(ascii: "_"), UInt8(ascii: "."), UInt8(ascii: "!"), UInt8(ascii: "~"),
      UInt8(ascii: "*"), UInt8(ascii: "'"), UInt8(ascii: "("), UInt8(ascii: ")"):
      out.unicodeScalars.append(Unicode.Scalar(byte))
    default:
      out += String(format: "%%%02X", byte)
    }
  }
  return out
}
