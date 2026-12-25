import MahamKit
import SwiftUI

// Maham Compliance (`src/apps/compliance/pages/compliance`): the calendar of
// what is due, the documents register and the vehicles with their papers.

// MARK: Whose papers show

/// Which papers of the register the person is shown: an employee's papers
/// and confidential ones only for someone who may open Maham People (MahamKit
/// `BooksDashboardCards.showsRegisterPaper`). Never for staff or viewers,
/// whose copy of the company holds none, nor for a member the owner closed
/// People to, whose copy holds them (the cloud sends them by the role
/// alone), as Home's Needs attention leaves them out (`loadHomeAlertData`).
@MainActor
struct SuPaperGate {
  let role: MemberRole?
  /// Maham People opens for the person (`OwnerLimits.opensPeople`).
  let people: Bool

  init(role: MemberRole?, people: Bool) {
    self.role = role
    self.people = people
  }

  init(_ model: AppModel) {
    self.init(role: model.business.company?.role, people: OwnerLimits.opensPeople(model))
  }

  /// A line of the register.
  func shows(_ entry: SuEntry) -> Bool {
    BooksDashboardCards.showsRegisterPaper(
      role: role, peopleOpens: people,
      employeeOwned: entry.ownerType == "employee" || !(entry.employeeId ?? "").isEmpty,
      confidential: entry.confidential)
  }

  /// A document kept in the register.
  func shows(document doc: JSONValue) -> Bool {
    BooksDashboardCards.showsRegisterPaper(
      role: role, peopleOpens: people,
      employeeOwned: doc.str("ownerType") == "employee" || !doc.str("employeeId").isEmpty,
      confidential: doc["confidential"]?.bool == true)
  }
}

// MARK: The header and its tabs

/// "Compliance" with its buttons in the title bar, and Calendar, Documents
/// and (with the register's extras) Vehicles to choose from.
private struct SuComplianceHeader<Actions: View>: View {
  let current: Route
  let extras: Bool
  @ViewBuilder let actions: () -> Actions
  @Environment(ShellRouter.self) private var router

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      PageHeader(
        t("Compliance"), description: t("Deadlines, licences and staff papers that need renewing."), actions: actions)
      Segmented(selection: tab, options: options)
    }
    .padding(.bottom, 20)
  }

  private var options: [SegmentOption<Route>] {
    var all = [
      SegmentOption(Route.complianceCalendar, t("Calendar")), SegmentOption(Route.complianceDocuments, t("Documents")),
    ]
    if extras { all.append(SegmentOption(Route.vehicles, t("Vehicles"))) }
    return all
  }

  /// Another tab takes this page's place.
  private var tab: Binding<Route> {
    Binding(get: { current }, set: { route in if route != current { router.replaceTop(with: route) } })
  }
}

/// Valid, expiring (with the days left) or expired (`ExpiryBadge`).
struct SuExpiryBadge: View {
  let info: SuExpiry

  var body: some View {
    Badge(text, tone: tone)
  }

  private var text: String {
    guard let days = info.daysLeft else { return t("No expiry date") }
    switch info.status {
    case .expired: return t("Expired")
    case .expiring: return days == 0 ? t("Expires today") : tp(days, "Expires in {count} day", "Expires in {count} days")
    case .valid: return t("Valid")
    }
  }

  private var tone: StatusTone {
    guard let days = info.daysLeft else { return .gray }
    switch info.status {
    case .expired: return .red
    case .expiring: return days <= 7 ? .red : .amber
    case .valid: return .green
    }
  }
}

// MARK: The calendar

/// `/compliance`: what is overdue, then each month of the next 90 days.
struct SuComplianceCalendarPage: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var renewing: SwRenewing?
  @State private var adding: SwDocDraft?

  private static let windowDays = 90

  var body: some View {
    let register = SuRegister(model.one)
    // An employee's papers and confidential ones only with Maham People open to the person.
    let papers = SuPaperGate(model)
    let entries = register.entries.filter { papers.shows($0) }
    let items = calendar(register, entries: entries)
    WebPage(spacing: 24, refresh: { [model] in await model.one.sync() }) {
      SuComplianceHeader(current: .complianceCalendar, extras: register.extras) {
        if SwAccess(model, app: .compliance).edits && SwComplianceGate.documents, let companyId = register.company?.rid {
          WebButton(t("Compliance settings"), icon: .settings2, variant: .outline) {
            router.push(.settings(section: "compliance"))
          }
          WebButton(t("Add document"), icon: .filePlus2) {
            adding = SwDocDraft.new(companyId: companyId, [:])
          }
        }
      }
      .padding(.bottom, -24)
      // Until the whole copy is here: the company record can come before its papers.
      if suLoading(model, empty: true) {
        SuLoadingCard()
      } else {
        stats(items, tracked: entries.count)
        notice(register)
        if items.isEmpty {
          Card {
            WebEmptyState(
              icon: .calendarCheck, title: t("Nothing due in the next 90 days"),
              description: t(
                "Statutory deadlines and documents that expire appear here, with reminders before each date.")
            ) {
              if SwAccess(model, app: .compliance).edits && SwComplianceGate.documents,
                let companyId = register.company?.rid
              {
                WebButton(t("Add document"), icon: .filePlus2) {
                  adding = SwDocDraft.new(companyId: companyId, [:])
                }
              }
            }
          }
        } else {
          SuCalendarList(items: items, register: register) { entry in
            renewing = SwRenewing(entry: entry, owner: register.owner(entry))
          }
        }
      }
    }
    .swRenewDialog($renewing, model: model)
    .swDocumentDialog($adding, model: model)
  }

  private func calendar(_ register: SuRegister, entries: [SuEntry]) -> [SuCalendarItem] {
    let today = DocRules.today
    let marks = Set(model.one.records(.complianceMarks).map { $0.str("key") })
    let since = SuDeadlines.overdueSince(register.company?.str("createdAt") ?? "", from: today)
    return SuDeadlines.calendar(
      SuDeadlines.context(register), entries: entries, marks: marks, from: today, days: Self.windowDays,
      overdueSince: since)
  }

  @ViewBuilder
  private func stats(_ items: [SuCalendarItem], tracked: Int) -> some View {
    let format = model.one.format
    let overdue = items.filter { $0.status == .overdue }.count
    let dueIn30 = items.filter { $0.status != .overdue && $0.status != .done && $0.daysLeft <= 30 }.count
    FigureGroup {
      FigureRow(
        t("Overdue"), value: format.quantity(Double(overdue)), hint: t("Deadlines missed and documents expired"),
        color: overdue > 0 ? palette[.red(700)] : nil)
      FigureRow(t("Due in 30 days"), value: format.quantity(Double(dueIn30)), hint: t("Not done yet"))
      FigureRow(t("Tracked documents"), value: format.quantity(Double(tracked)), hint: t("Open the register")) {
        router.push(.complianceDocuments)
      }
    }
  }

  /// What to set up first: the legal form (for the right deadlines) and the commercial licence.
  @ViewBuilder
  private func notice(_ register: SuRegister) -> some View {
    let kuwait = register.company?.obj("kuwait") != nil
    let hasLicence = register.documents.contains {
      $0.str("type") == "commercial_licence" && !$0.flag("archived")
    }
    // `!readOnly` inside Compliance's gate: not for staff, nor a member the
    // owner made Compliance view only for (the form it opens saves nothing).
    let editor = SwAccess(model, app: .compliance).edits
    if (!hasLicence && editor) || !kuwait {
      SuNotice {
        if !kuwait {
          Text(
            t(
              "Deadlines follow your legal form and foreign ownership. Set them in the company settings to see the right ones."
            ))
          SuLink(t("Company settings")) { router.push(.settings(section: "company")) }
        }
        if !hasLicence && editor {
          Text(t("Add your commercial licence to be reminded before it expires."))
          if SwComplianceGate.documents, let companyId = register.company?.rid {
            WebButton(t("Add commercial licence"), icon: .plus, variant: .outline, size: .sm) {
              adding = SwDocDraft.new(companyId: companyId, ["type": "commercial_licence"])
            }
          }
        }
      }
    }
  }
}

