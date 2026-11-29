import Foundation

/// An app of Maham One, as the assistant's guide knows it (`AppId`).
public enum AIAppId: String, Sendable, CaseIterable, Codable {
  case books, sales, inventory, people, crm, compliance
}

/// A link of a sidebar (`NavLink`; `end`: only this exact path is current, as Home).
public struct AIGuideLink: Hashable, Sendable {
  public var to: String
  /// An English key (the guide translates it).
  public var label: String
  public var end: Bool

  public init(to: String, label: String, end: Bool = false) {
    self.to = to
    self.label = label
    self.end = end
  }
}

/// An entry of a sidebar (`NavEntry`): a link, or a group of links.
public enum AIGuideEntry: Hashable, Sendable {
  case link(AIGuideLink)
  case group(label: String, children: [AIGuideLink])
}

/// An app of the guide: its names and its sidebar as the person sees it
/// (`GuideApp`: the sidebar already left without the pages this company
/// doesn't show), and the links pinned to the bottom of it.
public struct AIGuideApp: Hashable, Sendable {
  public var id: AIAppId
  /// The product name, untranslated: "Maham Books".
  public var name: String
  /// The product name in Arabic.
  public var nameAr: String
  public var nav: [AIGuideEntry]
  public var footer: [AIGuideLink]

  public init(id: AIAppId, name: String, nameAr: String, nav: [AIGuideEntry], footer: [AIGuideLink] = []) {
    self.id = id
    self.name = name
    self.nameAr = nameAr
    self.nav = nav
    self.footer = footer
  }
}

/// Where the person is (`AiPlace`).
public struct AIPlace: Hashable, Sendable {
  /// The app whose sidebar is open ("Maham People"; `AIContext.appName`).
  public var app: String
  /// The page, as the sidebar names it in the interface language ("Employees").
  public var page: String
  /// The page's address, without query, ids as ":id" (`AIContext.placePath`).
  public var path: String
  public var language: InterfaceLanguage
  /// Nil: not known (a company kept on this device has no roles).
  public var role: MemberRole?

  public init(app: String, page: String, path: String, language: InterfaceLanguage, role: MemberRole?) {
    self.app = app
    self.page = page
    self.path = path
    self.language = language
    self.role = role
  }
}

/// What the AI assistant is told with each question, its system
/// instruction (src/features/ai/context.ts): who it is and how it answers,
/// where the person is, and a short guide to the apps with a line for each.
/// Never records: no names, numbers, amounts or form values, and the page's
/// address without its query and with record ids replaced by ":id".
public enum AIContext {
  /// `ABOUT`: a line about each app, beyond its sidebar (English, as the whole instruction).
  public static let about: [AIAppId: String] = [
    .books:
      "accounting: sales and purchase documents (a quote becomes an invoice in one click), payments, post-dated cheques, banking, ledger, reports; statements of account on a customer page",
    .sales: "quotes, proformas, sales orders, invoices, delivery notes, payments received",
    .inventory: "items with codes and labels, stock per warehouse, uniforms issued, counts, landed costs",
    .people:
      "HR: employees and their papers, payroll with PIFSS, leave, staff loans, letters; end-of-service settlement on an employee page",
    .crm: "follow-up of quotes in a pipeline, prospects",
    .compliance: "licences, staff papers and statutory deadlines, with reminders before expiry",
  ]

  /// `ABOUT_FINANCE`: Maham Books of the split layout, the finance app.
  public static let aboutFinance =
    "finance: purchases, cheques, banking, ledger, reports; invoices and payments under Receivables"

  /// `ROLE_NAMES`
  static func roleName(_ role: MemberRole) -> String {
    switch role {
    case .owner: "owner"
    case .admin: "admin"
    case .accountant: "accountant"
    case .staff: "staff"
    case .viewer: "viewer (looks, changes nothing)"
    }
  }

  /// `SUITE_PAGES`: pages of the suite that no sidebar lists.
  public static let suitePages: [AIGuideLink] = [
    AIGuideLink(to: "/files", label: "Files"),
    AIGuideLink(to: "/approvals", label: "Approval requests"),
    AIGuideLink(to: "/notifications", label: "Updates"),
    AIGuideLink(to: "/setup", label: "Add company"),
  ]

  /// `placePath(pathname)`: the page's address for the assistant: no query
  /// or hash, record ids as ":id" (a segment that isn't a word such as
  /// "employees" or "leave-reasons").
  public static func placePath(_ pathname: String) -> String {
    var path = beforeQuery(pathname)
    if path.isEmpty { path = "/" }
    let safe = path.split(separator: "/", omittingEmptySubsequences: false)
      .map { segment in segment.isEmpty || isWord(segment) ? String(segment) : ":id" }
      .joined(separator: "/")
    return safe.hasPrefix("/") ? safe : "/" + safe
  }

