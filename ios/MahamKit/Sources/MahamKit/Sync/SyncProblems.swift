import Foundation

/// What Settings → Cloud and sync shows of a company kept in the cloud,
/// besides its status: the changes the cloud refused (parked in the
/// outbox), documents that share a number, items that share an SKU, and
/// files the cloud kept although their records were deleted
/// (src/cloud/problems.ts, src/features/approvals/parked.ts and the helpers
/// of src/pages/settings/cloud.tsx). English keys, translated by the app.
public enum SyncProblems {
  // MARK: Documents and items

  /// `numberProblems(companyId)`: the company's documents that share a
  /// number with another document of the same type, noted when another
  /// device's documents arrived (both numbered without the cloud, offline),
  /// grouped by number for the person to renumber one. `duplicates` is the
  /// link's list (`SyncState.duplicates`), `documents` the company's
  /// documents by id. Nothing is renumbered by itself.
  public static func numberProblems(
    companyId: String, duplicates: [String], documents: [String: JSONValue]
  ) -> [[JSONValue]] {
    var groups: [[JSONValue]] = []
    var seen = Set<String>()
    guard !duplicates.isEmpty else { return [] }
    // The [companyId+type+number] index: in id order.
    let ordered = documents.keys.sorted().compactMap { documents[$0] }.filter { $0["companyId"] == .string(companyId) }
    for id in duplicates {
      guard let doc = documents[id], doc["companyId"] == .string(companyId) else { continue }
      let type = doc["type"] ?? .null
      let number = doc["number"] ?? .null
      let key = "\(SyncJSON.string(type))/\(SyncJSON.string(number))"
      if seen.contains(key) { continue }
      let same = ordered.filter { ($0["type"] ?? .null) == type && ($0["number"] ?? .null) == number }
      if same.count > 1 {
        seen.insert(key)
        groups.append(same)
      }
    }
    return groups
  }

  /// `sharedItemCodes(company, products)`: items of a company that gives
  /// item codes and that share a code it gives (such as SKU-00004) with
  /// another item, grouped by SKU. SKUs typed in another way, and groups of
  /// archived items only, are left out. `products` in id order.
  public static func sharedItemCodes(_ company: JSONValue?, _ products: [JSONValue]) -> [[JSONValue]] {
    guard let company, WebJS.truthy(company["items"]?["autoSku"]) else { return [] }
    let rule = InventoryWrites.itemCodeRule(company)
    var order: [String] = []
    var groups: [String: [JSONValue]] = [:]
    for product in products {
      let key = WebJS.trim(product["sku"]?.string ?? "").lowercased()
      if key.isEmpty || !Numbering.writtenBy(rule, key) { continue }
      if groups[key] == nil { order.append(key) }
      groups[key, default: []].append(product)
    }
    return order.compactMap { groups[$0] }.filter { group in
      group.count > 1 && group.contains { !WebJS.truthy($0["archived"]) }
    }
  }

  /// `skuProblems(companyId)`: `sharedItemCodes` of the company's items here.
  public static func skuProblems(companyId: String, company: JSONValue?, products: [String: JSONValue]) -> [[JSONValue]] {
    guard WebJS.truthy(company?["items"]?["autoSku"]) else { return [] }
    let mine = products.keys.sorted().compactMap { products[$0] }.filter { $0["companyId"] == .string(companyId) }
    return sharedItemCodes(company, mine)
  }

  /// `failedFileRemovals(companyId)`: removals of the company's files that
  /// kept failing (their records are deleted, the files not).
  public static func failedFileRemovals(_ queue: [FileTask]) -> [FileTask] {
    queue.filter(\.failed)
  }

  // MARK: Refused changes

  /// `canSendForApproval(entry, rules)`: a change the cloud refused because
  /// it needs an approver, which can be sent for approval: also an issued
  /// document deleted while the company's rules (`Roles.approvalRulesOf`)
  /// cover documents, which they void instead.
  public static func canSendForApproval(_ entry: OutboxEntry, rules: JSONValue?) -> Bool {
    if entry.table != "documents" { return false }
    if entry.error == CloudErrorCode.approvalRequired.rawValue { return true }
    guard entry.op == .delete, entry.error == CloudErrorCode.permission.rawValue,
      case .object(let fields)? = rules, case .array(let types)? = fields["documentTypes"]
    else { return false }
    return !types.isEmpty
  }