/// The overdue items, then the rest month by month, and the disclaimer.
private struct SuCalendarList: View {
  let items: [SuCalendarItem]
  let register: SuRegister
  let onRenew: (SuEntry) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let overdue = items.filter { $0.status == .overdue }
    let months = groups(items.filter { $0.status != .overdue })
    VStack(alignment: .leading, spacing: 24) {
      if !overdue.isEmpty {
        VStack(spacing: 0) {
          SuHeading(t("Overdue"), tone: .red(700))
          card(overdue)
        }
      }
      ForEach(months, id: \.month) { group in
        VStack(spacing: 0) {
          SuHeading(monthName(group.month))
          card(group.items)
        }
      }
      Text(
        t(
          "Deadlines are worked out from your financial year end and legal form, as commonly applied in Kuwait. They are reminders, not legal advice."
        )
      )
      .font(.web(12))
      .foregroundStyle(palette.slate(500))
    }
  }

  private func card(_ list: [SuCalendarItem]) -> some View {
    ListCard(rows: {
      ForEach(list) { item in
        SuCalendarRow(item: item, register: register, onRenew: onRenew)
      }
    })
  }

  /// Items by the month they fall due, in order.
  private func groups(_ list: [SuCalendarItem]) -> [SuMonthGroup] {
    var out: [SuMonthGroup] = []
    for item in list {
      let month = String(item.dueDate.prefix(7))
      if let last = out.indices.last, out[last].month == month {
        out[last].items.append(item)
      } else {
        out.append(SuMonthGroup(month: month, items: [item]))
      }
    }
    return out
  }

  /// "November 2026" in the interface language.
  private func monthName(_ month: String) -> String {
    let pattern: Format.DateFormat = "MMMM yyyy"
    return Format.date("\(month)-01", format: pattern, locale: model.one.format.locale)
  }
}

private struct SuMonthGroup {
  let month: String
  var items: [SuCalendarItem]
}

