import MahamKit
import PDFKit
import SwiftUI
import UIKit

// A document's PDF shown in its page, as the web shows it beside the
// summary (`view.tsx`: `PdfPreview` of `useLivePdf(doc, company, client)`;
// a purchase order's "What the supplier receives" in `bill-view.tsx`): the
// web's own PDF, made by the app's PDF renderer once the page is on screen,
// its sheets one under the other. What was made is kept for the document as
// it is, so coming back to the page shows it at once, and Download PDF
// uses it instead of making it again; a change of the document, its
// contact or the company, or a new day, makes it again.

/// The PDFs made for documents' pages, kept while the app is open.
@MainActor
enum DcPdfPreviews {
  /// A document's PDF as made for its page, and its sheets as images.
  struct Made {
    /// What it was made from (`key`).
    let key: Int
    let pdf: PDFRenderer.Made
    let pages: [UIImage]
  }

  /// Most recent last; a few documents at most.
  private static var kept: [String: Made] = [:]
  private static var order: [String] = []
  private static let limit = 4
  /// The sheets shown at most (`maxPages`).
  static let maxPages = 20

  /// What a document's PDF is made from: the document as it is, its contact,
  /// the company's settings, the language, and the day. The printed payment
  /// link and its QR are chosen by today's date (`paymentLinkOf(doc,
  /// company, today())`: the document's own until it expires, then the
  /// company's), so a PDF kept from another day is made again, as the web
  /// makes it at every opening.
  static func key(_ model: AppModel, doc: JSONValue) -> Int {
    var hasher = Hasher()
    hasher.combine(doc)
    hasher.combine(doc.text("clientId").flatMap { model.one.record(.clients, $0) })
    let company = model.one.company
    hasher.combine(company?.text("id"))
    hasher.combine(company?.text("updatedAt"))
    hasher.combine(LanguageStore.shared.isArabic)
    hasher.combine(ISODates.today())
    return hasher.finalize()
  }

  /// The PDF made for the document as it is now, if any.
  static func made(_ model: AppModel, doc: JSONValue) -> Made? {
    guard let found = kept[doc.rid], found.key == Self.key(model, doc: doc) else { return nil }
    return found
  }

  /// The last PDF made for the document, as it is or as it was.
  static func last(_ id: String) -> Made? { kept[id] }

  /// Makes the document's PDF as the web's page shows it (a draft with its
  /// DRAFT watermark) and keeps it.
  static func make(_ model: AppModel, type: DocType, doc: JSONValue) async throws -> Made {
    let madeFrom = Self.key(model, doc: doc)
    let company = model.one.company ?? .null
    let client = doc.text("clientId").flatMap { model.one.record(.clients, $0) }
    let pictures = await PDFItemImages.of(model, doc: doc, company: company)
    let pdf = try await PDFRenderer.shared.document(
      doc, company: company, client: client, type: type, itemImages: pictures)
    let data = pdf.data
    let most = maxPages
    // Drawn away from the screen's thread: a long document doesn't hold the page up.
    let sheets = await Task.detached(priority: .userInitiated) { DcPdfSheets.images(data, limit: most) }.value
    let made = Made(key: madeFrom, pdf: pdf, pages: sheets.compactMap { UIImage(data: $0) })
    keep(doc.rid, made)
    return made
  }

  private static func keep(_ id: String, _ made: Made) {
    kept[id] = made
    order.removeAll { $0 == id }
    order.append(id)
    while order.count > limit { kept[order.removeFirst()] = nil }
  }
}

/// A PDF's pages as images (JPEG), as the web draws them on canvases.
enum DcPdfSheets {
  /// Pixels across a sheet: sharp on a phone, and on an iPad's page.
  static let width: CGFloat = 1000

  static func images(_ data: Data, limit: Int) -> [Data] {
    guard let document = PDFDocument(data: data) else { return [] }
    var out: [Data] = []
    for index in 0..<min(document.pageCount, limit) {
      guard let page = document.page(at: index) else { continue }
      let bounds = page.bounds(for: .mediaBox)
      guard bounds.width > 0, bounds.height > 0 else { continue }
      let size = CGSize(width: width, height: (width * bounds.height / bounds.width).rounded())
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = true
      let jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { context in
        UIColor.white.setFill()
        context.fill(CGRect(origin: .zero, size: size))
        // PDF space has its origin at the bottom.
        let cg = context.cgContext
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: size.width / bounds.width, y: -size.height / bounds.height)
        page.draw(with: .mediaBox, to: cg)
      }
      out.append(jpeg)
    }
    return out
  }
}

/// `PdfPreview`: the document's sheets on slate, "Preparing preview…" until
/// they are made, "Updating…" while a change is made again, or why it
/// couldn't be made.
struct DcPdfPreview: View {
  let type: DocType
  let doc: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var shown: DcPdfPreviews.Made?
  @State private var failed: String?

  var body: some View {
    let key = DcPdfPreviews.key(model, doc: doc)
    let sheets = shown ?? DcPdfPreviews.last(doc.rid)
    VStack(spacing: 16) {
      if let sheets, !sheets.pages.isEmpty {
        ForEach(Array(sheets.pages.enumerated()), id: \.offset) { index, page in
          Image(uiImage: page)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            .shadow(color: Color(red: 15 / 255, green: 23 / 255, blue: 42 / 255).opacity(0.12), radius: 1.5, y: 1)
            .shadow(color: Color(red: 15 / 255, green: 23 / 255, blue: 42 / 255).opacity(0.18), radius: 12, y: 8)
            .accessibilityLabel(Text(t("Page {number}", ["number": String(index + 1)])))
        }
      } else if failed == nil {
        // A sheet of A4 while it is made.
        Color.white
          .aspectRatio(1 / 1.414, contentMode: .fit)
          .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
          .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
          .overlay {
            HStack(spacing: 8) {
              ProgressView().controlSize(.small)
              Text(t("Preparing preview…")).font(.web(14)).foregroundStyle(palette.slate(500))
            }
          }
      }
      if let failed {
        HStack(alignment: .top, spacing: 8) {
          IconView(.triangleAlert, size: 16).padding(.top, 1)
          Text(failed).font(.web(14)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(palette[.red(700)])
        .padding(12)
        .background(palette[.red(50)], in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: WebRadius.lg).stroke(palette[.red(200)], lineWidth: 1))
      }
    }
    .overlay(alignment: .topTrailing) {
      if let sheets, sheets.key != key, failed == nil {
        HStack(spacing: 6) {
          ProgressView().controlSize(.mini)
          Text(t("Updating…")).font(.web(12)).foregroundStyle(palette.slate(600))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.surface.opacity(0.9), in: Capsule())
        .overlay(Capsule().stroke(palette.slate(200), lineWidth: 1))
        .padding(12)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity)
    .background(palette.slate(200).opacity(0.6), in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
    .task(id: key) { await load(key) }
  }

  /// Made once the page shows (and again when the document changes), unless it is kept as it is.
  private func load(_ key: Int) async {
    if let made = DcPdfPreviews.made(model, doc: doc) {
      shown = made
      failed = nil
      return
    }
    // A change made in a burst (typing on another device) is made once.
    if shown != nil || DcPdfPreviews.last(doc.rid) != nil {
      try? await Task.sleep(for: .milliseconds(400))
      if Task.isCancelled { return }
    }
    do {
      let made = try await DcPdfPreviews.make(model, type: type, doc: doc)
      guard !Task.isCancelled else { return }
      shown = made
      failed = nil
    } catch {
      guard !Task.isCancelled else { return }
      failed = DcPdf.message(error)
    }
  }
}
