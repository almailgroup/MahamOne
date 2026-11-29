import Foundation
import Testing

@testable import MahamKit

@Suite("Tasks avatars")
struct TasksAvatarsTests {
  @Test("a picture goes under the person's own folder, stamped with the time")
  func path() {
    let now = Date(timeIntervalSince1970: 1_764_400_000.123)
    #expect(TasksAvatars.path(userId: "u1", fileName: "Me.JPG", now: now) == "u1/avatar-1764400000123.jpg")
    #expect(TasksAvatars.path(userId: "u1", fileName: "face.webp", now: now).hasSuffix(".webp"))
    #expect(TasksAvatars.path(userId: "u1", fileName: "scan.heic", now: now).hasSuffix(".png"))
  }

  @Test("its public address is the bucket's")
  func publicURL() throws {
    let base = try #require(URL(string: "https://example.supabase.co"))
    #expect(
      TasksAvatars.publicURL(base: base, path: "u1/avatar-1.jpg")
        == "https://example.supabase.co/storage/v1/object/public/tasks-avatars/u1/avatar-1.jpg")
  }

  @Test("only a web address is kept on a profile")
  func addresses() {
    #expect(TasksAvatars.isAddress("https://example.com/a.png"))
    #expect(TasksAvatars.isAddress("HTTP://example.com/a.png"))
    #expect(!TasksAvatars.isAddress("javascript:alert(1)"))
    #expect(!TasksAvatars.isAddress("file:///etc/passwd"))
  }
}
