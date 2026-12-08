import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// The signed-in account, as Supabase Auth hands it over.
public struct AuthSession: Codable, Equatable, Sendable {
  public var accessToken: String
  public var refreshToken: String
  public var expiresAt: Date
  public var user: AuthUser

  public init(accessToken: String, refreshToken: String, expiresAt: Date, user: AuthUser) {
    self.accessToken = accessToken
    self.refreshToken = refreshToken
    self.expiresAt = expiresAt
    self.user = user
  }

  /// "aal2" once the authenticator app's code was entered this session.
  public var assuranceLevel: String {
    (JWT.payload(accessToken)?["aal"] as? String) ?? "aal1"
  }

  public var signedInWithSecondStep: Bool { assuranceLevel == "aal2" }

  /// Signed in all the way: two-step sign-in, when it is on, finished too. A session saved
  /// between the password and the code is not yet the person's (nothing of theirs is shown).
  public var complete: Bool { user.verifiedTOTP == nil || signedInWithSecondStep }

  /// Within a minute of expiring, or past it.
  public func needsRefresh(now: Date = Date()) -> Bool {
    expiresAt.timeIntervalSince(now) < 60
  }
}

public struct AuthUser: Codable, Equatable, Sendable {
  public var id: String
  public var email: String?
  public var factors: [AuthFactor]
  /// The name in the account's metadata (`user_metadata.full_name`), as the
  /// web names the author of a change (`user.fullName || user.email`).
  public var fullName: String?

  public init(id: String, email: String?, factors: [AuthFactor] = [], fullName: String? = nil) {
    self.id = id
    self.email = email
    self.factors = factors
    self.fullName = fullName
  }

  enum CodingKeys: String, CodingKey {
    case id, email, factors, fullName
    case metadata = "user_metadata"
  }

  private struct Metadata: Decodable {
    var fullName: String?
    enum CodingKeys: String, CodingKey { case fullName = "full_name" }
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    email = try c.decodeIfPresent(String.self, forKey: .email)
    factors = (try? c.decodeIfPresent([AuthFactor].self, forKey: .factors)) ?? []
    // Kept as `fullName` once saved; read from the server's `user_metadata` the first time.
    fullName =
      (try? c.decodeIfPresent(String.self, forKey: .fullName))
      ?? (try? c.decodeIfPresent(Metadata.self, forKey: .metadata))?.fullName
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encodeIfPresent(email, forKey: .email)
    try c.encode(factors, forKey: .factors)
    try c.encodeIfPresent(fullName, forKey: .fullName)
  }

  /// Who to name on a change (`fullName || email`).
  public var authorName: String {
    let name = (fullName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? (email ?? "") : name
  }

  /// An authenticator app that has been set up (verified).
  public var verifiedTOTP: AuthFactor? {
    factors.first { $0.factorType == "totp" && $0.status == "verified" }
  }
}

public struct AuthFactor: Codable, Equatable, Sendable {
  public var id: String
  public var factorType: String
  public var status: String
  public var friendlyName: String?

  enum CodingKeys: String, CodingKey {
    case id, status
    case factorType = "factor_type"
    case friendlyName = "friendly_name"
  }
}

/// Where the session is kept between launches: the Keychain in the app (and
/// shared with its widgets), memory in tests.
public protocol SessionStore: Sendable {
  func load() -> AuthSession?
  func save(_ session: AuthSession)
  func clear()
}

public final class MemorySessionStore: SessionStore, @unchecked Sendable {
  private let lock = NSLock()
  private var session: AuthSession?

  public init(_ session: AuthSession? = nil) {
    self.session = session
  }

  public func load() -> AuthSession? {
    lock.lock()
    defer { lock.unlock() }
    return session
  }

  public func save(_ session: AuthSession) {
    lock.lock()
    defer { lock.unlock() }
    self.session = session
  }

