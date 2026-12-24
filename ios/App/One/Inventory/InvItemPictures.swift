import MahamKit
import PhotosUI
import SwiftUI
import UIKit

// An item's pictures (`ProductPictures`, src/apps/books/features/inventory/
// product-image.tsx): the main one first; each opens full size, and where
// items can be changed a picture is added (from the library or the camera),
// made the main one, rotated, replaced or removed, saved by the ports of
// src/db/product-images.ts (IwProductImages). Shown once the company turns
// item pictures on (Settings → Items and units).

/// `productImageFromFile`: at most 1024 px on its longer side, on white, as JPEG.
enum InvPictureFiles {
  static func jpeg(_ image: UIImage, max: CGFloat = 1024) -> String? {
    let width = image.size.width * image.scale
    let height = image.size.height * image.scale
    guard width > 0, height > 0 else { return nil }
    let scale = min(1, max / Swift.max(width, height))
    let size = CGSize(width: Swift.max(1, (width * scale).rounded()), height: Swift.max(1, (height * scale).rounded()))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { context in
      UIColor.white.setFill()
      context.fill(CGRect(origin: .zero, size: size))
      image.draw(in: CGRect(origin: .zero, size: size))
    }
    return CloudFiles.dataURL(data, type: "image/jpeg")
  }

  /// `rotateImage(src)`: a quarter turn clockwise, as JPEG.
  static func rotated(_ image: UIImage) -> String? {
    let width = image.size.width * image.scale
    let height = image.size.height * image.scale
    guard width > 0, height > 0 else { return nil }
    let size = CGSize(width: height, height: width)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { context in
      UIColor.white.setFill()
      context.fill(CGRect(origin: .zero, size: size))
      context.cgContext.translateBy(x: size.width, y: 0)
      context.cgContext.rotate(by: .pi / 2)
      image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return CloudFiles.dataURL(data, type: "image/jpeg")
  }
}

/// The pictures of an item, in its dialog.
struct InvItemPictures: View {
  let productId: String
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var adding: [PhotosPickerItem] = []
  @State private var replacing: PhotosPickerItem?
  @State private var replaceId: String?
  @State private var picking = false
  @State private var choosing = false
  @State private var camera = false
  @State private var removing: String?
  @State private var busy = false

