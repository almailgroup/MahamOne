import Foundation
import Testing

@testable import MahamKit

/// The template editor's preview is filled as the web fills it (`letterValues` with
/// `PREVIEW_EMPLOYEE`); the cases come from the web's own code.
@Suite struct LetterTemplatePreviewTests {
  @Test func matchesTheWeb() throws {
    let url = try #require(
      Bundle.module.url(forResource: "letter-template-previews", withExtension: "json", subdirectory: "Fixtures"))
    let cases = try #require(try JSONValue.parse(Data(contentsOf: url)).array)
    #expect(cases.count == 4)
    for item in cases {
      let language = item["lang"]?.string ?? "ar"
      let preview = PwLetters.templatePreview(
        item["template"] ?? .null, company: item["company"] ?? .null, language: language, privateFields: false,
        today: "2026-11-29")
      #expect(preview.subject == item["subject"]?.string, "\(item["kind"]?.string ?? "") \(language)")
      #expect(preview.body == item["body"]?.string, "\(item["kind"]?.string ?? "") \(language)")
    }
  }

  @Test func unknownFields() {
    #expect(PwLetters.unknownFields("Dear {employee.name}, {employee.shoeSize} {company.name}") == ["employee.shoeSize"])
  }
}
