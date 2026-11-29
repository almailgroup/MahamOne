import Foundation
import Testing

@testable import MahamKit

/// The payment ports (MahamKit/Write/Payments) against the web's own
/// outputs (Fixtures/writes-payments.json, written by
/// ios/scripts/web-fixtures/writes-payments.gen.ts): every scenario's port
/// must leave every table as the web did, or refuse with the web's words and
/// leave nothing changed.
@Suite("Payments: saved as the web saves them")
struct WritePaymentsTests {
  @Test func everyScenarioMatchesTheWeb() throws {
    let scenarios = try WriteParity.scenarios("payments")
    #expect(!scenarios.isEmpty)
    for scenario in scenarios {
      let context = scenario.context()
      do {
        try PaymentScenario.run(scenario.input, context)
        if let error = scenario.error {
          Issue.record("\(scenario.name): the web refused (\(error)); the port didn't")
          continue
        }
        WriteParity.assertMatches(scenario.applying(context.changes), scenario.after, scenario: scenario.name)
      } catch {
        guard let expected = scenario.error else {
          Issue.record("\(scenario.name): the port refused (\(PaymentScenario.message(error))); the web didn't")
          continue
        }
        #expect(PaymentScenario.message(error) == expected, "\(scenario.name)")
        // A refusal leaves everything as it was, on the web too.
        WriteParity.assertMatches(scenario.before, scenario.after, scenario: scenario.name + " (refused)")
      }
    }
  }

  @Test func allocationsAreMergedAndRounded() {
    let merged = PmPayments.normalizeAllocations(
      [
        ["documentId": "a", "amount": 0.1], ["documentId": "b", "amount": 0], ["documentId": "a", "amount": 0.2],
        ["documentId": "", "amount": 5], ["documentId": "b", "amount": 1.2345],
      ], 3)
    #expect(merged == [["documentId": "a", "amount": 0.3], ["documentId": "b", "amount": 1.235]])
    #expect(PmPayments.unappliedAmount(["amount": 10, "allocations": [["amount": 3.3], ["amount": 0.1]]]) == 6.6)
  }

  @Test func placeholdersFollowTheWeb() {
    #expect(PmPlaceholders.replace("Support — :MONTH :YEAR", date: "2026-02-28", locale: "en-US") == "Support — February 2026")
    #expect(PmPlaceholders.replace(":MONTH+1 :YEAR-1 :DAY :QUARTER", date: "2026-12-31", locale: "en") == "January 2025 31 Q4")
    #expect(PmPlaceholders.replace(":MONTHLY :MONTH+1x", date: "2026-03-10", locale: "en") == ":MONTHLY March+1x")
    #expect(PmPlaceholders.replace(":MONTHYEAR (:QUARTER)", date: "2026-10-01", locale: "ar-KW-u-nu-latn") == "أكتوبر 2026 (الربع 4)")
    #expect(PmPlaceholders.replace(":WEEK", date: "2027-01-01", locale: "en") == "53")
    #expect(PmPlaceholders.locale("ar") == "ar-KW-u-nu-latn")
    #expect(PmPlaceholders.locale("ar-en", companyLocale: "en-KW") == "en-KW")
    #expect(PmPlaceholders.locale("fr", companyLocale: "en-KW") == "fr")
  }

  @Test func theNextLeafFollowsTheWeb() {
    #expect(PmChequePrint.nextLeafNumber(" 000123 ") == "000124")
    #expect(PmChequePrint.nextLeafNumber("000999") == "001000")
    #expect(PmChequePrint.nextLeafNumber("999") == "1000")
    #expect(PmChequePrint.nextLeafNumber("A-12") == "A-13")
    #expect(PmChequePrint.nextLeafNumber("ABC") == "")
    #expect(PmChequePrint.nextLeafNumber("99999999999999999999") == "100000000000000000000")
    #expect(PmChequePrint.chequeDate("2026-10-12") == "12/10/2026")
  }

