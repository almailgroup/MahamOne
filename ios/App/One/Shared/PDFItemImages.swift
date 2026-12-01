import MahamKit
import UIKit

/// `itemImagesOf(doc, company)` (src/components/pdf/use-pdf.ts): small
/// copies of the main pictures of the document's items, by item id, when the
/// company's items have pictures and the document's design prints them.
///
/// The website prints the pictures that device already has, and it keeps
/// every file up to 1.5 MB after each sync, so in practice all of them. The
/// app keeps no files with the sync, so a picture not here yet is fetched
/// (and kept while the app runs, `AttachmentImages`), all of them together
/// for a few seconds at most: one still not here then is left out, so it
/// never holds up the PDF, as on the website.
@MainActor
enum PDFItemImages {
  /// `ITEM_IMAGE_PX`: the longer side of each copy, in pixels.
  static let size: CGFloat = 160
  /// How long the pictures not on this iPhone are waited for, in all.
  static let wait: Duration = .seconds(4)

  static func of(_ model: AppModel, doc: JSONValue, company: JSONValue) async -> [String: String]? {
    guard company["items"]?["images"]?.bool == true, prints(doc, company) else { return nil }
    var seen = Set<String>()
    let productIds = (doc["items"]?.array ?? []).compactMap { item -> String? in
      guard let id = item["productId"]?.string, !id.isEmpty, seen.insert(id).inserted else { return nil }
      return id
    }
    // `mainProductImages`: the first of each item's pictures.
    let mains = productIds.compactMap { id -> (product: String, image: String)? in
      guard let image = model.one.record(.products, id)?["imageIds"]?.array?.first?.string, !image.isEmpty else {
        return nil
      }
      return (id, image)
    }
    guard !mains.isEmpty else { return nil }
    let found = Found()
    var missing: [(product: String, image: String)] = []
    for main in mains {
      if let here = AttachmentImages.local(model.one.record(.attachments, main.image)) {
        found.images[main.product] = here
      } else {
        missing.append(main)
      }
    }
    if !missing.isEmpty {
      // One fetch a picture, all at once.
      found.left = missing.count
      for main in missing {
        Task { @MainActor in
          if let image = await AttachmentImages.load(model, id: main.image) { found.images[main.product] = image }
          found.left -= 1
        }
      }
      // Whichever comes first: every picture, or the time allowed. Those
      // still coming carry on and are kept for the next PDF.
      let start = ContinuousClock.now
      while found.left > 0, ContinuousClock.now - start < wait {
        // The PDF is no longer wanted (another document, the page closed).
        do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
      }
    }
    var images: [String: String] = [:]
    for (product, image) in found.images {
      if let url = thumbnail(image) { images[product] = url }
    }
    return images.isEmpty ? nil : images
  }

  /// `documentLayout(doc, company).showItemImages`: the type's own design
  /// (not bills' and vendor credits', which aren't printed with one), else
  /// the company's.
  private static func prints(_ doc: JSONValue, _ company: JSONValue) -> Bool {
    let type = doc["type"]?.string ?? ""
    let branding = company["branding"]
    let own = type == "bill" || type == "vendor_credit" ? nil : branding?["byType"]?[type]?["layout"]
    let layout = own.flatMap { $0.isNull ? nil : $0 } ?? branding?["layout"]
    return layout?["showItemImages"]?.bool == true
  }

  /// `jpegOf(img, 160, 0.8)`: at most 160 pixels on the longer side, on
  /// white, as a JPEG data URL.
  private static func thumbnail(_ image: UIImage) -> String? {
    let width = max(image.size.width * image.scale, 1)
    let height = max(image.size.height * image.scale, 1)
    let scale = min(1, size / max(width, height))
    let target = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let drawn = UIGraphicsImageRenderer(size: target, format: format).image { context in
      UIColor.white.setFill()
      context.fill(CGRect(origin: .zero, size: target))
      image.draw(in: CGRect(origin: .zero, size: target))
    }
    guard let jpeg = drawn.jpegData(compressionQuality: 0.8) else { return nil }
    return "data:image/jpeg;base64," + jpeg.base64EncodedString()
  }

  /// The pictures found so far.
  @MainActor private final class Found {
    var images: [String: UIImage] = [:]
    /// Fetches not ended yet.
    var left = 0
  }
}
