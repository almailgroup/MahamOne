import Foundation
import Testing

@testable import MahamKit

@Suite("Sync: problems and status (Settings → Cloud and sync)")
struct SyncProblemsTests {
  func entry(
    _ seq: Int64, _ table: String, _ id: String, op: OutboxEntry.Op = .put, group: String? = nil, error: String? = nil
  ) -> OutboxEntry {
    var entry = OutboxEntry(seq: seq, table: table, id: id, op: op, at: Date(), parked: true, group: group)
    entry.error = error
    return entry
  }

  @Test("documents that share a number, grouped once per number, in id order")
  func numbers() {
    let docs: [String: JSONValue] = [
      "d1": record("d1", ["type": "invoice", "number": "INV-0001"]),
      "d3": record("d3", ["type": "invoice", "number": "INV-0001"]),
      "d2": record("d2", ["type": "invoice", "number": "INV-0001"]),
      "q1": record("q1", ["type": "quote", "number": "INV-0001"]),
      "d4": record("d4", ["type": "invoice", "number": "INV-0004"]),
      "d5": record("d5", ["type": "invoice", "number": "INV-0004"], company: "co-2"),
    ]
    let groups = SyncProblems.numberProblems(
      companyId: CO, duplicates: ["d3", "d1", "q1", "d4", "gone", "d5"], documents: docs)
    #expect(groups.map { $0.map(\.dcId) } == [["d1", "d2", "d3"]])
    #expect(SyncProblems.numberProblems(companyId: CO, duplicates: [], documents: docs).isEmpty)
  }

  @Test("items that share a code the company gives, not a typed one, nor archived ones only")
  func skus() {
    let company = companyRecord([
      "items": ["autoSku": true],
      "numbering": ["product": ["pattern": "SKU-{counter}", "next": 9, "padding": 5, "reset": "never", "period": ""]],
    ])
    let products: [String: JSONValue] = [
      "p1": record("p1", ["sku": "SKU-00004", "name": "Gloves"]),
      "p2": record("p2", ["sku": " sku-00004 ", "name": "Gloves (box)"]),
      "p3": record("p3", ["sku": "OWN-1", "name": "Typed"]),
      "p4": record("p4", ["sku": "OWN-1", "name": "Typed too"]),
      "p5": record("p5", ["sku": "SKU-00007", "archived": true]),
      "p6": record("p6", ["sku": "SKU-00007", "archived": true]),
      "p7": record("p7", ["sku": "SKU-00004"], company: "co-2"),
    ]
    let groups = SyncProblems.skuProblems(companyId: CO, company: company, products: products)
    #expect(groups.map { $0.map(\.dcId) } == [["p1", "p2"]])
    // A company that doesn't give item codes has none.
    #expect(SyncProblems.skuProblems(companyId: CO, company: companyRecord(), products: products).isEmpty)
  }