  @Test func paymentLinksAreChecked() {
    #expect(PmMethods.isValidLink(" https://pay.myfatoorah.com/abc "))
    #expect(PmMethods.isValidLink("http://localhost:3000/pay"))
    #expect(!PmMethods.isValidLink("tap.company/pay"))
    #expect(!PmMethods.isValidLink("https://pay me"))
    #expect(!PmMethods.isValidLink("https://intranet/pay"))
  }
}

/// Runs a scenario's action (`input.action`) with the port.
enum PaymentScenario {
  static func message(_ error: Error) -> String {
    if let failure = error as? WriteFailure { return failure.description }
    if let approval = error as? DcApprovalRequired { return approval.description }
    if let cheque = error as? PmChequeConfirmationRequired { return cheque.description }
    return String(describing: error)
  }

  static func link(_ input: JSONValue) -> DcLink? {
    guard let link = input["link"], link.object != nil else { return nil }
    return DcLink(
      userId: link["userId"]?.string ?? "", role: MemberRole(rawValue: link["role"]?.string ?? "") ?? .owner,
      approver: link["approver"]?.bool ?? false)
  }

  /// The company's cloud features, for a company kept in the cloud (`input.cloud`).
  static func features(_ input: JSONValue) -> SwCloud? {
    guard let cloud = WebJS.present(input["cloud"]) else { return nil }
    return SwCloud(features: (cloud["features"]?.array ?? []).compactMap(\.string))
  }

  /// The web's `ChequeAsk` as the port takes it.
  static func ask(_ value: JSONValue) -> PmChequeAsk? {
    let table = value["table"]?.string
    switch value["action"]?.string {
    case "save":
      return table == "payments" ? .savePayment(value["record"] ?? .null) : .saveSecurity(value["record"] ?? .null)
    case "delete":
      let id = value["id"]?.string ?? ""
      return table == "payments" ? .deletePayment(id) : .deleteSecurity(id)
    case "replace":
      return .replace(id: value["id"]?.string ?? "", input: value["input"] ?? .null)
    case "cash":
      return .cash(id: value["id"]?.string ?? "", input: value["input"] ?? .null)
    default:
      return nil
    }
  }

  static func run(_ input: JSONValue, _ ctx: WriteContext) throws {
    let cloud = link(input)
    switch input["action"]?.string ?? "" {
    case "ask":
      do {
        try run(input["call"] ?? .null, ctx, link: cloud)
      } catch let wait as PmChequeConfirmationRequired {
        try PmChequeApprovals.requestConfirmation(
          ctx, wait.ask, reason: input["reason"]?.string ?? "", byName: input["byName"]?.string, link: cloud)
      }
    case "requestCheque":
      guard let ask = ask(input["ask"] ?? .null) else { throw WriteFailure("Unknown ask") }
      try PmChequeApprovals.requestConfirmation(
        ctx, ask, reason: input["reason"]?.string ?? "", byName: input["byName"]?.string, link: cloud)
    default:
      try run(input, ctx, link: cloud)
    }
  }

