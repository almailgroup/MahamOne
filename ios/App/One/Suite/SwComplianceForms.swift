import MahamKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// The register's forms, saved natively (src/features/renewals): a
// document added, edited, archived, deleted or made confidential
// (`DocumentDialog`), a paper renewed with its fee and new copy
// (`RenewDialog`), and a vehicle (`VehicleDialog`). Each saves through the ports of the web's
// writes (MahamKit/Write/Suite), only once the kinds it changes can be
// saved from this iPhone (`OneWritable`).

// MARK: Who may use them

@MainActor
enum SwComplianceGate {
  /// Adding and editing register documents.
  static var documents: Bool { SwAccess.can(.complianceDocuments, .activities) }
  /// Making one confidential: its renewals, files and fees go with it.
  static var confidential: Bool { documents && SwAccess.can(.renewals, .attachments, .expenses) }
  /// Taking a file off a record.
  static var files: Bool { SwAccess.can(.attachments) }
  /// Renewing a stored document; an employee's own paper changes the employee.
  static func renews(_ entry: SuEntry) -> Bool {
    let owner: Bool = entry.recordId != nil ? SwAccess.can(.complianceDocuments) : SwAccess.can(.employees)
    return owner && SwAccess.can(.renewals, .activities)
  }
  /// Recording the renewal's fee as an expense (and its account when the company has none).
  static var fees: Bool { SwAccess.can(.expenses, .accounts, .companies) }
  /// Marking statutory deadlines done.
  static var marks: Bool { SwAccess.can(.complianceMarks, .activities) }
  /// The company's vehicles.
  static var vehicles: Bool { SwAccess.can(.vehicles, .complianceDocuments, .activities) }
}

// MARK: A register document

/// A register document being added or edited (`DocumentDialog`'s state).
struct SwDocDraft: Identifiable {
  var doc: JSONValue
  /// The reminders as typed ("60, 30, 7"); empty uses the company's.
  var daysText: String
  let isNew: Bool
  /// The document as it was opened.
  let original: JSONValue
  /// A new cost sheet starts confidential, until the switch is changed by hand.
  var confidentialTouched: Bool
  /// Files taken off its form, removed once it is saved.
  var removedFiles: [String] = []
  /// Files added on its form, kept with it once it is saved (`useDraftAttachments`).
  var addedFiles: [SwPendingFile] = []
  var id: String { doc.rid }

  init(_ doc: JSONValue, isNew: Bool) {
    self.doc = doc
    original = doc
    self.isNew = isNew
    let days = (doc["reminderDays"]?.array ?? []).compactMap(\.double)
    daysText = days.map { Money.jsString($0) }.joined(separator: ", ")
    confidentialTouched = !isNew
  }

  /// A new document of the company (`createComplianceDocument`).
  static func new(companyId: String, _ overrides: [String: JSONValue] = [:]) -> SwDocDraft {
    SwDocDraft(SwCompliance.newDocument(companyId: companyId, overrides), isNew: true)
  }

  /// What is saved: the reminders read from the text (`parseDays`).
  var input: JSONValue {
    var fields = doc.object ?? [:]
    if let days = SwReminders.parse(daysText) {
      fields["reminderDays"] = .array(days.map { JSONValue.number($0) })
    } else {
      fields["reminderDays"] = .null
    }
    return .object(fields)
  }

  var becomesConfidential: Bool {
    !isNew && original["confidential"] != .bool(true) && doc["confidential"] == .bool(true)
  }

  /// The app whose limit the form follows (`record_app`), by the document as
  /// it was opened: an employee's paper is Maham People's, the rest the
  /// register's. An employee chosen in the form doesn't lock it, as on the
  /// web: the form stays as it is, and the save is refused with the web's
  /// words for a member the owner limited in People (`OutboxRules.byRole`).
  var app: SuiteAppID {
    original.str("employeeId").isEmpty ? .compliance : .people
  }
}

extension View {
  /// The document form, open while `draft` is set.
  func swDocumentDialog(_ draft: Binding<SwDocDraft?>, model: AppModel) -> some View {
    modifier(SwDocumentDialog(draft: draft, model: model))
  }
}

private enum SwDocConfirm {
  case confidential, delete
}

private struct SwDocumentDialog: ViewModifier {
  @Binding var draft: SwDocDraft?
  let model: AppModel
  @State private var saving = false
  @State private var confirming: SwDocConfirm?

  func body(content: Content) -> some View {
    content.webDialog(
      isPresented: open, title: title,
      description: t("Licences, contracts, vehicle papers and other documents that expire.")
    ) {
      if let binding = Binding($draft) {
        SwDocumentFields(draft: binding, model: model, register: SuRegister(model.one))
          .webDialog(isPresented: confirmOpen, title: confirmTitle, description: confirmText) {
            EmptyView()
          } footer: {
            SwConfirmFooter(
              label: confirming == .delete ? t("Delete") : t("Make confidential"), danger: confirming == .delete,
              onCancel: { confirming = nil }, onConfirm: confirmed)
          }
      }
    } footer: {
      footer
    }
  }

  private var open: Binding<Bool> {
    Binding(get: { draft != nil }, set: { if !$0 { draft = nil } })
  }

