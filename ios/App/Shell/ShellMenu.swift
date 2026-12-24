import SwiftUI

// Every page of Maham One, by where it is found: the Sales tab, the People
// tab, and More, whose bigger subjects (Purchases, Items and stock,
// Accounting, Compliance) open a list of their own. Two taps at most to any
// list. The company's switches (`NavCondition`) and the person's access show
// or hide a row, as the website's menu does.

/// One row that opens a page.
struct MenuLink: Identifiable, Sendable {
  let to: String
  /// An English key.
  let label: String
  let icon: Icon
  var tint: RowTint = .primary
  /// What is inside, in a few words (an English key).
  var note: String?
  var only: NavCondition?
  /// The app the page is of, for the person's access to it.
  var app: SuiteAppID = .books

  var id: String { to }
}

/// Rows under one heading.
struct MenuSection: Identifiable, Sendable {
  /// An English key; "" for none.
  var title = ""
  let links: [MenuLink]

  var id: String { title + (links.first?.to ?? "") }
}

enum ShellMenu {
  /// The subjects of More that open a list of their own.
  enum Group: String, Hashable, CaseIterable, Sendable {
    case purchases, items, accounting, compliance

    /// An English key.
    var title: String {
      switch self {
      case .purchases: "Purchases"
      case .items: "Items and stock"
      case .accounting: "Accounting"
      case .compliance: "Compliance"
      }
    }

    var links: [MenuLink] {
      switch self {
      case .purchases:
        [
          MenuLink(to: "/bills", label: "Bills", icon: .receipt),
          MenuLink(to: "/expenses", label: "Expenses", icon: .wallet, tint: .amber),
          MenuLink(to: "/vendors", label: "Vendors", icon: .truck, tint: .green),
          MenuLink(to: "/payments-made", label: "Payments made", icon: .arrowUpRight, tint: .teal),
          MenuLink(to: "/purchase-orders", label: "Purchase orders", icon: .shoppingCart, tint: .blue),
          MenuLink(to: "/vendor-credits", label: "Vendor credits", icon: .receiptText, tint: .gray),
        ]
      case .items:
        [
          MenuLink(to: "/products", label: "Products & services", icon: .package),
          MenuLink(to: "/inventory", label: "Stock and warehouses", icon: .warehouse, tint: .teal),
          MenuLink(to: "/inventory/issues", label: "Issued items", icon: .shirt, tint: .violet),
          MenuLink(to: "/inventory/count", label: "Stock count", icon: .clipboardCheck, tint: .green),
        ]
      case .accounting:
        [
          MenuLink(to: "/accounts", label: "Chart of accounts", icon: .bookOpen),
          MenuLink(to: "/journals", label: "Manual journals", icon: .notebookPen, tint: .blue),
          MenuLink(to: "/assets", label: "Fixed assets", icon: .armchair, tint: .amber),
          MenuLink(to: "/vat", label: "VAT returns", icon: .receiptText, tint: .green, only: .taxes),
          MenuLink(to: "/year-end", label: "Year-end close", icon: .calendarClock, tint: .gray),
        ]
      case .compliance:
        [
          MenuLink(
            to: "/compliance", label: "Calendar", icon: .calendarClock, tint: .red, app: .compliance),
          MenuLink(
            to: "/compliance/documents", label: "Documents", icon: .folderCheck, tint: .amber, app: .compliance),
          MenuLink(
            to: "/compliance/vehicles", label: "Vehicles", icon: .car, tint: .blue, only: .registerExtras,
            app: .compliance),
          MenuLink(to: "/files", label: "Files", icon: .fileSearch, tint: .gray, only: .fileFinder, app: .compliance),
        ]
      }
    }

