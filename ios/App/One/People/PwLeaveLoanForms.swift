import MahamKit
import SwiftUI
import UniformTypeIdentifiers

// Leave and staff loans saved natively: recording leave (its days counted
// from the dates around weekends and the company's holidays) or a change
// to a balance, cancelling leave, leave brought forward for everyone who
// needs it, and loans or salary advances paid from the bank.
//
// A dialog's fields are kept by the button that opens it, not by the
// dialog's body: the dialog lays its body out twice (whole, or scrolling)
// and shows the one that fits.

/// What the leave dialog is filling in.
struct PwLeaveValues {
  var who = ""
  /// A type of the law ("annual", "sick", …) or "reason:<id>".
  var type = "annual"
  /// "leave", "adjustment" or "opening".
  var kind = "leave"
  var start = ISODates.today()
  var end = ISODates.today()
  var days = 0.0
  var notes = ""
  var saving = false
  /// Why it wasn't saved, shown in the dialog.
  var error = ""
}

/// "Record leave" (for one employee or any current one), or "Set the leave
/// balance" of one employee: an opening balance on a date, or days added or removed.
struct PwRecordLeaveButton: View {
  var employeeId: String?
  var balance = false
  /// "Add days": the days a reason with its own balance has (compensatory days), added or removed by hand.
  var reason: PeLeaveReason?
  @Environment(AppModel.self) private var model
  @State private var open = false
  @State private var values = PwLeaveValues()

  var body: some View {
    if PwKinds.can(PwKinds.leave) {
      button
        .webDialog(isPresented: $open, title: title, description: description) {
          PwLeaveForm(employeeId: employeeId, balance: balance || reason != nil, reason: reason, values: $values) {
            open = false
          }
        }
    }
  }

  private var title: String {
    if let reason { return t("Add or remove days: {reason}", ["reason": reason.displayName]) }
    return balance ? t("Set the leave balance") : t("Record leave")
  }

  private var description: String {
    if reason != nil {
      return t("Days added by hand, such as for work on a rest day. Leave of this reason is taken from them.")
    }
    return balance
      ? t(
        "Use an opening balance for staff who joined before you started here; it replaces what came before its date.")
      : t("Working days skip Fridays, Saturdays and public holidays.")
  }

  @ViewBuilder
  private var button: some View {
    if reason != nil {
      WebButton(t("Add days"), icon: .plus, variant: .outline, size: .xs) { start() }
    } else if balance {
      WebButton(t("Set the leave balance"), icon: .slidersHorizontal, variant: .outline, size: .sm) { start() }
    } else {
      WebButton(t("Record leave"), icon: .plus, size: .sm, haptic: .press) { start() }
    }
  }

  /// The first current employee unless one is given; leave, or an opening balance.
  private func start() {
    let first = model.one.peEmployees.first(where: \.isCurrent)?.id ?? ""
    values = PwLeaveValues(who: employeeId ?? first, kind: reason != nil ? "adjustment" : balance ? "opening" : "leave")
    open = true
  }
}

