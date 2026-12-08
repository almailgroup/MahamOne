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

  /// A file's size as its record says, in bytes (0 when it says none).
  static func byteSize(_ file: JSONValue) -> Int {
    let size = file.num("size")
    return size.isFinite && size > 0 ? Int(min(size, 1e15)) : 0
  }

  /// `contentSize(file)`: what a file's content adds to a backup (a base64 data URL), from its size.
  static func contentSize(_ file: JSONValue) -> Int {
    let type = file.str("type")
    let header = "data:\(type.isEmpty ? "application/octet-stream" : type);base64,"
    return header.utf8.count + (byteSize(file) + 2) / 3 * 4
  }

  /// `formatBytes`.
  static func bytes(_ count: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
  }

  /// `backupProblem(error)`: why a backup could not be made, for a person;
  /// the system's own words for a file that couldn't be written (no space left…).
  static func problem(_ error: Error) -> String {
    if let failure = error as? WriteFailure { return t(failure.message, failure.vars) }
    let system = error as NSError
    if system.domain == NSCocoaErrorDomain || system.domain == NSPOSIXErrorDomain, !system.localizedDescription.isEmpty {
      return system.localizedDescription
    }
    return t("Could not make the backup.")
  }

  /// "Back up all companies": the companies the cloud couldn't give now, left out of the backup.
  static func leftOutWords(_ names: [String]) -> String {
    tp(
      names.count, "{names} could not be downloaded now and is not in this backup.",
      "{names} could not be downloaded now and are not in this backup.",
      ["names": SuBackup.names(names)])
  }

  /// Company names in a sentence ("A, B").
  static func names(_ names: [String]) -> String {
    names.joined(separator: LanguageStore.shared.isArabic ? "، " : ", ")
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
        // `delete file.contentMissing`: its content is in the backup.
        files[index].set("contentMissing", nil)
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

/// The question about the files kept only in the cloud (`CloudFilesQuestion`).
struct SuCloudFiles {
  let count: Int
  /// Their size, in bytes.
  let bytes: Int
  /// The backup's size with them.
  let sizeWith: Int
  /// Whether the backup with them still fits in one file.
  let fits: Bool
}

/// "Back up {name}", with the question about files kept in the cloud
/// (`backup` of data.tsx): a backup already too large is refused before
/// anything is asked; files that won't fit are not offered; files that
/// couldn't come, or came larger than their records said, are left out
/// only once the person agrees.
struct SuBackupSection: View {
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var busy = false
  @State private var asking: SuCloudFiles?
  @State private var progress: (done: Int, total: Int)?
  @State private var last = SuBackup.lastBackup
  /// Every company of the account, or the one open.
  @State private var all = false
  /// What the backup holds, read once per backup.
  @State private var gathered: [String: [JSONValue]]?
  /// The companies the cloud couldn't give now (Back up all companies), by name.
  @State private var leftOut: [String] = []
  /// "Back up without them?"
  @State private var confirm: AwConfirm?
  /// When the question was closed: a dialog put up next waits until it has gone.
  @State private var askedAt: Date?

  var body: some View {
    let format = model.one.format
    let name = model.one.company.map { localName($0) } ?? ""
    // Days since the last backup, as the web counts them (its UTC day to today here).
    let age = last.flatMap { ISODates.daysBetween(String($0.prefix(10)), ISODates.today()) }
    Card {
      CardHeader(
        t("Back up"),
        description: last.map { t("Last backup: {date}", ["date": format.dateTime($0)]) }
          ?? t("No backup made yet from this iPhone.")
      ) {
        if let age, age > 14 {
          Badge(tp(age, "{count} day ago", "{count} days ago"), tone: .amber)
        }
      }
      CardBody {
        // One backup at a time: both buttons wait until it is saved or given up.
        let running = busy || asking != nil || confirm != nil
        FlowLayout(spacing: 8, lineSpacing: 8) {
          WebButton(t("Back up {name}", ["name": name]), icon: .download, loading: busy && !all) {
            all = false
            Task { await start() }
          }
          .disabled(running)
          if model.business.companies.count > 1 {
            WebButton(t("Back up all companies"), icon: .download, variant: .outline, loading: busy && all) {
              all = true
              Task { await start() }
            }
            .disabled(running)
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
      isPresented: Binding(get: { asking != nil }, set: { if !$0 { closeQuestion() } }),
      title: tp(asking?.count ?? 0, "{count} file is kept only in the cloud", "{count} files are kept only in the cloud"),
      description: tp(
        asking?.count ?? 0,
        "It is {size}. Included, it is downloaded into this backup only and not kept on this device.",
        "Together they are {size}. Included, they are downloaded into this backup only and not kept on this device.",
        ["size": SuBackup.bytes(asking?.bytes ?? 0)])
    ) {
      if let asking, !asking.fits {
        Text(
          tp(
            asking.count, "With it the backup would be about {size}, too large for one file.",
            "With them the backup would be about {size}, too large for one file.",
            ["size": SuBackup.bytes(asking.sizeWith)])
        )
        .font(.web(14, .medium))
        .foregroundStyle(palette[.amber(800)])
      }
    } footer: {
      let fits = asking?.fits ?? true
      WebButton(t("Cancel"), variant: .outline) { closeQuestion() }
      WebButton(t("Back up without them (they stay in the cloud)"), variant: fits ? .outline : .primary) {
        closeQuestion()
        Task { await make(include: false) }
      }
      // Files that won't fit are not offered.
      if fits {
        WebButton(t("Include them in the backup")) {
          closeQuestion()
          Task { await make(include: true) }
        }
      }
    }
    .awConfirm($confirm)
  }

  /// The records of the open company, and with `all` those of the others
  /// from the cloud. A company the cloud can't give now (offline, say) is
  /// left out, by name, and the others go on.
  private func gather() async -> (data: [String: [JSONValue]], leftOut: [String]) {
    let own = SuBackup.data(model.one)
    guard all else { return (own, []) }
    let others = model.business.companies.filter { $0.id != model.one.companyId }
    guard let api = model.one.teamAPI else { return (own, others.map(\.name)) }
    var parts = [own]
    var leftOut: [String] = []
    for company in others {
      do {
        parts.append(try await SuBackup.cloudData(api, companyId: company.id))
      } catch {
        leftOut.append(company.name)
      }
    }
    return (SuBackup.merged(parts), leftOut)
  }

  private func start() async {
    guard !busy else { return }
    busy = true
    let found = await gather()
    busy = false
    gathered = found.data
    leftOut = found.leftOut
    // Companies the cloud couldn't give now: left out only once the person agrees.
    if !found.leftOut.isEmpty {
      confirm = AwConfirm(
        title: t("Back up without {names}?", ["names": SuBackup.names(found.leftOut)]),
        description: t(
          "They could not be downloaded now, for example because this device is offline. The backup holds the other companies."
        ),
        confirmLabel: t("Back up without them")
      ) {
        Task {
          askedAt = Date()
          await afterQuestion()
          await carryOn(found.data)
        }
      }
      return
    }
    await carryOn(found.data)
  }

  /// The backup gathered: refused when too large, else the question about the cloud's files, else saved.
  private func carryOn(_ data: [String: [JSONValue]]) async {
    let found = (data: data, leftOut: leftOut)
    // Too large already: refused before anything is asked.
    guard let made = encode(found.data) else { return }
    if made.content.count > SuBackup.maxSize {
      tooLarge(made.content.count)
      return
    }
    let files = SuBackup.inCloud(found.data)
    if files.isEmpty {
      await afterQuestion()
      save(made, data: found.data)
    } else {
      let sizeWith = made.content.count + files.reduce(0) { $0 + SuBackup.contentSize($1) }
      askedAt = nil
      asking = SuCloudFiles(
        count: files.count, bytes: files.reduce(0) { $0 + SuBackup.byteSize($1) }, sizeWith: sizeWith,
        fits: sizeWith <= SuBackup.maxSize)
    }
  }

  private func make(include: Bool) async {
    guard var data = gathered else { return }
    // The backup as it is without the cloud's files, should they not fit.
    let without = data
    let count = SuBackup.inCloud(data).count
    var failed = 0
    if include {
      busy = true
      failed = await SuBackup.addCloudFiles(model, &data) { done, total in progress = (done, total) }
      busy = false
      progress = nil
    }
    guard let made = encode(data) else { return }
    if made.content.count > SuBackup.maxSize {
      guard include else {
        tooLarge(made.content.count)
        return
      }
      // The files were larger than their records said.
      await afterQuestion()
      confirm = AwConfirm(
        title: tp(count, "Back up without {count} file?", "Back up without {count} files?"),
        description: tp(
          count, "With it the backup would be about {size}, too large for one file.",
          "With them the backup would be about {size}, too large for one file.",
          ["size": SuBackup.bytes(made.content.count)]),
        confirmLabel: t("Back up without them (they stay in the cloud)")
      ) { [without] in
        // Once the question has gone, so the share sheet isn't taken down with it.
        Task {
          askedAt = Date()
          await afterQuestion()
          if let again = encode(without) { save(again, data: without) }
        }
      }
      return
    }
    if failed > 0 {
      await afterQuestion()
      confirm = AwConfirm(
        title: tp(failed, "Back up without {count} file?", "Back up without {count} files?"),
        description: t(
          "They are kept in the cloud and could not be downloaded now, for example because this device is offline or signed out. The backup lists them, without their content."
        ),
        confirmLabel: t("Back up without them")
      ) { [made, data] in
        Task {
          askedAt = Date()
          await afterQuestion()
          save(made, data: data)
        }
      }
      return
    }
    // After the question about the files, once it has gone.
    await afterQuestion()
    save(made, data: data)
  }

  /// The backup file (`backupFile`) and when it was made; nil, said why, when it can't be made.
  private func encode(_ data: [String: [JSONValue]]) -> (content: Data, exportedAt: String)? {
    let exportedAt = Defaults.nowStamp(Date())
    do {
      return (try SuBackup.file(data, exportedAt: exportedAt), exportedAt)
    } catch {
      model.toast = Toast(kind: .error, message: SuBackup.problem(error))
      return nil
    }
  }

  /// Saves the backup (`saveFile`); once it is shared, says what it lacks.
  private func save(_ made: (content: Data, exportedAt: String), data: [String: [JSONValue]]) {
    if made.content.count > SuBackup.maxSize {
      tooLarge(made.content.count)
      return
    }
    // The files listed without their content, and the companies left out.
    let missing = SuBackup.inCloud(data).count
    let companies = leftOut
    let exportedAt = made.exportedAt
    do {
      let url = try AppFiles.write(
        made.content, name: SuBackup.fileName(all ? nil : model.one.company), type: "application/json",
        key: "backup-\(exportedAt)")
      Presenter.share(url, text: "") { shared in
        guard shared else { return }
        // A backup without some companies isn't counted as the last full one.
        if companies.isEmpty {
          SuBackup.lastBackup = exportedAt
          last = exportedAt
        }
        var message = t("Backup downloaded. Keep it somewhere safe, such as a cloud drive.")
        if missing > 0 {
          message += " " + tp(missing, "{count} file is not in this backup.", "{count} files are not in this backup.")
        }
        if !companies.isEmpty { message += " " + SuBackup.leftOutWords(companies) }
        model.toast = Toast(kind: .success, message: message)
      }
    } catch {
      model.toast = Toast(kind: .error, message: SuBackup.problem(error))
    }
  }

  /// Refused: one file can't hold it.
  private func tooLarge(_ size: Int) {
    let text = t("The backup would be about {size}, too large for one file.", ["size": SuBackup.bytes(size)])
    model.toast = Toast(kind: .error, message: all ? text + " " + t("Back up one company at a time instead.") : text)
  }

  private func closeQuestion() {
    asking = nil
    askedAt = Date()
  }

  /// One dialog at a time: the question's has gone before another goes up.
  private func afterQuestion() async {
    guard let askedAt else { return }
    let left = 0.6 - Date().timeIntervalSince(askedAt)
    if left > 0 { try? await Task.sleep(for: .seconds(left)) }
  }
}
