import Foundation
import Testing

@testable import MahamKit

/// Item codes given from a block taken on the server (`nextItemCodes` with
/// a reserved counter), against the web's own answers in WebFixtures.
@Suite("Item codes: from the server's block as on the web")
struct ItemCodesTests {
  @Test func codesFollowTheReservedBlock() {
    let cases = WebFixtures["nextItemCodes"].array ?? []
    #expect(!cases.isEmpty)
    for item in cases {
      let company: JSONValue = ["numbering": ["product": item[0] ?? .null]]
      var taken = Set((item[1]?.array ?? []).compactMap(\.string).map { $0.lowercased() })
      let reserved = item[3].flatMap { value -> ReservedCounter? in
        guard let counter = value["counter"]?.int else { return nil }
        return ReservedCounter(counter: counter, period: value["period"]?.string ?? "")
      }
      let made = InventoryWrites.nextItemCodes(
        company, taken: &taken, count: item[2]?.int ?? 0, today: "2026-11-29", reserved: reserved)
      let expected = item[4] ?? .null
      #expect(made.codes == (expected["codes"]?.array ?? []).compactMap(\.string), "\(item)")
      #expect(made.rule.raw.sameData(expected["rule"] ?? .null), "\(item)")
    }
  }
}
