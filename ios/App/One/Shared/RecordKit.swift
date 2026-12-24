import MahamKit
import SwiftUI

// What every Maham One page builds on: reading fields of raw records, the
// company's way of writing money and dates, a list page and a detail page
// laid out as the web lays them out on a phone. Records stay raw JSON (as
// the sync engine keeps them); pages only read them.

// MARK: Reading records

extension JSONValue {
  /// A text field ("" when missing).
  func str(_ key: String) -> String { self[key]?.string ?? "" }
  /// A text field, nil when missing or empty.
  func text(_ key: String) -> String? {
    guard let value = self[key]?.string, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    return value
  }
  /// A number field (0 when missing).
  func num(_ key: String) -> Double { self[key]?.double ?? 0 }
  /// A number field, nil when missing.
  func number(_ key: String) -> Double? { self[key]?.double }
  /// A yes/no field (false when missing).
  func flag(_ key: String) -> Bool { self[key]?.bool ?? false }
  /// A list field (empty when missing).
  func list(_ key: String) -> [JSONValue] { self[key]?.array ?? [] }
  /// A nested object, nil when missing.
  func obj(_ key: String) -> JSONValue? {
    guard let value = self[key], value.object != nil else { return nil }
    return value
  }
  /// The record's id.
  var rid: String { str("id") }
}

/// A raw record with its id, for lists (`ForEach`).
struct Rec: Identifiable, Hashable {
  let raw: JSONValue
  var id: String { raw.rid }

  init(_ raw: JSONValue) { self.raw = raw }

  static func == (a: Rec, b: Rec) -> Bool { a.id == b.id }
  func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: The company's formats

/// Money and dates the way the company writes them (its currency, locale,
/// date format and currency display), in the interface language.
struct CompanyFormat {
  let currency: String
  let locale: FormatLocale
  let dateFormat: Format.DateFormat
  let display: Format.CurrencyDisplay

  @MainActor
  init(company: JSONValue?, language: Language? = nil) {
    currency = company?.text("currency") ?? "KWD"
    locale =
      language.map { FormatLocale.interface($0, companyLocale: company?.text("locale")) }
      ?? Localization.formatLocale(companyLocale: company?.text("locale"))
    dateFormat = Format.DateFormat(company?.text("dateFormat") ?? "dd/MM/yyyy")
    display = Format.CurrencyDisplay(rawValue: company?.str("currencyDisplay") ?? "") ?? .local
  }

  /// "KD 1,234.500", in `currency` or the company's own.
  func money(_ amount: Double, _ currency: String? = nil) -> String {
    let code = (currency?.isEmpty == false ? currency : nil) ?? self.currency
    // `isolateAmount`, as the web's `fmt.money`: in Arabic the figure and its currency stay in
    // one piece ("-5.83 USD" doesn't swap sides). Screens only; documents print their own text.
    return Format.isolateAmount(Format.money(amount, currency: code, locale: locale, display: display), locale: locale)
  }

  /// "25/11/2026" ("" when there is no date).
  func date(_ value: String?) -> String {
    Format.date(value, format: dateFormat, locale: locale)
  }

  /// "25/11/2026, 3:40 PM" for a timestamp.
  func dateTime(_ value: String?) -> String {
    Format.dateTime(value, locale: locale, dateFormat: dateFormat)
  }

  /// "3.5", "12".
  func quantity(_ value: Double) -> String {
    Format.quantity(value, locale: locale)
  }

  /// "5%".
  func percent(_ value: Double) -> String {
    Format.percent(value, locale: locale)
  }

  /// "1,234".
  func count(_ value: Int) -> String {
    Format.number(value, locale: locale)
  }
}

extension OneData {
  /// How the company writes money and dates.
  var format: CompanyFormat { CompanyFormat(company: company) }

