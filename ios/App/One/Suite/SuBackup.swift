import MahamKit
import SwiftUI

// Back up (`exportBackup`, `backupFile`, `backupFileName`, src/db/backup.ts;
// the Back up section of src/pages/settings/data.tsx): the company with
// everything that belongs to it, as it is on this iPhone, in the web's
// backup format, so the web restores it. Files kept in the cloud go in only
// when the person says so (downloaded into the backup, never kept here);
// those without content are listed in `missingFiles`.

@MainActor
enum SuBackup {
  /// `APP_NAME`, `BACKUP_FORMAT`.
  static let appName = "Maham Books"
  static let format = 1
  /// `MAX_BACKUP_SIZE`, in characters.
  static let maxSize = 400_000_000
  static let lastKey = "maham.lastBackupAt"

  /// `DATA_TABLES`, in the web's order.
  static let tables = [
    "companies", "clients", "products", "taxRates", "documents", "payments", "recurring", "activities", "accounts",
    "journals", "expenses", "attachments", "vatReturns", "bankTransactions", "employees", "complianceDocuments",
    "renewals", "complianceMarks", "peopleSettings", "securityCheques", "assets", "depreciationRuns", "yearEnds",
    "payRuns", "payrollSettings", "leaveRecords", "staffLoans", "finalSettlements", "warehouses", "stockMovements",
    "stockEntries", "landedCosts", "chequeLayouts", "vehicles", "approvals", "letterTemplates", "employeeLetters",
    "staffingCostings", "stockIssues",
  ]

  /// When this iPhone last made a backup.
  static var lastBackup: String? {
    get { UserDefaults.standard.string(forKey: lastKey) }
    set { UserDefaults.standard.set(newValue, forKey: lastKey) }
  }

  /// The company's records by table, as the mirror keeps them.
  static func data(_ one: OneData) -> [String: [JSONValue]] {
    let companyId = one.companyId ?? ""
    var data: [String: [JSONValue]] = [:]
    for table in tables {
      if table == "companies" {
        data[table] = one.company.map { [$0] } ?? []
      } else if let kind = RecordKind(rawValue: table) {
        data[table] = one.records(kind).filter { $0.str("companyId") == companyId }
      } else {
        data[table] = []
      }
    }
    return data
  }

  /// Another company's records by table, as the cloud has them now (every
  /// company is kept in the cloud; this iPhone keeps only the one open).
  static func cloudData(_ api: SupabaseCloudAPI, companyId: String) async throws -> [String: [JSONValue]] {
    // The records as they are now, page by page in the order they last
    // changed (`recordsAfter`): unlike the change feed (`pull_records`), it
    // has no deletions to skip and no "too old" point to fall behind.
    var latest: [String: (rev: Int64, row: PulledRow)] = [:]
    var since: Int64 = 0
    while true {
      let rows = try await api.recordsAfter(company: companyId, since: since, limit: 1000)
      for row in rows {
        let key = "\(row.tbl)/\(row.id)"
        if let seen = latest[key], seen.rev >= row.rev { continue }
        latest[key] = (row.rev, row)
      }
      guard let last = rows.map(\.rev).max(), rows.count == 1000, last > since else { break }
      since = last
    }
    var data: [String: [JSONValue]] = Dictionary(uniqueKeysWithValues: tables.map { ($0, []) })
    for (_, entry) in latest.sorted(by: { $0.key < $1.key }) where !entry.row.deleted {
      guard let record = entry.row.data, data[entry.row.tbl] != nil else { continue }
      data[entry.row.tbl, default: []].append(record)
    }
    return data
  }

  /// Several companies' records in one backup (`exportBackup()` of every company).
  static func merged(_ parts: [[String: [JSONValue]]]) -> [String: [JSONValue]] {
    var data: [String: [JSONValue]] = [:]
    for table in tables { data[table] = parts.flatMap { $0[table] ?? [] } }
    return data
  }

  /// `filesWithoutContent(backup)`: files kept in the cloud, with no content here.
  static func inCloud(_ data: [String: [JSONValue]]) -> [JSONValue] {
    (data["attachments"] ?? []).filter { ($0.text("dataUrl") ?? "").isEmpty }
  }

  /// The backup file (`backupFile`): `missingFiles` lists the files left without content.
  static func file(_ data: [String: [JSONValue]], exportedAt: String) throws -> Data {
    var fields: [String: JSONValue] = [
      "app": .string(appName), "format": .number(Double(format)), "exportedAt": .string(exportedAt),
      "data": .object(data.mapValues { .array($0) }),
    ]
    let missing = inCloud(data).map { file -> JSONValue in
      .object([
        "id": file["id"] ?? .null, "companyId": file["companyId"] ?? .null, "ownerId": file["ownerId"] ?? .null,
        "name": file["name"] ?? .null, "type": file["type"] ?? .null, "size": file["size"] ?? .null,
      ])
    }
    if !missing.isEmpty { fields["missingFiles"] = .array(missing) }
    return try JSONEncoder().encode(JSONValue.object(fields))
  }