  private var confirmOpen: Binding<Bool> {
    Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } })
  }

  private var title: String {
    draft?.isNew == false ? t("Edit document") : t("Add document")
  }

  private var confirmTitle: String {
    confirming == .delete ? t("Delete this document?") : t("Make this document confidential?")
  }

  private var confirmText: String {
    confirming == .delete
      ? t("Its files are deleted too. This cannot be undone.")
      : t(
        "Staff and viewers stop seeing it, its files, renewals and activity: their copies are removed from their devices. This can’t be undone."
      )
  }

  @ViewBuilder
  private var footer: some View {
    let editor = SwAccess(model, app: draft?.app ?? .compliance).edits
    if let current = draft, !current.isNew, editor {
      // While Save works (its files can take a while to download), nothing else may change the
      // paper under it: it would be undone, or a deleted paper written again.
      WebButton(
        current.original.flag("archived") ? t("Restore") : t("Archive"),
        icon: current.original.flag("archived") ? .archiveRestore : .archive, variant: .ghost
      ) { archive(current) }
      .disabled(saving)
      WebButton(t("Delete"), icon: .trash2, variant: .ghost) { confirming = .delete }
        .disabled(saving)
    }
    WebButton(t("Cancel"), variant: .outline) { draft = nil }
      .disabled(saving)
    if editor {
      WebButton(draft?.isNew == true ? t("Add document") : t("Save"), loading: saving) { save() }
    }
  }

  private func confirmed() {
    let kind = confirming
    confirming = nil
    guard let current = draft else { return }
    if kind == .delete {
      remove(current)
    } else {
      Task { await commit(current, confidential: true) }
    }
  }

  private func save() {
    guard let current = draft else { return }
    if current.becomesConfidential {
      confirming = .confidential
      return
    }
    Task { await commit(current, confidential: false) }
  }

  private func commit(_ current: SwDocDraft, confidential: Bool) async {
    saving = true
    let input = current.input
    let words = SwSave.words
    let removed = current.removedFiles
    let added = current.addedFiles.map(\.file)
    // Its files and its renewals' are saved again with it: those still in
    // the cloud are downloaded first (not the ones taken off the list), as
    // the website's form does; Save spins meanwhile.
    var fetched: [String: SwCompliance.FetchedFile] = [:]
    if confidential {
      do {
        fetched = try await SwConfidentialFiles.fetch(model, documentId: current.original.rid, removedFiles: removed)
      } catch {
        model.toast = Toast(kind: .error, message: SwConfidentialFiles.message(error))
        saving = false
        return
      }
    }
    let cloud = model.one.cloud
    var saved: JSONValue?
    let ok = await SwSave.run(model) { ctx in
      let result: JSONValue
      if confidential {
        // Gone meanwhile (deleted here or on another device during the download): never
        // written again from the form.
        if !current.isNew, ctx.get("complianceDocuments", current.original.rid) == nil {
          throw WriteFailure("This document could not be found.")
        }
        result = try SwCompliance.makeConfidential(
          ctx, input, cloud: cloud, removedFiles: removed, fetched: fetched, words: words)
      } else {
        result = try SwCompliance.saveDocument(ctx, input, cloud: cloud, words: words)
      }
      // `files.commit`: the files added go with the document as saved.
      let ownerId = result["id"]?.string ?? input.rid
      for file in added { _ = SwRenewals.addAttachment(ctx, ownerId: ownerId, file: file) }
      // The files taken off the list go once the document is saved.
      for id in removed where ctx.get("attachments", id) != nil {
        SwRenewals.removeAttachment(ctx, id: id)
      }
      saved = result
    }
    saving = false
    guard ok else { return }
    // The website's toast: what was done, and the document's title under it.
    let done = current.isNew ? t("Document added") : t("Document saved")
    model.confirm("\(done)\n\(SuCompliance.title(saved ?? input))")
    // A form opened meanwhile (the download can take a while) stays open.
    if draft?.id == current.id { draft = nil }
  }

  private func archive(_ current: SwDocDraft) {
    let archived = !current.original.flag("archived")
    let id = current.original.rid
    Task {
      let ok = await SwSave.run(model, done: archived ? t("Document archived") : t("Document restored")) { ctx in
        SwCompliance.setArchived(ctx, id: id, archived: archived)
      }
      if ok { draft = nil }
    }
  }

  private func remove(_ current: SwDocDraft) {
    let id = current.original.rid
    Task {
      let ok = await SwSave.run(model, done: t("Document deleted")) { ctx in
        try SwCompliance.deleteDocument(ctx, id: id)
      }
      if ok { draft = nil }
    }
  }
}

/// The files a document takes with it when it becomes confidential: saved
/// again under new ids, they go up as private copies, so their content must
/// be here. Those still only in the cloud are downloaded first, as the
/// website's form does (`attachmentContent`), and handed to the save
/// (`SwCompliance.makeConfidential`), which still refuses any it lacks.
@MainActor
enum SwConfidentialFiles {
  static func fetch(
    _ model: AppModel, documentId: String, removedFiles: [String]
  ) async throws -> [String: SwCompliance.FetchedFile] {
    let missing =
      model.one.peek { ctx in SwCompliance.filesToFetch(ctx, documentId: documentId, removedFiles: removedFiles) }
      ?? []
    var fetched: [String: SwCompliance.FetchedFile] = [:]
    for file in missing {
      let content = try await model.one.fileContent(file)
      let hash = file["contentHash"]?.string
      // Content that isn't the file's own (it changed in the cloud since
      // this iPhone last synced) is refused, as a backup refuses it
      // (`downloadForBackup`): nothing is copied under the wrong file.
      if let hash, !hash.isEmpty, CloudFiles.contentHash(content.data) != hash {
        throw WriteFailure("This file is not available.")
      }
      fetched[file.rid] = SwCompliance.FetchedFile(
        dataUrl: CloudFiles.dataURL(content.data, type: content.type), contentHash: hash)
    }
    return fetched
  }

  /// The website's words when a file can't be downloaded: the cloud's
  /// error as it names it (`cloudError`), or the file's own refusal.
  static func message(_ error: Error) -> String {
    if let cloud = error as? CloudError { return t(SyncProblems.errorMessage(cloud.code)) }
    return SwSave.message(error)
  }
}

/// The document's fields, as the web's form asks them.
private struct SwDocumentFields: View {
  @Binding var draft: SwDocDraft
  let model: AppModel
  let register: SuRegister
  /// `PurposeDialog`: a new purpose's English and Arabic names.
  @State private var newPurpose: SwNewPurpose?
  /// A vehicle added from the form (`New vehicle`), linked once saved.
  @State private var newVehicle: SwVehicleDraft?
  @State private var addingPurpose = false

