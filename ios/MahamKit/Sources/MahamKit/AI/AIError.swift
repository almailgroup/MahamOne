import Foundation

/// What can go wrong asking the AI assistant (src/features/ai/errors.ts,
/// `AiError`): the Worker's own codes, those of the server check planned
/// next, and the app's (a question kept on the device, nobody signed in, no
/// internet, the service out of reach, an answer empty or withheld, a
/// question stopped by the person). Each has a message key for the person,
/// in English (`messageKey`), that the app translates.
public struct AIError: Error, Sendable, Equatable {
  /// `AiErrorCode`, spelled as the web spells it (`rawValue`).
  public enum Code: String, Sendable, CaseIterable, Codable {
    case unauthorized
    case forbidden
    case forbiddenOrigin = "forbidden_origin"
    case notEnabled = "not_enabled"
    case budgetExceeded = "budget_exceeded"
    case updateRequired = "update_required"
    case keptPrivate = "kept_private"
    case notAvailable = "not_available"
    case badRequest = "bad_request"
    case payloadTooLarge = "payload_too_large"
    case modelNotAllowed = "model_not_allowed"
    case rateLimited = "rate_limited"
    case upstreamError = "upstream_error"
    case upstreamTimeout = "upstream_timeout"
    case notFound = "not_found"
    case `internal`
    case signedOut = "signed_out"
    case offline
    case network
    case empty
    case blocked
    case aborted
  }

  public let code: Code
  /// The HTTP status, when the service answered.
  public let status: Int?
  /// For rate_limited: how long to wait, in seconds.
  public let retryAfter: Int?
  /// The service's own message (English), for Settings. Never shown in the chat.
  public let detail: String?

  public init(_ code: Code, status: Int? = nil, retryAfter: Int? = nil, detail: String? = nil) {
    self.code = code
    self.status = status
    self.retryAfter = retryAfter
    self.detail = detail
  }

  /// `WORKER_CODES`: the codes taken from a service's answer as they are.
  static let workerCodes: Set<Code> = [
    .unauthorized, .forbidden, .forbiddenOrigin, .badRequest, .payloadTooLarge, .modelNotAllowed,
    .rateLimited, .upstreamError, .upstreamTimeout, .notFound, .internal, .notEnabled, .budgetExceeded,
    .updateRequired, .keptPrivate,
  ]

  /// `DEFAULT_WAIT_SECONDS`: the wait when the service asks to wait but doesn't say how long.
  public static let defaultWaitSeconds = 60

  // MARK: From an answer

  /// `errorFromBody(body, status, retryAfter)`: the error a service's answer
  /// stands for, from its JSON `{error: {code, message, status}}`, else from
  /// what the HTTP status means. `retryAfter` is the Retry-After header.
  public static func from(body: JSONValue?, status: Int?, retryAfter: String? = nil, now: Date = Date()) -> AIError {
    var fields: [String: JSONValue] = [:]
    if case .object(let top)? = body, case .object(let error)? = top["error"] { fields = error }
    let given = fields["code"]?.string ?? ""
    let detail = fields["message"]?.string.map { WebJS.prefix($0, 300) }
    let httpStatus: Double? = status.map(Double.init) ?? fields["status"]?.double
    let named = Code(rawValue: given).flatMap { workerCodes.contains($0) ? $0 : nil }
    let code = named ?? byStatus(httpStatus)
    return AIError(
      code,
      status: httpStatus.flatMap { Int(exactly: $0) },
      retryAfter: code == .rateLimited ? retryAfterSeconds(retryAfter, message: detail, now: now) : nil,
      detail: detail)
  }

  /// The code of a service's answer: its JSON's code when the app knows it,
  /// else what the status means (`errorFromBody(...).code`).
  public static func code(forStatus status: Int?, body: JSONValue? = nil) -> Code {
    from(body: body, status: status).code
  }

  /// `byStatus(status)`: what a status means when the answer names no code
  /// the app knows. A 403 without one is said in general words.
  static func byStatus(_ status: Double?) -> Code {
    guard let status else { return .upstreamError }
    if status == 401 { return .unauthorized }
    if status == 403 { return .notAvailable }
    if status == 404 { return .notFound }
    if status == 413 { return .payloadTooLarge }
    if status == 429 { return .rateLimited }
    if status == 504 { return .upstreamTimeout }
    if status >= 400 && status < 500 { return .badRequest }
    if status == 500 { return .internal }
    return .upstreamError
  }

  /// `retryAfterSeconds(header, message)`: seconds from a Retry-After header
  /// ("37", or an HTTP date), or from "… in 37 seconds" in a message, else 60;
  /// always 1 to 3600. (The web's `Date.parse` also reads looser dates; here
  /// HTTP and ISO 8601 dates are read, which is what a server sends.)
  public static func retryAfterSeconds(_ header: String?, message: String? = nil, now: Date = Date()) -> Int {
    if let header, !header.isEmpty {
      let trimmed = WebJS.trim(header)
      if !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy(WebJS.isDigit), let seconds = Double(trimmed) {
        return clampWait(seconds)
      }
      if let at = httpDate(header) {
        return clampWait(at.timeIntervalSince(now).rounded(.up))
      }
    }
    if let message, !message.isEmpty, let said = secondsSaid(in: message) { return clampWait(Double(said)) }
    return defaultWaitSeconds
  }

  /// `clampWait`: `Math.round`, then 1 to 3600.
  static func clampWait(_ seconds: Double) -> Int {
    let rounded = (seconds + 0.5).rounded(.down)
    return Int(min(max(rounded, 1), 3600))
  }