  static func run(_ input: JSONValue, _ ctx: WriteContext, link cloud: DcLink?) throws {
    let id = input["id"]?.string ?? ""
    let date = input["date"]?.string ?? ""
    switch input["action"]?.string ?? "" {
    case "savePayment":
      try PmPayments.savePayment(ctx, input["payment"] ?? .null, link: cloud)
    case "deletePayment":
      try PmPayments.deletePayment(ctx, id: id, link: cloud)
    case "setPaymentLink":
      let given = WebJS.present(input["link"])
      try PmPayments.setPaymentLink(
        ctx, documentId: id, provider: given?["provider"]?.string, url: given?["url"]?.string,
        expiresAt: given?["expiresAt"]?.string)
    case "recordChequePrintAttempt":
      try PmChequePrint.recordAttempt(ctx, paymentId: id)
    case "recordChequePrinted":
      try PmChequePrint.recordPrinted(
        ctx, paymentId: id, layoutId: input["layoutId"]?.string ?? "", text: input["text"] ?? .null,
        crossed: input["crossed"]?.bool ?? false)
    case "recordSpoiledLeaf":
      try PmChequePrint.recordSpoiledLeaf(
        ctx, paymentId: id, reason: input["reason"]?.string ?? "", nextNumber: input["nextNumber"]?.string ?? "",
        text: WebJS.present(input["text"]))
    case "saveChequeLayout":
      try PmChequePrint.saveLayout(ctx, input["layout"] ?? .null, cloud: features(input))
    case "archiveChequeLayout":
      try PmChequePrint.archiveLayout(ctx, id: id, cloud: features(input))
    case "depositCheque":
      try PmCheques.deposit(ctx, paymentId: id, date: date, bankAccountId: input["bankAccountId"]?.string)
    case "clearCheque":
      try PmCheques.clear(ctx, paymentId: id, date: date, bankAccountId: input["bankAccountId"]?.string)
    case "returnCheque":
      try PmCheques.returnCheque(
        ctx, paymentId: id, date: date, reason: input["reason"]?.string ?? "", charge: input["charge"]?.double ?? 0,
        chargeAccountId: input["chargeAccountId"]?.string)
    case "cancelCheque":
      try PmCheques.cancel(ctx, paymentId: id, date: date, reason: input["reason"]?.string ?? "")
    case "replaceCheque":
      try PmCheques.replace(ctx, paymentId: id, input: input["input"] ?? .null, link: cloud)
    case "saveSecurityCheque":
      try PmCheques.saveSecurity(ctx, input["cheque"] ?? .null, link: cloud)
    case "returnSecurityCheque":
      try PmCheques.returnSecurity(ctx, id: id, date: date)
    case "cashSecurityCheque":
      try PmCheques.cashSecurity(ctx, id: id, input: input["input"] ?? .null, link: cloud)
    case "deleteSecurityCheque":
      try PmCheques.deleteSecurity(ctx, id: id, link: cloud)
    case "decide":
      try PmApprovals.decideApproval(
        ctx, id: id, decision: input["decision"]?.string ?? "", note: input["note"]?.string ?? "", link: cloud)
      let inCloud = input["inCloud"]?.bool ?? false
      PmApprovals.carryOutDecided(
        ctx, companyId: input["companyId"]?.string ?? "", ids: [id], link: cloud, inCloud: { _ in inCloud })
    case "decideLocal":
      let now = try PmApprovals.decideApproval(
        ctx, id: id, decision: input["decision"]?.string ?? "", note: input["note"]?.string ?? "", link: nil)
      if now { try PmApprovals.applyApproval(ctx, id: id, link: nil) }
    case "cancelApproval":
      PmApprovals.cancelApproval(ctx, id: id, link: cloud)
    case "applyApproval":
      try PmApprovals.applyApproval(ctx, id: id, link: cloud)
    case "expirePending":
      PmApprovals.expirePending(ctx, companyId: input["companyId"]?.string ?? "", on: input["on"]?.string, link: cloud)
    case "saveExpense":
      try PmExpenses.saveExpense(ctx, input["expense"] ?? .null)
    case "deleteExpense":
      try PmExpenses.deleteExpense(ctx, id: id)
    case "generateDueInvoices":
      PmRecurring.generateDueInvoices(ctx, companyId: input["companyId"]?.string ?? "", asOf: input["asOf"]?.string)
    case "issueNow":
      try PmRecurring.issueNow(ctx, profileId: id)
    case "saveRecurring":
      try PmRecurring.saveProfile(ctx, input["profile"] ?? .null)
      PmRecurring.generateDueInvoices(ctx, companyId: input["companyId"]?.string ?? "")
    case "setRecurringStatus":
      PmRecurring.setStatus(ctx, id: id, status: input["status"]?.string ?? "")
    case "deleteRecurring":
      PmRecurring.deleteProfile(ctx, id: id)
    case "createFromTransaction":
      let create = input["create"] ?? .null
      let action: PmCreateAction
      if create["kind"]?.string == "document" {
        action = .document(documentId: create["documentId"]?.string ?? "")
      } else {
        action = .expense(
          accountId: create["accountId"]?.string ?? "", taxes: create["taxes"] ?? .array([]),
          vendorId: create["vendorId"]?.string)
      }
      try PmBanking.createFromLine(ctx, id: id, action: action, link: cloud)
    default:
      Issue.record("Unknown action \(input["action"]?.string ?? "")")
    }
  }
}