  public func clear() {
    lock.lock()
    defer { lock.unlock() }
    session = nil
  }
}

/// What signing in with a password led to.
public enum SignInResult: Equatable, Sendable {
  case signedIn(AuthSession)
  /// The account has an authenticator app: `verifySecondStep(code:)` next.
  case needsSecondStep(AuthSession)
}

/// What creating an account led to (the website's `signUp(...).confirm`).
public enum SignUpResult: Equatable, Sendable {
  /// The address is confirmed first, from the link in the email.
  case confirmEmail
  /// The account is ready: signing in with it works now.
  case ready
}

/// The website's words for what went wrong with an account
/// (`problem(error)` of src/cloud/auth.ts): English keys the app translates.
public enum AuthWords {
  /// `MIN_PASSWORD`: the shortest password the app asks for.
  public static let minPassword = 8

  /// `AUTH_MESSAGES`, by Supabase Auth's error code.
  public static let byCode: [String: String] = [
    "invalid_credentials": "Wrong email or password.",
    "email_not_confirmed": "Confirm your email address first: open the link we sent you.",
    "user_already_exists": "There is already an account with this email. Sign in instead.",
    "email_exists": "There is already an account with this email. Sign in instead.",
    "weak_password": "Choose a stronger password: at least 8 characters.",
    "same_password": "Choose a password you have not used here before.",
    "over_email_send_rate_limit": "Too many emails were sent. Wait a few minutes and try again.",
    "over_request_rate_limit": "Too many attempts. Wait a few minutes and try again.",
    "signup_disabled": "New accounts are not open right now.",
    "email_address_invalid": "Check the email address.",
    "validation_failed": "Check the email address and password.",
    "session_not_found": "Your session has ended. Sign in again.",
    "otp_expired": "This link has expired. Ask for a new one.",
    "flow_state_expired": "This link has expired. Ask for a new one.",
    "bad_code_verifier": "Open the link on the device where you asked for it, or sign in here.",
  ]

  public static let offline = "No connection. Check your internet and try again."
  public static let general = "Something went wrong. Try again in a moment."

  /// The message for an error of signing up, resending the link or signing in.
  public static func message(_ error: any Error) -> String {
    guard let error = error as? MahamError else { return general }
    let code: String
    let text: String
    switch error {
    case .server(_, let given, let message):
      code = given ?? ""
      text = message
    case .invalidCredentials:
      code = "invalid_credentials"
      text = ""
    case .emailNotConfirmed:
      code = "email_not_confirmed"
      text = ""
    case .offline:
      return offline
    default:
      return general
    }
    if let known = byCode[code] { return known }
    if contains(text, "fetch") || contains(text, "network") { return offline }
    if contains(text, "code verifier") { return byCode["bad_code_verifier"] ?? general }
    return general
  }

