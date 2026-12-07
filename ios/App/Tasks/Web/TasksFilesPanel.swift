import MahamKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A task's Files (attachment-panel.tsx): upload files or a photo, add a
/// link, and the list, the newest first. A file opens on the iPhone; a link
/// opens where it points. The uploader or a manager can remove one.
struct TasksFilesPanel: View {
  let task: TaskItem
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(SuiteState.self) private var suite: SuiteState?
  @Environment(ShellRouter.self) private var shellRouter: ShellRouter?
  @Environment(\.openURL) private var openURL
  @Environment(\.palette) private var palette
  @State private var files: [TasksAttachment]?
  @State private var failed = false
  @State private var picking = false
  @State private var camera = false
  @State private var linking = false
  @State private var linkName = ""
  @State private var linkURL = ""
  @State private var uploading = false
  @State private var opening: String?
  @State private var photos: [PhotosPickerItem] = []

  private var canAttach: Bool { model.tasks.can.canAttach(task) }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if canAttach {
        FlowLayout(spacing: 8, lineSpacing: 8) {
          WebButton(tt("attach.upload"), icon: .upload, variant: .outline, size: .sm, loading: uploading) {
            picking = true
          }
          // The iPhone's own way to the pictures (and screenshots) a phone's browser offers.
          PhotosPicker(selection: $photos, maxSelectionCount: 10, matching: .images) {
            GlassLabel {
              HStack(spacing: 6) {
                IconView(.imageIcon, size: 14)
                Text(tt("attach.fromPhotos"))
              }
              .font(.web(13, .medium))
              .foregroundStyle(palette.slate(700))
              .padding(.horizontal, 12)
              .frame(height: 32)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .disabled(uploading)
          if UIImagePickerController.isSourceTypeAvailable(.camera) {
            WebButton(tt("attach.takePhoto"), icon: .camera, variant: .outline, size: .sm) { camera = true }
          }
          WebButton(tt("attach.addLink"), icon: .link2, variant: .outline, size: .sm) { linking.toggle() }
        }
        Text(tt("attach.limit", ["limit": limitText])).font(.web(12)).foregroundStyle(palette.slate(500))
        if linking {
          VStack(alignment: .leading, spacing: 8) {
            Field(tt("attach.label")) { TextInput(text: $linkName, placeholder: tt("attach.labelPlaceholder")) }
            Field(tt("attach.url")) {
              TextInput(text: $linkURL, placeholder: "https://", keyboard: .URL, contentType: .URL)
            }
            HStack(spacing: 8) {
              Spacer(minLength: 0)
              WebButton(tt("common.cancel"), variant: .outline, size: .sm) { linking = false }
              WebButton(tt("attach.addLink"), size: .sm) { Task { await addLink() } }
            }
          }
          .padding(12)
          .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
        }
      }
      if failed {
        Text(tt("attach.loadFailed")).font(.web(13)).foregroundStyle(palette.slate(500))
      } else if let files {
        if files.isEmpty {
          Text(tt("attach.empty")).font(.web(13)).foregroundStyle(palette.slate(500))
        }
        ForEach(files) { file in row(file) }
      } else {
        Spinner()
      }
    }
    .task { await load() }
    .onChange(of: photos) { _, picked in
      guard !picked.isEmpty else { return }
      photos = []
      Task { await upload(picked) }
    }
    .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
      if case .success(let urls) = result { Task { await upload(urls) } }
    }
    .fullScreenCover(isPresented: $camera) {
      CameraPicker { image in
        camera = false
        if let data = image?.jpegData(compressionQuality: 0.85) {
          Task { await send(name: "\(tt("attach.takePhoto")) \(TasksWorkWeek.isoDay(Date())).jpg", data: data, type: "image/jpeg") }
        }
      }
      .ignoresSafeArea()
    }
  }

  private var limitText: String {
    ByteCountFormatter.string(fromByteCount: Int64(TasksAttachments.maxBytes), countStyle: .file)
  }

  private func row(_ file: TasksAttachment) -> some View {
    let link = file.kind == "link"
    let mine = file.uploadedBy == model.tasks.me?.id
    return Button {
      Haptics.play(.tap)
      Task { await open(file) }
    } label: {
      HStack(spacing: 10) {
        if file.isImage && !link {
          TasksFileThumb(file: file)
        } else {
          IconView(link ? .link2 : .fileText, size: 16)
            .foregroundStyle(palette.slate(500))
            .frame(width: 32, height: 32)
            .background(palette.slate(100), in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(file.name).font(.web(14, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
          Text(
            link
              ? TasksAttachments.host(file.url ?? "")
              : file.sizeBytes.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
          )
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if opening == file.id {
          ProgressView().controlSize(.small)
        } else {
          IconView(.externalLink, size: 14).foregroundStyle(palette.slate(400))
        }
      }
      .padding(.vertical, 4)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .contextMenu {
      if mine || model.tasks.can.manages {
        Button(role: .destructive) {
          Task { await remove(file) }
        } label: {
          Label(tt("common.delete"), systemImage: "trash")
        }
      }
    }
  }

  private func load() async {
    guard let repo = model.tasks.repository else { return }
    do {
      files = try await repo.attachments(taskId: task.id)
      failed = false
    } catch {
      failed = files == nil
    }
  }

  private func upload(_ urls: [URL]) async {
    for url in urls {
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      guard let data = try? Data(contentsOf: url) else {
        model.show(TasksActionError("attach.uploadFailed"))
        continue
      }
      let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
      await send(name: url.lastPathComponent, data: data, type: type)
    }
  }

  /// Pictures from Photos: kept as they are when PNG or JPEG, else made a
  /// JPEG (HEIC, which the website's pages can't show).
  private func upload(_ items: [PhotosPickerItem]) async {
    for (index, item) in items.enumerated() {
      // The photo's own file, for its name (`IMG_4127`), as the website keeps
      // a picked file's name; its bytes when Photos gives no file.
      let picked = try? await item.loadTransferable(type: TasksPickedPhoto.self)
      defer {
        if let picked { try? FileManager.default.removeItem(at: picked.url.deletingLastPathComponent()) }
      }
      var read = picked.flatMap { try? Data(contentsOf: $0.url) }
      if read == nil { read = try? await item.loadTransferable(type: Data.self) }
      guard let data = read else {
        model.show(TasksActionError("attach.uploadFailed"))
        continue
      }
      let kind = item.supportedContentTypes.first
      let original = picked.map { $0.url.deletingPathExtension().lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 }
      // Only a picture without a name of its own is named for when it came (`named`).
      let stamp = original ?? "\(tt("attach.screenshot")) \(TasksWorkWeek.isoDay(Date()))-\(index + 1)"
      if kind?.conforms(to: .png) == true {
        await send(name: stamp + ".png", data: data, type: "image/png")
      } else if kind?.conforms(to: .jpeg) == true {
        await send(name: stamp + ".jpg", data: data, type: "image/jpeg")
      } else if let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) {
        await send(name: stamp + ".jpg", data: jpeg, type: "image/jpeg")
      } else {
        model.show(TasksActionError("attach.uploadFailed"))
      }
    }
  }

  private func send(name: String, data: Data, type: String?) async {
    guard let repo = model.tasks.repository, let me = model.tasks.me else { return }
    if data.count > TasksAttachments.maxBytes {
      model.toast = Toast(
        kind: .error,
        message: tt(
          "attach.tooBig",
          ["name": name, "size": ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file), "limit": limitText]))
      return
    }
    uploading = true
    defer { uploading = false }
    do {
      try await repo.attachFile(taskId: task.id, name: name, data: data, mimeType: type, by: me.id)
      Haptics.play(.success)
      await load()
    } catch let refusal as TasksActionError where refusal.key == "attach.uploadFailed" {
      model.toast = Toast(kind: .error, message: tt("attach.uploadFailed", ["name": name]))
    } catch {
      model.show(error)
    }
  }

  private func addLink() async {
    guard let repo = model.tasks.repository, let me = model.tasks.me else { return }
    do {
      try await repo.attachLink(taskId: task.id, name: linkName, url: linkURL, by: me.id)
      linkName = ""
      linkURL = ""
      linking = false
      await load()
    } catch {
      model.show(error)
    }
  }

  private func open(_ file: TasksAttachment) async {
    if file.kind == "link" {
      guard let text = file.url, let url = URL(string: text) else { return }
      if MahamLinks.isMaham(url) {
        // Maham's own pages open here in the app, never the website.
        openInApp(url)
      } else {
        openURL(url)
      }
      return
    }
    guard let repo = model.tasks.repository, opening == nil else { return }
    opening = file.id
    defer { opening = nil }
    do {
      let data = try await repo.attachmentData(file)
      let url = try AppFiles.write(data, name: file.name, type: file.mimeType ?? "", key: "tasks-\(file.id)")
      FileViewer.show(url)
    } catch {
      model.show(error)
    }
  }

  /// A link to a Maham page: its page here (the task closes first). A Maham
  /// site the app has no page for does nothing, as company links do.
  private func openInApp(_ url: URL) {
    guard let suite else { return }
    if MahamLinks.isTasks(url) {
      router.opened = nil
      suite.tasksLink = url.path + (url.query.map { "?" + $0 } ?? "")
    } else if let path = MahamLinks.path(url), let shellRouter {
      router.opened = nil
      suite.department = .one
      shellRouter.go(path: path)
    }
  }

  private func remove(_ file: TasksAttachment) async {
    guard let repo = model.tasks.repository else { return }
    do {
      try await repo.deleteAttachment(file)
      files?.removeAll { $0.id == file.id }
    } catch {
      model.show(error)
    }
  }
}

/// A picture's thumbnail in the Files list (attachment-panel.tsx's preview):
/// read once and kept while the app runs; the picture icon until then, or if
/// it can't be read.
private struct TasksFileThumb: View {
  let file: TasksAttachment
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var image: UIImage?
  @MainActor private static let kept = NSCache<NSString, UIImage>()

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous)
    ZStack {
      if let image {
        Image(uiImage: image).resizable().scaledToFill()
      } else {
        IconView(.imageIcon, size: 16).foregroundStyle(palette.slate(500))
      }
    }
    .frame(width: 40, height: 40)
    .background(palette.slate(100), in: shape)
    .clipShape(shape)
    .accessibilityHidden(true)
    .task(id: file.id) { await load() }
  }

  private func load() async {
    if let thumb = Self.kept.object(forKey: file.id as NSString) {
      image = thumb
      return
    }
    guard let repo = model.tasks.repository, let data = try? await repo.attachmentData(file),
      let full = UIImage(data: data)
    else { return }
    // Drawn small away from the screen's thread: a photo can be large.
    guard let thumb = await full.byPreparingThumbnail(ofSize: CGSize(width: 120, height: 120)) else { return }
    Self.kept.setObject(thumb, forKey: file.id as NSString)
    image = thumb
  }
}

/// A photo picked from Photos as the file Photos hands over, kept just long
/// enough to read it: its name is the photo's own.
struct TasksPickedPhoto: Transferable {
  let url: URL

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .image) { received in
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let copy = folder.appendingPathComponent(received.file.lastPathComponent)
      try FileManager.default.copyItem(at: received.file, to: copy)
      return TasksPickedPhoto(url: copy)
    }
  }
}
