import MahamKit
import SwiftUI

// Settings → Approvals (src/pages/settings/approvals.tsx): the owner's rules
// (`approvalRules` on the company). Nothing waits for approval until the
// owner turns them on, and only the owner changes them (the cloud refuses
// anyone else). Saved with the company, as the web's page saves it.

struct SwApprovalSettings: View {
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    if model.one.cloud?.has("approvals") == true {
      SwCompanyEditor { draft in
        SwApprovalFields(
          draft: draft, owner: Roles.isSuperAdmin(SuRole(model).role),
          chequesReady: model.one.cloud?.has("cheque_approvals") == true,
          payrollReady: model.one.cloud?.has("payroll_approvals") == true)
      }
    } else {
      SwSettingsCard(t("Approvals")) {
        Text(t("The cloud needs the latest database script first. Ask the owner of the company to run it."))
          .font(.web(14))
          .foregroundStyle(palette.slate(600))
      }
    }
  }
}

private struct SwApprovalFields: View {
  @Binding var draft: JSONValue
  let owner: Bool
  let chequesReady: Bool
  let payrollReady: Bool
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  /// Days a request waits before it is cancelled, when the owner first turns the rules on.
  private static let defaultExpireDays = 14.0
  /// The rules of Books: turning one on the first time voids issued documents instead of deleting them.
  private static let booksKeys: Set<String> = ["documentTypes", "voidInsteadOfDelete", "cheques"]

  private static let covered: [(type: String, label: String, description: String)] = [
    (
      "invoice", "Issued invoices need an approver to change",
      "Edits, voids and restores of an invoice that has been issued are sent for approval by everyone else."
    ),
    ("credit", "Issued credit notes need an approver to change", "The same for credit notes."),
  ]

  private static let chequeKinds: [(key: String, label: String, description: String)] = [
    (
      "issued", "Cheques issued",
      "Payments made by cheque, the cheques that replace them, and security cheques given that are cashed."
    ),
    ("securityOut", "Security cheques given", "Guarantee cheques the company hands over, such as a rent deposit."),
    (
      "received", "Cheques received",
      "Off is recommended: while a cheque received waits, its invoice stays unpaid, so the customer may still be reminded to pay."
    ),
  ]

  private var rules: JSONValue? { draft["approvalRules"].flatMap { $0 == .null ? nil : $0 } }
  private var types: [String] { (rules?["documentTypes"]?.array ?? []).compactMap(\.string) }
  private var cheques: JSONValue { rules?["cheques"] ?? .object([:]) }
  private var chequesOn: Bool {
    ["issued", "securityOut", "received"].contains { cheques[$0]?.bool == true }
  }

