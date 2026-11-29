import Foundation
import Testing

@testable import MahamKit

/// Count sheets read back as the web reads them (src/lib/inventory/count.ts); the answers are the web's own.
struct IwCountSheetTests {
  static let cases = try! JSONValue.parse(Data(#"{"items":[{"id":"p1","sku":"A-100","name":"Blue pens","nameAr":"أقلام زرقاء","unit":"box"},{"id":"p2","sku":"","name":"Glue","unit":"pc"},{"id":"p3","sku":"B-7","name":"Toner","nameAr":"","unit":"pc"},{"id":"p4","sku":"C 9","name":"Stapler","nameAr":"دباسة","unit":"pc"}],"out":[{"rows":[["SKU","Item","Unit","On record","Counted"],["A-100","Blue pens","box","5","7"],["","Glue","pc","3",""],["b-7","x","pc","1","1,250.5"],["","دباسة","pc","0","٣"]],"counted":[["p1",7],["p3",1250.5],["p4",3]],"unmatched":[],"invalid":[]},{"rows":[["SKU","Item","Counted"],["Z-1","Nothing","2"],["A-100","Blue pens","abc"],["","",""],["A-100"],["","glue ","0x10"],["","Toner","1e3"],["A-100","Blue pens","9"]],"counted":[["p2",16],["p3",1000],["p1",9]],"unmatched":["Nothing"],"invalid":["Blue pens"]},{"rows":[["a","b"],["C 9","Stapler","4"],["","Blue pens"," 2 "]],"counted":[["p4",4],["p1",2]],"unmatched":[],"invalid":[]},{"rows":[["SKU","Item","Counted"],["","Glue","Infinity"],["","Glue","-3"],["","Toner",".5"],["","Toner","5."],["","Glue","1_0"],["","Glue","+4"]],"counted":[["p2",4],["p3",5]],"unmatched":[],"invalid":["Glue","Glue"]},{"rows":[],"counted":[],"unmatched":[],"invalid":[]},{"rows":[["only one"]],"counted":[],"unmatched":[],"invalid":[]}]}"#.utf8))

  @Test func readsAsTheWeb() {
    let items = (Self.cases["items"]?.array ?? []).map {
      IwCountSheet.Item(
        id: $0["id"]?.string ?? "", sku: $0["sku"]?.string ?? "", name: $0["name"]?.string ?? "",
        nameAr: $0["nameAr"]?.string)
    }
    for sheet in Self.cases["out"]?.array ?? [] {
      let rows = (sheet["rows"]?.array ?? []).map { ($0.array ?? []).map { $0.string ?? "" } }
      let got = IwCountSheet.read(rows, items: items)
      let counted = (sheet["counted"]?.array ?? []).map { ($0[0]?.string ?? "", $0[1]?.double ?? .nan) }
      #expect(got.counted.map(\.id) == counted.map(\.0), "\(rows)")
      #expect(got.counted.map(\.quantity) == counted.map(\.1), "\(rows)")
      #expect(got.unmatched == (sheet["unmatched"]?.array ?? []).map { $0.string ?? "" }, "\(rows)")
      #expect(got.invalid == (sheet["invalid"]?.array ?? []).map { $0.string ?? "" }, "\(rows)")
    }
  }
}
