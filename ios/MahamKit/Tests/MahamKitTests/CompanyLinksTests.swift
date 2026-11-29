import Foundation
import Testing

@testable import MahamKit

/// Settings → Links decides as the web does (src/lib/links.ts); the cases were worked out by the web's own code.
@Suite struct CompanyLinksTests {
  @Test func addressesAndKeys() {
    let cases: [(String, String?, Bool)] = [
      ("tasks.example.com", "https://tasks.example.com/", false),
      (" https://Tasks.Example.com ", "https://tasks.example.com/", false),
      ("HTTP://a.b/c?d=1#e", "http://a.b/c?d=1#e", false),
      ("javascript:alert(1)", nil, false),
      ("localhost:3000", nil, false),
      ("intranet", nil, false),
      ("has space.com", nil, false),
      ("https://a.com/x?api_key=1", "https://a.com/x?api_key=1", true),
      ("https://a.com/x?accessToken=1", "https://a.com/x?accessToken=1", true),
      ("https://user:pw@a.com", "https://user:pw@a.com/", true),
      ("https://a.com/#access_token=z", "https://a.com/#access_token=z", true),
      ("https://a.com/?page=2", "https://a.com/?page=2", false),
      ("https://a.com/?sig=abc", "https://a.com/?sig=abc", true),
      ("ftp://a.com", nil, false),
      ("https://a.com:8443/path/", "https://a.com:8443/path/", false),
      ("a.com/path?q=hello world", nil, false),
      ("https://xn--mgbh0fb.com", "https://xn--mgbh0fb.com/", false),
      ("https://a.com/?id_token=1", "https://a.com/?id_token=1", true),
      ("https://a.com/?keyword=x", "https://a.com/?keyword=x", false),
      ("", nil, false),
    ]
    for (input, normalized, secret) in cases {
      #expect(CompanyLinks.normalizeURL(input) == normalized, "\(input)")
      #expect(CompanyLinks.hasSecretParameter(input) == secret, "\(input)")
    }
  }

  @Test func appsChosen() {
    let cases: [([String]?, String, Bool, [String]?, Bool, Bool)] = [
      (nil, "books", true, nil, true, false),
      (nil, "books", false, ["people", "crm", "compliance"], true, false),
      (nil, "people", true, nil, true, false),
      (nil, "people", false, ["books", "crm", "compliance"], true, false),
      (nil, "crm", true, nil, true, false),
      (nil, "crm", false, ["books", "people", "compliance"], true, false),
      (nil, "compliance", true, nil, true, false),
      (nil, "compliance", false, ["books", "people", "crm"], true, false),
      ([], "books", true, ["books"], false, false),
      ([], "books", false, [], false, false),
      ([], "people", true, ["people"], false, false),
      ([], "people", false, [], false, false),
      ([], "crm", true, ["crm"], false, false),
      ([], "crm", false, [], false, false),
      ([], "compliance", true, ["compliance"], false, false),
      ([], "compliance", false, [], false, false),
      (["books"], "books", true, ["books"], true, false),
      (["books"], "books", false, [], true, false),
      (["books"], "people", true, ["books", "people"], false, false),
      (["books"], "people", false, ["books"], false, false),
      (["books"], "crm", true, ["books", "crm"], false, false),
      (["books"], "crm", false, ["books"], false, false),
      (["books"], "compliance", true, ["books", "compliance"], false, false),
      (["books"], "compliance", false, ["books"], false, false),
      (["books", "tasks"], "books", true, ["books", "tasks"], true, false),
      (["books", "tasks"], "books", false, [], true, false),
      (["books", "tasks"], "people", true, ["books", "people", "tasks"], false, false),
      (["books", "tasks"], "people", false, ["books", "tasks"], false, false),
      (["books", "tasks"], "crm", true, ["books", "crm", "tasks"], false, false),
      (["books", "tasks"], "crm", false, ["books", "tasks"], false, false),
      (["books", "tasks"], "compliance", true, ["books", "compliance", "tasks"], false, false),
      (["books", "tasks"], "compliance", false, ["books", "tasks"], false, false),
      (["tasks"], "books", true, ["books", "people", "crm", "compliance", "tasks"], true, true),
      (["tasks"], "books", false, ["people", "crm", "compliance", "tasks"], true, true),
      (["tasks"], "people", true, ["books", "people", "crm", "compliance", "tasks"], true, true),
      (["tasks"], "people", false, ["books", "crm", "compliance", "tasks"], true, true),
      (["tasks"], "crm", true, ["books", "people", "crm", "compliance", "tasks"], true, true),
      (["tasks"], "crm", false, ["books", "people", "compliance", "tasks"], true, true),
      (["tasks"], "compliance", true, ["books", "people", "crm", "compliance", "tasks"], true, true),
      (["tasks"], "compliance", false, ["books", "people", "crm", "tasks"], true, true),
    ]
    for (chosen, app, on, next, shows, elsewhere) in cases {
      #expect(CompanyLinks.toggle(chosen, app, on: on) == next, "\(String(describing: chosen)) \(app) \(on)")
      #expect(CompanyLinks.showsIn(chosen, app) == shows)
      #expect(CompanyLinks.chosenElsewhereOnly(chosen) == elsewhere)
    }
  }

