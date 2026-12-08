import Foundation

// The import's records and results (src/db/import.ts: ImportOptions,
// ImportContext, RowIssue, PlannedRow, ImportPlan, ImportResult; and
// src/db/import-employees.ts: EmployeeImportSummary, EmployeeRecord).

/// What a file is imported with (`ImportOptions`).
public struct ImportOptions: Sendable {
  public enum ContactType: String, Sendable { case customer, vendor }
  public enum DocumentType: String, Sendable { case invoice, bill }

  /// Contacts: who the rows are when the file has no Type column.
  public var contactType: ContactType
  /// Open documents: invoices (customers owe you) or bills (you owe vendors).
  public var documentType: DocumentType
  /// Opening balances, contacts' opening balances and items' stock are as at this date.
  public var asOf: String
  /// How dates are written in the file.
  public var dateFormat: ImportFile.DateFormat
  public var fileName: String
  /// Employees and products: rows for employees or items already here update them (else they are skipped).
  public var updateExisting: Bool
  /// Products: where the stock of rows that name no warehouse goes (defaults to the main one).
  public var warehouseId: String?
  /// Employees: the day documents' expiry and joining dates are judged on (defaults to today).
  public var today: String?
  /// Shows a date in messages (defaults to yyyy-MM-dd), as the web's `fmt.date`.
  public var formatDate: (@Sendable (String) -> String)?
  /// The words the import writes into records and messages (the web's `t`, in the person's language).
  public var translator: I18n.Translator

  public init(
    contactType: ContactType = .customer, documentType: DocumentType = .invoice, asOf: String,
    dateFormat: ImportFile.DateFormat = .dayFirst, fileName: String = "", updateExisting: Bool = false,
    warehouseId: String? = nil, today: String? = nil, formatDate: (@Sendable (String) -> String)? = nil,
    translator: I18n.Translator = .english
  ) {
    self.contactType = contactType
    self.documentType = documentType
    self.asOf = asOf
    self.dateFormat = dateFormat
    self.fileName = fileName
    self.updateExisting = updateExisting
    self.warehouseId = warehouseId
    self.today = today
    self.formatDate = formatDate
    self.translator = translator
  }

  /// The page's `defaultAsOf()`: the last day of the previous month, as balances are usually brought in.
  public static func defaultAsOf(today: String) -> String {
    ISODates.addDays(WebJS.prefix(today, 8) + "01", -1)
  }

  func date(_ iso: String) -> String { formatDate?(iso) ?? iso }
}

/// A value in a row's message, kept so the message can be written in any language.
public enum ImportVar: Sendable, Equatable {
  /// As it is (a value from the file, a name).
  case text(String)
  /// A number, as `String(n)` writes it.
  case number(Double)
  /// A yyyy-MM-dd date, shown with `formatDate`.
  case date(String)
  /// An English key, translated.
  case label(String)
  /// English keys, translated and listed ("A, B and C").
  case labels([String])
}

/// What is wrong or worth knowing about a row (`RowIssue`).
public struct RowIssue: Sendable, Equatable {
  /// error: not imported; skip: left out on purpose; warning/info: imported.
  public enum Level: String, Sendable { case error, skip, warning, info }

  public let level: Level
  /// The English message, a key for `t`.
  public let key: String
  public let vars: [String: ImportVar]
  /// The message as the web shows it, in the plan's language (`options.translator`).
  public let text: String

  /// The message in another language.
  public func text(_ translator: I18n.Translator, formatDate: (String) -> String = { $0 }) -> String {
    RowIssue.render(key, vars, translator, formatDate)
  }

  static func render(
    _ key: String, _ vars: [String: ImportVar], _ tr: I18n.Translator, _ formatDate: (String) -> String
  ) -> String {
    tr.t(key, vars.mapValues { value in
      switch value {
      case .text(let text): text
      case .number(let number): WebJS.numberString(number)
      case .date(let date): formatDate(date)
      case .label(let label): tr.t(label)
      case .labels(let labels): listOf(labels.map { tr.t($0) }, arabic: tr.language == .ar)
      }
    })
  }

  /// `new Intl.ListFormat(language, { type: 'conjunction' }).format(items)`.
  static func listOf(_ items: [String], arabic: Bool) -> String {
    if items.count <= 1 { return items.first ?? "" }
    if arabic { return items.joined(separator: " و") }
    if items.count == 2 { return "\(items[0]) and \(items[1])" }
    return items.dropLast().joined(separator: ", ") + ", and " + items[items.count - 1]
  }
}

/// Makes a plan's messages in its options' language.
struct ImportWords {
  let options: ImportOptions

  func issue(_ level: RowIssue.Level, _ key: String, _ vars: [String: ImportVar] = [:]) -> RowIssue {
    RowIssue(
      level: level, key: key, vars: vars,
      text: RowIssue.render(key, vars, options.translator) { options.date($0) })
  }

  func t(_ key: String, _ vars: [String: String] = [:]) -> String { options.translator.t(key, vars) }
}

/// How a row turned out (`RowStatus`).
public enum RowStatus: String, Sendable {
  case ready, skipped, error
}

