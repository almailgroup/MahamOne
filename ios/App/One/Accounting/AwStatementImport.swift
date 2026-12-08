import MahamKit
import SwiftUI
import UniformTypeIdentifiers

// Import statement (`ImportStatementDialog`,
// src/apps/books/features/banking/import-dialog.tsx): into the account
// chosen in the dialog (Banking's own button starts at the first account, an
// account's page at that account), an Excel, CSV, OFX or QFX file from the
// bank, read by the web's own reader and parser in the app's bundled
// renderer; the table's start and columns are chosen here as on the web, the
// balances checked, and the lines saved by the ported importStatement, with
// the layout remembered for the account when asked.

/// What the dialog is showing.
@MainActor
@Observable
final class AwStatementImportState {
  /// The account the lines go to (`accountId`).
  var accountId = ""
  var name = ""
  /// The file as chosen, read again with another account's remembered layout.
  var data: Data?
  var view: JSONValue?
  var remember = false
  var busy = false
  var choosing = false
  /// The way amounts are shown, as picked under Amounts (`chosenPreset`):
  /// kept while its debit or credit column is still to be chosen (the
  /// mapping alone reads as one column). Forgotten when the table is laid
  /// out again.
  var chosenPreset: String?
}

extension View {
  /// "Import statement" while `account` is set: it starts at that account,
  /// and any of `accounts` (the bank, cash and card accounts) can be chosen.
  func awStatementImportDialog(_ account: Binding<JSONValue?>, accounts: [JSONValue] = []) -> some View {
    modifier(AwStatementImportDialog(account: account, accounts: accounts))
  }
}

private struct AwStatementImportDialog: ViewModifier {
  @Binding var account: JSONValue?
  let accounts: [JSONValue]
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var state = AwStatementImportState()

  func body(content: Content) -> some View {
    content
      .webDialog(
        isPresented: shown, title: t("Import a bank statement"),
        description: t("Download a statement from your online banking as Excel, CSV or OFX, then choose it here.")
      ) {
        VStack(alignment: .leading, spacing: 16) {
          Field(t("Account")) {
            Select(
              selection: Binding(get: { state.accountId }, set: { choose($0) }),
              options: choices.map { SelectOption($0.rid, "\($0.str("code")) \(localName($0))") })
          }
          Field(t("Statement file")) {
            HStack(spacing: 8) {
              WebButton(t("Choose file"), icon: .fileUp, variant: .outline, size: .sm, loading: state.busy) {
                state.choosing = true
              }
              Text(state.name.isEmpty ? t("Excel, CSV, OFX or QFX") : state.name)
                .font(.web(14))
                .foregroundStyle(palette.slate(500))
                .lineLimit(1)
            }
          }
          if let view = state.view {
            if view.str("kind") != "ofx" { layout(view) }
            summary(view)
          }
        }
      } footer: {
        let count = state.view?.list("lines").count ?? 0
        WebButton(t("Cancel"), variant: .outline) { account = nil }
        WebButton(
          count > 0 ? tp(count, "Import {count} line", "Import {count} lines") : t("Import"), loading: state.busy
        ) { Task { await save() } }
        .disabled(count == 0)
      }
      .fileImporter(
        isPresented: Binding(get: { state.choosing }, set: { state.choosing = $0 }), allowedContentTypes: AwStatementFiles.types
      ) { result in
        guard case .success(let url) = result else { return }
        Task { await read(url) }
      }
      .onChange(of: account?.rid, initial: true) { _, _ in
        guard let account else { return }
        state = AwStatementImportState()
        state.accountId = account.rid
      }
  }

  private var shown: Binding<Bool> {
    Binding(get: { account != nil }, set: { if !$0 { account = nil } })
  }

  /// The accounts to choose from: those given, or the one the dialog was opened for.
  private var choices: [JSONValue] {
    if accounts.contains(where: { $0.rid == account?.rid }) || account == nil { return accounts }
    return account.map { [$0] } ?? []
  }

  /// The account chosen now (`chosenAccount`).
  private var chosen: JSONValue? {
    choices.first { $0.rid == state.accountId } ?? account
  }

