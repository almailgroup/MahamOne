import MahamKit
import SwiftUI

// Deleting an employee (`remove` in src/apps/people/pages/people/detail.tsx):
// what goes with them is shown first (their personnel file, papers in the
// register, renewals, files and the activity about them), then the port of
// `deleteEmployee` removes it all. An employee with payroll records or
// letters issued to them stays, marked as left (`MarkLeftDialog`).

/// What deleting an employee removes (`employeeDeletion`).
struct PwEmployeeDeletion {
  let documents: Int
  let renewals: Int
  let files: Int
  let payroll: Bool
  let letters: Int

  @MainActor
  static func plan(_ one: OneData, _ employee: JSONValue) -> PwEmployeeDeletion {
    let id = employee.rid
    let documents = one.records(.complianceDocuments).filter { $0.str("employeeId") == id }
    let renewals = one.records(.renewals).filter { $0.str("employeeId") == id }
    let owners = Set([id] + documents.map(\.rid) + renewals.map(\.rid))
    let files = one.records(.attachments).filter { owners.contains($0.str("ownerId")) }.count
    let payroll = one.peek { ctx in PwEmployees.hasPayrollHistory(ctx, employee) } ?? true
    let letters = one.records(.employeeLetters).filter { $0.str("employeeId") == id && $0.str("status") != "draft" }
      .count
    return PwEmployeeDeletion(
      documents: documents.count, renewals: renewals.count, files: files, payroll: payroll, letters: letters)
  }
}

/// More on the employee's page: Delete employee.
struct PwEmployeeMoreMenu: View {
  let employee: PeEmployee
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var plan: PwEmployeeDeletion?
  @State private var markingLeft = false
  @State private var busy = false

  var body: some View {
    DropdownMenu(alignment: .end, name: t("More actions")) {
      IconView(.moreHorizontal).foregroundStyle(palette.slate(600))
    } items: {
      DropdownItem(t("Delete employee"), icon: .trash2, danger: true) { remove() }
    }
    .webDialog(
      isPresented: Binding(get: { plan != nil }, set: { if !$0 { plan = nil } }),
      title: t("Delete {name}?", ["name": employee.displayName])
    ) {
      if let plan {
        VStack(alignment: .leading, spacing: 8) {
          Text(t("Everything about them is deleted:"))
          VStack(alignment: .leading, spacing: 2) {
            bullet(t("their personnel file"))
            bullet(tp(plan.documents, "{count} document in the register", "{count} documents in the register"))
            bullet(tp(plan.renewals, "{count} renewal", "{count} renewals"))
            bullet(tp(plan.files, "{count} file", "{count} files"))
            bullet(t("the activity entries about them"))
          }
          Text(
            t(
              "Only their employee number stays in the activity log. Renewal fees stay in the books. This cannot be undone."
            ))
        }
        .font(.web(14))
        .foregroundStyle(palette.slate(700))
      }
    } footer: {
      WebButton(t("Cancel"), variant: .outline) { plan = nil }
      WebButton(t("Delete"), variant: .danger, loading: busy) { Task { await delete() } }
    }
    .sheet(isPresented: $markingLeft) {
      Group {
        PwMarkLeftSheet(employee: employee.raw) { markingLeft = false }
          .presentationDetents([.medium, .large])
      }
      .ownPage()
    }
  }

  private func bullet(_ text: String) -> some View {
    HStack(alignment: .top, spacing: 6) {
      Text("•")
      Text(text).fixedSize(horizontal: false, vertical: true)
    }
  }

  private func remove() {
    let found = PwEmployeeDeletion.plan(model.one, employee.raw)
    let name = employee.displayName
    guard found.payroll || found.letters > 0 else {
      plan = found
      return
    }
    // Payroll is part of the accounts: the employee stays, marked as left.
    if employee.raw.str("status") == "left" {
      model.toast = Toast(
        kind: .success,
        message: found.payroll
          ? t(
            "{name} has payroll records, which are part of the accounts, so they stay marked as left.", ["name": name])
          : t("{name} has letters issued to them, which keep their numbers, so they stay marked as left.", ["name": name]))
      return
    }
    // The leaving date and the reason are asked for: the reason decides the end-of-service indemnity.
    markingLeft = true
  }

  private func delete() async {
    busy = true
    defer { busy = false }
    let id = employee.id
    let text = PwText.app
    let done = await PwSave.run(model) { ctx in try PwEmployees.delete(ctx, id: id, text: text) }
    guard done != nil else { return }
    plan = nil
    model.toast = Toast(kind: .success, message: t("Employee deleted"))
    router.leave(to: .employees)
  }
}

/// `MarkLeftDialog`: the leaving date and the reason, which decides the end-of-service indemnity.
struct PwMarkLeftSheet: View {
  let employee: JSONValue
  let onClose: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var leavingDate = ""
  @State private var reason = ""
  @State private var tried = false
  @State private var busy = false
  @State private var error: String?
  @State private var loaded = false

  var body: some View {
    let name = localName(employee.str("name"), employee.text("nameAr"))
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(
            t(
              "{name} has payroll records (pay runs, leave, loans or a final settlement). Payroll is part of the accounts, so the employee can’t be deleted. Marked as left, they stay in past payroll and reports.",
              ["name": name])
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(600))
          Field(t("Leaving date")) { DateField(value: $leavingDate, required: true) }
          Field(t("Reason for leaving"), error: tried && reason.isEmpty ? t("Choose the reason for leaving.") : nil) {
            Select(
              selection: $reason,
              options: [SelectOption("", t("Choose a reason"))]
                + PePeople.leavingReasons.map { SelectOption($0, PePeople.leavingReasonLabel($0)) })
          }
          if let error {
            Text(error).font(.web(14)).foregroundStyle(palette[.red(700)])
          }
          HStack(spacing: 8) {
            WebButton(t("Cancel"), variant: .outline) { onClose() }
            WebButton(t("Mark as left"), loading: busy) { Task { await save(name) } }
          }
          .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
      }
      .navigationTitle(t("Mark {name} as left?", ["name": name]))
      .navigationBarTitleDisplayMode(.inline)
    }
    .interactiveDismissDisabled(busy)
    .onAppear {
      guard !loaded else { return }
      loaded = true
      leavingDate = employee.text("leavingDate") ?? ISODates.today()
      reason = employee.text("leavingReason") ?? ""
    }
  }

  private func save(_ name: String) async {
    tried = true
    error = nil
    guard !reason.isEmpty else { return }
    if let hire = employee.text("hireDate"), leavingDate < hire {
      error = t("The leaving date is before the hire date.")
      return
    }
    busy = true
    defer { busy = false }
    var next = employee
    next.set("status", "left")
    next.set("leavingDate", .string(leavingDate))
    next.set("leavingReason", .string(reason))
    let input = next
    let expected = employee.text("updatedAt")
    let link = model.one.pwLink
    let text = PwText.app
    let saved = await PwSave.run(model, failed: { error = $0 }) { ctx in
      try PwEmployees.save(ctx, input, expectedUpdatedAt: expected, link: link, text: text)
    }
    guard saved != nil else { return }
    model.toast = Toast(kind: .success, message: t("{name} is marked as left.", ["name": name]))
    onClose()
  }
}