/// A contacts row (`ContactRecord`).
public struct ContactRecord: Sendable {
  public var client: JSONValue
  /// Positive: they owe you (customer) or you owe them (vendor).
  public var openingBalance: Double
}

/// An opening balances row (`OpeningRecord`).
public struct OpeningRecord: Sendable {
  public var accountId: String
  public var debit: Double
  public var credit: Double
  public var description: String
}

/// An open invoice or bill (`DocumentRecord`).
public struct DocumentRecord: Sendable {
  public var doc: JSONValue
  /// A contact to add first (shared by every row naming it).
  public var newContact: JSONValue?
  /// An existing contact that also needs the customer or vendor role.
  public var promote: JSONValue?
}

/// Stock a products row brings in, when the file's quantity column is matched (`ProductStock`).
public struct ProductStock: Sendable {
  /// opening: stock the item starts with, at the cost; count: what is on
  /// hand of an item with stock history, the difference posted as a count adjustment.
  public enum Kind: String, Sendable { case opening, count }

  /// "" for the main store, added on import when the company has no warehouse.
  public var warehouseId: String
  public var quantity: Double
  /// Opening stock: cost of one unit (company currency).
  public var unitCost: Double
  public var kind: Kind
  /// Counts: the quantity on record in the warehouse at the end of the stock date.
  public var onRecord: Double
}

/// A products row (`ProductRecord`).
public struct ProductRecord: Sendable {
  /// new: the row adds the item; existing: one already here; repeat: one an earlier row has.
  public enum Source: String, Sendable { case new, existing, `repeat` }

  public var product: JSONValue
  public var source: Source
  /// Existing items: the row changes their details (Update existing items).
  public var update: Bool
  public var stock: ProductStock?
}

/// An employees row (`EmployeeRecord`).
public struct EmployeeRecord: Sendable {
  public var employee: JSONValue
  /// The employee already in the company this row updates.
  public var existing: JSONValue?
  public var drivingLicence: (number: String, expiryDate: String?)?
  /// Leave the employee has left on the import date, from the file (confirmed).
  public var leaveOpening: (date: String, days: Double)?
}

/// What a ready row adds or changes (`ImportRecord`).
public enum ImportRecord: Sendable {
  case contacts(ContactRecord)
  case products(ProductRecord)
  case opening(OpeningRecord)
  case documents(DocumentRecord)
  case employees(EmployeeRecord)
}

/// A row of the file, checked (`PlannedRow`).
public struct PlannedRow: Sendable {
  /// Line number in the file (the header is line 1).
  public var line: Int
  public var status: RowStatus
  public var issues: [RowIssue]
  /// The row's values by column key, for the preview.
  public var cells: [String: String]
  public var record: ImportRecord?
}

/// The stock a products file brings in (`StockImportSummary`).
public struct StockImportSummary: Sendable, Equatable {
  /// Value of the opening stock, in minor units of the company currency.
  public var value = 0
  /// Items getting opening stock, and the warehouses it goes to.
  public var opening = 0
  public var warehouses = 0
  /// Items with stock history whose quantity is a count, and how many differ from the books.
  public var counted = 0
  public var differences = 0
}

/// What an employee file holds and what to check (`EmployeeImportSummary`).
public struct EmployeeImportSummary: Sendable, Equatable {
  public struct Nationalities: Sendable, Equatable {
    public var mapped = 0, unknown = 0, missing = 0, stateless = 0
  }

  public struct Phones: Sendable, Equatable {
    public var kuwaiti = 0, international = 0, kept = 0
  }

  /// New employees, and employees already here that the file updates.
  public var add = 0
  public var update = 0
  /// Rows for employees already in the company (matched by number or Civil ID).
  public var existing = 0
  /// Rows without a name or an employee number.
  public var empty = 0
  /// Notes on the rows that are imported, and the rows with one.
  public var notes = 0
  public var rowsWithNotes = 0
  public var arabicNamesFromFiles = 0
  public var arabicJobTitles = 0
  /// `stateless`: Bedoon, stateless, بدون or غير محدد الجنسية (no country).
  public var nationalities = Nationalities()
  public var phones = Phones()
  /// Account or salary card numbers.
  public var accountNumbers = 0
  public var ibans = 0
  public var drivingLicences = 0
  public var civilIdsToCheck = 0
  /// Documents already expired, and expiring within 60 days.
  public var expired = 0
  public var expiring = 0
  public var futureHireDates = 0
  public var missingHireDates = 0
  /// When the residency expiry comes from a generic "Document Expiry" column.
  public var documentExpiry: (total: Int, sameAsCivilId: Int)?
  /// The file has salaries; without them, salaries are added before payroll.
  public var salaries = false
  /// The file has a leave balance column, and the employees whose balance it gives.
  public var leaveBalanceColumn = false
  public var leaveBalances = 0

