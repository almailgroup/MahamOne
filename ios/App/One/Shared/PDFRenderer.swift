import MahamKit
import UIKit
import WebKit

/// The web's own PDF renderer (the model, templates and fonts of `src/pdf`,
/// bundled by ios/pdf-renderer into Resources/PDFRenderer), run on this
/// iPhone, offline, in a web view that is never shown: a PDF made here is the
/// web's PDF of the same records. Nothing is fetched from the network; the
/// renderer's files are served from the app itself (`maham-pdf://`).
@MainActor
final class PDFRenderer {
  static let shared = PDFRenderer()

  struct Made {
    let data: Data
    /// The web's file name ("Invoice INV-0042 - Client.pdf").
    let name: String
  }

  private var webView: WKWebView?
  private var loading: Task<WKWebView, Error>?
  private let files = BundledFiles(folder: "PDFRenderer")
  static let scheme = "maham-pdf"

  /// `generatePdf(doc, company, client)`: a sales or purchase document as the
  /// web prints it, with its items' pictures when the design prints them
  /// (`PDFItemImages`, by item id).
  func document(
    _ doc: JSONValue, company: JSONValue, client: JSONValue?, type: DocType, itemImages: [String: String]? = nil
  ) async throws -> Made {
    var input: [String: JSONValue] = [
      "doc": doc, "company": company, "client": client ?? .null,
      "title": .string("\(type.singular) \(doc.str("number"))"),
    ]
    if let itemImages { input["itemImages"] = .object(itemImages.mapValues { .string($0) }) }
    return try await run("document", .object(input))
  }

  /// A payment's receipt or payment voucher (`kind` "payment": `source`,
  /// `party`, `documents` it paid), or an expense's payment voucher (`kind`
  /// "expense": `source`, `party`, `paidFrom`, `category`), as the web prints it.
  func voucher(_ input: JSONValue) async throws -> Made {
    try await run("voucher", input)
  }

  /// A contact's statement as the web makes it: its PDF, its file name and
  /// the WhatsApp message sent with it (`language`: "ar-en", "ar" or "en";
  /// nil for the contact's own).
  func statement(
    side: String, documents: [JSONValue], payments: [JSONValue], from: String, to: String, currency: String,
    company: JSONValue, client: JSONValue, language: String?
  ) async throws -> (made: Made, message: String) {
    var input: [String: JSONValue] = [
      "side": .string(side), "documents": .array(documents), "payments": .array(payments), "from": .string(from),
      "to": .string(to), "currency": .string(currency), "company": company, "client": client,
      "printedOn": .string(ISODates.today()),
    ]
    if let language { input["language"] = .string(language) }
    let answer = try await call("contactStatement", .object(input))
    guard let base64 = answer["base64"] as? String, let data = Data(base64Encoded: base64) else {
      throw WriteFailure("Could not create the PDF.")
    }
    return (Made(data: data, name: answer["name"] as? String ?? "statement.pdf"), answer["message"] as? String ?? "")
  }

  /// Statements of account for every customer with a balance, in one PDF
  /// (`downloadAll` of the receivables report): `items` are each client's
  /// documents, payments and currency.
  func statements(
    side: String, items: [JSONValue], from: String, to: String, language: String, company: JSONValue
  ) async throws -> Made {
    try await run(
      "statements",
      .object([
        "side": .string(side), "items": .array(items), "from": .string(from), "to": .string(to),
        "language": .string(language), "printedOn": .string(ISODates.today()), "company": company,
      ]))
  }

  /// `PreviewDialog` of the templates page: a design with the company's details and sample items.
  func templatePreview(company: JSONValue, type: String, language: String, templateId: String) async throws -> Made {
    try await run(
      "templatePreview",
      .object([
        "company": company, "type": .string(type), "language": .string(language), "templateId": .string(templateId),
      ]))
  }

  /// The cost sheet of a manpower costing (`costSheet` of the costing editor):
  /// every cost, the overhead and the margin, for the company only.
  func costSheet(
    costing: JSONValue, basis: JSONValue, company: JSONValue, customer: String, printedOn: String, language: String
  ) async throws -> Made {
    try await run(
      "costSheet",
      .object([
        "costing": costing, "basis": basis, "customer": .string(customer), "printedOn": .string(printedOn),
        "language": .string(language),
        "company": .object([
          "name": company["name"] ?? "", "nameAr": company["nameAr"] ?? .null, "currency": company["currency"] ?? "KWD",
          "logo": company["branding"]?["logo"] ?? .null,
        ]),
      ]))
  }

  /// What the web's send dialogs start with: the email's recipient, subject
  /// and body from the company's templates, the client's phone, and the
  /// WhatsApp message in each language ("both", "en", "ar").
  struct SendTexts {
    var to = ""
    var subject = ""
    var body = ""
    var phone = ""
    var whatsapp: [String: String] = [:]
  }

  /// `emailValues` and `shareMessage` for a document (`kind`: "document" or "reminder").
  func sendTexts(_ doc: JSONValue, company: JSONValue, client: JSONValue?, kind: String) async throws -> SendTexts {
    let input: JSONValue = .object(["doc": doc, "company": company, "client": client ?? .null, "kind": .string(kind)])
    let answer = try await call("send", input)
    guard let texts = answer["texts"] as? [String: Any] else { throw WriteFailure("Something went wrong.") }
    return SendTexts(
      to: texts["to"] as? String ?? "", subject: texts["subject"] as? String ?? "",
      body: texts["body"] as? String ?? "", phone: texts["phone"] as? String ?? "",
      whatsapp: texts["whatsapp"] as? [String: String] ?? [:])
  }

