import MahamKit
import SwiftUI

// The bank's salary transfer file (`SalaryFileDialog`,
// src/features/payroll/salary-file-dialog.tsx): the web's own builder runs
// in the app's bundled renderer (`buildSalaryFile`), the layout is chosen
// here, and the CSV is written as the web writes it, then shared.

/// What the dialog is showing: the layout chosen and the file it makes.
@MainActor
@Observable
final class PwSalaryFileState {
  var layout: JSONValue?
  var result: JSONValue?
  var remember = false
  var busy = false
  var failed: String?
}

/// The dialog's contents.
struct PwSalaryFileBody: View {
  let run: JSONValue
  let state: PwSalaryFileState
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let result = state.result {
        content(result)
      } else if let failed = state.failed {
        Text(failed).font(.web(14)).foregroundStyle(palette[.red(700)])
      } else {
        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
      }
    }
    .task { if state.result == nil { await PwSalaryFile.build(model, run: run, state: state, preset: nil) } }
  }

  @ViewBuilder
  private func content(_ result: JSONValue) -> some View {
    let layout = result["layout"] ?? .null
    let file = result["file"] ?? .null
    let columns = layout.list("columns").compactMap(\.string)
    let labels = Dictionary(
      result.list("columns").map { ($0.str("id"), $0.str("label")) }, uniquingKeysWith: { first, _ in first })
    Field(t("Layout")) {
      Select(
        selection: Binding(
          get: { layout.str("preset") },
          set: { picked in
            guard picked != "custom" else { return }
            Task { await PwSalaryFile.build(model, run: run, state: state, preset: picked) }
          }),
        options: result.list("presets").map { SelectOption($0.str("id"), t($0.str("label"))) }
          + [SelectOption("custom", t("Custom"))])
    }
    Field(t("Salary month as")) {
      Select(
        selection: Binding(
          get: { layout.str("periodFormat") },
          set: { picked in change { $0["periodFormat"] = .string(picked) } }),
        options: result.list("periods").map { SelectOption($0.str("id"), $0.str("label")) })
    }
    VStack(alignment: .leading, spacing: 8) {
      Text(t("Columns, in order")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
      VStack(spacing: 0) {
        ForEach(Array(columns.enumerated()), id: \.element) { index, column in
          HStack(spacing: 8) {
            Text("\(index + 1)").font(.web(14, tabular: true)).foregroundStyle(palette.slate(500)).frame(width: 20)
            Text(t(labels[column] ?? column)).font(.web(14)).foregroundStyle(palette.slate(800))
              .frame(maxWidth: .infinity, alignment: .leading)
            WebButton(icon: .arrowUp, label: t("Move up"), size: .iconSmall) { move(columns, index, by: -1) }
              .disabled(index == 0)
            WebButton(icon: .arrowDown, label: t("Move down"), size: .iconSmall) { move(columns, index, by: 1) }
              .disabled(index == columns.count - 1)
            WebButton(t("Remove"), variant: .ghost, size: .sm) {
              change { $0["columns"] = .array(columns.filter { $0 != column }.map { .string($0) }) }
            }
            .disabled(columns.count == 1)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 4)
          if index < columns.count - 1 { Rectangle().fill(palette.slate(100)).frame(height: 1) }
        }
      }
      .overlay(RoundedRectangle(cornerRadius: WebRadius.md).stroke(palette.slate(200), lineWidth: 1))
      let unused = result.list("columns").map { $0.str("id") }.filter { !columns.contains($0) }
      if !unused.isEmpty {
        FlowLayout(spacing: 8, lineSpacing: 8) {
          ForEach(unused, id: \.self) { column in
            WebButton("+ " + t(labels[column] ?? column), variant: .outline, size: .sm) {
              change { $0["columns"] = .array((columns + [column]).map { .string($0) }) }
            }
          }
        }
      }
      Switch(
        t("First row has the column names"),
        isOn: Binding(
          get: { layout["header"]?.bool == true },
          set: { on in change { $0["header"] = .bool(on) } }))
    }
    problems(file)
    summary(result, file: file)
    preview(file, header: layout["header"]?.bool == true)
    Switch(t("Use this layout next time"), isOn: Binding(get: { state.remember }, set: { state.remember = $0 }))
  }

  /// The layout changed by hand: it becomes the company's own ("custom").
  private func change(_ edit: (inout [String: JSONValue]) -> Void) {
    var fields = state.result?["layout"]?.object ?? [:]
    edit(&fields)
    fields["preset"] = "custom"
    let layout = JSONValue.object(fields)
    Task { await PwSalaryFile.build(model, run: run, state: state, layout: layout) }
  }

  private func move(_ columns: [String], _ index: Int, by: Int) {
    var moved = columns
    let column = moved.remove(at: index)
    moved.insert(column, at: index + by)
    change { $0["columns"] = .array(moved.map { .string($0) }) }
  }

  @ViewBuilder
  private func problems(_ file: JSONValue) -> some View {
    let format = model.one.format
    if !file.list("problems").isEmpty {
      alert(
        t("Add a valid IBAN or a salary card number for these employees first:"),
        file.list("problems").map { person in
          let iban = person.str("iban")
          return iban.isEmpty ? name(person) : "\(name(person)) \(iban)"
        }, danger: true)
    }
    if !file.list("leftOut").isEmpty {
      alert(
        t(
          "Not in this file: these employees are paid to an account or salary card number, which this layout has no column for. Add the “Account or salary card number” column if your bank takes it, or pay them another way:"
        ),
        file.list("leftOut").map { "\(name($0)) · \(format.money($0.num("amount")))" }, danger: false)
    }
    if !file.list("checks").isEmpty {
      alert(
        t("Check these salary card numbers: they don’t look right."),
        file.list("checks").map { "\(name($0)) \($0.str("accountNumber"))" }, danger: false)
    }
  }

  private func name(_ person: JSONValue) -> String {
    localName(person.str("nameEn"), person.text("nameAr"))
  }

  private func alert(_ title: String, _ lines: [String], danger: Bool) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.web(14, .medium))
      ForEach(lines, id: \.self) { line in Text("• " + line).font(.web(14)) }
    }
    .foregroundStyle(palette[danger ? .red(800) : .amber(900)])
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette[danger ? .red(50) : .amber(50)], in: RoundedRectangle(cornerRadius: WebRadius.md))
  }

  private func summary(_ result: JSONValue, file: JSONValue) -> some View {
    let format = model.one.format
    let precision = result.num("precision")
    let scale = pow(10, precision)
    let matches = PwSalaryFile.matches(result)
    return VStack(alignment: .leading, spacing: 4) {
      Text(
        t(
          "{count} transfers, total {amount}",
          ["count": "\(Int(file.num("count")))", "amount": format.money(file.num("totalMinor") / scale)])
      )
      .foregroundStyle(palette.slate(700))
      if !file.list("leftOut").isEmpty {
        Text(
          t(
            "{count} paid another way, total {amount}",
            [
              "count": "\(file.list("leftOut").count)", "amount": format.money(file.num("leftOutMinor") / scale),
            ])
        )
        .foregroundStyle(palette.slate(700))
      }
      if matches {
        Label(t("Matches the salaries payable in the books."), systemImage: "checkmark.circle")
          .foregroundStyle(palette[.emerald(700)])
      } else {
        Text(
          t(
            "Doesn’t match the salaries payable of {amount}.",
            ["amount": format.money(result.num("payable") / scale)])
        )
        .foregroundStyle(palette[.red(700)])
      }
    }
    .font(.web(14))
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.md))
  }

  /// The first three rows, as the bank will read them.
  @ViewBuilder
  private func preview(_ file: JSONValue, header: Bool) -> some View {
    let rows = file.list("rows").prefix(3).map { $0.array?.compactMap(\.string) ?? [] }
    if !rows.isEmpty {
      ScrollView(.horizontal) {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
          if header {
            GridRow {
              ForEach(Array(file.list("headers").compactMap(\.string).enumerated()), id: \.offset) { _, cell in
                Text(cell).font(.web(12, .medium)).foregroundStyle(palette.slate(500))
              }
            }
          }
          ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            GridRow {
              ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                Text(cell).font(.system(size: 12, design: .monospaced)).foregroundStyle(palette.slate(700))
              }
            }
          }
        }
        .padding(8)
      }
      .environment(\.layoutDirection, .leftToRight)
      .overlay(RoundedRectangle(cornerRadius: WebRadius.md).stroke(palette.slate(200), lineWidth: 1))
    }
  }
}

