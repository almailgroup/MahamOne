import MahamKit
import SwiftUI

// The company's departments (src/features/people/departments-dialog.tsx):
// added in English and Arabic, renamed (the employees in one get the new
// English name in the same save), merged (another spelling, or one
// department into another), archived and restored; the names employees have
// that aren't in the list, to add or merge. Saved by the ports of
// src/db/people.ts (MahamKit PwSettings).

/// "Departments" on the employees page.
struct PwDepartmentsButton: View {
  @State private var open = false

  var body: some View {
    if PwKinds.can(PwKinds.departments) {
      WebButton(t("Departments"), icon: .folderTree, variant: .outline) { open = true }
        .sheet(isPresented: $open) {
          PwDepartmentsSheet { open = false }
            .presentationDetents([.large])
        }
    }
  }
}

struct PwDepartmentsSheet: View {
  let onClose: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var name = ""
  @State private var nameAr = ""
  @State private var busy = false
  @State private var editing: (id: String, name: String, nameAr: String)?
  @State private var merging: String?
  @State private var into = ""
  @State private var confirm: AwConfirm?

  var body: some View {
    let one = model.one
    let list = one.pePeopleSettings.departments
    let employees = one.peEmployees
    let counts = headcounts(list, employees)
    let unlisted = unlistedNames(list, employees)
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(
            t(
              "The company’s departments in English and Arabic. Employees keep the English name; the Arabic one shows in Arabic."
            )
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .fixedSize(horizontal: false, vertical: true)
          addForm
          if list.isEmpty && !unlisted.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
              Text(
                tp(
                  unlisted.count, "Your employees already have {count} department. Start the list with it?",
                  "Your employees already have {count} departments. Start the list with them?")
              )
              .font(.web(14))
              .foregroundStyle(palette.slate(600))
              WebButton(t("Add the departments in use"), variant: .outline, size: .sm, loading: busy) {
                Task { await addInUse() }
              }
            }
            .padding(12)
            .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg))
          }
          if !list.isEmpty {
            Card {
              VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, department in
                  row(department, count: counts[department.id] ?? 0, targets: list, first: index == 0)
                }
              }
            }
          }
          if !unlisted.isEmpty && !list.isEmpty {
            Text(t("Not in the list")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
            Card {
              VStack(spacing: 0) {
                ForEach(Array(unlisted.enumerated()), id: \.element.name) { index, item in
                  unlistedRow(item.name, count: item.count, targets: list, first: index == 0)
                }
              }
            }
          }
        }
        .padding(20)
      }
      .navigationTitle(t("Departments"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button(t("Done")) { onClose() } }
      }
    }
    .awConfirm($confirm)
  }

  // MARK: Adding

  private var addForm: some View {
    VStack(alignment: .leading, spacing: 12) {
      Field(t("Name (English)")) { TextInput(text: $name) }
      Field(t("Name (Arabic)"), optional: true) {
        TextInput(text: $nameAr).environment(\.layoutDirection, .rightToLeft)
      }
      WebButton(t("Add department"), icon: .plus, size: .sm, loading: busy) { Task { await add() } }
        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty && nameAr.trimmingCharacters(in: .whitespaces).isEmpty)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .padding(12)
    .overlay(RoundedRectangle(cornerRadius: WebRadius.lg).stroke(palette.slate(200), lineWidth: 1))
  }

  private func add() async {
    busy = true
    defer { busy = false }
    let given = (name, nameAr)
    if await PwSave.run(model, success: t("Department added"), { ctx in
      try PwSettings.addDepartment(ctx, name: given.0, nameAr: given.1)
    }) != nil {
      name = ""
      nameAr = ""
    }
  }

  private func addInUse() async {
    busy = true
    defer { busy = false }
    if let added = await PwSave.run(model, { ctx in PwSettings.addDepartmentsInUse(ctx) }) {
      model.confirm(tp(added, "{count} department added", "{count} departments added"))
    }
  }

  // MARK: The list

  @ViewBuilder
  private func row(_ department: PeDepartment, count: Int, targets: [PeDepartment], first: Bool) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if let editing, editing.id == department.id {
        Field(t("Name (English)")) {
          TextInput(text: Binding(get: { self.editing?.name ?? "" }, set: { self.editing?.name = $0 }))
        }
        Field(t("Name (Arabic)"), optional: true) {
          TextInput(text: Binding(get: { self.editing?.nameAr ?? "" }, set: { self.editing?.nameAr = $0 }))
            .environment(\.layoutDirection, .rightToLeft)
        }
        HStack(spacing: 8) {
          WebButton(t("Cancel"), variant: .ghost, size: .sm) { self.editing = nil }
          WebButton(t("Save"), size: .sm, loading: busy) { askRename(department, count: count) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
      } else {
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(department.name).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
              if department.archived { Badge(t("Archived"), tone: .slate) }
            }
            Text(department.nameAr.isEmpty ? t("No Arabic name") : department.nameAr)
              .font(.web(12))
              .foregroundStyle(palette.slate(500))
            Text(tp(count, "{count} employee", "{count} employees"))
              .font(.web(12))
              .foregroundStyle(palette.slate(500))
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          DropdownMenu(name: t("Actions for {name}", ["name": department.name])) {
            IconView(.moreHorizontal, size: 16).foregroundStyle(palette.slate(600))
          } items: {
            DropdownItem(t("Rename"), icon: .pencil) {
              editing = (department.id, department.name, department.nameAr)
            }
            if targets.count > 1 {
              DropdownItem(t("Merge into…"), icon: .merge) {
                into = ""
                merging = department.name
              }
            }
            if department.archived {
              DropdownItem(t("Restore"), icon: .rotateCcw) { Task { await archive(department, false) } }
            } else {
              DropdownItem(t("Archive"), icon: .archive) { Task { await archive(department, true) } }
            }
          }
        }
        if merging == department.name {
          mergeFields(department.name, count: count, listed: true, targets: targets.filter { $0.id != department.id })
        }
      }
    }
    .padding(12)
    .overlay(alignment: .top) {
      if !first { Rectangle().fill(palette.slate(100)).frame(height: 1) }
    }
  }

  private func unlistedRow(_ name: String, count: Int, targets: [PeDepartment], first: Bool) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text(name).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
          Text(tp(count, "{count} employee", "{count} employees")).font(.web(12)).foregroundStyle(palette.slate(500))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        WebButton(t("Add"), variant: .outline, size: .sm) {
          Task {
            await PwSave.run(model, success: t("Department added")) { ctx in
              try PwSettings.addDepartment(ctx, name: name, nameAr: nil)
            }
          }
        }
        WebButton(t("Merge into…"), variant: .ghost, size: .sm) {
          into = ""
          merging = name
        }
      }
      if merging == name {
        mergeFields(name, count: count, listed: false, targets: targets)
      }
    }
    .padding(12)
    .overlay(alignment: .top) {
      if !first { Rectangle().fill(palette.slate(100)).frame(height: 1) }
    }
  }

  // MARK: Merging, renaming, archiving

  private func mergeFields(_ from: String, count: Int, listed: Bool, targets: [PeDepartment]) -> some View {
    let active = targets.filter { !$0.archived }
    return HStack(spacing: 8) {
      Select(
        selection: $into,
        options: [SelectOption("", t("Merge into…"))] + active.map { SelectOption($0.id, $0.displayName) })
      .accessibilityLabel(Text(t("Merge into")))
      WebButton(t("Merge"), size: .sm) { askMerge(from, count: count, listed: listed, targets: active) }
        .disabled(into.isEmpty)
      WebButton(t("Cancel"), variant: .ghost, size: .sm) { merging = nil }
    }
  }

  private func askMerge(_ from: String, count: Int, listed: Bool, targets: [PeDepartment]) {
    guard let target = targets.first(where: { $0.id == into }) else { return }
    let description = [
      tp(
        count, "{count} employee moves to {department}.", "{count} employees move to {department}.",
        ["department": target.displayName]),
      listed ? t("{name} leaves the list.", ["name": from]) : "",
    ].filter { !$0.isEmpty }.joined(separator: " ")
    let targetId = target.id
    confirm = AwConfirm(
      title: t("Merge {from} into {to}?", ["from": from, "to": target.displayName]), description: description,
      confirmLabel: t("Merge")
    ) {
      Task {
        if await PwSave.run(model, success: t("Departments merged"), { ctx in
          try PwSettings.mergeDepartment(ctx, from: from, into: targetId)
        }) != nil {
          merging = nil
        }
      }
    }
  }

  private func askRename(_ before: PeDepartment, count: Int) {
    guard let editing else { return }
    let newName = editing.name.trimmingCharacters(in: .whitespaces)
    if count > 0 && newName != before.name {
      confirm = AwConfirm(
        title: t("Rename {from} to {to}?", ["from": before.name, "to": newName]),
        description: tp(
          count,
          "{count} employee in it gets the new name. Someone changing them on another device at the same time may keep the old one.",
          "{count} employees in it get the new name. Someone changing them on another device at the same time may keep the old one."
        ),
        confirmLabel: t("Rename")
      ) { Task { await saveEdit() } }
    } else {
      Task { await saveEdit() }
    }
  }

  private func saveEdit() async {
    guard let editing else { return }
    busy = true
    defer { busy = false }
    let given = editing
    if await PwSave.run(model, success: t("Department saved"), { ctx in
      try PwSettings.updateDepartment(ctx, id: given.id, name: given.name, nameAr: given.nameAr)
    }) != nil {
      self.editing = nil
    }
  }

  private func archive(_ department: PeDepartment, _ on: Bool) async {
    let id = department.id
    await PwSave.run(model) { ctx in try PwSettings.setDepartmentArchived(ctx, id: id, archived: on) }
  }

  // MARK: Counting

  /// `departmentHeadcounts`: employees by department of the list.
  private func headcounts(_ list: [PeDepartment], _ employees: [PeEmployee]) -> [String: Int] {
    var out: [String: Int] = [:]
    for employee in employees {
      if let found = PePeople.findDepartment(list, employee.department) { out[found.id, default: 0] += 1 }
    }
    return out
  }

  /// `unlistedDepartments`: names employees have that aren't in the list, spelt as most of them have it.
  private func unlistedNames(_ list: [PeDepartment], _ employees: [PeEmployee]) -> [(name: String, count: Int)] {
    var forms: [String: [String: Int]] = [:]
    for employee in employees {
      let name = PePeople.tidy(employee.department)
      guard !name.isEmpty, PePeople.findDepartment(list, name) == nil else { continue }
      forms[PePeople.departmentKey(name), default: [:]][name, default: 0] += 1
    }
    let found: [(name: String, count: Int)] = forms.values.map { spellings -> (name: String, count: Int) in
      let best = spellings.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }[0]
      return (name: best.key, count: spellings.values.reduce(0, +))
    }
    return found.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
  }
}

