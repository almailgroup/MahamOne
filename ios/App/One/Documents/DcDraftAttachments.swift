import MahamKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Files picked in a form before its record is saved (`useDraftAttachments`,
// `AttachmentList` with `camera` and `compact`, in
// src/features/purchases/attachments.tsx): they stay here until the form
// saves, so cancelling it leaves nothing behind; then each is saved with the
// record as the web's `commit` saves it (`addAttachment(companyId, ownerId,
// file)`, one at a time) and uploaded with the next sync. Picking a file is
// the app's own (AttachmentEditor.swift): a photo taken now or from the
// library (`receiptFromFile`), or a PDF.

/// A file picked, not saved yet.
struct DcDraftFile: Identifiable, Equatable {
  let id: String
  let file: SwFile

  init(_ file: SwFile) {
    id = MahamKit.newId()
    self.file = file
  }

  /// As the list shows a stored file: its name, type and size (the data URL's length, as `addAttachment` counts it).
  var record: JSONValue {
    [
      "id": .string(id), "name": .string(file.name), "type": .string(file.type),
      "size": .number((Double(file.dataUrl.utf16.count) * 3 / 4).rounded()), "dataUrl": .string(file.dataUrl),
    ]
  }
}

/// A form's file changes (`useDraftAttachments(ownerId)`): the record's
/// stored files taken off the list, and the files picked, both saved once
/// the record is.
struct DcFileChanges: Equatable {
  var added: [DcDraftFile] = []
  var removed: [String] = []

  var dirty: Bool { !added.isEmpty || !removed.isEmpty }
}

@MainActor
enum DcDraftFiles {
  /// `commit(companyId, owner)` with stored files taken off: those removed
  /// first, then the new ones saved. False when one of them wasn't.
  static func commit(_ model: AppModel, _ changes: DcFileChanges, ownerId: String) async -> Bool {
    var saved = true
    for id in changes.removed {
      do {
        try await model.one.write { ctx in SwRenewals.removeAttachment(ctx, id: id) }
      } catch {
        saved = false
      }
    }
    return await commit(model, changes.added, ownerId: ownerId) && saved
  }

  /// `commit(companyId, owner)`: each file saved with the record, one write
  /// each, in the order picked. False when one of them wasn't.
  static func commit(_ model: AppModel, _ files: [DcDraftFile], ownerId: String) async -> Bool {
    var saved = true
    for draft in files {
      do {
        let file = draft.file
        try await model.one.write { ctx in SwRenewals.addAttachment(ctx, ownerId: ownerId, file: file) }
      } catch {
        saved = false
      }
    }
    return saved
  }
}

/// A button that opens the iPhone's photos, to pick one. The picker is put
/// behind it only once it is asked for: it wakes the photo library as soon as
/// it is drawn, which would hold the form it is on while that opens.
struct PhotoPickButton<Face: View>: View {
  @Binding var selection: PhotosPickerItem?
  @ViewBuilder let label: () -> Face
  /// How often it was tapped.
  @State private var asked = 0
  @State private var picking = false

  var body: some View {
    Button {
      asked += 1
    } label: {
      label()
    }
    .background {
      if asked > 0 {
        Color.clear
          .photosPicker(isPresented: $picking, selection: $selection, matching: .images)
          // Opened once it is there, so the first tap opens it as every other does.
          .onChange(of: asked, initial: true) { picking = true }
      }
    }
  }
}

/// The files picked so far, each opening in the iPhone's viewer and
/// removable, then Take a photo, Add a photo and Add a PDF.
struct DcDraftAttachmentList: View {
  @Binding var files: [DcDraftFile]
  var emptyText: String?
  /// Files may be added and removed (not for someone who only looks).
  var editable = true
  /// The record's files saved already, listed first.
  var stored: [JSONValue] = []
  /// Takes a stored file off the list (removed once the form saves).
  var onRemoveStored: ((String) -> Void)?
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var photo: PhotosPickerItem?
  @State private var importing = false
  @State private var camera = false
  @State private var busy = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if files.isEmpty, stored.isEmpty, let emptyText {
        Text(emptyText)
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .padding(.horizontal, 16)
          .padding(.top, 12)
      }
      ForEach(Array(stored.enumerated()), id: \.element.rid) { index, file in
        HStack(spacing: 0) {
          AttachmentRow(file: file)
          if editable, let onRemoveStored {
            WebButton(
              icon: .x, label: t("Remove {name}", ["name": file.str("name")]), variant: .ghost, size: .iconSmall
            ) {
              onRemoveStored(file.rid)
            }
            .padding(.trailing, 8)
          }
        }
        .overlay(alignment: .top) {
          if index > 0 { Rectangle().fill(palette.slate(100)).frame(height: 1) }
        }
      }
      ForEach(Array(files.enumerated()), id: \.element.id) { index, draft in
        HStack(spacing: 0) {
          AttachmentRow(file: draft.record)
          if editable {
            WebButton(
              icon: .x, label: t("Remove {name}", ["name": draft.file.name]), variant: .ghost, size: .iconSmall
            ) {
              files.removeAll { $0.id == draft.id }
            }
            .padding(.trailing, 8)
          }
        }
        .overlay(alignment: .top) {
          if index > 0 || !stored.isEmpty { Rectangle().fill(palette.slate(100)).frame(height: 1) }
        }
      }
      if editable {
        FlowLayout(spacing: 8, lineSpacing: 8) {
          if UIImagePickerController.isSourceTypeAvailable(.camera) {
            WebButton(t("Take a photo"), icon: .camera, variant: .outline, size: .sm, loading: busy) { camera = true }
          }
          PhotoPickButton(selection: $photo) {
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
        .padding(16)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous).stroke(palette.slate(200), lineWidth: 1))
    .onChange(of: photo) { _, item in
      guard let item else { return }
      Task {
        let data = try? await item.loadTransferable(type: Data.self)
        photo = nil
        guard let data, let image = UIImage(data: data) else {
          model.toast = Toast(kind: .error, message: t("Could not read the file."))
          return
        }
        add(image: image, name: "photo-\(ISODates.today()).jpg")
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
        model.toast = Toast(kind: .error, message: t("Please choose a file smaller than 10 MB."))
        return
      }
      let file = AppReceipts.fromPDF(data)
      files.append(DcDraftFile(SwFile(name: url.lastPathComponent, type: file.type, dataUrl: file.dataUrl)))
    }
    .fullScreenCover(isPresented: $camera) {
      Group {
        CameraPicker { image in
          camera = false
          if let image { add(image: image, name: "photo-\(ISODates.today()).jpg") }
        }
        .ignoresSafeArea()
      }
      .ownPage()
    }
  }

  /// `receiptFromFile`: at most 1600 px on white, as JPEG.
  private func add(image: UIImage, name: String) {
    busy = true
    defer { busy = false }
    guard let file = AppReceipts.fromImage(image) else {
      model.toast = Toast(kind: .error, message: t("Could not read the file."))
      return
    }
    files.append(DcDraftFile(SwFile(name: name, type: file.type, dataUrl: file.dataUrl)))
  }
}