@MainActor
enum PwSalaryFile {
  /// The company's payroll settings, with the defaults (`PayrollSettings`).
  static func settings(_ model: AppModel) -> JSONValue {
    model.one.peek { ctx in PwSettings.payroll(ctx) } ?? .object([:])
  }

  /// The file for the layout given (or the preset picked, or the saved one).
  static func build(
    _ model: AppModel, run: JSONValue, state: PwSalaryFileState, preset: String? = nil, layout: JSONValue? = nil
  ) async {
    do {
      state.result = try await PDFRenderer.shared.salaryFile(
        run: run, settings: settings(model), layout: layout ?? state.result?["layout"], preset: preset,
        currency: model.one.format.currency, reference: t("Salaries {period}", ["period": run.str("period")]))
      state.failed = nil
    } catch {
      state.failed = DcWrite.message(error)
    }
  }

  /// It adds up to the salaries payable (with those paid another way).
  static func matches(_ result: JSONValue) -> Bool {
    let file = result["file"] ?? .null
    return file.num("totalMinor") + file.num("leftOutMinor") == result.num("payable")
  }

  /// Ready to download: no problems, it adds up, and someone is paid.
  static func ready(_ result: JSONValue?) -> Bool {
    guard let result, let file = result["file"] else { return false }
    return file.list("problems").isEmpty && matches(result) && file.num("count") > 0
  }

  /// "Download file": the CSV as the web writes it, shared; the layout kept when asked.
  static func save(_ model: AppModel, run: JSONValue, state: PwSalaryFileState) async -> Bool {
    guard let result = state.result, let file = result["file"] else { return false }
    let headers = file.list("headers").compactMap(\.string)
    let raw = file.list("rows").map { row in (row.array ?? []).map { $0.string ?? "" } }
    let rows = raw.map { $0.map(CsvValue.text) }
    let header = result["layout"]?["header"]?.bool == true
    let name = "salaries-\(run.str("period")).csv"
    // `downloadCsv(name, headers, rows)`; without the column names, the first row stands in their place.
    let export =
      header
      ? CsvExport(name: name, headers: headers, rows: rows)
      : CsvExport(name: name, headers: raw.first ?? [], rows: Array(rows.dropFirst()))
    if state.remember, let layout = result["layout"] {
      state.busy = true
      defer { state.busy = false }
      let saved = await PwSave.run(model) { ctx in
        var fields = PwSettings.payroll(ctx).object ?? [:]
        fields["salaryFile"] = layout
        return try PwSettings.savePayrollSettings(ctx, .object(fields), text: PwText.app)
      }
      if saved == nil { return false }
    }
    CsvExport.share(export)
    model.toast = Toast(kind: .success, message: t("Salary file downloaded"))
    return true
  }
}