/// A deadline or a paper: the day in a tile, the title with its status,
/// what it is for and when, and what a deadline is.
private struct SuCalendarRow: View {
  let item: SuCalendarItem
  let register: SuRegister
  let onRenew: (SuEntry) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      line
      SwCalendarAction(item: item, title: title, onRenew: onRenew)
    }
  }

  /// The line itself opens nothing, as on the website: its button does.
  private var line: some View {
    SuRow {
      HStack(alignment: .top, spacing: 16) {
        tile
        VStack(alignment: .leading, spacing: 2) {
          FlowLayout(spacing: 8, lineSpacing: 4) {
            Text(title)
              .font(.web(16, .medium))
              .strikethrough(item.status == .done)
              .foregroundStyle(item.status == .done ? palette.slate(500) : palette.slate(900))
            Badge(t(item.status.label), tone: item.status.tone)
            if item.deadline != nil, item.status != .done {
              Badge(t("Check with your auditor"), tone: .gray)
            }
          }
          Text(suJoin([detail, "\(format.date(item.dueDate)) (\(suDaysText(item.daysLeft)))"]))
            .font(.web(14))
            .foregroundStyle(palette.slate(600))
          if let deadline = item.deadline {
            Text(t(deadline.explanation)).font(.web(12)).foregroundStyle(palette.slate(500)).padding(.top, 2)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private var format: CompanyFormat { model.one.format }

  private var tile: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous)
    let colors = tileColors
    let dayPattern: Format.DateFormat = "d"
    let monthPattern: Format.DateFormat = "MMM"
    return VStack(spacing: 0) {
      Text(Format.date(item.dueDate, format: dayPattern, locale: format.locale))
        .font(.web(16, .semibold, tabular: true))
      Text(Format.date(item.dueDate, format: monthPattern, locale: format.locale)).font(.web(12))
    }
    .foregroundStyle(palette.color(colors.text))
    .frame(width: 48, height: 48)
    .background(palette.color(colors.fill), in: shape)
    .accessibilityHidden(true)
  }

  private var tileColors: (fill: Token, text: Token) {
    switch item.status {
    case .overdue: (fill: Token.red(50), text: Token.red(700))
    case .done: (fill: Token.emerald(50), text: Token.emerald(700))
    default: (fill: Token.slate(100), text: Token.slate(700))
    }
  }

  private var title: String {
    if let deadline = item.deadline { return t(deadline.title, deadline.vars) }
    if let entry = item.entry { return SuCompliance.title(entry) }
    return ""
  }

  private var detail: String {
    if let deadline = item.deadline {
      if deadline.monthly {
        let pattern: Format.DateFormat = "MMMM yyyy"
        let month = Format.date("\(deadline.period)-01", format: pattern, locale: format.locale)
        return t("For {month}", ["month": month])
      }
      return t("Year ended {date}", ["date": format.date(deadline.period)])
    }
    guard let entry = item.entry else { return "" }
    return suJoin([register.owner(entry), entry.number])
  }
}

// MARK: The documents register

/// One line of the register as the list shows it (and a customer's page, `ClientDocuments`).
struct SuDocumentRow: Identifiable {
  let entry: SuEntry
  let info: SuExpiry
  let owner: String
  let title: String
  let purpose: String
  /// Files kept with a stored record; nil for an employee's own paper.
  let files: Int?
  let newCopy: SuNewCopy?
  var id: String { entry.key }
}

extension SuRegister {
  /// A stored paper (an archived one, a vehicle's) as a line of the register,
  /// for its details.
  func storedRow(_ doc: JSONValue, clients: [String: JSONValue] = [:]) -> SuDocumentRow {
    let entry = SuCompliance.recordEntry(doc, days: reminderDays, byType: reminderDaysByType)
    return SuDocumentRow(
      entry: entry, info: SuCompliance.expiry(entry.expiryDate, entry.reminderDays, on: DocRules.today),
      owner: owner(entry, clients: clients), title: SuCompliance.title(entry),
      purpose: purpose(entry.purposeId), files: entry.recordId.map { files[$0] ?? 0 },
      newCopy: nil)
  }
}

/// `/compliance/documents`: every tracked paper with its expiry, by status,
/// whom it belongs to and a search; archived papers and drivers without a
/// valid licence apart.
struct SuComplianceDocumentsPage: View {
  /// This page's own address: a link's query is taken only when it names this page.
  @Environment(\.linkPath) private var linkPath
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @State private var status = "all"
  @State private var owner = ""
  @State private var customer = ""
  @State private var query = ""
  @State private var detail: SuDocumentRow? = nil
  @State private var detailOpen = false
  @State private var editing: SwDocDraft?
  @State private var renewing: SwRenewing?

  var body: some View {
    let register = SuRegister(model.one)
    let papers = SuPaperGate(model)
    let clients = clientsById(register)
    let rows = documentRows(register, clients: clients, papers: papers)
    let archived = register.documents.filter { $0.flag("archived") && papers.shows(document: $0) }
    let drivers = papers.people ? register.missing : []
    let format = model.one.format
    WebPage(refresh: { [model] in await model.one.sync() }) {
      SuComplianceHeader(current: .complianceDocuments, extras: register.extras) {
        if canEdit, let companyId = register.company?.rid {
          WebButton(t("Add document"), icon: .plus) {
            let overrides: [String: JSONValue] = owner.isEmpty ? [:] : ["ownerType": .string(owner)]
            editing = SwDocDraft.new(companyId: companyId, overrides)
          }
        }
      }
      if suLoading(model, empty: rows.isEmpty) {
        SuLoadingCard()
      } else if rows.isEmpty && archived.isEmpty && drivers.isEmpty {
        Card {
          WebEmptyState(
            icon: .fileText, title: t("No documents yet"),
            description: t(
              "Add your commercial licence, lease and vehicle papers. Employees’ Civil IDs, residencies and work permits appear here on their own."
            )
          ) {
            if canEdit, let companyId = register.company?.rid {
              WebButton(t("Add document"), icon: .filePlus2) {
                let overrides: [String: JSONValue] = owner.isEmpty ? [:] : ["ownerType": .string(owner)]
                editing = SwDocDraft.new(companyId: companyId, overrides)
              }
            }
          }
        }
      } else {
        SuRegisterList(
          register: register, rows: rows, archived: archived, drivers: drivers, clients: clients,
          checksDrivers: register.drivingLicences && papers.people, status: $status, owner: $owner,
          customer: $customer, query: $query,
          onRenew: { row in renewing = SwRenewing(entry: row.entry, owner: row.owner) },
          onArchived: { doc in
            if canEdit {
              open(doc)
            } else {
              // View only: the paper's details, as the website opens its form locked.
              detail = register.storedRow(doc, clients: clients)
              detailOpen = true
            }
          },
          onDriver: { action in
            switch action {
            case .add(let employeeId):
              guard let companyId = register.company?.rid else { return }
              editing = SwDocDraft.new(
                companyId: companyId,
                ["ownerType": "employee", "employeeId": .string(employeeId), "type": "driving_licence"])
            case .renew(let entry, let owner):
              renewing = SwRenewing(entry: entry, owner: owner)
            case .edit(let doc):
              editing = SwDocDraft(doc, isNew: false)
            }
          }
        ) { row in
          if let doc = register.documents.first(where: { $0.rid == row.entry.recordId }), canEdit {
            open(doc)
          } else {
            detail = row
            detailOpen = true
          }
        }
      }
    }
    .webDialog(isPresented: $detailOpen, title: detail?.title ?? "") {
      if let detail {
        SuDocumentDetail(row: detail, format: format)
      }
    }
    .swDocumentDialog($editing, model: model)
    .swRenewDialog($renewing, model: model)
    // `?doc=`: a link to one paper (search, Files, a customer, Updates) opens it.
    .onAppear { takeQuery() }
    .onChange(of: ListChipRequest.shared.serial) { _, _ in takeQuery() }
    .onChange(of: model.one.revision) { _, _ in openLinked() }
    .onChange(of: SuPaperGate(model).people) { _, _ in openLinked() }
  }

  /// The paper a link asked for, kept until the company's records are here.
  @State private var linked: String?

  private func takeQuery() {
    guard let asked = ListChipRequest.shared.takeQuery(page: linkPath) else { return }
    // `?renew=`: the assistant's Renew opens one paper's renewal form, for those the list offers it to.
    if let asking = asked["renew"] {
      let key = asking.removingPercentEncoding ?? asking
      let register = SuRegister(model.one)
      let entry = register.entries.first { $0.key == key }
      if let entry, SuPaperGate(model).shows(entry), SwAccess(model, app: .compliance).edits,
        SwComplianceGate.renews(entry)
      {
        renewing = SwRenewing(entry: entry, owner: register.owner(entry, clients: clientsById(register)))
      }
      return
    }
    guard let id = asked["doc"] else { return }
    linked = id
    openLinked()
  }

  /// Opens the linked paper once it is on this iPhone: editors in the form,
  /// the rest its details. An employee's paper or a confidential one opens
  /// only for those the lists show it to (`SuPaperGate`): a link never
  /// shows a member the owner closed Maham People to what the register
  /// keeps from them. Until the owner's limits on the person are known, the
  /// link waits; once they are and the paper isn't theirs to see, it is
  /// dropped.
  private func openLinked() {
    guard let id = linked else { return }
    let register = SuRegister(model.one)
    guard let doc = register.documents.first(where: { $0.rid == id }) else { return }
    let papers = SuPaperGate(model)
    guard papers.shows(document: doc) else {
      if OwnerLimits.known(model) || !Roles.canSeePeople(papers.role) { linked = nil }
      return
    }
    linked = nil
    if canEdit {
      open(doc)
    } else {
      detail = register.storedRow(doc, clients: clientsById(register))
      detailOpen = true
    }
  }

  /// Editors change stored documents in the form; the rest see their details.
  private var canEdit: Bool { SwAccess(model, app: .compliance).edits && SwComplianceGate.documents }

  private func open(_ doc: JSONValue) {
    guard canEdit else { return }
    editing = SwDocDraft(doc, isNew: false)
  }

  /// The customers papers may belong to, with the register's extras.
  private func clientsById(_ register: SuRegister) -> [String: JSONValue] {
    guard register.extras else { return [:] }
    var map: [String: JSONValue] = [:]
    for client in model.one.records(.clients) { map[client.rid] = client }
    return map
  }

  /// The register's lines (an employee's papers and confidential ones only
  /// for those Maham People is open to), by expiry.
  private func documentRows(_ register: SuRegister, clients: [String: JSONValue], papers: SuPaperGate)
    -> [SuDocumentRow]
  {
    let today = DocRules.today
    let shown = register.entries.filter { papers.shows($0) }
    let rows = shown.map { entry in
      SuDocumentRow(
        entry: entry, info: SuCompliance.expiry(entry.expiryDate, entry.reminderDays, on: today),
        owner: register.owner(entry, clients: clients), title: SuCompliance.title(entry),
        purpose: register.purpose(entry.purposeId), files: entry.recordId.map { register.files[$0] ?? 0 },
        newCopy: register.newCopies[entry.key])
    }
    return rows.sorted { rowOrder($0, $1) }
  }

  private func rowOrder(_ a: SuDocumentRow, _ b: SuDocumentRow) -> Bool {
    let (ea, eb) = (a.entry.expiryDate ?? "9999", b.entry.expiryDate ?? "9999")
    if ea != eb { return ea < eb }
    return a.title.localizedCompare(b.title) == .orderedAscending
  }
}

/// The register's card: the status chips, whom it belongs to, the customer
/// and the search, then the lines the filters leave.
private struct SuRegisterList: View {
  let register: SuRegister
  let rows: [SuDocumentRow]
  let archived: [JSONValue]
  let drivers: [SuMissingLicence]
  let clients: [String: JSONValue]
  let checksDrivers: Bool
  @Binding var status: String
  @Binding var owner: String
  @Binding var customer: String
  @Binding var query: String
  let onRenew: (SuDocumentRow) -> Void
  let onArchived: (JSONValue) -> Void
  let onDriver: (SuDriverAction) -> Void
  let onOpen: (SuDocumentRow) -> Void

  var body: some View {
    let current = shownStatus
    let customers = customerOptions
    ListCard {
      // The chip of the filter in force (`status`, not the one chosen, as the website's).
      Segmented(selection: Binding(get: { shownStatus }, set: { status = $0 }), options: chips)
      if current != "drivers" {
        if customers.count > 1 {
          Select(selection: $customer, options: customers)
        }
        Select(selection: $owner, options: ownerOptions)
      }
      TextInput(text: $query, placeholder: t("Search documents…"), leadingIcon: .search)
    } rows: {
      switch current {
      case "drivers": driverRows
      case "archived": archivedRows
      default: documentRows(current)
      }
    }
  }

  // MARK: The filters

  /// Back to every document once a chip has nothing to show any more.
  private var shownStatus: String {
    if status == "drivers", !checksDrivers { return "all" }
    if status == "nofile", !register.extras { return "all" }
    if status == "newcopy", withoutCopy == 0 { return "all" }
    if status == "archived", archived.isEmpty { return "all" }
    return status
  }

  private var withoutCopy: Int { rows.filter { $0.newCopy != nil }.count }

  private var chips: [SegmentOption<String>] {
    var options = [
      SegmentOption("all", t("All"), count: rows.count),
      SegmentOption("expiring", t("Expiring"), count: count(.expiring)),
      SegmentOption("expired", t("Expired"), count: count(.expired)),
      SegmentOption("valid", t("Valid"), count: count(.valid)),
    ]
    if !archived.isEmpty { options.append(SegmentOption("archived", t("Archived"), count: archived.count)) }
    if checksDrivers {
      options.append(SegmentOption("drivers", t("Drivers without a valid licence"), count: drivers.count))
    }
    if register.extras {
      options.append(SegmentOption("nofile", t("No file"), count: rows.filter { $0.files == 0 }.count))
    }
    if withoutCopy > 0 { options.append(SegmentOption("newcopy", t("New copy missing"), count: withoutCopy)) }
    return options
  }

  private func count(_ status: SuExpiryStatus) -> Int {
    rows.filter { $0.info.status == status }.count
  }

  private var ownerOptions: [SelectOption<String>] {
    [SelectOption("", t("Everyone"))] + SuDocTypes.owners.map { SelectOption($0, t(SuDocTypes.ownerLabel($0))) }
  }

  /// "Every customer" and the customers who have papers here.
  private var customerOptions: [SelectOption<String>] {
    guard register.extras else { return [] }
    let ids = Set(rows.compactMap { $0.entry.clientId })
    let named = ids.compactMap { id in clients[id].map { SelectOption(id, localName($0)) } }
    let sorted = named.filter { !$0.label.isEmpty }.sorted { $0.label.localizedCompare($1.label) == .orderedAscending }
    return sorted.isEmpty ? [] : [SelectOption("", t("Every customer"))] + sorted
  }

  /// What a paper is found by (`textMatches`: Arabic letters in any form, a
  /// number without its separators).
  private func searchFields(_ row: SuDocumentRow) -> [String?] {
    let entry = row.entry
    let employee = register.employee(entry.employeeId)
    let client = entry.clientId.flatMap { clients[$0] }
    let label = SuDocTypes.label(entry.type)
    return [
      row.title, t(label), label, row.owner, employee?.str("name"), employee?.str("nameAr"), client?.str("name"),
      client?.str("nameAr"), entry.number, entry.issuer, row.purpose,
    ]
  }

  private func matches(_ row: SuDocumentRow, _ status: String, customer shownCustomer: String) -> Bool {
    let byStatus: Bool
    switch status {
    case "all": byStatus = true
    case "nofile": byStatus = row.files == 0
    case "newcopy": byStatus = row.newCopy != nil
    default: byStatus = row.info.status.rawValue == status
    }
    return byStatus && (owner.isEmpty || row.entry.ownerType == owner)
      && (shownCustomer.isEmpty || row.entry.clientId == shownCustomer) && SearchNormalize.textMatches(query, searchFields(row))
  }

  // MARK: The lines

  @ViewBuilder
  private func documentRows(_ status: String) -> some View {
    // A customer no longer listed filters nothing (worked out once, not per line).
    let shownCustomer = customerOptions.contains(where: { $0.value == customer }) ? customer : ""
    let filtered = rows.filter { matches($0, status, customer: shownCustomer) }
    if filtered.isEmpty {
      SuNoMatch(t("No documents match."))
    } else {
      ForEach(filtered) { row in
        SuRegisterRow(row: row, onOpen: onOpen)
        SwRenewAction(entry: row.entry, title: row.title) { onRenew(row) }
      }
    }
  }

  @ViewBuilder
  private var archivedRows: some View {
    ForEach(archived.map(Rec.init)) { record in
      SuArchivedRow(doc: record.raw, register: register) { onArchived(record.raw) }
    }
  }

  /// Drivers are employees: found by their name, number or job title.
  private func driverMatches(_ missing: SuMissingLicence) -> Bool {
    let employee = register.employee(missing.employeeId)
    let fields = ["name", "nameAr", "number", "jobTitle", "jobTitleAr"].map { employee?.str($0) }
    return SearchNormalize.textMatches(query, fields)
  }

  @ViewBuilder
  private var driverRows: some View {
    let shown = drivers.filter { driverMatches($0) }
    if drivers.isEmpty {
      SuNoMatch(t("Every driver holds a valid driving licence."))
    } else if shown.isEmpty {
      SuNoMatch(t("No employees match."))
    } else {
      ForEach(shown) { missing in
        SuDriverRow(missing: missing, register: register)
        SuDriverActionRow(missing: missing, register: register, onAction: onDriver)
      }
    }
  }
}

/// A paper of the register: its name (and Confidential), its type and
/// number, whom it belongs to; its expiry and whether the new copy is missing.
private struct SuRegisterRow: View {
  let row: SuDocumentRow
  let onOpen: (SuDocumentRow) -> Void
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let entry = row.entry
    let format = model.one.format
    SuRow(action: { open() }) {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          FlowLayout(spacing: 8, lineSpacing: 4) {
            Text(row.title).font(.web(16, .medium)).foregroundStyle(palette.slate(900))
            if entry.confidential { SuConfidentialBadge() }
          }
          let kind = entry.title.isEmpty ? "" : t(SuDocTypes.label(entry.type))
          let line = suJoin([kind, entry.number])
          if !line.isEmpty {
            Text(line).font(.web(12)).foregroundStyle(palette.slate(500))
          }
          Text(row.owner).font(.web(12)).foregroundStyle(palette.slate(500))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: .trailing, spacing: 4) {
          SuExpiryBadge(info: row.info)
          if let expiry = entry.expiryDate {
            Text(expiryLine(expiry, format: format)).font(.web(12)).foregroundStyle(palette.slate(500))
          }
          if let copy = row.newCopy {
            Badge(t("New copy missing"), tone: .amber)
            Text(t("Renewed on {date}", ["date": format.date(copy.renewedOn)]))
              .font(.web(12))
              .foregroundStyle(palette.slate(500))
          }
        }
        .multilineTextAlignment(.trailing)
        .fixedSize()
      }
    }
  }

  private func expiryLine(_ expiry: String, format: CompanyFormat) -> String {
    let date = format.date(expiry)
    guard row.info.status == .expired else { return date }
    return "\(date) · \(suDaysText(row.info.daysLeft ?? 0))"
  }

  /// An employee's own paper opens the employee's form, where it is kept (the
  /// website's pencil, `/employees/:id/edit`); a stored one opens its own.
  private func open() {
    if row.entry.recordId == nil, let employee = row.entry.employeeId {
      router.push(.editEmployee(id: employee))
    } else {
      onOpen(row)
    }
  }
}