  var body: some View {
    let one = model.one
    if one.company?["items"]?["images"]?.bool == true, let product = one.record(.products, productId) {
      let ids = one.peek { ctx in IwProductImages.itemImageIds(ctx, product) } ?? []
      VStack(alignment: .leading, spacing: 8) {
        Text(t("Pictures")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
        if ids.isEmpty {
          Text(t("No pictures yet.")).font(.web(14)).foregroundStyle(palette.slate(500))
        }
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
              thumbnail(id, number: index + 1)
            }
            if editable && ids.count < IwProductImages.maxImages {
              addButton(remaining: IwProductImages.maxImages - ids.count)
                .photosPicker(
                  isPresented: $choosing, selection: $adding,
                  maxSelectionCount: IwProductImages.maxImages - ids.count, matching: .images)
            }
          }
        }
      }
      .photosPicker(isPresented: $picking, selection: $replacing, matching: .images)
      .onChange(of: adding) { _, items in
        guard !items.isEmpty else { return }
        Task { await add(items) }
      }
      .onChange(of: replacing) { _, item in
        guard let item, let id = replaceId else { return }
        Task { await replace(id, item) }
      }
      .fullScreenCover(isPresented: $camera) {
        Group {
          CameraPicker { image in
            camera = false
            if let image { Task { await save(images: [image]) } }
          }
          .ignoresSafeArea()
        }
        .ownPage()
      }
      .webDialog(
        isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
        title: t("Remove this picture?"),
        description: ids.first == removing ? t("The next picture becomes the main one.") : nil
      ) {
        EmptyView()
      } footer: {
        WebButton(t("Cancel"), variant: .outline) { removing = nil }
        WebButton(t("Remove"), variant: .danger, loading: busy) {
          guard let id = removing else { return }
          let item = productId
          Task {
            await run(t("Picture removed")) { ctx in try IwProductImages.remove(ctx, productId: item, imageId: id) }
          }
          removing = nil
        }
      }
    }
  }

  private var editable: Bool {
    IwGate.deleteItems && IwGate.edits(model)
  }

  // MARK: Pictures

  private func thumbnail(_ id: String, number: Int) -> some View {
    let main = number == 1
    let name = InvPictureAccessibility.spokenName(number)
    return InvPictureThumb(id: id, main: main)
      .modifier(InvPictureAccessibility(name: name) { open(id) })
      .overlay(alignment: .topTrailing) {
        if editable {
          Menu {
            Button(t("View full size"), systemImage: "arrow.up.left.and.arrow.down.right") { open(id) }
            if !main {
              Button(t("Make main picture"), systemImage: "star") {
                Task {
                  await run(t("Main picture changed")) { ctx in
                    try IwProductImages.setMain(ctx, productId: productId, imageId: id)
                  }
                }
              }
            }
            Button(t("Rotate"), systemImage: "rotate.right") { Task { await rotate(id) } }
            Button(t("Replace"), systemImage: "arrow.triangle.2.circlepath") {
              replaceId = id
              replacing = nil
              picking = true
            }
            Button(t("Remove"), systemImage: "trash", role: .destructive) { removing = id }
          } label: {
            IconView(.moreHorizontal, size: 14)
              .foregroundStyle(palette.slate(700))
              .frame(width: 28, height: 28)
              .background(palette.surface.opacity(0.9), in: Circle())
          }
          .accessibilityLabel(Text(t("Actions for {name}", ["name": name])))
          .padding(4)
        }
      }
      .onTapGesture { open(id) }
  }

  private func addButton(remaining: Int) -> some View {
    Menu {
      Button(remaining > 1 ? t("Choose pictures") : t("Choose a picture"), systemImage: "photo.on.rectangle") {
        adding = []
        choosing = true
      }
      if UIImagePickerController.isSourceTypeAvailable(.camera) {
        Button(t("Take a photo"), systemImage: "camera") { camera = true }
      }
    } label: {
      VStack(spacing: 4) {
        if busy { ProgressView() } else { IconView(.plus, size: 18) }
        Text(t("Add picture")).font(.web(12, .medium))
      }
      .foregroundStyle(palette.slate(600))
      .frame(width: 88, height: 88)
      .overlay(
        RoundedRectangle(cornerRadius: WebRadius.md).stroke(
          palette.slate(300), style: StrokeStyle(lineWidth: 1, dash: [4])))
    }
    .disabled(busy)
  }

  private func open(_ id: String) {
    guard let file = model.one.record(.attachments, id) else { return }
    model.openFile(file)
  }

  // MARK: Saving

  private func add(_ items: [PhotosPickerItem]) async {
    adding = []
    var images: [UIImage] = []
    for item in items {
      if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
        images.append(image)
      }
    }
    guard !images.isEmpty else {
      model.toast = Toast(kind: .error, message: t("Could not read the file."))
      return
    }
    await save(images: images)
  }

  /// `addProductImages(productId, pictures)`.
  private func save(images: [UIImage]) async {
    let pictures = images.enumerated().compactMap { index, image in
      InvPictureFiles.jpeg(image).map {
        IwProductImages.NewImage(name: "picture-\(ISODates.today())-\(index + 1).jpg", dataUrl: $0)
      }
    }
    let id = productId
    await run(nil) { ctx in try IwProductImages.add(ctx, productId: id, images: pictures) }
  }

  private func replace(_ imageId: String, _ item: PhotosPickerItem) async {
    replacing = nil
    replaceId = nil
    guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
      let url = InvPictureFiles.jpeg(image)
    else {
      model.toast = Toast(kind: .error, message: t("Could not read the file."))
      return
    }
    let id = productId
    await run(t("Picture replaced")) { ctx in
      try IwProductImages.replace(ctx, productId: id, imageId: imageId, name: nil, dataUrl: url)
    }
  }

  /// A picture turned a quarter clockwise is stored as a new file, keeping its name.
  private func rotate(_ imageId: String) async {
    guard let image = await AttachmentImages.load(model, id: imageId), let url = InvPictureFiles.rotated(image) else {
      model.toast = Toast(kind: .error, message: t("Could not save the picture."))
      return
    }
    let id = productId
    await run(nil) { ctx in
      try IwProductImages.replace(ctx, productId: id, imageId: imageId, name: nil, dataUrl: url, how: "rotated")
    }
  }

  private func run(_ success: String?, _ body: (WriteContext) throws -> JSONValue) async {
    busy = true
    defer { busy = false }
    do {
      try await model.one.write(body)
      if let success { model.toast = Toast(kind: .success, message: success) }
    } catch {
      DcWrite.fail(model, error)
    }
  }
}

