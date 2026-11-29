import PDFKit
import SwiftUI

/// A PDF shown in the page, its sheets one under the other on a slate
/// background, as the web shows a print page's sheets on screen.
struct PDFPreview: UIViewRepresentable {
  let url: URL
  /// What the file was made from: a file made again at the same place shows again when this changes.
  var revision = ""

  func makeUIView(context: Context) -> PDFView {
    let view = PDFView()
    view.autoScales = true
    view.displayMode = .singlePageContinuous
    view.displayDirection = .vertical
    view.pageShadowsEnabled = true
    view.backgroundColor = UIColor(white: 0.94, alpha: 1)
    view.document = PDFDocument(url: url)
    context.coordinator.shown = "\(url.path)|\(revision)"
    return view
  }

  func updateUIView(_ view: PDFView, context: Context) {
    let shown = "\(url.path)|\(revision)"
    guard context.coordinator.shown != shown else { return }
    context.coordinator.shown = shown
    view.document = PDFDocument(url: url)
    view.autoScales = true
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  final class Coordinator {
    var shown: String?
  }
}