// MARK: Copies of papers (#18)

/// What a file of the personnel file is a copy of, in words (`copyTagLabel`), or a letter's signed copy.
@MainActor
enum PwCopyTags {
  static func label(_ file: JSONValue, _ papers: [SuEntry], format: CompanyFormat, letters: [String: String] = [:])
    -> String
  {
    let key = file.str("docKey")
    if key.hasPrefix("letter:"), let number = letters[String(key.dropFirst("letter:".count))] {
      return t("Signed copy of letter {number}", ["number": number.isEmpty ? "—" : number])
    }
    guard !key.isEmpty, let entry = papers.first(where: { $0.key == key }) else { return "" }
    let title = SuCompliance.title(entry)
    if let until = file.text("validUntil") {
      return t("{document}, valid until {date}", ["document": title, "date": format.date(until)])
    }
    return title
  }
}

/// `CopyTagDialog`: "This file is the…" copy of one of the employee's papers, valid until a date.
struct PwCopyTagSheet: View {
  let file: JSONValue
  let papers: [SuEntry]
  let onClose: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var key = ""
  @State private var validUntil = ""
  @State private var saving = false
  @State private var loaded = false

  var body: some View {
    let format = model.one.format
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(
            t(
              "Mark a scan as the copy of one of the employee’s papers. A renewed paper is no longer “New copy missing” once a file valid until its new expiry is marked as it."
            )
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .fixedSize(horizontal: false, vertical: true)
          Text(file.str("name")).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
          Field(t("Copy of")) {
            Select(
              selection: Binding(
                get: { key },
                set: { next in
                  if next != file.str("docKey"), let chosen = papers.first(where: { $0.key == next }) {
                    validUntil = chosen.expiryDate ?? ""
                  }
                  key = next
                }),
              options: [SelectOption("", t("Nothing in particular"))]
                + papers.map { entry in
                  SelectOption(
                    entry.key,
                    entry.expiryDate.map {
                      t("{document}, expires {date}", ["document": SuCompliance.title(entry), "date": format.date($0)])
                    } ?? SuCompliance.title(entry))
                })
          }
          if !key.isEmpty {
            Field(t("Valid until"), hint: t("The expiry date printed on the paper.")) {
              DateField(value: $validUntil)
            }
          }
          HStack(spacing: 8) {
            WebButton(t("Cancel"), variant: .outline) { onClose() }
            WebButton(t("Save"), loading: saving) { Task { await save() } }
          }
          .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
      }
      .navigationTitle(t("This file is the…"))
      .navigationBarTitleDisplayMode(.inline)
    }
    .onAppear {
      guard !loaded else { return }
      loaded = true
      key = file.str("docKey")
      validUntil = file.text("validUntil") ?? papers.first { $0.key == key }?.expiryDate ?? ""
    }
  }

  private func save() async {
    saving = true
    defer { saving = false }
    let id = file.rid
    let tag = key.isEmpty ? nil : SwCopyTag(docKey: key, validUntil: validUntil.isEmpty ? nil : validUntil)
    do {
      try await model.one.write { ctx in try SwRenewals.markNewCopy(ctx, fileId: id, tag: tag) }
      model.toast = Toast(kind: .success, message: t("File saved"))
      onClose()
    } catch {
      DcWrite.fail(model, error)
    }
  }
}

