import MahamKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// "Add documents" and "Add photos" on the employees page
// (src/features/people/bulk-documents-dialog.tsx): many files at once from
// the Files app, each matched to an employee by the number at the end of its
// name ("… 424.pdf" goes to employee 000424) or by their whole name; files
// that don't match can be given an employee by hand. Documents go to the
// personnel files (or the driving licences in the register, or as the copy
// of one paper each); photos become the employees' photos.

/// Which of the two.
enum PwBulkKind: String, Identifiable {
  case documents, photos
  var id: String { rawValue }
}

/// A file chosen, read from the Files app.
private struct PwPicked: Identifiable {
  let id = UUID()
  let name: String
  let type: String
  let data: Data
}

struct PwBulkFilesSheet: View {
  let kind: PwBulkKind
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var files: [PwPicked] = []
  /// An employee chosen by hand for a file, or "" to leave it out.
  @State private var chosen: [UUID: String] = [:]
  @State private var importing = false
  @State private var asLicence = false
  @State private var asCopy = ""
  @State private var progress: (done: Int, total: Int)?

  /// `EMPLOYEE_EXPIRY_FIELDS`, in the web's order.
  private static let copyTypes = [
    "civil_id", "passport", "residency", "work_permit", "employment_contract", "central_agency_card",
  ]

  private var photos: Bool { kind == .photos }
  private var employees: [JSONValue] { model.one.records(.employees) }
  private var licences: Bool { !photos && model.one.pePeopleSettings.drivingLicences && asLicence }
  private var copyOf: String { !photos && !licences ? asCopy : "" }

  private struct Entry: Identifiable {
    let file: PwPicked
    let match: PwDocumentMatch.Match
    let employeeId: String?
    /// attached, another_photo, or nil.
    let skip: String?
    var id: UUID { file.id }
  }

  private var entries: [Entry] {
    let keys = employees.map {
      PwDocumentMatch.Employee(id: $0.rid, number: $0.str("number"), name: $0.text("name"), nameAr: $0.text("nameAr"))
    }
    let matches = PwDocumentMatch.match(
      files.map { PwDocumentMatch.File(name: $0.name, size: $0.data.count, type: $0.type) }, employees: keys,
      photosOnly: photos)
    let attachments = model.one.records(.attachments)
    let documents = model.one.records(.complianceDocuments)
    var photoFor = Set<String>()
    return zip(files, matches).map { file, match in
      var employeeId: String?
      switch match {
      case .refused: employeeId = nil
      case .matched(let id, _): employeeId = chosen[file.id].map { $0.isEmpty ? nil : $0 } ?? id
      case .unmatched: employeeId = chosen[file.id].flatMap { $0.isEmpty ? nil : $0 }
      }
      var skip: String?
      if let id = employeeId {
        if photos {
          if photoFor.contains(id) { skip = "another_photo" }
          photoFor.insert(id)
        } else {
          // The same file already in their personnel file (or on the licence it would go on).
          let owner =
            licences
            ? PwBulkFiles.drivingLicenceToFileOn(documents.filter { $0.str("employeeId") == id }, employeeId: id)?.rid
            : id
          if let owner, attachments.contains(where: { $0.str("ownerId") == owner && $0.str("name") == file.name }) {
            skip = "attached"
          }
        }
      }
      return Entry(file: file, match: match, employeeId: employeeId, skip: skip)
    }
  }