  /// Another account (`chooseAccount`): a table already read is laid out
  /// again with that account's remembered layout, or a guess.
  private func choose(_ id: String) {
    guard id != state.accountId else { return }
    state.accountId = id
    guard let data = state.data, let view = state.view, view.str("kind") != "ofx" else { return }
    Task { await layOut(data, name: state.name) }
  }

  private var preferDayFirst: Bool { !model.one.format.locale.identifier.hasSuffix("US") }

  // MARK: The table

  @ViewBuilder
  private func layout(_ view: JSONValue) -> some View {
    let mapping = view["mapping"] ?? .null
    let head = view.list("head")
    let start = Int(view.num("start"))
    // `rows.slice(0, START_ROWS)`: any of the first 50 rows.
    let rows = head.prefix(50)
    Field(
      t("The table starts at row"), hint: t("Rows above it, such as the account name and the period, are left out.")
    ) {
      Select(
        selection: Binding(
          get: { start },
          set: { picked in
            state.chosenPreset = nil
            step(["op": "start", "start": .number(Double(picked))])
          }),
        options: rows.enumerated().map { index, row in
          SelectOption(index, t("Row {number}: {sample}", ["number": "\(index + 1)", "sample": sample(row)]))
        })
    }
    Switch(t("The first row has column names"), isOn: flag(mapping, "header"))
    column(t("Date"), mapping, "date")
    Field(t("Date format")) {
      let fits = view.list("dateFormats").compactMap(\.string)
      Select(
        selection: Binding(
          get: { mapping.str("dateFormat") }, set: { picked in change(mapping, "dateFormat", .string(picked)) }),
        options: view.list("formats").map { format in
          let value = format.str("value")
          return SelectOption(
            value,
            fits.contains(value) ? t(format.str("label")) : t("{format} — doesn’t fit", ["format": t(format.str("label"))]))
        })
    }
    column(t("Description"), mapping, "description")
    let preset = state.chosenPreset ?? view.str("preset")
    Field(t("Amounts")) {
      Select(
        selection: Binding(
          get: { preset },
          set: { picked in
            state.chosenPreset = picked
            step(["op": "preset", "start": .number(Double(start)), "mapping": mapping, "preset": .string(picked)])
          }),
        options: view.list("presets").map { SelectOption($0.str("value"), t($0.str("label"))) })
    }
    switch preset {
    case "debit-credit":
      column(t("Money in"), mapping, "moneyIn")
      column(t("Money out"), mapping, "moneyOut")
    case "amount-type":
      column(t("Amount"), mapping, "amount")
      column(t("Debit or credit"), mapping, "debitCredit", optional: true)
    default:
      column(t("Amount"), mapping, "amount")
    }
    column(t("Balance"), mapping, "balance", optional: true)
    column(t("Reference"), mapping, "reference", optional: true)
    column(t("Value date"), mapping, "valueDate", optional: true)
    Switch(
      t("Flip the signs"), description: t("For card statements that show spending as positive amounts."),
      isOn: flag(mapping, "invert"))
    Switch(
      t("Remember this layout for this account"),
      description: view["remembered"]?.bool == true
        ? t("Read with the layout remembered for this account.") : t("Its next statements are then read the same way."),
      isOn: Binding(get: { state.remember }, set: { state.remember = $0 }))
  }

  /// A row of the file in a few words.
  private func sample(_ row: JSONValue) -> String {
    let text = (row.array ?? []).compactMap(\.string).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
      .prefix(4).joined(separator: " · ")
    return text.count > 60 ? String(text.prefix(59)) + "…" : text
  }

  /// A choice of column (`columnSelect`).
  private func column(_ label: String, _ mapping: JSONValue, _ key: String, optional: Bool = false) -> some View {
    let view = state.view ?? .null
    let width = Int(view.num("width"))
    let first = view.list("first").map { $0.string ?? "" }
    let header = mapping["header"]?.bool == true
    var options: [SelectOption<Int>] = optional ? [SelectOption(-1, t("None"))] : []
    for index in 0..<max(width, 0) {
      let name = index < first.count ? first[index] : ""
      options.append(
        SelectOption(
          index,
          header
            ? (name.isEmpty ? t("Column {number}", ["number": "\(index + 1)"]) : name)
            : t("Column {number} ({sample})", ["number": "\(index + 1)", "sample": name])))
    }
    return Field(label, optional: optional) {
      Select(
        selection: Binding(
          get: { mapping[key]?.double.map { Int($0) } ?? -1 },
          set: { picked in change(mapping, key, picked < 0 ? .null : .number(Double(picked))) }),
        options: options)
    }
  }