    /// What the "+" of the group's page makes.
    var creates: [CreateAction] {
      switch self {
      case .purchases:
        [CreateActions.bill, CreateActions.expense, CreateActions.paymentOut, CreateActions.purchaseOrder,
          CreateActions.vendorCredit, CreateActions.vendor]
      case .items: [CreateActions.product, CreateActions.stockAdjustment, CreateActions.stockIssue]
      case .accounting: [CreateActions.journal, CreateActions.asset]
      case .compliance: []
      }
    }
  }

  // MARK: The Sales tab

  static let sales: [MenuSection] = [
    MenuSection(links: [
      MenuLink(to: "/invoices", label: "Invoices", icon: .fileText),
      MenuLink(to: "/quotes", label: "Quotes", icon: .scrollText, tint: .violet),
      MenuLink(to: "/clients", label: "Clients", icon: .users, tint: .green),
      MenuLink(to: "/payments", label: "Payments received", icon: .arrowDownLeft, tint: .teal),
    ]),
    MenuSection(
      title: "Other documents",
      links: [
        MenuLink(to: "/recurring", label: "Recurring invoices", icon: .repeat, tint: .blue),
        MenuLink(to: "/proformas", label: "Proforma invoices", icon: .fileClock, tint: .blue),
        MenuLink(to: "/sales-orders", label: "Sales orders", icon: .clipboardList, tint: .blue),
        MenuLink(to: "/delivery-notes", label: "Delivery notes", icon: .packageCheck, tint: .blue),
        MenuLink(to: "/credits", label: "Credit notes", icon: .fileMinus, tint: .blue),
      ]),
    MenuSection(
      title: "New business",
      links: [
        MenuLink(to: "/crm", label: "Pipeline", icon: .kanbanSquare, tint: .amber, app: .crm),
        MenuLink(to: "/crm/prospects", label: "Prospects", icon: .userSearch, tint: .amber, app: .crm),
      ]),
  ]

  static let salesCreates: [CreateAction] = [
    CreateActions.invoice, CreateActions.quote, CreateActions.paymentIn, CreateActions.client, CreateActions.proforma,
    CreateActions.salesOrder, CreateActions.deliveryNote, CreateActions.credit, CreateActions.recurring,
  ]

  // MARK: The People tab

  static let people: [MenuSection] = [
    MenuSection(links: [
      MenuLink(to: "/employees", label: "Employees", icon: .idCard, app: .people),
      MenuLink(to: "/payroll", label: "Payroll", icon: .walletCards, tint: .green, app: .people),
      MenuLink(to: "/payroll/leave", label: "Leave", icon: .calendarDays, tint: .amber, app: .people),
      MenuLink(to: "/people/directory", label: "Directory", icon: .contact, tint: .blue, app: .people),
    ]),
    MenuSection(
      title: "Papers and money",
      links: [
        MenuLink(to: "/people/letters", label: "Letters", icon: .mails, tint: .violet, app: .people),
        MenuLink(to: "/payroll/loans", label: "Staff loans", icon: .handCoins, tint: .teal, app: .people),
        MenuLink(
          to: "/people/costing", label: "Manpower costing", icon: .calculator, tint: .blue, only: .costing,
          app: .people),
      ]),
    MenuSection(
      title: "Overview and settings",
      links: [
        MenuLink(to: "/people", label: "Overview", icon: .layoutDashboard, tint: .gray, app: .people),
        MenuLink(
          to: "/approvals", label: "Approvals", icon: .clipboardCheck, tint: .gray, only: .payrollApprovals,
          app: .people),
        MenuLink(to: "/payroll/leave-reasons", label: "Leave reasons", icon: .tags, tint: .gray, app: .people),
        MenuLink(
          to: "/payroll/settings", label: "Payroll settings", icon: .slidersHorizontal, tint: .gray, app: .people),
      ]),
  ]

  static let peopleCreates: [CreateAction] = [CreateActions.employee, CreateActions.letter, CreateActions.costing]

  // MARK: More

