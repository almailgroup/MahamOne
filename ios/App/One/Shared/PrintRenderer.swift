import MahamKit
import SwiftUI
import UIKit
import WebKit

/// The web's print pages (letters, payslips, the payroll summary, a final
/// settlement, a cheque, the cheque register, the count sheet and item
/// labels), bundled by ios/print-renderer into Resources/PrintRenderer and
/// run on this iPhone, offline, in a web view that is never shown: the app
/// hands over the records the page reads, the page renders as it does on the
/// web with its print styles, and is cut into sheets of the paper it asks
/// for. Nothing is fetched from the network (`maham-print://`).
@MainActor
final class PrintRenderer {
  static let shared = PrintRenderer()

  /// The last of the renders run one after another (`serially`).
  private var lastTurn: Task<Void, Never>?

  /// Runs `work` once every render started before it is done: they share this hidden page (its
  /// records, its page and its print settings), so steps of two renders never interleave and a
  /// preview never shows another render's leaf.
  func serially(_ work: @escaping @MainActor () async -> Void) async {
    let before = lastTurn
    let turn = Task { @MainActor in
      await before?.value
      await work()
    }
    lastTurn = turn
    await turn.value
  }

  private var webView: WKWebView?
  private var loading: Task<WKWebView, Error>?
  private let files = BundledFiles(folder: "PrintRenderer")
  static let scheme = "maham-print"