/// "Confidential" with its lock, by a paper's name: only owners, admins and
/// accountants ever see one.
struct SuConfidentialBadge: View {
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 4) {
      IconView(.lock, size: 12)
      Text(t("Confidential"))
    }
    .font(.web(12, .medium))
    .foregroundStyle(palette[.violet(700)])
    .padding(.horizontal, 8)
    .padding(.vertical, 2)
    .background(palette[.violet(50)], in: Capsule())
  }
}

/// An archived paper: its name, whom it belonged to and its number.
private struct SuArchivedRow: View {
  let doc: JSONValue
  let register: SuRegister
  let onOpen: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    let entry = SuCompliance.recordEntry(doc, days: register.reminderDays, byType: register.reminderDaysByType)
    SuRow(action: onOpen) {
      HStack(spacing: 12) {
        IconView(.archive, size: 16).foregroundStyle(palette.slate(400))
        VStack(alignment: .leading, spacing: 2) {
          Text(SuCompliance.title(doc)).font(.web(16, .medium)).foregroundStyle(palette.slate(700))
          Text(suJoin([register.owner(entry), doc.str("number")])).font(.web(12)).foregroundStyle(palette.slate(500))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }
}

/// A driver without a valid licence: the employee and what is wrong.
private struct SuDriverRow: View {
  let missing: SuMissingLicence
  let register: SuRegister
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let employee = register.employee(missing.employeeId)
    let name = employee.map { localName($0) } ?? ""
    let job = employee.map { localName($0, key: "jobTitle") } ?? ""
    SuRow(action: { router.push(.employee(id: missing.employeeId)) }) {
      VStack(alignment: .leading, spacing: 6) {
        VStack(alignment: .leading, spacing: 2) {
          Text(name).font(.web(16, .medium)).foregroundStyle(palette.slate(900))
          let line = suJoin([employee?.str("number"), job])
          if !line.isEmpty {
            Text(line).font(.web(12)).foregroundStyle(palette.slate(500))
          }
        }
        state
      }
    }
  }

  private var expiredText: String {
    t("Driving licence expired {date}", ["date": model.one.format.date(missing.document?.text("expiryDate"))])
  }

  @ViewBuilder
  private var state: some View {
    switch missing.reason {
    case .expired:
      Text(expiredText).font(.web(12)).foregroundStyle(palette.slate(500))
    case .undated:
      Badge(t("No expiry date"), tone: .amber)
    case .missing:
      Badge(t("Driving licence missing"), tone: .red)
    }
  }
}

/// What a driver's line offers.
enum SuDriverAction {
  /// `addLicence`: a new driving licence for the employee.
  case add(employeeId: String)
  /// The expired licence renewed.
  case renew(SuEntry, owner: String)
  /// The licence without an expiry date, opened to enter its dates.
  case edit(JSONValue)
}

/// Under a driver's line, for those who change papers (as the website's):
/// Edit a licence without an expiry date, Renew an expired one, or Add licence.
private struct SuDriverActionRow: View {
  let missing: SuMissingLicence
  let register: SuRegister
  let onAction: (SuDriverAction) -> Void
  @Environment(AppModel.self) private var model

