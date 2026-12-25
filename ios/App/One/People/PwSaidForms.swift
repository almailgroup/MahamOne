import MahamKit
import SwiftUI

// Leave and loans asked of the assistant: the page of the payroll opens, then
// its own dialog with what was said in it. The person checks it and saves.

/// What the assistant hands to the leave or the loans page, taken once by it.
@MainActor
@Observable
final class PwSaidRequest {
  static let shared = PwSaidRequest()

  private struct Wanted {
    let kind: String
    let employee: String?
    let draft: AssistantDraft
    let ticket = UUID()
    let at = Date()
  }

  private var wanted: Wanted?

  func ask(_ draft: AssistantDraft, employee: String?) {
    wanted = Wanted(kind: draft.kind, employee: employee, draft: draft)
  }

  /// Something was asked of this kind of form; changes each time.
  func ticket(_ kind: String) -> UUID? { wanted?.kind == kind ? wanted?.ticket : nil }

  func take(_ ticket: UUID) -> (draft: AssistantDraft, employee: String?)? {
    guard let asked = wanted, asked.ticket == ticket else { return nil }
    wanted = nil
    // Its page took long to open (locked, or left): nothing opens by itself any more.
    guard Date().timeIntervalSince(asked.at) < 20 else { return nil }
    return (asked.draft, asked.employee)
  }
}

extension PwLeaveValues {
  /// The leave as it was said: its days as the company counts them when only their number was.
  @MainActor
  static func said(_ draft: AssistantDraft, employee: String?, _ one: OneData) -> PwLeaveValues {
    // Nobody named: the person chooses who, nobody is put in for them.
    var values = PwLeaveValues(who: employee ?? "")
    values.notes = draft.note
    guard let staff = draft.staff else { return values }
    if let type = staff.leave, AssistantStaffDraft.leaveTypes.contains(type) { values.type = type }
    if let start = staff.start { values.start = start }
    values.end = values.start
    if let end = staff.end, end >= values.start {
      values.end = end
    } else if let days = staff.days, days > 1 {
      func counted(_ after: Int) -> Int {
        PwLeaveCheck.preview(
          company: one.company, settings: one.pePayrollSettings.raw, employee: one.record(.employees, values.who),
          records: one.records(.leaveRecords), type: values.type, reasonId: nil, start: values.start,
          end: ISODates.addDays(values.start, after)
        ).days
      }
      // The first last day that makes as many: rest days and holidays are not counted.
      var low = days - 1
      var high = days * 2 + 30
      while low < high {
        let middle = (low + high) / 2
        if counted(middle) >= days { high = middle } else { low = middle + 1 }
      }
      values.end = ISODates.addDays(values.start, low)
    }
    return values
  }
}

extension PwLoanValues {
  /// The loan as it was said, its instalment worked out from the months when that is what was.
  @MainActor
  static func said(_ draft: AssistantDraft, employee: String?, _ one: OneData) -> PwLoanValues {
    var values = PwLoanValues.of(one, employeeId: employee ?? "", loanId: nil)
    values.notes = draft.note
    values.amount = draft.amount ?? 0
    if let start = draft.staff?.start { values.date = start }
    if let monthly = draft.staff?.monthly {
      values.instalment = monthly
    } else if let months = draft.staff?.months, months > 0, values.amount > 0 {
      // Rounded up to the currency's smallest part, so it is paid back in that many.
      let parts = (0..<one.pePrecision).reduce(1.0) { parts, _ in parts * 10 }
      values.instalment = (values.amount * parts / Double(months) - 0.000001).rounded(.up) / parts
    }
    return values
  }
}

/// On the leave page and the loans page: opens the dialog the assistant was asked for.
struct PwSaidForms: ViewModifier {
  /// "leave" or "loan".
  let kind: String
  @Environment(AppModel.self) private var model
  @State private var open = false
  @State private var leave = PwLeaveValues()
  @State private var loan = PwLoanValues()

  func body(content: Content) -> some View {
    content
      .webDialog(
        isPresented: $open, title: kind == "leave" ? t("Record leave") : t("New loan or advance"),
        description: kind == "leave"
          ? t("Working days skip Fridays, Saturdays and public holidays.")
          : t("Interest-free and recovered from pay in monthly instalments, at most 10% of the wage (art. 59).")
      ) {
        if kind == "leave" {
          PwLeaveForm(employeeId: nil, balance: false, reason: nil, values: $leave) { open = false }
        } else {
          PwLoanForm(employeeId: nil, loanId: nil, values: $loan) { open = false }
        }
      }
      .task(id: PwSaidRequest.shared.ticket(kind)) {
        guard let ticket = PwSaidRequest.shared.ticket(kind) else { return }
        // Once the page has slid in and the assistant's panel has gone; left before then, nothing opens later.
        let stays: Void? = try? await Task.sleep(for: .milliseconds(650))
        guard let asked = PwSaidRequest.shared.take(ticket), stays != nil, !open,
          PwKinds.can(kind == "leave" ? PwKinds.leave : PwKinds.loan)
        else { return }
        if kind == "leave" {
          leave = PwLeaveValues.said(asked.draft, employee: asked.employee, model.one)
        } else {
          loan = PwLoanValues.said(asked.draft, employee: asked.employee, model.one)
        }
        open = true
      }
  }
}