  private var doc: JSONValue { draft.doc }
  private var extras: Bool { register.extras }
  private var cloudReady: Bool { model.one.cloud?.has("tables_v16") ?? true }
  /// Sees employees, for the list to choose one from: the role, and the
  /// owner didn't close Maham People to them (`OwnerLimits.opensPeople`).
  private var seesPeople: Bool { OwnerLimits.opensPeople(model) }
  /// Chooses whether a document is confidential (`!peopleHidden`): the role
  /// alone, as on the web, whatever the owner's limit on Maham People
  /// (`Roles.choosesConfidential`), never `seesPeople`. A customer's cost
  /// sheet starts confidential by it (`setType`): without the switch, the
  /// sheet of a member the owner closed People to would be stored open and
  /// go to staff and viewers with its files.
  private var choosesConfidential: Bool { Roles.choosesConfidential(model.business.company?.role) }
  private var readOnly: Bool { !SwAccess(model, app: draft.app).edits }
  private var record: Binding<JSONValue> { $draft.doc }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Field(t("Belongs to")) {
        Segmented(selection: ownerBinding, options: owners)
      }
      ownerFields
      Field(t("Document type"), hint: costSheetsWait ? costSheetHint : nil) {
        Select(selection: typeBinding, options: types.map { SelectOption($0, t(SwDocTypes.info($0).label)) })
      }
      Field(t("Title"), optional: !SwDocTypes.needsTitle(doc.str("type"))) {
        TextInput(
          text: SwBind.text(record, ["title"]),
          placeholder: SwDocTypes.needsTitle(doc.str("type")) ? "" : t(SwDocTypes.info(doc.str("type")).label))
      }
      if extras { purposeField }
      Field(t("Document number"), optional: true) { TextInput(text: SwBind.text(record, ["number"])) }
      if showsLicenceClass {
        Field(t("Licence class"), hint: t("As written on the licence."), optional: true) {
          TextInput(text: SwBind.text(record, ["licenceClass"]))
        }
      }
      Field(t("Issued by"), optional: true) {
        TextInput(text: SwBind.text(record, ["issuer"]), placeholder: t("e.g. Ministry of Commerce and Industry"))
      }
      Field(t("Issue date"), optional: true) { DateField(value: SwBind.optional(record, ["issueDate"])) }
      Field(t("Expiry date")) { DateField(value: SwBind.optional(record, ["expiryDate"])) }
      Field(t("Renewal cost"), hint: t("What the next renewal is expected to cost."), optional: true) {
        SwNumberField(value: costBinding)
      }
      Field(t("Reminders (days before expiry)"), hint: t("Leave empty to use the company setting."), optional: true) {
        TextInput(text: $draft.daysText, placeholder: reminderPlaceholder, keyboard: .numbersAndPunctuation)
      }
      Field(t("Notes"), optional: true) { SwTextArea(text: SwBind.text(record, ["notes"]), lines: 2) }
      if showsConfidential { confidentialSwitch }
      SwFileRows(
        ownerId: doc.rid, removed: $draft.removedFiles, added: $draft.addedFiles, model: model, editable: !readOnly)
    }
    .disabled(readOnly)
  }

  // MARK: Who it belongs to

  private var owners: [SegmentOption<String>] {
    ["company", "employee", "vehicle", "other"].map { SegmentOption($0, t(SwDocTypes.ownerLabel($0))) }
  }

  private var ownerBinding: Binding<String> {
    Binding(get: { doc.str("ownerType") }, set: { setOwner($0) })
  }

  @ViewBuilder
  private var ownerFields: some View {
    switch doc.str("ownerType") {
    case "employee":
      Field(t("Employee"), hint: t("Civil ID, passport, residency and work permit are kept on the employee’s page.")) {
        Combobox(
          selection: SwBind.choice(record, ["employeeId"]), options: employeeOptions,
          placeholder: t("Choose an employee…"), searchPlaceholder: t("Search employees…"), emptyText: t("No matches"))
      }
    case "vehicle":
      if extras {
        Field(
          t("Vehicle"),
          hint: cloudReady ? nil : t("The cloud needs the latest database script before vehicles can be added.")
        ) {
          Combobox(
            selection: vehicleBinding, options: [ComboOption(value: "", label: t("Not in the list"))] + vehicleOptions,
            placeholder: t("Choose a vehicle…"), searchPlaceholder: t("Search vehicles…"), emptyText: t("No matches"),
            createLabel: addsVehicles ? t("New vehicle") : nil,
            onCreate: addsVehicles ? { plate in addVehicle(plate) } : nil)
        }
        .swVehicleDialog($newVehicle, model: model) { vehicle in
          var fields = draft.doc.object ?? [:]
          fields["vehicleId"] = .string(vehicle.rid)
          fields["ownerName"] = .string(vehicle.str("plate"))
          draft.doc = .object(fields)
        }
        if doc.text("vehicleId") == nil { ownerInput(t("Plate number or model"), optional: false) }
      } else {
        Field(t("Vehicle")) {
          TextInput(text: SwBind.text(record, ["ownerName"]), placeholder: t("Plate number or model"))
        }
      }
    case "other":
      if extras {
        Field(t("Customer"), optional: !SwDocTypes.customerTypes.contains(doc.str("type"))) {
          Combobox(
            selection: customerBinding, options: [ComboOption(value: "", label: t("No customer"))] + customerOptions,
            placeholder: t("Choose a customer…"), searchPlaceholder: t("Search customers…"), emptyText: t("No matches"))
        }
      }
      if doc.text("clientId") == nil { ownerInput(t("Owner"), optional: true) }
    default:
      EmptyView()
    }
  }

  private func ownerInput(_ label: String, optional: Bool) -> some View {
    Field(label, optional: optional) {
      TextInput(text: SwBind.text(record, ["ownerName"]), placeholder: optional ? "" : t("Plate number or model"))
    }
  }

  /// The employees to choose from: none for someone who doesn't see them
  /// (staff and viewers hold none; a member the owner closed People to does).
  private var employeeOptions: [ComboOption] {
    guard seesPeople else { return [] }
    let chosen = doc.str("employeeId")
    let list = register.employees.filter { $0.str("status") != "left" || $0.rid == chosen }
    return list.sorted { localName($0).localizedCompare(localName($1)) == .orderedAscending }.map { employee in
      ComboOption(
        value: employee.rid, label: localName(employee), detail: employee.str("number"),
        keywords: "\(employee.str("name")) \(employee.str("nameAr")) \(employee.str("civilId"))")
    }
  }

  private var vehicleOptions: [ComboOption] {
    let chosen = doc.str("vehicleId")
    let list = register.vehicles.filter { !$0.flag("archived") || $0.rid == chosen }
    return list.sorted { $0.str("plate").localizedCompare($1.str("plate")) == .orderedAscending }.map { vehicle in
      let about = suJoin([vehicle.str("make"), vehicle.str("model")], " ")
      return ComboOption(
        value: vehicle.rid, label: vehicle.str("plate"), detail: about.isEmpty ? nil : about,
        keywords: vehicle.str("chassisNumber"))
    }
  }

  /// `cloudReady && !readOnly`: vehicles can be added from here.
  private var addsVehicles: Bool { !readOnly && SwVehicleActions.editable(model) }

  private func addVehicle(_ plate: String) {
    guard let companyId = register.company?.rid else { return }
    newVehicle = SwVehicleDraft(SwVehicles.newVehicle(companyId: companyId, ["plate": .string(plate)]), isNew: true)
  }

  private var vehicleBinding: Binding<String?> {
    Binding(
      get: { doc.text("vehicleId") ?? "" },
      set: { value in
        let id = value ?? ""
        var fields = draft.doc.object ?? [:]
        fields["vehicleId"] = id.isEmpty ? .null : .string(id)
        if let vehicle = register.vehicle(id) { fields["ownerName"] = .string(vehicle.str("plate")) }
        draft.doc = .object(fields)
      })
  }

  private var customerOptions: [ComboOption] {
    let chosen = doc.str("clientId")
    let clients = model.one.records(.clients).filter { client in
      (client["isCustomer"] != .bool(false) && !client.flag("archived")) || client.rid == chosen
    }
    return clients.sorted { localName($0).localizedCompare(localName($1)) == .orderedAscending }.map { client in
      ComboOption(
        value: client.rid, label: localName(client), detail: client.str("number"),
        keywords: "\(client.str("name")) \(client.str("nameAr"))")
    }
  }

  private var customerBinding: Binding<String?> {
    Binding(
      get: { doc.text("clientId") ?? "" },
      set: { value in
        let id = value ?? ""
        var fields = draft.doc.object ?? [:]
        fields["clientId"] = id.isEmpty ? .null : .string(id)
        if let client = model.one.record(.clients, id) { fields["ownerName"] = .string(client.str("name")) }
        draft.doc = .object(fields)
      })
  }

  // MARK: The type

  /// The types offered: the owner's, a cost sheet only where it can be kept
  /// confidential, and the document's own type whatever is offered now.
  private func offered(_ owner: String) -> [String] {
    SwDocTypes.registerTypes(for: owner, extras: extras).filter { cloudReady || $0 != "customer_cost" }
  }

  private var types: [String] {
    let list = offered(doc.str("ownerType"))
    let type = doc.str("type")
    return list.contains(type) || !SwDocTypes.isKnown(type) ? list : list + [type]
  }

  private var costSheetsWait: Bool { extras && !cloudReady && doc.str("ownerType") == "other" }

  private var costSheetHint: String {
    t("Customer cost sheets can be added once the owner of the company runs the latest database script.")
  }

  private var typeBinding: Binding<String> {
    Binding(get: { doc.str("type") }, set: { setType($0) })
  }

  private func setType(_ type: String, owner: String? = nil) {
    var fields = draft.doc.object ?? [:]
    if let owner { fields["ownerType"] = .string(owner) }
    let auto = !draft.confidentialTouched && showsConfidential && !confidentialLocked
    fields["type"] = .string(type)
    if auto { fields["confidential"] = .bool(type == "customer_cost") }
    draft.doc = .object(fields)
  }

  private func setOwner(_ owner: String) {
    let allowed = offered(owner)
    let type = doc.str("type")
    setType(allowed.contains(type) ? type : (allowed.first ?? "other"), owner: owner)
  }

  // MARK: The rest

  private var purposeField: some View {
    let chosen = doc.str("purposeId")
    let purposes = (model.one.company?.list("documentPurposes") ?? [])
      .filter { !$0.flag("archived") || $0.rid == chosen }
      .map { ComboOption(value: $0.rid, label: localName($0), keywords: "\($0.str("name")) \($0.str("nameAr"))") }
    return Field(t("Purpose"), optional: true) {
      Combobox(
        selection: SwBind.choice(record, ["purposeId"]),
        options: [ComboOption(value: "", label: t("No purpose"))] + purposes, placeholder: t("Choose a purpose…"),
        searchPlaceholder: t("Search purposes…"), emptyText: t("No matches"),
        createLabel: readOnly ? nil : t("Add purpose"), onCreate: readOnly ? nil : { addPurpose($0) })
    }
    .webDialog(
      isPresented: Binding(get: { newPurpose != nil }, set: { if !$0 { newPurpose = nil } }), title: t("Add purpose"),
      description: t("What documents are for, such as a tender, a site or a bank facility.")
    ) {
      purposeDialogFields
    } footer: {
      WebButton(t("Cancel"), variant: .outline) { newPurpose = nil }
      WebButton(t("Add purpose"), loading: addingPurpose) {
        if let purpose = newPurpose { savePurpose(purpose) }
      }
    }
  }

  /// A purpose typed in the box opens `PurposeDialog` with what was typed:
  /// Arabic text as its Arabic name, else as its English one.
  private func addPurpose(_ typed: String) {
    let arabic = typed.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
    newPurpose = SwNewPurpose(name: arabic ? "" : typed, nameAr: arabic ? typed : "")
  }

  private func savePurpose(_ purpose: SwNewPurpose) {
    let name = purpose.name.trimmingCharacters(in: .whitespacesAndNewlines)
    let nameAr = purpose.nameAr.trimmingCharacters(in: .whitespacesAndNewlines)
    addingPurpose = true
    Task {
      var added: String?
      let ok = await SwSave.run(model) { ctx in
        added = try SwCompliance.addPurpose(ctx, name: name, nameAr: nameAr)["id"]?.string
      }
      addingPurpose = false
      if let added { draft.doc = SwBind.set(draft.doc, ["purposeId"], .string(added)) }
      if ok { newPurpose = nil }
    }
  }

  /// The dialog's two names.
  @ViewBuilder private var purposeDialogFields: some View {
    if newPurpose != nil {
      VStack(alignment: .leading, spacing: 12) {
        Field(t("Name (English)")) {
          TextInput(text: Binding(get: { newPurpose?.name ?? "" }, set: { newPurpose?.name = $0 }))
        }
        Field(t("Name (Arabic)"), optional: true) {
          TextInput(text: Binding(get: { newPurpose?.nameAr ?? "" }, set: { newPurpose?.nameAr = $0 }))
            .environment(\.layoutDirection, .rightToLeft)
        }
      }
    }
  }

  private var showsLicenceClass: Bool {
    let checks = register.drivingLicences
    return doc.str("type") == "driving_licence" && (checks || draft.original.text("licenceClass") != nil)
  }

  private var costBinding: Binding<Double> {
    Binding(
      get: { doc["renewalCost"]?.double ?? 0 },
      set: { draft.doc = SwBind.set(draft.doc, ["renewalCost"], .number($0)) })
  }

  /// The reminders the type uses now (`reminderDaysFor`), as the placeholder.
  private var reminderPlaceholder: String {
    let type = doc.str("type")
    let days = register.reminderDaysByType[type] ?? register.reminderDays
    return days.map(String.init).joined(separator: ", ")
  }

  private var showsConfidential: Bool {
    doc.str("ownerType") != "employee"
      && ((extras && choosesConfidential) || draft.original["confidential"] == .bool(true))
      && SwComplianceGate.confidential
  }

  private var confidentialLocked: Bool {
    readOnly || draft.original["confidential"] == .bool(true) || !cloudReady
  }

  private var confidentialSwitch: some View {
    let description: String
    if draft.original["confidential"] == .bool(true) {
      description = t("A confidential document stays confidential.")
    } else if !cloudReady {
      description = t("The cloud needs the latest database script first. Ask the owner of the company to run it.")
    } else {
      description = t("Only owners, admins and accountants see it, with its files, renewals and activity.")
    }
    let binding = Binding(
      get: { draft.doc["confidential"] == .bool(true) },
      set: { (on: Bool) in
        draft.confidentialTouched = true
        draft.doc = SwBind.set(draft.doc, ["confidential"], .bool(on))
      })
    return Switch(t("Confidential"), description: description, isOn: binding)
      .disabled(confidentialLocked)
  }
}

