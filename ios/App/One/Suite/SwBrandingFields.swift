import MahamKit
import PhotosUI
import SwiftUI
import UIKit

// The company profile's Branding (src/pages/settings/company.tsx): the
// logo and colour printed on documents, and the stamp and signature that
// make them official. Pictures are kept as the web keeps them: PNG data
// URLs scaled to fit (SwImages.normalized).

struct SwBrandingFields: View {
  @Binding var draft: JSONValue
  @Environment(\.palette) private var palette

  var body: some View {
    SwSettingsCard(
      t("Branding"),
      description: t("Your logo and colour on documents, and the stamp and signature that make them official.")
    ) {
      SwPictureField(label: t("Logo"), upload: t("Upload logo"), value: branding("logo"))
      VStack(alignment: .leading, spacing: 8) {
        Text(t("Brand colour")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
        ColorPicker(
          selection: Binding(
            get: { Color(uiColor: SwImages.color(accent) ?? .systemIndigo) },
            set: { setBranding("accentColor", .string(SwImages.hex(UIColor($0)))) }),
          supportsOpacity: false
        ) {
          Text(accent.uppercased())
            .font(.web(14))
            .foregroundStyle(palette.slate(700))
            .environment(\.layoutDirection, .leftToRight)
        }
        .modifier(SwColourAccessibility(hex: accent))
      }
      SwPictureField(
        label: t("Company stamp"), upload: t("Upload stamp"),
        description: t("A PNG with a transparent background looks best."), value: branding("stamp"))
      // Uploaded or drawn, in its own colours or in blue ink.
      SwSignatureField(draft: $draft)
      Text(
        t(
          "Drafts print without the stamp and signature, under a DRAFT watermark, so they can’t pass for the documents you send."
        )
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var accent: String { draft["branding"]?["accentColor"]?.string ?? "#4f46e5" }

  private func branding(_ key: String) -> Binding<String?> {
    Binding(
      get: { draft["branding"]?[key]?.string },
      set: { setBranding(key, $0.map(JSONValue.string) ?? .null) })
  }

  /// `setBranding(patch)`; nil takes the field away.
  private func setBranding(_ key: String, _ value: JSONValue?) {
    var branding = draft["branding"] ?? .object([:])
    branding.set(key, value)
    draft.set("branding", branding)
  }
}

/// A colour well to VoiceOver as the web's colour input (`ColorField`): "Pick
/// a colour", with the code it shows beside it as its value.
struct SwColourAccessibility: ViewModifier {
  let hex: String

  func body(content: Content) -> some View {
    content
      .accessibilityLabel(Text(t("Pick a colour")))
      .accessibilityValue(Text(hex.uppercased()))
  }
}

/// A picture kept with the company: shown, changed from the photo library, or removed.
struct SwPictureField: View {
  let label: String
  let upload: String
  var description: String?
  @Binding var value: String?
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var item: PhotosPickerItem?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(label).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
      if let description {
        Text(description).font(.web(12)).foregroundStyle(palette.slate(500))
      }
      HStack(spacing: 12) {
        if let value, let image = SwImages.image(value) {
          Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(width: 64, height: 64)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(200), lineWidth: 1))
            .accessibilityLabel(Text(label))
        }
        PhotosPicker(selection: $item, matching: .images) {
          HStack(spacing: 6) {
            IconView(.upload, size: 16)
            Text(upload).font(.web(14, .medium))
          }
          .foregroundStyle(palette.slate(700))
          .padding(.horizontal, 12)
          .frame(height: 36)
          .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(300), lineWidth: 1))
        }
        if value != nil {
          WebButton(t("Remove"), variant: .ghost, size: .sm) { value = nil }
        }
      }
    }
    .onChange(of: item) { _, picked in
      guard let picked else { return }
      Task {
        if let data = try? await picked.loadTransferable(type: Data.self), let picture = SwImages.normalized(data) {
          value = picture
        } else {
          model.toast = Toast(kind: .error, message: t("Could not use this image."))
        }
        item = nil
      }
    }
  }
}