  @Test func problems() {
    #expect(CompanyLinks.problem(.object(["label": .string(" "), "url": .string("a.com")])) == "Give the link a name.")
    #expect(
      CompanyLinks.problem(.object(["label": .string("Tasks"), "url": .string("intranet")]))
        == "Enter a web address, like https://tasks.example.com.")
    #expect(
      CompanyLinks.problem(.object(["label": .string("Tasks"), "url": .string("a.com"), "apps": .array([])]))
        == "Choose at least one app for the link.")
    #expect(CompanyLinks.problem(.object(["label": .string("Tasks"), "url": .string("a.com")])) == nil)
    #expect(
      CompanyLinks.clean(.object(["label": .string(" Tasks "), "url": .string("a.com")]))
        == .object(["label": .string("Tasks"), "labelAr": .string(""), "url": .string("https://a.com/")]))
  }

  /// `sidebarLinks`, `linkSections` and `initialsOf`, as the web's code worked them out.
  @Test func shownInAPlace() {
    let links: [JSONValue] = [
      ["id": "a", "label": " Portal ", "labelAr": "", "url": "portal.example.com", "apps": ["people"]],
      [
        "id": "b", "label": "Deema", "labelAr": "ديما", "url": "https://deema.example.com", "section": "integrations",
        "preset": "deema", "apps": ["books", "crm"],
      ],
      ["id": "c", "label": "", "url": "https://x.com"],
      ["id": "d", "label": "Bad", "url": "javascript:alert(1)"],
      ["id": "e", "label": "Newer", "url": "https://n.example.com", "section": "other", "preset": "nope", "apps": ["future"]],
      ["id": "f", "label": "None", "url": "https://none.example.com", "apps": []],
    ]
    func ids(_ open: [String]?) -> ([String], [String]) {
      let sections = CompanyLinks.sections(CompanyLinks.shown(links, open: open))
      return (sections.links.map { ($0["id"]?.string ?? "") }, sections.integrations.map { ($0["id"]?.string ?? "") })
    }
    #expect(ids(nil) == (["a", "e", "f"], ["b"]))
    #expect(ids(["sales"]) == (["e", "f"], ["b"]))
    #expect(ids(["people"]) == (["a", "e", "f"], []))
    #expect(ids(["crm", "compliance"]) == (["e", "f"], ["b"]))
    let all = CompanyLinks.shown(links)
    #expect(all.map { ($0["label"]?.string ?? "") } == ["Portal", "Deema", "Newer", "None"])
    #expect(all.map { ($0["url"]?.string ?? "") } == [
      "https://portal.example.com/", "https://deema.example.com/", "https://n.example.com/",
      "https://none.example.com/",
    ])
    #expect(all.map { $0["section"]?.string } == [nil, "integrations", nil, nil])
    #expect(all.map { $0["preset"]?.string } == [nil, "deema", nil, nil])
    let names = ["Deema", "my portal site", "  ", "ديما تالي", "émile zola", "x"]
    #expect(names.map(CompanyLinks.initials) == ["D", "MS", "?", "د\u{200C}ت", "ÉZ", "X"])
  }
}
