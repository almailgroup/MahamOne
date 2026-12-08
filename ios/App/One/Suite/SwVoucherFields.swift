import MahamKit
import SwiftUI

// Settings → Invoice defaults → Receipt and payment vouchers
// (src/pages/settings/documents.tsx): whether the stamp, signature and
// address print, the PDF's paper, and each voucher's signature lines in
// English and Arabic. Saved with the company (`withVouchers`); the lines are
// trimmed on save (SwDocumentsChange.trimmed).

struct SwVoucherFields: View {
  @Binding var draft: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  /// `MAX_VOUCHER_LINES`.
  private static let maxLines = 4
  /// `STANDARD_VOUCHER_LINES`.
  private static let standard: [String: [(en: String, ar: String)]] = [
    "in": [("Received by", "المستلم"), ("Accountant", "المحاسب"), ("Customer", "العميل")],
    "out": [("Accountant", "المحاسب"), ("Approved by", "اعتمده"), ("Receiver’s signature", "توقيع المستلم")],
  ]

  var body: some View {
    let role = SuRole(model)
    // Part of the company record: staff and viewers only look at the vouchers' settings.
    let locked = role.readOnly || role.role == .staff
    let vouchers = draft["vouchers"] ?? .object([:])
    Card {
      CardHeader(
        t("Receipt and payment vouchers"),
        description: t(
          "Printed and saved as PDFs from payments and expenses, in Arabic and English. They keep the payment and expense numbers."
        )
      ) {
        // `/settings/company?section=branding`: the stamp and signature they print.
        WebButton(t("Branding"), variant: .ghost, size: .sm) { router.push(.settings(section: "company")) }
      }
      CardBody { voucherBody(vouchers, locked: locked) }
    }
  }

  @ViewBuilder
  private func voucherBody(_ vouchers: JSONValue, locked: Bool) -> some View {
    if locked {
      Text(t("Owners, admins and accountants set up vouchers. You can look at them."))
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
    }
    VStack(alignment: .leading, spacing: 16) {
      Switch(
        t("Print the stamp, signature and address"),
        description: t(
          "The signature prints in blue when its ink is blue in the company profile. Void vouchers never carry them. Anyone in the company can print a voucher."
        ),
        isOn: Binding(
          get: { vouchers["images"]?.bool == true }, set: { set("images", $0 ? .bool(true) : nil) }))
      Field(t("PDF paper")) {
        Select(
          selection: Binding(
            get: { vouchers["paper"]?.string == "A5" ? "A5" : "" },
            set: { set("paper", $0 == "A5" ? .string("A5") : nil) }),
          options: [SelectOption("", t("As the documents")), SelectOption("A5", t("A5, landscape (half an A4 page)"))])
      }
      ForEach(["in", "out"], id: \.self) { direction in
        linesEditor(direction)
      }
      Text(t("The stamp and signature print over the last line but one; the last line is for the other party."))
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
      if vouchers["lines"] != nil {
        WebButton(t("Use the standard lines"), icon: .rotateCcw, variant: .ghost, size: .sm) { set("lines", nil) }
      }
    }
    .disabled(locked)
  }

  // MARK: Signature lines

  private func lines(_ direction: String) -> [(en: String, ar: String)] {
    let own = (draft["vouchers"]?["lines"]?[direction]?.array ?? []).map {
      (en: $0["en"]?.string ?? "", ar: $0["ar"]?.string ?? "")
    }
    return own.isEmpty ? (Self.standard[direction] ?? []) : own
  }

  private func setLines(_ direction: String, _ next: [(en: String, ar: String)]) {
    var both: [String: JSONValue] = [:]
    for side in ["in", "out"] {
      let list = side == direction ? next : lines(side)
      both[side] = .array(list.map { .object(["en": .string($0.en), "ar": .string($0.ar)]) })
    }
    set("lines", .object(both))
  }

  private func linesEditor(_ direction: String) -> some View {
    let list = lines(direction)
    return VStack(alignment: .leading, spacing: 8) {
      Text(direction == "in" ? t("Signature lines on receipt vouchers") : t("Signature lines on payment vouchers"))
        .font(.web(14, .medium))
        .foregroundStyle(palette.slate(800))
      ForEach(Array(list.enumerated()), id: \.offset) { index, line in
        HStack(spacing: 8) {
          TextInput(
            text: Binding(
              get: { lines(direction)[safe: index]?.en ?? "" },
              set: { value in
                var next = lines(direction)
                if next.indices.contains(index) { next[index].en = String(value.prefix(40)) }
                setLines(direction, next)
              }), placeholder: t("In English")
          )
          .environment(\.layoutDirection, .leftToRight)
          .accessibilityLabel(Text(t("Signature line {number} in English", ["number": String(index + 1)])))
          TextInput(
            text: Binding(
              get: { lines(direction)[safe: index]?.ar ?? "" },
              set: { value in
                var next = lines(direction)
                if next.indices.contains(index) { next[index].ar = String(value.prefix(40)) }
                setLines(direction, next)
              }), placeholder: t("In Arabic")
          )
          .environment(\.layoutDirection, .rightToLeft)
          .accessibilityLabel(Text(t("Signature line {number} in Arabic", ["number": String(index + 1)])))
          WebButton(
            icon: .trash2, label: t("Remove signature line {number}", ["number": String(index + 1)]), variant: .ghost,
            size: .iconSmall
          ) {
            var next = lines(direction)
            if next.indices.contains(index) { next.remove(at: index) }
            setLines(direction, next)
          }
          .disabled(list.count <= 1)
        }
      }
      if list.count < Self.maxLines {
        WebButton(t("Add a line"), icon: .plus, variant: .outline, size: .sm) {
          setLines(direction, lines(direction) + [(en: "", ar: "")])
        }
      }
    }
  }

  /// `withVouchers(company, patch)`: nil takes a setting away; no settings left, no `vouchers`.
  private func set(_ key: String, _ value: JSONValue?) {
    var vouchers = draft["vouchers"]?.object ?? [:]
    vouchers[key] = value
    draft.set("vouchers", vouchers.isEmpty ? nil : .object(vouchers))
  }
}

extension Array {
  fileprivate subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