  var body: some View {
    // An employee's paper is saved under Maham People's rights (`SwDocDraft.app`).
    if SwAccess(model, app: .compliance).edits && SwAccess(model, app: .people).edits && SwComplianceGate.documents {
      let employee = register.employee(missing.employeeId)
      let name = employee.map { localName($0) } ?? ""
      HStack {
        button(name)
      }
      .environment(\.plainButtons, true)
      .padding(.horizontal, 16)
      .padding(.top, -12)
      .padding(.bottom, 6)
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
  }

  @ViewBuilder
  private func button(_ name: String) -> some View {
    if missing.reason == .undated, let doc = missing.document {
      WebButton(t("Edit"), icon: .pencil, variant: .outline, size: .sm) { onAction(.edit(doc)) }
        .accessibilityLabel(Text(t("Edit {document}", ["document": SuCompliance.title(doc)])))
    } else if missing.reason == .expired, let doc = missing.document {
      let entry = SuCompliance.recordEntry(doc, days: register.reminderDays, byType: register.reminderDaysByType)
      WebButton(t("Renew"), icon: .refreshCw, variant: .outline, size: .sm) {
        onAction(.renew(entry, owner: register.owner(entry)))
      }
      .accessibilityLabel(Text(t("Renew {document}", ["document": SuCompliance.title(doc)])))
    } else {
      WebButton(t("Add licence"), icon: .plus, variant: .outline, size: .sm) {
        onAction(.add(employeeId: missing.employeeId))
      }
      .accessibilityLabel(Text(t("Add a driving licence for {name}", ["name": name])))
    }
  }
}

/// A stored paper's details, read only: what the edit dialog of the web
/// shows, its files opening in the iPhone's viewer.
struct SuDocumentDetail: View {
  let row: SuDocumentRow
  let format: CompanyFormat
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let entry = row.entry
    let list = rows(entry, format: format)
    VStack(alignment: .leading, spacing: 0) {
      ForEach(list.indices, id: \.self) { index in
        let item = list[index]
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(item.label).foregroundStyle(palette.slate(500))
          Spacer(minLength: 8)
          Text(item.value).foregroundStyle(palette.slate(900)).multilineTextAlignment(.trailing)
        }
        .font(.web(14))
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
          if index > 0 { Rectangle().fill(palette.slate(100)).frame(height: 1) }
        }
      }
      if !entry.notes.isEmpty {
        Text(entry.notes)
          .font(.web(14))
          .foregroundStyle(palette.slate(700))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.top, 12)
      }
      // The files only open: the web's form lets nothing be added or removed when view only.
      if let recordId = entry.recordId, (row.files ?? 0) > 0 {
        SwFileRows(ownerId: recordId, removed: .constant([]), model: model, editable: false)
          .padding(.top, 12)
      }
    }
  }

  private func rows(_ entry: SuEntry, format: CompanyFormat) -> [InfoRow] {
    let list = [
      InfoRow(t("Type"), t(SuDocTypes.label(entry.type))),
      InfoRow(t("Belongs to"), row.owner),
      InfoRow(t("Purpose"), row.purpose),
      InfoRow(t("Number"), entry.number),
      InfoRow(t("Issued by"), entry.issuer),
      InfoRow(t("Issue date"), format.date(entry.issueDate)),
      InfoRow(t("Expiry date"), format.date(entry.expiryDate)),
      InfoRow(t("Renewal cost"), entry.renewalCost > 0 ? format.money(entry.renewalCost) : ""),
    ]
    return list.filter { !$0.value.isEmpty }
  }
}

