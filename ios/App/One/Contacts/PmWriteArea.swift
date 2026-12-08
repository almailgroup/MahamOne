import MahamKit
import SwiftUI
import UIKit

// What the payment, cheque, expense and recurring forms share: which of them
// may save on this iPhone yet (`OneWritable`), the web's words for a refusal,
// and the fields of payments and cheques (`src/apps/books/features/payments/fields.tsx`).

/// The pages that record and change payments, recurring invoices and
/// expenses (`/payments/new`, `/payments/:id/edit`, `/recurring/new`,
/// `/expenses?new=1`), answered natively once those records can be saved
/// on the iPhone; nil until then, and for every other route.
@MainActor
enum PaymentsWriteArea {
  static func page(for route: Route) -> AnyView? {
    switch route {
    case .newPayment(let direction):
      PmUI.payments ? AnyView(PmPaymentFormPage(direction: direction, id: nil)) : nil
    case .editPayment(let direction, let id):
      PmUI.payments ? AnyView(PmPaymentFormPage(direction: direction, id: id)) : nil
    case .newRecurring:
      PmUI.recurring ? AnyView(PmRecurringEditorPage(id: nil)) : nil
    case .newExpense:
      PmUI.expenses ? AnyView(PmExpenseFormPage(id: nil, onDone: nil)) : nil
    default:
      nil
    }
  }
}

/// Which of these forms may save here, and how a refusal reads.
@MainActor
enum PmUI {
  static func can(_ kinds: [RecordKind]) -> Bool { DcWrite.can(kinds) }

  /// Saving a payment: its documents, the company's counter, the accounts it posts to, the log.
  static var payments: Bool { can([.payments, .documents, .companies, .accounts, .activities, .clients]) }
  /// Deleting a payment takes its files with it.
  static var deletes: Bool { payments && can([.attachments, .securityCheques]) }
  /// A cheque's life: the clearing and return entries, a returned cheque's bank charge.
  static var cheques: Bool { payments && can([.journals, .expenses]) }
  /// The security cheques register.
  static var security: Bool { payments && can([.securityCheques]) }
  /// Asking an approver to confirm a cheque, and deciding requests.
  static var approvals: Bool { can([.approvals, .activities]) }
  /// Expenses, numbered from the company's counter; deleting takes their receipts.
  static var expenses: Bool { can([.expenses, .companies, .accounts, .activities, .attachments]) }
  /// Recurring profiles and the invoices they make.
  static var recurring: Bool { can([.recurring]) && DcWrite.documents && can([.clients]) }

  /// The words the web stores in the interface language (its `t` inside a write).
  static var words: I18n.Translator { Localization.translator }

  /// Viewers only look.
  static func edits(_ model: AppModel) -> Bool { DcWrite.edits(model) }

  /// A refused save in the reader's language.
  static func message(_ error: Error) -> String {
    if let wait = error as? PmChequeConfirmationRequired { return t(wait.failure.message, wait.failure.vars) }
    return DcWrite.message(error)
  }

  static func fail(_ model: AppModel, _ error: Error) {
    model.toast = Toast(kind: .error, message: message(error))
  }

  /// "in" or "out", as the payments table keeps it.
  static func side(_ direction: PaymentDirection) -> String { direction == .made ? "out" : "in" }

  /// A drawer's Civil ID typed past its field's `maxLength={14}`, cut to it; nil when it fits.
  /// Cut after it is kept, as a value that doesn't change leaves a text field showing what was typed.
  nonisolated static func civilIdCut(_ typed: String) -> String? {
    typed.count > 14 ? String(typed.prefix(14)) : nil
  }

  /// The contacts a payment of this direction can be from or to: active ones of the kind, and the one chosen.
  static func parties(_ one: OneData, out: Bool, chosen: String) -> [ComboOption] {
    one.records(.clients)
      .filter { contact in
        let kind = out ? contact.flag("isVendor") : contact["isCustomer"]?.bool != false
        return (kind && !contact.flag("archived")) || contact.rid == chosen
      }
      .map { contact in
        ComboOption(
          value: contact.rid, label: localName(contact), detail: contact.text("number"),
          keywords: "\(contact.str("name")) \(contact.str("nameAr"))")
      }
      .sorted { $0.label.localizedCompare($1.label) == .orderedAscending }
  }

