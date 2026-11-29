import Foundation

/// The company's links in the sidebar (src/lib/links.ts): its other tools
/// and the portals of its integrations, each a name and a web address,
/// shown in every app or in those chosen. Settings → Links edits them.
public enum CompanyLinks {
  /// `MAX_LINKS`.
  public static let maxLinks = 8

  /// `LINK_APPS`: the apps a link is chosen for.
  public static let apps = ["books", "people", "crm", "compliance"]

  /// `LINK_PRESETS`: the integrations added with their names filled in.
  public static let presets: [(id: String, label: String, labelAr: String)] = [
    ("deema", "Deema", "ديما"), ("taly", "Taly", "تالي"), ("tahseel", "Tahseel", ""),
  ]

  /// `PRESET_APPS`: where an integration shows at first.
  public static let presetApps = ["books", "crm"]

  /// `normalizeLinkUrl(input)`: "https://" added when there is no scheme;
  /// nil unless it is an http or https address with a host name.
  public static func normalizeURL(_ input: String) -> String? {
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty || text.contains(where: \.isWhitespace) { return nil }
    let hasScheme = text.range(of: "^[a-zA-Z][a-zA-Z0-9+.-]*:", options: .regularExpression) != nil
    guard var parts = URLComponents(string: hasScheme ? text : "https://\(text)") else { return nil }
    let scheme = parts.scheme?.lowercased()
    guard scheme == "https" || scheme == "http" else { return nil }
    guard let host = parts.host?.lowercased(), host.contains(".") || host == "localhost" else { return nil }
    parts.scheme = scheme
    parts.host = host
    if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
    if (scheme == "https" && parts.port == 443) || (scheme == "http" && parts.port == 80) { parts.port = nil }
    return parts.string
  }