/// One picture, 88 pt square, "Main" on the first.
private struct InvPictureThumb: View {
  let id: String
  let main: Bool
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var loaded: UIImage?

  var body: some View {
    let image = AttachmentImages.local(model.one.record(.attachments, id)) ?? loaded
    ZStack(alignment: .bottomLeading) {
      if let image {
        Image(uiImage: image).resizable().scaledToFill()
      } else {
        palette.slate(100)
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      if main {
        Text(t("Main"))
          .font(.web(11, .medium))
          .foregroundStyle(.white)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(.black.opacity(0.55), in: Capsule())
          .padding(4)
      }
    }
    .frame(width: 88, height: 88)
    .clipShape(RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.md).stroke(palette.slate(200), lineWidth: 1))
    .contentShape(Rectangle())
    .task(id: id) { loaded = await AttachmentImages.load(model, id: id) }
  }
}

/// A thumbnail to VoiceOver: one button named as the web's
/// (product-image.tsx's `aria-label`), which shows the picture full size.
private struct InvPictureAccessibility: ViewModifier {
  let name: String
  let open: () -> Void

  /// "Main picture" for the first, "Picture 2" and on for the rest.
  static func spokenName(_ number: Int) -> String {
    number == 1 ? t("Main picture") : t("Picture {number}", ["number": String(number)])
  }

  func body(content: Content) -> some View {
    content
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(name))
      .accessibilityHint(Text(t("View full size")))
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { open() }
  }
}

/// A picture chosen for an item not saved yet (`pending` in
/// `ProductImageEditor`): what is stored with the item, and a copy to show.
struct InvPendingPicture: Identifiable {
  let id = UUID()
  var image: IwProductImages.NewImage
  var preview: UIImage

  init?(_ image: UIImage, name: String) {
    guard let url = InvPictureFiles.jpeg(image), let preview = Self.preview(url) else { return nil }
    self.image = IwProductImages.NewImage(name: name, dataUrl: url)
    self.preview = preview
  }

  /// The stored copy, as a picture.
  static func preview(_ dataURL: String) -> UIImage? {
    CloudFiles.decode(dataURL: dataURL).flatMap { UIImage(data: $0.data) }
  }
}

