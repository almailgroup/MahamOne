import Foundation
import Testing

@testable import MahamKit

/// CSV and file names as the web writes them (src/lib/csv.ts,
/// src/lib/file-names.ts); the expected values are the web's own answers.
@Suite("Exports")
struct ExportsTests {
  @Test func csvAsTheWebWritesIt() {
    let csv = Csv.toCsv(
      headers: ["Name", "Amount", "Note"],
      rows: [
        ["Al Rawda \"Trading\"", 1250.5, "line1\nline2"],
        ["=HYPERLINK(\"x\")", -12.5, "-12.500"],
        ["+965 2222", .empty, "@sum"],
        ["شركة, الواحة", 0, "\tTab"],
        [.empty, 3, "1,250.000"],
      ])
    let web =
      "Name,Amount,Note\r\n\"Al Rawda \"\"Trading\"\"\",1250.5,\"line1\nline2\"\r\n\"'=HYPERLINK(\"\"x\"\")\",-12.5,-12.500\r\n'+965 2222,,'@sum\r\n\"شركة, الواحة\",0,'\tTab\r\n,3,\"1,250.000\""
    #expect(csv == web)
    #expect(Csv.fileData(headers: ["A"], rows: []).prefix(3) == Data([0xEF, 0xBB, 0xBF]))
  }

  @Test func formulasAreNeutralized() {
    let web: [(String, String)] = [
      ("=1+1", "'=1+1"), ("-5", "-5"), ("+5", "+5"), ("-12.500", "-12.500"), ("1,250.000", "1,250.000"),
      ("@x", "'@x"), ("-x", "'-x"), (".5", ".5"), ("-.5", "-.5"), ("", ""), ("abc", "abc"),
    ]
    for (input, expected) in web {
      #expect(Csv.neutralizeFormula(input) == expected, "\(input)")
    }
  }

  @Test func fileNamesAsTheWebMakesThem() {
    #expect(FileNames.fileName(["Invoice INV-1", "شركة الميل"], "pdf") == "Invoice INV-1.pdf")
    #expect(FileNames.fileName(["Sales by client – 2026", ""], "csv") == "Sales by client - 2026.csv")
    #expect(FileNames.fileName(["  Café / Bar: \"A\"  "], "CSV") == "Cafe - Bar- -A.csv")
    #expect(FileNames.fileName(["", ""], "pdf", fallback: "document") == "document.pdf")
    #expect(FileNames.downloadName("Clients 2026-11-29.csv") == "Clients 2026-11-29.csv")
    #expect(FileNames.downloadName("عملاء.csv") == "file.csv")
    #expect(FileNames.downloadName("Report.final.xlsx") == "Report.final.xlsx")
    #expect(FileNames.downloadName("no extension") == "no extension")
  }
}
