import MahamKit
import SwiftUI

/// Search on a phone (`src/features/search/command-palette.tsx`), full
/// screen: a 56pt input row with a slate-200 line below, the `Search` icon,
/// "Cancel" in primary-700; sections with 12pt slate-500 labels; rows at
/// least 44pt, the icon in a 32pt slate-100 tile, an amount at the end, the
/// first result on primary-50. It finds the apps, pages, reports, settings
/// and shortcuts, what can be created, the company's records on this iPhone
/// (clients, vendors, items, employees, documents, payments, papers,
/// expenses, fixed assets, security cheques and files) and the employees of
/// the other companies switched on for the search across companies; never
/// payroll or people data for those who don't see People. What is typed is
/// matched off the main thread once typing pauses (`SearchSources.swift`).
/// "Cancel" is a Liquid Glass button.
struct SearchScreen: View {
  let onClose: () -> Void
  /// An item picked: its dialog opens over the items' list (`onOpenItem`).
  let onOpenItem: (String) -> Void
  @Environment(SuiteState.self) private var suite
  @Environment(ShellRouter.self) private var router
  @Environment(AppModel.self) private var model
  @Environment(ShellChrome.self) private var chrome
  @Environment(\.palette) private var palette
  @State private var query = ""
  /// The pages and actions, and what they were made for.
  @State private var catalog = SearchCatalog()
  @State private var catalogFor = ""
  /// What was found, and the query it was found for (shown until the next search is done).
  @State private var found: [SearchSection] = []
  @State private var foundFor = ""
  @FocusState private var focused: Bool
  @AppStorage("maham.search.recent") private var savedRecent = ""

  private var index: SearchRecordIndex { SearchRecordIndex.shared }
  private var elsewhere: SearchElsewhere { SearchElsewhere.shared }