  /// `/\b(\d{1,4})\s*seconds?\b/i.exec(message)`, as JavaScript reads it.
  private static let secondsPattern = AIRegex(
    "(?<![A-Za-z0-9_])([0-9]{1,4})[" + AIRegex.jsSpace + "]*" + AIRegex.ignoringCase("seconds?") + "(?![A-Za-z0-9_])")

  static func secondsSaid(in message: String) -> Int? {
    guard let match = secondsPattern.firstMatch(AIRegex.view(Array(message.utf16))) else { return nil }
    return Int(match.group(1))
  }

  /// An HTTP date (IMF-fixdate, RFC 850 or asctime), or an ISO 8601 one.
  static func httpDate(_ text: String) -> Date? {
    let value = WebJS.trim(text)
    for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = TimeZone(identifier: "GMT")
      formatter.dateFormat = format
      if let date = formatter.date(from: value) { return date }
    }
    let iso = ISO8601DateFormatter()
    if let date = iso.date(from: value) { return date }
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return iso.date(from: value)
  }

  // MARK: What to tell the person

  /// The English key `aiErrorMessage(error)` passes to `t(...)`, and its
  /// variables (only `seconds`, for rate_limited). The app translates the key
  /// and fills the variables (`I18n.interpolate`). Two are the iPhone app's
  /// own (`iPhoneWords`), where the website's speak of the website.
  public var messageKey: (key: String, vars: [String: String]) {
    switch code {
    case .signedOut:
      return ("Sign in to use the AI assistant.", [:])
    case .unauthorized:
      return ("Your sign-in has expired. Sign in again to use the AI assistant.", [:])
    case .forbidden:
      return ("Your account is not a member of the company the AI assistant is set up for. Ask the owner.", [:])
    case .notAvailable:
      return ("The AI assistant is not available for this account.", [:])
    case .forbiddenOrigin:
      return (Self.notInThisApp, [:])
    case .notEnabled:
      return ("The AI assistant is not switched on for this company. Ask the owner.", [:])
    case .budgetExceeded:
      return ("The AI assistant has reached today\u{2019}s limit for this company. Try again tomorrow.", [:])
    case .updateRequired:
      return (Self.updateTheApp, [:])
    case .keptPrivate:
      return (
        "This was not sent: it still holds an ID number, an IBAN or another private detail. Start a new chat and ask without it.",
        [:]
      )
    case .badRequest:
      return ("The AI service could not use this question. Try asking it another way.", [:])
    case .payloadTooLarge:
      return ("This conversation is too long for the AI. Start a new chat.", [:])
    case .modelNotAllowed:
      return ("The AI service is not set up for this version of the app. Try again later.", [:])
    case .rateLimited:
      let seconds = retryAfter.flatMap { $0 == 0 ? nil : $0 } ?? Self.defaultWaitSeconds
      return ("Too many questions in a short time. Try again in {seconds} seconds.", ["seconds": String(seconds)])
    case .upstreamTimeout:
      return ("The AI took too long to answer. Try again.", [:])
    case .upstreamError:
      return ("The AI service had a problem. Try again in a moment.", [:])
    case .notFound:
      return ("The AI service could not be found. Try again later.", [:])
    case .offline:
      return ("The AI assistant needs an internet connection.", [:])
    case .network:
      return ("Could not reach the AI service. Check your connection and try again.", [:])
    case .empty:
      return ("The AI gave no answer. Try asking another way.", [:])
    case .blocked:
      return ("The AI could not answer this question. Try asking it another way.", [:])
    case .aborted:
      return ("Stopped", [:])
    case .internal:
      // The Worker's settings aren't complete or right (its key missing, or
      // COMPANY_ID holding something that isn't a company id).
      if Self.notSetUp(detail) { return ("The AI assistant is not set up yet. Ask the owner.", [:]) }
      return ("Something went wrong with the AI assistant. Try again.", [:])
    }
  }

  /// The messages the iPhone app words for itself: the website's send the
  /// person to the app at mahamone.com, and to reload the page.
  public static let iPhoneWords: [Code: String] = [.forbiddenOrigin: notInThisApp, .updateRequired: updateTheApp]
  static let notInThisApp = "The AI assistant isn\u{2019}t available in this app right now. Try again later."
  static let updateTheApp =
    "The AI assistant needs the latest version of the app. Update the app from the App Store and try again."

  /// `aiErrorMessage(error)` for any error: one that isn't an AIError is internal.
  public static func messageKey(for error: any Error) -> (key: String, vars: [String: String]) {
    ((error as? AIError) ?? AIError(.internal)).messageKey
  }

  /// `notSetUp(detail)`: `/\bnot set up yet\b/i`, the Worker's message when a setting it needs is missing.
  static func notSetUp(_ detail: String?) -> Bool {
    guard let detail else { return false }
    let text = Array(detail.utf16)
    let wanted = Array("not set up yet".utf16)
    guard text.count >= wanted.count else { return false }
    func lower(_ unit: UInt16) -> UInt16 { (0x41...0x5A).contains(unit) ? unit + 0x20 : unit }
    for start in 0...(text.count - wanted.count) {
      if start > 0, AIRegex.isWordUnit(text[start - 1]) { continue }
      let end = start + wanted.count
      if end < text.count, AIRegex.isWordUnit(text[end]) { continue }
      if zip(text[start..<end], wanted).allSatisfy({ lower($0) == $1 }) { return true }
    }
    return false
  }
}

extension AIError: LocalizedError {
  /// The English message, for a log or a place that shows `localizedDescription`.
  public var errorDescription: String? {
    let (key, vars) = messageKey
    return I18n.interpolate(key, vars)
  }
}