  /// "1000 Bank – current account".
  static func accountLabel(_ account: JSONValue) -> String { "\(account.str("code")) \(localName(account))" }

  static func byCode(_ a: JSONValue, _ b: JSONValue) -> Bool {
    a.str("code").localizedStandardCompare(b.str("code")) == .orderedAscending
  }

  /// The company's accounts.
  static func accounts(_ one: OneData) -> [JSONValue] {
    let companyId = one.companyId ?? ""
    return one.records(.accounts).filter { $0.str("companyId") == companyId }
  }

  /// `roleMap(accounts)`: the account of each role, active ones first.
  static func roles(_ accounts: [JSONValue]) -> [String: String] {
    var roles: [String: String] = [:]
    let ordered = accounts.filter { !$0.flag("archived") } + accounts.filter { $0.flag("archived") }
    for account in ordered {
      if let role = account.text("role"), roles[role] == nil { roles[role] = account.rid }
    }
    return roles
  }

  /// `PaymentAccountSelect`: the method's default, then the bank, cash and card accounts (and the clearing account for money in).
  static func paymentAccounts(_ one: OneData, direction: String, method: String, chosen: String) -> [SelectOption<String>] {
    let accounts = self.accounts(one)
    let template = AwBooks.template(one.company ?? .null)
    let clearing = PmMethods.findAccount(accounts, "clearing", template: template)
    let listed = accounts.filter { account in
      let type = account.str("type")
      let usable =
        type == "asset_cash" || (direction == "out" && type == "liability_credit_card")
        || (direction == "in" && account.rid == clearing?.rid)
      return account.rid == chosen || (!account.flag("archived") && usable)
    }
    .sorted(by: byCode)
    let roles = self.roles(accounts)
    let destination = PmMethods.defaultDestination(method, direction, hasCheque: false)
    let auto: JSONValue?
    if destination == "clearing" {
      auto = clearing
    } else {
      let wanted = destination == "cash" ? (roles["cash"] ?? roles["bank"]) : roles["bank"]
      auto = accounts.first { $0.rid == wanted }
    }
    let spec = PmMethods.accounts["clearing"]
    let autoLabel: String
    if let auto {
      autoLabel = accountLabel(auto)
    } else if destination == "clearing", let spec {
      autoLabel = "\(spec.code) \(LanguageStore.shared.isArabic ? spec.nameAr : spec.name)"
    } else {
      autoLabel = t("Bank")
    }
    return [SelectOption("", t("{account} (default)", ["account": autoLabel]))]
      + listed.map { SelectOption($0.rid, accountLabel($0)) }
  }

  /// `BankAccountSelect`: the bank and cash accounts; the bank by default.
  static func bankAccounts(_ one: OneData, chosen: String) -> [SelectOption<String>] {
    accounts(one)
      .filter { $0.str("type") == "asset_cash" && (!$0.flag("archived") || $0.rid == chosen) }
      .sorted(by: byCode)
      .map { SelectOption($0.rid, accountLabel($0)) }
  }

  /// The company's bank account (`roleMap(accounts).bank`).
  static func bankId(_ one: OneData) -> String { roles(accounts(one))["bank"] ?? "" }

  /// `MoneyAccountSelect` for an expense: the default, then bank, cash and
  /// cards, and accounts the owner or a loan paid from.
  static func moneyAccounts(_ one: OneData, chosen: String) -> PmMoneyAccounts {
    let accounts = self.accounts(one)
    let listed = { (a: JSONValue) in !a.flag("archived") || a.rid == chosen }
    let money = accounts.filter { a in
      listed(a) && (a.str("type") == "asset_cash" || a.str("type") == "liability_credit_card")
    }
    .sorted(by: byCode)
    let owner = accounts.filter { a in
      let type = a.str("type")
      let role = a.str("role")
      let equity = type == "equity" && (role == "capital" || role == "drawings")
      let loan = (type == "liability_current" || type == "liability_non_current") && role.isEmpty
      return listed(a) && (equity || loan)
    }
    .sorted(by: byCode)
    let roles = self.roles(accounts)
    let auto = accounts.first { $0.rid == roles["bank"] }
    let first = auto.map { t("{name} (default)", ["name": localName($0)]) } ?? t("Default account")
    return PmMoneyAccounts(
      first: SelectOption("", first), money: money.map { SelectOption($0.rid, accountLabel($0)) },
      owner: owner.map { SelectOption($0.rid, accountLabel($0)) })
  }

