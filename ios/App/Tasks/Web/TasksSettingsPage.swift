import MahamKit
import SwiftUI

/// The dot colours of labels (labels-provider.tsx): Tailwind's own, the same in every theme.
enum TasksLabelColour {
  static func color(_ name: String) -> Color {
    switch name {
    case "blue": Color(red: 0.055, green: 0.647, blue: 0.914)  // sky-500
    case "green": Color(red: 0.063, green: 0.725, blue: 0.506)  // emerald-500
    case "violet": Color(red: 0.545, green: 0.361, blue: 0.965)  // violet-500
    case "pink": Color(red: 0.925, green: 0.282, blue: 0.600)  // pink-500
    case "teal": Color(red: 0.078, green: 0.722, blue: 0.651)  // teal-500
    default: Color(red: 0.580, green: 0.639, blue: 0.722)  // slate-400
    }
  }
}

/// Settings (components/settings/*; managers): the company's holidays (an
/// admin changes them), the labels on tasks, and the task templates.
struct TasksSettingsPage: View {
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var labels: [TasksLabel] = []
  @State private var templates: [TasksTemplate] = []
  @State private var holidayName = ""
  @State private var holidayFrom = ""
  @State private var holidayTo = ""
  @State private var labelName = ""
  /// `label-settings.tsx`: a new label starts blue.
  @State private var labelColour = "blue"
  @State private var editingLabel: TasksLabel?
  @State private var editingTemplate: TasksTemplate?
  @State private var confirm: AwConfirm?
  /// Each card's `pending` (holiday-settings.tsx, label-settings.tsx): its buttons wait for it.
  @State private var holidayBusy = false
  @State private var labelBusy = false

  private var today: String { TasksWorkWeek.isoDay(Date()) }

  var body: some View {
    WebPage(spacing: 16, refresh: { await load() }) {
      TasksPageHeader(title: tt("settings.title"), description: tt("settings.description"))
      holidaysCard
      labelsCard
      templatesCard
    }
    .task(id: router.reloadTick) { await load() }
    .sheet(item: $editingLabel) { label in
      TasksLabelSheet(label: label) { name, colour in await updateLabel(label, name: name, colour: colour) }
    }
    .sheet(item: $editingTemplate) { template in
      TasksTemplateSheet(template: template) { name, days in
        await updateTemplate(template, name: name, days: days)
      }
    }
    .awConfirm($confirm)
    // `maxLength`: a holiday's name 80 characters, a label's 30.
    .onChange(of: holidayName) { _, typed in if typed.count > 80 { holidayName = String(typed.prefix(80)) } }
    .onChange(of: labelName) { _, typed in if typed.count > 30 { labelName = String(typed.prefix(30)) } }
  }

  // MARK: Holidays

