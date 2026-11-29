import MahamKit
import SwiftUI

// Settings → Accounting (src/pages/settings/accounting.tsx), the rest: the
// Books dashboard's layout for everyone, the year-end levy rates, and VAT
// returns. Saved with the company, as the web's page saves it.

/// `Books dashboard`: the overview layout, chosen by owners and admins.
struct SwBooksDashboardCard: View {
  @Binding var draft: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let role = SuRole(model).role
    // `canChooseDashboardLayout`.
    let locked = !(role == nil || role == .owner || role == .admin)
    SwSettingsCard(
      t("Books dashboard"), description: t("How the dashboard of Maham Books is laid out for everyone in this company.")
    ) {
      Switch(
        t("Overview layout"),
        description: t(
          "Adds receivables next to payables, cash flow, income and expense, top expenses, bank and card accounts and a watchlist above today’s cards. Each person picks the period, the accounts they watch and the cards they hide."
        ),
        isOn: Binding(get: { draft["dashboard"]?["layout"]?.string == "overview" }, set: { setLayout($0) })
      )
      .disabled(locked)
      if locked {
        Text(t("Owners and admins choose the dashboard layout.")).font(.web(14)).foregroundStyle(palette.slate(500))
      }
    }
  }

  /// `withDashboardLayout(company, layout)`: classic leaves the setting out, as before.
  private func setLayout(_ overview: Bool) {
    var dashboard = draft["dashboard"]?.object ?? [:]
    dashboard["layout"] = nil
    if overview { dashboard["layout"] = .string("overview") }
    draft.set("dashboard", dashboard.isEmpty ? nil : .object(dashboard))
  }
}

/// `Year-end close`: the statutory reserve, KFAS, Zakat, NLST and income tax rates.
struct SwLevyRatesCard: View {
  let settings: [String: JSONValue]
  let set: ([String: JSONValue]) -> Void
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  /// `DEFAULT_LEVY_RATES`.
  static let defaults: [(key: String, value: Double)] = [
    ("statutoryReserve", 10), ("statutoryReserveCap", 50), ("kfas", 1), ("zakat", 1), ("nlst", 2.5),
    ("incomeTax", 15),
  ]

  /// `LEVY_FIELDS`.
  private static let fields: [(key: String, label: String, hint: String)] = [
    ("statutoryReserve", "Statutory reserve", "Share of the profit moved to the reserve each year (not for sole traders)."),
    (
      "statutoryReserveCap", "Reserve limit (share of capital)",
      "Transfers stop once the reserve reaches this share of the paid-up capital."
    ),
    ("kfas", "KFAS", "Shareholding companies."),
    ("zakat", "Zakat", "Shareholding companies."),
    ("nlst", "NLST", "Listed shareholding companies."),
    ("incomeTax", "Income tax", "On the foreign-owned share of the profit."),
  ]

  /// `levyRates(settings)`: the company's, with the legal defaults for anything not set.
  private var rates: [String: Double] {
    var out: [String: Double] = [:]
    for item in Self.defaults { out[item.key] = settings["levies"]?[item.key]?.double ?? item.value }
    return out
  }

  var body: some View {
    let rates = self.rates
    let custom = Self.defaults.contains { rates[$0.key] != $0.value }
    SwSettingsCard(
      t("Year-end close"),
      description: t(
        "At the end of each financial year: the statutory reserve, KFAS, Zakat, NLST and income tax on foreign-owned profits."
      )
    ) {
      WebButton(t("Close a year"), icon: .calendarCheck, variant: .outline, size: .sm) { router.push(.yearEnd) }
      ForEach(Self.fields, id: \.key) { field in
        Field("\(t(field.label)) (%)", hint: t(field.hint)) {
          SwNumberField(
            value: Binding(
              get: { rates[field.key] ?? 0 },
              set: { value in
                var next = rates
                next[field.key] = max(0, value)
                set(["levies": .object(next.mapValues { .number($0) })])
              }),
            blankZero: false)
        }
      }
      HStack(alignment: .top, spacing: 8) {
        IconView(.info, size: 16).foregroundStyle(palette.slate(400))
        Text(
          t(
            "The rates follow Kuwaiti law as of 2026. Check them with your auditor; change them only if the law or your auditor says so."
          )
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(600))
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.slate(50), in: RoundedRectangle(cornerRadius: 8))
      if custom {
        WebButton(t("Use the legal rates"), variant: .outline, size: .sm) {
          set(["levies": .object(Dictionary(uniqueKeysWithValues: Self.defaults.map { ($0.key, JSONValue.number($0.value)) }))])
        }
      }
    }
  }
}

