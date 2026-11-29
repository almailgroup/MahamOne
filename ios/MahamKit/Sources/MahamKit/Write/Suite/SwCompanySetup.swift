import Foundation

/// "Add company" (src/db/records.ts `setupCompany`, src/db/chart-setup.ts
/// `chartAccounts`): a new company with its starter tax rates, the chart of
/// accounts of its country and the first line of its log. The web creates it
/// on the device and then uploads every record to the cloud (`startUpload`);
/// the app does the same.
public enum SwCompanySetup {
  /// `setupCompany(partial, taxRates)`. `setup` is what the setup page
  /// collects (name, address, currency, region, Kuwait profile, branding,
  /// defaults, `taxesEnabled`); `taxes` the starter rates (`name`, `rate`).
  /// The context's `companyId` must be the new company's id (`id`, or the
  /// context's next id when nil). A company not in the cloud yet: its log
  /// line names nobody, as on the web (the context has no `userId`).
  @discardableResult
  public static func setupCompany(_ ctx: WriteContext, setup: JSONValue, taxes: [JSONValue], id: String? = nil)
    -> JSONValue
  {
    var rest = WebJS.spread(setup)
    let branding = rest.removeValue(forKey: "branding")
    let defaults = rest.removeValue(forKey: "defaults")
    let kuwait = rest.removeValue(forKey: "kuwait")
    rest["id"] = .string(id ?? ctx.newId())
    var created = Defaults.createCompany(rest, now: ctx.now)

    // `{ ...kuwaitProfile(created), ...given }`: what was given over the defaults.
    var profile = WebJS.spread(KuwaitRules.kuwaitProfile(created))
    for (key, value) in WebJS.spread(kuwait) { profile[key] = value }
    created.set("kuwait", .object(profile))

    // The company type and the description of the legal form, tidied as Settings saves them.
    var company = SwCompany.withTidyProfile(created, known: [])
    let name = SwText.trim(company["name"]?.string)
    company.set("name", .string(name))
    if case .some(.string(let arabic)) = company["nameAr"] {
      company.set("nameAr", .string(SwText.trim(arabic)))
    }
    var brand = WebJS.spread(company["branding"])
    for (key, value) in WebJS.spread(branding) { brand[key] = value }
    company.set("branding", .object(brand))

    let country = company["address"]?["country"]?.string ?? ""
    let template = AwBooks.chartTemplateFor(country)
    company.set(
      "accounting",
      .object([
        "template": .string(template),
        "fiscalYearEnd": .object(["month": .number(12), "day": .number(31)]),
        "lockDate": .null,
      ]))

    let companyId = company["id"]?.string ?? ctx.companyId
    let rates: [JSONValue] = taxes.filter { !SwText.trim($0["name"]?.string).isEmpty }.map { tax in
      Defaults.createTaxRate(
        companyId: companyId,
        [
          "id": .string(ctx.newId()),
          "name": .string(SwText.trim(tax["name"]?.string)),
          "rate": tax["rate"] ?? .number(0),
          "kind": .string(DcCalc.taxKind(tax)),
        ], now: ctx.now)
    }
    // `partial.taxesEnabled ?? rates.length > 0`.
    let charges: Bool
    if let given = WebJS.present(setup["taxesEnabled"]) {
      charges = WebJS.truthy(given)
    } else {
      charges = !rates.isEmpty
    }
    company.set("taxesEnabled", .bool(charges))
    var settings = WebJS.spread(company["defaults"])
    for (key, value) in WebJS.spread(defaults) { settings[key] = value }
    settings["defaultTaxRateIds"] = .array(rates.prefix(1).compactMap { $0["id"] })
    if !charges {
      settings["lineTaxes"] = .bool(false)
      settings["documentTaxes"] = .bool(false)
    }
    company.set("defaults", .object(settings))

    ctx.put("companies", company)
    for rate in rates { ctx.put("taxRates", rate) }
    for account in chartAccounts(ctx, companyId: companyId, template: template) { ctx.put("accounts", account) }
    let nameAr = company["nameAr"]?.string
    ctx.logActivity(
      entity: "company", entityId: companyId, action: "created",
      message: ActivityMessage("Company {name} created", vars: ["name": name], arabic: ["name": nameAr]))
    return company
  }

  /// `chartAccounts(companyId, template)`: the template's accounts, ready to store.
  public static func chartAccounts(_ ctx: WriteContext, companyId: String, template: String) -> [JSONValue] {
    let accounts = SwChartTemplates.all[template]?["accounts"]?.array ?? []
    let stamp = JSONValue.string(ctx.stamp)
    return accounts.map { account in
      var fields: [String: JSONValue] = [
        "id": .string(ctx.newId()),
        "companyId": .string(companyId),
        "code": account["code"] ?? "",
        "name": account["name"] ?? "",
        "type": account["type"] ?? "",
        "description": "",
        "role": account["role"] ?? .null,
        "bank": .null,
        "archived": false,
        "createdAt": stamp,
        "updatedAt": stamp,
      ]
      if WebJS.truthy(account["nameAr"]) { fields["nameAr"] = account["nameAr"] }
      return .object(fields)
    }
  }
}
