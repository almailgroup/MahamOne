import MahamKit
import SwiftUI

// A cheque request on Approvals and in the cheque register, as the web's
// `ChequeRequestCard` shows it (src/features/approvals/cheque-request-card.tsx):
// the cheque it would record or is about (amount, payee or drawer, bank,
// dates, the documents it pays), the fields a change asks to change, and the
// scans attached to a new cheque. What it reads from the request is the
// parity-tested port in MahamKit (`PmChequeChanges`).

extension SuApprovals {
  /// `chequeStatusMeta(status)`: how a cheque request stands, in the words of
  /// cheques (confirmed rather than approved).
  static func chequeStatus(_ status: String) -> StatusMeta {
    switch status {
    case "pending": StatusMeta(label: "Waiting for confirmation", tone: .amber)
    case "approved": StatusMeta(label: "Confirmed", tone: .blue)
    case "rejected": StatusMeta(label: "Not confirmed", tone: .red)
    case "cancelled": StatusMeta(label: "Cancelled", tone: .gray)
    case "applied": StatusMeta(label: "Confirmed and recorded", tone: .green)
    default: StatusMeta(label: "Approval request", tone: .gray)
    }
  }

  /// What the cheque is, before its number (English key).
  static func chequeWhat(_ summary: PmChequeSummary?) -> String {
    let out = summary?.direction == "out"
    if summary?.security == true { return out ? "Security cheque given" : "Security cheque received" }
    return out ? "Cheque issued" : "Cheque received"
  }

  /// The fields a change of a cheque asks to change, as the table shows them.
  static func chequeChanges(_ request: JSONValue) -> [SuFieldChange] {
    PmChequeChanges.fieldChanges(request).map {
      SuFieldChange(field: $0.field, label: $0.label, before: $0.before, after: $0.after)
    }
  }
}

/// The cheque a request would record or is about: one line each, label and
/// value, as the web's list shows them on a phone.
struct SuChequeDetails: View {
  let summary: PmChequeSummary
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    let out = summary.direction == "out"
    VStack(alignment: .leading, spacing: 4) {
      line(t("Amount")) {
        Text(format.money(summary.amount, currency: summary.currency))
          .font(.web(14, .medium, tabular: true))
          .foregroundStyle(palette.slate(900))
      }
      line(out ? t("Payee") : t("Drawer"), drawer)
      line(t("Bank"), summary.bank.isEmpty ? "—" : CtCheques.bankName(summary.bank))
      line(t("Cheque date"), summary.chequeDate.map { format.date($0) } ?? t("Undated"))
      if let date = summary.date {
        line(out ? t("Date issued") : t("Date received"), format.date(date))
      }
      if !summary.documentIds.isEmpty {
        line(t("Documents it pays"), tp(summary.documentIds.count, "{count} document", "{count} documents"))
      }
    }
  }

  /// Payable to (issued) or signed by (received): as written on the cheque, else the contact's name.
  private var drawer: String {
    if !summary.drawer.isEmpty { return summary.drawer }
    let name = model.one.contactName(summary.clientId)
    return name.isEmpty ? "—" : name
  }

  private func line(_ label: String, _ value: String) -> some View {
    line(label) {
      Text(value)
        .font(.web(14))
        .foregroundStyle(palette.slate(800))
    }
  }

  private func line<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(label)
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
      Spacer(minLength: 12)
      value()
        .multilineTextAlignment(.trailing)
    }
  }
}

/// The scans attached to a new cheque, for the approver to see; each opens
/// in the iPhone's viewer.
struct SuChequeScans: View {
  let files: [JSONValue]
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(files.map(Rec.init).enumerated()), id: \.element.id) { index, record in
        if index > 0 {
          Rectangle().fill(palette.slate(100)).frame(height: 1)
        }
        AttachmentRow(file: record.raw)
      }
    }
    .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
    .clipShape(RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous).stroke(palette.slate(200), lineWidth: 1))
  }
}