/// A record's files: their names, and taking one off the list (removed once the record is saved).
struct SwFileRows: View {
  let ownerId: String
  @Binding var removed: [String]
  /// Files added here, saved with the form (none where the form adds none).
  var added: Binding<[SwPendingFile]>?
  let model: AppModel
  var editable = true
  @Environment(\.palette) private var palette
  @State private var photo: PhotosPickerItem?
  @State private var importing = false
  @State private var camera = false

  init(
    ownerId: String, removed: Binding<[String]>, added: Binding<[SwPendingFile]>? = nil, model: AppModel,
    editable: Bool = true
  ) {
    self.ownerId = ownerId
    _removed = removed
    self.added = added
    self.model = model
    self.editable = editable
  }

  var body: some View {
    let files = model.one.records(.attachments).filter { $0.str("ownerId") == ownerId && !removed.contains($0.rid) }
    let pending = added?.wrappedValue ?? []
    VStack(alignment: .leading, spacing: 8) {
      Text(t("Files")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
      if files.isEmpty && pending.isEmpty {
        Text(t("Attach a scan of the document to keep it at hand.")).font(.web(14)).foregroundStyle(palette.slate(500))
      }
      ForEach(files.map(Rec.init)) { file in
        row(file.raw)
      }
      ForEach(pending) { file in
        pendingRow(file)
      }
      if adds {
        FlowLayout(spacing: 8, lineSpacing: 8) {
          if UIImagePickerController.isSourceTypeAvailable(.camera) {
            WebButton(t("Take a photo"), icon: .camera, variant: .outline, size: .sm) { camera = true }
          }
          PhotosPicker(selection: $photo, matching: .images) {
            Label(t("Add a photo"), systemImage: "photo")
              .font(.web(14, .medium))
              .foregroundStyle(palette.slate(700))
              .padding(.horizontal, 12)
              .frame(height: 36)
              .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
              .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(300), lineWidth: 1))
          }
          WebButton(t("Add a PDF"), icon: .fileText, variant: .outline, size: .sm) { importing = true }
        }
      }
    }
    .onChange(of: photo) { _, item in
      guard let item else { return }
      Task {
        let data = try? await item.loadTransferable(type: Data.self)
        photo = nil
        guard let data, let image = UIImage(data: data), let file = AppReceipts.fromImage(image) else {
          model.toast = Toast(kind: .error, message: t("Could not read the file."))
          return
        }
        add(SwFile(name: "photo-\(ISODates.today()).jpg", type: file.type, dataUrl: file.dataUrl))
      }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
      guard case .success(let url) = result else { return }
      let open = url.startAccessingSecurityScopedResource()
      defer { if open { url.stopAccessingSecurityScopedResource() } }
      guard let data = try? Data(contentsOf: url) else {
        model.toast = Toast(kind: .error, message: t("Could not read the file."))
        return
      }
      guard data.count <= AppReceipts.maxBytes else {
        model.toast = Toast(kind: .error, message: t("Choose a file smaller than 10 MB."))
        return
      }
      let file = AppReceipts.fromPDF(data)
      add(SwFile(name: url.lastPathComponent, type: file.type, dataUrl: file.dataUrl))
    }
    .fullScreenCover(isPresented: $camera) {
      Group {
        CameraPicker { image in
          camera = false
          if let image, let file = AppReceipts.fromImage(image) {
            add(SwFile(name: "photo-\(ISODates.today()).jpg", type: file.type, dataUrl: file.dataUrl))
          }
        }
        .ignoresSafeArea()
      }
      .ownPage()
    }
  }

  /// Where files can be added: a form that keeps them, for those who change files.
  private var adds: Bool {
    added != nil && editable && SwComplianceGate.files && OneData.canWrite(.attachments)
  }

  private func add(_ file: SwFile) {
    added?.wrappedValue.append(SwPendingFile(file: file))
  }

  /// A file added here, not saved yet: opens from this iPhone, or is taken off.
  private func pendingRow(_ pending: SwPendingFile) -> some View {
    HStack(spacing: 8) {
      Button {
        model.openFile([
          "id": .string(pending.id.uuidString), "name": .string(pending.file.name), "type": .string(pending.file.type),
          "dataUrl": .string(pending.file.dataUrl),
        ])
      } label: {
        HStack(spacing: 8) {
          IconView(.fileText, size: 16).foregroundStyle(palette.slate(400))
          Text(pending.file.name).font(.web(14)).foregroundStyle(palette.primary(700)).lineLimit(1)
        }
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(t("Open {name}", ["name": pending.file.name])))
      Spacer(minLength: 8)
      WebButton(icon: .x, label: t("Remove {name}", ["name": pending.file.name]), variant: .ghost, size: .iconSmall) {
        added?.wrappedValue.removeAll { $0.id == pending.id }
      }
    }
  }

  private func row(_ file: JSONValue) -> some View {
    HStack(spacing: 8) {
      Button {
        model.openFile(file)
      } label: {
        HStack(spacing: 8) {
          IconView(.fileText, size: 16).foregroundStyle(palette.slate(400))
          Text(file.str("name")).font(.web(14)).foregroundStyle(palette.primary(700)).lineLimit(1)
          if model.openingFile == file.rid { ProgressView().controlSize(.small) }
        }
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(t("Open {name}", ["name": file.str("name")])))
      Spacer(minLength: 8)
      if editable && SwComplianceGate.files {
        WebButton(icon: .x, label: t("Remove {name}", ["name": file.str("name")]), variant: .ghost, size: .iconSmall) {
          removed.append(file.rid)
        }
      }
    }
  }
}