// MARK: Vehicles

/// `/compliance/vehicles`: each vehicle with its driver and its papers.
struct SuVehiclesPage: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var list = "current"
  @State private var editing: SwVehicleDraft?
  @State private var paper: SwDocDraft?
  @State private var renewing: SwRenewing?
  @State private var linking = false
  @State private var detail: SuDocumentRow?
  @State private var detailOpen = false

  var body: some View {
    let register = SuRegister(model.one)
    WebPage(refresh: { [model] in await model.one.sync() }) {
      SuComplianceHeader(current: .vehicles, extras: register.extras) {
        if register.extras {
          SwVehicleActions(register: register, linking: $linking) { editing = $0 }
        }
      }
      // Until the whole copy is here: the company record can come before its papers.
      if suLoading(model, empty: true) {
        SuLoadingCard()
      } else if !register.extras {
        Card {
          WebEmptyState(
            icon: .car, title: t("Vehicles are switched off"),
            description: t(
              "Switch on contracts, customers and vehicles in the compliance settings to keep each vehicle with its papers and its driver."
            )
          ) {
            if SwAccess(model, app: .compliance).edits {
              WebButton(t("Compliance settings"), icon: .settings2, variant: .outline) {
                router.push(.settings(section: "compliance"))
              }
            }
          }
        }
      } else {
        cloudNotice
        vehicles(register)
      }
    }
    .swVehicleDialog($editing, model: model)
    .swDocumentDialog($paper, model: model)
    .swRenewDialog($renewing, model: model)
    .webDialog(isPresented: $detailOpen, title: detail?.title ?? "") {
      if let detail {
        SuDocumentDetail(row: detail, format: model.one.format)
      }
    }
  }

  /// While the company's database has no vehicles yet (version 16), as the website says.
  @ViewBuilder private var cloudNotice: some View {
    if model.one.cloudKnown, let cloud = model.one.cloud, !cloud.has("tables_v16") {
      let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
      HStack(alignment: .top, spacing: 12) {
        IconView(.circleAlert, size: 20).foregroundStyle(palette[.amber(600)])
        Text(
          t(
            "The cloud keeps vehicles once the owner of the company runs the latest database script. Until then they can’t be added or changed."
          )
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(700))
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(16)
      .background(palette[.amber(50)].opacity(0.6), in: shape)
      .overlay { shape.strokeBorder(palette[.amber(200)], lineWidth: 1) }
    }
  }

  @ViewBuilder
  private func vehicles(_ register: SuRegister) -> some View {
    if register.vehicles.isEmpty {
      Card {
        WebEmptyState(
          icon: .car, title: t("No vehicles yet"),
          description: t(
            "Add the company’s vehicles to keep their registration, insurance and other papers together.")
        ) {
          // `canChange`: not view only, and a cloud that keeps vehicles.
          if SwVehicleActions.editable(model), let companyId = register.company?.rid {
            WebButton(t("Add vehicle"), icon: .plus) {
              editing = SwVehicleDraft(SwVehicles.newVehicle(companyId: companyId), isNew: true)
            }
          }
        }
      }
    } else {
      SuVehicleList(
        register: register, list: $list, onEdit: { editing = SwVehicleDraft($0, isNew: false) },
        onAddPaper: { addPaper($0, register: register) },
        onPaper: { doc in
          if SwAccess(model, app: .compliance).edits && SwComplianceGate.documents {
            paper = SwDocDraft(doc, isNew: false)
          } else {
            detail = register.storedRow(doc)
            detailOpen = true
          }
        },
        onRenew: { entry, owner in renewing = SwRenewing(entry: entry, owner: owner) })
    }
    unlinkedNote(register)
  }

  /// A paper for a vehicle: its registration to start with.
  private func addPaper(_ vehicle: JSONValue, register: SuRegister) {
    guard let companyId = register.company?.rid else { return }
    paper = SwDocDraft.new(
      companyId: companyId,
      [
        "ownerType": "vehicle", "vehicleId": .string(vehicle.rid), "ownerName": .string(vehicle.str("plate")),
        "type": "vehicle_registration",
      ])
  }

  /// For those who can't link them (`!canChange`): the papers naming a
  /// vehicle by its plate only. Those who can have Link vehicles.
  @ViewBuilder
  private func unlinkedNote(_ register: SuRegister) -> some View {
    let groups = SwVehicles.unlinked(documents: register.documents, vehicles: register.vehicles)
    let unlinked = groups.reduce(0) { $0 + $1.documents.count }
    if unlinked > 0 && !SwVehicleActions.editable(model) {
      VStack(alignment: .leading, spacing: 0) {
        Text(
          tp(
            unlinked, "{count} vehicle paper in the register isn’t linked to a vehicle.",
            "{count} vehicle papers in the register aren’t linked to a vehicle.")
        )
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
        SuLink(t("Open the register"), size: 12) { router.push(.complianceDocuments) }
      }
      .padding(.top, 16)
    }
  }
}