  /// A contact's name (clients and vendors share `clients`).
  func contactName(_ id: String?) -> String {
    guard let id, !id.isEmpty, let contact = record(.clients, id) else { return "" }
    return LanguageStore.shared.isArabic ? (contact.text("nameAr") ?? contact.str("name")) : contact.str("name")
  }

  /// An account's name, by id.
  func accountName(_ id: String?) -> String {
    guard let id, !id.isEmpty, let account = record(.accounts, id) else { return "" }
    return LanguageStore.shared.isArabic ? (account.text("nameAr") ?? account.str("name")) : account.str("name")
  }

  /// An employee's name, by id.
  func employeeName(_ id: String?) -> String {
    guard let id, !id.isEmpty, let employee = record(.employees, id) else { return "" }
    return LanguageStore.shared.isArabic ? (employee.text("nameAr") ?? employee.str("name")) : employee.str("name")
  }
}

/// A name in the language being read: `nameAr` in Arabic when there is one.
@MainActor
func localName(_ record: JSONValue, key: String = "name") -> String {
  if LanguageStore.shared.isArabic, let arabic = record.text(key + "Ar") { return arabic }
  return record.str(key)
}

// MARK: Searching

extension String {
  /// Matches a search the way Books' lists on the web do (documents, expenses, clients, payments,
  /// cheques): the whole query, trimmed, somewhere in the text, ignoring case
  /// (`text.toLowerCase().includes(query.trim().toLowerCase())`).
  func matches(_ query: String) -> Bool {
    let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return wanted.isEmpty || lowercased().contains(wanted)
  }
}

// MARK: A list page

/// The chip a list opens on (`/invoices?status=overdue`, `?status` on the
/// web): asked with the list's address, and taken only by that list, when
/// it opens or, when it is open already, at once.
@MainActor
@Observable
final class ListChipRequest {
  static let shared = ListChipRequest()

  /// The list's page (its route's address, without the query) and the chip.
  private(set) var next: (page: String, chip: String)?
  /// The whole query of the address followed (`filter`, `tab`, `q`), for
  /// lists with filters of their own (cheques, items), taken the same way.
  private(set) var asked: (page: String, items: [String: String])?
  /// Changes with every request, for a list already open.
  private(set) var serial = 0

  /// The `status` of a web address followed, if it has one; any other address forgets an earlier one.
  func ask(_ given: String) {
    // A print view's address asks for its page's (`/expenses/:id/voucher` is `/expenses?open=`).
    let path = Route.pageAddress(given)
    let page = Route(path: path).path
    if let chip = Route.queryList(path, "status").first {
      next = (page, chip)
    } else {
      next = nil
    }
    let items = Route.queryItems(path)
    asked = items.isEmpty ? nil : (page, items)
    if next != nil || asked != nil { serial += 1 }
  }

  /// The query asked for this page, once.
  func takeQuery(page: String) -> [String: String]? {
    guard let wanted = asked, wanted.page == page else { return nil }
    asked = nil
    return wanted.items
  }

  /// The chip asked for this page, once, when the list has it.
  func take(page: String, chips: [ListChip]) -> String? {
    guard let wanted = next, wanted.page == page else { return nil }
    next = nil
    return chips.contains { $0.id == wanted.chip } ? wanted.chip : nil
  }
}

/// A filter chip of a list: its key, label and how many records it holds.
struct ListChip: Identifiable, Hashable {
  let id: String
  let label: String
  var count: Int?

