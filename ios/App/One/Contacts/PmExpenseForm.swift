import MahamKit
import SwiftUI

// Recording or changing an expense (`src/features/purchases/expense-dialog.tsx`):
// the amount paid, its category, date, tax included, currency, where the
// money came from, the vendor or who was paid, and what it was for. Saving
// goes through the port of the web's `saveExpense` (MahamKit/Write/Payments).

/// What saving and deleting an expense share.
@MainActor
enum PmExpenseSaving {
  /// `createExpense(company.id, { currency, accountId })`: the company's currency and its expense account.
  /// `blank`: without the amount and the note the assistant was told, which count as a change not
  /// saved yet. Where it was opened from and how it was paid are where the form starts, as for a payment.
  static func draft(_ model: AppModel) async -> (blank: JSONValue, filled: JSONValue)? {
    let one = model.one
    guard let companyId = one.companyId else { return nil }
    let currency = one.company?["currency"] ?? "KWD"
    let expense = PmUI.accounts(one).first { $0.str("role") == "expense" }?.rid ?? ""
    // `?vendor=`: opened from a vendor, with the vendor filled in.
    let handed = NewIntent.takeAll()
    let vendor = handed.client.flatMap { one.record(.clients, $0) != nil ? JSONValue.string($0) : nil } ?? .null
    // And what the assistant was told: how much, and what for.
    let said = handed.said
    do {
      var blank = try await one.write { ctx in
        PmExpenses.createExpense(
          ctx, companyId: companyId, [
            ("currency", currency), ("accountId", .string(expense)), ("vendorId", vendor),
          ])
      }
      // Paid in cash: from the cash account, one of those Paid from offers. Any other way of paying
      // keeps the default, the bank. Alone it is no change to lose: Cancel doesn't ask about it.
      if handed.method == "cash" {
        let cash = PmUI.accounts(one).first { $0.str("role") == "cash" && !$0.flag("archived") }
        if let cash { blank.set("paidFromAccountId", .string(cash.rid)) }
      }
      var filled = blank
      if let amount = said.amount {
        filled.set("amount", .number(amount))
        if let known = said.currency { filled.set("currency", .string(known)) }
      }
      if !said.note.isEmpty { filled.set("description", .string(said.note)) }
      return (blank, filled)
    } catch {
      PmUI.fail(model, error)
      return nil
    }
  }

  /// Saves it; whether it was saved.
  static func save(_ model: AppModel, _ draft: JSONValue, isNew: Bool, files: DcFileChanges = DcFileChanges()) async
    -> Bool
  {
    do {
      let saved = try await model.one.write { ctx in try PmExpenses.saveExpense(ctx, draft) }
      // Then its receipt, as the web's `attachments.commit` saves it.
      if files.dirty, !(await DcDraftFiles.commit(model, files, ownerId: draft.rid)) {
        model.toast = Toast(
          kind: .error,
          message: t(
            "{document} {number} saved, but its files were not. Attach them again on its page.",
            ["document": t("Expense"), "number": saved.str("number")]))
        return true
      }
      model.confirm(
        isNew
          ? t("Expense {number} recorded", ["number": saved.str("number")])
          : t("Expense {number} saved", ["number": saved.str("number")]), haptic: isNew ? .money : .success)
      return true
    } catch {
      PmUI.fail(model, error)
      return false
    }
  }

  /// "Delete expense EXP-2026-0004?": its receipt goes too.
  static func confirmDelete(_ model: AppModel, _ expense: JSONValue, done: @escaping () -> Void) -> DcConfirm {
    let id = expense.rid
    return DcConfirm(
      title: t("Delete expense {number}?", ["number": expense.str("number")]),
      description: t("Its receipt is deleted too. This cannot be undone."), confirmLabel: t("Delete"), danger: true
    ) {
      Task { @MainActor in
        do {
          try await model.one.write { ctx in try PmExpenses.deleteExpense(ctx, id: id) }
          model.confirm(t("Expense deleted"), haptic: .delete)
          done()
        } catch {
          PmUI.fail(model, error)
        }
      }
    }
  }