/// A purpose being added (`PurposeDialog`'s draft).
struct SwNewPurpose {
  var name: String
  var nameAr: String
}

/// A file added on a form, saved with it.
struct SwPendingFile: Identifiable {
  let id = UUID()
  let file: SwFile
}

// MARK: Renewing

/// A paper being renewed (`RenewDialog`).
struct SwRenewing: Identifiable {
  let entry: SuEntry
  /// Who it belongs to, for the title.
  let owner: String
  var id: String { entry.key }
}

extension View {
  /// The renewal form, open while `renewing` is set.
  func swRenewDialog(_ renewing: Binding<SwRenewing?>, model: AppModel) -> some View {
    modifier(SwRenewDialog(renewing: renewing, model: model))
  }
}

private struct SwRenewDialog: ViewModifier {
  @Binding var renewing: SwRenewing?
  let model: AppModel
  @State private var form = SwRenewForm()
  @State private var saving = false

  func body(content: Content) -> some View {
    content
      .webDialog(isPresented: open, title: title, description: subtitle) {
        if let renewing {
          SwRenewFields(entry: renewing.entry, form: $form, model: model)
        }
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { renewing = nil }
        WebButton(t("Renew"), loading: saving) { save() }
      }
      .onChange(of: renewing?.id, initial: true) { _, _ in
        if let renewing { form = SwRenewForm(renewing.entry) }
      }
  }

