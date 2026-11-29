import MahamKit
import SwiftUI
import UIKit
import WebKit

/// The web's print pages (letters, payslips, the payroll summary, a final
/// settlement, a cheque, the cheque register, the count sheet and item
/// labels), bundled by ios/print-renderer into Resources/PrintRenderer and
/// run on this iPhone, offline, in a web view that is never shown: the app
/// hands over the records the page reads, the page renders as it does on the
/// web, and its print styles lay it out on the paper it asks for. Nothing is
/// fetched from the network (`maham-print://`).
@MainActor
final class PrintRenderer {
  static let shared = PrintRenderer()

  private var webView: WKWebView?
  private var loading: Task<WKWebView, Error>?
  private let files = BundledFiles(folder: "PrintRenderer")
  static let scheme = "maham-print"

  /// What each print page reads (the web's `db` tables and hooks).
  enum Page {
    case letters, payslips, payrollSummary, settlement, cheque, chequeRegister, countSheet, labels
    /// A report the app worked out, handed over as the web's `ReportModel`.
    case report

    var tables: [RecordKind] {
      switch self {
      case .letters: [.employeeLetters, .employees, .letterTemplates, .peopleSettings]
      case .payslips: [.payRuns]
      case .payrollSummary: [.payRuns, .peopleSettings]
      case .settlement: [.finalSettlements, .employees]
      case .cheque: [.payments, .clients, .chequeLayouts]
      case .chequeRegister: [.payments, .clients, .securityCheques]
      case .countSheet, .labels: [.products, .warehouses, .stockMovements]
      case .report: []
      }
    }
  }

  /// The page at `path` (the web's route, with its query), printed to a PDF
  /// file named `name`, from the company's records the page reads.
  func pdf(_ model: AppModel, page: Page, path: String, name: String, key: String, extra: JSONValue? = nil)
    async throws -> URL
  {
    let one = model.one
    var tables: [String: JSONValue] = ["companies": .array(one.company.map { [$0] } ?? [])]
    for kind in page.tables { tables[kind.rawValue] = .array(one.records(kind)) }
    // The person's link, as the web's pages read it (`db.syncState`): their role and what they may see.
    if let link = one.pwLink, let companyId = one.companyId {
      var state: [String: JSONValue] = [
        "companyId": .string(companyId), "userId": .string(link.userId), "role": .string(link.role.rawValue),
        "status": "ready", "approver": .bool(link.approver), "features": .array(link.features.map { .string($0) }),
      ]
      if let permissions = link.permissions {
        state["permissions"] = ["apps": .object(permissions.mapValues { .string($0) })]
      }
      tables["syncState"] = .array([.object(state)])
    }
    let input: JSONValue = .object([
      "path": .string(path), "companyId": .string(one.companyId ?? ""), "tables": .object(tables),
      "language": .string(LanguageStore.shared.isArabic ? "ar" : "en"), "extra": extra ?? .null,
    ])
    let view = try await ready()
    let json = String(decoding: try input.data(), as: UTF8.self)
    let data = try await RendererDiagnostics.within(60, view, "Could not create the PDF.") { () async throws -> Data in
      let result = try await view.callAsyncJavaScript(
        "return await globalThis.mahamPrint.run(input)", arguments: ["input": json], in: nil, contentWorld: .page)
      return try JSONSerialization.data(withJSONObject: result ?? NSNull(), options: .fragmentsAllowed)
    }
    let result = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    guard let answer = result as? [String: Any], answer["ok"] as? Bool == true else {
      #if DEBUG
        if let detail = (result as? [String: Any])?["error"] as? String {
          throw await RendererDiagnostics.failure("Could not create the PDF.", detail: detail, view)
        }
      #endif
      throw await RendererDiagnostics.failure(
        "Could not create the PDF.", detail: "answered \(String(describing: result).prefix(300))", view)
    }
    let page = answer["page"] as? [String: Any]
    // Let WebKit finish laying out what the page drew before printing it.
    try? await Task.sleep(for: .milliseconds(300))
    let printed = Self.paginate(
      view, width: page?["width"] as? Double ?? 210, height: page?["height"] as? Double ?? 297,
      margin: page?["margin"] as? Double ?? 10)
    var fileName = name
    #if DEBUG
      // How many sheets WebKit laid out, in the viewer's title of a test build.
      fileName = name.replacingOccurrences(of: ".pdf", with: " [\(printed.pages) p].pdf")
    #endif
    return try AppFiles.write(printed.data, name: fileName, type: "application/pdf", key: key)
  }