  public static func == (a: Self, b: Self) -> Bool {
    a.add == b.add && a.update == b.update && a.existing == b.existing && a.empty == b.empty && a.notes == b.notes
      && a.rowsWithNotes == b.rowsWithNotes && a.arabicNamesFromFiles == b.arabicNamesFromFiles
      && a.arabicJobTitles == b.arabicJobTitles && a.nationalities == b.nationalities && a.phones == b.phones
      && a.accountNumbers == b.accountNumbers && a.ibans == b.ibans && a.drivingLicences == b.drivingLicences
      && a.civilIdsToCheck == b.civilIdsToCheck && a.expired == b.expired && a.expiring == b.expiring
      && a.futureHireDates == b.futureHireDates && a.missingHireDates == b.missingHireDates
      && a.documentExpiry?.total == b.documentExpiry?.total
      && a.documentExpiry?.sameAsCivilId == b.documentExpiry?.sameAsCivilId && a.salaries == b.salaries
      && a.leaveBalanceColumn == b.leaveBalanceColumn && a.leaveBalances == b.leaveBalances
  }
}

/// A file checked row by row, nothing written yet (`ImportPlan`).
public struct ImportPlan: Sendable {
  public var kind: ImportKind
  public var rows: [PlannedRow] = []
  public var ready = 0
  public var skipped = 0
  public var errors = 0
  /// Contacts the import adds on the way (open documents).
  public var newContacts = 0
  /// Opening balances, in minor units of the company currency.
  public var totals: (debit: Int, credit: Int, difference: Int) = (0, 0, 0)
  /// Employees: what the file holds and what to check.
  public var employees: EmployeeImportSummary?
  /// Products: the stock the file brings in, when it has quantities (all or nothing).
  public var stock: StockImportSummary?
  /// Products: new items without an SKU that get the next item codes (items.autoSku).
  public var itemCodes: Int?
  /// Products: rows naming items already here (updated with updateExisting, else skipped).
  public var existing: Int?
  /// Opening balances that debit the inventory account while opening stock
  /// entries already did: what those entries put there, in minor units.
  public var openingStock: Int?

  init(kind: ImportKind) { self.kind = kind }

  /// Opening balances and files with stock are imported only when every row is right.
  public var wholeFile: Bool { kind == .opening || stock != nil }

  /// The page's `blocked`: nothing to import, or a whole-file import with a wrong row.
  public var blocked: Bool { ready == 0 || (wholeFile && errors > 0) }

  /// `finish(plan)`: the counts of each status.
  mutating func finish() {
    ready = rows.filter { $0.status == .ready }.count
    skipped = rows.filter { $0.status == .skipped }.count
    errors = rows.filter { $0.status == .error }.count
  }
}

/// A stock entry the import posted (`Pick<StockEntry, 'id' | 'number' | 'kind'>`).
public struct ImportedStockEntry: Sendable, Equatable {
  public var id: String
  public var number: String
  public var kind: String
}

/// What an import did (`ImportResult`).
public struct ImportResult: Sendable, Equatable {
  public var kind: ImportKind
  public var added: Int
  /// Employees and items already here that were updated.
  public var updated: Int?
  /// Employees: whether the file had salaries (false: add them before payroll).
  public var salaries: Bool?
  public var skipped: Int
  public var newContacts: Int
  /// Opening documents created (contacts' opening balances, open invoices and bills); driving licences (employees).
  public var documents: Int
  public var journalNumber: String?
  /// Products: the stock entries posted (opening stock per warehouse, then counts).
  public var stockEntries: [ImportedStockEntry]?
}

/// What is in stock already, for products files that bring quantities (`ImportStock`).
public struct ImportStock: Sendable {
  /// Items with stock history (movements or posted stock entries), with the date it starts.
  public var history: [String: String]
  public var movements: [JSONValue]
  /// What the opening balances already put on the inventory account, in minor units (debit positive).
  public var inBooks: Int
}

/// Everything a plan needs to know about the company's records (`ImportContext`).
public struct ImportContext: Sendable {
  public var company: JSONValue
  public var clients: [JSONValue]
  public var products: [JSONValue]
  public var accounts: [JSONValue]
  public var documents: [JSONValue]
  public var employees: [JSONValue]
  /// Products: the warehouses and the stock on record.
  public var warehouses: [JSONValue]?
  public var stock: ImportStock?
  /// Opening balances: what opening stock entries already put on the inventory account, in minor units.
  public var openingStock: Int?
}

/// Employees saved so far (`EmployeeImportProgress`).
public struct EmployeeImportProgress: Sendable, Equatable {
  public var done: Int
  public var total: Int

  public init(done: Int, total: Int) {
    self.done = done
    self.total = total
  }
}

/// What an employees import's batches saved: the employees added and
/// updated, and the driving licences put in the documents register.
public struct EmployeeImportTally: Sendable, Equatable {
  public var added = 0
  public var updated = 0
  public var documents = 0
  /// The employees already in the company this import has saved (so a second row naming the same
  /// one isn't taken for a change made somewhere else).
  public var updatedIds: Set<String> = []

  public init() {}

  mutating func add(_ batch: EmployeeImportTally) {
    added += batch.added
    updated += batch.updated
    documents += batch.documents
    updatedIds.formUnion(batch.updatedIds)
  }
}
