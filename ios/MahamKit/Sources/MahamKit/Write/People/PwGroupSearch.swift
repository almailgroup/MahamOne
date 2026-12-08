import Foundation

/// People → All companies: another company switched on or off for the
/// search across companies (`setGroupSearch(companyId, on)` for a company
/// that isn't open here). The web saves it on that company's own copy; the
/// app, which keeps only the open company, writes the same records to the
/// cloud for it: its People settings and the activity entry, as that
/// company's devices then read them.
public enum PwGroupSearch {
  /// The changes `setGroupSearch` makes on `records` (that company's
  /// `peopleSettings`), ready to push with the version each had.
  public static func changes(
    company: String, userId: String?, userName: String?, role: MemberRole, on: Bool,
    settings: [CloudRecord], now: Date = Date()
  ) -> [PushChange] {
    var byId: [String: JSONValue] = [:]
    var revs: [String: Int64] = [:]
    for record in settings {
      guard let id = record.data["id"]?.string else { continue }
      byId[id] = record.data
      revs[id] = record.rev
    }
    let snapshot = byId
    let ctx = WriteContext(
      companyId: company, userId: userId, userName: userName, role: role, now: now,
      records: { $0 == "peopleSettings" ? snapshot : [:] })
    PwSettings.setGroupSearch(ctx, on)
    return ctx.changes.compactMap { change in
      guard case .put(let table, let record) = change, let id = record["id"]?.string else { return nil }
      return PushChange(tbl: table, id: id, data: record, baseRev: table == "peopleSettings" ? revs[id] : nil)
    }
  }

  /// Reads that company's People settings from the cloud, makes the change and sends it.
  public static func set(
    _ api: SupabaseCloudAPI, company: String, userId: String?, userName: String?, role: MemberRole, on: Bool
  ) async throws {
    var settings: [CloudRecord] = []
    if let record = try await api.getRecord(company: company, table: "peopleSettings", id: company) {
      settings.append(record)
    }
    let changes = changes(
      company: company, userId: userId, userName: userName, role: role, on: on, settings: settings)
    guard !changes.isEmpty else { return }
    _ = try await api.pushRecords(company: company, changes: changes)
  }
}

/// People → All companies: the filters last used on this device, as the web
/// keeps them in the browser (`loadFilters`, `saveFilters`), under the same
/// name: the company, the company type, the department, the category and
/// the view; never what was typed in the search. On every visit the page
/// opens with them; a company, type or department no longer listed counts
/// as all there.
public struct PwAllCompaniesFilters: Equatable, Sendable {
  /// `FILTERS_KEY` (an old storage name, kept as on the web).
  public static let key = "almailbooks.people.all-companies"
  /// `VIEWS`.
  public static let views = ["current", "left", "all"]

  public var companyId: String?
  /// A company type's id.
  public var typeId: String?
  public var department: String?
  /// A category filter, or the stateless among the expatriates.
  public var category: String?
  /// Current employees unless asked otherwise.
  public var view: String?

  public init(
    companyId: String? = nil, typeId: String? = nil, department: String? = nil, category: String? = nil,
    view: String? = nil
  ) {
    self.companyId = companyId
    self.typeId = typeId
    self.department = department
    self.category = category
    self.view = view
  }

  /// `loadFilters()`: what was saved, each value only when it can be one
  /// (text that isn't empty, a category of `categories`, a view of
  /// `views`); text that isn't a saved object of them, none.
  public static func read(_ raw: String?, categories: [String]) -> PwAllCompaniesFilters {
    guard let raw, let parsed = try? SyncJSON.parse(raw), case .object(let saved) = parsed else { return .init() }
    func text(_ key: String) -> String? {
      guard case .string(let value)? = saved[key], !value.isEmpty else { return nil }
      return value
    }
    return PwAllCompaniesFilters(
      companyId: text("companyId"), typeId: text("typeId"), department: text("department"),
      category: text("category").flatMap { categories.contains($0) ? $0 : nil },
      view: text("view").flatMap { views.contains($0) ? $0 : nil })
  }

  /// `saveFilters(filters)`: `JSON.stringify({ companyId, typeId, department, category, view })`,
  /// the values not chosen left out.
  public var json: String {
    let pairs: [(String, String?)] = [
      ("companyId", companyId), ("typeId", typeId), ("department", department), ("category", category),
      ("view", view),
    ]
    let saved = pairs.compactMap { key, value in value.map { WebJS.quote(key) + ":" + WebJS.quote($0) } }
    return "{" + saved.joined(separator: ",") + "}"
  }
}
