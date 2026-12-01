import Foundation

extension SyncEngine {
  /// `logLostChequeLeaves(companyId, lost)`: logs cheque leaves whose record
  /// a change from another device took away (a device on an older version
  /// of the app made a printed cheque another way of paying, or deleted it).
  /// A printed leaf is still a cheque, so the log keeps it on record. Logged
  /// once per payment and leaves on this device; never stops the sync. Not
  /// for viewers, whose changes the cloud refuses.
  func logLostChequeLeaves() {
    let lost = lostLeaves
    lostLeaves = []
    guard !lost.isEmpty, !closed, Roles.canEdit(mirror.state.role) else { return }
    for (payment, numbers) in lost {
      guard payment["companyId"]?.string == companyId, !numbers.isEmpty, let id = payment["id"]?.string else { continue }
      let list = numbers.joined(separator: ", ")
      let logged = mirror.recordsById("activities").values.contains { activity in
        activity["entityId"]?.string == id && activity["action"]?.string == "cheque_leaves_lost"
          && activity["messageVars"]?["numbers"]?.string == list
      }
      if logged { continue }
      _ = try? write(byName: config.authorName) { ctx in
        ctx.logActivity(
          entity: "payment", entityId: id, action: "cheque_leaves_lost",
          message: ActivityMessage(
            "Payment {payment} was changed or deleted on another device, and with it the record of cheque leaves {numbers}. A printed leaf still in hand is a cheque: destroy it.",
            vars: ["payment": payment.dcText("number"), "numbers": list]),
          refs: PmCheques.refs(payment))
      }
    }
  }
}
