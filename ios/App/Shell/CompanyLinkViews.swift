import MahamKit
import SwiftUI

/// Where a web address goes from the app: a page of Maham One opens here,
/// Maham Tasks opens its department, and nothing opens the website. Any
/// other address (a company's own tool, an integration's portal) opens in
/// the browser, as the web opens it in a new tab.
@MainActor
enum MahamLinks {
  /// The host, lower case, without the trailing dots a name may end with ("mahamone.com.").
  static func host(_ url: URL) -> String {
    var name = url.host?.lowercased() ?? ""
    while name.hasSuffix(".") { name.removeLast() }
    return name
  }

  /// One of Maham's own sites (mahamone.com and every name under it).
  static func isMaham(_ url: URL) -> Bool {
    let name = Self.host(url)
    return name == "mahamone.com" || name.hasSuffix(".mahamone.com")
  }

  /// The page of Maham One an address is of (`#/invoices/…`, `/invoices/…`), or nil for another site.
  static func path(_ url: URL) -> String? {
    let name = Self.host(url)
    guard url.scheme == nil || name == "mahamone.com" || name == "www.mahamone.com" else { return nil }
    var path = url.fragment.map { $0.hasPrefix("/") ? $0 : "/" + $0 } ?? url.path
    if path.isEmpty { path = "/" }
    if let query = url.query, url.fragment == nil { path += "?" + query }
    return path
  }

  /// Maham Tasks' own site.
  static func isTasks(_ url: URL) -> Bool {
    Self.host(url) == "tasks.mahamone.com"
  }

  /// Whether a company link does something when tapped. A link to another
  /// of Maham's sites (anything under mahamone.com but Maham One's own
  /// pages and Maham Tasks, which open here) would open the website, which
  /// nothing in the app may do (`open` leaves it), so its row is not shown at all rather than sit there doing nothing,
  /// looking broken. Every other link (a company's own tool, an
  /// integration's portal) shows and opens as before.
  static func opens(_ text: String) -> Bool {
    guard let url = URL(string: text) else { return true }
    return isTasks(url) || path(url) != nil || !isMaham(url)
  }

  /// The company's links (`CompanyLinks.shown`) less those that would open nothing (`opens`).
  static func tappable(_ links: [JSONValue]) -> [JSONValue] {
    links.filter { opens($0["url"]?.string ?? "") }
  }

  /// Opens a company link: in the app when it is Maham's, else in the browser.
  static func open(
    _ text: String, router: ShellRouter, suite: SuiteState, openURL: OpenURLAction, before: () -> Void = {}
  ) {
    guard let url = URL(string: text) else { return }
    if isTasks(url) {
      before()
      let query = url.query.map { "?" + $0 } ?? ""
      // Maham Tasks replaces the page: a form with changes asks first.
      router.guarded { [suite] in
        suite.tasksLink = url.path + query
        suite.department = .tasks
      }
    } else if let path = path(url) {
      before()
      router.open(path: path)
    } else if isMaham(url) {
      // Another of Maham's sites: never the website from the app (and its
      // tile and row aren't shown, `opens`).
      return
    } else {
      before()
      openURL(url)
    }
  }
}