  var body: some View {
    SwSettingsCard(
      t("Approvals"),
      description: t("Changes to issued invoices and credit notes that wait for the owner (the Super Admin).")
    ) {
      if !owner {
        note(t("Only the owner changes the approval rules."), warn: false)
      }
      ForEach(Self.covered, id: \.type) { item in
        Switch(
          t(item.label), description: t(item.description),
          isOn: Binding(get: { types.contains(item.type) }, set: { cover(item.type, $0) }))
      }
      Switch(
        t("Void instead of delete"),
        description: t(
          "Issued invoices and credit notes are voided, never deleted, so their numbers stay used and appear under Void invoices. Drafts can still be deleted."
        ),
        isOn: Binding(
          get: { rules?["voidInsteadOfDelete"]?.bool ?? false }, set: { set(["voidInsteadOfDelete": .bool($0)]) }))
      Field(
        t("Cancel requests still waiting after (days)"), hint: t("0 keeps them waiting until they are decided.")
      ) {
        SwNumberField(
          value: Binding(
            get: { rules?["expireDays"]?.double ?? 0 },
            set: { set(["expireDays": .number(max(0, SwSettings.round($0)))]) }),
          blankZero: false, keyboard: .numberPad)
      }
    }
    .disabled(!owner)
    if chequesReady {
      SwSettingsCard(
        t("Cheques"),
        description: t(
          "A cheque recorded by anyone but an approver waits as a request. It reaches the books, the cheque register and the invoice or bill, and can be printed, only once an approver confirms it, dated the day it was written or received."
        )
      ) {
        Switch(
          t("Cheques need confirmation"),
          description: t(
            "Changing the amount, payee, number, bank or dates of a confirmed cheque, or deleting it, waits too. Depositing, clearing, returning, cancelling, printing and notes go on as before."
          ),
          isOn: Binding(
            get: { chequesOn },
            set: { on in
              // The recommended cheques: those the company writes and security cheques it hands over.
              setCheques(["issued": .bool(on), "securityOut": .bool(on), "received": .bool(false)])
            }))
        if chequesOn {
          VStack(alignment: .leading, spacing: 16) {
            ForEach(Self.chequeKinds, id: \.key) { kind in
              Switch(
                t(kind.label), description: t(kind.description),
                isOn: Binding(get: { cheques[kind.key]?.bool == true }, set: { setCheques([kind.key: .bool($0)]) }))
            }
          }
          .padding(.leading, 16)
          .overlay(alignment: .leading) { Rectangle().fill(palette.slate(100)).frame(width: 2) }
        }
        note(
          t(
            "Before turning this on, update every device and let it sync. A cheque an older version records is refused and kept aside in Settings → Cloud and sync, where it can be sent for confirmation."
          ), warn: true)
      }
      .disabled(!owner)
    }
    if payrollReady {
      SwSettingsCard(
        t("Pay runs"),
        description: t(
          "A draft pay run is sent for approval as it stands, with a note if needed. It can be approved (posted to the books) and paid only once the owner, or a member allowed to approve who didn’t send it, has approved it. Any change after it was sent asks for a new approval. The owner may approve a pay run at once."
        )
      ) {
        Switch(
          t("Pay runs need the Super Admin’s approval"),
          description: t(
            "The owner and the members allowed to approve get an email with the totals by department and position and a link to the pay run in the app. Nobody’s own pay is ever in the email: it is in the app only."
          ),
          isOn: Binding(get: { rules?["payroll"]?.bool == true }, set: { set(["payroll": .bool($0)]) }))
        paragraph(
          t(
            "Nothing in the pay is worked out differently: approval only decides when a pay run can be posted. Ask the auditor to confirm that the approved pay run and its register by department and position (Payroll → the pay run → Register by department) are kept with the month’s records."
          ))
        note(
          t(
            "Before turning this on, update every device that prepares pay runs and let it sync. An older version of the app doesn’t know this switch and can still approve a pay run without the Super Admin’s approval; Updates show every pay run approved."
          ), warn: true)
      }
      .disabled(!owner)
    }
    SwSettingsCard(t("Who approves")) {
      paragraph(
        t(
          "The owner approves. Up to two admins or accountants the owner allows (Permissions → Can approve, in Settings → Team) approve too, and their own changes need no request."
        ))
      if payrollReady {
        paragraph(
          t(
            "Pay runs are approved by the owner, or by a member allowed to approve who didn’t send them. Their requests are in Approvals in the People sidebar too, seen only by those who see payroll."
          ))
      }
      paragraph(
        t(
          "Requests are in Approvals, in the Books sidebar, and on the home page. Payments, payment links and retention releases go on as before."
        ))
      FlowLayout(spacing: 8, lineSpacing: 8) {
        WebButton(t("Team"), variant: .outline, size: .sm) { router.push(.settings(section: "team")) }
        WebButton(t("Approval requests"), variant: .outline, size: .sm) { router.push(.approvals) }
      }
      note(
        t(
          "Before turning approvals on, update every device and let it sync. A change an older version makes to an issued invoice is refused and kept aside in Settings → Cloud and sync, where it can be sent for approval."
        ), warn: true)
    }
  }

  private func paragraph(_ text: String) -> some View {
    Text(text).font(.web(14)).foregroundStyle(palette.slate(600)).fixedSize(horizontal: false, vertical: true)
  }

  private func note(_ text: String, warn: Bool) -> some View {
    Text(text)
      .font(.web(14))
      .foregroundStyle(warn ? palette[.amber(900)] : palette.slate(600))
      .fixedSize(horizontal: false, vertical: true)
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(warn ? palette[.amber(50)] : palette.slate(50), in: RoundedRectangle(cornerRadius: 8))
  }

  // MARK: Changing

  /// `set(patch)`: turned on for the first time, issued documents are voided,
  /// never deleted, and requests wait two weeks; salary approval alone leaves
  /// the documents as they were.
  private func set(_ patch: [String: JSONValue]) {
    var next: [String: JSONValue] = [:]
    if patch.keys.contains(where: { Self.booksKeys.contains($0) }) { next["voidInsteadOfDelete"] = .bool(true) }
    next["expireDays"] = .number(Self.defaultExpireDays)
    for (key, value) in rules?.object ?? [:] { next[key] = value }
    for (key, value) in patch { next[key] = value }
    draft.set("approvalRules", .object(next))
  }

  private func setCheques(_ patch: [String: JSONValue]) {
    var next = cheques.object ?? [:]
    for (key, value) in patch { next[key] = value }
    set(["cheques": .object(next)])
  }

  private func cover(_ type: String, _ on: Bool) {
    let others = types.filter { $0 != type }
    set(["documentTypes": .array((on ? others + [type] : others).map(JSONValue.string))])
  }
}