struct PwLeaveForm: View {
  let employeeId: String?
  let balance: Bool
  /// The reason whose own balance changes ("Add days").
  let reason: PeLeaveReason?
  @Binding var values: PwLeaveValues
  let onDone: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let check: PwLeaveCheck.Preview? = balance ? nil : preview
    VStack(alignment: .leading, spacing: 16) {
      if employeeId == nil {
        Field(t("Employee")) {
          Select(selection: $values.who, options: employees, placeholder: t("Choose an employee"))
        }
      }
      if balance {
        if reason == nil {
          Field(t("Change")) {
            Select(
              selection: $values.kind,
              options: [
                SelectOption("opening", t("Opening balance on a date")),
                SelectOption("adjustment", t("Add or remove days")),
              ])
          }
        }
        Field(t("Date")) { DateField(value: $values.start, required: true) }
        Field(t("Days"), hint: values.kind == "adjustment" ? t("Use a minus sign to remove days.") : nil) {
          PwNumberField(value: $values.days, allowNegative: values.kind == "adjustment")
        }
      } else if let check {
        Field(t("Type of leave")) { Select(selection: typeChoice(check), options: types) }
        Field(t("First day")) { DateField(value: firstDay, required: true) }
        Field(t("Last day")) { DateField(value: $values.end, min: values.start, required: true) }
        PwSlateNote(summary(check))
        PwWarningLines(texts: check.warnings.map(warningText))
      }
      Field(
        t("Notes"), hint: check?.noteRequired == true ? t("This reason needs a note.") : nil,
        optional: check?.noteRequired != true
      ) {
        PwTextArea(text: $values.notes, minHeight: 64)
      }
      if !values.error.isEmpty {
        Text(values.error).font(.web(14)).foregroundStyle(palette[.red(600)])
      }
      HStack {
        WebButton(t("Cancel"), variant: .outline, action: onDone)
        WebButton(t("Save"), loading: values.saving) { Task { await save() } }
          .disabled(model.one.peEmployee(values.who) == nil)
      }
    }
  }

  /// `isCurrent(e) || e.id === employeeId`, in the company's order.
  private var employees: [SelectOption<String>] {
    model.one.peEmployees.filter { $0.isCurrent || $0.id == employeeId }.map { SelectOption($0.id, $0.displayName) }
  }

  /// The six types of the law, then the company's reasons offered to this employee.
  private var types: [SelectOption<String>] {
    let list = PwLeaveCheck.typeOrder.map { SelectOption($0, PeLeave.typeLabel($0)) }
    return list + reasons.map { SelectOption("reason:" + $0.id, $0.displayName) }
  }

  /// The company's reasons offered for this employee, once switched on (`reasonsFor`).
  private var reasons: [PeLeaveReason] {
    let one = model.one
    let settings = one.pePayrollSettings
    guard settings.leaveReasonsOn else { return [] }
    let category = one.peEmployee(values.who)?.category
    return settings.leaveReasons.filter { reason in
      !reason.archived && (reason.categories.isEmpty || category.map { reason.categories.contains($0) } ?? true)
    }
  }

  /// The reason chosen, while it is offered to the employee.
  private var chosenReasonId: String? {
    values.type.hasPrefix("reason:") ? String(values.type.dropFirst("reason:".count)) : nil
  }

  /// What the dialog shows for the leave as it is filled in (MahamKit's port of the web's checks).
  private var preview: PwLeaveCheck.Preview {
    let one = model.one
    return PwLeaveCheck.preview(
      company: one.company, settings: one.pePayrollSettings.raw, employee: one.record(.employees, values.who),
      records: one.records(.leaveRecords), type: values.type, reasonId: chosenReasonId, start: values.start,
      end: values.end)
  }

  /// The choice shown: a reason no longer offered shows as the type it counts as.
  private func typeChoice(_ check: PwLeaveCheck.Preview) -> Binding<String> {
    Binding<String>(
      get: { check.reasonId.map { "reason:" + $0 } ?? check.type },
      set: { values.type = $0 })
  }

  /// A new first day after the last moves the last day with it.
  private var firstDay: Binding<String> {
    Binding<String>(
      get: { values.start },
      set: { day in
        guard !day.isEmpty else { return }
        values.start = day
        if values.end < day { values.end = day }
      })
  }

  /// "{count} working days · Balance {days} days · <the reason's pay and balance>".
  private func summary(_ check: PwLeaveCheck.Preview) -> String {
    let format = model.one.format
    var text =
      check.counting == "calendar"
      ? tp(check.days, "{count} calendar day", "{count} calendar days")
      : tp(check.days, "{count} working day", "{count} working days")
    if check.type == "annual", let balance = check.balance {
      text += " · " + t("Balance {days} days", ["days": format.quantity(balance)])
    }
    if let pay = check.reasonPay {
      var parts = [t(pay)]
      if let left = check.reasonLeft {
        parts.append(t("{days} days added and not taken", ["days": format.quantity(left)]))
      }
      if let max = check.reasonMax {
        parts.append(
          t(
            "{taken} of {days} days a year taken",
            ["taken": format.quantity(check.reasonTaken ?? 0), "days": format.quantity(max)]))
      }
      text += " · " + parts.joined(separator: " · ")
    }
    return text
  }

  /// `useLeaveWarningText`.
  private func warningText(_ warning: PwLeaveCheck.Warning) -> String {
    let format = model.one.format
    switch warning {
    case .overBalance(let balance):
      return t("More than the annual leave balance of {days} days.", ["days": format.quantity(balance)])
    case .notEligible(let date):
      let months = preview.firstYearMonths
      let vars = ["date": format.date(date)]
      return months == 9
        ? t("Annual leave can be taken from {date}, after nine months of service.", vars)
        : tp(
          months, "Annual leave can be taken from {date}, after {count} month of service.",
          "Annual leave can be taken from {date}, after {count} months of service.", vars)
    case .overLimit(let limit):
      return t("More than the {days} days allowed.", ["days": Money.jsString(limit)])
    case .hajjTaken:
      return t("Hajj leave is given once during the service.")
    case .overlap:
      return t("Overlaps other leave of this employee.")
    case .overYearMax(let limit, let taken):
      return t(
        "More than the {days} days a year this reason allows ({taken} taken this year).",
        ["days": format.quantity(limit), "taken": format.quantity(taken)])
    case .overReasonBalance(let balance):
      return t("More than the {days} days added for this reason.", ["days": format.quantity(balance)])
    }
  }

  private func save() async {
    // A day still being typed is used first, as the web's click on Save leaves its field.
    DateFieldTyping.use()
    let one = model.one
    let v = values
    guard let companyId = one.companyId, let employee = one.peEmployee(v.who) else {
      values.error = t("This employee could not be found.")
      return
    }
    let leave = v.kind == "leave"
    let check = leave ? preview : nil
    // The reason chosen, as the company offers it to this employee.
    let chosen = check?.reasonId.flatMap { id in reasons.first { $0.id == id } }
    if let chosen, chosen.noteRequired, v.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      values.error = t("Enter a note: {reason} needs one.", ["reason": chosen.displayName])
      return
    }
    values.saving = true
    values.error = ""
    defer { values.saving = false }
    var record = PwPayroll.newLeaveRecord(companyId: companyId, employeeId: v.who, start: v.start)
    record.set("type", .string(leave ? (check?.type ?? "annual") : (reason?.base ?? "annual")))
    record.set("kind", .string(v.kind))
    record.set("end", .string(leave ? v.end : v.start))
    record.set("days", .number(leave ? 0 : v.days))
    record.set("notes", .string(v.notes))
    if let chosen { record.set("reasonId", .string(chosen.id)) }
    if !leave, let reason { record.set("reasonId", .string(reason.id)) }
    let input = record
    let text = PwText.app
    let name = employee.displayName
    let success =
      leave ? t("Leave recorded for {name}", ["name": name]) : t("Leave balance of {name} updated", ["name": name])
    guard
      await PwSave.run(
        model, success: success, failed: { values.error = $0 },
        { ctx in try PwPayroll.saveLeave(ctx, input, text: text) }) != nil
    else { return }
    onDone()
  }
}

