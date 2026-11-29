import Foundation
import Testing

@testable import MahamKit

/// The links match the web's `inviteUrl` (src/cloud/invite.ts), so the web reads the description.
@Suite struct InviteLinksTests {
  @Test func matchesTheWebsLink() {
    let url = InviteLinks.url(
      token: "abc123", company: "شركة الاختبار \"Test\" W.L.L.", by: "Sam / Owner", email: "new@example.com",
      role: .accountant)
    #expect(
      url
        == "https://mahamone.com/#/invite/abc123?i=eyJjb21wYW55Ijoi2LTYsdmD2Kkg2KfZhNin2K7Yqtio2KfYsSBcIlRlc3RcIiBXLkwuTC4iLCJieSI6IlNhbSAvIE93bmVyIiwiZW1haWwiOiJuZXdAZXhhbXBsZS5jb20iLCJyb2xlIjoiYWNjb3VudGFudCJ9"
    )
  }

  @Test func leavesOutWhatIsEmpty() {
    #expect(
      InviteLinks.url(token: "ff00", company: "", by: "", email: "a@b.co", role: .staff)
        == "https://mahamone.com/#/invite/ff00?i=eyJlbWFpbCI6ImFAYi5jbyIsInJvbGUiOiJzdGFmZiJ9")
  }

  @Test func readsAPastedLink() {
    let token = String(repeating: "ab12", count: 12)
    #expect(InviteLinks.token(in: " https://mahamone.com/#/invite/\(token)?i=eyJ9 ") == token)
    #expect(InviteLinks.token(in: "#/invite/\(token)") == token)
    #expect(InviteLinks.token(in: "https://mahamone.com/#/invite/abc123") == nil)
    #expect(InviteLinks.token(in: "hello") == nil)
  }

  @Test func limitsAreKeptAsTheServerKeepsThem() {
    #expect(Roles.permissionsJSON(Roles.Permissions()) == .object([:]))
    #expect(
      Roles.permissionsJSON(Roles.Permissions(apps: [.people: .noAccess]))
        == .object(["apps": .object(["people": .string("none")])]))
    #expect(Roles.limitChoices(.books, .manage) == [.view])
    #expect(Roles.limitChoices(.people, .manage) == [.view, .noAccess])
    #expect(Roles.limitChoices(.compliance, .view) == [.noAccess])
    #expect(Roles.limitChoices(.people, .noAccess) == [])
  }
}
