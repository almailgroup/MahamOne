import MahamKit
import Synchronization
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