private struct SuVehicleList: View {
  let register: SuRegister
  @Binding var list: String
  let onEdit: (JSONValue) -> Void
  let onAddPaper: (JSONValue) -> Void
  let onPaper: (JSONValue) -> Void
  let onRenew: (SuEntry, String) -> Void

  var body: some View {
    let archivedCount = register.vehicles.filter { $0.flag("archived") }.count
    let shown = list == "archived" && archivedCount > 0 ? "archived" : "current"
    let vehicles = register.vehicles
      .filter { $0.flag("archived") == (shown == "archived") }
      .sorted { $0.str("plate").localizedCompare($1.str("plate")) == .orderedAscending }
    if archivedCount > 0 {
      ListCard {
        Segmented(selection: $list, options: options(archived: archivedCount))
      } rows: {
        rows(vehicles)
      }
    } else {
      ListCard(rows: { rows(vehicles) })
    }
  }

  private func options(archived: Int) -> [SegmentOption<String>] {
    [
      SegmentOption("current", t("Current vehicles"), count: register.vehicles.count - archived),
      SegmentOption("archived", t("Archived"), count: archived),
    ]
  }

  @ViewBuilder
  private func rows(_ vehicles: [JSONValue]) -> some View {
    if vehicles.isEmpty {
      SuNoMatch(t("Every vehicle is archived."))
    } else {
      ForEach(vehicles.map(Rec.init)) { record in
        SuVehicleRow(
          vehicle: record.raw, register: register, onEdit: onEdit, onAddPaper: onAddPaper, onPaper: onPaper,
          onRenew: onRenew)
      }
    }
  }
}

