import MahamKit
import Synchronization
import UIKit
import WebKit

/// What a bundled renderer's web view says went wrong (its errors and
/// console), for test builds: a renderer runs unseen, so a failure would
/// otherwise say nothing.
@MainActor
enum RendererDiagnostics {
  /// Kept from the first line of the page: errors, failed loads, rejected promises and the console.
  static let script = WKUserScript(
    source: """
      globalThis.__mahamLog = [];
      const keep = (m) => { globalThis.__mahamLog.push(String(m).slice(0, 300)); if (globalThis.__mahamLog.length > 20) globalThis.__mahamLog.shift(); };
      addEventListener('error', (e) => keep('error: ' + (e.message || (e.target && (e.target.src || e.target.href)) || e)), true);
      addEventListener('unhandledrejection', (e) => keep('rejected: ' + ((e.reason && (e.reason.stack || e.reason.message)) || e.reason)));
      for (const k of ['log', 'warn', 'error']) { const o = console[k]; console[k] = (...a) => { keep(k + ': ' + a.join(' ')); o.apply(console, a); }; }
      """,
    injectionTime: .atDocumentStart, forMainFrameOnly: true)

  /// The page's state and what it kept, in one line.
  static func describe(_ view: WKWebView) async -> String {
    let probe =
      "JSON.stringify({ state: document.readyState, scripts: document.scripts.length, pdf: typeof globalThis.mahamPdf, print: typeof globalThis.mahamPrint, visible: document.visibilityState, log: globalThis.__mahamLog || null })"
    let answer = (try? await view.evaluateJavaScript(probe)) as? String
    return "url \(view.url?.absoluteString ?? "none"), loading \(view.isLoading), \(answer ?? "no answer")"
  }

  /// A test build's failure with what went wrong and the page's words; the plain message otherwise.
  static func failure(_ message: String, detail: String? = nil, _ view: WKWebView?) async -> WriteFailure {
    #if DEBUG
      let said = detail.map { " (\($0))" } ?? ""
      if let view { return WriteFailure("\(message)\(said) [\(await describe(view))]") }
      return WriteFailure(message + said)
    #else
      return WriteFailure(message)
    #endif
  }

  /// `work`, or a failure after `seconds` (a renderer that never answers:
  /// its call can't be cancelled, so it is left to finish unheard).
  static func within<T: Sendable>(
    _ seconds: Double, _ view: WKWebView, _ message: String, _ work: @escaping @MainActor () async throws -> T
  ) async throws -> T {
    let box = TimeoutBox<T>()
    return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
      box.start(continuation)
      Task { @MainActor in
        do {
          box.finish(.success(try await work()))
        } catch let failure as WriteFailure {
          box.finish(.failure(failure))
        } catch {
          // The web view's own error (a script that threw, an answer it can't hand over).
          box.finish(.failure(await Self.failure(message, detail: String(String(describing: error).prefix(300)), view)))
        }
      }
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(seconds))
        guard box.waiting else { return }
        box.finish(.failure(await failure(message, detail: "no answer after \(Int(seconds)) s", view)))
      }
    }
  }
}

/// Resumes once, whichever comes first.
private final class TimeoutBox<T: Sendable>: Sendable {
  private let state = Mutex<CheckedContinuation<T, Error>?>(nil)

  func start(_ continuation: CheckedContinuation<T, Error>) {
    state.withLock { $0 = continuation }
  }

  var waiting: Bool { state.withLock { $0 != nil } }

  func finish(_ result: Result<T, Error>) {
    let continuation = state.withLock { current -> CheckedContinuation<T, Error>? in
      defer { current = nil }
      return current
    }
    continuation?.resume(with: result)
  }
}

/// The renderer's page says it is ready (`webkit.messageHandlers.mahamReady`):
/// the app waits for that word rather than only asking the page.
@MainActor
final class RendererReadiness: NSObject, @preconcurrency WKScriptMessageHandler {
  private(set) var ready = false
  /// What the last question to the page answered, or why it failed (test builds show it).
  var lastAnswer = "none"

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    if message.body as? String == "ready" { ready = true }
  }

  /// Waits until the page says it is ready, or `global` answers true; false after `seconds`.
  func wait(_ view: WKWebView, global: String, seconds: Double = 60) async -> Bool {
    let steps = Int(seconds * 20)
    for _ in 0..<steps {
      if ready { return true }
      try? await Task.sleep(for: .milliseconds(50))
      do {
        let said = try await view.evaluateJavaScript("String(Boolean(globalThis.\(global) && globalThis.\(global).ready))")
        lastAnswer = String(describing: said)
        if said as? String == "true" { return true }
      } catch {
        lastAnswer = String(String(describing: error).prefix(200))
      }
    }
    return ready
  }
}

/// Where a renderer's hidden web view sits: the app's key window, behind everything.
@MainActor
enum RendererWindow {
  private static func keyWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.flatMap(\.windows).first { $0.isKeyWindow && !$0.isHidden }
  }

  /// Puts the web view in the app's key window, waiting for one: a page opened
  /// as the app starts (from a link) asks before the window is shown, and
  /// iOS pauses the scripts of a web view outside a window on screen.
  static func host(_ view: WKWebView) async {
    for _ in 0..<100 {
      if let window = keyWindow() {
        if view.window !== window {
          view.removeFromSuperview()
          window.insertSubview(view, at: 0)
        }
        return
      }
      try? await Task.sleep(for: .milliseconds(100))
    }
  }
}
