import Foundation
import Testing

@testable import MahamKit

/// Files matched to employees as the web matches them (src/lib/hr/document-match.ts);
/// the answers below are the web's own, for invented employees.
struct PwDocumentMatchTests {
  static let cases = try! JSONValue.parse(Data(#"{"files":[{"name":"Made-up Person One 424.pdf","size":1000,"type":""},{"name":"Ali_0424.pdf","size":1001,"type":"application/pdf"},{"name":"Ali 424 (2).pdf","size":1002,"type":"application/pdf"},{"name":"EMP425 passport.pdf","size":1003,"type":""},{"name":"Residency 2026-03-15.pdf","size":1004,"type":"application/pdf"},{"name":"Ali Sample.jpg","size":1005,"type":""},{"name":"ali   sample - Copy.JPG","size":1006,"type":""},{"name":"علي تجربة.png","size":1007,"type":""},{"name":"فاطمه مثال.jpeg","size":1008,"type":""},{"name":"Same Name.pdf","size":1009,"type":""},{"name":"Nobody.pdf","size":1010,"type":"application/pdf"},{"name":"scan 999.pdf","size":1011,"type":"application/pdf"},{"name":"scan 428.pdf","size":1012,"type":""},{"name":"Visa 15-03-2026 425.pdf","size":1013,"type":"application/pdf"},{"name":"Visa 425 15.03.26.pdf","size":1014,"type":"application/pdf"},{"name":"id 20260315.pdf","size":1015,"type":""},{"name":"425 15032026.pdf","size":1016,"type":"application/pdf"},{"name":"contract 03-2026.pdf","size":1017,"type":"application/pdf"},{"name":"contract 2026_03 426.pdf","size":1018,"type":""},{"name":"photo ٤٢٤.jpg","size":1019,"type":""},{"name":"notes.txt","size":1020,"type":"text/plain"},{"name":"Seven Person copy copy.heic","size":1021,"type":""},{"name":"shot 7.webp","size":1022,"type":""},{"name":"doc 0.pdf","size":1023,"type":"application/pdf"},{"name":"doc 000.pdf","size":1024,"type":""},{"name":"a1b2.pdf","size":1025,"type":"application/pdf"},{"name":"x 12 34.pdf","size":1026,"type":"application/pdf"},{"name":"Made-Up  PERSON one.pdf","size":1027,"type":""},{"name":"شخص  أول.pdf","size":1028,"type":"application/pdf"},{"name":"file.PDF","size":1029,"type":"application/pdf"},{"name":"img.TIFF","size":1030,"type":""},{"name":"noext","size":1031,"type":""},{"name":"big 424.pdf","size":11534336,"type":"application/pdf"},{"name":"Ali Sample (3) - copy.png","size":1033,"type":""},{"name":"payslip 2026-03 425.pdf","size":1034,"type":"application/pdf"},{"name":"2026-03-15 425.pdf","size":1035,"type":"application/pdf"},{"name":"name_-_ 425 _ .pdf","size":1036,"type":""},{"name":"إقامة 426.pdf","size":1037,"type":"application/pdf"}],"employees":[{"id":"e1","number":"000424","name":"Made-up Person One","nameAr":"شخص أول"},{"id":"e2","number":"0425","name":"Ali Sample","nameAr":"علي تجربة"},{"id":"e3","number":"0426","name":"Same Name"},{"id":"e4","number":"0427","name":"Same Name"},{"id":"e5","number":"000428","name":"Fatimah Example","nameAr":"فاطمة مثال"},{"id":"e6","number":"428","name":"Other Person"},{"id":"e7","number":"EMP-0007","name":"Seven Person"}],"match":[{"file":"Made-up Person One 424.pdf","status":"matched","employeeId":"e1","number":"424"},{"file":"Ali_0424.pdf","status":"matched","employeeId":"e1","number":"0424"},{"file":"Ali 424 (2).pdf","status":"matched","employeeId":"e1","number":"424"},{"file":"EMP425 passport.pdf","status":"matched","employeeId":"e2","number":"425"},{"file":"Residency 2026-03-15.pdf","status":"unmatched","reason":"none","number":null},{"file":"Ali Sample.jpg","status":"matched","employeeId":"e2","number":null},{"file":"ali   sample - Copy.JPG","status":"matched","employeeId":"e2","number":null},{"file":"علي تجربة.png","status":"matched","employeeId":"e2","number":null},{"file":"فاطمه مثال.jpeg","status":"matched","employeeId":"e5","number":null},{"file":"Same Name.pdf","status":"unmatched","reason":"several","number":null},{"file":"Nobody.pdf","status":"unmatched","reason":"none","number":null},{"file":"scan 999.pdf","status":"unmatched","reason":"unknown","number":"999"},{"file":"scan 428.pdf","status":"unmatched","reason":"several","number":"428"},{"file":"Visa 15-03-2026 425.pdf","status":"matched","employeeId":"e2","number":"425"},{"file":"Visa 425 15.03.26.pdf","status":"matched","employeeId":"e2","number":"425"},{"file":"id 20260315.pdf","status":"unmatched","reason":"none","number":null},{"file":"425 15032026.pdf","status":"matched","employeeId":"e2","number":"425"},{"file":"contract 03-2026.pdf","status":"unmatched","reason":"none","number":null},{"file":"contract 2026_03 426.pdf","status":"matched","employeeId":"e3","number":"426"},{"file":"photo ٤٢٤.jpg","status":"matched","employeeId":"e1","number":"424"},{"file":"notes.txt","status":"refused","reason":"type"},{"file":"Seven Person copy copy.heic","status":"matched","employeeId":"e7","number":null},{"file":"shot 7.webp","status":"matched","employeeId":"e7","number":"7"},{"file":"doc 0.pdf","status":"unmatched","reason":"unknown","number":"0"},{"file":"doc 000.pdf","status":"unmatched","reason":"unknown","number":"000"},{"file":"a1b2.pdf","status":"unmatched","reason":"none","number":null},{"file":"x 12 34.pdf","status":"unmatched","reason":"unknown","number":"34"},{"file":"Made-Up  PERSON one.pdf","status":"matched","employeeId":"e1","number":null},{"file":"شخص  أول.pdf","status":"matched","employeeId":"e1","number":null},{"file":"file.PDF","status":"unmatched","reason":"none","number":null},{"file":"img.TIFF","status":"unmatched","reason":"none","number":null},{"file":"noext","status":"refused","reason":"type"},{"file":"big 424.pdf","status":"refused","reason":"size"},{"file":"Ali Sample (3) - copy.png","status":"matched","employeeId":"e2","number":null},{"file":"payslip 2026-03 425.pdf","status":"matched","employeeId":"e2","number":"425"},{"file":"2026-03-15 425.pdf","status":"matched","employeeId":"e2","number":"425"},{"file":"name_-_ 425 _ .pdf","status":"matched","employeeId":"e2","number":"425"},{"file":"إقامة 426.pdf","status":"matched","employeeId":"e3","number":"426"}],"photos":[{"file":"Made-up Person One 424.pdf","status":"refused","reason":"type"},{"file":"Ali_0424.pdf","status":"refused","reason":"type"},{"file":"Ali 424 (2).pdf","status":"refused","reason":"type"},{"file":"EMP425 passport.pdf","status":"refused","reason":"type"},{"file":"Residency 2026-03-15.pdf","status":"refused","reason":"type"},{"file":"Ali Sample.jpg","status":"matched","employeeId":"e2","number":null},{"file":"ali   sample - Copy.JPG","status":"matched","employeeId":"e2","number":null},{"file":"علي تجربة.png","status":"matched","employeeId":"e2","number":null},{"file":"فاطمه مثال.jpeg","status":"matched","employeeId":"e5","number":null},{"file":"Same Name.pdf","status":"refused","reason":"type"},{"file":"Nobody.pdf","status":"refused","reason":"type"},{"file":"scan 999.pdf","status":"refused","reason":"type"},{"file":"scan 428.pdf","status":"refused","reason":"type"},{"file":"Visa 15-03-2026 425.pdf","status":"refused","reason":"type"},{"file":"Visa 425 15.03.26.pdf","status":"refused","reason":"type"},{"file":"id 20260315.pdf","status":"refused","reason":"type"},{"file":"425 15032026.pdf","status":"refused","reason":"type"},{"file":"contract 03-2026.pdf","status":"refused","reason":"type"},{"file":"contract 2026_03 426.pdf","status":"refused","reason":"type"},{"file":"photo ٤٢٤.jpg","status":"matched","employeeId":"e1","number":"424"},{"file":"notes.txt","status":"refused","reason":"type"},{"file":"Seven Person copy copy.heic","status":"matched","employeeId":"e7","number":null},{"file":"shot 7.webp","status":"matched","employeeId":"e7","number":"7"},{"file":"doc 0.pdf","status":"refused","reason":"type"},{"file":"doc 000.pdf","status":"refused","reason":"type"},{"file":"a1b2.pdf","status":"refused","reason":"type"},{"file":"x 12 34.pdf","status":"refused","reason":"type"},{"file":"Made-Up  PERSON one.pdf","status":"refused","reason":"type"},{"file":"شخص  أول.pdf","status":"refused","reason":"type"},{"file":"file.PDF","status":"refused","reason":"type"},{"file":"img.TIFF","status":"unmatched","reason":"none","number":null},{"file":"noext","status":"refused","reason":"type"},{"file":"big 424.pdf","status":"refused","reason":"type"},{"file":"Ali Sample (3) - copy.png","status":"matched","employeeId":"e2","number":null},{"file":"payslip 2026-03 425.pdf","status":"refused","reason":"type"},{"file":"2026-03-15 425.pdf","status":"refused","reason":"type"},{"file":"name_-_ 425 _ .pdf","status":"refused","reason":"type"},{"file":"إقامة 426.pdf","status":"refused","reason":"type"}],"numbers":["424","0424","424","425",null,null,null,null,null,null,null,"999","428","425","425",null,"425",null,"426","424",null,null,"7","0","000",null,"34",null,null,null,null,null,"424",null,"425","425","425","426"],"nameKeys":["made up person one 424 pdf","ali 0424 pdf","ali 424 2 pdf","emp425 passport pdf","residency 2026 03 15 pdf","ali sample jpg","ali sample copy jpg","علي تجربه png","فاطمه مثال jpeg","same name pdf","nobody pdf","scan 999 pdf","scan 428 pdf","visa 15 03 2026 425 pdf","visa 425 15 03 26 pdf","id 20260315 pdf","425 15032026 pdf","contract 03 2026 pdf","contract 2026 03 426 pdf","photo 424 jpg","notes txt","seven person copy copy heic","shot 7 webp","doc 0 pdf","doc 000 pdf","a1b2 pdf","x 12 34 pdf","made up person one pdf","شخص اول pdf","file pdf","img tiff","noext","big 424 pdf","ali sample 3 copy png","payslip 2026 03 425 pdf","2026 03 15 425 pdf","name 425 pdf","اقامه 426 pdf","ïñtérñâtiônàl","محمد","علي"],"numberKeys":["424","0","0","7","42","",""],"kinds":["pdf","pdf","pdf","pdf","pdf","image","image","image","image","pdf","pdf","pdf","pdf","pdf","pdf","pdf","pdf","pdf","pdf","image",null,"image","image","pdf","pdf","pdf","pdf","pdf","pdf","pdf","image",null,"pdf","image","pdf","pdf","pdf","pdf"]}"#.utf8))

  static var files: [PwDocumentMatch.File] {
    (cases["files"]?.array ?? []).map {
      PwDocumentMatch.File(name: $0["name"]?.string ?? "", size: Int($0["size"]?.double ?? 0), type: $0["type"]?.string ?? "")
    }
  }

  static var employees: [PwDocumentMatch.Employee] {
    (cases["employees"]?.array ?? []).map {
      PwDocumentMatch.Employee(
        id: $0["id"]?.string ?? "", number: $0["number"]?.string ?? "", name: $0["name"]?.string,
        nameAr: $0["nameAr"]?.string)
    }
  }

  static func web(_ row: JSONValue) -> PwDocumentMatch.Match {
    let number = row["number"]?.string
    switch row["status"]?.string {
    case "matched": return .matched(employeeId: row["employeeId"]?.string ?? "", number: number)
    case "unmatched": return .unmatched(reason: row["reason"]?.string ?? "", number: number)
    default: return .refused(reason: row["reason"]?.string ?? "")
    }
  }

  @Test func matchesAsTheWeb() {
    let got = PwDocumentMatch.match(Self.files, employees: Self.employees)
    let want = (Self.cases["match"]?.array ?? []).map(Self.web)
    #expect(got.count == want.count)
    for (index, pair) in zip(got, want).enumerated() {
      #expect(pair.0 == pair.1, "\(Self.files[index].name)")
    }
  }

  @Test func photosOnlyAsTheWeb() {
    let got = PwDocumentMatch.match(Self.files, employees: Self.employees, photosOnly: true)
    let want = (Self.cases["photos"]?.array ?? []).map(Self.web)
    for (index, pair) in zip(got, want).enumerated() {
      #expect(pair.0 == pair.1, "\(Self.files[index].name)")
    }
  }

  @Test func numbersNamesAndKinds() {
    let names = Self.files.map(\.name)
    let numbers = Self.cases["numbers"]?.array ?? []
    for (name, want) in zip(names, numbers) {
      #expect(PwDocumentMatch.numberInFileName(name) == want.string, "\(name)")
    }
    let keyed = names + ["Ïñtérñâtiônàl", "مُحَمَّد", "ـعلـي"]
    for (name, want) in zip(keyed, Self.cases["nameKeys"]?.array ?? []) {
      #expect(PwDocumentMatch.nameKey(name) == want.string, "\(name)")
    }
    for (number, want) in zip(["000424", "0", "000", "EMP-0007", "٠٠٤٢", "", "abc"], Self.cases["numberKeys"]?.array ?? []) {
      #expect(PwDocumentMatch.numberKey(number) == want.string, "\(number)")
    }
    for (file, want) in zip(Self.files, Self.cases["kinds"]?.array ?? []) {
      #expect(PwDocumentMatch.kind(file) == want.string, "\(file.name)")
    }
  }
}

/// Another company switched on for the search across companies, written for the cloud.
struct PwGroupSearchTests {
  @Test func switchesOnWithTheVersionHeld() throws {
    let stored = CloudRecord(
      data: ["id": "c2", "companyId": "c2", "reminderDays": [30], "updatedAt": "2026-01-01T00:00:00.000Z"], rev: 41)
    let changes = PwGroupSearch.changes(
      company: "c2", userId: "u1", userName: "Made-up Owner", role: .owner, on: true, settings: [stored],
      now: Date(timeIntervalSince1970: 1_798_761_600))
    let settings = try #require(changes.first { $0.tbl == "peopleSettings" })
    #expect(settings.id == "c2")
    #expect(settings.baseRev == 41)
    #expect(settings.data?["groupSearch"] == .bool(true))
    #expect(settings.data?["reminderDays"] == [30])
    #expect(settings.data?["updatedAt"] == "2027-01-01T00:00:00.000Z")
    let log = try #require(changes.first { $0.tbl == "activities" })
    #expect(log.baseRev == nil)
    #expect(log.data?["messageKey"] == "Employees included in the search across companies")
    #expect(log.data?["companyId"] == "c2")
  }

  @Test func nothingWhenAlreadyAsAsked() {
    let stored = CloudRecord(data: ["id": "c2", "companyId": "c2", "groupSearch": true], rev: 3)
    #expect(
      PwGroupSearch.changes(
        company: "c2", userId: "u1", userName: nil, role: .admin, on: true, settings: [stored]
      ).isEmpty)
  }

  @Test func offWithoutSettingsYet() throws {
    let changes = PwGroupSearch.changes(
      company: "c3", userId: "u1", userName: nil, role: .accountant, on: true, settings: [])
    let settings = try #require(changes.first { $0.tbl == "peopleSettings" })
    #expect(settings.baseRev == nil)
    #expect(settings.data?["companyId"] == "c3")
  }
}