  private var open: Binding<Bool> {
    Binding(get: { renewing != nil }, set: { if !$0 { renewing = nil } })
  }

  private var title: String {
    t("Renew {document}", ["document": renewing.map { SuCompliance.title($0.entry) } ?? ""])
  }

  private var subtitle: String? {
    guard let renewing else { return nil }
    guard let expiry = renewing.entry.expiryDate else { return renewing.owner }
    return t("{owner} · expires {date}", ["owner": renewing.owner, "date": model.one.format.date(expiry)])
  }

  private func save() {
    guard let renewing else { return }
    let entry = renewing.entry
    form.error = nil
    if form.newExpiry.isEmpty || form.newExpiry <= (entry.expiryDate ?? form.renewedOn) {
      form.error = t("The new expiry date must be after the current one.")
      return
    }
    let input = form.input(entry, fees: SwComplianceGate.fees)
    let words = SwSave.words
    let document = SuCompliance.title(entry)
    let format = model.one.format
    let date = format.date(form.newExpiry)
    saving = true
    Task {
      do {
        let expense = try await model.one.write { ctx in try SwRenewals.renew(ctx, input, words: words).expense }
        let done = t("{document} renewed until {date}", ["document": document, "date": date])
        // The fee's expense under it, as the web's toast describes the renewal.
        if let expense {
          let recorded = t(
            "Expense {number} of {amount} recorded",
            ["number": expense.str("number"), "amount": format.money(expense.num("amount"))])
          model.confirm("\(done)\n\(recorded)")
        } else {
          model.confirm(done)
        }
        self.renewing = nil
      } catch {
        form.error = SwSave.message(error)
      }
      saving = false
    }
  }
}

/// What the renewal form holds.
struct SwRenewForm {
  var renewedOn = ISODates.today()
  var newExpiry = ""
  var number = ""
  var recordFee = true
  var fee: Double = 0
  /// The expense category; nil is the fee account (made when the company has none).
  var category: String?
  var paidFrom: String?
  var reference = ""
  var note = ""
  /// The renewed paper's new copy (#18), kept with the document and marked as it.
  var copy: SwFile?
  var error: String?

  init() {}

  init(_ entry: SuEntry) {
    newExpiry = Self.suggestedExpiry(entry)
    fee = entry.renewalCost
  }

  /// Passports usually last ten years; everything else is renewed for a year at a time.
  static func suggestedExpiry(_ entry: SuEntry) -> String {
    let today = ISODates.today()
    let base = (entry.expiryDate ?? "") > today ? (entry.expiryDate ?? today) : today
    guard let parts = SuDates.parts(base) else { return "" }
    let year = parts.year + (entry.type == "passport" ? 10 : 1)
    let day = min(parts.day, SuDates.daysIn(year: year, month: parts.month))
    return SuDates.iso(year, parts.month, day)
  }

  /// What `renewDocument` is asked; the fee only where expenses can be saved here (`fees`).
  func input(_ entry: SuEntry, fees: Bool) -> SwRenewInput {
    let typed = number.trimmingCharacters(in: .whitespacesAndNewlines)
    let recorded = recordFee && fee > 0 && fees
    return SwRenewInput(
      key: entry.key, newExpiry: newExpiry, renewedOn: renewedOn, number: typed.isEmpty ? nil : typed, note: note,
      fee: recorded
        ? SwRenewalFee(amount: fee, accountId: category, paidFromAccountId: paidFrom, reference: reference) : nil,
      copy: copy)
  }
}

private struct SwRenewFields: View {
  let entry: SuEntry
  @Binding var form: SwRenewForm
  let model: AppModel
  @Environment(\.palette) private var palette
  @State private var photo: PhotosPickerItem?
  @State private var choosingPhoto = false
  @State private var importing = false
  @State private var camera = false

