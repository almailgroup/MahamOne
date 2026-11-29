import PDFKit
import SwiftUI

/// A PDF shown in the page, its sheets one under the other on a slate
/// background, as the web shows a print page's sheets on screen.
struct PDFPreview: UIViewRepresentable {
  let url: URL

  func makeUIView(context: Context) -> PDFView {
    let view = PDFView()
    view.autoScales = true
    view.displayMode = .singlePageContinuous
    view.displayDirection = .vertical
    view.pageShadowsEnabled = true
    view.backgroundColor = UIColor(white: 0.94, alpha: 1)
    view.document = PDFDocument(url: url)
    context.coordinator.url = url
    return view
  }

  func updateUIView(_ view: PDFView, context: Context) {
    guard context.coordinator.url != url else { return }
    context.coordinator.url = url
    view.document = PDFDocument(url: url)
    view.autoScales = true
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  final class Coordinator {
    var url: URL?
  }
}