  var body: some View {
    let sections = shownSections
    let format = model.one.format
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        IconView(.search, size: 20).foregroundStyle(palette.slate(400))
        ZStack(alignment: .leading) {
          if query.isEmpty {
            Text(t("Search clients, documents, items or pages…"))
              .foregroundStyle(palette.slate(400))
              .lineLimit(1)
              .allowsHitTesting(false)
          }
          TextField("", text: $query)
            .accessibilityLabel(Text(t("Search")))
            .focused($focused)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .submitLabel(.go)
            .onSubmit {
              if let first = shownSections.first?.entries.first {
                Haptics.play(.selection)
                choose(first)
              }
            }
        }
        .font(.web(16))
        .foregroundStyle(palette.slate(900))
        Button {
          Haptics.play(.close)
          onClose()
        } label: {
          Text(t("Cancel"))
            .font(.web(14, .medium))
            .foregroundStyle(palette.primary(700))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
        }
        .buttonStyle(.webGlass(.capsule))
        .padding(.trailing, -8)
      }
      .padding(.horizontal, 16)
      .frame(minHeight: 56)
      .overlay(alignment: .bottom) { Rectangle().fill(palette.slate(200)).frame(height: 1) }

      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if sections.isEmpty {
            empty
          }
          ForEach(sections) { section in
            Text(section.label)
              .font(.web(12, .semibold))
              .foregroundStyle(palette.slate(500))
              .padding(.horizontal, 12)
              .padding(.top, 12)
              .padding(.bottom, 6)
              .accessibilityAddTraits(.isHeader)
            ForEach(section.entries) { entry in
              row(entry, highlighted: entry.id == sections.first?.entries.first?.id, format: format)
            }
          }
          // Last, whatever was found: Ask AI with what was typed (never the first result).
          if AssistantDay.hasCompany(model) {
            Text(t("AI assistant"))
              .font(.web(12, .semibold))
              .foregroundStyle(palette.slate(500))
              .padding(.horizontal, 12)
              .padding(.top, 12)
              .padding(.bottom, 6)
              .accessibilityAddTraits(.isHeader)
            let asked = query.trimmingCharacters(in: .whitespacesAndNewlines)
            row(
              SearchEntry(
                key: Self.askKey, kind: .action, title: t("Ask AI…"), subtitle: asked.isEmpty ? nil : asked, to: ""),
              highlighted: false, format: format
            )
          }
        }
        .padding(8)
      }
      .scrollDismissesKeyboard(.interactively)
    }
    .background(palette.surface.ignoresSafeArea())
    // The screen first, then the keyboard: making the first one holds the app a while, and the tap
    // that opened search would seem to do nothing until it is ready.
    .task {
      try? await Task.sleep(for: .milliseconds(200))
      // Not when it was closed again meanwhile.
      if !Task.isCancelled, chrome.searchOpen { focused = true }
    }
    // What search knows is made again when the records, the role or the language change.
    .onChange(of: refreshKey, initial: true) { _, _ in refresh() }
    // A pause in the typing, or a new index: search again, off the main thread.
    .task(id: SearchRun(query: query, catalog: catalogFor, records: index.version, elsewhere: elsewhere.version)) {
      await search()
    }
  }

  // MARK: Rows

  private static let askKey = "ai:ask"

  private func row(_ entry: SearchEntry, highlighted: Bool, format: CompanyFormat) -> some View {
    let tile = RoundedRectangle(cornerRadius: WebRadius.sm, style: .continuous)
    return Button {
      Haptics.play(.selection)
      choose(entry)
    } label: {
      HStack(spacing: 12) {
        EmojiIcon(icon(entry), size: 16)
          .foregroundStyle(highlighted ? palette.primary(700) : palette.slate(500))
          .frame(width: 32, height: 32)
          .background(highlighted ? palette.surface : palette.slate(100), in: tile)
          .border(highlighted ? palette.slate(200) : .clear, in: tile)
          .boxShadow(highlighted ? WebShadow.xs : [], in: tile)
        VStack(alignment: .leading, spacing: 0) {
          Text(entry.title).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
          if let subtitle = entry.subtitle, !subtitle.isEmpty {
            Text(subtitle).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The amount, in the company's way (only the rows shown are written).
        if let amount = entry.amount {
          Text(format.money(amount.value, amount.currency))
            .font(.web(14, tabular: true))
            .foregroundStyle(palette.slate(600))
            .lineLimit(1)
            .fixedSize()
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .frame(minHeight: 44)
      .background(
        highlighted ? palette.primary(50) : Color.clear,
        in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(PressedFill(radius: WebRadius.md, color: .slate(50)))
  }

  /// The page's or action's own icon, else its kind's (`KIND_ICONS`).
  private func icon(_ entry: SearchEntry) -> Icon {
    if entry.key == Self.askKey { return .sparkles }
    return catalog.icons[entry.key] ?? SearchLook.icon(entry.kind)
  }

  private var empty: some View {
    let searching = !trimmed.isEmpty
    return VStack(spacing: 4) {
      if searching && index.entries == nil && model.one.hasData {
        // The company's records are being read for search.
        Text(t("Loading…"))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
      } else {
        Text(
          searching
            ? t("Nothing found for “{query}”", ["query": foundFor.isEmpty ? trimmed : foundFor])
            : t("Start typing")
        )
        .font(.web(14, .medium))
        .foregroundStyle(palette.slate(800))
        Text(t("Try a client name, a document number such as INV-0001, or an amount."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
      }
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 24)
    .padding(.vertical, 48)
  }

  // MARK: What is found

  private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

  /// What was found for the query (until the next search is done); before
  /// anything is typed, the items opened last and the quick actions.
  private var shownSections: [SearchSection] {
    trimmed.isEmpty ? idleSections : found
  }

  /// The items opened last that this person still finds, and the quick actions.
  private var idleSections: [SearchSection] {
    _ = index.version
    let people = SearchAccess(suite: suite, model: model).people
    var recent: [SearchEntry] = []
    for key in savedRecent.split(separator: "\n").map(String.init) where recent.count < Self.recentShown {
      guard let entry = catalog.byKey[key] ?? index.byKey[key] else { continue }
      // Items opened before a role change (or by someone else here) stay out too.
      if !people && SearchSources.isPeopleItem(entry) { continue }
      recent.append(entry)
    }
    let quick = SearchCatalog.quickActions.compactMap { catalog.byKey[$0] }
      .filter { entry in !recent.contains { $0.key == entry.key } }
    return [
      SearchSection(id: "recent", label: SearchLook.label(.recent), entries: recent),
      SearchSection(id: "quick", label: t("Quick actions"), entries: quick),
    ].filter { !$0.entries.isEmpty }
  }

  /// `MAX_RECENT`.
  private static let recentShown = 6

  /// Changes whenever what search knows has to be made again.
  private var refreshKey: String {
    let company = model.one.company
    return [
      model.one.companyId ?? "", "\(model.one.revision)", "\(LanguageStore.shared.isArabic)",
      suite.role?.rawValue ?? "", "\(suite.roleKnown)", model.one.copyRole?.rawValue ?? "",
      suite.currentApp(path: router.currentPath).id.rawValue,
      suite.apps.map { "\($0.id.rawValue):\(suite.access($0.id).rawValue)" }.joined(separator: ","),
      "\(company?["registerExtras"]?.bool == true)", "\(company?["fileFinder"]?.bool == true)",
      "\(company?["chequePrinting"]?.bool == true)",
    ].joined(separator: "|")
  }

  /// Makes the pages and actions for the person, and asks for the records'
  /// index and the other companies' employees.
  private func refresh() {
    let access = SearchAccess(suite: suite, model: model)
    let key = refreshKey
    if key != catalogFor {
      let company = model.one.company
      var flags = suite.flags
      // The company's own switches, as the web reads them (`registerExtrasOn`, `fileFinderOn`).
      if company?["registerExtras"]?.bool == true { flags.registerExtras = true }
      if company?["fileFinder"]?.bool == true { flags.fileFinder = true }
      catalog = SearchCatalog.make(
        access, current: suite.currentApp(path: router.currentPath).id, flags: flags,
        chequePrinting: company?["chequePrinting"]?.bool == true)
      catalogFor = key
    }
    index.refresh(model, people: access.people)
    elsewhere.refresh(model)
  }

  /// The best 50 matches of everything search knows (`searchEntries`), by kind.
  private func search() async {
    let text = trimmed
    guard !text.isEmpty else {
      found = []
      foundFor = ""
      return
    }
    // Typing goes on: wait for a pause before looking (a new letter cancels this).
    try? await Task.sleep(for: .milliseconds(120))
    guard !Task.isCancelled else { return }
    let people = SearchAccess(suite: suite, model: model).people
    let lists = [catalog.entries, index.entries ?? [], elsewhere.entries]
    let hits = await Task.detached(priority: .userInitiated) {
      SearchRank.search(lists, text).filter { entry in
        // Never payroll or people data of this company for those who don't see
        // People (other companies' employees are judged by the role there).
        entry.kind == .elsewhere || people || !SearchSources.isPeopleItem(entry)
      }
    }.value
    guard !Task.isCancelled else { return }
    found = SearchLook.sections(hits)
    foundFor = text
  }

  private func choose(_ entry: SearchEntry) {
    if entry.key == Self.askKey {
      let asked = query
      onClose()
      model.ai.open(question: asked)
      return
    }
    if let companyId = entry.companyId, companyId != model.one.companyId {
      // An employee of another company: opened in it, and remembered there as one of its employees.
      remember("employee:\(entry.key.dropFirst("elsewhere:".count))")
      onClose()
      // Another company replaces the page: a form with changes asks first, as switching company does.
      router.guarded { [model, router] in
        if let company = model.business.companies.first(where: { $0.id == companyId }) {
          model.business.select(company)
        }
        router.go(path: entry.to)
      }
      return
    }
    remember(entry.key)
    onClose()
    if entry.kind == .file {
      // A file opens in the iPhone's viewer (`openStoredAttachment`).
      if let file = model.one.record(.attachments, String(entry.key.dropFirst("file:".count))) {
        model.openFile(file)
      }
      return
    }
    if entry.kind == .item {
      // Items have no page of their own: the list opens, and the item's dialog over it.
      // Over a form with changes, the question comes first; the item opens once the page has.
      let item = String(entry.key.dropFirst("item:".count))
      router.openHere(path: entry.to) { onOpenItem(item) }
      return
    }
    // Over the page on screen, so Back leads back to it. An app is remembered once its page opens.
    let app = catalog.apps[entry.key]
    router.openHere(path: entry.to) { [suite] in
      if let app { suite.rememberApp(app) }
    }
  }

  /// Puts an item at the top of the items opened last (once).
  private func remember(_ key: String) {
    var recent = savedRecent.split(separator: "\n").map(String.init).filter { $0 != key }
    recent.insert(key, at: 0)
    savedRecent = recent.prefix(8).joined(separator: "\n")
  }
}

/// What a search runs for: the query, and the versions of the lists it looks in.
private struct SearchRun: Equatable {
  let query: String
  let catalog: String
  let records: Int
  let elsewhere: Int
}

struct SearchSection: Identifiable {
  let id: String
  let label: String
  var entries: [SearchEntry]
}