  private func flag(_ mapping: JSONValue, _ key: String) -> Binding<Bool> {
    Binding(get: { mapping[key]?.bool == true }, set: { change(mapping, key, .bool($0)) })
  }

  private func change(_ mapping: JSONValue, _ key: String, _ value: JSONValue) {
    var fields = mapping.object ?? [:]
    fields[key] = value
    step(["op": "mapping", "start": .number(state.view?.num("start") ?? 0), "mapping": .object(fields)])
  }

  // MARK: What it reads

  @ViewBuilder
  private func summary(_ view: JSONValue) -> some View {
    let format = model.one.format
    let lines = view.list("lines")
    let skipped = Int(view.num("skipped"))
    let footer = Int(view.num("footer"))
    VStack(alignment: .leading, spacing: 8) {
      Text(
        [
          tp(lines.count, "{count} line to import", "{count} lines to import"),
          skipped > 0
            ? tp(skipped, "{count} row without a date or amount left out", "{count} rows without a date or amount left out")
            : nil,
          footer > 0
            ? tp(
              footer, "{count} row of totals or notes after the lines left out",
              "{count} rows of totals or notes after the lines left out") : nil,
        ].compactMap { $0 }.joined(separator: " · ")
      )
      .font(.web(14, .medium))
      .foregroundStyle(palette.slate(800))
      switch view.str("balances") {
      case "agrees":
        Label(t("The amounts add up to the balances in the file."), systemImage: "checkmark.circle")
          .font(.web(14))
          .foregroundStyle(palette[.emerald(700)])
      case "flipped", "differs":
        VStack(alignment: .leading, spacing: 6) {
          Text(
            view.str("balances") == "flipped"
              ? t(
                "The balances go the other way: money in and money out look swapped. Check the amount columns and the way amounts are shown."
              )
              : t("The amounts don’t add up to the balances in the file. Check the amount columns before importing.")
          )
          if view.str("balances") == "flipped", view.str("preset") == "debit-credit", let mapping = view["mapping"] {
            WebButton(t("Swap money in and money out"), variant: .outline, size: .sm) {
              var fields = mapping.object ?? [:]
              fields["moneyIn"] = mapping["moneyOut"] ?? .null
              fields["moneyOut"] = mapping["moneyIn"] ?? .null
              step(["op": "mapping", "start": .number(view.num("start")), "mapping": .object(fields)])
            }
          }
        }
        .font(.web(14))
        .foregroundStyle(palette[.amber(800)])
      default:
        EmptyView()
      }
      VStack(spacing: 0) {
        ForEach(Array(lines.prefix(50).enumerated()), id: \.offset) { _, line in
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
              Text(line.str("description")).font(.web(14)).foregroundStyle(palette.slate(800)).lineLimit(2)
              Text(format.date(line.str("date"))).font(.web(12)).foregroundStyle(palette.slate(500))
              // "Value date {date}" when the bank's value date isn't the booking date.
              if let value = line.text("valueDate"), value != line.str("date") {
                Text(t("Value date {date}", ["date": format.date(value)]))
                  .font(.web(12))
                  .foregroundStyle(palette.slate(500))
              }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
              Text(format.money(line.num("amount")))
                .font(.web(14, tabular: true))
                .foregroundStyle(line.num("amount") < 0 ? palette.slate(800) : palette[.emerald(700)])
              if let balance = line["balance"]?.double {
                Text(format.money(balance)).font(.web(12, tabular: true)).foregroundStyle(palette.slate(500))
              }
            }
          }
          .padding(.vertical, 6)
          Rectangle().fill(palette.slate(100)).frame(height: 1)
        }
      }
    }
  }

  // MARK: Steps

  private func read(_ url: URL) async {
    let open = url.startAccessingSecurityScopedResource()
    defer { if open { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? Data(contentsOf: url) else {
      model.toast = Toast(kind: .error, message: t("Could not read the file."))
      return
    }
    guard data.count <= 5 * 1024 * 1024 else {
      model.toast = Toast(kind: .error, message: t("Choose a file smaller than 5 MB."))
      return
    }
    await layOut(data, name: url.lastPathComponent)
  }

  /// Reads the file with the chosen account's remembered layout, or with a guess (`layOut`).
  private func layOut(_ data: Data, name: String) async {
    let owner = chosen
    state.busy = true
    defer { state.busy = false }
    do {
      let view = try await PDFRenderer.shared.statement([
        "op": "read", "base64": .string(data.base64EncodedString()),
        "saved": owner?["statementFormat"] ?? .null, "preferDayFirst": .bool(preferDayFirst),
      ])
      if view.str("kind") == "ofx" && view.list("lines").isEmpty {
        model.toast = Toast(kind: .error, message: t("No transactions were found in this file."))
        return
      }
      if view.str("kind") != "ofx" && view.num("rowCount") < 1 {
        model.toast = Toast(kind: .error, message: t("This file has no rows."))
        return
      }
      // The account chosen now: it may have been changed while the file was
      // read (`chosenAccount.current`). The table is then laid out with that
      // account's remembered layout, never with the first one's.
      if view.str("kind") != "ofx", chosen?.rid != owner?.rid {
        await layOut(data, name: name)
        return
      }
      state.name = name
      state.data = data
      state.view = view
      state.chosenPreset = nil
      state.remember = owner?["statementFormat"].map { !$0.isNull } ?? false
    } catch {
      model.toast = Toast(kind: .error, message: DcWrite.message(error))
    }
  }

  /// The table read again with the start or columns chosen.
  private func step(_ input: [String: JSONValue]) {
    var input = input
    input["preferDayFirst"] = .bool(preferDayFirst)
    Task {
      do {
        let next = try await PDFRenderer.shared.statement(input)
        guard var fields = state.view?.object, let changed = next.object else { return }
        for (key, value) in changed { fields[key] = value }
        // Another start row (`startAt`): the layout is no longer the one
        // remembered, but whether to remember it stays as it was, so the
        // corrected layout is kept for the account.
        if input["op"]?.string == "start" { fields["remembered"] = false }
        state.view = .object(fields)
      } catch {
        model.toast = Toast(kind: .error, message: DcWrite.message(error))
      }
    }
  }

  private func save() async {
    guard let target = chosen, let view = state.view, let companyId = model.one.companyId else { return }
    let lines = view.list("lines").map { line in
      AwStatementLine(
        date: line.str("date"), description: line.str("description"), reference: line.str("reference"),
        amount: line.num("amount"), balance: line["balance"]?.double, valueDate: line.text("valueDate"))
    }
    guard !lines.isEmpty else {
      model.toast = Toast(kind: .error, message: t("There is nothing to import."))
      return
    }
    state.busy = true
    defer { state.busy = false }
    // Remember the layout, forget the one the account had, or (OFX) leave it.
    var format: JSONValue?
    if view.str("kind") != "ofx", let mapping = view["mapping"] {
      if state.remember {
        format = try? await PDFRenderer.shared.statement([
          "op": "remember", "start": .number(view.num("start")), "mapping": mapping,
        ])
      } else if let saved = target["statementFormat"], !saved.isNull {
        format = .null
      }
    }
    let accountId = target.rid
    let fileName = state.name
    let layout = format
    let result = await AwSave.run(model) { ctx, _ in
      try AwBanking.importStatement(
        ctx, companyId: companyId, accountId: accountId, lines: lines, fileName: fileName, format: layout)
    }
    guard let result else { return }
    model.confirm(
      result.duplicates > 0
        ? tp(
          result.added, "{count} line imported, {duplicates} already there",
          "{count} lines imported, {duplicates} already there", ["duplicates": "\(result.duplicates)"])
        : tp(result.added, "{count} line imported", "{count} lines imported"))
    account = nil
  }
}

/// The statement files the web's picker suggests (`accept`): Excel, CSV, text, HTML, XML, OFX and QFX.
enum AwStatementFiles {
  static let types: [UTType] = {
    var out: [UTType] = [.commaSeparatedText, .plainText, .html, .xml, .spreadsheet]
    for ext in ["xlsx", "xls", "csv", "txt", "htm", "html", "xml", "ofx", "qfx"] {
      if let type = UTType(filenameExtension: ext), !out.contains(type) { out.append(type) }
    }
    return out
  }()
}
