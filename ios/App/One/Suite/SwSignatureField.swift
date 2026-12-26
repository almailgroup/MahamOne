import MahamKit
import PhotosUI
import SwiftUI
import UIKit

// The printed signature (src/features/company/signature-field.tsx,
// signature-pad.tsx): uploaded or drawn here, in its own colours or in blue
// ink. The blue version is made once and printed as it is; the upload is
// kept beside it (`signatureOriginal`) so the ink can be changed back.

enum SwInkImages {
  /// The upload kept with a blue signature, smaller: the company record also carries the logo.
  static let originalSize: CGFloat = 600

  /// A picture's pixels as a canvas gives them: RGBA, not premultiplied.
  static func pixels(_ image: CGImage) -> (data: [UInt8], width: Int, height: Int)? {
    let width = image.width
    let height = image.height
    var data = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return nil }
    var i = 0
    while i < data.count {
      let alpha = Int(data[i + 3])
      if alpha > 0 && alpha < 255 {
        for k in 0..<3 { data[i + k] = UInt8(min(255, (Int(data[i + k]) * 255 + alpha / 2) / alpha)) }
      }
      i += 4
    }
    return (data, width, height)
  }

  /// RGBA pixels (not premultiplied) as a picture.
  static func image(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
    var data = pixels
    var i = 0
    while i < data.count {
      let alpha = Int(data[i + 3])
      for k in 0..<3 { data[i + k] = UInt8((Int(data[i + k]) * alpha + 127) / 255) }
      i += 4
    }
    return data.withUnsafeMutableBytes { buffer -> CGImage? in
      CGContext(
        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
    }
  }

  static func dataURL(_ image: CGImage) -> String? {
    UIImage(cgImage: image).pngData().map { "data:image/png;base64,\($0.base64EncodedString())" }
  }

  /// `inkImage(src, 'blue')`: dark strokes blue, the paper transparent.
  static func blue(_ dataURL: String) -> String? {
    guard let source = SwImages.image(dataURL)?.cgImage, let read = pixels(source),
      let made = image(SignatureInk.bluePixels(read.data), width: read.width, height: read.height)
    else { return nil }
    return self.dataURL(made)
  }

  /// `imageInk(src)`: blue when it was made so.
  static func isBlue(_ dataURL: String) -> Bool {
    guard let source = SwImages.image(dataURL)?.cgImage, let read = pixels(source) else { return false }
    return SignatureInk.isBlue(read.data)
  }

  /// `normalizeImage(src, maxSize)`: a PNG at most this size.
  static func normalized(_ dataURL: String, maxSize: CGFloat = 800) -> String? {
    guard let comma = dataURL.firstIndex(of: ","),
      let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]))
    else { return nil }
    return SwImages.normalized(data, maxSize: maxSize)
  }
}

struct SwSignatureField: View {
  @Binding var draft: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var item: PhotosPickerItem?
  @State private var drawing = false
  @State private var busy = false
  /// A blue signature replaced by an older version of the app is in its own colours.
  @State private var replaced: String?

  private var branding: JSONValue { draft["branding"] ?? .object([:]) }
  private var signature: String? { branding["signature"]?.string }
  private var chosen: String { branding["signatureInk"]?.string ?? "original" }
  private var ink: String {
    chosen == "blue" && signature != nil && replaced == signature ? "original" : chosen
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(t("Authorised signature")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
      Text(
        t(
          "Sign on white paper and take a photo, draw it here, or use a transparent PNG. It is a printed signature, not an electronic one."
        )
      )
      .font(.web(12))
      .foregroundStyle(palette.slate(500))
      HStack(spacing: 12) {
        if let signature, let image = SwImages.image(signature) {
          Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(width: 96, height: 64)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(200), lineWidth: 1))
            .accessibilityLabel(Text(t("Authorised signature")))
        }
        if busy { ProgressView() }
      }
      FlowLayout(spacing: 8, lineSpacing: 8) {
        PhotoPickButton(selection: $item) {
          HStack(spacing: 6) {
            IconView(.upload, size: 16)
            Text(t("Upload signature")).font(.web(14, .medium))
          }
          .foregroundStyle(palette.slate(700))
          .padding(.horizontal, 12)
          .frame(height: 36)
          .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(300), lineWidth: 1))
        }
        .disabled(busy)
        WebButton(t("Draw signature"), icon: .penLine, variant: .outline, size: .sm) { drawing = true }
          .disabled(busy)
        if signature != nil {
          WebButton(t("Remove"), variant: .ghost, size: .sm) { setPicture(nil) }
        }
      }
      HStack(spacing: 12) {
        Text(t("Ink")).font(.web(14)).foregroundStyle(palette.slate(700))
        Segmented(
          selection: Binding(get: { ink }, set: { setInk($0) }),
          options: [SegmentOption("original", t("Original")), SegmentOption("blue", t("Blue ink"))], small: true)
      }
      Text(t("Blue ink turns dark strokes blue and the paper transparent. The upload is kept."))
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
    }
    .onChange(of: item) { _, picked in
      guard let picked else { return }
      Task {
        let data = try? await picked.loadTransferable(type: Data.self)
        item = nil
        guard let data, let picture = SwImages.normalized(data) else {
          model.toast = Toast(kind: .error, message: t("Could not use this image."))
          return
        }
        setPicture(picture)
      }
    }
    .task(id: signature) {
      guard chosen == "blue", let signature else { return }
      if !SwInkImages.isBlue(signature) { replaced = signature }
    }
    .sheet(isPresented: $drawing) {
      Group {
        SwSignaturePad { drawn in
          drawing = false
          if let drawn { setPicture(drawn) }
        }
      }
      .ownPage()
    }
  }

  private func set(_ patch: [String: JSONValue?]) {
    var next = branding
    for (key, value) in patch { next.set(key, value ?? .null) }
    draft.set("branding", next)
  }

  /// `setPicture(upload)`: a new picture (uploaded or drawn), in the ink chosen.
  private func setPicture(_ upload: String?) {
    // Fields an older version never wrote stay unwritten unless the ink is changed.
    let hadOriginal = branding["signatureOriginal"]?.string != nil
    guard let upload else {
      var patch: [String: JSONValue?] = ["signature": .null]
      if hadOriginal { patch["signatureOriginal"] = .null }
      set(patch)
      return
    }
    if ink == "blue" {
      busy = true
      defer { busy = false }
      guard let blue = SwInkImages.blue(upload) else {
        model.toast = Toast(kind: .error, message: t("Could not use this image."))
        return
      }
      set([
        "signature": .string(blue),
        "signatureOriginal": SwInkImages.normalized(upload, maxSize: SwInkImages.originalSize).map(JSONValue.string),
        "signatureInk": .string("blue"),
      ])
    } else {
      var patch: [String: JSONValue?] = ["signature": .string(upload)]
      if hadOriginal { patch["signatureOriginal"] = .null }
      if branding["signatureInk"] != nil { patch["signatureInk"] = .string("original") }
      set(patch)
    }
  }

  /// `setInk(next)`.
  private func setInk(_ next: String) {
    guard next != ink, !busy else { return }
    let source = ink == "blue" ? (branding["signatureOriginal"]?.string ?? signature) : signature
    guard signature != nil, let source else {
      set(["signatureInk": .string(next)])
      return
    }
    if next == "blue" {
      busy = true
      defer { busy = false }
      guard let blue = SwInkImages.blue(source) else {
        model.toast = Toast(kind: .error, message: t("Could not use this image."))
        return
      }
      set([
        "signature": .string(blue),
        "signatureOriginal": SwInkImages.normalized(source, maxSize: SwInkImages.originalSize).map(JSONValue.string),
        "signatureInk": .string("blue"),
      ])
    } else {
      set(["signature": .string(source), "signatureOriginal": .null, "signatureInk": .string("original")])
    }
  }
}