  private static func contains(_ text: String, _ word: String) -> Bool {
    text.range(of: word, options: .caseInsensitive) != nil
  }
}

/// Signing in, keeping the session fresh, and signing out, against Supabase
/// Auth (GoTrue). One instance per app; an actor, so two refreshes never
/// race each other with the same refresh token (which Supabase would treat as
/// reuse and revoke).
public actor AuthService {
  nonisolated public let config: MahamConfig
  private let transport: HTTPTransport
  private let store: SessionStore
  private var refreshing: Task<AuthSession, Error>?

  public init(config: MahamConfig, transport: HTTPTransport, store: SessionStore) {
    self.config = config
    self.transport = transport
    self.store = store
  }

  /// The saved session, as it is (it may need a refresh).
  public var currentSession: AuthSession? { store.load() }

  // MARK: Signing in

  public func signIn(email: String, password: String) async throws -> SignInResult {
    let body = ["email": email.trimmingCharacters(in: .whitespaces).lowercased(), "password": password]
    let session = try await tokenRequest(grant: "password", body: body)
    store.save(session)
    if session.user.verifiedTOTP != nil, !session.signedInWithSecondStep {
      return .needsSecondStep(session)
    }
    return .signedIn(session)
  }

  /// The six-digit code from the authenticator app, after `signIn`.
  public func verifySecondStep(code: String) async throws -> AuthSession {
    let session = try await validSession()
    guard let factor = session.user.verifiedTOTP else { return session }
    let digits = code.filter(\.isNumber)
    guard digits.count == 6 else { throw MahamError.wrongCode }

    let challenge: [String: AnyCodable] = try await authJSON(
      path: "factors/\(factor.id)/challenge", method: "POST", body: [String: String](),
      token: session.accessToken)
    guard let challengeId = challenge["id"]?.value as? String else {
      throw MahamError.decoding("No challenge id")
    }
    do {
      let wire: WireSession = try await authJSON(
        path: "factors/\(factor.id)/verify", method: "POST",
        body: ["challenge_id": challengeId, "code": digits], token: session.accessToken)
      let verified = try wire.session(keeping: session)
      store.save(verified)
      return verified
    } catch MahamError.server(let status, _, _) where (400..<500).contains(status) {
      throw MahamError.wrongCode
    }
  }

  /// A session that is good for at least a minute, refreshed if needed.
  public func validSession() async throws -> AuthSession {
    guard let session = store.load() else { throw MahamError.notSignedIn }
    guard session.needsRefresh() else { return session }
    return try await refresh(session)
  }

  /// Refreshes even if the token still has time (after a 401, or when the
  /// app comes back to the foreground after a long time).
  public func refresh() async throws -> AuthSession {
    guard let session = store.load() else { throw MahamError.notSignedIn }
    return try await refresh(session)
  }

  private func refresh(_ session: AuthSession) async throws -> AuthSession {
    if let refreshing {
      // The refresh under way may be for whoever was signed in before.
      let fresh = try await refreshing.value
      guard fresh.user.id == session.user.id else { throw MahamError.notSignedIn }
      return fresh
    }
    let task = Task { () throws -> AuthSession in
      do {
        let fresh = try await tokenRequest(
          grant: "refresh_token", body: ["refresh_token": session.refreshToken], keeping: session)
        return fresh
      } catch MahamError.server(let status, _, _) where status == 400 || status == 401 {
        throw MahamError.sessionExpired
      }
    }
    refreshing = task
    defer { refreshing = nil }
    do {
      let fresh = try await task.value
      // Signed out (or someone else signed in) while the request was on its
      // way: the answer is for a session this iPhone no longer holds, and
      // keeping it would sign the previous account back in.
      guard stillHolds(session) else {
        // The same account kept a newer session meanwhile (the widget, the
        // second step): that one is used.
        if let stored = store.load(), stored.user.id == session.user.id { return stored }
        throw MahamError.notSignedIn
      }
      store.save(fresh)
      return fresh
    } catch MahamError.sessionExpired {
      // Only the session that expired is cleared and signed out, never a
      // newer one or the next person's.
      if stillHolds(session) {
        store.clear()
        throw MahamError.sessionExpired
      }
      if let stored = store.load(), stored.user.id == session.user.id { return stored }
      throw MahamError.notSignedIn
    }
  }

  /// Whether the stored session is still the one a refresh was started for.
  private func stillHolds(_ session: AuthSession) -> Bool {
    guard let stored = store.load() else { return false }
    return stored.user.id == session.user.id && stored.refreshToken == session.refreshToken
  }

  // MARK: Signing out and passwords

  /// Signs out on this iPhone only: the same account stays signed in to
  /// Maham One and Maham Tasks elsewhere.
  public func signOut() async {
    if let session = store.load() {
      _ = try? await authJSON(
        path: "logout?scope=local", method: "POST", body: [String: String](),
        token: session.accessToken) as [String: AnyCodable]
    }
    store.clear()
  }

  // MARK: Creating an account

  /// Where the link in a confirmation email opens: the website's
  /// `#/auth/callback` (the app can't take the link back). It confirms the
  /// address there; the person then signs in here.
  public nonisolated var confirmationRedirect: String {
    var site = config.webURL.absoluteString
    if !site.hasSuffix("/") { site += "/" }
    return site + "#/auth/callback"
  }

  /// Creates an account, as the website's sign-up does
  /// (`supabase.auth.signUp`: `POST /auth/v1/signup`): the address trimmed,
  /// the name (trimmed) and the interface language kept with the account
  /// (`user_metadata.full_name`, `.language`). Nothing is kept on this
  /// iPhone: once the address is confirmed (or straight away, when Supabase
  /// asks for no confirmation), the person signs in. Supabase's refusals come
  /// back as `MahamError.server` with their code (`user_already_exists`, …).
  public func signUp(email: String, password: String, fullName: String, language: String) async throws
    -> SignUpResult
  {
    struct Body: Encodable {
      let email: String
      let password: String
      let data: [String: String]
    }
    let body = Body(
      email: Self.trim(email), password: password,
      data: ["full_name": Self.trim(fullName), "language": language])
    let reply: [String: AnyCodable] = try await authJSON(
      path: "signup?redirect_to=\(Self.queryValue(confirmationRedirect))", method: "POST", body: body, token: nil)
    // A session only when Supabase asks for no confirmation (`confirm: !data.session`).
    return reply["access_token"]?.value is String ? .ready : .confirmEmail
  }

  /// Sends the confirmation link again (`supabase.auth.resend({ type: 'signup' })`:
  /// `POST /auth/v1/resend`).
  public func resendConfirmation(email: String) async throws {
    let _: [String: AnyCodable] = try await authJSON(
      path: "resend?redirect_to=\(Self.queryValue(confirmationRedirect))", method: "POST",
      body: ["type": "signup", "email": Self.trim(email)], token: nil)
  }

  /// JavaScript's `trim()`.
  static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

  /// A value for a query string: everything but letters, digits and `-._~` escaped.
  static func queryValue(_ text: String) -> String {
    var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    allowed.insert(charactersIn: "-._~")
    return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
  }

  /// Emails a link to choose a new password; it opens Maham One's website.
  public func sendPasswordReset(email: String) async throws {
    let redirect = config.webURL.absoluteString
    let _: [String: AnyCodable] = try await authJSON(
      path: "recover?redirect_to=\(redirect.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? redirect)",
      method: "POST", body: ["email": email.trimmingCharacters(in: .whitespaces).lowercased()],
      token: nil)
  }

  /// Changes the signed-in person's password, as the web's Settings →
  /// Your account does (`supabase.auth.updateUser({ password })`:
  /// `PUT /auth/v1/user`). This session stays signed in. Supabase's refusals
  /// come back as `MahamError.server` with their code (`weak_password`,
  /// `same_password`, …).
  ///
  /// `clearsOneTimeFlag`: Maham Tasks also clears the account's
  /// `must_change_password` (set on an account an admin made), as its
  /// website's password forms do, so it stops asking for a new one.
  public func updatePassword(_ password: String, clearsOneTimeFlag: Bool = false) async throws {
    struct Flags: Encodable { let must_change_password: Bool }
    struct Change: Encodable {
      let password: String
      let data: Flags?
    }
    let session = try await validSession()
    let _: [String: AnyCodable] = try await authJSON(
      path: "user", method: "PUT",
      body: Change(password: password, data: clearsOneTimeFlag ? Flags(must_change_password: false) : nil),
      token: session.accessToken)
  }

  /// Whether `password` is the signed-in person's (the website's password
  /// card checks with `signInWithPassword`). The session on this iPhone is
  /// left as it is.
  public func isCurrentPassword(_ password: String) async throws -> Bool {
    let session = try await validSession()
    guard let email = session.user.email else { throw MahamError.sessionExpired }
    do {
      _ = try await tokenRequest(grant: "password", body: ["email": email, "password": password])
      return true
    } catch MahamError.invalidCredentials {
      return false
    }
  }

  // MARK: Two-step sign-in (an authenticator app)

  /// Starts adding an authenticator app (`mfa.enroll`): its key and the
  /// `otpauth://` address for the QR code. Unfinished attempts go first.
  /// Whether the account still has the one-time password an admin gave it
  /// (`user_metadata.must_change_password`): the Maham Tasks website asks
  /// for one of the person's own before anything else.
  public func mustChangePassword() async throws -> Bool {
    struct User: Decodable {
      struct Metadata: Decodable { let must_change_password: Bool? }
      let user_metadata: Metadata?
    }
    let session = try await validSession()
    let user: User = try await authJSON(path: "user", method: "GET", body: nil as String?, token: session.accessToken)
    return user.user_metadata?.must_change_password == true
  }

  public func startTwoStep(name: String, issuer: String? = nil) async throws -> TOTPEnrollment {
    let session = try await validSession()
    let user: AuthUser = try await authJSON(path: "user", method: "GET", body: nil as String?, token: session.accessToken)
    for factor in user.factors where factor.status != "verified" {
      let _: [String: AnyCodable] = try await authJSON(
        path: "factors/\(factor.id)", method: "DELETE", body: nil as String?, token: session.accessToken)
    }
    struct Enrolled: Decodable {
      struct TOTP: Decodable {
        let secret: String
        let uri: String
      }
      let id: String
      let totp: TOTP
    }
    let enrolled: Enrolled = try await authJSON(
      path: "factors", method: "POST",
      body: ["factor_type": "totp", "friendly_name": name].merging(issuer.map { ["issuer": $0] } ?? [:]) { a, _ in a },
      token: session.accessToken)
    return TOTPEnrollment(factorId: enrolled.id, secret: enrolled.totp.secret, uri: enrolled.totp.uri)
  }

  /// Finishes it with the app's six digits: the session is now two-step (aal2).
  public func finishTwoStep(factorId: String, code: String) async throws -> AuthSession {
    let session = try await validSession()
    let digits = code.filter(\.isNumber)
    guard digits.count == 6 else { throw MahamError.wrongCode }
    let challenge: [String: AnyCodable] = try await authJSON(
      path: "factors/\(factorId)/challenge", method: "POST", body: [String: String](), token: session.accessToken)
    guard let challengeId = challenge["id"]?.value as? String else { throw MahamError.decoding("No challenge id") }
    do {
      let wire: WireSession = try await authJSON(
        path: "factors/\(factorId)/verify", method: "POST", body: ["challenge_id": challengeId, "code": digits],
        token: session.accessToken)
      let verified = try wire.session(keeping: session)
      store.save(verified)
      return verified
    } catch MahamError.server(let status, _, _) where (400..<500).contains(status) {
      throw MahamError.wrongCode
    }
  }

  /// Turns two-step sign-in off (`mfa.unenroll`); the session goes back to the password alone.
  public func turnOffTwoStep() async throws -> AuthSession {
    let session = try await validSession()
    guard let factor = session.user.verifiedTOTP else { return session }
    let _: [String: AnyCodable] = try await authJSON(
      path: "factors/\(factor.id)", method: "DELETE", body: nil as String?, token: session.accessToken)
    return try await refresh()
  }

  /// Keeps details with the account (`supabase.auth.updateUser({ data })`:
  /// `PUT /auth/v1/user`), so a new device knows them at sign-in: the name
  /// and the language (`saveProfile`).
  public func updateUserData(_ data: [String: String]) async throws {
    let session = try await validSession()
    let _: [String: AnyCodable] = try await authJSON(
      path: "user", method: "PUT", body: ["data": data], token: session.accessToken)
  }

  // MARK: Wire

  private func tokenRequest(
    grant: String, body: [String: String], keeping previous: AuthSession? = nil
  ) async throws -> AuthSession {
    do {
      let wire: WireSession = try await authJSON(
        path: "token?grant_type=\(grant)", method: "POST", body: body, token: nil)
      return try wire.session(keeping: previous)
    } catch MahamError.server(let status, let code, let message) where status == 400 {
      if grant == "password" {
        if code == "email_not_confirmed" || message.localizedCaseInsensitiveContains("not confirmed") {
          throw MahamError.emailNotConfirmed
        }
        throw MahamError.invalidCredentials
      }
      throw MahamError.server(status: status, code: code, message: message)
    }
  }

  private func authJSON<Body: Encodable, Result: Decodable>(
    path: String, method: String, body: Body?, token: String?
  ) async throws -> Result {
    var request = URLRequest(url: URL(string: "auth/v1/\(path)", relativeTo: config.supabaseURL)!)
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
    if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    // A GET or DELETE carries no body.
    if let body { request.httpBody = try JSONEncoder().encode(body) }
    request.timeoutInterval = 20

    let (data, response) = try await transport.send(request)
    guard (200..<300).contains(response.statusCode) else {
      throw AuthErrorBody.error(status: response.statusCode, data: data)
    }
    if data.isEmpty, let empty = [String: AnyCodable]() as? Result { return empty }
    do {
      return try MahamJSON.decoder().decode(Result.self, from: data)
    } catch {
      throw MahamError.decoding(String(describing: error))
    }
  }
}

/// An authenticator app being added: the factor, its key and its `otpauth://` address.
public struct TOTPEnrollment: Sendable, Equatable {
  public let factorId: String
  public let secret: String
  public let uri: String
}

/// A session as Supabase Auth sends it.
struct WireSession: Decodable {
  let accessToken: String
  let refreshToken: String
  let expiresIn: Double?
  let expiresAt: Double?
  let user: AuthUser?

