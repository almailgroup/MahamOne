import MahamKit
import SwiftUI

/// The client page's credit hold (`toggleHold` of clients/detail.tsx), an
/// item of its More menu: "Put on credit hold" asks first; "Lift credit
/// hold" doesn't. Saved through the port of the web's `setCreditHold`,
/// which logs it.
@MainActor
enum DcCreditHold {
  /// The menu item's words.
  static func title(_ contact: JSONValue) -> String {
    contact.flag("creditHold") ? t("Lift credit hold") : t("Put on credit hold")
  }

  /// `CircleCheck` to lift the hold, `Ban` to put one on.
  static func icon(_ contact: JSONValue) -> Icon {
    contact.flag("creditHold") ? Icon.circleCheck : Icon.ban
  }

  /// Lifts the hold at once; putting one on returns the question asked first.
  static func toggle(_ contact: JSONValue, model: AppModel) -> DcConfirm? {
    let id = contact.rid
    if contact.flag("creditHold") {
      save(id, hold: false, model: model)
      return nil
    }
    return DcConfirm(
      title: t("Put {name} on credit hold?", ["name": contact.str("name")]),
      description: t("New invoices and sales orders for them need an override until the hold is lifted."),
      confirmLabel: t("Put on hold"), danger: true
    ) { save(id, hold: true, model: model) }
  }

  private static func save(_ id: String, hold: Bool, model: AppModel) {
    Task {
      do {
        try await model.one.write { ctx in DcRecords.setCreditHold(ctx, clientId: id, hold: hold) }
        model.confirm(hold ? t("Credit hold on") : t("Credit hold lifted"))
      } catch {
        DcWrite.fail(model, error)
      }
    }
  }
}