  /// The methods to offer (`MethodSelect`): cash left out where the business may not take it.
  static func methods(_ company: JSONValue?, direction: String, current: String, creditNotes: Bool = true)
    -> [SelectOption<String>]
  {
    let activity = KuwaitRules.kuwaitProfile(company)["activity"]?.string
    let noCash = direction == "in" && !PmMethods.cashAllowed(activity)
    return PmMethods.offered(direction, current: current, creditNotes: creditNotes)
      .filter { !(noCash && $0.cash && $0.value != current) }
      .map { SelectOption($0.value, t($0.label)) }
  }

  /// `noCashHint`: why cash is missing.
  static func noCashHint(_ company: JSONValue?, direction: String) -> String? {
    let activity = KuwaitRules.kuwaitProfile(company)["activity"]?.string ?? "general"
    if direction != "in" || PmMethods.cashAllowed(activity) { return nil }
    let label = KuwaitRules.cashRules[activity]?.label ?? activity
    return t("Cash is not offered: {activity} businesses may not take cash (MOCI rules).", ["activity": t(label)])
  }

  /// `ProviderSelect`: "Not specified", then the method's providers.
  static func providers(_ method: String) -> [SelectOption<String>] {
    [SelectOption("", t("Not specified"))] + PmMethods.providersFor(method).map { SelectOption($0.value, t($0.label)) }
  }

  /// "Cheque 000123 · KD 1,250.750".
  static func chequeTitle(_ payment: JSONValue, format: CompanyFormat) -> String {
    t(
      "Cheque {number} · {amount}",
      [
        "number": payment.obj("cheque")?.str("number") ?? "",
        "amount": format.money(payment.num("amount"), payment.text("currency")),
      ])
  }
}

/// What an expense can be paid from (`MoneyAccountSelect`): the default,
/// the bank, cash and card accounts, and those the owner or a loan paid from.
struct PmMoneyAccounts {
  let first: SelectOption<String>
  let money: [SelectOption<String>]
  let owner: [SelectOption<String>]

  var all: [SelectOption<String>] { [first] + money + owner }
}

/// `MoneyAccountSelect`: the accounts under "Bank, cash and cards" and "Paid
/// by the owner or a loan" (its `<optgroup>`s) once there are both; the
/// chosen one checked, a new choice playing the selection haptic.
struct PmMoneyAccountSelect: View {
  @Binding var selection: String
  let choices: PmMoneyAccounts
  @Environment(\.palette) private var palette

  var body: some View {
    if choices.owner.isEmpty {
      Select(selection: $selection, options: choices.all)
    } else {
      Menu {
        option(choices.first)
        Section(t("Bank, cash and cards")) {
          ForEach(choices.money) { option($0) }
        }
        Section(t("Paid by the owner or a loan")) {
          ForEach(choices.owner) { option($0) }
        }
      } label: {
        label
      }
      .menuIndicator(.hidden)
      .menuStyle(.button)
      .buttonStyle(.plain)
      .fieldAccessibilityValue(choices.all.first { $0.value == selection }?.label ?? "")
    }
  }

  /// The field: the account chosen, and the chevron.
  private var label: some View {
    HStack(spacing: 8) {
      Text(choices.all.first { $0.value == selection }?.label ?? "")
        .foregroundStyle(palette.slate(900))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
      IconView(.chevronDown, size: 16).foregroundStyle(palette.slate(400))
    }
    .padding(.horizontal, 12)
    .modifier(InputChrome(focused: false))
    .contentShape(Rectangle())
  }

  private func option(_ option: SelectOption<String>) -> some View {
    Toggle(
      option.label,
      isOn: Binding(
        get: { selection == option.value },
        set: { on in
          guard on, selection != option.value else { return }
          Haptics.play(.selection)
          selection = option.value
        }))
  }
}

// MARK: Cheque fields

/// A Kuwaiti bank from the list, or another bank's name typed in (`BankSelect`).
struct PmBankSelect: View {
  @Binding var value: String
  @State private var other: Bool

  init(value: Binding<String>) {
    _value = value
    let current = value.wrappedValue
    _other = State(initialValue: !current.isEmpty && !Kuwait.banks.contains { $0.code == current })
  }