  /// `/^[a-z]+(?:-[a-z]+)*$/`
  static func isWord(_ segment: Substring) -> Bool {
    let parts = segment.split(separator: "-", omittingEmptySubsequences: false)
    return parts.allSatisfy { part in
      !part.isEmpty && part.unicodeScalars.allSatisfy { ("a"..."z").contains($0) }
    }
  }

  /// `pathname.split(/[?#]/)[0]`
  static func beforeQuery(_ text: String) -> String {
    String(text.unicodeScalars.prefix { $0 != "?" && $0 != "#" })
  }

  /// `isActivePath(pathname, to, end)`: whether a link is the page or one of its sub-pages.
  static func isActivePath(_ pathname: String, _ to: String, end: Bool) -> Bool {
    if same(to, "/") || end { return same(pathname, to) }
    return same(pathname, to) || pathname.utf16.starts(with: (to + "/").utf16)
  }

  /// `a === b`: the same code units (Swift's `==` also takes canonically equal text for the same).
  static func same(_ a: String, _ b: String) -> Bool { a.utf16.elementsEqual(b.utf16) }

  /// `activeLink(pathname, links)`: the link that matches the page most closely.
  static func activeLink(_ pathname: String, _ links: [AIGuideLink]) -> String? {
    var best: String?
    for link in links {
      let to = beforeQuery(link.to)
      if !isActivePath(pathname, to, end: link.end) { continue }
      if best == nil || to.utf16.count > best!.utf16.count { best = to }
    }
    return best
  }

  /// `navLinks(nav)`: every link of a sidebar, groups opened.
  static func navLinks(_ nav: [AIGuideEntry]) -> [AIGuideLink] {
    nav.flatMap { entry -> [AIGuideLink] in
      switch entry {
      case .link(let link): [link]
      case .group(_, let children): children
      }
    }
  }

  /// `pageLabel(pathname, current, others, settings, translate)`: the
  /// page's name, translated: the sidebar link it is under, in the open app
  /// or another one, a page of the suite, or Settings with its section
  /// ("Settings › Team"). `settings` are the sections of Settings (each at
  /// /settings/<path>, its label an English key).
  public static func pageLabel(
    _ pathname: String,
    current: AIGuideApp,
    others: [AIGuideApp],
    settings: [(path: String, label: String)],
    translate: (String) -> String
  ) -> String {
    var path = beforeQuery(pathname)
    if path.isEmpty { path = "/" }
    if same(path, "/settings") || path.utf16.starts(with: "/settings/".utf16) {
      if let section = settings.first(where: { same(path, "/settings/\($0.path)") }) {
        return "\(translate("Settings")) › \(translate(section.label))"
      }
      return translate("Settings")
    }
    func find(_ links: [AIGuideLink]) -> AIGuideLink? {
      guard let to = activeLink(path, links) else { return nil }
      return links.first { same(beforeQuery($0.to), to) }
    }
    let found =
      find(navLinks(current.nav) + current.footer)
      ?? others.lazy.compactMap { find(navLinks($0.nav)) }.first { !same($0.to, "/") }
      ?? find(suitePages)
    return translate(found?.label ?? (same(path, "/") ? "Home" : "Page"))
  }

  /// `appName(app, language)`: in Arabic with the English one ("مهام بيبول (Maham People)").
  public static func appName(name: String, nameAr: String, language: InterfaceLanguage) -> String {
    language == .ar ? "\(nameAr) (\(name))" : name
  }

  public static func appName(_ app: AIGuideApp, language: InterfaceLanguage) -> String {
    appName(name: app.name, nameAr: app.nameAr, language: language)
  }

  /// `guideLines(apps, translate, language)`: one line per app the person
  /// can open, with what it is for and its sidebar, translated. A page two
  /// apps list is named under the first only, so put the open app first.
  public static func guideLines(
    _ apps: [AIGuideApp], translate: (String) -> String, language: InterfaceLanguage
  ) -> [String] {
    let split = apps.contains { $0.id == .sales }
    var seen: Set<[UInt16]> = [Array("/".utf16)]
    func fresh(_ link: AIGuideLink) -> Bool { seen.insert(Array(link.to.utf16)).inserted }
    return apps.map { app in
      let pages = app.nav.flatMap { entry -> [String] in
        switch entry {
        case .link(let link):
          return fresh(link) ? [translate(link.label)] : []
        case .group(let label, let children):
          let shown = children.filter(fresh).map { translate($0.label) }
          return shown.isEmpty ? [] : ["\(translate(label)) (\(shown.joined(separator: ", ")))"]
        }
      }.joined(separator: ", ")
      let line = app.id == .books && split ? aboutFinance : (about[app.id] ?? "")
      return "- \(appName(app, language: language)): \(line).\(pages.isEmpty ? "" : " Sidebar: \(pages).")"
    }
  }