  private var holidaysCard: some View {
    let admin = model.tasks.can.canEditHolidays
    let runs = TasksHolidays.upcomingRuns(model.tasks.holidays, today: today)
    let year = TasksHolidays.fixedYear(today: today)
    return Card {
      CardHeader(tt("holiday.title"), description: tt("holiday.description"))
      VStack(alignment: .leading, spacing: 12) {
        if runs.isEmpty {
          Text(tt("holiday.none")).font(.web(13)).foregroundStyle(palette.slate(500))
        }
        ForEach(runs) { run in
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
              Text(run.name).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
              Text(rangeText(run) + " · " + ttn("holiday.days", run.days))
                .font(.web(12))
                .foregroundStyle(palette.slate(500))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if admin {
              WebButton(icon: .trash2, label: tt("holiday.remove", ["name": run.name])) {
                Task { await removeHoliday(run) }
              }
              .disabled(holidayBusy)
            }
          }
        }
        if admin {
          Divider()
          Field(tt("holiday.name")) {
            TextInput(text: $holidayName, placeholder: tt("holiday.namePlaceholder"))
          }
          HStack(alignment: .top, spacing: 12) {
            Field(tt("holiday.from")) { DateField(value: $holidayFrom, required: true) }
            // `min={from}`: the last day can't come before the first.
            Field(tt("holiday.to")) { DateField(value: $holidayTo, min: holidayFrom.isEmpty ? nil : holidayFrom) }
          }
          FlowLayout(spacing: 8, lineSpacing: 8) {
            WebButton(tt("holiday.add"), icon: .plus, loading: holidayBusy) { Task { await addHoliday() } }
              // The first day is checked on Add: tapping it also takes a date still being typed.
              .disabled(holidayBusy || holidayName.trimmingCharacters(in: .whitespaces).isEmpty)
          }
          Text(tt("holiday.islamicNote")).font(.web(12)).foregroundStyle(palette.slate(500))
          WebButton(tt("holiday.addFixed", ["year": String(year)]), variant: .outline, size: .sm) {
            Task { await addFixed(year) }
          }
          .disabled(holidayBusy)
        } else {
          Text(tt("holiday.readOnly")).font(.web(12)).foregroundStyle(palette.slate(500))
        }
      }
      .padding(16)
    }
  }

  /// "Tue, 1 Dec 2026 – Thu, 3 Dec 2026": with the year, as the list reaches into next year.
  private func rangeText(_ run: TasksHolidayRun) -> String {
    let first = TasksWhen.calendarDay(run.from, weekday: true, year: true)
    guard run.to != run.from else { return first }
    return "\(first) – \(TasksWhen.calendarDay(run.to, weekday: true, year: true))"
  }

  // MARK: Labels

  private var labelsCard: some View {
    Card {
      CardHeader(tt("label.settingsTitle"), description: tt("label.settingsDescription"))
      VStack(alignment: .leading, spacing: 12) {
        if labels.isEmpty {
          Text(tt("label.emptySettings")).font(.web(13)).foregroundStyle(palette.slate(500))
        }
        ForEach(labels) { label in
          HStack(spacing: 10) {
            Circle().fill(TasksLabelColour.color(label.colour)).frame(width: 10, height: 10)
            Text(label.name).font(.web(14)).foregroundStyle(palette.slate(900))
            Spacer(minLength: 0)
            WebButton(icon: .pencil, label: tt("label.edit", ["name": label.name])) { editingLabel = label }
            WebButton(icon: .trash2, label: tt("label.delete", ["name": label.name])) { askDelete(label) }
              .disabled(labelBusy)
          }
        }
        Divider()
        Field(tt("label.newName")) {
          TextInput(text: $labelName, placeholder: tt("label.namePlaceholder"))
        }
        Field(tt("label.colour")) {
          TasksColourPicker(selection: $labelColour)
        }
        WebButton(tt("label.add"), icon: .plus, loading: labelBusy) { Task { await addLabel() } }
          .disabled(labelBusy || labelName.trimmingCharacters(in: .whitespaces).isEmpty)
      }
      .padding(16)
    }
  }

  // MARK: Templates

  private var templatesCard: some View {
    Card {
      CardHeader(tt("template.settingsTitle"), description: tt("template.settingsDescription"))
      VStack(alignment: .leading, spacing: 12) {
        if templates.isEmpty {
          Text(tt("template.none")).font(.web(13)).foregroundStyle(palette.slate(500))
        }
        ForEach(templates) { template in
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
              Text(template.name).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
              Text(
                ([ttn("template.steps", template.steps.count)]
                  + (template.dueInWorkingDays.map { [ttn("template.dueIn", $0)] } ?? []))
                  .joined(separator: " · ")
              )
              .font(.web(12))
              .foregroundStyle(palette.slate(500))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            WebButton(icon: .pencil, label: tt("template.edit", ["name": template.name])) { editingTemplate = template }
            WebButton(icon: .trash2, label: tt("template.delete", ["name": template.name])) { askDelete(template) }
          }
        }
      }
      .padding(16)
    }
  }

  // MARK: Reading and writing

  /// The labels, templates and holidays as they are now (the page is read fresh on each visit).
  private func load() async {
    guard let repo = model.tasks.repository else { return }
    async let labels = repo.labels()
    async let templates = repo.templates()
    if let fresh = try? await labels {
      self.labels = fresh
      model.tasks.labelsChanged(fresh)
    }
    self.templates = (try? await templates) ?? self.templates
    await model.tasks.reloadHolidays()
  }

  private func reloadHolidays() async {
    await model.tasks.reloadHolidays()
  }

  private func addHoliday() async {
    guard let repo = model.tasks.repository, !holidayBusy else { return }
    holidayBusy = true
    defer { holidayBusy = false }
    do {
      _ = try await repo.addHoliday(name: holidayName, from: holidayFrom, to: holidayTo)
      holidayName = ""
      holidayFrom = ""
      holidayTo = ""
      model.confirm(tt("holiday.added"))
      await reloadHolidays()
    } catch {
      model.show(error)
    }
  }

  private func removeHoliday(_ run: TasksHolidayRun) async {
    guard let repo = model.tasks.repository, !holidayBusy else { return }
    holidayBusy = true
    defer { holidayBusy = false }
    do {
      try await repo.removeHoliday(from: run.from, to: run.to)
      model.confirm(tt("holiday.removed"), haptic: .delete)
      await reloadHolidays()
    } catch {
      model.show(error)
    }
  }

  private func addFixed(_ year: Int) async {
    guard let repo = model.tasks.repository, !holidayBusy else { return }
    holidayBusy = true
    defer { holidayBusy = false }
    do {
      try await repo.addFixedHolidays(
        year: year, newYear: tt("holiday.newYear"), national: tt("holiday.national"),
        liberation: tt("holiday.liberation"))
      model.confirm(tt("holiday.added"))
      await reloadHolidays()
    } catch {
      model.show(error)
    }
  }

  private func addLabel() async {
    guard let repo = model.tasks.repository, !labelBusy else { return }
    labelBusy = true
    defer { labelBusy = false }
    do {
      let label = try await repo.addLabel(name: labelName, colour: labelColour)
      labels.append(label)
      labels.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
      model.tasks.labelsChanged(labels)
      labelName = ""
      model.confirm(tt("label.added"))
    } catch {
      model.show(error)
    }
  }

  /// nil once saved, else what went wrong (the sheet stays open with it).
  private func updateLabel(_ label: TasksLabel, name: String, colour: String) async -> String? {
    guard let repo = model.tasks.repository else { return nil }
    do {
      try await repo.updateLabel(label.id, name: name, colour: colour)
      await load()
      return nil
    } catch {
      return model.message(for: error)
    }
  }

  private func askDelete(_ label: TasksLabel) {
    confirm = AwConfirm(
      title: tt("label.deleteTitle"), description: tt("label.deleteBody", ["name": label.name]),
      confirmLabel: tt("common.delete"), cancelLabel: tt("common.cancel"), danger: true
    ) {
      Task {
        guard let repo = model.tasks.repository, !labelBusy else { return }
        labelBusy = true
        defer { labelBusy = false }
        do {
          try await repo.deleteLabel(label.id)
          labels.removeAll { $0.id == label.id }
          model.tasks.labelsChanged(labels)
          model.confirm(tt("label.removed", ["name": label.name]), haptic: .delete)
        } catch {
          model.show(error)
        }
      }
    }
  }

  /// nil once saved, else what went wrong (the sheet stays open with it).
  private func updateTemplate(_ template: TasksTemplate, name: String, days: Int?) async -> String? {
    guard let repo = model.tasks.repository else { return nil }
    do {
      try await repo.updateTemplate(template.id, name: name, dueInWorkingDays: days)
      await load()
      return nil
    } catch {
      return model.message(for: error)
    }
  }

  private func askDelete(_ template: TasksTemplate) {
    confirm = AwConfirm(
      title: tt("template.deleteTitle"), description: tt("template.deleteBody", ["name": template.name]),
      confirmLabel: tt("common.delete"), cancelLabel: tt("common.cancel"), danger: true
    ) {
      Task {
        guard let repo = model.tasks.repository else { return }
        do {
          try await repo.deleteTemplate(template.id)
          templates.removeAll { $0.id == template.id }
        } catch {
          model.show(error)
        }
      }
    }
  }
}