  init(_ id: String, _ label: String, count: Int? = nil) {
    self.id = id
    self.label = label
    self.count = count
  }
}

/// A button in a list page's header besides New and Export CSV.
struct RecordListAction {
  let label: String
  let icon: Icon
  let action: () -> Void
}

/// A list page as the web's lists (`src/apps/books/pages/documents/list.tsx`
/// and the rest), on a phone: the header (title, description, the New
/// button), then a card with the status chips and the search box, one row
/// per record, "Show more (N remaining)" after 50, and a footer (count and
/// totals). While the company downloads, a spinner with the progress; when
/// nothing matches, the empty state.
struct RecordListPage<Row: View, Footer: View>: View {
  let title: String
  var description: String?
  let records: [Rec]
  var chips: [ListChip] = []
  var chipFilter: ((Rec, String) -> Bool)?
  var searchPlaceholder: String = t("Search")
  var searchText: ((Rec) -> String)?
  var newLabel: String?
  var onNew: (() -> Void)?
  var emptyIcon: Icon = .inbox
  var emptyTitle: String
  var emptyDescription: String?
  /// The list's CSV (`exportCsv`), of the records shown; nil for none.
  var export: (([Rec]) -> CsvExport)?
  /// Another button in the header, before Export CSV (the quotes' Quote design).
  var extra: RecordListAction?
  let row: (Rec) -> Row
  let footer: ([Rec]) -> Footer

  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var chip = "all"
  @State private var query = ""
  /// `query` as the list is filtered by: a moment after the typing stops (10,000 documents
  /// aren't searched again at each letter), at once when the box is emptied.
  @State private var searched = ""
  @State private var shown = 50

  init(
    title: String, description: String? = nil, records: [Rec], chips: [ListChip] = [],
    chipFilter: ((Rec, String) -> Bool)? = nil, searchPlaceholder: String = t("Search"),
    searchText: ((Rec) -> String)? = nil, newLabel: String? = nil, onNew: (() -> Void)? = nil,
    emptyIcon: Icon = .inbox, emptyTitle: String, emptyDescription: String? = nil,
    export: (([Rec]) -> CsvExport)? = nil, extra: RecordListAction? = nil,
    @ViewBuilder row: @escaping (Rec) -> Row, @ViewBuilder footer: @escaping ([Rec]) -> Footer
  ) {
    self.extra = extra
    self.title = title
    self.description = description
    self.records = records
    self.chips = chips
    self.chipFilter = chipFilter
    self.searchPlaceholder = searchPlaceholder
    self.searchText = searchText
    self.newLabel = newLabel
    self.onNew = onNew
    self.emptyIcon = emptyIcon
    self.emptyTitle = emptyTitle
    self.emptyDescription = emptyDescription
    self.export = export
    self.row = row
    self.footer = footer
  }

  var body: some View {
    let visible = filtered
    WebPage(refresh: { [model] in await model.one.sync() }) {
      PageHeader(title, description: description) {
        if let extra {
          WebButton(extra.label, icon: extra.icon, variant: .outline, action: extra.action)
        }
        // Whenever the list has any records, as the web's (`rows.length > 0`): the rows shown, even none.
        if let export, !records.isEmpty {
          WebButton(t("Export CSV"), icon: .download, variant: .outline) { CsvExport.share(export(visible)) }
        }
        newButton
      }
      if records.isEmpty {
        // No records at all: no chips or search, the empty state with its New button.
        Card {
          if !model.one.hasData || isDownloading {
            DataLoadingRow()
          } else {
            WebEmptyState(icon: emptyIcon, title: emptyTitle, description: emptyDescription) {
              newButton
            }
          }
        }
      } else {
        ListCard {
          if !chips.isEmpty {
            Segmented(
              selection: $chip,
              options: chips.map { SegmentOption($0.id, $0.label, count: $0.count) })
          }
          if searchText != nil {
            TextInput(text: $query, placeholder: searchPlaceholder, leadingIcon: .search)
          }
        } rows: {
          if visible.isEmpty {
            CtEmptyText(t("Nothing matches these filters."), centered: true)
          } else {
            ForEach(visible.prefix(shown)) { record in
              row(record)
            }
            if visible.count > shown {
              ListShowMore(remaining: visible.count - shown) { shown += 50 }
            }
            if Footer.self != EmptyView.self {
              ListCardFooter { footer(visible) }
            }
          }
        }
      }
    }
    .onChange(of: chip) { _, _ in shown = 50 }
    .onAppear { takeChip() }
    .onChange(of: ListChipRequest.shared.serial) { _, _ in takeChip() }
    .onChange(of: query) { _, _ in shown = 50 }
    .task(id: query) {
      if query.isEmpty {
        searched = ""
        return
      }
      try? await Task.sleep(for: .milliseconds(150))
      if !Task.isCancelled { searched = query }
    }
  }