  /// `includedTax` and `reverseChargeTax`: the hint under the amount.
  static func amountHint(_ draft: JSONValue, currency: String, format: CompanyFormat) -> String {
    let amount = draft.num("amount")
    let taxes = draft.list("taxes")
    let tax = CtExpenseInfo.includedTax(amount, taxes: taxes, currency: currency)
    let net = Money.dec(amount) - Money.dec(tax)
    var reverse = Decimal(0)
    for line in taxes where line.str("kind") == "reverse_charge" {
      reverse += net * Money.dec(line.num("rate")) / 100
    }
    let charged = Money.toNumber(Money.round(reverse, Money.precision(currency)))
    if charged != 0 {
      return t(
        "Reverse charge: {amount} VAT due and reclaimed on your return", ["amount": format.money(charged, currency)])
    }
    if tax != 0 { return t("Includes {amount} tax", ["amount": format.money(tax, currency)]) }
    return t("The total on the receipt, tax included.")
  }
}

/// `/expenses?new=1`: a new expense, on its own page.
struct PmExpenseFormPage: View {
  let id: String?
  let onDone: (() -> Void)?
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var draft: JSONValue?
  @State private var original: JSONValue?
  @State private var saving = false
  /// Its receipt, saved with it.
  @State private var files = DcFileChanges()

  init(id: String?, onDone: (() -> Void)?) {
    self.id = id
    self.onDone = onDone
  }

  var body: some View {
    content
      .task { await load() }
      .unsavedChanges(dirty)
  }

  private var dirty: Bool { draft != nil && (draft != original || files.dirty) }

  @ViewBuilder
  private var content: some View {
    if let draft {
      WebPage(spacing: 16) {
        PageHeader(
          t("Record expense"), description: t("Something paid straight away, without a bill to pay later."),
          breadcrumb: t("Expenses"), onBreadcrumb: { cancel() })
        Card {
          CardBody {
            VStack(alignment: .leading, spacing: 16) {
              PmExpenseReceipt(ownerId: draft.rid, files: $files)
              PmExpenseFields(draft: binding(draft), folds: id == nil)
            }
          }
        }
      }
      .stickyActions {
        WebButton(t("Cancel"), variant: .ghost) { cancel() }
        WebButton(t("Save"), loading: saving) { Task { await save() } }
      }
    } else {
      WebPage { Card { DataLoadingRow() } }
    }
  }

  private func binding(_ fallback: JSONValue) -> Binding<JSONValue> {
    Binding(get: { draft ?? fallback }, set: { draft = $0 })
  }

  private func load() async {
    guard draft == nil else { return }
    if let id, let found = model.one.record(.expenses, id) {
      original = found
      draft = found
    } else if let made = await PmExpenseSaving.draft(model) {
      original = made.blank
      draft = made.filled
    }
  }

  /// Asks first when something was filled in.
  private func cancel() { router.guarded(if: dirty) { finish() } }

  private func save() async {
    guard let draft, !saving else { return }
    saving = true
    defer { saving = false }
    if await PmExpenseSaving.save(model, draft, isNew: true, files: files) {
      files = DcFileChanges()
      original = self.draft
      finish()
    }
  }

  /// Back to the expenses (the web's dialog closes over them): opened from the + menu, with
  /// nothing under the form, the list takes its place, so a recorded expense never stays on
  /// screen to be recorded again.
  private func finish() {
    if let onDone { onDone() } else { router.back(or: .expenses) }
  }
}

/// An expense opened from the list, to change or delete, with its voucher
/// (the web's expense dialog: Delete, Print voucher, Cancel and Save).
struct PmExpenseSheet: View {
  let expense: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var draft: JSONValue
  @State private var saving = false
  @State private var confirm: DcConfirm?
  /// Receipts added or taken off: kept only once saved.
  @State private var files = DcFileChanges()