  /// The bank's salary transfer file of a pay run as the web's dialog builds
  /// it (`buildSalaryFile`), with what the dialog shows: the layout used,
  /// the file, the salaries payable, the presets, columns and month formats.
  /// `preset`: a preset picked; else `layout`, else the company's saved one.
  func salaryFile(
    run: JSONValue, settings: JSONValue, layout: JSONValue?, preset: String?, currency: String, reference: String
  ) async throws -> JSONValue {
    var input: [String: JSONValue] = [
      "run": run, "settings": settings, "currency": .string(currency), "reference": .string(reference),
    ]
    if let layout { input["layout"] = layout }
    if let preset { input["preset"] = .string(preset) }
    let answer = try await call("salaryFile", .object(input))
    guard let value = answer["salaryFile"], let data = try? JSONSerialization.data(withJSONObject: value) else {
      throw WriteFailure("Something went wrong.")
    }
    return try JSONDecoder().decode(JSONValue.self, from: data)
  }

  /// A step of reading a bank statement as the web's import dialog reads it
  /// (`readStatementFile`, `statementLayout`, `csvStatement`, `checkBalances`):
  /// "read" a file (base64), then "start", "mapping", "preset" or "remember".
  func statement(_ input: [String: JSONValue]) async throws -> JSONValue {
    let answer = try await call("statement", .object(input))
    guard let value = answer["statement"], let data = try? JSONSerialization.data(withJSONObject: value) else {
      throw WriteFailure("Could not import the statement.")
    }
    return try JSONDecoder().decode(JSONValue.self, from: data)
  }

  private func run(_ kind: String, _ input: JSONValue) async throws -> Made {
    let answer = try await call(kind, input)
    guard let base64 = answer["base64"] as? String, let data = Data(base64Encoded: base64) else {
      throw await RendererDiagnostics.failure(
        "Could not create the PDF.",
        detail: "no PDF in the answer: \(answer.keys.sorted()), \((answer["base64"] as? String)?.count ?? -1) characters",
        webView)
    }
    return Made(data: data, name: answer["name"] as? String ?? "document.pdf")
  }

  /// `mahamPdf.run(kind, input)`: its answer when it is `ok`.
  private func call(_ kind: String, _ input: JSONValue) async throws -> [String: Any] {
    let view = try await ready()
    let json = String(decoding: try input.data(), as: UTF8.self)
    let words =
      kind == "statement"
      ? "Could not import the statement."
      : kind == "send" || kind == "salaryFile" ? "Something went wrong." : "Could not create the PDF."
    // The answer as JSON, to cross from the web view's call safely; never waited on for more than a minute.
    let data = try await RendererDiagnostics.within(60, view, words) { () async throws -> Data in
      let result = try await view.callAsyncJavaScript(
        "return await globalThis.mahamPdf.run(kind, input)", arguments: ["kind": kind, "input": json], in: nil,
        contentWorld: .page)
      return try JSONSerialization.data(withJSONObject: result ?? NSNull(), options: .fragmentsAllowed)
    }
    let result = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    guard let answer = result as? [String: Any], answer["ok"] as? Bool == true else {
      #if DEBUG
        // The renderer's own words, to see what went wrong in a test build.
        if let detail = (result as? [String: Any])?["error"] as? String {
          throw await RendererDiagnostics.failure(words, detail: detail, view)
        }
      #endif
      // The web's own words for a file it can't read (an old .xls, a PDF).
      if kind == "statement", let detail = (result as? [String: Any])?["error"] as? String, !detail.isEmpty {
        throw WriteFailure(detail)
      }
      throw await RendererDiagnostics.failure(
        words, detail: "answered \(String(describing: result).prefix(300))", view)
    }
    return answer
  }

  /// The web view with the renderer loaded (once; kept for the next PDF).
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
      let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
      // iOS pauses the scripts of a web view that is in no window: it sits in
      // the app's window, a point wide, unseen and untouchable.
      view.alpha = 1
      view.isUserInteractionEnabled = false
      view.accessibilityElementsHidden = true
      await RendererWindow.host(view)
      guard let url = URL(string: "\(Self.scheme)://renderer/index.html") else {
        throw WriteFailure("Could not create the PDF.")
      }
      view.load(URLRequest(url: url))
      // The script says when it is there (the first time takes a few seconds).
      if await readiness.wait(view, global: "mahamPdf") { return view }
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

/// Serves one folder of the app's resources (a bundled renderer) to its web
/// view, and nothing else.
@MainActor
final class BundledFiles: NSObject, @preconcurrency WKURLSchemeHandler {
  private static let types = [
    "html": "text/html", "js": "text/javascript", "css": "text/css", "ttf": "font/ttf", "woff": "font/woff",
    "woff2": "font/woff2", "icc": "application/octet-stream",
  ]
  private let folder: String

  init(folder: String) {
    self.folder = folder
    super.init()
  }

  func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
    guard let url = task.request.url, let root = Bundle.main.url(forResource: folder, withExtension: nil)
    else {
      task.didFailWithError(URLError(.fileDoesNotExist))
      return
    }
    let relative = url.path.hasPrefix("/") ? String(url.path.dropFirst()) : url.path
    let file = root.appendingPathComponent(relative).standardizedFileURL
    guard file.path.hasPrefix(root.standardizedFileURL.path + "/"), let data = try? Data(contentsOf: file) else {
      task.didFailWithError(URLError(.fileDoesNotExist))
      return
    }
    let type = Self.types[file.pathExtension.lowercased()] ?? "application/octet-stream"
    let headers = ["Content-Type": type, "Content-Length": String(data.count), "Access-Control-Allow-Origin": "*"]
    guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)
    else {
      task.didFailWithError(URLError(.badServerResponse))
      return
    }
    task.didReceive(response)
    task.didReceive(data)
    task.didFinish()
  }

  func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
