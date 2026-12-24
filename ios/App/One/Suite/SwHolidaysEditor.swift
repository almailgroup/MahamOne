import MahamKit
import SwiftUI

// Public holidays (src/features/company/holidays-editor.tsx, holidays.ts):
// this year's and next year's, starting from the official estimates; any
// change keeps that year's list on the company (`holidays`).

enum SwHolidays {
  /// `officialHolidays(year)`.
  static func official(_ year: Int) -> [JSONValue] {
    Kuwait.kuwaitHolidays(year).map {
      .object(["date": .string($0.date), "name": .string($0.name.en), "nameAr": .string($0.name.ar)])
    }
  }

  private static func inYear(_ year: Int) -> (JSONValue) -> Bool {
    { ($0["date"]?.string ?? "").hasPrefix("\(year)-") }
  }

  /// `byDate`: by date, then by name (JavaScript's `localeCompare`).
  private static func byDate(_ a: JSONValue, _ b: JSONValue) -> Bool {
    let (x, y) = (a["date"]?.string ?? "", b["date"]?.string ?? "")
    if x != y { return x < y }
    return (a["name"]?.string ?? "").localizedCompare(b["name"]?.string ?? "") == .orderedAscending
  }

  /// The day of the week of a date ("Friday", "الجمعة").
  static func weekday(_ date: String, arabic: Bool) -> String {
    let parser = DateFormatter()
    parser.locale = Locale(identifier: "en_US_POSIX")
    parser.timeZone = TimeZone(identifier: "UTC")
    parser.dateFormat = "yyyy-MM-dd"
    guard let day = parser.date(from: date) else { return "" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: arabic ? "ar" : "en")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "EEEE"
    return formatter.string(from: day)
  }

  /// `hasOwnHolidays(company, year)`.
  static func hasOwn(_ holidays: [JSONValue], _ year: Int) -> Bool { holidays.contains(where: inYear(year)) }

  /// `companyHolidays(company, year)`: its own list when it changed it, else the estimates.
  static func list(_ holidays: [JSONValue], _ year: Int) -> [JSONValue] {
    let own = holidays.filter(inYear(year))
    return (own.isEmpty ? official(year) : own).sorted(by: byDate)
  }

  /// `replaceYear(holidays, year, list)`: nil when nothing is kept (the estimates).
  static func replaceYear(_ holidays: [JSONValue], _ year: Int, _ list: [JSONValue]) -> [JSONValue]? {
    let next = (holidays.filter { !inYear(year)($0) } + list.filter(inYear(year))).sorted(by: byDate)
    return next.isEmpty ? nil : next
  }
}

struct SwHolidaysEditor: View {
  @Binding var draft: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var year = Int(ISODates.today().prefix(4)) ?? 2026
  @State private var editing: SwHolidayEditing?
  @State private var confirm: AwConfirm?

  private var thisYear: Int { Int(ISODates.today().prefix(4)) ?? 2026 }
  private var holidays: [JSONValue] { draft["holidays"]?.array ?? [] }

