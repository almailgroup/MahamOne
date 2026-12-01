import Foundation
import Synchronization
import Testing

@testable import MahamKit

@Suite("Sync: a refused change sent for an approver instead")
struct SyncParkedTests {
  static let kinds: Set<String> = ["documents", "approvals", "activities", "payments", "securityCheques", "companies"]

  func engine(_ cloud: FakeCloud) async throws -> SyncEngine {
    var configuration = SyncConfiguration()
    configuration.writableKinds = Self.kinds
    return try await downloadedEngine(cloud, configuration: configuration)
  }

  /// The company of seedCompany with an issued invoice, a cheque received for
  /// the first invoice and a security cheque held.
  func seeded() -> FakeCloud {
    let cloud = FakeCloud()
    seedCompany(cloud)
    cloud.seed(
      CO, "documents",
      record("d2", [
        "type": "invoice", "number": "INV-0002", "status": "sent", "clientId": "c1", "issueDate": "2026-11-01",
        "currency": "KWD", "notes": "Thank you",
      ]))
    cloud.seed(
      CO, "payments",
      record("p1", [
        "method": "cheque", "direction": "in", "clientId": "c1", "number": "PAY-0001", "date": "2026-11-02",
        "amount": 300.5, "currency": "KWD", "documentIds": ["d1"], "allocations": [["documentId": "d1", "amount": 300.5]],
        "cheque": ["number": "555", "bank": "NBK"],
      ]))
    cloud.seed(
      CO, "securityCheques",
      record("sc1", [
        "direction": "in", "clientId": "c1", "number": "100234", "bank": "NBK", "date": "2026-11-03", "amount": 500,
        "currency": "KWD", "status": "held", "purpose": "Rent deposit",
      ]))
    return cloud
  }

  /// Makes a change here that the cloud refuses because an approver must make it.
  func refused(_ engine: SyncEngine, _ cloud: FakeCloud, _ change: RecordChange) async throws {
    try await engine.perform(group: [change])
    cloud.failNext("pushRecords", .approvalRequired)
    _ = try await engine.sync()
    #expect(engine.mirror.parkedEntries.count == 1)
    #expect(engine.mirror.parkedEntries.first?.error == "approval_required")
  }

  @Test("a document voided here goes back to the cloud's copy and is asked to be voided instead")
  func approvalVoid() async throws {
    let cloud = seeded()
    let engine = try await engine(cloud)
    let mirror = engine.mirror
    let local = try #require(mirror.record("documents", "d2"))
    try await refused(engine, cloud, .put(table: "documents", record: local.setting("status", "void")))
    #expect(SyncProblems.canSendForApproval(try #require(mirror.parkedEntries.first), rules: nil))

    await #expect(throws: WriteFailure("Say why, for the approver.")) {
      try await engine.sendParkedForApproval(table: "documents", id: "d2", reason: "  ", byName: "Sample Staff")
    }
    let request = try await engine.sendParkedForApproval(
      table: "documents", id: "d2", reason: " Wrong client ", byName: "Sample Staff")
    #expect(request["kind"] == "invoice_void")
    #expect(request["subjectTbl"] == "documents")
    #expect(request["subjectId"] == "d2")
    #expect(request["subjectNumber"] == "INV-0002")
    #expect(request["before"] == ["status": "sent"])
    #expect(request["after"] == ["status": "void", "voidReason": "Wrong client"])
    #expect(request["reason"] == "Wrong client")
    #expect(request["status"] == "pending")
    #expect(request["requestedBy"] == .string(OWNER))
    #expect(request["requestedByName"] == "Sample Staff")
    // The document is the cloud's again; the request and its log wait to be sent.
    #expect(mirror.record("documents", "d2")?["status"] == "sent")
    #expect(mirror.parkedEntries.isEmpty)
    #expect(Set(mirror.outbox.map(\.table)) == ["approvals", "activities"])
    let logged = mirror.records("activities").first { $0["action"] == "approval:asked" }
    #expect(logged?["entityId"] == "d2")
    try await engine.sync()
    #expect(mirror.outbox.isEmpty)
    #expect(cloud.record(CO, "approvals", request.dcId)?["kind"] == "invoice_void")
    #expect(cloud.record(CO, "documents", "d2")?["status"] == "sent")