/// A new item's pictures (`ProductImageEditor` with `saved` false): kept
/// with the form, made the main one, rotated, replaced or removed there,
/// and saved once the item is (`IwItemSaving`).
struct InvNewItemPictures: View {
  @Binding var pictures: [InvPendingPicture]
  /// While pictures are being read: the item waits for them.
  @Binding var reading: Bool
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var adding: [PhotosPickerItem] = []
  @State private var replacing: PhotosPickerItem?
  @State private var replaceId: UUID?
  @State private var picking = false
  @State private var choosing = false
  @State private var camera = false
  /// Reads of chosen pictures not ended yet.
  @State private var reads = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(t("Pictures")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
      if pictures.isEmpty {
        Text(t("No pictures yet.")).font(.web(14)).foregroundStyle(palette.slate(500))
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(Array(pictures.enumerated()), id: \.element.id) { index, picture in
            thumbnail(picture, number: index + 1)
          }
          if pictures.count < IwProductImages.maxImages {
            addButton(remaining: IwProductImages.maxImages - pictures.count)
              .photosPicker(
                isPresented: $choosing, selection: $adding,
                maxSelectionCount: IwProductImages.maxImages - pictures.count, matching: .images)
          }
        }
      }
    }
    .photosPicker(isPresented: $picking, selection: $replacing, matching: .images)
    .onChange(of: adding) { _, items in
      guard !items.isEmpty else { return }
      Task { await add(items) }
    }
    .onChange(of: replacing) { _, item in
      guard let item, let id = replaceId else { return }
      Task { await replace(id, item) }
    }
    .fullScreenCover(isPresented: $camera) {
      Group {
        CameraPicker { image in
          camera = false
          if let image { append([image]) }
        }
        .ignoresSafeArea()
      }
      .ownPage()
    }
  }

  private func thumbnail(_ picture: InvPendingPicture, number: Int) -> some View {
    let main = number == 1
    let name = InvPictureAccessibility.spokenName(number)
    return ZStack(alignment: .bottomLeading) {
      Image(uiImage: picture.preview).resizable().scaledToFill()
      if main {
        Text(t("Main"))
          .font(.web(11, .medium))
          .foregroundStyle(.white)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(.black.opacity(0.55), in: Capsule())
          .padding(4)
      }
    }
    .frame(width: 88, height: 88)
    .clipShape(RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.md).stroke(palette.slate(200), lineWidth: 1))
    .contentShape(Rectangle())
    .modifier(InvPictureAccessibility(name: name) { open(picture) })
    .overlay(alignment: .topTrailing) {
      Menu {
        Button(t("View full size"), systemImage: "arrow.up.left.and.arrow.down.right") { open(picture) }
        if !main {
          Button(t("Make main picture"), systemImage: "star") { makeMain(picture.id) }
        }
        Button(t("Rotate"), systemImage: "rotate.right") { rotate(picture.id) }
        Button(t("Replace"), systemImage: "arrow.triangle.2.circlepath") {
          replaceId = picture.id
          replacing = nil
          picking = true
        }
        Button(t("Remove"), systemImage: "trash", role: .destructive) {
          pictures.removeAll { $0.id == picture.id }
        }
      } label: {
        IconView(.moreHorizontal, size: 14)
          .foregroundStyle(palette.slate(700))
          .frame(width: 28, height: 28)
          .background(palette.surface.opacity(0.9), in: Circle())
      }
      .accessibilityLabel(Text(t("Actions for {name}", ["name": name])))
      .padding(4)
    }
    .onTapGesture { open(picture) }
  }

  private func addButton(remaining: Int) -> some View {
    Menu {
      Button(remaining > 1 ? t("Choose pictures") : t("Choose a picture"), systemImage: "photo.on.rectangle") {
        adding = []
        choosing = true
      }
      if UIImagePickerController.isSourceTypeAvailable(.camera) {
        Button(t("Take a photo"), systemImage: "camera") { camera = true }
      }
    } label: {
      VStack(spacing: 4) {
        if reading { ProgressView() } else { IconView(.plus, size: 18) }
        Text(t("Add picture")).font(.web(12, .medium))
      }
      .foregroundStyle(palette.slate(600))
      .frame(width: 88, height: 88)
      .overlay(
        RoundedRectangle(cornerRadius: WebRadius.md).stroke(
          palette.slate(300), style: StrokeStyle(lineWidth: 1, dash: [4])))
    }
    .disabled(reading)
  }

  /// `openAttachment({ dataUrl, type })`: the picture full size.
  private func open(_ picture: InvPendingPicture) {
    model.openFile([
      "id": .string(picture.id.uuidString), "name": .string(picture.image.name), "type": "image/jpeg",
      "dataUrl": .string(picture.image.dataUrl),
    ])
  }

  private func makeMain(_ id: UUID) {
    guard let index = pictures.firstIndex(where: { $0.id == id }) else { return }
    let picture = pictures.remove(at: index)
    pictures.insert(picture, at: 0)
  }

  private func rotate(_ id: UUID) {
    guard let index = pictures.firstIndex(where: { $0.id == id }),
      let url = InvPictureFiles.rotated(pictures[index].preview), let preview = InvPendingPicture.preview(url)
    else {
      model.toast = Toast(kind: .error, message: t("Could not save the picture."))
      return
    }
    pictures[index].image.dataUrl = url
    pictures[index].preview = preview
  }

  private func read(_ items: [PhotosPickerItem]) async -> [UIImage] {
    // Adding and replacing can overlap: Save waits for every read.
    reads += 1
    reading = true
    defer {
      reads -= 1
      reading = reads > 0
    }
    var images: [UIImage] = []
    for item in items {
      if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
        images.append(image)
      }
    }
    return images
  }

  private func add(_ items: [PhotosPickerItem]) async {
    adding = []
    let images = await read(items)
    guard !images.isEmpty else {
      model.toast = Toast(kind: .error, message: t("Could not read the file."))
      return
    }
    append(images)
  }

  private func append(_ images: [UIImage]) {
    let start = pictures.count
    let added = images.enumerated().compactMap { index, image in
      InvPendingPicture(image, name: "picture-\(ISODates.today())-\(start + index + 1).jpg")
    }
    pictures.append(contentsOf: added.prefix(max(0, IwProductImages.maxImages - pictures.count)))
  }

  private func replace(_ id: UUID, _ item: PhotosPickerItem) async {
    replacing = nil
    replaceId = nil
    guard let image = await read([item]).first, let index = pictures.firstIndex(where: { $0.id == id }),
      let picture = InvPendingPicture(image, name: pictures[index].image.name)
    else {
      model.toast = Toast(kind: .error, message: t("Could not read the file."))
      return
    }
    pictures[index].image = picture.image
    pictures[index].preview = picture.preview
  }
}