  var body: some View {
    let list = SwHolidays.list(holidays, year)
    let changed = SwHolidays.hasOwn(holidays, year)
    let arabic = LanguageStore.shared.isArabic
    VStack(alignment: .leading, spacing: 12) {
      Segmented(
        selection: Binding(get: { String(year) }, set: { year = Int($0) ?? year }),
        options: [thisYear, thisYear + 1].map { SegmentOption(String($0), String($0)) }, small: true)
      FlowLayout(spacing: 8, lineSpacing: 8) {
        if changed {
          WebButton(t("Reset to official estimates"), icon: .rotateCcw, variant: .ghost, size: .sm) { askReset() }
        }
        WebButton(t("Add holiday"), icon: .plus, variant: .outline, size: .sm) {
          editing = SwHolidayEditing(index: nil, date: "\(year)-01-01", name: "", nameAr: "")
        }
      }
      FlowLayout(spacing: 8, lineSpacing: 4) {
        Badge(changed ? t("Changed by you") : t("Official estimate"), tone: changed ? .blue : .gray)
        Text(t("Islamic holidays can move by a day after the moon sighting."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
      }
      if list.isEmpty {
        Text(t("No public holidays for {year}.", ["year": String(year)]))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .frame(maxWidth: .infinity)
          .padding(.vertical, 20)
          .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(300), style: StrokeStyle(lineWidth: 1, dash: [4])))
      } else {
        VStack(spacing: 0) {
          ForEach(Array(list.enumerated()), id: \.offset) { index, holiday in
            if index > 0 { Divider().overlay(palette.slate(100)) }
            row(holiday, index: index, list: list, arabic: arabic)
          }
        }
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(200), lineWidth: 1))
      }
    }
    .sheet(item: $editing) { item in
      Group {
        SwHolidaySheet(editing: item, year: year) { holiday in
          var next = list
          if let index = item.index, index < next.count { next[index] = holiday } else { next.append(holiday) }
          setList(next)
          editing = nil
        } onClose: {
          editing = nil
        }
        .presentationDetents([.medium, .large])
      }
      .ownPage()
    }
    .awConfirm($confirm)
  }

  private func row(_ holiday: JSONValue, index: Int, list: [JSONValue], arabic: Bool) -> some View {
    let date = holiday.str("date")
    let name = arabic ? (holiday.text("nameAr") ?? holiday.str("name")) : (holiday.text("name") ?? holiday.str("nameAr"))
    let weekday = SwHolidays.weekday(date, arabic: arabic)
    return HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        Text(name).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
        Text(
          [model.one.format.date(date), weekday, Kuwait.formatHijri(date, arabic ? .ar : .en)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        )
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
      }
      Spacer(minLength: 0)
      WebButton(icon: .pencil, label: t("Edit {name}", ["name": name])) {
        editing = SwHolidayEditing(
          index: index, date: date, name: holiday.str("name"), nameAr: holiday.str("nameAr"))
      }
      // A year with no holidays at all would fall back to the estimates.
      WebButton(icon: .trash2, label: t("Remove {name}", ["name": name])) {
        setList(list.enumerated().filter { $0.offset != index }.map(\.element))
      }
      .disabled(list.count == 1)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
  }

  private func setList(_ next: [JSONValue]) {
    draft.set("holidays", SwHolidays.replaceYear(holidays, year, next).map(JSONValue.array))
  }

  private func askReset() {
    let shown = year
    confirm = AwConfirm(
      title: t("Use the official estimates for {year}?", ["year": String(shown)]),
      description: t("Your changes to the holidays of {year} are removed.", ["year": String(shown)]),
      confirmLabel: t("Reset")
    ) {
      draft.set("holidays", SwHolidays.replaceYear(holidays, shown, []).map(JSONValue.array))
    }
  }
}

/// A holiday being added (`index` nil) or changed.
struct SwHolidayEditing: Identifiable {
  let index: Int?
  var date: String
  var name: String
  var nameAr: String
  var id: String { "\(index.map(String.init) ?? "new")-\(date)" }
}

/// `HolidayDialog`: its date in the year, and its names.
private struct SwHolidaySheet: View {
  let editing: SwHolidayEditing
  let year: Int
  let onSave: (JSONValue) -> Void
  let onClose: () -> Void
  @State private var date = ""
  @State private var name = ""
  @State private var nameAr = ""
  @State private var submitted = false
  @State private var loaded = false

  private var dateProblem: String? {
    if !ISODates.isISODate(date) { return t("Enter a date.") }
    if !date.hasPrefix("\(year)-") { return t("Choose a date in {year}.", ["year": String(year)]) }
    return nil
  }

  private var nameMissing: Bool {
    name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && nameAr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Field(t("Date"), error: submitted ? dateProblem : nil) { DateField(value: $date, required: true) }
          Field(t("Name in English"), error: submitted && nameMissing ? t("Enter a name.") : nil) {
            TextInput(text: $name).environment(\.layoutDirection, .leftToRight)
          }
          Field(t("Name in Arabic")) {
            TextInput(text: $nameAr).environment(\.layoutDirection, .rightToLeft)
          }
          HStack(spacing: 8) {
            Spacer(minLength: 0)
            WebButton(t("Cancel"), variant: .outline) { onClose() }
            WebButton(t("Save")) { save() }
          }
        }
        .padding(20)
      }
      .navigationTitle(editing.index == nil ? t("Add a holiday") : t("Edit holiday"))
      .navigationBarTitleDisplayMode(.inline)
    }
    .onAppear {
      guard !loaded else { return }
      loaded = true
      date = editing.date
      name = editing.name
      nameAr = editing.nameAr
    }
  }

  private func save() {
    submitted = true
    guard dateProblem == nil, !nameMissing else { return }
    let english = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let arabic = nameAr.trimmingCharacters(in: .whitespacesAndNewlines)
    onSave(
      .object([
        "date": .string(date), "name": .string(english.isEmpty ? arabic : english),
        "nameAr": .string(arabic.isEmpty ? english : arabic),
      ]))
  }
}
