import Foundation
import Testing

@testable import MahamKit

@Suite("Creating an account")
struct AuthSignUpTests {
  /// What Supabase Auth answers a sign-up that waits for the address to be confirmed: the user, no session.
  static let waiting = #"{"id":"user-2","email":"new.member@example.com","confirmation_sent_at":"2026-11-30T09:00:00Z"}"#

  @Test("asks as the website does: the address and name trimmed, the language, the link to the website")
  func request() async throws {
    let fake = FakeTransport { _ in .init(status: 200, body: Self.waiting) }
    let store = MemorySessionStore()
    let auth = AuthService(config: testConfig, transport: fake, store: store)

    let result = try await auth.signUp(
      email: "  New.Member@example.com\n", password: " secret 123 ", fullName: "  New Member ", language: "ar")
    #expect(result == .confirmEmail)
    #expect(store.load() == nil)
    let request = try #require(fake.sent.first)
    #expect(request.httpMethod == "POST")
    #expect(request.path == "/auth/v1/signup")
    #expect(request.query == "redirect_to=https%3A%2F%2Fmahamone.com%2F%23%2Fauth%2Fcallback")
    #expect(request.value(forHTTPHeaderField: "apikey") == "sb_publishable_test")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
    #expect(body["email"] as? String == "New.Member@example.com")
    // The password is sent as typed.
    #expect(body["password"] as? String == " secret 123 ")
    #expect(body["data"] as? [String: String] == ["full_name": "New Member", "language": "ar"])
    #expect(body.count == 3)
  }

  @Test("an account Supabase confirms straight away is ready to sign in with")
  func ready() async throws {
    let fake = FakeTransport { _ in .init(status: 200, body: sessionJSON()) }
    let store = MemorySessionStore()
    let auth = AuthService(config: testConfig, transport: fake, store: store)
    let result = try await auth.signUp(
      email: "new.member@example.com", password: "long enough", fullName: "New Member", language: "en")
    #expect(result == .ready)
    // Signing in keeps the session, not this.
    #expect(store.load() == nil)
  }

  @Test("sends the confirmation link again")
  func resend() async throws {
    let fake = FakeTransport { _ in .init(status: 200, body: "{}") }
    let auth = AuthService(config: testConfig, transport: fake, store: MemorySessionStore())
    try await auth.resendConfirmation(email: " new.member@example.com ")
    let request = try #require(fake.sent.first)
    #expect(request.path == "/auth/v1/resend")
    #expect(request.query == "redirect_to=https%3A%2F%2Fmahamone.com%2F%23%2Fauth%2Fcallback")
    let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String])
    #expect(body == ["type": "signup", "email": "new.member@example.com"])
  }

  @Test("the link opens the website's callback, wherever the website is")
  func redirect() throws {
    let config = try MahamConfig(
      supabaseURL: URL(string: "https://example.supabase.co")!, publishableKey: "sb_publishable_test",
      webURL: URL(string: "https://staging.example.com/app/")!)
    let auth = AuthService(config: config, transport: FakeTransport { _ in .init(status: 200, body: "{}") }, store: MemorySessionStore())
    #expect(auth.confirmationRedirect == "https://staging.example.com/app/#/auth/callback")
  }

  @Test("a refusal says what the website says")
  func refusals() async throws {
    func said(_ status: Int, _ body: String) async -> String {
      let fake = FakeTransport { _ in .init(status: status, body: body) }
      let auth = AuthService(config: testConfig, transport: fake, store: MemorySessionStore())
      do {
        _ = try await auth.signUp(email: "a@example.com", password: "long enough", fullName: "A", language: "en")
        return "no error"
      } catch {
        return AuthWords.message(error)
      }
    }
    #expect(
      await said(422, #"{"code":422,"error_code":"user_already_exists","msg":"User already registered"}"#)
        == "There is already an account with this email. Sign in instead.")
    #expect(
      await said(422, #"{"code":422,"error_code":"weak_password","msg":"Password should be at least 8 characters."}"#)
        == "Choose a stronger password: at least 8 characters.")
    #expect(
      await said(429, #"{"code":429,"error_code":"over_email_send_rate_limit","msg":"email rate limit exceeded"}"#)
        == "Too many emails were sent. Wait a few minutes and try again.")
    #expect(
      await said(422, #"{"code":422,"error_code":"signup_disabled","msg":"Signups not allowed for this instance"}"#)
        == "New accounts are not open right now.")
    #expect(await said(500, #"{"msg":"Database error saving new user"}"#) == "Something went wrong. Try again in a moment.")
    #expect(await said(400, "<html></html>") == "Something went wrong. Try again in a moment.")
  }

  @Test("each error in the website's words")
  func words() {
    #expect(AuthWords.message(MahamError.offline) == "No connection. Check your internet and try again.")
    #expect(
      AuthWords.message(MahamError.server(status: 0, code: nil, message: "A network error occurred."))
        == "No connection. Check your internet and try again.")
    #expect(AuthWords.message(MahamError.invalidCredentials) == "Wrong email or password.")
    #expect(
      AuthWords.message(MahamError.emailNotConfirmed) == "Confirm your email address first: open the link we sent you.")
    #expect(
      AuthWords.message(MahamError.server(status: 400, code: "email_address_invalid", message: "x"))
        == "Check the email address.")
    #expect(AuthWords.message(CancellationError()) == "Something went wrong. Try again in a moment.")
    #expect(AuthWords.minPassword == 8)
  }
}
