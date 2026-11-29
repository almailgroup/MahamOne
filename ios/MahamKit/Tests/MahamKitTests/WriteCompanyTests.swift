import Foundation
import Testing

@testable import MahamKit

/// "Add company" (`SwCompanySetup`) against the web's own outputs
/// (Fixtures/writes-company.json, written by
/// ios/scripts/web-fixtures/writes-company.gen.ts): the company, its tax
/// rates, its chart of accounts and its log line, as the web saves them.
@Suite("Company setup: saved as the web saves it")
struct WriteCompanyTests {
  @Test func everyScenarioMatchesTheWeb() throws {
    let scenarios = try WriteParity.scenarios("company")
    #expect(!scenarios.isEmpty)
    for scenario in scenarios {
      // The new company's id is the web's first id of the action.
      let id = WriteScenario.fixedId(scenario.idStart + 1)
      let context = scenario.context(companyId: id)
      SwCompanySetup.setupCompany(
        context, setup: scenario.input["setup"] ?? .null, taxes: scenario.input["taxes"]?.array ?? [])
      WriteParity.assertMatches(scenario.applying(context.changes), scenario.after, scenario: scenario.name)
    }
  }

  @Test func everyCountryHasAChart() {
    for template in ["kw", "generic", "uk", "ae"] {
      #expect((SwChartTemplates.all[template]?["accounts"]?.array ?? []).count > 40, "\(template)")
    }
    #expect(AwBooks.chartTemplateFor("") == "kw")
    #expect(AwBooks.chartTemplateFor("US") == "generic")
  }
}
