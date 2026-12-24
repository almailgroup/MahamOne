import MahamKit
import SwiftUI

// The costing page's settings saved natively, as the web's costing list
// saves them (`saveCostingSettings`): the overhead and margin of new
// costings, and the rate card — filled from the current salaries, changed
// job title by job title, and saved.

/// "Overhead and margin": used by new costings; each costing can change them.
struct PwCostingDefaultsCard: View {
  let settings: PeCostingSettings
  @Environment(AppModel.self) private var model
  @State private var overhead: Double?
  @State private var margin: Double?
  @State private var busy = false

  var body: some View {
    let changed = overhead != nil || margin != nil
    Card {
      CardHeader(t("Overhead and margin"), description: t("Used by new costings. Each costing can change them.")) {
        if changed {
          WebButton(t("Save changes"), size: .sm, loading: busy) { Task { await save() } }
        }
      }
      CardBody {
        VStack(alignment: .leading, spacing: 12) {
          Field(t("Overhead (%)"), hint: t("Added to the cost of each post.")) {
            PwNumberField(
              value: Binding(get: { overhead ?? settings.overheadPercent }, set: { overhead = max(0, $0) }))
          }
          Field(t("Margin (% of the sell price)"), hint: t("At most {max}%.", ["max": "90"])) {
            PwNumberField(value: Binding(get: { margin ?? settings.marginPercent }, set: { margin = max(0, $0) }))
          }
          PeHint(PeCosting.marginExplained(margin ?? settings.marginPercent))
        }
      }
    }
  }

  private func save() async {
    busy = true
    defer { busy = false }
    let next = (overhead ?? settings.overheadPercent, margin ?? settings.marginPercent)
    let link = model.one.pwLink
    guard
      await PwSave.run(model, success: t("Saved"), { ctx in
        try PwCosting.saveSettings(ctx, overheadPercent: next.0, marginPercent: next.1, rates: nil, link: link)
      }) != nil
    else { return }
    overhead = nil
    margin = nil
  }
}

/// "Rate card": the pay of each job title that posts are priced from,
/// pre-filled from the current salaries until it is saved.
struct PwRateCardEditor: View {
  let settings: PeCostingSettings
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var draft: [PwDraft]?
  @State private var busy = false
  @State private var confirmingFill = false