/// The six label colours, as dots to pick from.
struct TasksColourPicker: View {
  @Binding var selection: String
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 8) {
      ForEach(TasksLabel.colours, id: \.self) { colour in
        Button {
          Haptics.play(.selection)
          selection = colour
        } label: {
          Circle()
            .fill(TasksLabelColour.color(colour))
            .frame(width: 22, height: 22)
            .overlay(Circle().strokeBorder(palette.surface, lineWidth: selection == colour ? 3 : 0))
            .overlay(Circle().strokeBorder(selection == colour ? palette.slate(900) : .clear, lineWidth: 1.5))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(tt("label.colour.\(colour)")))
        .accessibilityAddTraits(selection == colour ? .isSelected : [])
      }
    }
  }
}

/// "Change {name}": a label's name and colour.
private struct TasksLabelSheet: View {
  let label: TasksLabel
  /// Saves; nil once saved, else what went wrong.
  let onSave: (String, String) async -> String?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var name = ""
  @State private var colour = "slate"
  @State private var problem: String?
  @State private var saving = false

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 16) {
        Field(tt("label.name")) { TextInput(text: $name, placeholder: tt("label.namePlaceholder")) }
          .onChange(of: name) { _, typed in if typed.count > 30 { name = String(typed.prefix(30)) } }
        Field(tt("label.colour")) { TasksColourPicker(selection: $colour) }
        if let problem { AwFormError(text: problem) }
        Spacer(minLength: 0)
      }
      .padding(20)
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(tt("label.edit", ["name": label.name]))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button(tt("common.cancel")) { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          // Kept open with the reason when it can't be saved (a name already used).
          Button(tt("common.save")) {
            Task {
              saving = true
              problem = await onSave(name, colour)
              saving = false
              if problem == nil { dismiss() }
            }
          }
          .disabled(saving)
        }
      }
    }
    .presentationDetents([.height(300)])
    .onAppear {
      name = label.name
      colour = label.colour
    }
  }
}