  /// `canSendForConfirmation(entry)`: a cheque the cloud refused because it
  /// needs an approver's confirmation, which can be sent for it.
  public static func canSendForConfirmation(_ entry: OutboxEntry) -> Bool {
    canSendForConfirmation(table: entry.table, error: entry.error)
  }

  static func canSendForConfirmation(table: String, error: String?) -> Bool {
    (table == "payments" || table == "securityCheques") && error == CloudErrorCode.approvalRequired.rawValue
  }

  /// `rankOf(entry, rules)`: which of the changes made together stands for
  /// them: what was changed, before its log.
  static func rank(_ entry: OutboxEntry, rules: JSONValue?) -> Int {
    if canSendForApproval(entry, rules: rules) || canSendForConfirmation(entry) { return 0 }
    if entry.table == "activities" { return 3 }
    return entry.table == "documents" || entry.table == "payments" ? 1 : 2
  }

  /// A refused change as the list shows it, with how many more were made with it.
  public struct Shown: Sendable, Equatable, Identifiable {
    public var entry: OutboxEntry
    /// Changes made in the same go, sent, refused and undone with it.
    public var withIt: Int
    public var id: Int64 { entry.seq }
  }

  /// `shownOnce(entries, rules)`: refused changes once per record, and once
  /// for the records changed together in one go (they are sent, refused and
  /// undone together): by the one that stands for them, with how many more
  /// wait with it. `entries` oldest first.
  public static func shownOnce(_ entries: [OutboxEntry], rules: JSONValue?) -> [Shown] {
    // One per record: the last entry, where the record first came.
    var keys: [String] = []
    var last: [String: OutboxEntry] = [:]
    for entry in entries {
      let key = "\(entry.table)/\(entry.id)"
      if last[key] == nil { keys.append(key) }
      last[key] = entry
    }
    var shown: [Shown] = []
    var groups: [String] = []
    var together: [String: [OutboxEntry]] = [:]
    for key in keys {
      guard let entry = last[key] else { continue }
      guard let group = entry.group else {
        shown.append(Shown(entry: entry, withIt: 0))
        continue
      }
      if together[group] == nil { groups.append(group) }
      together[group, default: []].append(entry)
    }
    for group in groups {
      let sorted = (together[group] ?? []).sorted { a, b in
        let left = rank(a, rules: rules)
        let right = rank(b, rules: rules)
        return left != right ? left < right : a.seq < b.seq
      }
      guard let first = sorted.first else { continue }
      shown.append(Shown(entry: first, withIt: sorted.count - 1))
    }
    return shown.sorted { $0.entry.seq < $1.entry.seq }
  }

  // MARK: Words

  /// `RECORD_LABELS`: what a synced record is ("Record" for anything else).
  public static func recordLabel(_ table: String) -> String {
    ChangeTables.recordLabels[table] ?? "Record"
  }

  /// `PARKED_REASONS`: why a change was refused ("The cloud did not accept
  /// it." for any other reason).
  public static func parkedReason(_ error: String?) -> String {
    switch error.flatMap(CloudErrorCode.init(rawValue:)) {
    case .permission: "Your role can’t make this change."
    case .tooLarge: "Too large to sync."
    case .serverOutdated:
      "The cloud needs the latest database script first. Ask the owner of the company to run it."
    case .approvalRequired: "This change needs approval."
    default: "The cloud did not accept it."
    }
  }

