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
  static func draft(_ model: AppModel) async -> JSONValue? {
    let one = model.one
    guard let companyId = one.companyId else { return nil }
    let currency = one.company?["currency"] ?? "KWD"
    let expense = PmUI.accounts(one).first { $0.str("role") == "expense" }?.rid ?? ""
    // `?vendor=`: opened from a vendor, with the vendor filled in.
    let vendor = NewIntent.take().client.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null
    do {
      return try await one.write { ctx in
        PmExpenses.createExpense(
          ctx, companyId: companyId, [("currency", currency), ("accountId", .string(expense)), ("vendorId", vendor)])
      }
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
          : t("Expense {number} saved", ["number": saved.str("number")]))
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
          model.confirm(t("Expense deleted"))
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
  }

  @ViewBuilder
  private var content: some View {
    if let draft {
      WebPage(spacing: 16) {
        PageHeader(
          t("Record expense"), description: t("Something paid straight away, without a bill to pay later."),
          breadcrumb: t("Expenses"), onBreadcrumb: { finish() })
        Card {
          CardBody {
            VStack(alignment: .leading, spacing: 16) {
              PmExpenseReceipt(ownerId: draft.rid, files: $files)
              PmExpenseFields(draft: binding(draft))
            }
          }
        }
      }
      .stickyActions {
        WebButton(t("Cancel"), variant: .ghost) { finish() }
        WebButton(t("Record expense"), loading: saving) { Task { await save() } }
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
      draft = found
    } else {
      draft = await PmExpenseSaving.draft(model)
    }
  }

  private func save() async {
    guard let draft, !saving else { return }
    saving = true
    defer { saving = false }
    if await PmExpenseSaving.save(model, draft, isNew: true, files: files) {
      files = DcFileChanges()
      finish()
    }
  }

  private func finish() {
    if let onDone { onDone() } else { router.back() }
  }
}

/// An expense opened from the list, to change or delete.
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
          WebButton(t("Delete"), icon: .trash2, variant: .ghost) {
            confirm = PmExpenseSaving.confirmDelete(model, expense) { dismiss() }
          }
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

/// The fields of an expense.
struct PmExpenseFields: View {
  @Binding var draft: JSONValue
  @Environment(AppModel.self) private var model
  /// "New vendor" from the picker (`ContactPicker`'s create).
  @State private var newContact: DcNewContact?

  var body: some View {
    let one = model.one
    let format = one.format
    let companyCurrency = one.company?.str("currency") ?? "KWD"
    let currency = draft.text("currency") ?? companyCurrency
    VStack(alignment: .leading, spacing: 16) {
      Field(t("Amount paid"), hint: PmExpenseSaving.amountHint(draft, currency: currency, format: format)) {
        DcAmountField(value: $draft.dcDouble("amount"))
      }
      Field(t("Category")) {
        Combobox(
          selection: categoryBinding, options: DcOptions.categories(one, keep: [draft.str("accountId")]),
          placeholder: t("Choose a category…"), searchPlaceholder: t("Search accounts…"))
      }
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
        Select(selection: paidFromBinding, options: PmUI.moneyAccounts(one, chosen: draft.str("paidFromAccountId")))
      }
      if currency != companyCurrency {
        Field(t("Exchange rate"), hint: rateHint(currency, base: companyCurrency)) {
          DcAmountField(value: $draft.dcDouble("exchangeRate"))
        }
      }
      Field(t("Vendor"), optional: true) {
        Combobox(
          selection: vendorBinding, options: PmUI.parties(one, out: true, chosen: draft.str("vendorId")),
          placeholder: t("Who was paid?"), searchPlaceholder: t("Search vendors…"),
          createLabel: DcWrite.contacts ? t("New vendor") : nil,
          onCreate: DcWrite.contacts ? { name in newContact = DcNewContact(name: name, kind: .vendor) } : nil)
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
    .sheet(item: $newContact) { request in
      DcContactSheet(kind: request.kind, name: request.name) { saved in
        vendorBinding.wrappedValue = saved.rid
      }
      .environment(model)
      .webTheme()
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