  enum CodingKeys: String, CodingKey {
    case user
    case accessToken = "access_token"
    case refreshToken = "refresh_token"
    case expiresIn = "expires_in"
    case expiresAt = "expires_at"
  }

  func session(keeping previous: AuthSession?, now: Date = Date()) throws -> AuthSession {
    let expiry: Date
    if let expiresAt {
      expiry = Date(timeIntervalSince1970: expiresAt)
    } else if let expiresIn {
      expiry = now.addingTimeInterval(expiresIn)
    } else if let exp = JWT.payload(accessToken)?["exp"] as? Double {
      expiry = Date(timeIntervalSince1970: exp)
    } else {
      expiry = now.addingTimeInterval(3600)
    }
    guard let user = user ?? previous?.user else { throw MahamError.decoding("No user in session") }
    return AuthSession(
      accessToken: accessToken, refreshToken: refreshToken, expiresAt: expiry, user: user)
  }
}

/// Supabase Auth's two error shapes: `{error, error_description}` (older)
/// and `{code, error_code, msg}` (newer).
enum AuthErrorBody {
  static func error(status: Int, data: Data) -> MahamError {
    let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    let code = (object["error_code"] as? String) ?? (object["error"] as? String)
    let message =
      (object["msg"] as? String) ?? (object["error_description"] as? String)
      ?? (object["message"] as? String) ?? "The sign-in service answered \(status)."
    return .server(status: status, code: code, message: message)
  }
}

/// Just enough of an untyped JSON value to read an id out of a reply.
public struct AnyCodable: Codable, @unchecked Sendable, Equatable {
  public let value: Any?

  public init(_ value: Any?) {
    self.value = value
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      value = nil
    } else if let bool = try? container.decode(Bool.self) {
      value = bool
    } else if let int = try? container.decode(Int.self) {
      value = int
    } else if let double = try? container.decode(Double.self) {
      value = double
    } else if let string = try? container.decode(String.self) {
      value = string
    } else if let array = try? container.decode([AnyCodable].self) {
      value = array.map(\.value)
    } else if let object = try? container.decode([String: AnyCodable].self) {
      value = object.mapValues(\.value)
    } else {
      value = nil
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch value {
    case nil: try container.encodeNil()
    case let bool as Bool: try container.encode(bool)
    case let int as Int: try container.encode(int)
    case let double as Double: try container.encode(double)
    case let string as String: try container.encode(string)
    default: try container.encodeNil()
    }
  }

  public static func == (lhs: AnyCodable, rhs: AnyCodable) -> Bool {
    String(describing: lhs.value) == String(describing: rhs.value)
  }
}