/// `SignaturePad`: signed in the box with a finger or a pen, then cut to what was drawn.
private struct SwSignaturePad: View {
  let onDone: (String?) -> Void
  @Environment(\.palette) private var palette
  @Environment(\.displayScale) private var displayScale
  @State private var strokes: [[CGPoint]] = []
  @State private var drawingStroke = false
  @State private var size: CGSize = .zero

  /// `PEN`.
  private static let pen = Color(red: 17 / 255, green: 24 / 255, blue: 39 / 255)

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 16) {
        Text(t("Sign in the box with your finger, a pen or the mouse."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
        pad
          .frame(height: 220)
          .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(300), lineWidth: 1))
          .accessibilityLabel(Text(t("Signature pad")))
        HStack(spacing: 8) {
          WebButton(t("Clear"), icon: .eraser, variant: .ghost) { strokes = [] }
          Spacer(minLength: 0)
          WebButton(t("Cancel"), variant: .outline) { onDone(nil) }
          WebButton(t("Use this signature"), haptic: .drawn) { onDone(export()) }
            .disabled(strokes.isEmpty)
        }
        Spacer(minLength: 0)
      }
      .padding(20)
      .navigationTitle(t("Draw your signature"))
      .navigationBarTitleDisplayMode(.inline)
    }
    .interactiveDismissDisabled(!strokes.isEmpty)
  }

  private var pad: some View {
    GeometryReader { geometry in
      Canvas { context, _ in SwSignaturePad.render(strokes, in: &context) }
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
              if drawingStroke, !strokes.isEmpty {
                strokes[strokes.count - 1].append(value.location)
              } else {
                drawingStroke = true
                Haptics.play(.tick)
                strokes.append([value.location])
              }
            }
            .onEnded { _ in drawingStroke = false }
        )
        .onAppear { size = geometry.size }
        .onChange(of: geometry.size) { _, new in size = new }
    }
  }

  /// The drawing cut to what was drawn, 8 points around it, as a PNG (`normalizeImage`).
  @MainActor
  private func export() -> String? {
    let lines = strokes
    let renderer = ImageRenderer(
      content: Canvas { context, _ in
        var copy = context
        SwSignaturePad.render(lines, in: &copy)
      }
      .frame(width: size.width, height: size.height))
    renderer.scale = displayScale
    renderer.isOpaque = false
    guard let image = renderer.cgImage, let read = SwInkImages.pixels(image),
      let box = SignatureInk.bounds(
        read.data, width: read.width, height: read.height, margin: Int((8 * displayScale).rounded()))
    else { return nil }
    guard let cut = image.cropping(to: CGRect(x: box.x, y: box.y, width: box.width, height: box.height)),
      let png = UIImage(cgImage: cut).pngData()
    else { return nil }
    return SwImages.normalized(png)
  }

  private static func render(_ strokes: [[CGPoint]], in context: inout GraphicsContext) {
    for stroke in strokes {
      guard let first = stroke.first else { continue }
      if stroke.count == 1 {
        context.fill(
          Path(ellipseIn: CGRect(x: first.x - 1.25, y: first.y - 1.25, width: 2.5, height: 2.5)), with: .color(pen))
        continue
      }
      var path = Path()
      path.move(to: first)
      for point in stroke.dropFirst() { path.addLine(to: point) }
      context.stroke(path, with: .color(pen), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
    }
  }
}