    // One request at a time.
    await #expect(throws: WriteFailure("A request on {number} is already waiting for approval.", ["number": "INV-0002"])) {
      try await engine.sendParkedForApproval(table: "documents", id: "d2", reason: "Again", byName: nil)
    }
  }

  @Test("a company let go of while its refused change is being sent for approval keeps the change as it was")
  func closedMidway() async throws {
    let cloud = seeded()
    let held = Mutex<(engine: SyncEngine?, gets: Int, armed: Bool)>((nil, 0, false))
    var configuration = SyncConfiguration()
    configuration.writableKinds = Self.kinds
    let engine = try await downloadedEngine(cloud, configuration: configuration) { _, base in
      var api = InterceptedAPI(base: base)
      // The second record asked for is the discard's own: the company is let go of then.
      api.beforeGet = { _, _ in
        let engine = held.withLock { s -> SyncEngine? in
          guard s.armed else { return nil }
          s.gets += 1
          return s.gets == 2 ? s.engine : nil
        }
        await engine?.shutDown(grace: 0)
      }
      return api
    }
    held.withLock { $0.engine = engine }
    let mirror = engine.mirror
    let local = try #require(mirror.record("documents", "d2"))
    try await refused(engine, cloud, .put(table: "documents", record: local.setting("status", "void")))
    held.withLock { $0.armed = true }
    await #expect(throws: WriteFailure("Something went wrong. Try again in a moment.")) {
      try await engine.sendParkedForApproval(table: "documents", id: "d2", reason: "Wrong client", byName: nil)
    }
    // Nothing was undone and nothing was asked: the change waits as it was.
    #expect(mirror.record("documents", "d2")?["status"] == "void")
    #expect(mirror.parkedEntries.count == 1)
    #expect(!mirror.outbox.contains { $0.table == "approvals" })
  }

  @Test("an edit of an issued document is asked for with what it would have saved")
  func approvalEdit() async throws {
    let cloud = seeded()
    let engine = try await engine(cloud)
    let local = try #require(engine.mirror.record("documents", "d2")).setting("notes", "Paid by cheque")
    try await refused(engine, cloud, .put(table: "documents", record: local))
    let request = try await engine.sendParkedForApproval(
      table: "documents", id: "d2", reason: "The client asked", byName: nil)
    #expect(request["kind"] == "invoice_edit")
    #expect(request["after"] == Roles.invoiceContent(local))
    #expect(request["before"] == Roles.invoiceContent(cloud.record(CO, "documents", "d2")))
    #expect(request["requestedByName"] == nil)
    #expect(engine.mirror.record("documents", "d2")?["notes"] == "Thank you")
  }

  @Test("a delete of an issued document, where the rules void instead, is asked to be voided")
  func approvalDelete() async throws {
    let cloud = seeded()
    let rules: JSONValue = ["documentTypes": ["invoice"]]
    cloud.seed(CO, "companies", companyRecord(["approvalRules": rules]))
    let engine = try await engine(cloud)
    try await engine.perform(group: [.delete(table: "documents", id: "d2")])
    cloud.failNext("pushRecords", .permission)
    _ = try await engine.sync()
    let entry = try #require(engine.mirror.parkedEntries.first)
    #expect(SyncProblems.canSendForApproval(entry, rules: Roles.approvalRulesOf(engine.mirror.record("companies", CO))))
    let request = try await engine.sendParkedForApproval(table: "documents", id: "d2", reason: "Duplicate", byName: nil)
    #expect(request["kind"] == "invoice_void")
    #expect(engine.mirror.record("documents", "d2")?["status"] == "sent")
  }

  @Test("a change that can't be asked for is left as it is, to be undone")
  func approvalRefused() async throws {
    let cloud = seeded()
    let engine = try await engine(cloud)
    let local = try #require(engine.mirror.record("documents", "d2")).setting("status", "draft")
    try await refused(engine, cloud, .put(table: "documents", record: local))
    await #expect(throws: WriteFailure("This change can’t be sent for approval. Undo it instead.")) {
      try await engine.sendParkedForApproval(table: "documents", id: "d2", reason: "Back to draft", byName: nil)
    }
    #expect(engine.mirror.record("documents", "d2")?["status"] == "draft")
    #expect(engine.mirror.parkedEntries.count == 1)
    await #expect(throws: WriteFailure("Nothing to send for approval.")) {
      try await engine.sendParkedForApproval(table: "clients", id: "c1", reason: "Why", byName: nil)
    }
    await #expect(throws: WriteFailure("Nothing to send for approval.")) {
      try await engine.sendParkedForApproval(table: "documents", id: "nothing", reason: "Why", byName: nil)
    }
  }

  @Test("a security cheque deleted here comes back and its deletion waits for confirmation")
  func confirmSecurityDelete() async throws {
    let cloud = seeded()
    let engine = try await engine(cloud)
    let mirror = engine.mirror
    try await refused(engine, cloud, .delete(table: "securityCheques", id: "sc1"))
    #expect(SyncProblems.canSendForConfirmation(try #require(mirror.parkedEntries.first)))
    let request = try await engine.sendParkedForConfirmation(
      table: "securityCheques", id: "sc1", reason: " Given back ", byName: "Sample Staff")
    #expect(request["kind"] == "cheque_delete")
    #expect(request["subjectTbl"] == "securityCheques")
    #expect(request["subjectNumber"] == "100234")
    #expect(request["before"] == PmChequeApprovals.securityParts(try #require(cloud.record(CO, "securityCheques", "sc1"))))
    #expect(request["after"] == ["action": "delete"])
    #expect(request["reason"] == "Given back")
    #expect(mirror.record("securityCheques", "sc1")?["status"] == "held")
    #expect(mirror.parkedEntries.isEmpty)
    await #expect(throws: WriteFailure("A request on this cheque is already waiting for confirmation.")) {
      try await engine.sendParkedForConfirmation(table: "securityCheques", id: "sc1", reason: "", byName: nil)
    }
  }

  @Test("a cheque payment deleted here comes back, the documents it paid are worked out again, and its deletion waits")
  func confirmPaymentDelete() async throws {
    let cloud = seeded()
    let engine = try await engine(cloud)
    let mirror = engine.mirror
    try await refused(engine, cloud, .delete(table: "payments", id: "p1"))
    let request = try await engine.sendParkedForConfirmation(table: "payments", id: "p1", reason: "", byName: nil)
    #expect(request["kind"] == "cheque_delete")
    #expect(request["subjectTbl"] == "payments")
    #expect(request["subjectNumber"] == "555")
    #expect(mirror.record("payments", "p1") != nil)
    // The paid invoice was saved again by itself, before the request.
    let entries = mirror.outbox
    let recalculated = try #require(entries.first { $0.table == "documents" && $0.id == "d1" })
    let asked = try #require(entries.first { $0.table == "approvals" })
    #expect(recalculated.seq < asked.seq)
    #expect(recalculated.group != asked.group)
    #expect(mirror.record("documents", "d1")?["totals"] != nil)
  }

  @Test("nothing to send for confirmation: another kind of record, or a cheque nowhere")
  func confirmNothing() async throws {
    let cloud = seeded()
    let engine = try await engine(cloud)
    await #expect(throws: WriteFailure("Nothing to send for confirmation.")) {
      try await engine.sendParkedForConfirmation(table: "documents", id: "d2", reason: "", byName: nil)
    }
    await #expect(throws: WriteFailure("Nothing to send for confirmation.")) {
      try await engine.sendParkedForConfirmation(table: "payments", id: "nothing", reason: "", byName: nil)
    }
  }
}