  private static let newFeeAccount = "__fee_account__"

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Field(t("Renewed on")) {
        DateField(value: Binding(get: { form.renewedOn }, set: { if !$0.isEmpty { form.renewedOn = $0 } }))
      }
      Field(t("New expiry date")) { DateField(value: $form.newExpiry, min: entry.expiryDate) }
      if entry.type != "employment_contract" {
        Field(t("New document number"), hint: t("Only if the renewal changes it."), optional: true) {
          TextInput(text: $form.number, placeholder: entry.number)
        }
      }
      if SwComplianceGate.fees { feeBox }
      // The copy is a file kept with the record: only where files can be saved from this iPhone.
      if SwComplianceGate.files { copyField }
      Field(t("Note"), optional: true) { SwTextArea(text: $form.note, lines: 2) }
      SwFormError(text: form.error)
    }
  }

  // MARK: The new copy

  /// The renewed paper's new copy (#18): kept with the document (an
  /// employee's own paper in their personnel file), marked as its copy
  /// valid until the new expiry. A photo or a PDF, as the app attaches files.
  private var copyField: some View {
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 4) {
          Text(t("New copy")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
          Text(verbatim: "(\(t("optional")))").font(.web(14)).foregroundStyle(palette.slate(500))
        }
        Text(
          entry.recordId == nil
            ? t("A scan of the renewed paper. It goes to the employee’s personnel file.")
            : t("A scan of the renewed paper. It is kept with the document.")
        )
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
      }
      if let copy = form.copy { chosenCopy(copy) }
      Menu {
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
          Button(t("Take a photo"), systemImage: "camera") { camera = true }
        }
        Button(t("Add a photo"), systemImage: "photo") { choosingPhoto = true }
        Button(t("Add a PDF"), systemImage: "doc") { importing = true }
      } label: {
        HStack(spacing: 6) {
          IconView(.paperclip, size: 16)
          Text(form.copy == nil ? t("Add the new copy") : t("Choose another file"))
        }
        .font(.web(14, .medium))
        .foregroundStyle(palette.slate(700))
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(300), lineWidth: 1))
      }
    }
    .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
    .onChange(of: photo) { _, item in
      guard let item else { return }
      Task {
        let data = try? await item.loadTransferable(type: Data.self)
        photo = nil
        guard let data, let image = UIImage(data: data) else {
          model.toast = Toast(kind: .error, message: t("Could not read the file."))
          return
        }
        takePhoto(image)
      }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
      guard case .success(let url) = result else { return }
      let open = url.startAccessingSecurityScopedResource()
      defer { if open { url.stopAccessingSecurityScopedResource() } }
      guard let data = try? Data(contentsOf: url) else {
        model.toast = Toast(kind: .error, message: t("Could not read the file."))
        return
      }
      guard data.count <= AppReceipts.maxBytes else {
        model.toast = Toast(kind: .error, message: t("Choose a file smaller than 10 MB."))
        return
      }
      let file = AppReceipts.fromPDF(data)
      form.copy = SwFile(name: url.lastPathComponent, type: file.type, dataUrl: file.dataUrl)
    }
    .fullScreenCover(isPresented: $camera) {
      Group {
        CameraPicker { image in
          camera = false
          if let image { takePhoto(image) }
        }
        .ignoresSafeArea()
      }
      .ownPage()
    }
  }

  /// A photo as the web keeps one (`receiptFromFile`): at most 1600 px, as JPEG.
  private func takePhoto(_ image: UIImage) {
    guard let file = AppReceipts.fromImage(image) else {
      model.toast = Toast(kind: .error, message: t("Could not read the file."))
      return
    }
    form.copy = SwFile(name: "photo-\(ISODates.today()).jpg", type: file.type, dataUrl: file.dataUrl)
  }

  /// The copy chosen: its name, whether it is a PDF or a photo, and taking it off.
  private func chosenCopy(_ copy: SwFile) -> some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    return HStack(spacing: 8) {
      IconView(copy.type == "application/pdf" ? .fileText : .imageIcon, size: 16).foregroundStyle(palette.slate(400))
      VStack(alignment: .leading, spacing: 0) {
        Text(copy.name).font(.web(14, .medium)).foregroundStyle(palette.slate(800)).lineLimit(1)
        Text(copy.type == "application/pdf" ? t("PDF") : t("Photo")).font(.web(12)).foregroundStyle(palette.slate(500))
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      WebButton(icon: .x, label: t("Remove {name}", ["name": copy.name]), variant: .ghost, size: .iconSmall) {
        form.copy = nil
      }
    }
    .padding(8)
    .background(palette.surface, in: shape)
    .border(palette.slate(200), in: shape)
  }

  private var feeBox: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    return VStack(alignment: .leading, spacing: 16) {
      Switch(
        t("Record the fee as an expense"),
        description: t("Adds an expense paid from your bank or cash, so the books stay complete."), isOn: $form.recordFee)
      if form.recordFee {
        Field(t("Fee paid")) { SwNumberField(value: $form.fee) }
        Field(t("Paid from")) { Select(selection: paidFromBinding, options: paidFromOptions) }
        Field(t("Category")) {
          Combobox(
            selection: categoryBinding, options: categoryOptions, searchPlaceholder: t("Search accounts…"),
            emptyText: t("No matches"))
        }
        Field(t("Receipt number"), optional: true) { TextInput(text: $form.reference) }
      }
    }
    .padding(16)
    .border(palette.slate(200), in: shape)
  }

  private var accounts: [JSONValue] { model.one.records(.accounts) }

  private var feeAccount: JSONValue? {
    guard let company = model.one.company else { return nil }
    return SwRenewals.findFeeAccount(accounts, company: company, type: entry.type)
  }

  private static func byCode(_ a: JSONValue, _ b: JSONValue) -> Bool {
    a.str("code").compare(b.str("code"), options: .numeric) == .orderedAscending
  }

  /// `isPurchaseCategory`: costs and things bought, never an account the app manages itself.
  private static func isCategory(_ account: JSONValue) -> Bool { DcOptions.isPurchaseCategory(account) }

  private var categoryOptions: [ComboOption] {
    let chosen = form.category
    let list = accounts.filter { (Self.isCategory($0) && !$0.flag("archived")) || $0.rid == chosen }
      .sorted(by: Self.byCode)
      .map { ComboOption(value: $0.rid, label: "\($0.str("code")) \(localName($0))", keywords: "\($0.str("name")) \($0.str("nameAr"))") }
    guard feeAccount == nil else { return list }
    let spec = SwRenewals.feeAccountName(type: entry.type)
    let name = LanguageStore.shared.isArabic ? spec.nameAr : spec.name
    return [ComboOption(value: Self.newFeeAccount, label: name, detail: t("New account"), keywords: spec.name)] + list
  }

  private var categoryBinding: Binding<String?> {
    Binding(
      get: { form.category ?? feeAccount?.rid ?? Self.newFeeAccount },
      set: { value in
        let id = value ?? ""
        form.category = id.isEmpty || id == Self.newFeeAccount ? nil : id
      })
  }

  private var paidFromOptions: [SelectOption<String>] {
    let bank = accounts.first { $0.str("role") == "bank" }
    let first = bank.map { t("{account} (default)", ["account": localName($0)]) } ?? t("Default account")
    let money = accounts.filter { account in
      let type = account.str("type")
      let kind = type == "asset_cash" || type == "liability_credit_card"
      return kind && (!account.flag("archived") || account.rid == form.paidFrom) && account.rid != bank?.rid
    }
    let options = money.sorted(by: Self.byCode).map { SelectOption($0.rid, "\($0.str("code")) \(localName($0))") }
    return [SelectOption("", first)] + options
  }

  private var paidFromBinding: Binding<String> {
    Binding(get: { form.paidFrom ?? "" }, set: { form.paidFrom = $0.isEmpty ? nil : $0 })
  }
}

// MARK: A vehicle

/// A vehicle being added or edited (`VehicleDialog`'s state).
struct SwVehicleDraft: Identifiable {
  var vehicle: JSONValue
  let isNew: Bool
  let original: JSONValue
  var id: String { vehicle.rid }

  init(_ vehicle: JSONValue, isNew: Bool) {
    self.vehicle = vehicle
    original = vehicle
    self.isNew = isNew
  }
}