  static let money: [MenuLink] = [
    MenuLink(
      to: "/menu/purchases", label: "Purchases", icon: .shoppingCart, tint: .amber, note: "Bills, expenses, vendors"),
    MenuLink(to: "/banking", label: "Banking", icon: .landmark, tint: .green),
    MenuLink(to: "/cheques", label: "Cheques", icon: .walletCards, tint: .teal),
    MenuLink(
      to: "/menu/items", label: "Items and stock", icon: .package, tint: .violet,
      note: "Products, warehouses, stock count"),
    MenuLink(
      to: "/menu/accounting", label: "Accounting", icon: .bookOpen, tint: .primary,
      note: "Accounts, journals, assets"),
    MenuLink(to: "/reports", label: "Reports", icon: .chartColumn, tint: .blue),
    MenuLink(to: "/books", label: "Dashboard", icon: .layoutDashboard, tint: .gray),
  ]

  static let office: [MenuLink] = [
    MenuLink(
      to: "/approvals", label: "Approvals", icon: .clipboardCheck, tint: .green, only: .approvals),
    MenuLink(
      to: "/menu/compliance", label: "Compliance", icon: .shieldCheck, tint: .red,
      note: "Deadlines, licences and papers", app: .compliance),
  ]
}

/// Which tab a page is in, and the pages under it there: a payment made is
/// in More, over Purchases and Payments made.
enum ShellPlaces {
  struct Place: Equatable {
    let tab: ShellTab
    let parents: [Route]
  }

  static func place(of route: Route, people: Bool) -> Place {
    let path = PathMatch.pathOnly(route.path)
    if case .menu = route { return Place(tab: .more, parents: []) }
    // Employees of several companies: opened from the directory.
    if route == .allCompanies { return Place(tab: people ? .people : .more, parents: people ? [.directory] : []) }
    if let list = list(of: path, in: ShellMenu.sales.flatMap(\.links)) {
      return Place(tab: .sales, parents: parents(list, of: route))
    }
    let peopleLinks = ShellMenu.people.flatMap(\.links).filter { $0.to != "/approvals" }
    if let list = list(of: path, in: peopleLinks) {
      // Not theirs to open: the page says so, in More.
      return people ? Place(tab: .people, parents: parents(list, of: route)) : Place(tab: .more, parents: [])
    }
    for group in ShellMenu.Group.allCases {
      if let list = list(of: path, in: group.links) {
        return Place(tab: .more, parents: [.menu(group)] + parents(list, of: route))
      }
    }
    if let list = list(of: path, in: ShellMenu.money + ShellMenu.office) {
      return Place(tab: .more, parents: parents(list, of: route))
    }
    if case .settings(section: .some) = route { return Place(tab: .more, parents: [.settings(section: nil)]) }
    return Place(tab: .more, parents: [])
  }

  /// The list a page belongs to: the link its address starts with, the longest one.
  private static func list(of path: String, in links: [MenuLink]) -> String? {
    links.map(\.to).filter { path == $0 || path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
  }

  private static func parents(_ list: String, of route: Route) -> [Route] {
    let page = Route(path: list)
    return page == route ? [] : [page]
  }
}

extension SuiteState {
  /// Whether a row shows: the company's switch for it is on, and the person may open its app.
  func shows(_ link: MenuLink) -> Bool {
    guard flags.shows(link.only) else { return false }
    // Maham Compliance's list holds nothing but its own pages.
    return access(link.app).canOpen
  }

  /// The sections with a row to show.
  func visible(_ sections: [MenuSection]) -> [MenuSection] {
    sections.map { MenuSection(title: $0.title, links: $0.links.filter(shows)) }.filter { !$0.links.isEmpty }
  }

  /// What the person may make, of `actions` (nothing for someone who may only look).
  func allowed(_ actions: [CreateAction]) -> [CreateAction] {
    let may = Set(createGroups(current: .books).flatMap(\.actions).map(\.id))
    return actions.filter { may.contains($0.id) }
  }
}
