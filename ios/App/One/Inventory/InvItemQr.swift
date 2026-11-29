import CoreImage
import CoreImage.CIFilterBuiltins
import MahamKit
import SwiftUI
import UIKit

// The QR code of an item's SKU (`ItemQr`, src/apps/books/features/inventory/
// item-qr.tsx): what a scanner types into item search, and what labels print.

/// The SKU's QR code, 80pt square on white with a slate ring.
struct InvItemQr: View {
  let sku: String
  @Environment(\.palette) private var palette

  var body: some View {
    let code = sku.trimmingCharacters(in: .whitespacesAndNewlines)
    ZStack {
      Color.white
      if let image = InvQrImages.image(code) {
        Image(uiImage: image).interpolation(.none).resizable().scaledToFit().padding(6)
          .accessibilityLabel(Text(t("QR code of {sku}", ["sku": code])))
      }
    }
    .frame(width: 80, height: 80)
    .clipShape(RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.md).stroke(palette.slate(200), lineWidth: 1))
  }
}

/// The box beside an item's details: its QR code, what it is for, and Print label.
struct InvItemQrBox<Below: View>: View {
  let sku: String
  @ViewBuilder let below: () -> Below
  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 16) {
      InvItemQr(sku: sku)
      VStack(alignment: .leading, spacing: 8) {
        Text(t("The QR code of the SKU, for labels: a scanner types it into item search."))
          .font(.web(14))
          .foregroundStyle(palette.slate(600))
          .fixedSize(horizontal: false, vertical: true)
        below()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(12)
    .overlay(RoundedRectangle(cornerRadius: WebRadius.lg).stroke(palette.slate(200), lineWidth: 1))
  }
}

@MainActor
enum InvQrImages {
  private static var cache: [String: UIImage] = [:]
  private static let context = CIContext()

  static func image(_ text: String) -> UIImage? {
    guard !text.isEmpty else { return nil }
    if let cached = cache[text] { return cached }
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
      let cg = context.createCGImage(output, from: output.extent)
    else { return nil }
    let image = UIImage(cgImage: cg)
    cache[text] = image
    return image
  }
}