  var body: some View {
    let one = model.one
    let fromSalaries = settings.rates == nil
    let rates = draft ?? (settings.rates ?? PeCosting.averageRates(one.peEmployees, one.pePrecision)).map(Self.json)
    Card {
      CardHeader(
        t("Rate card"),
        description: t(
          "The pay of each job title that posts are priced from, per person a month. Costings copy it into their posts, where it can be changed."
        )
      ) {
        if draft != nil || fromSalaries {
          WebButton(t("Save rate card"), size: .sm, loading: busy) { Task { await save(rates) } }.fixedSize()
        }
      }
      if fromSalaries && draft == nil {
        PeNote(
          t(
            "Worked out on this device from the current salaries: the average of each job title. An average of one person is their salary. Save it to keep it, or change it first."
          ), tone: .slate
        )
        .padding(.horizontal, 16)
        .padding(.top, 12)
      }
      if rates.isEmpty {
        WebEmptyState(
          icon: .calculator, title: t("No job titles yet"),
          description: t("Add the job titles you price, or add employees with their job titles."))
      } else {
        VStack(spacing: 12) {
          ForEach(rates.indices, id: \.self) { index in
            PwRateRow(rate: row(index, rates), onRemove: { remove(index, rates) })
          }
        }
        .padding(16)
      }
      Divider().overlay(palette.slate(100))
      // Under one another where a line is too short for both.
      FlowLayout(spacing: 8, lineSpacing: 8) {
        WebButton(t("Add a job title"), icon: .plus, variant: .ghost, size: .sm) {
          draft =
            rates + [
              PwDraft(
                .object([
                  "id": .string(shortId()), "jobTitle": "", "category": "expat", "basic": .number(0),
                  "allowances": .number(0),
                ]))
            ]
        }
        WebButton(t("Fill from salaries"), icon: .refreshCw, variant: .ghost, size: .sm) { confirmingFill = true }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(12)
    }
    .pwConfirm(
      $confirmingFill, title: t("Fill the rate card from the current salaries?"),
      description: t(
        "Each job title gets the average basic salary and allowances of the employees who have it now. The rate card is saved only when you save it."
      ), confirmLabel: t("Fill from salaries")
    ) {
      draft = PeCosting.averageRates(one.peEmployees, one.pePrecision).map(Self.json)
    }
  }

  private func row(_ index: Int, _ rates: [PwDraft]) -> Binding<PwDraft> {
    Binding<PwDraft>(
      get: { (draft ?? rates).indices.contains(index) ? (draft ?? rates)[index] : PwDraft(nil) },
      set: { value in
        var list = draft ?? rates
        guard list.indices.contains(index) else { return }
        list[index] = value
        draft = list
      })
  }

  private func remove(_ index: Int, _ rates: [PwDraft]) {
    var list = draft ?? rates
    guard list.indices.contains(index) else { return }
    list.remove(at: index)
    draft = list
  }

  private func save(_ rates: [PwDraft]) async {
    busy = true
    defer { busy = false }
    let settings = self.settings
    let link = model.one.pwLink
    let list = rates.map(\.json)
    guard
      await PwSave.run(model, success: t("Rate card saved"), { ctx in
        try PwCosting.saveSettings(
          ctx, overheadPercent: settings.overheadPercent, marginPercent: settings.marginPercent, rates: list,
          link: link)
      }) != nil
    else { return }
    draft = nil
  }

  /// A rate as the web keeps it (`CostingRate`).
  static func json(_ rate: PeCostingRate) -> PwDraft {
    var fields: [String: JSONValue] = [
      "id": .string(rate.id), "jobTitle": .string(rate.jobTitle), "category": .string(rate.category),
      "basic": .number(rate.basic), "allowances": .number(rate.allowances),
    ]
    if let arabic = rate.jobTitleAr { fields["jobTitleAr"] = .string(arabic) }
    if !rate.nationality.isEmpty { fields["nationality"] = .string(rate.nationality) }
    if let eos = rate.eosAllowances { fields["eosAllowances"] = .number(eos) }
    if rate.otherCosts != 0 { fields["otherCosts"] = .number(rate.otherCosts) }
    if let count = rate.count { fields["count"] = .number(Double(count)) }
    return PwDraft(.object(fields))
  }
}

/// One job title of the rate card.
private struct PwRateRow: View {
  @Binding var rate: PwDraft
  let onRemove: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 8) {
        Field(t("Job title")) { TextInput(text: $rate.text("jobTitle")) }
        Field(t("Arabic job title")) {
          TextInput(text: $rate.text("jobTitleAr")).environment(\.layoutDirection, .rightToLeft)
        }
      }
      Field(t("Category")) {
        Select(
          selection: Binding(
            get: { rate.text("category").isEmpty ? "expat" : rate.text("category") },
            set: { rate.fields["category"] = .string($0) }),
          options: ["expat", "kuwaiti", "gcc"].map { SelectOption($0, PeCosting.categoryLabel($0)) })
      }
      HStack(alignment: .top, spacing: 8) {
        Field(t("Basic salary")) { PwNumberField(value: $rate.number("basic")) }
        Field(t("Allowances")) { PwNumberField(value: $rate.number("allowances")) }
      }
      HStack(alignment: .top, spacing: 8) {
        Field(t("Allowances for indemnity")) {
          PwNumberField(
            value: Binding(
              get: { rate.fields["eosAllowances"]?.double ?? rate.number("allowances") },
              set: { rate.fields["eosAllowances"] = .number($0) }))
        }
        Field(t("Other costs")) { PwNumberField(value: $rate.number("otherCosts")) }
      }
      HStack {
        Text(t("Employees") + ": " + (rate.fields["count"]?.double.map { model.one.format.count(Int($0)) } ?? "—"))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
        Spacer(minLength: 0)
        WebButton(icon: .trash2, label: t("Remove"), variant: .ghost, size: .iconSmall, action: onRemove)
      }
    }
    .padding(12)
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.slate(200), lineWidth: 1))
  }
}
