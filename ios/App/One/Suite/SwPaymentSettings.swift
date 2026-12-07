import MahamKit
import SwiftUI

// Settings → Payment details (`src/pages/settings/payments.tsx`): the bank
// account printed on documents (`BankAccountFields`, with the IBAN checked
// as it is typed), the payment instructions, the online payment link and its
// QR code, and cheque printing. The printed text and the checks are the
// web's (MahamKit SwPaymentDetails).

enum SwPaymentChange {
  /// `onSave`: an IBAN with a problem isn't saved.
  static func checked(_ draft: JSONValue) throws -> JSONValue {
    let account = SwPaymentDetails.accountOf(draft)
    if SwPaymentDetails.ibanProblem(account.str("iban")) != nil { throw WriteFailure("Check the IBAN before saving.") }
    // `PhoneField` (kuwait): a Kuwaiti WAMD number written "+965 5555 1234", as on leaving the field.
    let wamd = KuwaitRules.kuwaitProfile(draft).str("wamdPhone")
    if !SwText.trim(wamd).isEmpty, let normalized = Kuwait.normalizeKuwaitPhone(Money.normalizeDigits(wamd)),
      normalized != wamd
    {
      return SwPaymentDetails.withWamd(draft, normalized)
    }
    return draft
  }

  /// The WAMD field's note: not a Kuwaiti number, or a landline.
  static func wamdWarning(_ phone: String) -> String? {
    guard !SwText.trim(phone).isEmpty else { return nil }
    guard let normalized = Kuwait.normalizeKuwaitPhone(Money.normalizeDigits(phone)) else {
      return t("Kuwaiti numbers have 8 digits, for example +965 2222 3333.")
    }
    return normalized.hasPrefix("+965 2") ? t("Enter a mobile number.") : nil
  }
}

struct SwPaymentFields: View {
  @Binding var draft: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var other: Bool?

  private static let otherBank = "__other"