/// `AssignDepartmentDialog`: the employees selected put in one department
/// (from the list, or a name typed when the company keeps no list), or in none.
struct PwAssignDepartmentSheet: View {
  let employeeIds: [String]
  let list: [PeDepartment]
  let inUse: [String]
  let onClose: (Bool) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var department = ""
  @State private var chosen = false
  @State private var out = false
  @State private var saving = false

  private var active: [PeDepartment] { list.filter { !$0.archived } }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(tp(employeeIds.count, "For the {count} employee selected.", "For the {count} employees selected."))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
          Field(t("Department")) {
            if !active.isEmpty {
              Select(
                selection: Binding(get: { department }, set: { choose($0) }),
                options: [SelectOption("", t("No department"))]
                  + active.map { SelectOption($0.name, $0.displayName) })
            } else {
              TextInput(text: Binding(get: { department }, set: { choose($0) }), placeholder: t("No department"))
            }
          }
          if active.isEmpty && !inUse.isEmpty {
            FlowLayout(spacing: 6, lineSpacing: 6) {
              ForEach(inUse, id: \.self) { name in
                WebButton(name, variant: .outline, size: .xs) { choose(name) }
              }
            }
          }
          IwCheckRow(label: t("Take them out of their department"), checked: out) { out.toggle() }
          HStack(spacing: 8) {
            Spacer(minLength: 0)
            WebButton(t("Cancel"), variant: .outline) { onClose(false) }
            WebButton(t("Save"), loading: saving) { save() }
              .disabled(!chosen && !out)
          }
        }
        .padding(20)
      }
      .navigationTitle(t("Department"))
      .navigationBarTitleDisplayMode(.inline)
    }
  }

  private func choose(_ name: String) {
    department = name
    chosen = true
    out = false
  }

  private func save() {
    let ids = employeeIds
    let name = out ? "" : department
    saving = true
    Task {
      do {
        let changed = try await model.one.write { ctx in
          PwSettings.assignDepartment(ctx, employeeIds: ids, name: name)
        }
        model.confirm(
          changed > 0
            ? tp(changed, "{count} employee moved", "{count} employees moved") : t("They are all in it already."))
        onClose(true)
      } catch {
        DcWrite.fail(model, error)
        saving = false
      }
    }
  }
}
