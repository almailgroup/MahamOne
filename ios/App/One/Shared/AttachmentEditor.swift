import MahamKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Files kept with a record (`AttachmentList`, src/features/purchases/attachments.tsx):
// each opens in the iPhone's viewer; a photo (taken now or from the library)
// or a PDF is added as the web adds it (`receiptFromFile`, then
// `addAttachment`), and uploaded to the cloud with the next sync.

/// `receiptFromFile`: a photo made at most 1600 px on white, as JPEG; a PDF as it is.
enum AppReceipts {
  static let maxBytes = 10 * 1024 * 1024

  static func fromImage(_ image: UIImage) -> (dataUrl: String, type: String)? {
    let width = image.size.width * image.scale
    let height = image.size.height * image.scale
    guard width > 0, height > 0 else { return nil }
    let scale = min(1, 1600 / max(width, height))
    let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.82) { context in
      UIColor.white.setFill()
      context.fill(CGRect(origin: .zero, size: size))
      image.draw(in: CGRect(origin: .zero, size: size))
    }
    return (CloudFiles.dataURL(jpeg, type: "image/jpeg"), "image/jpeg")
  }

  static func fromPDF(_ data: Data) -> (dataUrl: String, type: String) {
    (CloudFiles.dataURL(data, type: "application/pdf"), "application/pdf")
  }
}

/// A record's files, with Take a photo, Add a photo and Add a PDF where it can be changed.
struct AttachmentEditor: View {
  let ownerId: String
  var emptyText: String?
  /// Whether files may be added and removed here (the record's own rules).
  var editable = true
  /// Files shown elsewhere (an employee's photo).
  var excluding: Set<String> = []
  /// A line under a file's name (what paper it is a copy of).
  var describe: (@MainActor (JSONValue) -> String)?
  /// "This file is the…": marks a file as the copy of a paper.
  var onTag: (@MainActor (JSONValue) -> Void)?
  /// Files added are marked as the copy of this (a letter's signed copy); only those are shown.
  var copyTag: SwCopyTag?
  /// "Remove {name}?" before a file goes, as the web asks on an employee's files and a letter's
  /// signed copy (bills, payments and assets remove theirs at once, as the web does).
  var asksBeforeRemoving = false
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var removing: JSONValue?
  @State private var photo: PhotosPickerItem?
  @State private var importing = false
  @State private var camera = false
  @State private var busy = false

  var body: some View {
    let files = model.one.records(.attachments)
      .filter { $0.str("ownerId") == ownerId && !excluding.contains($0.rid) }
      .filter { file in copyTag.map { file.str("docKey") == $0.docKey } ?? true }
      .sorted { $0.str("createdAt") > $1.str("createdAt") }
    VStack(alignment: .leading, spacing: 0) {
      if files.isEmpty, let emptyText {
        Text(emptyText).font(.web(14)).foregroundStyle(palette.slate(500)).padding(16)
      }
      ForEach(files.map(Rec.init)) { record in
        HStack(spacing: 0) {
          VStack(alignment: .leading, spacing: 0) {
            AttachmentRow(file: record.raw)
            if let text = describe?(record.raw), !text.isEmpty {
              Text(text)
                .font(.web(12))
                .foregroundStyle(palette.slate(500))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
          }
          if canEdit, let onTag {
            WebButton(icon: .tag, label: t("This file is the…"), variant: .ghost, size: .iconSmall) {
              onTag(record.raw)
            }
          }
          if canEdit {
            WebButton(
              icon: .x, label: t("Remove {name}", ["name": record.raw.str("name")]), variant: .ghost, size: .iconSmall
            ) {
              if asksBeforeRemoving { removing = record.raw } else { remove(record.raw) }
            }
            .padding(.trailing, 8)
          }
        }
      }
      if canEdit {
        FlowLayout(spacing: 8, lineSpacing: 8) {
          if UIImagePickerController.isSourceTypeAvailable(.camera) {
            WebButton(t("Take a photo"), icon: .camera, variant: .outline, size: .sm, loading: busy) { camera = true }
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
        .padding(16)
      }
    }
    .pwConfirm(
      Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
      title: t("Remove {name}?", ["name": removing?.str("name") ?? ""]), description: "",
      confirmLabel: t("Remove"), danger: true
    ) {
      if let file = removing {
        removing = nil
        remove(file)
      }
    }
    .onChange(of: photo) { _, item in
      guard let item else { return }
      Task {
        let data = try? await item.loadTransferable(type: Data.self)
        photo = nil
        guard let data, let image = UIImage(data: data) else {
          model.toast = Toast(kind: .error, message: t("Could not read the file."))
          return
        }
        await add(image: image, name: "photo-\(ISODates.today()).jpg")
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
      Task { await save(SwFile(name: url.lastPathComponent, type: file.type, dataUrl: file.dataUrl)) }
    }
    .fullScreenCover(isPresented: $camera) {
      Group {
        CameraPicker { image in
          camera = false
          if let image { Task { await add(image: image, name: "photo-\(ISODates.today()).jpg") } }
        }
        .ignoresSafeArea()
      }
      .ownPage()
    }
  }

  /// Viewers change no files; a member the owner limited, none of an app they only look at.
  private var canEdit: Bool {
    editable && OneData.canWrite(.attachments) && OwnerLimits.editsFiles(model, of: ownerId)
  }

  private func add(image: UIImage, name: String) async {
    busy = true
    defer { busy = false }
    guard let file = AppReceipts.fromImage(image) else {
      model.toast = Toast(kind: .error, message: t("Could not read the file."))
      return
    }
    await save(SwFile(name: name, type: file.type, dataUrl: file.dataUrl))
  }

  /// `addAttachment(companyId, ownerId, file)`.
  private func save(_ file: SwFile) async {
    let ownerId = self.ownerId
    let tag = copyTag
    do {
      try await model.one.write { ctx in SwRenewals.addAttachment(ctx, ownerId: ownerId, file: file, tag: tag) }
    } catch {
      DcWrite.fail(model, error)
    }
  }

  /// `removeAttachment(id)`, once asked where the web asks (`asksBeforeRemoving`).
  private func remove(_ file: JSONValue) {
    let id = file.rid
    Task { @MainActor in
      do {
        try await model.one.write { ctx in SwRenewals.removeAttachment(ctx, id: id) }
      } catch {
        DcWrite.fail(model, error)
      }
    }
  }
}

/// The camera, for a photo of a receipt or a paper.
struct CameraPicker: UIViewControllerRepresentable {
  let done: (UIImage?) -> Void

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

  func makeCoordinator() -> Coordinator { Coordinator(done: done) }

  @MainActor
  final class Coordinator: NSObject, @preconcurrency UIImagePickerControllerDelegate,
    @preconcurrency UINavigationControllerDelegate
  {
    let done: (UIImage?) -> Void

    init(done: @escaping (UIImage?) -> Void) {
      self.done = done
      super.init()
    }

    func imagePickerController(
      _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
      done(info[.originalImage] as? UIImage)
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
      done(nil)
    }
  }
}
