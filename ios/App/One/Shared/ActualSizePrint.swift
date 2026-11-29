import UIKit

/// Prints a PDF at its real size, for paper that is already cut or printed
/// (a sheet of labels, a thermal label, a cheque leaf): each page is drawn
/// 1:1 from the paper's top left corner, never scaled to fit, on the
/// printer's paper closest to the PDF's page. This is the web's "Print at 100%
/// (actual size) with no margins": where the printer can't reach the edge,
/// that edge is lost, as from the browser. `completion` says whether the job
/// was sent to the printer.
@MainActor
enum ActualSizePrint {
  static func present(_ url: URL, jobName: String, completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
    guard let provider = CGDataProvider(url: url as CFURL), let document = CGPDFDocument(provider),
      document.numberOfPages > 0, let first = document.page(at: 1)
    else {
      completion(false)
      return
    }
    let size = first.getBoxRect(.mediaBox).size
    let controller = UIPrintInteractionController.shared
    let info = UIPrintInfo.printInfo()
    info.jobName = jobName
    info.outputType = .general
    info.orientation = size.width > size.height ? .landscape : .portrait
    controller.printInfo = info
    let renderer = ActualSizeRenderer(document: document)
    controller.printPageRenderer = renderer
    let delegate = PaperChooser(size: size)
    controller.delegate = delegate
    controller.present(animated: true) { controller, completed, _ in
      MainActor.assumeIsolated {
        // Kept until the dialog is done with them.
        _ = renderer
        _ = delegate
        controller.delegate = nil
        controller.printPageRenderer = nil
        completion(completed)
      }
    }
  }
}

/// Draws the PDF's pages where they are on the paper, at 1:1.
@MainActor
private final class ActualSizeRenderer: UIPrintPageRenderer {
  let document: CGPDFDocument

  init(document: CGPDFDocument) {
    self.document = document
    super.init()
  }

  override var numberOfPages: Int { document.numberOfPages }

  override func drawPage(at pageIndex: Int, in printableRect: CGRect) {
    guard let page = document.page(at: pageIndex + 1), let context = UIGraphicsGetCurrentContext() else { return }
    let box = page.getBoxRect(.mediaBox)
    context.saveGState()
    // UIKit's page has its origin at the paper's top left, y going down; a PDF page's at its bottom left.
    context.translateBy(x: paperRect.minX, y: paperRect.minY + box.height)
    context.scaleBy(x: 1, y: -1)
    context.translateBy(x: -box.minX, y: -box.minY)
    context.drawPDFPage(page)
    context.restoreGState()
  }
}

/// The printer's paper closest to the PDF's page.
@MainActor
private final class PaperChooser: NSObject, UIPrintInteractionControllerDelegate {
  let size: CGSize

  init(size: CGSize) {
    self.size = size
  }

  func printInteractionController(_ controller: UIPrintInteractionController, choosePaper paperList: [UIPrintPaper])
    -> UIPrintPaper
  {
    UIPrintPaper.bestPaper(forPageSize: size, withPapersFrom: paperList)
  }
}
