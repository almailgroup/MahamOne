import Foundation
import Testing

@testable import MahamKit

/// The web's own answers (AIWebCases, from src/features/ai under vitest)
/// for the same inputs: every text cleaned with and without the company's
/// values, the last check, request bodies, errors and their messages, and
/// the system instruction built from the real apps' sidebars.
@Suite("AI parity with the web")
struct AIParityTests {
  static func known(_ name: String) -> [AIKnownValue] {
    (AIWebCases["known"][name]?.array ?? []).map {
      AIKnownValue(value: $0[0]?.string ?? "", kind: AIHiddenKind(rawValue: $0[1]?.string ?? "") ?? .id)
    }
  }

  static func hidden(_ text: String) -> [AIHiddenKind: Int] {
    var out: [AIHiddenKind: Int] = [:]
    for pair in text.split(separator: ",") {
      let parts = pair.split(separator: ":")
      out[AIHiddenKind(rawValue: String(parts[0]))!] = Int(parts[1])!
    }
    return out
  }

  static let texts = (AIWebCases["texts"].array ?? []).map { $0.string ?? "" }

  /// One text's web result: [text or null when unchanged, "kind:count,…", holds 0/1].
  func check(_ text: String, _ result: [JSONValue], known: [AIKnownValue], language: InterfaceLanguage = .en) {
    let scrubbed = AIPrivacy.scrubText(text, known: known, language: language)
    let hidden = Self.hidden(result[1].string ?? "")
    let expected = AIScrubbed(
      text: result[0].string ?? text, hidden: hidden, count: hidden.values.reduce(0, +))
    #expect(scrubbed == expected, "\(text.debugDescription)")
    #expect(AIPrivacy.holdsPrivate(text, known: known) == (result[2].int == 1), "holds: \(text.debugDescription)")
  }

  @Test("cleans every text as the web does, with and without the company's values")
  func scrub() {
    #expect(Self.texts.count > 200)
    for name in ["none", "company"] {
      let results = AIWebCases["scrub"][name]?.array ?? []
      #expect(results.count == Self.texts.count)
      let known = Self.known(name)
      for (text, result) in zip(Self.texts, results) { check(text, result.array ?? [], known: known) }
    }
    // The other sets of values: where they change anything, the web's answer; elsewhere, as with none.
    let none = AIWebCases["scrub"]["none"]?.array ?? []
    for name in ["short", "dupes"] {
      let known = Self.known(name)
      var differ: [Int: [JSONValue]] = [:]
      for row in AIWebCases["scrub"][name]?.array ?? [] {
        let items = row.array ?? []
        differ[items[0].int ?? -1] = Array(items.dropFirst())
      }
      for (index, text) in Self.texts.enumerated() {
        check(text, differ[index] ?? none[index].array ?? [], known: known)
      }
    }
  }

  @Test("the placeholders of texts as Arabic as English are in the interface's language")
  func interfaceLanguage() {
    let company = AIWebCases["scrub"]["company"]?.array ?? []
    var arabic: [Int: JSONValue] = [:]
    for row in AIWebCases["scrubAr"].array ?? [] { arabic[row[0]?.int ?? -1] = row[1] }
    #expect(!arabic.isEmpty)
    for (index, text) in Self.texts.enumerated() {
      var result = company[index].array ?? []
      if let changed = arabic[index] { result[0] = changed }
      let scrubbed = AIPrivacy.scrubText(text, known: Self.known("company"), language: .ar)
      #expect(scrubbed.text == (result[0].string ?? text), "\(text.debugDescription)")
    }
  }

  @Test("folds values as the web does")
  func folds() {
    for row in AIWebCases["folds"].array ?? [] {
      #expect(AIPrivacy.foldValue(row[0]?.string ?? "") == row[1]?.string, "\(row)")
    }
  }

  @Test("builds the web's request bodies, and refuses what it refuses")
  func bodies() throws {
    for row in AIWebCases["bodies"].array ?? [] {
      let messages = (row["messages"]?.array ?? []).map {
        AIMessage(role: AIMessage.Role(rawValue: $0["role"]?.string ?? "")!, text: $0["text"]?.string ?? "")
      }
      let known = Self.known(row["known"]?.string ?? "none")
      if let code = row["error"]?.string {
        #expect(throws: AIError.self) { try AIChat.requestBody(messages: messages, system: row["system"]?.string ?? "", known: known) }
        do {
          _ = try AIChat.requestBody(messages: messages, system: row["system"]?.string ?? "", known: known)
        } catch let error as AIError {
          #expect(error.code.rawValue == code)
        }
      } else {
        let body = try AIChat.requestBody(messages: messages, system: row["system"]?.string ?? "", known: known)
        #expect(body == row["body"])
        // The bytes sent read back as the same JSON.
        #expect(try JSONValue.parse(body.data()) == row["body"])
      }
    }
  }

  @Test("reads the web's errors from answers")
  func errors() {
    for row in AIWebCases["errors"].array ?? [] {
      let items = row.array ?? []
      let body = items[0].string.flatMap { try? JSONValue.parse(Data($0.utf8)) }
      let error = AIError.from(body: body, status: items[1].int, retryAfter: items[2].string)
      let label = "\(items[0]) \(items[1]) \(items[2])"
      #expect(error.code.rawValue == items[3].string, "\(label)")
      // A status that isn't a whole number isn't kept (450.5 in the web's).
      #expect(error.status == items[4].int, "\(label)")
      #expect(error.detail == items[5].string, "\(label)")
      #expect(error.retryAfter == items[6].int, "\(label)")
    }
  }