  init(expense: JSONValue) {
    self.expense = expense
    _draft = State(initialValue: expense)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(t("Something paid straight away, without a bill to pay later."))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
          PmExpenseReceipt(ownerId: expense.rid, files: $files)
          PmExpenseFields(draft: $draft)
          actions
        }
        .padding(16)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(t("Expense {number}", ["number": expense.str("number")]))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(t("Cancel")) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(t("Save")) {
            // A date still being typed is used first (`DateFieldTyping`).
            DateFieldTyping.use()
            Task { await save() }
          }
          .disabled(saving)
        }
      }
    }
    .dcConfirm($confirm)
  }

  /// Delete, and the voucher of the expense as saved: not while it has
  /// changes (`disabled={changed}`, "Save the expense first.").
  private var actions: some View {
    // A receipt added or taken off counts too: it is only kept once saved.
    let changed = files.dirty || draft != expense
    return VStack(alignment: .leading, spacing: 8) {
      FlowLayout(spacing: 8, lineSpacing: 8) {
        WebButton(t("Delete"), icon: .trash2, variant: .ghost) {
          confirm = PmExpenseSaving.confirmDelete(model, expense) { dismiss() }
        }
        CtVoucherButtons(input: CtVoucher.expense(expense, one: model.one))
          .disabled(changed)
      }
      if changed {
        Text(t("Save the expense first."))
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
      }
    }
  }

  private func save() async {
    guard !saving else { return }
    saving = true
    defer { saving = false }
    if await PmExpenseSaving.save(model, draft, isNew: false, files: files) {
      files = DcFileChanges()
      dismiss()
    }
  }
}

/// "Receipt": the expense's files and those picked now (camera too),
/// kept until it saves.
struct PmExpenseReceipt: View {
  let ownerId: String
  @Binding var files: DcFileChanges
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let stored = model.one.records(.attachments).filter { file in
      file.str("ownerId") == ownerId && !files.removed.contains(file.rid)
    }
    VStack(alignment: .leading, spacing: 8) {
      Text(t("Receipt"))
        .font(.web(14, .medium))
        .foregroundStyle(palette.slate(700))
      DcDraftAttachmentList(
        files: $files.added, editable: OneData.canWrite(.attachments) && PmUI.edits(model), stored: stored,
        onRemoveStored: { id in files.removed.append(id) })
    }
  }
}