/// `VAT returns`: registered or not, the return's format, how often, the quarters and the emirate.
struct SwVatSettingsCard: View {
  let draft: JSONValue
  let settings: [String: JSONValue]
  let set: ([String: JSONValue]) -> Void
  @Environment(ShellRouter.self) private var router

  /// `VAT_FORMATS`.
  private static let formats: [(String, String)] = [
    ("uk", "United Kingdom (VAT return, boxes 1–9)"), ("ae", "United Arab Emirates (VAT 201)"),
    ("generic", "Summary (any country)"),
  ]
  /// `STAGGERS`.
  private static let staggers: [(Int, String)] = [
    (1, "March, June, September and December"), (2, "April, July, October and January"),
    (3, "May, August, November and February"),
  ]
  /// `EMIRATES`: code, name, and how an address names it.
  private static let emirates: [(code: String, name: String, match: String)] = [
    ("AZ", "Abu Dhabi", "abu\\s*dhabi|al\\s*ain"), ("DU", "Dubai", "dubai"), ("SH", "Sharjah", "sharjah"),
    ("AJ", "Ajman", "ajman"), ("UQ", "Umm Al Quwain", "umm\\s*al\\s*quwain"),
    ("RK", "Ras Al Khaimah", "ras\\s*al\\s*khaimah"), ("FU", "Fujairah", "fujairah"),
  ]

  /// `vatSettings(company)`: the saved ones, or what the company's country suggests.
  private var vat: [String: JSONValue] {
    if let saved = settings["vat"]?.object { return saved }
    let country = (draft["address"]?["country"]?.string ?? "").uppercased()
    let format = country == "GB" || country == "IM" ? "uk" : country == "AE" ? "ae" : "generic"
    let text = "\(draft["address"]?["state"]?.string ?? "") \(draft["address"]?["city"]?.string ?? "")"
    let emirate = Self.emirates.first { text.range(of: $0.match, options: [.regularExpression, .caseInsensitive]) != nil }
    return [
      // Kuwait has no VAT: a tax card or CR number doesn't make a company VAT-registered.
      "registered": .bool(country != "KW" && !(draft["taxId"]?.string ?? "").trimmingCharacters(in: .whitespaces).isEmpty),
      "format": .string(format), "frequency": .string("quarterly"), "startMonth": .number(1),
      "emirate": country == "AE" ? .string(emirate?.code ?? "DU") : .null,
    ]
  }

  private func setVat(_ patch: [String: JSONValue]) {
    var next = vat
    for (key, value) in patch { next[key] = value }
    set(["vat": .object(next)])
  }

  var body: some View {
    let vat = self.vat
    let registered = vat["registered"]?.bool == true
    SwSettingsCard(
      t("VAT returns"),
      description: t("Maham Books works out each return from your books. You then submit the figures to the tax office.")
    ) {
      if registered {
        WebButton(t("Open VAT returns"), variant: .ghost, size: .sm) { router.push(.vat) }
      }
      Switch(
        t("Registered for VAT"), description: t("Shows VAT returns for this company. Kuwait has no VAT."),
        isOn: Binding(get: { registered }, set: { setVat(["registered": .bool($0)]) }))
      if registered {
        Field(t("Return")) {
          Select(
            selection: Binding(get: { vat["format"]?.string ?? "generic" }, set: { setVat(["format": .string($0)]) }),
            options: Self.formats.map { SelectOption($0.0, t($0.1)) })
        }
        Field(t("You file")) {
          Select(
            selection: Binding(
              get: { vat["frequency"]?.string ?? "quarterly" }, set: { setVat(["frequency": .string($0)]) }),
            options: [SelectOption("quarterly", t("Every quarter")), SelectOption("monthly", t("Every month"))])
        }
        if (vat["frequency"]?.string ?? "quarterly") == "quarterly" {
          Field(t("Your quarters end in"), hint: t("As shown on your VAT registration.")) {
            Select(
              selection: Binding(
                get: { ((vat["startMonth"]?.int ?? 1) - 1) % 3 + 1 },
                set: { setVat(["startMonth": .number(Double($0))]) }),
              options: Self.staggers.map { SelectOption($0.0, t($0.1)) })
          }
        }
        if vat["format"]?.string == "ae" {
          Field(t("Emirate"), hint: t("Where the business is established.")) {
            Select(
              selection: Binding(get: { vat["emirate"]?.string ?? "DU" }, set: { setVat(["emirate": .string($0)]) }),
              options: Self.emirates.map { SelectOption($0.code, t($0.name)) })
          }
        }
      }
    }
  }
}