  var body: some View {
    VStack(spacing: 8) {
      Select(selection: choice, options: options)
      if other {
        TextInput(text: $value, placeholder: t("Bank name"))
      }
    }
  }

  private var options: [SelectOption<String>] {
    let arabic = LanguageStore.shared.isArabic
    return [SelectOption("", t("Choose a bank…"))]
      + Kuwait.banks.map { SelectOption($0.code, arabic ? $0.name.ar : $0.name.en) }
      + [SelectOption("__other", t("Another bank"))]
  }

  private var choice: Binding<String> {
    Binding<String>(
      get: { other ? "__other" : value },
      set: { picked in
        if picked == "__other" {
          other = true
          value = ""
        } else {
          other = false
          value = picked
        }
      })
  }
}

/// Number, bank, date and drawer of a cheque received or issued (`ChequeFields`).
struct PmChequeFields: View {
  @Binding var cheque: JSONValue
  let direction: String
  let paymentDate: String

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Field(t("Cheque number")) {
        DcTextField(text: $cheque.dcString("number"), keyboard: .numberPad, leftToRight: true)
      }
      Field(t("Bank")) {
        PmBankSelect(value: $cheque.dcString("bank"))
      }
      // Cleared, the cheque is saved with the payment's date (`cheque.date || input.date`).
      Field(t("Cheque date"), hint: dateHint) {
        DateField(value: $cheque.dcString("date"))
      }
      Field(direction == "out" ? t("Pay to") : t("Drawer")) {
        DcTextField(
          text: $cheque.dcString("drawer"),
          placeholder: direction == "out" ? t("Name written on the cheque") : t("Who signed the cheque"))
      }
      if direction == "in" {
        Field(
          t("Drawer’s Civil ID"), hint: t("Kept in case the cheque is returned."),
          error: civilError ? t("Check the Civil ID number: it has 12 digits.") : nil, optional: true
        ) {
          DcTextField(text: $cheque.dcString("drawerCivilId"), keyboard: .numberPad, leftToRight: true)
        }
      }
    }
    // `maxLength={14}`: cut once it is kept, so the field shows the cut too.
    .onChange(of: cheque.str("drawerCivilId")) { _, civil in
      if let cut = PmUI.civilIdCut(civil) { cheque.set("drawerCivilId", .string(cut)) }
    }
  }

  private var civilError: Bool {
    let civil = cheque.str("drawerCivilId").filter { !$0.isWhitespace }
    return !civil.isEmpty && !Kuwait.isValidCivilId(civil)
  }

  private var dateHint: String {
    let date = cheque.str("date")
    let days = date.isEmpty ? 0 : ISODates.daysBetween(paymentDate, date) ?? 0
    return days > 0
      ? tp(days, "Post-dated by {count} day", "Post-dated by {count} days") : t("The date written on the cheque.")
  }
}

/// The cash rules for a payment being recorded (`CashRuleNotice`), asking
/// for a confirmation when a payment breaks them.
struct PmCashNotice: View {
  let company: JSONValue?
  let check: PmMethods.CashCheck
  @Binding var confirmed: Bool
  @Environment(AppModel.self) private var model

  var body: some View {
    let format = model.one.format
    let activity = KuwaitRules.kuwaitProfile(company)["activity"]?.string ?? "general"
    let label = t(KuwaitRules.cashRules[activity]?.label ?? activity)
    switch check {
    case .ok:
      EmptyView()
    case .limited(let limit):
      CtNote(
        .info,
        lines: [
          t(
            "{activity} businesses may take up to {limit} in cash per payment.",
            ["activity": label, "limit": format.money(limit, "KWD")])
        ])
    case .banned:
      breaking(t("{activity} businesses may not take cash (MOCI rules).", ["activity": label]), danger: true)
    case .overLimit(let limit):
      breaking(
        t(
          "{activity} businesses may not take more than {limit} in cash in one payment (MOCI Decision 32/2026).",
          ["activity": label, "limit": format.money(limit, "KWD")]), danger: false)
    }
  }

  private func breaking(_ rule: String, danger: Bool) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      CtNote(
        danger ? .danger : .warning,
        lines: [
          "\(rule) \(t("Record it only if it is correct; keeping to the rules is the business’s responsibility."))"
        ])
      Switch(t("I confirm this cash payment"), isOn: $confirmed)
    }
  }
}