extension View {
  /// The vehicle form, open while `draft` is set.
  /// `onSaved`: the vehicle as saved (the register's form links a new one).
  func swVehicleDialog(
    _ draft: Binding<SwVehicleDraft?>, model: AppModel, onSaved: ((JSONValue) -> Void)? = nil
  ) -> some View {
    modifier(SwVehicleDialog(draft: draft, model: model, onSaved: onSaved))
  }
}

private struct SwVehicleDialog: ViewModifier {
  @Binding var draft: SwVehicleDraft?
  let model: AppModel
  var onSaved: ((JSONValue) -> Void)?
  @State private var saving = false
  @State private var deleting = false

  func body(content: Content) -> some View {
    content.webDialog(
      isPresented: open, title: draft?.isNew == false ? t("Edit vehicle") : t("Add vehicle"),
      description: t("Its registration, insurance and other papers are kept with it.")
    ) {
      if let binding = Binding($draft) {
        SwVehicleFields(draft: binding, model: model, locked: locked)
          .webDialog(isPresented: $deleting, title: t("Delete this vehicle?"), description: t("This cannot be undone.")) {
            EmptyView()
          } footer: {
            SwConfirmFooter(label: t("Delete"), danger: true, onCancel: { deleting = false }) {
              deleting = false
              remove()
            }
          }
      }
    } footer: {
      footer
    }
  }

  private var open: Binding<Bool> {
    Binding(get: { draft != nil }, set: { if !$0 { draft = nil } })
  }

  /// View only, or a cloud without the records of version 16 (`locked`):
  /// the vehicle is shown, nothing saved. Not before vehicles can be saved
  /// from this iPhone either.
  private var locked: Bool {
    !SwVehicleActions.editable(model)
  }

  @ViewBuilder
  private var footer: some View {
    if let current = draft, !current.isNew, !locked {
      WebButton(
        current.original.flag("archived") ? t("Restore") : t("Archive"),
        icon: current.original.flag("archived") ? .archiveRestore : .archive, variant: .ghost
      ) { archive(current) }
      WebButton(t("Delete"), icon: .trash2, variant: .ghost) { deleting = true }
    }
    WebButton(locked ? t("Close") : t("Cancel"), variant: .outline) { draft = nil }
    if !locked {
      WebButton(draft?.isNew == true ? t("Add vehicle") : t("Save"), loading: saving) { save() }
    }
  }

  private func save() {
    guard let current = draft else { return }
    let input = current.vehicle
    let cloud = model.one.cloud
    saving = true
    Task {
      var saved: JSONValue?
      let ok = await SwSave.run(model) { ctx in
        saved = try SwVehicles.save(ctx, input, cloud: cloud)
      }
      saving = false
      if ok {
        // The website's toast: what was done, and the vehicle's plate under it.
        let done = current.isNew ? t("Vehicle added") : t("Vehicle saved")
        model.confirm("\(done)\n\((saved ?? input).str("plate"))")
        draft = nil
        if let saved { onSaved?(saved) }
      }
    }
  }

  private func archive(_ current: SwVehicleDraft) {
    let archived = !current.original.flag("archived")
    let id = current.original.rid
    let cloud = model.one.cloud
    Task {
      let ok = await SwSave.run(model, done: archived ? t("Vehicle archived") : t("Vehicle restored")) { ctx in
        try SwVehicles.setArchived(ctx, id: id, archived: archived, cloud: cloud)
      }
      if ok { draft = nil }
    }
  }

  private func remove() {
    guard let id = draft?.original.rid else { return }
    let cloud = model.one.cloud
    Task {
      let ok = await SwSave.run(model, done: t("Vehicle deleted")) { ctx in
        try SwVehicles.delete(ctx, id: id, cloud: cloud)
      }
      if ok { draft = nil }
    }
  }
}

private struct SwVehicleFields: View {
  @Binding var draft: SwVehicleDraft
  let model: AppModel
  let locked: Bool

  private var record: Binding<JSONValue> { $draft.vehicle }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Field(t("Plate number")) { TextInput(text: SwBind.text(record, ["plate"])) }
      Field(t("Make"), optional: true) { TextInput(text: SwBind.text(record, ["make"]), placeholder: "Toyota") }
      Field(t("Model"), optional: true) { TextInput(text: SwBind.text(record, ["model"]), placeholder: "Hilux") }
      Field(t("Year made"), optional: true) { SwNumberField(value: yearBinding, placeholder: "2022") }
      Field(t("Chassis number"), optional: true) { TextInput(text: SwBind.text(record, ["chassisNumber"])) }
      if OwnerLimits.opensPeople(model) {
        Field(t("Driver"), hint: t("Needs a valid driving licence when the company checks them."), optional: true) {
          Combobox(
            selection: SwBind.choice(record, ["driverEmployeeId"]),
            options: [ComboOption(value: "", label: t("No driver"))] + drivers, placeholder: t("Choose an employee…"),
            searchPlaceholder: t("Search employees…"), emptyText: t("No matches"))
        }
      }
      if !assets.isEmpty {
        Field(t("Fixed asset"), optional: true) {
          Select(selection: SwBind.optional(record, ["assetId"]), options: assetOptions)
        }
      }
      Field(t("Notes"), optional: true) { SwTextArea(text: SwBind.text(record, ["notes"]), lines: 2) }
    }
    .disabled(locked)
  }

  private var yearBinding: Binding<Double> {
    Binding(
      get: { draft.vehicle["year"]?.double ?? 0 },
      set: { draft.vehicle = SwBind.set(draft.vehicle, ["year"], $0 == 0 ? .null : .number($0)) })
  }

  private var drivers: [ComboOption] {
    let chosen = draft.vehicle.str("driverEmployeeId")
    let list = model.one.records(.employees).filter { $0.str("status") != "left" || $0.rid == chosen }
    return list.sorted { localName($0).localizedCompare(localName($1)) == .orderedAscending }.map { employee in
      ComboOption(
        value: employee.rid, label: localName(employee), detail: employee.str("number"),
        keywords: "\(employee.str("name")) \(employee.str("nameAr")) \(employee.str("jobTitle"))")
    }
  }

  private var assets: [JSONValue] {
    let chosen = draft.vehicle.str("assetId")
    return model.one.records(.assets)
      .filter { $0.str("status") == "active" || $0.rid == chosen }
      .sorted { $0.str("number").localizedCompare($1.str("number")) == .orderedAscending }
  }

  private var assetOptions: [SelectOption<String>] {
    [SelectOption("", t("Not in the asset register"))]
      + assets.map { SelectOption($0.rid, suJoin([$0.str("number"), localName($0)], " ")) }
  }
}
