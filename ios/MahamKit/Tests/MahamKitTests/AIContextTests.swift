import Foundation
import Testing

@testable import MahamKit

/// src/features/ai/context.test.tsx: what the AI assistant is told: who it
/// is, where the person is and a guide to the apps (the web's real sidebars,
/// from AIWebCases), and never anything of a record.
@Suite("AI system instruction")
struct AIContextTests {
  static let classic = AIParityTests.classic
  static let split = AIParityTests.split
  static let sections = AIParityTests.sections

  static func place(
    language: InterfaceLanguage = .en, role: MemberRole? = .owner
  ) -> AIPlace {
    AIPlace(app: "Maham People", page: "Leave", path: "/payroll/leave", language: language, role: role)
  }

  @Test("says who the assistant is, how it answers and what it can’t do")
  func instruction() {
    let text = AIContext.systemInstruction(
      place: Self.place(), guide: AIContext.guideLines(Self.classic, translate: { $0 }, language: .en),
      settings: Self.sections.map(\.label))
    for words in [
      "Maham One assistant", "concise", "language of the question", "KWD", "can't see the person's records",
      "not to paste Civil IDs, IBANs or salaries", "confirm with their lawyer or auditor", "never say you did",
      "App: Maham People", "Page: Leave", "Path: /payroll/leave", "App language: English", "Role: owner",
      "- Maham People: HR", "Leave reasons", "- Maham Books: accounting", "Sales (Clients, Quotes",
      "- Settings (bottom of each sidebar): Company profile", "AI assistant",
      "the العربية / English button at the top switches the app's language",
      "(Settings › Language & wording only sets words printed on documents)",
    ] {
      #expect(text.contains(words), "\(words)")
    }
    #expect(
      AIContext.systemInstruction(place: Self.place(role: nil), guide: [], settings: []).contains("Role: not known"))
    #expect(
      AIContext.systemInstruction(place: Self.place(language: .ar, role: .viewer), guide: [], settings: [])
        .contains("App language: Arabic\nRole: viewer (looks, changes nothing)"))
  }

  @Test("stays under 3 KB with every app and page, in both layouts and languages")
  func size() {
    let arabic = { (key: String) in
      String(String.UnicodeScalarView(key.unicodeScalars.map { ("a"..."z").contains($0) || ("A"..."Z").contains($0) ? "ب" : $0 }))
    }
    for apps in [Self.classic, Self.split] {
      let english = AIContext.systemInstruction(
        place: Self.place(), guide: AIContext.guideLines(apps, translate: { $0 }, language: .en),
        settings: Self.sections.map(\.label))
      #expect(english.utf8.count < 3 * 1024)
      // Arabic letters take two bytes each: measured in characters (UTF-16, as the web).
      let inArabic = AIContext.systemInstruction(
        place: Self.place(language: .ar), guide: AIContext.guideLines(apps, translate: arabic, language: .ar),
        settings: Self.sections.map { arabic($0.label) })
      #expect(inArabic.utf16.count < 3 * 1024)
    }
  }

  @Test("names the split layout’s Books as the finance app, and the apps in Arabic")
  func names() {
    let lines = AIContext.guideLines(Self.split, translate: { $0 }, language: .en)
    #expect(lines.first { $0.hasPrefix("- Maham Books") }?.contains("finance") == true)
    #expect(lines.first { $0.hasPrefix("- Maham Sales") }?.contains("quotes") == true)
    let people = Self.classic.first { $0.id == .people }!
    #expect(AIContext.guideLines([people], translate: { $0 }, language: .ar)[0].hasPrefix("- مهام بيبول (Maham People):"))
    #expect(AIContext.appName(people, language: .en) == "Maham People")
  }

  @Test("where the person is: the address without query, with ids as :id")
  func placePath() {
    #expect(AIContext.placePath("/employees/8c1c7f70-6f1d-4d0e-a3a5-6f0c1c0b9a11/edit") == "/employees/:id/edit")
    #expect(AIContext.placePath("/invoices?status=void&q=Customer") == "/invoices")
    #expect(AIContext.placePath("/reports/profit-and-loss") == "/reports/profit-and-loss")
    #expect(AIContext.placePath("/vat/2026-01-01") == "/vat/:id")
    #expect(AIContext.placePath("/people/letters/templates/default%3Aco%3Asalary_certificate") == "/people/letters/templates/:id")
    #expect(AIContext.placePath("/") == "/")
  }

  @Test("the page as the sidebar names it")
  func pageLabel() {
    let people = Self.classic.first { $0.id == .people }!
    let books = Self.classic.first { $0.id == .books }!
    func label(_ path: String, _ current: AIGuideApp = people) -> String {
      AIContext.pageLabel(path, current: current, others: Self.classic, settings: Self.sections, translate: { $0 })
    }
    #expect(label("/payroll/leave") == "Leave")
    #expect(label("/payroll/runs/r1") == "Payroll")
    #expect(label("/employees/e1/settlement") == "Employees")
    #expect(label("/people") == "Overview")
    #expect(label("/") == "Home")
    #expect(label("/invoices/x") == "Invoices")
    #expect(label("/notifications") == "Updates")
    #expect(label("/settings/team") == "Settings › Team")
    #expect(label("/settings/ai") == "Settings › AI assistant")
    #expect(label("/nowhere") == "Page")
    #expect(label("/invoices", books) == "Invoices")
  }

  @Test("a page's context, as useAiContext builds it: the open app first, starters by app")
  func pageContext() {
    let people = Self.classic.first { $0.id == .people }!
    let marked = { (key: String) in "«\(key)»" }
    let context = AIContext.pageContext(
      pathname: "/employees/e1/edit?copy=1", current: people, open: Self.classic, settings: Self.sections,
      language: .ar, role: .admin, translate: marked)
    #expect(
      context.place
        == AIPlace(app: "مهام بيبول (Maham People)", page: "«Employees»", path: "/employees/:id/edit", language: .ar, role: .admin))
    let others = Self.classic.filter { $0.id != .people }
    #expect(
      context.system
        == AIContext.systemInstruction(
          place: context.place, guide: AIContext.guideLines([people] + others, translate: marked, language: .ar),
          settings: Self.sections.map { marked($0.label) }, wording: "«Settings» › «Language & wording»"))
    #expect(context.system.contains("(«Settings» › «Language & wording» only sets words printed on documents)"))
    #expect(context.starters.first == "«How do I record annual leave?»")
    #expect(context.starters.count == 4)
    for path in ["/", "/settings/team", "/settings"] {
      let suite = AIContext.pageContext(
        pathname: path, current: people, open: Self.classic, settings: Self.sections, language: .en, role: nil,
        translate: { $0 })
      #expect(suite.starters.first == "What can Maham One do for my company?", "\(path)")
    }
    #expect(AIContext.starters.count == AIAppId.allCases.count + 1)
  }

  @Test("holds nothing of a record: only what the caller passes")
  func noRecords() {
    // The place is built from the page's address and names only.
    let place = AIPlace(
      app: "Maham People", page: "Employees", path: AIContext.placePath("/employees/emp-8c1c7f70?tab=pay"),
      language: .en, role: .owner)
    let text = AIContext.systemInstruction(
      place: place, guide: AIContext.guideLines(Self.classic, translate: { $0 }, language: .en),
      settings: Self.sections.map(\.label))
    #expect(text.contains("Path: /employees/:id\n"))
    #expect(!text.contains("emp-8c1c7f70"))
    #expect(!text.contains("tab=pay"))
  }
}
