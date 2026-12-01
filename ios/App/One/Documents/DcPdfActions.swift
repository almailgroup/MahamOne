import MahamKit
import SwiftUI
import UIKit

// A document's PDF (`view.tsx`: Download PDF, Print): the web's PDF of the
// document, made on this iPhone by the web's own renderer (PDFRenderer),
// shown in the iPhone's viewer to share, print or save, or sent straight to
// a printer.

enum DcPdf {
  /// `getPdf(issued)`: the document's PDF as it is now; `issued` gives a
  /// draft's copy as it is sent (without the DRAFT watermark).
  @MainActor
  static func make(_ model: AppModel, type: DocType, doc: JSONValue, issued: Bool = false) async throws -> URL {
    var printed = doc
    if issued, doc.str("status") == "draft", let status = DcRules.issuedStatus(type.rawValue) {
      printed.set("status", .string(status))
    }
    // The page's preview already made it, as it is now (DcPdfPreview.swift).
    if printed == doc, let kept = DcPdfPreviews.made(model, doc: doc) {
      return try AppFiles.write(kept.pdf.data, name: kept.pdf.name, type: "application/pdf", key: "pdf-\(doc.rid)")
    }
    let company = model.one.company ?? .null
    let client = doc.text("clientId").flatMap { model.one.record(.clients, $0) }
    let pictures = await PDFItemImages.of(model, doc: printed, company: company)
    let made = try await PDFRenderer.shared.document(
      printed, company: company, client: client, type: type, itemImages: pictures)
    return try AppFiles.write(made.data, name: made.name, type: "application/pdf", key: "pdf-\(doc.rid)")
  }

  /// `printsAsDraft(doc)`.
  static func printsAsDraft(_ type: DocType, _ doc: JSONValue) -> Bool {
    doc.str("status") == "draft" && DcRules.issuedStatus(type.rawValue) != nil
  }

  /// `draftNotice(doc)`: what a draft's PDF looks like.
  static func draftNotice(_ type: DocType, _ doc: JSONValue) -> String? {
    guard printsAsDraft(type, doc) else { return nil }
    let sent: [DocType] = [.invoice, .quote, .credit, .proforma]
    return sent.contains(type)
      ? t(
        "Drafts print with a DRAFT watermark, without the signature and stamp. Mark it as sent for the copy to share.")
      : t("Drafts print with a DRAFT watermark, without the signature and stamp.")
  }

  /// `printBlob`: the iPhone's print sheet.
  @MainActor
  static func print(_ url: URL) {
    let info = UIPrintInfo.printInfo()
    info.outputType = .general
    info.jobName = url.deletingPathExtension().lastPathComponent
    let controller = UIPrintInteractionController.shared
    controller.printInfo = info
    controller.printingItem = url
    controller.present(animated: true)
  }

  /// Why the PDF wasn't made.
  static func message(_ error: Error) -> String {
    if let failure = error as? WriteFailure { return t(failure.message, failure.vars) }
    return t("Could not create the PDF.")
  }
}

/// Download PDF and Print, on every document's page.
struct DcPdfButtons: View {
  let type: DocType
  let doc: JSONValue
  @Environment(AppModel.self) private var model
  @State private var busy: String?

  var body: some View {
    WebButton(t("Download PDF"), icon: .download, variant: .outline, size: .sm, loading: busy == "pdf") {
      run("pdf") { url in
        FileViewer.show(url)
        if let notice = DcPdf.draftNotice(type, doc) { model.toast = Toast(kind: .success, message: notice) }
      }
    }
    WebButton(icon: .printer, label: t("Print"), variant: .outline, size: .iconSmall, loading: busy == "print") {
      run("print") { url in DcPdf.print(url) }
    }
  }

  private func run(_ key: String, _ then: @escaping @MainActor (URL) -> Void) {
    guard busy == nil else { return }
    busy = key
    let model = self.model
    let type = self.type
    let doc = self.doc
    Task { @MainActor in
      defer { busy = nil }
      do {
        then(try await DcPdf.make(model, type: type, doc: doc))
      } catch {
        #if DEBUG
          // A test build says what failed, even when it isn't the renderer's own failure.
          if !(error is WriteFailure) {
            model.toast = Toast(kind: .error, message: "\(DcPdf.message(error)) (\(String(describing: error).prefix(200)))")
            return
          }
        #endif
        model.toast = Toast(kind: .error, message: DcPdf.message(error))
      }
    }
  }
}