/// "Change {name}": a template's name and when its tasks fall due.
private struct TasksTemplateSheet: View {
  let template: TasksTemplate
  /// Saves; nil once saved, else what went wrong.
  let onSave: (String, Int?) async -> String?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var name = ""
  @State private var days = 0
  @State private var hasDue = false
  @State private var problem: String?
  @State private var saving = false

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 16) {
        Field(tt("template.name")) { TextInput(text: $name) }
        Toggle(isOn: $hasDue) {
          Text(tt("template.dueAfter")).font(.web(14, .medium)).foregroundStyle(palette.slate(800))
        }
        if hasDue {
          Stepper(value: $days, in: 0...365) {
            Text("\(days) \(tt("template.workingDays"))").font(.web(14, tabular: true))
          }
          .stepHaptic(days)
        }
        if let problem { AwFormError(text: problem) }
        Spacer(minLength: 0)
      }
      .padding(20)
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(tt("template.edit", ["name": template.name]))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button(tt("common.cancel")) { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(tt("common.save")) {
            Task {
              saving = true
              problem = await onSave(name, hasDue ? days : nil)
              saving = false
              if problem == nil { dismiss() }
            }
          }
          .disabled(saving)
        }
      }
    }
    .presentationDetents([.height(320)])
    .onAppear {
      name = template.name
      days = template.dueInWorkingDays ?? 0
      hasDue = template.dueInWorkingDays != nil
    }
  }
}