  @ViewBuilder private var newButton: some View {
    if let newLabel, let onNew {
      WebButton(newLabel, icon: .plus, haptic: .press, action: onNew)
    }
  }

  private var isDownloading: Bool {
    // Still downloading, or the first download failed: the progress or Try again, never "No … yet".
    switch model.one.phase {
    case .downloading, .failed: return true
    default: return false
    }
  }

  /// The chip this list's address asked for (`?status=`), on opening or while open.
  private func takeChip() {
    if let asked = ListChipRequest.shared.take(page: router.currentPath, chips: chips) { chip = asked }
  }

  private var filtered: [Rec] {
    records.filter { record in
      (chip == "all" || chipFilter?(record, chip) ?? true)
        && (searched.isEmpty || (searchText?(record) ?? "").matches(searched))
    }
  }
}

extension RecordListPage where Footer == EmptyView {
  init(
    title: String, description: String? = nil, records: [Rec], chips: [ListChip] = [],
    chipFilter: ((Rec, String) -> Bool)? = nil, searchPlaceholder: String = t("Search"),
    searchText: ((Rec) -> String)? = nil, newLabel: String? = nil, onNew: (() -> Void)? = nil,
    emptyIcon: Icon = .inbox, emptyTitle: String, emptyDescription: String? = nil,
    export: (([Rec]) -> CsvExport)? = nil,
    @ViewBuilder row: @escaping (Rec) -> Row
  ) {
    self.init(
      title: title, description: description, records: records, chips: chips, chipFilter: chipFilter,
      searchPlaceholder: searchPlaceholder, searchText: searchText, newLabel: newLabel, onNew: onNew,
      emptyIcon: emptyIcon, emptyTitle: emptyTitle, emptyDescription: emptyDescription, export: export, row: row,
      footer: { _ in EmptyView() })
  }
}

/// While the company's records are still coming: a spinner with the progress.
struct DataLoadingRow: View {
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(spacing: 8) {
      switch model.one.phase {
      case .downloading(let done, let total) where total > 0:
        Spinner(t("Downloading {done} of {total}", ["done": "\(done)", "total": "\(total)"]))
      case .failed(let message):
        Text(message)
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .multilineTextAlignment(.center)
        WebButton(t("Try again"), variant: .outline, size: .sm) {
          // Opens the company again when it failed to open (`OneData.retry`).
          Task { await model.one.sync() }
        }
      default:
        Spinner(t("Loading…"))
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 40)
    .padding(.horizontal, 16)
  }
}

// MARK: A detail page

/// A record's page: its name, status and a line about it at the top (or the
/// page's own `hero`), its main steps in large buttons, then its groups; the
/// rest of its actions in the title bar's "⋯". A record that isn't on this
/// iPhone (deleted, or not yet downloaded) shows "not found" instead: the
/// page's own (`notFound`) or the shared one.
struct RecordDetailPage<Badges: View, Actions: View, Content: View>: View {
  let record: JSONValue?
  let title: String
  var subtitle: String?
  var breadcrumb: String?
  /// The page's own words and link back when the record isn't found; nil for the shared state.
  var notFound: RecordNotFound?
  /// What the page shows in the place of the name, the badges and the line (an invoice's amount).
  var hero: AnyView?
  let badges: Badges
  let actions: () -> Actions
  let content: Content
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var found: [PageAction] = []
  /// The name has scrolled away: the title bar takes it over.
  @State private var nameGone = false