  /// The page laid out on its paper by WebKit's printing (the `print:` styles
  /// apply), one PDF page a sheet. Sizes in millimetres.
  private static func paginate(_ view: WKWebView, width: Double, height: Double, margin: Double) -> (
    data: Data, pages: Int
  ) {
    let point = 72 / 25.4
    let paper = CGRect(x: 0, y: 0, width: width * point, height: height * point)
    let inset = margin * point
    let renderer = UIPrintPageRenderer()
    renderer.addPrintFormatter(view.viewPrintFormatter(), startingAtPageAt: 0)
    renderer.setValue(NSValue(cgRect: paper), forKey: "paperRect")
    renderer.setValue(NSValue(cgRect: paper.insetBy(dx: inset, dy: inset)), forKey: "printableRect")
    let data = NSMutableData()
    UIGraphicsBeginPDFContextToData(data, paper, nil)
    let pages = max(1, renderer.numberOfPages)
    renderer.prepare(forDrawingPages: NSRange(location: 0, length: pages))
    for index in 0..<pages {
      UIGraphicsBeginPDFPage()
      renderer.drawPage(at: index, in: UIGraphicsGetPDFContextBounds())
    }
    UIGraphicsEndPDFContext()
    return (data as Data, renderer.numberOfPages)
  }

  /// The app's window, where the renderer's web view sits.
  private static func window() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    return scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first
  }

  /// The web view with the print pages loaded (once; kept for the next print).
  private func ready() async throws -> WKWebView {
    if let webView { return webView }
    if let loading { return try await loading.value }
    let files = self.files
    let task = Task { @MainActor () throws -> WKWebView in
      let configuration = WKWebViewConfiguration()
      configuration.setURLSchemeHandler(files, forURLScheme: Self.scheme)
      configuration.websiteDataStore = .nonPersistent()
      configuration.userContentController.addUserScript(RendererDiagnostics.script)
      let readiness = RendererReadiness()
      configuration.userContentController.add(readiness, name: "mahamReady")
      // A phone's width, as the web lays out its print pages on screen; printing lays them out again on paper.
      let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 1100), configuration: configuration)
      // iOS pauses the scripts of a web view that is in no window, and prints
      // nothing of one it sees as transparent: it sits in the app's window,
      // opaque but behind everything, unseen and untouchable.
      view.alpha = 1
      view.isUserInteractionEnabled = false
      view.accessibilityElementsHidden = true
      Self.window()?.insertSubview(view, at: 0)
      guard let url = URL(string: "\(Self.scheme)://renderer/index.html") else {
        throw WriteFailure("Could not create the PDF.")
      }
      view.load(URLRequest(url: url))
      // The script says when it is there (the first time takes a few seconds).
      if await readiness.wait(view, global: "mahamPrint") { return view }
      throw await RendererDiagnostics.failure(
        "Could not create the PDF.", detail: "the renderer never said it was ready; last answer \(readiness.lastAnswer)",
        view)
    }
    loading = task
    defer { loading = nil }
    let view = try await task.value
    webView = view
    return view
  }
}

/// A button that prints one of the web's print pages: its PDF opens in the
/// iPhone's viewer, to print, share or save. `printed` runs once it is made
/// (letters printed leave Letters to print).
struct PrintPageButton: View {
  let title: String
  var icon: Icon = .printer
  var variant: ButtonVariant = .outline
  var size: ButtonSize = .sm
  let page: PrintRenderer.Page
  let path: String
  /// The file's name, without ".pdf".
  let name: String
  var printed: (@MainActor () async -> Void)?
  /// What the page prints that the app worked out (a report's model).
  var extra: (@MainActor () -> JSONValue)?
  @Environment(AppModel.self) private var model
  @State private var busy = false

  var body: some View {
    WebButton(title, icon: icon, variant: variant, size: size, loading: busy) {
      guard !busy else { return }
      busy = true
      Task { @MainActor in
        defer { busy = false }
        do {
          let file = FileNames.fileName([name], "pdf", fallback: "print")
          let url = try await PrintRenderer.shared.pdf(
            model, page: page, path: path, name: file, key: "print-\(path)", extra: extra?())
          FileViewer.show(url)
          await printed?()
        } catch {
          model.toast = Toast(kind: .error, message: DcPdf.message(error))
        }
      }
    }
  }
}
