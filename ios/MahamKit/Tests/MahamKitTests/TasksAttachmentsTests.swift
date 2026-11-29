import Foundation
import Testing

@testable import MahamKit

/// Ports of maham-tasks/tests/unit/attachments.test.ts (`attachmentPath`, `linkHost`).
@Suite struct TasksAttachmentsTests {
  let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

  @Test func keysAreSafeAndKeepTheirExtension() {
    #expect(TasksAttachments.path(taskId: "t", fileName: "Lease contract.pdf", id: id) == "t/11111111-2222-3333-4444-555555555555-Lease-contract.pdf")
    #expect(TasksAttachments.path(taskId: "t", fileName: ".hidden", id: id) == "t/11111111-2222-3333-4444-555555555555-hidden")
    #expect(TasksAttachments.path(taskId: "t", fileName: "photo.JPEG", id: id).hasSuffix("-photo.JPEG"))
    #expect(TasksAttachments.path(taskId: "t", fileName: "café menu.png", id: id).hasSuffix("-cafe-menu.png"))
  }

  @Test func arabicNamesKeepTheExtension() {
    let path = TasksAttachments.path(taskId: "t", fileName: "عقد الإيجار.pdf", id: id)
    #expect(path == "t/11111111-2222-3333-4444-555555555555-file.pdf")
  }

  @Test func linkHosts() {
    #expect(TasksAttachments.host("https://www.example.com/a") == "example.com")
    #expect(TasksAttachments.host("not a url") == "not a url")
  }
}