  /// `backupFileName(company)`: letters and digits only, dated in UTC.
  static func fileName(_ company: JSONValue?) -> String {
    let stamp = String(Defaults.nowStamp(Date()).prefix(10))
    var slug = ""
    var dash = false
    for scalar in (company?.str("name") ?? "").lowercased().unicodeScalars {
      if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
        if dash && !slug.isEmpty { slug.append("-") }
        dash = false
        slug.unicodeScalars.append(scalar)
      } else {
        dash = true
      }
    }
    return "MahamBooks-backup\(slug.isEmpty ? "" : "-\(slug)")-\(stamp).json"
  }

  /// The cloud files' content put in, for the backup only (`addCloudFiles`). Returns those that failed.
  static func addCloudFiles(
    _ model: AppModel, _ data: inout [String: [JSONValue]], progress: (Int, Int) -> Void
  ) async -> Int {
    var files = data["attachments"] ?? []
    let total = files.filter { ($0.text("dataUrl") ?? "").isEmpty }.count
    var done = 0
    var failed = 0
    for index in files.indices where (files[index].text("dataUrl") ?? "").isEmpty {
      if let content = try? await model.one.fileContent(files[index]) {
        let type = files[index].str("type").isEmpty ? content.type : files[index].str("type")
        files[index].set("dataUrl", .string(CloudFiles.dataURL(content.data, type: type)))
      } else {
        failed += 1
      }
      done += 1
      progress(done, total)
    }
    data["attachments"] = files
    return failed
  }
}

/// "Back up {name}", with the question about files kept in the cloud.
struct SuBackupSection: View {
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var busy = false
  @State private var asking: (count: Int, bytes: Int)?
  @State private var progress: (done: Int, total: Int)?
  @State private var last = SuBackup.lastBackup
  /// Every company of the account, or the one open.
  @State private var all = false
  /// What the backup holds, read once per backup.
  @State private var gathered: [String: [JSONValue]]?

  var body: some View {
    let format = model.one.format
    let name = model.one.company.map { localName($0) } ?? ""
    Card {
      CardHeader(
        t("Back up"),
        description: last.map { t("Last backup: {date}", ["date": format.dateTime($0)]) }
          ?? t("No backup made yet from this iPhone."))
      CardBody {
        FlowLayout(spacing: 8, lineSpacing: 8) {
          WebButton(t("Back up {name}", ["name": name]), icon: .download, loading: busy && !all) {
            all = false
            Task { await start() }
          }
          if model.business.companies.count > 1 {
            WebButton(t("Back up all companies"), icon: .download, variant: .outline, loading: busy && all) {
              all = true
              Task { await start() }
            }
          }
        }
        if let progress {
          Text(
            t(
              "Downloading files from the cloud: {done} of {total}",
              ["done": "\(progress.done)", "total": "\(progress.total)"])
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(600))
        }
      }
    }
    .webDialog(
      isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
      title: tp(asking?.count ?? 0, "{count} file is kept only in the cloud", "{count} files are kept only in the cloud"),
      description: tp(
        asking?.count ?? 0,
        "It is {size}. Included, it is downloaded into this backup only and not kept on this device.",
        "Together they are {size}. Included, they are downloaded into this backup only and not kept on this device.",
        ["size": ByteCountFormatter.string(fromByteCount: Int64(asking?.bytes ?? 0), countStyle: .file)])
    ) {
      EmptyView()
    } footer: {
      WebButton(t("Cancel"), variant: .outline) { asking = nil }
      WebButton(t("Back up without them (they stay in the cloud)"), variant: .outline) {
        asking = nil
        Task { await make(include: false) }
      }
      WebButton(t("Include them in the backup")) {
        asking = nil
        Task { await make(include: true) }
      }
    }
  }

  /// The records of the open company, and with `all` those of the others from the cloud.
  private func gather() async -> [String: [JSONValue]]? {
    let own = SuBackup.data(model.one)
    guard all else { return own }
    guard let api = model.one.teamAPI else { return own }
    var parts = [own]
    for company in model.business.companies where company.id != model.one.companyId {
      do {
        parts.append(try await SuBackup.cloudData(api, companyId: company.id))
      } catch {
        model.toast = Toast(kind: .error, message: SwTeamWords.message(error))
        return nil
      }
    }
    return SuBackup.merged(parts)
  }

  private func start() async {
    busy = true
    let data = await gather()
    busy = false
    guard let data else { return }
    gathered = data
    let files = SuBackup.inCloud(data)
    if files.isEmpty {
      await make(include: false)
    } else {
      asking = (files.count, files.reduce(0) { $0 + Int($1.num("size")) })
    }
  }

  private func make(include: Bool) async {
    busy = true
    defer {
      busy = false
      progress = nil
    }
    var data = gathered ?? SuBackup.data(model.one)
    if include {
      let failed = await SuBackup.addCloudFiles(model, &data) { done, total in progress = (done, total) }
      if failed > 0 {
        model.toast = Toast(
          kind: .error,
          message: tp(failed, "{count} file is not in this backup.", "{count} files are not in this backup."))
      }
    }
    do {
      let exportedAt = Defaults.nowStamp(Date())
      let content = try SuBackup.file(data, exportedAt: exportedAt)
      if content.count > SuBackup.maxSize {
        let size = t(
          "The backup would be about {size}, too large for one file.",
          ["size": ByteCountFormatter.string(fromByteCount: Int64(content.count), countStyle: .file)])
        model.toast = Toast(kind: .error, message: all ? size + " " + t("Back up one company at a time instead.") : size)
        return
      }
      let url = try AppFiles.write(
        content, name: SuBackup.fileName(all ? nil : model.one.company), type: "application/json",
        key: "backup-\(exportedAt)")
      Presenter.share(url, text: "") { shared in
        guard shared else { return }
        SuBackup.lastBackup = exportedAt
        last = exportedAt
        model.toast = Toast(kind: .success, message: t("Backup downloaded. Keep it somewhere safe, such as a cloud drive."))
      }
    } catch {
      model.toast = Toast(kind: .error, message: t("Could not make the backup."))
    }
  }
}