/// "Cancel leave" on a leave record, with the web's confirmation.
struct PwCancelLeaveButton: View {
  let recordId: String
  @Environment(AppModel.self) private var model
  @State private var confirming = false

  var body: some View {
    if PwKinds.can(PwKinds.leave) {
      WebButton(t("Cancel"), variant: .ghost, size: .xs) { confirming = true }
        .pwConfirm(
          $confirming, title: t("Cancel this leave?"),
          description: t("It no longer counts against the balance or in pay runs prepared from now on."),
          confirmLabel: t("Cancel leave"), danger: true, cancelLabel: t("Keep")
        ) { Task { await cancel() } }
    }
  }

  private func cancel() async {
    let id = recordId
    let text = PwText.app
    await PwSave.run(model, success: t("Leave cancelled")) { ctx in try PwPayroll.cancelLeave(ctx, id: id, text: text) }
  }
}

/// "Set opening leave balances" (`LeaveOpeningsDialog`): the same days for
/// everyone who has none yet, or each one's own from a spreadsheet read on
/// this iPhone (as Settings → Import reads it). The balances are confirmed.
struct PwOpeningsButton: View {
  @Environment(AppModel.self) private var model
  @State private var open = false

  var body: some View {
    if PwKinds.can(PwKinds.openings) {
      WebButton(t("Set opening leave balances"), icon: .listChecks, variant: .outline, size: .sm) { open = true }
        .disabled(!model.one.peEmployees.contains(where: \.isCurrent))
        .sheet(isPresented: $open) {
          Group {
            PwOpeningsSheet { open = false }
          }
          .ownPage()
        }
    }
  }
}

