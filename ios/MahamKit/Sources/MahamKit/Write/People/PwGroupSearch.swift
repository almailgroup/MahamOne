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