  @Test("which refused changes can go to an approver instead")
  func sendable() {
    let rules: JSONValue = ["documentTypes": ["invoice"]]
    #expect(SyncProblems.canSendForApproval(entry(1, "documents", "d1", error: "approval_required"), rules: nil))
    #expect(!SyncProblems.canSendForApproval(entry(1, "payments", "p1", error: "approval_required"), rules: rules))
    // An issued document deleted while the rules cover documents: they void instead.
    #expect(SyncProblems.canSendForApproval(entry(1, "documents", "d1", op: .delete, error: "permission"), rules: rules))
    #expect(!SyncProblems.canSendForApproval(entry(1, "documents", "d1", op: .delete, error: "permission"), rules: nil))
    #expect(
      !SyncProblems.canSendForApproval(
        entry(1, "documents", "d1", op: .delete, error: "permission"), rules: ["documentTypes": []]))
    #expect(!SyncProblems.canSendForApproval(entry(1, "documents", "d1", error: "permission"), rules: rules))
    #expect(SyncProblems.canSendForConfirmation(entry(1, "payments", "p1", error: "approval_required")))
    #expect(SyncProblems.canSendForConfirmation(entry(1, "securityCheques", "s1", error: "approval_required")))
    #expect(!SyncProblems.canSendForConfirmation(entry(1, "payments", "p1", error: "permission")))
  }

  @Test("each record once, and the changes made together once, by the one that stands for them")
  func shownOnce() {
    let entries = [
      entry(1, "activities", "a1", group: "g1", error: "approval_required"),
      entry(2, "documents", "d1", group: "g1", error: "approval_required"),
      entry(3, "clients", "c1", group: "g1", error: "approval_required"),
      entry(4, "clients", "c9", error: "permission"),
      entry(5, "documents", "d1", group: "g1", error: "approval_required"),
      entry(6, "accounts", "x1", group: "g2", error: "permission"),
      entry(7, "activities", "a2", group: "g2", error: "permission"),
    ]
    let shown = SyncProblems.shownOnce(entries, rules: nil)
    #expect(shown.map(\.entry.seq) == [4, 5, 6])
    #expect(shown.map(\.withIt) == [0, 2, 1])
    #expect(shown[1].entry.id == "d1")
  }

  @Test("the web's words for records, refusals and errors")
  func words() {
    #expect(SyncProblems.recordLabel("securityCheques") == "Security cheque")
    #expect(SyncProblems.recordLabel("somethingNew") == "Record")
    #expect(SyncProblems.parkedReason("approval_required") == "This change needs approval.")
    #expect(SyncProblems.parkedReason("server") == "The cloud did not accept it.")
    #expect(SyncProblems.parkedReason(nil) == "The cloud did not accept it.")
    #expect(SyncProblems.errorMessage(.auth) == "Your session has ended. Sign in again to sync.")
  }

  @Test("the status, as useCloudStatus works it out")
  func status() {
    var ready = SyncState(companyId: CO, userId: OWNER, role: .owner, status: .ready, name: "Al Mail Trading")
    let idle = SyncStatus()
    func kind(
      _ state: SyncState?, user: String? = OWNER, _ runtime: SyncStatus? = nil, online: Bool = true, pending: Int = 0,
      refused: Int = 0, duplicates: Int = 0
    ) -> CloudStatusKind {
      CloudStatusView.of(
        state: state, signedIn: user, runtime: runtime, online: online, pending: pending, refused: refused,
        duplicates: duplicates
      ).kind
    }
    #expect(kind(nil) == .local)
    #expect(kind(ready, idle) == .synced)
    #expect(kind(ready, user: nil) == .signedOut)
    #expect(kind(ready, user: STAFF) == .signedOut)
    #expect(kind(ready, online: false) == .offline)
    #expect(kind(ready, SyncStatus(phase: .offline)) == .offline)
    #expect(kind(ready, SyncStatus(phase: .syncing)) == .syncing)
    #expect(kind(ready, SyncStatus(phase: .error, error: .server)) == .problem)
    #expect(kind(ready, refused: 1) == .problem)
    #expect(kind(ready, duplicates: 1) == .problem)
    #expect(kind(ready, pending: 3) == .syncing)
    var removed = ready
    removed.status = .removed
    #expect(kind(removed, user: nil) == .removed)
    ready.status = .downloading
    #expect(kind(ready) == .syncing)

    let problem = CloudStatusView.of(
      state: removed.with(status: .ready), signedIn: OWNER,
      runtime: SyncStatus(phase: .error, error: .permission, message: "almail:permission"), pending: 2, refused: 1)
    #expect(problem.error == .permission)
    #expect(problem.pending == 2)
    #expect(problem.parked == 1)
    #expect(problem.label.key == "Sync problem")
    let uploading = CloudStatusView.of(
      state: removed.with(status: .uploading), signedIn: OWNER,
      runtime: SyncStatus(phase: .syncing, progress: SyncProgress(kind: .upload, done: 40, total: 120)), pending: 80,
      refused: 0)
    #expect(uploading.label.key == "Uploading {done} of {total}")
    #expect(uploading.label.vars == ["done": "40", "total": "120"])
  }
}

extension SyncState {
  fileprivate func with(status: Status) -> SyncState {
    var copy = self
    copy.status = status
    return copy
  }
}