  var body: some View {
    let entries = entries
    let ready = entries.filter { $0.employeeId != nil && $0.skip == nil }
    let matched = entries.filter { if case .matched = $0.match { return true } else { return false } }
    let unmatched = entries.filter { if case .unmatched = $0.match { return true } else { return false } }
    let refused = entries.filter { if case .refused = $0.match { return true } else { return false } }
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(
            photos
              ? t(
                "Choose many photos at once. Each goes to the employee whose number ends its name, like “424.jpg” for employee 000424, or whose name it is."
              )
              : t(
                "Choose many scans at once. Each goes to the employee whose number ends its name, like “Name 424.pdf” for employee 000424."
              )
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(600))
          .fixedSize(horizontal: false, vertical: true)
          chooser
          options
          if !entries.isEmpty {
            Text(
              [
                tp(matched.count, "{count} file matched", "{count} files matched"),
                unmatched.isEmpty ? "" : tp(unmatched.count, "{count} not matched", "{count} not matched"),
                refused.isEmpty ? "" : tp(refused.count, "{count} refused", "{count} refused"),
              ].filter { !$0.isEmpty }.joined(separator: " · ")
            )
            .font(.web(14))
            .foregroundStyle(palette.slate(600))
          }
          group(t("Matched"), matched)
          group(t("Not matched"), unmatched)
          group(t("Not added"), refused)
          if let progress {
            VStack(alignment: .leading, spacing: 6) {
              ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
              Text(t("{done} of {total}", ["done": String(progress.done), "total": String(progress.total)]))
                .font(.web(12))
                .foregroundStyle(palette.slate(500))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(photos ? t("Adding photos") : t("Adding documents")))
          }
        }
        .padding(16)
      }
      .background(palette.surface)
      .navigationTitle(photos ? t("Add photos") : t("Add documents"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(t("Cancel")) { dismiss() }.disabled(progress != nil)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(
            photos
              ? tp(ready.count, "Add {count} photo", "Add {count} photos")
              : tp(ready.count, "Add {count} file", "Add {count} files")
          ) { Task { await save(ready) } }
          .disabled(ready.isEmpty || progress != nil)
        }
      }
      .fileImporter(
        isPresented: $importing, allowedContentTypes: photos ? [.image] : [.pdf, .image], allowsMultipleSelection: true
      ) { result in
        if case .success(let urls) = result { add(urls) }
      }
    }
    .interactiveDismissDisabled(progress != nil)
  }

  private var chooser: some View {
    Button {
      Haptics.play(.tap)
      importing = true
    } label: {
      VStack(spacing: 6) {
        IconView(.fileUp, size: 20).foregroundStyle(palette.primary(600))
        Text(files.isEmpty ? t("Choose files") : t("Choose more files"))
          .font(.web(16, .medium))
          .foregroundStyle(palette.slate(900))
        Text(photos ? t("Only photos can be added.") : t("Only photos and PDF files can be added."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 24)
      .overlay(
        RoundedRectangle(cornerRadius: 12).strokeBorder(palette.slate(300), style: StrokeStyle(lineWidth: 2, dash: [6]))
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(progress != nil)
  }

  @ViewBuilder
  private var options: some View {
    if !photos && model.one.pePeopleSettings.drivingLicences {
      Switch(
        t("File as driving licence"),
        description: t(
          "Each scan goes to the employee’s driving licence in the register instead of their personnel file. Enter the expiry date on the licence afterwards."
        ), isOn: $asLicence
      )
      .disabled(progress != nil)
    }
    if !photos && !licences {
      Field(
        t("These files are each employee’s"),
        hint: t("Marks each scan as the copy of that paper, valid until its expiry date on the employee’s record."),
        optional: true
      ) {
        Select(
          selection: $asCopy,
          options: [SelectOption("", t("Nothing in particular"))]
            + Self.copyTypes.map { SelectOption($0, t(SwDocTypes.info($0).label)) })
      }
      .disabled(progress != nil)
    }
  }

  @ViewBuilder
  private func group(_ title: String, _ list: [Entry]) -> some View {
    if !list.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        Text(title).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
        ForEach(list) { entry in row(entry) }
      }
    }
  }

  private func row(_ entry: Entry) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        IconView(entry.file.type == "application/pdf" ? .fileText : .imagePlus, size: 16)
          .foregroundStyle(entry.file.type == "application/pdf" ? palette[.red(600)] : palette.slate(500))
        Text(entry.file.name).font(.web(14)).foregroundStyle(palette.slate(800)).lineLimit(1)
          .environment(\.layoutDirection, .leftToRight)
        Spacer(minLength: 0)
        WebButton(icon: .x, label: t("Remove {name}", ["name": entry.file.name]), variant: .ghost, size: .iconSmall) {
          files.removeAll { $0.id == entry.file.id }
          chosen[entry.file.id] = nil
        }
        .disabled(progress != nil)
      }
      switch entry.match {
      case .matched:
        Text(label(entry.employeeId)).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
      case .unmatched:
        Select(
          selection: Binding(get: { chosen[entry.file.id] ?? "" }, set: { chosen[entry.file.id] = $0 }),
          options: [SelectOption("", t("Choose an employee…"))] + sorted.map { SelectOption($0.rid, label($0.rid)) })
        .accessibilityLabel(Text(t("Employee for {name}", ["name": entry.file.name])))
      case .refused:
        EmptyView()
      }
      let note = reason(entry)
      if !note.isEmpty {
        Text(note).font(.web(12)).foregroundStyle(palette.slate(500))
      }
    }
    .padding(12)
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.slate(200), lineWidth: 1))
  }

  private var sorted: [JSONValue] {
    employees.sorted { $0.str("number").compare($1.str("number"), options: .numeric) == .orderedAscending }
  }

  private func label(_ id: String?) -> String {
    guard let id, let employee = employees.first(where: { $0.rid == id }) else { return "" }
    return [employee.str("number"), localName(employee)].filter { !$0.isEmpty }.joined(separator: " · ")
  }

  /// Why a file isn't matched or added, or what adding it does.
  private func reason(_ entry: Entry) -> String {
    switch entry.match {
    case .refused(let why):
      if why == "size" { return t("Larger than 10 MB, the most a file can be.") }
      return photos ? t("Only photos can be added.") : t("Only photos and PDF files can be added.")
    case .unmatched(let why, let number) where entry.employeeId == nil:
      if why == "none" { return t("No employee number or name in the file name.") }
      if why == "several" {
        return number.map { t("More than one employee has the number {number}.", ["number": $0]) }
          ?? t("More than one employee has this name.")
      }
      return t("No employee has the number {number}.", ["number": number ?? ""])
    default:
      if entry.skip == "attached" {
        return licences ? t("Already on their driving licence") : t("Already in their personnel file")
      }
      if entry.skip == "another_photo" { return t("Another photo is chosen for this employee") }
      let employee = entry.employeeId.flatMap { id in employees.first { $0.rid == id } }
      return photos && !(employee?.str("photoId") ?? "").isEmpty ? t("Replaces their current photo") : ""
    }
  }

  // MARK: Adding

  private func add(_ urls: [URL]) {
    var next = files
    for url in urls {
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      guard let data = try? Data(contentsOf: url) else { continue }
      let type = UTType(filenameExtension: url.pathExtension)
      let mime = type?.conforms(to: .pdf) == true ? "application/pdf" : type?.preferredMIMEType ?? ""
      let name = url.lastPathComponent
      if next.contains(where: { $0.name == name && $0.data.count == data.count }) { continue }
      next.append(PwPicked(name: name, type: mime, data: data))
    }
    files = next
  }

  private func save(_ ready: [Entry]) async {
    let one = model.one
    let licences = self.licences
    let copyOf = self.copyOf
    let cloud = one.cloud
    progress = (0, ready.count)
    var added = 0
    var failed: [String] = []
    var people = Set<String>()
    for entry in ready {
      guard let employeeId = entry.employeeId else { continue }
      do {
        let file = entry.file
        if photos {
          guard let image = UIImage(data: file.data), let dataUrl = PePhotoEditor.photo(image) else {
            throw WriteFailure("Something went wrong.")
          }
          try await one.write { ctx in
            try PwEmployees.setPhoto(ctx, employeeId: employeeId, name: file.name, dataUrl: dataUrl)
          }
        } else {
          let made: (dataUrl: String, type: String)?
          if file.type == "application/pdf" {
            made = AppReceipts.fromPDF(file.data)
          } else {
            made = UIImage(data: file.data).flatMap(AppReceipts.fromImage)
          }
          guard let made else { throw WriteFailure("Something went wrong.") }
          let swFile = SwFile(name: file.name, type: made.type, dataUrl: made.dataUrl)
          let employee = employees.first { $0.rid == employeeId }
          try await one.write { ctx in
            if licences {
              try PwBulkFiles.fileDrivingLicence(ctx, employeeId: employeeId, file: swFile, cloud: cloud)
            } else if !copyOf.isEmpty {
              let field = SwDocTypes.employeeExpiryFields[copyOf] ?? ""
              SwRenewals.addNewCopy(
                ctx, ownerId: employeeId, file: swFile,
                tag: SwCopyTag(docKey: SwDocTypes.employeeKey(employeeId, copyOf), validUntil: employee?.text(field)))
            } else {
              SwRenewals.addAttachment(ctx, ownerId: employeeId, file: swFile)
            }
          }
        }
        added += 1
        people.insert(employeeId)
      } catch {
        failed.append(entry.file.name)
      }
      progress = (added + failed.count, ready.count)
    }
    let count = added
    let employeesCount = people.count
    try? await one.write { ctx in
      if photos {
        PwBulkFiles.logEmployeePhotosAdded(ctx, photos: count)
      } else if licences {
        PwBulkFiles.logDrivingLicencesFiled(ctx, files: count, employees: employeesCount)
      } else {
        PwBulkFiles.logPersonnelFilesAdded(ctx, files: count, employees: employeesCount)
      }
    }
    progress = nil
    if added > 0 {
      model.confirm(
        photos
          ? tp(added, "{count} photo added", "{count} photos added")
          : licences
            ? tp(added, "{count} scan filed as a driving licence", "{count} scans filed as driving licences")
            : tp(added, "{count} file added to the personnel files", "{count} files added to the personnel files"))
    }
    if !failed.isEmpty {
      model.toast = Toast(
        kind: .error,
        message: tp(failed.count, "{count} file could not be read", "{count} files could not be read") + ": "
          + failed.joined(separator: ", "))
      // Keep the ones that failed, to try again or leave.
      let left = Set(failed)
      files = files.filter { left.contains($0.name) }
      return
    }
    dismiss()
  }
}