/// The fields of an expense. A new one on a phone starts with the amount and
/// the category, the rest folded away under "More details".
struct PmExpenseFields: View {
  @Binding var draft: JSONValue
  /// A new expense: on a phone (`max-sm`) only the amount and category show at first.
  var folds = false
  @Environment(AppModel.self) private var model
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.palette) private var palette
  /// "New vendor" from the picker (`ContactPicker`'s create).
  @State private var newContact: DcNewContact?
  /// "More details" opened (`more`).
  @State private var more = false

  var body: some View {
    let phone = folds && sizeClass == .compact
    VStack(alignment: .leading, spacing: 16) {
      essentials
      if phone {
        moreButton
      }
      if !phone || more {
        money
        party
      }
    }
    .sheet(item: $newContact) { request in
      Group {
        DcContactSheet(kind: request.kind, name: request.name) { saved in
          vendorBinding.wrappedValue = saved.rid
        }
        .environment(model)
        .webTheme()
      }
      .ownPage()
    }
    .onAppear {
      // What was filled in for the person to check is on screen, not under "More details".
      if folds, opensFilled { more = true }
    }
  }

  /// Something under "More details" is filled in already: where the money comes from, who was paid,
  /// what it was for, or another currency than the company's.
  private var opensFilled: Bool {
    !draft.str("paidFromAccountId").isEmpty || !draft.str("vendorId").isEmpty
      || !draft.str("description").isEmpty || currency != companyCurrency
  }

  private var companyCurrency: String { model.one.company?.str("currency") ?? "KWD" }
  private var currency: String { draft.text("currency") ?? companyCurrency }

  /// The amount (empty, not "0", until typed) and the category.
  @ViewBuilder private var essentials: some View {
    let format = model.one.format
    Field(t("Amount paid"), hint: PmExpenseSaving.amountHint(draft, currency: currency, format: format)) {
      DcAmountField(value: $draft.dcDouble("amount"), allowNegative: false, blankZero: true)
    }
    Field(t("Category")) {
      Combobox(
        selection: categoryBinding, options: DcOptions.categories(model.one, keep: [draft.str("accountId")]),
        placeholder: t("Choose a category…"), searchPlaceholder: t("Search accounts…"),
        recent: { RecentChoices.categories(model.one) })
    }
  }

  /// "More details" or "Fewer details", on a phone only (`sm:hidden`).
  private var moreButton: some View {
    Button {
      Haptics.play(.tap)
      withAnimation(WebMotion.standard) { more.toggle() }
    } label: {
      HStack(spacing: 4) {
        IconView(.chevronDown, size: 16)
          .rotationEffect(.degrees(more ? 180 : 0))
        Text(more ? t("Fewer details") : t("More details"))
      }
      .font(.web(14, .medium))
      .foregroundStyle(palette.primary(700))
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  /// When, the tax, the currency and where the money came from.
  @ViewBuilder private var money: some View {
    let one = model.one
    let base = companyCurrency
    Field(t("Date")) {
      DateField(value: dateBinding, required: true)
    }
    Field(t("Tax included")) {
      DcTaxPicker(taxes: taxesBinding, rates: DcOptions.taxRates(one), placeholder: t("None"))
    }
    Field(t("Currency")) {
      Select(selection: currencyBinding, options: DcOptions.currencies())
    }
    Field(t("Paid from")) {
      PmMoneyAccountSelect(
        selection: paidFromBinding, choices: PmUI.moneyAccounts(one, chosen: draft.str("paidFromAccountId")))
    }
    if currency != base {
      Field(t("Exchange rate"), hint: rateHint(currency, base: base)) {
        DcAmountField(value: $draft.dcDouble("exchangeRate"), allowNegative: false)
      }
    }
  }

  /// Who was paid, the reference, what it was for and notes.
  @ViewBuilder private var party: some View {
    let one = model.one
    Field(t("Vendor"), optional: true) {
      Combobox(
        selection: vendorBinding, options: PmUI.parties(one, out: true, chosen: draft.str("vendorId")),
        placeholder: t("Who was paid?"), searchPlaceholder: t("Search vendors…"),
        createLabel: DcWrite.contacts ? t("New vendor") : nil,
        onCreate: DcWrite.contacts ? { name in newContact = DcNewContact(name: name, kind: .vendor) } : nil,
        recent: { RecentChoices.contacts(model.one, purchase: true) })
    }
    if draft.text("vendorId") == nil {
      Field(t("Paid to"), optional: true) {
        DcTextField(text: $draft.dcString("payee"), placeholder: t("A shop or a person, when not a vendor"))
      }
    }
    Field(t("Reference"), optional: true) {
      DcTextField(text: $draft.dcString("reference"), placeholder: t("Receipt or transaction number"))
    }
    Field(t("Description")) {
      DcTextField(text: $draft.dcString("description"), placeholder: t("e.g. Taxi to a client meeting"))
    }
    Field(t("Notes"), optional: true) {
      DcTextArea(text: $draft.dcString("notes"), lines: 2)
    }
  }

  private func rateHint(_ currency: String, base: String) -> String {
    let rate = draft.number("exchangeRate").flatMap { $0 == 0 ? nil : Money.jsString($0) } ?? "?"
    return "1 \(currency) = \(rate) \(base)"
  }

  private var categoryBinding: Binding<String?> {
    Binding<String?>(
      get: { draft.text("accountId") },
      set: { picked in draft.set("accountId", .string(picked ?? "")) })
  }

  private var dateBinding: Binding<String> {
    Binding<String>(
      get: { draft.str("date") },
      set: { date in
        if !date.isEmpty { draft.set("date", .string(date)) }
      })
  }

  private var currencyBinding: Binding<String> {
    Binding<String>(
      get: { draft.text("currency") ?? model.one.company?.str("currency") ?? "KWD" },
      set: { draft.set("currency", .string($0)) })
  }

  private var paidFromBinding: Binding<String> {
    Binding<String>(
      get: { draft.str("paidFromAccountId") },
      set: { picked in draft.set("paidFromAccountId", picked.isEmpty ? JSONValue.null : JSONValue.string(picked)) })
  }

  private var vendorBinding: Binding<String?> {
    Binding<String?>(
      get: { draft.text("vendorId") },
      set: { picked in draft.set("vendorId", picked.map { JSONValue.string($0) } ?? JSONValue.null) })
  }

  private var taxesBinding: Binding<[JSONValue]> {
    Binding<[JSONValue]>(
      get: { draft.list("taxes") },
      set: { draft.set("taxes", .array($0)) })
  }
}