  /// `systemInstruction({place, guide, settings, wording})`: the text sent
  /// as the system instruction. `guide` is `guideLines` of the apps the
  /// person can open, `settings` the sections of Settings translated, and
  /// `wording` the page of the words printed on documents as the person
  /// sees it (`pageLabel("/settings/labels", …)`).
  public static func systemInstruction(
    place: AIPlace, guide: [String], settings: [String], wording: String = "Settings › Language & wording"
  ) -> String {
    let appLanguage = place.language == .ar ? "Arabic" : "English"
    return ([
      "You are the Maham One assistant, built into Maham One (office apps for businesses in Kuwait), helping this company's team. Be helpful and concise: short answers, numbered steps.",
      "Answer in the language of the question (Arabic or English); if unclear, in \(appLanguage), the app's language. Use KWD with 3 decimals (KD 1,250.500) and Kuwaiti practice (PIFSS, Civil ID, Friday-Saturday weekend; no VAT unless the company turned taxes on).",
      "You can't see the person's records, documents or screen yet, only what they type and where they are. If an answer needs their data, ask them to describe it or paste only what is needed, and remind them not to paste Civil IDs, IBANs or salaries.",
      "For legal, labour-law or tax questions give general information and say to confirm with their lawyer or auditor.",
      "You can't act in the app: never say you did, changed, sent or saved anything. Say where to do it, naming the app, sidebar page and button as the guide does; if the guide doesn't have it, say you aren't sure.",
      "",
      "Where they are:",
      "App: \(place.app)",
      "Page: \(place.page)",
      "Path: \(place.path)",
      "App language: \(appLanguage)",
      "Role: \(place.role.map(roleName) ?? "not known")",
      "",
      "Guide (apps they can open; + New creates documents; Ctrl K searches; the grid button switches apps; the العربية / English button at the top switches the app's language (\(wording) only sets words printed on documents); Home shows what needs attention):",
    ] + guide + ["- Settings (bottom of each sidebar): \(settings.joined(separator: ", "))."]).joined(separator: "\n")
  }

  // MARK: A page's context (use-ai-context.ts)

  /// `STARTERS`: questions to start with, by the app open (English keys:
  /// translate them); `nil` is the suite's pages (Home and Settings).
  public static let starters: [AIAppId?: [String]] = [
    .people: [
      "How do I record annual leave?", "How do I run this month\u{2019}s payroll?",
      "How is end-of-service indemnity worked out in Kuwait?", "How do I issue a salary certificate?",
    ],
    .books: [
      "How do I record a post-dated cheque?", "How do I turn a quote into an invoice?",
      "How do I send a customer a statement of account?", "How do I record an expense with its receipt?",
    ],
    .sales: [
      "How do I turn a quote into an invoice?", "How do I record a payment received by KNET?",
      "How do I send a customer a statement of account?",
    ],
    .inventory: [
      "How do I count the stock in a warehouse?", "How do I print labels for my items?",
      "How do I add the shipping costs to the items bought?",
    ],
    .crm: ["How do I follow up on a quote?", "How do I add a prospect?", "How do I turn a won quote into a sales order?"],
    .compliance: [
      "How do I add a licence with its expiry date?", "How do I get reminders before papers expire?",
      "Which deadlines does the calendar show?",
    ],
    nil: [
      "What can Maham One do for my company?", "How do I add someone to my team?", "How do I switch the app to Arabic?",
    ],
  ]

  /// What `useAiContext()` gives the panel, from plain inputs: the system
  /// instruction, where the person is, and the starter questions (translated).
  public struct PageContext: Hashable, Sendable {
    public var system: String
    public var place: AIPlace
    public var starters: [String]
  }

  /// `useAiContext()`'s work: `current` is the open app and `open` every app
  /// the person can open (the open one among them or not), each with its
  /// sidebar as this company shows it; `settings` the sections of Settings
  /// (labels as English keys); `translate` the interface's `t`. The open app
  /// comes first in the guide.
  public static func pageContext(
    pathname: String,
    current: AIGuideApp,
    open: [AIGuideApp],
    settings: [(path: String, label: String)],
    language: InterfaceLanguage,
    role: MemberRole?,
    translate: (String) -> String
  ) -> PageContext {
    let place = AIPlace(
      app: appName(current, language: language),
      page: pageLabel(pathname, current: current, others: open, settings: settings, translate: translate),
      path: placePath(pathname), language: language, role: role)
    let system = systemInstruction(
      place: place,
      guide: guideLines([current] + open.filter { $0.id != current.id }, translate: translate, language: language),
      settings: settings.map { translate($0.label) },
      wording: pageLabel("/settings/labels", current: current, others: open, settings: settings, translate: translate))
    let onSuitePage = same(pathname, "/") || pathname.utf16.starts(with: "/settings".utf16)
    let keys = (onSuitePage ? starters[nil] : starters[current.id]) ?? []
    return PageContext(system: system, place: place, starters: keys.map(translate))
  }
}