  /// `hasSecretParameter(input)`: a name and password in the address, or a
  /// parameter named like a key (?token=…, #access_token=…, ?sig=…).
  public static func hasSecretParameter(_ input: String) -> Bool {
    guard let href = normalizeURL(input), let parts = URLComponents(string: href) else { return false }
    if !(parts.user ?? "").isEmpty || !(parts.password ?? "").isEmpty { return true }
    let names = [parts.percentEncodedQuery ?? "", parts.percentEncodedFragment ?? ""].flatMap { part in
      part.split(separator: "&").map { pair -> String in
        let name = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let spaced = name.replacingOccurrences(of: "+", with: " ")
        return spaced.removingPercentEncoding ?? spaced
      }
    }
    return names.contains { name in
      let snake = name.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1_$2", options: .regularExpression)
      return snake.lowercased().split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) })
        .contains { secretWord(String($0)) }
    }
  }

  private static func secretWord(_ word: String) -> Bool {
    let pattern =
      "^(?:(?:api|access|auth|client|private|secret|session|refresh|id)?(?:token|key|secret|password|passwd|pwd|signature)s?|sig|sas|auth|jwt|bearer|otp)$"
    return word.range(of: pattern, options: .regularExpression) != nil
  }

  /// `linkApps(link, apps)`: every app unless some of these were chosen.
  public static func linkApps(_ chosen: [String]?, _ apps: [String] = apps) -> [String] {
    let here = apps.filter { chosen?.contains($0) == true }
    return here.isEmpty ? apps : here
  }

  private static func ticked(_ chosen: [String]?, _ apps: [String]) -> [String] {
    chosen?.isEmpty == true ? [] : linkApps(chosen, apps)
  }

  /// `linkShowsIn(link, app, apps)`: what the app's Show in box says.
  public static func showsIn(_ chosen: [String]?, _ app: String, _ apps: [String] = apps) -> Bool {
    ticked(chosen, apps).contains(app)
  }

  /// `chosenElsewhereOnly(link, apps)`: chosen only for a newer build's apps.
  public static func chosenElsewhereOnly(_ chosen: [String]?, _ apps: [String] = apps) -> Bool {
    guard let chosen, !chosen.isEmpty else { return false }
    return !chosen.contains(where: apps.contains)
  }

  /// `toggleLinkApp(link, app, on, apps)`: nil (every app) when every app here is ticked.
  public static func toggle(_ chosen: [String]?, _ app: String, on: Bool, _ apps: [String] = apps) -> [String]? {
    let newer = (chosen ?? []).filter { !apps.contains($0) }
    let shown = ticked(chosen, apps)
    let next = on ? shown + [app] : shown.filter { $0 != app }
    let here = apps.filter(next.contains)
    if here.isEmpty { return [] }
    if here.count == apps.count && newer.isEmpty { return nil }
    return here + newer
  }

  /// `cleanLink(link)`: trimmed names and the full address.
  public static func clean(_ link: JSONValue) -> JSONValue {
    var next = link
    next.set("label", .string((link["label"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
    next.set("labelAr", .string((link["labelAr"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
    next.set("url", .string(normalizeURL((link["url"]?.string ?? "")) ?? (link["url"]?.string ?? "")))
    return next
  }

  /// `limitAppOf(app)`: Maham Sales and Maham Inventory (the split layout) are Books' pages.
  public static func limitApp(_ app: String) -> String {
    app == "sales" || app == "inventory" ? "books" : app
  }

  /// `sidebarLinks(links, linkPlace(open))`: the company's links that can be
  /// shown (a name and a web address each), and with `open`, only those
  /// chosen for one of those apps (of either layout). A section or an
  /// integration this build doesn't know is dropped.
  public static func shown(_ links: [JSONValue]?, open: [String]? = nil) -> [JSONValue] {
    let place = open.map { Set($0.map(limitApp)) }
    return (links ?? []).compactMap { link in
      guard case .object = link, let url = normalizeURL(link["url"]?.string ?? "") else { return nil }
      let label = JSText.trim(link["label"]?.string ?? "")
      if label.isEmpty { return nil }
      if let place {
        let chosen = link["apps"]?.array.map { $0.compactMap(\.string) }
        if !linkApps(chosen).contains(where: place.contains) { return nil }
      }
      var next = link
      next.set("label", .string(label))
      next.set("url", .string(url))
      if link["section"]?.string != "integrations" { next.set("section", nil) }
      if !presets.contains(where: { $0.id == link["preset"]?.string }) { next.set("preset", nil) }
      return next
    }
  }

  /// `linkSections(links)`: the list of links and those under Integrations, each in its order.
  public static func sections(_ links: [JSONValue]) -> (links: [JSONValue], integrations: [JSONValue]) {
    (
      links.filter { $0["section"]?.string != "integrations" },
      links.filter { $0["section"]?.string == "integrations" }
    )
  }

  /// `initialsOf(name)`: the first letters of the first and last words; a
  /// non-joiner keeps Arabic letters apart.
  public static func initials(_ name: String) -> String {
    let words = JSText.trim(name).unicodeScalars
      .split(whereSeparator: JSText.isWhitespace)
    let picked = [words.first, words.count > 1 ? words.last : nil]
    let letters = picked.compactMap { word -> String? in
      guard let scalar = word?.first else { return nil }
      let letter = String(scalar).uppercased()
      return letter.isEmpty ? nil : letter
    }
    let arabic = letters.contains { $0.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) } }
    let joined = letters.joined(separator: arabic ? "\u{200C}" : "")
    return joined.isEmpty ? "?" : joined
  }

  /// `linkProblem(link)`: the web's words (English keys) for what's wrong, or nil.
  public static func problem(_ link: JSONValue) -> String? {
    if (link["label"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give the link a name." }
    if normalizeURL((link["url"]?.string ?? "")) == nil { return "Enter a web address, like https://tasks.example.com." }
    if link["apps"]?.array?.isEmpty == true { return "Choose at least one app for the link." }
    return nil
  }
}