  var body: some View {
    let payment = draft["payment"] ?? .null
    let link = payment.str("paymentLink")
    let role = SuRole(model)
    // Part of the company record: staff and viewers only look at it.
    let locked = role.readOnly || role.role == .staff
    VStack(alignment: .leading, spacing: 24) {
      SwSettingsCard(
        t("Bank account"), description: t("Printed on invoices while a balance is due, so customers know how to pay.")
      ) {
        bankFields
        if !payment.str("bankDetails").isEmpty {
          VStack(alignment: .leading, spacing: 8) {
            Text(t("Printed on documents"))
              .font(.web(12, .medium))
              .textCase(.uppercase)
              .foregroundStyle(palette.slate(500))
            Text(payment.str("bankDetails"))
              .font(.web(14))
              .foregroundStyle(palette.slate(700))
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(16)
          .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
        }
      }
      SwSettingsCard(t("Payment instructions")) {
        Field(t("Instructions"), optional: true) {
          TextInput(
            text: SwBind.text($draft, ["payment", "instructions"]),
            placeholder: t("Please use the invoice number as the payment reference."))
        }
      }
      SwSettingsCard(
        t("Online payment link"),
        description: t("A link where customers can pay by KNET or card, e.g. from MyFatoorah, Tap or your bank.")
      ) {
        Field(
          t("Payment link"), error: SwPaymentDetails.linkInvalid(link) ? t("Enter a full link starting with https://") : nil,
          optional: true
        ) {
          TextInput(text: SwBind.text($draft, ["payment", "paymentLink"]), placeholder: "https://", keyboard: .URL)
            .environment(\.layoutDirection, .leftToRight)
        }
        Switch(
          t("Print a QR code"), description: t("Customers can scan it with their phone to open the payment link."),
          isOn: Binding(
            get: { draft["payment"]?["showQrCode"]?.bool == true },
            set: { on in
              var payment = draft["payment"] ?? .object([:])
              payment.set("showQrCode", .bool(on))
              draft.set("payment", payment)
            }))
      }
      Card {
        CardHeader(
          t("Cheque printing"),
          description: t(
            "Print cheques issued to vendors straight onto Burgan Bank and KFH cheque leaves. Every print is recorded on the cheque; nothing is posted."
          )
        ) {
          if draft["chequePrinting"]?.bool == true {
            WebButton(t("Cheque layouts"), icon: .layoutTemplate, variant: .outline, size: .sm) {
              router.push(.chequeLayouts)
            }
          }
        }
        CardBody {
          Switch(
            t("Print cheques issued"),
            description: t(
              "Adds Print cheque to cheques issued, on the payment and in the cheque register. Check the layout with a test print on plain paper first."
            ),
            isOn: Binding(
              get: { draft["chequePrinting"]?.bool == true },
              set: { on in draft = SwPaymentDetails.withChequePrinting(draft, on) })
          )
          .disabled(locked)
          if locked {
            Text(t("Owners, admins and accountants turn cheque printing on or off."))
              .font(.web(14))
              .foregroundStyle(palette.slate(500))
          }
        }
      }
    }
  }

  // MARK: The bank account

  private var account: JSONValue { SwPaymentDetails.accountOf(draft) }

  private func change(_ patch: [String: JSONValue]) {
    var next = account
    for (key, value) in patch { next.set(key, value) }
    draft = SwPaymentDetails.withAccount(draft, next)
  }

  private func text(_ key: String, upper: Bool = false, maxLength: Int? = nil) -> Binding<String> {
    Binding(
      get: { account.str(key) },
      set: { value in
        let typed = upper ? value.uppercased() : value
        guard let maxLength, typed.count > maxLength else {
          change([key: .string(typed)])
          return
        }
        // Too long: taken as typed, then cut on the next turn, so the field shows the cut too
        // (a value that doesn't change leaves a text field showing what was typed).
        change([key: .string(typed)])
        let cut = String(typed.prefix(maxLength))
        Task { @MainActor in change([key: .string(cut)]) }
      })
  }

  @ViewBuilder
  private var bankFields: some View {
    let account = self.account
    let arabic = LanguageStore.shared.isArabic
    let isOther = other ?? (account.str("bankCode").isEmpty && !account.str("bankName").trimmingCharacters(in: .whitespaces).isEmpty)
    let problem = SwPaymentDetails.ibanProblem(account.str("iban"))
    let iban = account.str("iban")
    let detected = problem == nil && !iban.isEmpty ? Kuwait.bankFromIban(iban) : nil
    let selected = !account.str("bankCode").isEmpty ? account.str("bankCode") : (isOther ? Self.otherBank : "")
    let holder = draft.text("legalName") ?? draft.str("name")
    Field(t("Bank")) {
      Select(
        selection: Binding(
          get: { selected },
          set: { value in
            other = value == Self.otherBank
            change([
              "bankCode": .string(value == Self.otherBank ? "" : value),
              "bankName": .string(value == Self.otherBank ? account.str("bankName") : ""),
            ])
          }),
        options: [SelectOption("", t("Select…"))]
          + Kuwait.banks.map { SelectOption($0.code, arabic ? $0.name.ar : $0.name.en) }
          + [SelectOption(Self.otherBank, t("Another bank"))])
    }
    if isOther {
      Field(t("Bank name")) { TextInput(text: text("bankName")) }
    }
    Field(t("Account name"), optional: true) { TextInput(text: text("accountName"), placeholder: holder) }
    Field(
      t("IBAN"),
      hint: problem != nil
        ? nil
        : !iban.isEmpty
          ? (detected.map { t("Valid IBAN at {bank}", ["bank": arabic ? $0.name.ar : $0.name.en]) } ?? t("Valid IBAN"))
          : t("Kuwaiti IBANs start with KW and have 30 characters."),
      error: problem.map { t($0.key, $0.vars) }
    ) {
      TextInput(
        text: Binding(
          get: { account.str("iban") },
          set: { value in
            // A valid IBAN names its bank.
            if SwPaymentDetails.ibanProblem(value) == nil, let bank = Kuwait.bankFromIban(value),
              bank.code != account.str("bankCode")
            {
              other = false
              change(["iban": .string(value), "bankCode": .string(bank.code), "bankName": ""])
            } else {
              change(["iban": .string(value)])
            }
          }), placeholder: "KW00 XXXX 0000 0000 0000 0000 0000 00", keyboard: .asciiCapable
      )
      .environment(\.layoutDirection, .leftToRight)
    }
    Field(t("Account number"), optional: true) {
      TextInput(text: text("accountNumber"), keyboard: .asciiCapable).environment(\.layoutDirection, .leftToRight)
    }
    let known = Kuwait.banks.first { $0.code == account.str("bankCode") && !account.str("bankCode").isEmpty }
    Field(
      t("SWIFT code"),
      hint: known != nil && account.str("swift").isEmpty
        ? t(
          "{code} is printed for {bank}.",
          ["code": known?.swift ?? "", "bank": SwPaymentDetails.bankName(account, arabic: arabic)]) : nil,
      optional: true
    ) {
      // `maxLength={11}`: a SWIFT code is 8 or 11 characters.
      TextInput(text: text("swift", upper: true, maxLength: 11), keyboard: .asciiCapable)
        .environment(\.layoutDirection, .leftToRight)
    }
    Field(
      t("WAMD mobile number"),
      hint: SwPaymentChange.wamdWarning(KuwaitRules.kuwaitProfile(draft).str("wamdPhone"))
        ?? t("Customers can pay you instantly with WAMD using this number."), optional: true
    ) {
      TextInput(
        text: Binding(
          get: { KuwaitRules.kuwaitProfile(draft).str("wamdPhone") },
          set: { value in draft = SwPaymentDetails.withWamd(draft, value) }), keyboard: .phonePad,
        contentType: .telephoneNumber
      )
      .environment(\.layoutDirection, .leftToRight)
    }
    Field(
      t("Other payment details"), hint: t("Printed after the bank details, e.g. a second account."), optional: true
    ) {
      SwTextArea(text: text("extra"), lines: 2)
    }
  }
}