  /// `CLOUD_ERROR_MESSAGES`: what a sync error means for the person.
  public static func errorMessage(_ code: CloudErrorCode) -> String {
    switch code {
    case .offline: "No connection. Changes are kept on this device and sync when you are back online."
    case .auth: "Your session has ended. Sign in again to sync."
    case .permission: "Your role does not allow this change."
    case .notMember: "You are no longer a member of this company."
    case .invalid: "The cloud did not accept this change."
    case .tooLarge: "This record is too large to sync. Remove some images or attachments."
    case .resync: "This device needs a full sync."
    case .companyTaken: "This company is already in the cloud under another account."
    case .companyExists: "This company is already in your cloud account. Download it instead."
    case .limit: "You have reached the limit for this account."
    case .alreadyMember: "This person is already a member."
    case .inviteInvalid: "This invitation link is not valid."
    case .inviteRevoked: "This invitation was cancelled. Ask for a new one."
    case .inviteUsed: "This invitation has already been used."
    case .inviteExpired: "This invitation has expired. Ask for a new one."
    case .inviteWrongEmail: "This invitation is for another email address."
    case .emailUnconfirmed: "Confirm your email address first."
    case .server: "The cloud is not answering right now. We will try again."
    case .serverOutdated:
      "The cloud needs the latest database script first. Ask the owner of the company to run it."
    case .approvalRequired: "This change needs approval. Send it for approval instead."
    }
  }
}

// MARK: The status

/// `CloudStatusKind`: where a company stands with the cloud.
public enum CloudStatusKind: String, Sendable, CaseIterable {
  /// Kept on this device only (never on a phone: every company here is in the cloud).
  case local
  case synced, syncing, offline, problem
  /// Kept for an account that isn't signed in here.
  case signedOut = "signed-out"
  /// Deleted by its owner, or the person was removed from it.
  case removed

  /// `STATUS_LABELS` (English keys).
  public var label: String {
    switch self {
    case .local: "On this device only"
    case .synced: "Synced"
    case .syncing: "Syncing…"
    case .offline: "Offline – changes will sync"
    case .problem: "Sync problem"
    case .signedOut: "Sign in to sync"
    case .removed: "No longer shared with you"
    }
  }
}

/// `CloudStatusView`: a company's status, with what waits and what was refused.
public struct CloudStatusView: Sendable, Equatable {
  public var kind: CloudStatusKind
  /// Changes waiting to be sent.
  public var pending: Int
  /// Problems to look at: refused changes, shared numbers and SKUs, files not removed.
  public var parked: Int
  public var progress: SyncProgress?
  public var error: CloudErrorCode?
  public var message: String?

  public init(
    kind: CloudStatusKind, pending: Int = 0, parked: Int = 0, progress: SyncProgress? = nil,
    error: CloudErrorCode? = nil, message: String? = nil
  ) {
    self.kind = kind
    self.pending = pending
    self.parked = parked
    self.progress = progress
    self.error = error
    self.message = message
  }

  /// `useCloudStatus(companyId)`: `state` is the company's link (nil for a
  /// company on this device only), `signedIn` the account signed in here,
  /// `runtime` what its sync engine is doing; the counts are of the outbox
  /// (waiting, refused), the number and SKU problems and the files not removed.
  public static func of(
    state: SyncState?, signedIn: String?, runtime: SyncStatus?, online: Bool = true, pending: Int, refused: Int,
    duplicates: Int = 0, unremoved: Int = 0, skus: Int = 0
  ) -> CloudStatusView {
    let parked = refused + duplicates + unremoved + skus
    let runtime = runtime ?? SyncStatus()
    var view = CloudStatusView(kind: .local, pending: pending, parked: parked, progress: runtime.progress)
    guard let state else { return view }
    if state.status == .removed {
      view.kind = .removed
    } else if signedIn == nil || signedIn != state.userId {
      view.kind = .signedOut
    } else if !online || runtime.phase == .offline {
      view.kind = .offline
    } else if runtime.phase == .syncing {
      view.kind = .syncing
    } else if runtime.phase == .error || parked > 0 {
      view.kind = .problem
      view.error = runtime.error
      view.message = runtime.message
    } else if pending > 0 || state.status != .ready {
      view.kind = .syncing
    } else {
      view.kind = .synced
    }
    return view
  }

  /// `syncLabel(status)`: "Synced", "Uploading 40 of 120"… as an English
  /// key and its values.
  public var label: (key: String, vars: [String: String]) {
    if kind == .syncing, let progress, progress.total > 0 {
      let vars = ["done": String(progress.done), "total": String(progress.total)]
      return (progress.kind == .upload ? "Uploading {done} of {total}" : "Downloading {done} of {total}", vars)
    }
    return (kind.label, [:])
  }
}