  init(
    record: JSONValue?, title: String, subtitle: String? = nil, breadcrumb: String? = nil,
    notFound: RecordNotFound? = nil, hero: AnyView? = nil,
    @ViewBuilder badges: () -> Badges, @ViewBuilder actions: @escaping () -> Actions,
    @ViewBuilder content: () -> Content
  ) {
    self.record = record
    self.title = title
    self.subtitle = subtitle
    self.breadcrumb = breadcrumb
    self.notFound = notFound
    self.hero = hero
    self.badges = badges()
    self.actions = actions
    self.content = content()
  }

  var body: some View {
    let tiles = PageAction.tiles(found)
    let rest = found.filter { action in !tiles.contains { $0.id == action.id } }
    WebPage(spacing: 24, refresh: { [model] in await model.one.sync() }) {
      if record == nil {
        if model.one.hasData, model.one.phase == .ready {
          missing
        } else {
          Card { DataLoadingRow() }
        }
      } else {
        VStack(alignment: .leading, spacing: 16) {
          if let hero {
            hero
          } else {
            heading
          }
          if !tiles.isEmpty { PageActionTiles(actions: tiles) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
          if Actions.self != EmptyView.self { PageActionsHost(actions: $found, content: actions) }
        }
        content
      }
    }
    .pageTitle(title, large: false)
    .toolbar {
      if hero == nil {
        ToolbarItem(placement: .principal) {
          Text(title)
            .font(.web(17, .semibold))
            .lineLimit(1)
            .opacity(nameGone || record == nil ? 1 : 0)
            .accessibilityHidden(!nameGone && record != nil)
        }
      }
      if record != nil, !rest.isEmpty {
        ToolbarItemGroup(placement: .topBarTrailing) { PageToolbarItems(actions: rest) }
      }
    }
  }

  private var heading: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title)
        .webText(.pageTitle)
        .lineLimit(3)
        .accessibilityAddTraits(.isHeader)
        .onScrollVisibilityChange(threshold: 0.3) { shown in
          withAnimation(WebMotion.fade) { nameGone = !shown }
        }
      if let subtitle {
        Text(subtitle).font(.web(15)).foregroundStyle(palette.slate(500))
      }
      if Badges.self != EmptyView.self {
        FlowLayout(spacing: 6, lineSpacing: 6) { badges }
      }
    }
    .padding(.horizontal, 4)
  }

  /// The page's own "not found", or the shared one.
  @ViewBuilder private var missing: some View {
    if let notFound {
      RecordNotFoundCard(notFound: notFound)
    } else {
      Card {
        WebEmptyState(
          icon: .fileSearch, title: t("Not found"),
          description: t("It may have been deleted, or it hasn't reached this device yet."))
      }
    }
  }
}

/// A page's own "not found" (the web's contact pages): its sentence ("This
/// client could not be found.") and the link back to its list.
struct RecordNotFound {
  let message: String
  let back: String
  let route: Route
}

/// The web's not-found card of a page (`Card className="p-10 text-center"`):
/// the sentence in slate-600, then the link back in primary-700.
struct RecordNotFoundCard: View {
  let notFound: RecordNotFound
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    Card {
      VStack(spacing: 4) {
        Text(notFound.message)
          .font(.web(16))
          .foregroundStyle(palette.slate(600))
          .multilineTextAlignment(.center)
        Button {
          Haptics.play(.tap)
          router.leave(to: notFound.route)
        } label: {
          Text(notFound.back)
            .font(.web(14, .medium))
            .foregroundStyle(palette.primary(700))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
      .frame(maxWidth: .infinity)
      .padding(40)
    }
  }
}

extension RecordDetailPage where Actions == EmptyView {
  init(
    record: JSONValue?, title: String, subtitle: String? = nil, breadcrumb: String? = nil,
    @ViewBuilder badges: () -> Badges, @ViewBuilder content: () -> Content
  ) {
    self.init(
      record: record, title: title, subtitle: subtitle, breadcrumb: breadcrumb, badges: badges,
      actions: { EmptyView() }, content: content)
  }
}

extension RecordDetailPage where Badges == EmptyView, Actions == EmptyView {
  init(
    record: JSONValue?, title: String, subtitle: String? = nil, breadcrumb: String? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self.init(
      record: record, title: title, subtitle: subtitle, breadcrumb: breadcrumb, badges: { EmptyView() },
      actions: { EmptyView() }, content: content)
  }
}

/// A card of label–value rows (the web's summary cards): each label in
/// 14pt slate-500 at the start, its value in 14pt slate-900 at the end;
/// rows whose value is empty are left out.
struct InfoCard: View {
  let title: String?
  let rows: [InfoRow]
  @Environment(\.palette) private var palette