  @Test("says what the web says for each error, in the iPhone app's words where the web's speak of the website")
  func messages() {
    for row in AIWebCases["messages"].array ?? [] {
      let items = row.array ?? []
      let code = AIError.Code(rawValue: items[0].string ?? "")!
      let error = AIError(code, retryAfter: items[2].int, detail: items[1].string)
      let (key, vars) = error.messageKey
      #expect(I18n.interpolate(key, vars) == (AIError.iPhoneWords[code] ?? items[3].string), "\(row)")
    }
    // Neither sends the person to the website's page or app.
    for words in AIError.iPhoneWords.values {
      #expect(!words.contains("Reload the page") && !words.contains("the app at mahamone.com"))
    }
    for row in AIWebCases["waits"].array ?? [] {
      let items = row.array ?? []
      #expect(AIError.retryAfterSeconds(items[0].string, message: items[1].string) == items[2].int, "\(row)")
    }
  }

  // MARK: The system instruction

  static func apps(_ key: String) -> [AIGuideApp] {
    func link(_ value: JSONValue) -> AIGuideLink {
      AIGuideLink(to: value["to"]?.string ?? "", label: value["label"]?.string ?? "", end: value["end"]?.bool ?? false)
    }
    return (AIWebCases["context"][key]?.array ?? []).map { app in
      AIGuideApp(
        id: AIAppId(rawValue: app["id"]?.string ?? "")!,
        name: app["name"]?.string ?? "",
        nameAr: app["nameAr"]?.string ?? "",
        nav: (app["nav"]?.array ?? []).map { entry in
          entry["kind"]?.string == "group"
            ? .group(label: entry["label"]?.string ?? "", children: (entry["children"]?.array ?? []).map(link))
            : .link(link(entry))
        },
        footer: (app["footer"]?.array ?? []).map(link))
    }
  }

  static let classic = apps("apps")
  static let split = apps("splitApps")
  static let sections = (AIWebCases["context"]["sections"]?.array ?? []).map {
    (path: $0[0]?.string ?? "", label: $0[1]?.string ?? "")
  }

  static func translate(_ name: String?) -> (String) -> String {
    name == "marked" ? { "«\($0)»" } : { $0 }
  }

  @Test("writes the guide's lines as the web does")
  func guides() {
    let guides = AIWebCases["context"]["guides"]?.array ?? []
    #expect(guides.count >= 8)
    for guide in guides {
      let all = guide["layout"]?.string == "classic" ? Self.classic : Self.split
      let apps = guide["order"]?.array.map { $0.map { all[$0.int ?? 0] } } ?? all
      let language = InterfaceLanguage(rawValue: guide["language"]?.string ?? "en")!
      let lines = AIContext.guideLines(apps, translate: Self.translate(guide["translate"]?.string), language: language)
      #expect(lines == (guide["lines"]?.array ?? []).map { $0.string ?? "" }, "\(guide["layout"]!) \(language)")
    }
  }

  @Test("names each page as the web does")
  func labels() {
    let paths = (AIWebCases["context"]["paths"]?.array ?? []).map { $0.string ?? "" }
    for row in AIWebCases["context"]["labels"]?.array ?? [] {
      let items = row.array ?? []
      let apps = items[0].int == 0 ? Self.classic : Self.split
      let current = apps[items[1].int ?? 0]
      let path = paths[items[2].int ?? 0]
      let label = AIContext.pageLabel(
        path, current: current, others: apps, settings: Self.sections,
        translate: Self.translate(items[3].int == 1 ? "marked" : "same"))
      #expect(label == items[4].string, "\(current.name) \(path)")
    }
    for row in AIWebCases["context"]["placePaths"]?.array ?? [] {
      #expect(AIContext.placePath(row[0]?.string ?? "") == row[1]?.string, "\(row)")
    }
  }

  @Test("writes the web's system instruction")
  func systems() {
    let systems = AIWebCases["context"]["systems"]?.array ?? []
    #expect(systems.count == 4)
    for system in systems {
      let place = system["place"]!
      let language = InterfaceLanguage(rawValue: place["language"]?.string ?? "en")!
      let apps = system["layout"]?.string == "classic" ? Self.classic : Self.split
      let translate = Self.translate(language == .ar ? "marked" : "same")
      let guide = AIContext.guideLines(apps, translate: translate, language: language)
      let settings = Self.sections.map { translate($0.label) }
      let aiPlace = AIPlace(
        app: place["app"]?.string ?? "", page: place["page"]?.string ?? "", path: place["path"]?.string ?? "",
        language: language, role: place["role"]?.string.flatMap(MemberRole.init(rawValue:)))
      let text: String
      if let wording = system["wording"]?.string {
        #expect(
          AIContext.pageLabel("/settings/labels", current: apps[0], others: apps, settings: Self.sections, translate: translate)
            == wording)
        text = AIContext.systemInstruction(place: aiPlace, guide: guide, settings: settings, wording: wording)
      } else {
        text = AIContext.systemInstruction(place: aiPlace, guide: guide, settings: settings)
      }
      #expect(text == system["text"]?.string, "\(place)")
    }
  }
}