private struct PwOpeningsSheet: View {
  let onClose: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var date = String(ISODates.today().prefix(8)) + "01"
  /// "everyone" or "sheet".
  @State private var way = "everyone"
  @State private var days = 0.0
  @State private var fileName = ""
  @State private var rows: [[String]]?
  @State private var importing = false
  @State private var showWho = false
  @State private var showReady = false
  @State private var busy = false
  @State private var error = ""

  private static let types: [UTType] = {
    var list: [UTType] = [.commaSeparatedText, .tabSeparatedText, .plainText, .spreadsheet]
    if let xlsx = UTType(filenameExtension: "xlsx") { list.append(xlsx) }
    return list
  }()

  var body: some View {
    let everyone = needing
    let plan = sheetPlan
    let ready = plan?.ready ?? []
    let count = way == "everyone" ? everyone.count : ready.count
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(
            t(
              "The annual leave each employee had left on a date, from your records before. Leave counts from that date: nothing before it is added."
            )
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          Field(t("As of"), hint: t("The date the balances are from, such as the first day of this month.")) {
            DateField(value: $date, required: true)
          }
          option(
            "everyone",
            tp(days, "Everyone without a balance starts at {count} day", "Everyone without a balance starts at {count} days"),
            t("Current employees with no opening balance yet all get the same number of days."))
          option(
            "sheet", t("From a spreadsheet"),
            t(
              "Each employee’s own balance: columns Employee number and Days, and As of when the dates differ. Excel (.xlsx) or CSV."
            ))
          if way == "everyone" {
            everyoneBody(everyone)
          } else {
            sheetBody(plan)
          }
          if !error.isEmpty {
            Text(error).font(.web(14)).foregroundStyle(palette[.red(600)])
          }
        }
        .padding(20)
      }
      .navigationTitle(t("Set opening leave balances"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(t("Cancel")) { onClose() }.disabled(busy)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(tp(count, "Set for {count} employee", "Set for {count} employees")) {
            Task { await apply(ready) }
          }
          .disabled(count == 0 || busy)
        }
      }
      .fileImporter(isPresented: $importing, allowedContentTypes: Self.types, allowsMultipleSelection: false) { picked in
        if case .success(let urls) = picked, let url = urls.first { read(url) }
      }
    }
    .interactiveDismissDisabled(busy)
  }

  // MARK: The two ways

  private func option(_ value: String, _ title: String, _ description: String) -> some View {
    let chosen = way == value
    return Button {
      Haptics.play(.selection)
      way = value
    } label: {
      HStack(alignment: .top, spacing: 12) {
        IconView(chosen ? .circleDot : .circle, size: 16)
          .foregroundStyle(chosen ? palette.primary(600) : palette.slate(400))
          .padding(.top, 2)
        VStack(alignment: .leading, spacing: 2) {
          Text(title).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
          Text(description).font(.web(14)).foregroundStyle(palette.slate(500))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(12)
      .background(
        chosen ? palette.primary(50).opacity(0.6) : Color.clear,
        in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
      )
      .border(
        chosen ? palette.primary(500) : palette.slate(200),
        in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  @ViewBuilder
  private func everyoneBody(_ everyone: [PeEmployee]) -> some View {
    Field(t("Days brought forward")) { PwNumberField(value: $days) }
    Text(
      everyone.isEmpty
        ? t("Every current employee has an opening leave balance already.")
        : tp(
          everyone.count, "This applies to {count} current employee without an opening balance.",
          "This applies to {count} current employees without an opening balance.")
    )
    .font(.web(14))
    .foregroundStyle(palette.slate(700))
    if !everyone.isEmpty {
      disclosure(t("Who"), count: everyone.count, open: $showWho) {
        ForEach(everyone) { e in
          HStack(spacing: 8) {
            Text(e.number).font(.web(14, tabular: true)).foregroundStyle(palette.slate(500)).frame(width: 72, alignment: .leading)
            Text(e.displayName).font(.web(14)).foregroundStyle(palette.slate(900)).lineLimit(1)
              .frame(maxWidth: .infinity, alignment: .leading)
            if e.leaveOpening != nil { Badge(t("Not confirmed"), tone: .amber) }
          }
          .padding(.vertical, 6)
        }
      }
    }
    Text(
      t(
        "Employees with an opening balance keep it, and so do staff added when they joined: all their leave is here."
      )
    )
    .font(.web(12))
    .foregroundStyle(palette.slate(500))
  }

  @ViewBuilder
  private func sheetBody(_ plan: PwLeaveSheet.Plan?) -> some View {
    HStack(spacing: 12) {
      WebButton(rows == nil ? t("Choose file") : t("Choose another file"), icon: .fileUp, variant: .outline) {
        importing = true
      }
      HStack(spacing: 6) {
        if rows != nil { IconView(.fileSpreadsheet, size: 16).foregroundStyle(palette.primary(600)) }
        Text(rows == nil ? t("Excel (.xlsx) or CSV") : fileName)
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .lineLimit(1)
      }
    }
    if let plan { preview(plan) }
  }

  @ViewBuilder
  private func preview(_ plan: PwLeaveSheet.Plan) -> some View {
    let format = model.one.format
    if !plan.missing.isEmpty {
      Text(t("The file needs these columns: {columns}.", ["columns": listText(plan.missing.map { t($0) })]))
        .font(.web(14))
        .foregroundStyle(palette[.red(600)])
    } else {
      let ready = plan.ready
      let problems = plan.rows.filter { $0.status != "ready" }
      let replacing = ready.filter(\.replaces).count
      VStack(alignment: .leading, spacing: 4) {
        Text(summary(plan)).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
        Text(
          t(
            "Employee numbers from “{number}”, days from “{days}”.",
            ["number": header(plan, plan.number), "days": header(plan, plan.days)])
        )
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
        Text(
          plan.asOf == nil
            ? t("Every balance is as of {date}: the file has no As of column.", ["date": format.date(date)])
            : t(
              "Each balance is as of the date in “{column}”, or {date} where it is empty.",
              ["column": header(plan, plan.asOf), "date": format.date(date)])
        )
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
        if replacing > 0 {
          Text(
            tp(
              replacing, "{count} of them has an opening balance already: the spreadsheet replaces it.",
              "{count} of them have an opening balance already: the spreadsheet replaces it.")
          )
          .font(.web(14))
          .foregroundStyle(palette[.amber(800)])
        }
      }
      if !problems.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Text(t("Rows not used")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
          VStack(alignment: .leading, spacing: 0) {
            ForEach(problems, id: \.line) { row in
              HStack(alignment: .top, spacing: 12) {
                Text(String(row.line)).font(.web(12, tabular: true)).foregroundStyle(palette.slate(500))
                  .frame(width: 32, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                  Text(rowTitle(row)).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
                  Text(t(row.problem, row.problemVars))
                    .font(.web(12))
                    .foregroundStyle(row.status == "unmatched" ? palette.slate(600) : palette[.amber(700)])
                }
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
              .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          .border(palette.slate(200), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
        }
      }
      if !ready.isEmpty {
        disclosure(t("Balances to set"), count: ready.count, open: $showReady) {
          ForEach(ready, id: \.line) { row in
            let employee = row.employeeId.flatMap { model.one.peEmployee($0) }
            HStack(alignment: .top, spacing: 12) {
              VStack(alignment: .leading, spacing: 2) {
                Text(employee?.displayName ?? row.number).font(.web(14)).foregroundStyle(palette.slate(900))
                  .lineLimit(1)
                Text((employee?.number ?? row.number) + (row.replaces ? " · " + t("replaces the balance it had") : ""))
                  .font(.web(12))
                  .foregroundStyle(palette.slate(500))
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              Text(format.quantity(row.days ?? 0)).font(.web(14, tabular: true)).foregroundStyle(palette.slate(900))
              Text(format.date(row.date ?? date)).font(.web(14, tabular: true)).foregroundStyle(palette.slate(600))
            }
            .padding(.vertical, 6)
          }
        }
      }
    }
  }

  /// `Disclosure`: a label and its count, opening the list under it.
  private func disclosure<Content: View>(
    _ label: String, count: Int, open: Binding<Bool>, @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        Haptics.play(.tap)
        withAnimation(WebMotion.standard) { open.wrappedValue.toggle() }
      } label: {
        HStack {
          Text(label).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
          Text(model.one.format.quantity(Double(count))).font(.web(14)).foregroundStyle(palette.slate(500))
          Spacer()
          IconView(.chevronDown, size: 16)
            .foregroundStyle(palette.slate(500))
            .rotationEffect(.degrees(open.wrappedValue ? 180 : 0))
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      // `Disclosure`'s `aria-expanded`, as the drawer's groups say it.
      .accessibilityValue(Text(open.wrappedValue ? t("Open") : t("Closed")))
      if open.wrappedValue {
        VStack(alignment: .leading, spacing: 0) { content() }
      }
    }
  }

  // MARK: Working it out

  /// `employeesNeedingLeaveOpening`, by employee number.
  private var needing: [PeEmployee] {
    let one = model.one
    return PeLeave.needingOpening(one.peEmployees, one.peLeaveRecords)
      .sorted { $0.number.localizedStandardCompare($1.number) == .orderedAscending }
  }

  /// `planLeaveSheet` of the file read, day first unless the company writes dates the US way.
  private var sheetPlan: PwLeaveSheet.Plan? {
    guard let rows else { return nil }
    let one = model.one
    return PwLeaveSheet.plan(
      rows, employees: one.records(.employees), records: one.records(.leaveRecords),
      preferDayFirst: !one.format.locale.identifier.hasSuffix("US"), translator: Localization.translator)
  }

  private func summary(_ plan: PwLeaveSheet.Plan) -> String {
    var parts = [tp(plan.matched, "{count} matched", "{count} matched")]
    if plan.unmatched > 0 { parts.append(tp(plan.unmatched, "{count} not found", "{count} not found")) }
    if plan.invalid > 0 { parts.append(tp(plan.invalid, "{count} can’t be read", "{count} can’t be read")) }
    return parts.joined(separator: " · ")
  }

  private func header(_ plan: PwLeaveSheet.Plan, _ index: Int?) -> String {
    guard let index, index >= 0, index < plan.headers.count else { return "" }
    return plan.headers[index]
  }

  private func rowTitle(_ row: PwLeaveSheet.Row) -> String {
    let number = row.number.isEmpty ? "—" : row.number
    guard let employee = row.employeeId.flatMap({ model.one.peEmployee($0) }) else { return number }
    return number + " · " + employee.displayName
  }

  private func listText(_ items: [String]) -> String {
    let formatter = ListFormatter()
    formatter.locale = Locale(identifier: Localization.language == .ar ? "ar" : "en")
    return formatter.string(from: items) ?? items.joined(separator: ", ")
  }

  /// `readImportFile`: the rows of a CSV file or an Excel workbook's first sheet.
  private func read(_ url: URL) {
    error = ""
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? Data(contentsOf: url) else {
      rows = nil
      error = t("Could not read the file.")
      return
    }
    if data.count > ImportFile.maxBytes {
      error = t("Please choose a file smaller than 5 MB.")
      return
    }
    do {
      let read = try ImportFile.read(data, name: url.lastPathComponent)
      try ImportFile.checkRows(read)
      rows = read
      fileName = url.lastPathComponent
    } catch {
      rows = nil
      self.error = PwSave.message(error)
    }
  }

  private func apply(_ ready: [PwLeaveSheet.Row]) async {
    // A date still being typed is used first, as the web's click leaves its field.
    DateFieldTyping.use()
    busy = true
    error = ""
    defer { busy = false }
    let day = date
    let count = days
    let entries = ready.compactMap { row in
      row.employeeId.map { (employeeId: $0, date: row.date ?? day, days: row.days ?? 0) }
    }
    let everyone = way == "everyone"
    guard
      let set = await PwSave.run(
        model, failed: { error = $0 },
        { ctx in
          if everyone { return try PwEmployees.setLeaveOpeningForEveryone(ctx, date: day, days: count) }
          return try PwEmployees.setLeaveOpeningsFromSheet(ctx, entries)
        })
    else { return }
    model.confirm(
      tp(set, "Opening leave balance set for {count} employee", "Opening leave balances set for {count} employees"))
    onClose()
  }
}

/// "Edit" on an employee's leave brought forward, saved confirmed
/// (`LeaveOpeningDialog`), and "Confirm" for one imported with 0 days.
struct PwLeaveOpeningButtons: View {
  let employeeId: String
  @Environment(AppModel.self) private var model
  @State private var open = false
  @State private var date = ISODates.today()
  @State private var days = 0.0
  @State private var saving = false

  var body: some View {
    if PwKinds.can(PwKinds.openings) {
      FlowLayout(spacing: 8) {
        WebButton(t("Edit"), variant: .outline, size: .sm) {
          load()
          open = true
        }
        if let opening, !opening.confirmed {
          WebButton(t("Confirm"), size: .sm, loading: saving && !open) {
            Task { await save(date: opening.date, days: opening.days) }
          }
        }
      }
      .webDialog(
        isPresented: $open, title: t("Leave brought forward"),
        description: t(
          "The annual leave {name} had left on this date, from your records before. Leave counts from this date: nothing before it is added.",
          ["name": name])
      ) {
        Field(t("Date")) { DateField(value: $date, required: true) }
        Field(t("Days brought forward")) { PwNumberField(value: $days) }
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { open = false }
        WebButton(t("Save and confirm"), loading: saving) {
          // A date still being typed is used first, as the web's click leaves its field.
          DateFieldTyping.use()
          Task { await save(date: date, days: days) }
        }
      }
    }
  }

  private var opening: PeLeaveOpening? { model.one.peEmployee(employeeId)?.leaveOpening }

  private var name: String { model.one.peEmployee(employeeId)?.displayName ?? "" }

  private func load() {
    date = opening?.date ?? ISODates.today()
    days = opening?.days ?? 0
  }

  private func save(date day: String, days count: Double) async {
    saving = true
    defer { saving = false }
    let id = employeeId
    guard
      await PwSave.run(
        model, success: t("Leave brought forward for {name} confirmed", ["name": name]),
        { ctx in try PwEmployees.setLeaveOpening(ctx, employeeId: id, date: day, days: count) }) != nil
    else { return }
    open = false
  }
}

// MARK: - Loans

/// What the loan dialog is filling in.
struct PwLoanValues {
  var who = ""
  var date = ISODates.today()
  var amount = 0.0
  var instalment = 0.0
  var firstPeriod = String(ISODates.today().prefix(7))
  var account = ""
  var notes = ""
  var saving = false

  /// A new loan, for the first current employee unless one is given, paid
  /// from the payroll's bank account; or the loan as saved.
  @MainActor
  static func of(_ one: OneData, employeeId: String?, loanId: String?) -> PwLoanValues {
    let first = one.peEmployees.first(where: \.isCurrent)?.id ?? ""
    var values = PwLoanValues(who: employeeId ?? first, account: PwAccounts.defaultCash(one))
    guard let loanId, let loan = one.record(.staffLoans, loanId) else { return values }
    values.who = loan.str("employeeId")
    values.date = loan.str("date")
    values.amount = loan.num("amount")
    values.instalment = loan.num("instalment")
    values.firstPeriod = loan.str("firstPeriod")
    values.notes = loan.str("notes")
    return values
  }
}

/// "New loan": a loan or salary advance paid from the bank, recovered in instalments.
struct PwNewLoanButton: View {
  var employeeId: String?
  @Environment(AppModel.self) private var model
  @State private var open = false
  @State private var values = PwLoanValues()

  var body: some View {
    if PwKinds.can(PwKinds.loan) {
      WebButton(t("New loan"), icon: .plus, size: .sm, haptic: .press) {
        values = PwLoanValues.of(model.one, employeeId: employeeId, loanId: nil)
        open = true
      }
      // Not without a current employee to lend to (`!employees.some(isCurrent)`).
      .disabled(employeeId == nil && !model.one.peEmployees.contains { $0.isCurrent })
      .webDialog(
        isPresented: $open, title: t("New loan or advance"),
        description: t(
          "Interest-free and recovered from pay in monthly instalments, at most 10% of the wage (art. 59).")
      ) {
        PwLoanForm(employeeId: employeeId, loanId: nil, values: $values) { open = false }
      }
    }
  }
}

struct PwLoanForm: View {
  let employeeId: String?
  let loanId: String?
  @Binding var values: PwLoanValues
  let onDone: () -> Void
  @Environment(AppModel.self) private var model

  var body: some View {
    let one = model.one
    let format = one.format
    let schedule = PwPayroll.loanSchedule(
      amount: values.amount, instalment: values.instalment, firstPeriod: values.firstPeriod)
    let employee = one.record(.employees, values.who)
    let cap = PwPayroll.loanCap(employee, currency: format.currency)
    VStack(alignment: .leading, spacing: 16) {
      if loanId == nil {
        if employeeId == nil {
          Field(t("Employee")) { Select(selection: $values.who, options: employees, placeholder: t("Choose an employee")) }
        }
        Field(t("Amount")) { PwNumberField(value: $values.amount) }
      }
      Field(t("Monthly instalment")) { PwNumberField(value: $values.instalment) }
      if loanId == nil {
        Field(t("Paid on")) { DateField(value: $values.date, required: true) }
      }
      Field(t("First instalment in")) { PwMonthSelect(period: $values.firstPeriod, months: months) }
      if loanId == nil {
        Field(t("Paid from")) { Select(selection: $values.account, options: PwAccounts.cash(one)) }
      }
      if let schedule {
        PwSlateNote(
          tp(
            schedule.count, "{count} instalment, the last in {month}", "{count} instalments, the last in {month}",
            ["month": PePayroll.formatPeriod(schedule.lastPeriod, format)]))
      }
      if employee != nil && values.instalment > 0 && cap > 0 && values.instalment > cap {
        PwWarningLines(texts: [
          t("Over 10% of the monthly wage ({limit}), the most the law allows.", ["limit": format.money(cap)])
        ])
      }
      Field(t("Notes"), optional: true) { PwTextArea(text: $values.notes, minHeight: 64) }
      HStack {
        WebButton(t("Cancel"), variant: .outline, action: onDone)
        WebButton(loanId == nil ? t("Pay the loan") : t("Save"), loading: values.saving) { Task { await save() } }
      }
    }
  }

  /// `isCurrent(e) || e.id === employeeId`, in the company's order.
  private var employees: [SelectOption<String>] {
    model.one.peEmployees.filter { $0.isCurrent || $0.id == employeeId }.map { SelectOption($0.id, $0.displayName) }
  }

  /// Last month to a year ahead (the loan dialog's `months`), and a saved loan's own month.
  private var months: [String] {
    let list = PwPayroll.instalmentMonths(today: ISODates.today())
    if !values.firstPeriod.isEmpty && !list.contains(values.firstPeriod) { return [values.firstPeriod] + list }
    return list
  }

  private func save() async {
    // A date still being typed is used first, as the web's click leaves its field.
    DateFieldTyping.use()
    let one = model.one
    let v = values
    guard let companyId = one.companyId, !v.who.isEmpty else {
      model.toast = Toast(kind: .error, message: t("This employee could not be found."))
      return
    }
    values.saving = true
    defer { values.saving = false }
    var loan =
      loanId.flatMap { one.record(.staffLoans, $0) }
      ?? PwPayroll.newLoan(companyId: companyId, employeeId: v.who, today: ISODates.today())
    if loanId == nil {
      loan.set("date", .string(v.date))
      loan.set("amount", .number(v.amount))
      loan.set("paidFromAccountId", v.account.isEmpty ? .null : .string(v.account))
    }
    loan.set("instalment", .number(v.instalment))
    loan.set("firstPeriod", .string(v.firstPeriod))
    loan.set("notes", .string(v.notes))
    let input = loan
    let text = PwText.app
    let name = one.peEmployee(v.who)?.displayName ?? ""
    let success = loanId == nil ? t("Loan to {name} recorded", ["name": name]) : nil
    guard await PwSave.run(model, success: success, { ctx in try PwPayroll.saveLoan(ctx, input, text: text) }) != nil
    else { return }
    onDone()
  }
}

/// "Cancel loan": a loan nothing was recovered on, its payment reversed.
struct PwCancelLoanButton: View {
  let loanId: String
  @Environment(AppModel.self) private var model
  @State private var confirming = false

  var body: some View {
    if PwKinds.can(PwKinds.loan) {
      WebButton(t("Cancel loan"), variant: .ghost, size: .xs) { confirming = true }
        .pwConfirm(
          $confirming, title: t("Cancel this loan?"),
          description: t("Its payment is reversed in the books. Only loans with nothing recovered can be cancelled."),
          confirmLabel: t("Cancel loan"), danger: true, cancelLabel: t("Keep")
        ) { Task { await cancel() } }
    }
  }

  private func cancel() async {
    let id = loanId
    let text = PwText.app
    await PwSave.run(model, success: t("Loan cancelled")) { ctx in try PwPayroll.cancelLoan(ctx, id: id, text: text) }
  }
}
