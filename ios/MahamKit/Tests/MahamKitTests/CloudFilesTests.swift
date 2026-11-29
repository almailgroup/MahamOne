import Foundation
import Testing

@testable import MahamKit

/// Attachment content as the web keeps it in the cloud (src/cloud/files.ts).
@Suite("Cloud files")
struct CloudFilesTests {
  @Test func hashesAreSHA256() {
    #expect(CloudFiles.contentHash(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    #expect(CloudFiles.contentHash(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    let bytes = Data((0..<5).flatMap { _ in (0...255).map { UInt8($0) } })
    #expect(CloudFiles.contentHash(bytes) == "d414b085826eb06778483ba35564dc849e643359f69ed9747878ba6e54985bed")
    // The padding edges: 55 bytes fit one block, 64 need two.
    #expect(
      CloudFiles.contentHash(Data(repeating: 0x61, count: 55))
        == "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318")
    #expect(
      CloudFiles.contentHash(Data(repeating: 0x61, count: 64))
        == "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb")
  }

  @Test func dataURLsAsTheWebReadsThem() {
    let png = CloudFiles.decode(dataURL: "data:image/png;base64,YWJj")
    #expect(png?.data == Data("abc".utf8))
    #expect(png?.type == "image/png")
    let text = CloudFiles.decode(dataURL: "data:text/plain,a%20b")
    #expect(text?.data == Data("a b".utf8))
    #expect(text?.type == "text/plain")
    #expect(CloudFiles.decode(dataURL: "data:;base64,YWJj")?.type == "application/octet-stream")
    #expect(CloudFiles.dataURL(Data("abc".utf8), type: "") == "data:application/octet-stream;base64,YWJj")
    #expect(CloudFiles.path(companyId: "co", attachmentId: "a1") == "co/a1")
  }

  @Test func contentIsUploadedOnlyWhenItChanged() async throws {
    actor Sent {
      var paths: [String] = []
      func add(_ path: String) { paths.append(path) }
    }
    let sent = Sent()
    let hash = CloudFiles.contentHash(Data("abc".utf8))
    let fresh: JSONValue = ["id": "a1", "type": "image/png", "dataUrl": "data:image/png;base64,YWJj"]
    let first = try await CloudFiles.uploadContent(companyId: "co", attachment: fresh) { path, _, type in
      #expect(type == "image/png")
      await sent.add(path)
    }
    #expect(first?.storagePath == "co/a1")
    #expect(first?.contentHash == hash)
    var stored = fresh
    stored.set("storagePath", "co/a1")
    stored.set("contentHash", .string(hash))
    _ = try await CloudFiles.uploadContent(companyId: "co", attachment: stored) { path, _, _ in await sent.add(path) }
    let none = try await CloudFiles.uploadContent(companyId: "co", attachment: ["id": "a2", "dataUrl": ""]) { path, _, _ in
      await sent.add(path)
    }
    #expect(none == nil)
    #expect(await sent.paths == ["co/a1"])
  }

  @Test func storageErrorsAsTheWebNamesThem() {
    #expect(CloudFiles.error(status: 401, message: "").code == .auth)
    #expect(CloudFiles.error(status: 400, message: "new row violates row-level security policy").code == .permission)
    #expect(CloudFiles.error(status: 413, message: "").code == .tooLarge)
    #expect(CloudFiles.error(status: 400, message: "The object exceeded the maximum allowed size").code == .tooLarge)
    #expect(CloudFiles.error(status: 503, message: "").code == .server)
    #expect(CloudFiles.error(status: 404, message: "Object not found").code == .invalid)
  }
}