  init(_ title: String? = nil, rows: [InfoRow]) {
    self.title = title
    self.rows = rows
  }

  var body: some View {
    let shown = rows.filter { !$0.value.isEmpty }
    if !shown.isEmpty {
      Card {
        if let title { CardHeader(title) }
        VStack(spacing: 0) {
          ForEach(Array(shown.enumerated()), id: \.offset) { index, row in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
              Text(row.label)
                .font(.web(16))
                .foregroundStyle(palette.slate(500))
              Spacer(minLength: 8)
              if let action = row.action {
                // A link (the web's text-primary-700).
                Button {
                  Haptics.play(.tap)
                  action()
                } label: {
                  Text(row.value)
                    .font(.web(16, .medium))
                    .foregroundStyle(palette.primary(700))
                    .multilineTextAlignment(.trailing)
                }
                .buttonStyle(.plain)
              } else {
                Text(row.value)
                  .font(.web(16, row.strong ? .semibold : .regular, tabular: row.tabular))
                  .foregroundStyle(row.tone.map { palette.color($0) } ?? palette.slate(900))
                  .multilineTextAlignment(.trailing)
                  .textSelection(.enabled)
              }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .overlay(alignment: .top) {
              if index > 0 { RowSeparator() }
            }
          }
        }
      }
    }
  }
}

/// One row of an `InfoCard`.
struct InfoRow {
  let label: String
  let value: String
  var strong = false
  var tabular = false
  var tone: Token?
  /// The value is a link that does this.
  var action: (() -> Void)?

  init(
    _ label: String, _ value: String, strong: Bool = false, tabular: Bool = false, tone: Token? = nil,
    action: (() -> Void)? = nil
  ) {
    self.label = label
    self.value = value
    self.strong = strong
    self.tabular = tabular
    self.tone = tone
    self.action = action
  }
}

/// A card of text (notes, terms, an address), left out when empty.
struct TextCard: View {
  let title: String
  let text: String?
  @Environment(\.palette) private var palette

  var body: some View {
    if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      Card {
        CardHeader(title)
        Text(text)
          .font(.web(14))
          .foregroundStyle(palette.slate(700))
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.bottom, 16)
      }
    }
  }
}

/// A card listing related records, each a row that opens it; left out when there are none.
struct RelatedCard<Row: View>: View {
  let title: String
  let records: [Rec]
  let row: (Rec) -> Row

  init(_ title: String, records: [Rec], @ViewBuilder row: @escaping (Rec) -> Row) {
    self.title = title
    self.records = records
    self.row = row
  }

  var body: some View {
    if !records.isEmpty {
      ListCard {
        Text(title).font(.web(16, .semibold))
      } rows: {
        ForEach(records.prefix(100)) { record in row(record) }
      }
    }
  }
}

/// A badge for a record's status, from the web's status meanings.
@MainActor
func statusBadge(_ status: String) -> Badge {
  let meta = StatusMeta.document(status)
  return Badge(status: meta == .unknown && !status.isEmpty ? StatusMeta(label: status.capitalized, tone: .gray) : meta)
}