/// A vehicle: its plate, what it is and who drives it, then its papers.
private struct SuVehicleRow: View {
  let vehicle: JSONValue
  let register: SuRegister
  let onEdit: (JSONValue) -> Void
  let onAddPaper: (JSONValue) -> Void
  /// A paper changed in the register's form (`Edit {document}`).
  let onPaper: (JSONValue) -> Void
  let onRenew: (SuEntry, String) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let plate = vehicle.str("plate")
    VStack(alignment: .leading, spacing: 0) {
      line
      HStack(spacing: 20) {
        // `!readOnly`, as on the website: whether the cloud keeps vehicles yet or not.
        if SwAccess(model, app: .compliance).edits && SwComplianceGate.documents {
          WebButton(t("Add paper"), icon: .filePlus2, variant: .outline, size: .sm) { onAddPaper(vehicle) }
            .accessibilityLabel(Text(t("Add a paper for {plate}", ["plate": plate])))
        }
        // Always: view only, the form opens locked, with Close.
        WebButton(t("Edit"), icon: .pencil, variant: .ghost, size: .sm) { onEdit(vehicle) }
          .accessibilityLabel(Text(t("Edit {plate}", ["plate": plate])))
      }
      .environment(\.plainButtons, true)
      .padding(.horizontal, 16)
      .padding(.top, -4)
      .padding(.bottom, 8)
    }
  }

  private var line: some View {
    let papers = ownPapers
    return SuRow {
      VStack(alignment: .leading, spacing: 0) {
        FlowLayout(spacing: 8, lineSpacing: 4) {
          Text(vehicle.str("plate")).font(.web(16, .medium)).foregroundStyle(palette.slate(900))
          if vehicle.flag("archived") { Badge(t("Archived"), tone: .gray) }
        }
        let line = suJoin([about, driver])
        if !line.isEmpty {
          Text(line).font(.web(12)).foregroundStyle(palette.slate(500)).padding(.top, 2)
        }
        if papers.isEmpty {
          Text(t("No papers yet.")).font(.web(12)).foregroundStyle(palette.slate(500)).padding(.top, 8)
        } else {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(papers.map(Rec.init)) { record in
              paper(record.raw)
            }
          }
          .padding(.leading, 16)
          .overlay(alignment: .leading) { Rectangle().fill(palette.slate(100)).frame(width: 2) }
          .padding(.top, 12)
        }
      }
    }
  }

  /// "Toyota Hilux 2022".
  private var about: String {
    let year = vehicle.number("year").map { String($0.wholeCount) }
    return suJoin([vehicle.str("make"), vehicle.str("model"), year], " ")
  }

  /// "Driver: Sara", for those who see employees.
  private var driver: String {
    guard OwnerLimits.opensPeople(model), let employee = register.employee(vehicle.text("driverEmployeeId")) else {
      return ""
    }
    return t("Driver: {name}", ["name": localName(employee)])
  }

  /// Its papers (confidential ones only for those Maham People is open to), the first to expire first.
  private var ownPapers: [JSONValue] {
    let papers = SuPaperGate(model)
    let id = vehicle.rid
    let own = register.documents.filter { doc in
      doc.str("vehicleId") == id && !doc.flag("archived") && papers.shows(document: doc)
    }
    return own.sorted { ($0.text("expiryDate") ?? "9999") < ($1.text("expiryDate") ?? "9999") }
  }

  private func paper(_ doc: JSONValue) -> some View {
    let entry = SuCompliance.recordEntry(doc, days: register.reminderDays, byType: register.reminderDaysByType)
    let info = SuCompliance.expiry(entry.expiryDate, entry.reminderDays, on: DocRules.today)
    let format = model.one.format
    return HStack(alignment: .top, spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        Text(SuCompliance.title(entry)).font(.web(14)).foregroundStyle(palette.slate(800))
        let line = suJoin([doc.str("number"), entry.expiryDate.map { format.date($0) }])
        if !line.isEmpty {
          Text(line).font(.web(12)).foregroundStyle(palette.slate(500))
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      VStack(alignment: .trailing, spacing: 2) {
        SuExpiryBadge(info: info)
        HStack(spacing: 16) {
          if SwAccess(model, app: .compliance).edits && SwComplianceGate.renews(entry) {
            WebButton(t("Renew"), icon: .refreshCw, variant: .outline, size: .xs) {
              onRenew(entry, vehicle.str("plate"))
            }
            .accessibilityLabel(Text(t("Renew {document}", ["document": SuCompliance.title(entry)])))
          }
          if SwAccess(model, app: .compliance).edits && SwComplianceGate.documents {
            WebButton(t("Edit"), icon: .pencil, variant: .ghost, size: .xs) { onPaper(doc) }
              .accessibilityLabel(Text(t("Edit {document}", ["document": SuCompliance.title(entry)])))
          } else {
            // View only: its details, as the website opens its form locked.
            WebButton(t("View"), icon: .eye, variant: .ghost, size: .xs) { onPaper(doc) }
              .accessibilityLabel(Text(SuCompliance.title(entry)))
          }
        }
        .environment(\.plainButtons, true)
      }
    }
  }
}