  /// What each print page reads (the web's `db` tables and hooks).
  enum Page {
    case letters, payslips, payrollSummary, settlement, cheque, chequeRegister, countSheet, labels
    /// The items list printed (`ItemListPrint`): the product list or the price list.
    case itemList
    /// A cheque layout's test print (`/cheques/test-print`).
    case chequeTest
    /// A cheque layout as it is edited, before it is saved (the layouts page's preview).
    case chequeLayout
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
      case .countSheet, .labels, .itemList: [.products, .warehouses, .stockMovements]
      case .chequeTest: [.chequeLayouts]
      case .report, .chequeLayout: []
      }
    }
  }

  /// The page at `path` (the web's route, with its query), printed to a PDF
  /// file named `name`, from the company's records the page reads.
  /// `overrides` replaces a table the page reads with rows of the app's own
  /// (what this device keeps in the web's `meta`, a record as it would be
  /// printed); nothing of it is saved.
  func pdf(
    _ model: AppModel, page: Page, path: String, name: String, key: String, extra: JSONValue? = nil,
    overrides: [String: [JSONValue]] = [:]
  ) async throws -> URL {
    let one = model.one
    var tables: [String: JSONValue] = ["companies": .array(one.company.map { [$0] } ?? [])]
    for kind in page.tables { tables[kind.rawValue] = .array(one.records(kind)) }
    for (table, rows) in overrides { tables[table] = .array(rows) }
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
    let printed = try await Self.capture(
      view, width: page?["width"] as? Double ?? 210, height: page?["height"] as? Double ?? 297,
      margin: page?["margin"] as? Double ?? 10)
    var fileName = name
    #if DEBUG
      // How many sheets WebKit laid out, in the viewer's title of a test build.
      fileName = name.replacingOccurrences(of: ".pdf", with: " [\(printed.pages) p].pdf")
    #endif
    return try AppFiles.write(printed.data, name: fileName, type: "application/pdf", key: key)
  }

  /// What a function of the bundle answers (`mahamPrint.<name>(argument)`), about the records the last
  /// `pdf` handed over: the cheque print page's notes and the text a print records (`chequeInfo`).
  func answer(_ name: String, _ argument: String) async throws -> JSONValue {
    let view = try await ready()
    let data = try await RendererDiagnostics.within(30, view, "Could not create the PDF.") { () async throws -> Data in
      let result = try await view.callAsyncJavaScript(
        "return JSON.stringify(await globalThis.mahamPrint[name](argument))",
        arguments: ["name": name, "argument": argument], in: nil, contentWorld: .page)
      return Data(((result as? String) ?? "null").utf8)
    }
    return try JSONValue.parse(data)
  }

  /// The page laid out with its print styles at the paper's printable width,
  /// captured whole by WebKit (`createPDF`), then cut into sheets where the
  /// page says it breaks (`mahamPrint.sheets`), each drawn on the paper at
  /// its margins. Sizes in millimetres.
  private static func capture(_ view: WKWebView, width: Double, height: Double, margin: Double) async throws -> (
    data: Data, pages: Int
  ) {
    let point = 72 / 25.4
    let pixel = 96 / 25.4
    let printable = (width: (width - 2 * margin) * pixel, height: (height - 2 * margin) * pixel)
    let original = view.frame
    view.mediaType = "print"
    view.frame = CGRect(x: 0, y: 0, width: printable.width, height: max(original.height, 1100))
    defer {
      view.mediaType = nil
      view.frame = original
    }
    try? await Task.sleep(for: .milliseconds(300))
    let answer = try await view.evaluateJavaScript(
      "JSON.stringify(globalThis.mahamPrint.sheets(\(printable.height)))") as? String
    let sheets = (try? JSONSerialization.jsonObject(with: Data((answer ?? "[]").utf8)) as? [[String: Double]]) ?? []
    let whole = try await view.pdf(configuration: WKPDFConfiguration())
    guard let provider = CGDataProvider(data: whole as CFData), let document = CGPDFDocument(provider) else {
      throw WriteFailure("Could not create the PDF.")
    }
    // The captured pages one above the other, as the page is (usually one tall page).
    var parts: [(page: CGPDFPage, top: CGFloat, box: CGRect)] = []
    var offset: CGFloat = 0
    for index in 0..<document.numberOfPages {
      guard let page = document.page(at: index + 1) else { continue }
      let box = page.getBoxRect(.mediaBox)
      parts.append((page, offset, box))
      offset += box.height
    }
    guard let widest = parts.map(\.box.width).max(), widest > 0 else { throw WriteFailure("Could not create the PDF.") }
    let paper = CGRect(x: 0, y: 0, width: width * point, height: height * point)
    let inset = margin * point
    let scale = (width - 2 * margin) * point / widest
    let data = NSMutableData()
    UIGraphicsBeginPDFContextToData(data, paper, nil)
    let cuts = sheets.isEmpty ? [["y": 0, "height": Double(offset)]] : sheets
    for sheet in cuts {
      let y = CGFloat(sheet["y"] ?? 0)
      let h = CGFloat(sheet["height"] ?? 0)
      UIGraphicsBeginPDFPage()
      guard let context = UIGraphicsGetCurrentContext() else { continue }
      context.saveGState()
      context.clip(to: CGRect(x: inset, y: inset, width: paper.width - 2 * inset, height: h * scale))
      for part in parts where part.top < y + h && part.top + part.box.height > y {
        context.saveGState()
        // Content `y` below the top of the capture lands at the top margin.
        context.translateBy(x: inset, y: inset + (part.top - y + part.box.height) * scale)
        context.scaleBy(x: scale, y: -scale)
        context.drawPDFPage(part.page)
        context.restoreGState()
      }
      context.restoreGState()
    }
    UIGraphicsEndPDFContext()
    return (data as Data, cuts.count)
  }

  /// The web view with the print pages loaded (once; kept for the next print).
  private func ready() async throws -> WKWebView {
    if let webView {
      await RendererWindow.host(webView)
      return webView
    }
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
      await RendererWindow.host(view)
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
  /// The paper asked for first, A4 or A5 (the payroll pages' `?size=`).
  var paperSizes = false
  @Environment(AppModel.self) private var model
  @State private var busy = false
  @State private var choosing = false

  var body: some View {
    WebButton(title, icon: icon, variant: variant, size: size, loading: busy) {
      guard !busy else { return }
      if paperSizes { choosing = true } else { make(path) }
    }
    .confirmationDialog(t("Paper size"), isPresented: $choosing, titleVisibility: .visible) {
      Button("A4") { make(sized("A4")) }
      Button("A5") { make(sized("A5")) }
    }
  }

  private func sized(_ paper: String) -> String {
    path + (path.contains("?") ? "&" : "?") + "size=\(paper)"
  }

  private func make(_ path: String) {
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
