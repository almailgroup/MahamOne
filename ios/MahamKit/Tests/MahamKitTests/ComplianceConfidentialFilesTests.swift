import Foundation
import Testing

@testable import MahamKit

/// Making a document confidential with files kept only in the cloud: the
/// form downloads them first (`SwCompliance.filesToFetch`, as the web's
/// `DocumentDialog` does) and hands their content to the save, which still
/// refuses any file it lacks.
@Suite("A document made confidential takes its files from the cloud")
struct ComplianceConfidentialFilesTests {
  private static let content = "data:application/pdf;base64,JVBERi0xLjQK"

  private func scenario(_ name: String) throws -> WriteScenario {
    let found = try WriteParity.scenarios("suite").first { $0.name == name }
    return try #require(found, "\(name)")
  }

  private func input(_ scenario: WriteScenario) -> (doc: JSONValue, cloud: SwCloud?, removed: [String]) {
    (
      scenario.input["doc"] ?? .null, SuiteCalls.cloud(scenario.input),
      (scenario.input["removedFiles"]?.array ?? []).compactMap(\.string)
    )
  }

  @Test("the files to download are those without their content here")
  func filesToFetch() throws {
    let waiting = try scenario("waits for files kept in the cloud only")
    let ctx = waiting.context()
    let missing = SwCompliance.filesToFetch(ctx, documentId: "d-16")
    #expect(missing.compactMap { $0["id"]?.string } == ["f-1"])
    // A file taken off the form isn't downloaded.
    #expect(SwCompliance.filesToFetch(ctx, documentId: "d-16", removedFiles: ["f-1"]).isEmpty)
    // Nor anything for a document that isn't stored.
    #expect(SwCompliance.filesToFetch(ctx, documentId: "d-nope").isEmpty)
    // Files already here aren't either.
    let here = try scenario("makes a document confidential in the cloud under new ids")
    let stored = here.before["attachments"] ?? []
    #expect(stored.allSatisfy { WebJS.truthy($0["dataUrl"]) })
    let hereId = here.input["doc"]?["id"]?.string ?? ""
    let none = SwCompliance.filesToFetch(here.context(), documentId: hereId)
    #expect(none.isEmpty)
  }

  @Test("its renewals' files are downloaded too, whatever was taken off its form")
  func renewalFiles() throws {
    let here = try scenario("makes a document confidential in the cloud under new ids")
    var tables: [String: [String: JSONValue]] = [:]
    for (name, rows) in here.before {
      for row in rows {
        guard let id = row["id"]?.string else { continue }
        var record = row
        if name == "attachments" && (id == "f-3" || id == "f-4") {
          record.set("dataUrl", .string(""))
          record.set("storagePath", .string("co-1/\(id)"))
          record.set("contentMissing", .number(1))
        }
        tables[name, default: [:]][id] = record
      }
    }
    let ctx = WriteContext(companyId: "co-1", userId: "u-1", role: .owner, records: { tables[$0] ?? [:] })
    // f-3 is the renewal's, f-4 the document's own.
    #expect(SwCompliance.filesToFetch(ctx, documentId: "d-16").compactMap { $0["id"]?.string } == ["f-3", "f-4"])
    #expect(SwCompliance.filesToFetch(ctx, documentId: "d-16", removedFiles: ["f-3", "f-4"]).compactMap { $0["id"]?.string } == ["f-3"])
  }

  @Test("without the downloaded content the save still waits")
  func stillRefused() throws {
    let waiting = try scenario("waits for files kept in the cloud only")
    let (doc, cloud, removed) = input(waiting)
    let ctx = waiting.context()
    #expect(throws: WriteFailure.self) {
      try SwCompliance.makeConfidential(ctx, doc, cloud: cloud, removedFiles: removed)
    }
    // Content downloaded for another version of the file (another hash) isn't used.
    let other = waiting.context()
    let stale = ["f-1": SwCompliance.FetchedFile(dataUrl: Self.content, contentHash: "abc")]
    #expect(throws: WriteFailure.self) {
      try SwCompliance.makeConfidential(other, doc, cloud: cloud, removedFiles: removed, fetched: stale)
    }
    // Nor empty content.
    let empty = waiting.context()
    let none = ["f-1": SwCompliance.FetchedFile(dataUrl: "", contentHash: nil)]
    #expect(throws: WriteFailure.self) {
      try SwCompliance.makeConfidential(empty, doc, cloud: cloud, removedFiles: removed, fetched: none)
    }
  }

  @Test("with the downloaded content its files move under new ids, to be uploaded privately")
  func savedWithContent() throws {
    let waiting = try scenario("waits for files kept in the cloud only")
    let (doc, cloud, removed) = input(waiting)
    let ctx = waiting.context()
    let fetched = ["f-1": SwCompliance.FetchedFile(dataUrl: Self.content, contentHash: nil)]
    let saved = try SwCompliance.makeConfidential(ctx, doc, cloud: cloud, removedFiles: removed, fetched: fetched)
    let newId = try #require(saved["id"]?.string)
    #expect(newId != "d-16")
    #expect(saved["confidential"] == .bool(true))
    let tables = waiting.applying(ctx.changes)
    // The old document and its file are gone; nothing else of theirs is left.
    #expect(tables["complianceDocuments"]?.map { $0["id"]?.string } == [newId])
    let files = tables["attachments"] ?? []
    #expect(files.count == 1)
    let copy = try #require(files.first)
    #expect(copy["id"]?.string != "f-1")
    #expect(copy["ownerId"]?.string == newId)
    #expect(copy["name"]?.string == "scan.pdf")
    // Its content goes with it, uploaded under its own id.
    #expect(copy["dataUrl"]?.string == Self.content)
    #expect(copy["storagePath"] == nil)
    #expect(copy["contentHash"] == nil)
    #expect(copy["contentMissing"] == nil)
  }

  @Test("content handed for files already here changes nothing")
  func filesAlreadyHere() throws {
    let here = try scenario("makes a document confidential in the cloud under new ids")
    let (doc, cloud, removed) = input(here)
    let ctx = here.context()
    var fetched: [String: SwCompliance.FetchedFile] = [:]
    for file in here.before["attachments"] ?? [] {
      if let id = file["id"]?.string { fetched[id] = SwCompliance.FetchedFile(dataUrl: Self.content, contentHash: nil) }
    }
    try SwCompliance.makeConfidential(ctx, doc, cloud: cloud, removedFiles: removed, fetched: fetched)
    WriteParity.assertMatches(here.applying(ctx.changes), here.after, scenario: here.name)
  }
}
