#if DEBUG
  // Preview mode's speed tour (`-MahamTour 1`, with `-MahamRecords 2000` for a
  // company with as many documents): opens the app's main pages one after
  // another, as taps would, and writes how long the main thread was held each
  // time. ios/scripts/tour.sh runs it and keeps the figures.

  import Foundation
  import MahamKit
  import SwiftUI

  extension View {
    func previewTour(_ router: ShellRouter, _ chrome: ShellChrome) -> some View {
      modifier(PreviewTour(router: router, chrome: chrome))
    }
  }

  private struct PreviewTour: ViewModifier {
    let router: ShellRouter
    let chrome: ShellChrome
    @Environment(AppModel.self) private var model
    @MainActor private static var started = false

    func body(content: Content) -> some View {
      content.task { await run() }
    }

    private func run() async {
      guard PreviewMode.isOn, PreviewMode.options.tour, !Self.started else { return }
      Self.started = true
      say("launch", "\(Self.sinceLaunch()) ms to the first screen")
      // The first screen settles; `-MahamTourWait 12` leaves the sampler time to be on as well.
      _ = await StallMeter.measure(seconds: max(3, UserDefaults.standard.double(forKey: "MahamTourWait")))
      for (name, step) in steps {
        // A finger comes down a moment before what it taps happens; a sync comes by itself.
        if !name.hasSuffix("change") {
          GlowPause.hold()
          try? await Task.sleep(for: .milliseconds(90))
        }
        let figures = await StallMeter.measure(seconds: 1.6) { step() }
        say(name, figures)
      }
      say("end", "")
    }

    private var steps: [(String, @MainActor () -> Void)] {
      var list: [(String, @MainActor () -> Void)] = []
      func page(_ path: String) {
        list.append(("open \(path)", { router.push(path: path) }))
        list.append(("back from \(path)", { router.back() }))
      }
      for tab in [ShellTab.sales, .people, .tasks, .more, .today] {
        list.append(("tab \(tab.rawValue)", { router.select(tab) }))
      }
      for tab in [ShellTab.sales, .people, .tasks, .more, .today] {
        list.append(("tab \(tab.rawValue) again", { router.select(tab) }))
      }
      for path in [
        "/invoices", "/invoices/p-inv-2", "/invoices/new", "/clients", "/clients/p-cl-1", "/payments", "/payments/new",
        "/bills", "/expenses", "/cheques", "/banking", "/products", "/inventory", "/books", "/reports",
        "/reports/aging", "/reports/profit-loss", "/accounts", "/employees", "/payroll", "/compliance",
        "/compliance/documents", "/crm", "/approvals", "/files", "/settings", "/settings/company",
      ] { page(path) }
      list.append(("open search", { chrome.searchOpen = true }))
      list.append(("close search", { chrome.searchOpen = false }))
      // A sync brings something with pages open in three tabs.
      list.append(("open /invoices in sales", { router.go(path: "/invoices") }))
      list.append(("tab sales tapped again: its first page", { router.select(.sales) }))
      list.append(("open /invoices in sales again", { router.go(path: "/invoices") }))
      list.append(("open /books in more", { router.go(path: "/books") }))
      list.append(("today", { router.select(.today) }))
      list.append(("a sync brings a change", { model.one.previewChange() }))
      list.append(("another change", { model.one.previewChange() }))
      return list
    }

    private func say(_ name: String, _ figures: String) {
      fputs("TOUR\t\(name)\t\(figures)\n", stdout)
      fflush(stdout)
    }

    /// Since the process started, in milliseconds.
    private static func sinceLaunch() -> Int {
      var info = kinfo_proc()
      var size = MemoryLayout<kinfo_proc>.stride
      var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
      guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return -1 }
      let start = info.kp_proc.p_starttime
      let began = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
      return Int((Date().timeIntervalSince1970 - began) * 1000)
    }
  }

  /// How long the main thread is held: a thread of its own asks it for an
  /// answer again and again, and counts how long each took.
  private enum StallMeter {
    @MainActor
    static func measure(seconds: Double, _ action: @MainActor () -> Void = {}) async -> String {
      let figures = Figures()
      let thread = Thread {
        let end = DispatchTime.now().uptimeNanoseconds + UInt64(seconds * 1_000_000_000)
        while DispatchTime.now().uptimeNanoseconds < end {
          let asked = DispatchTime.now().uptimeNanoseconds
          let answered = DispatchSemaphore(value: 0)
          DispatchQueue.main.async { answered.signal() }
          answered.wait()
          figures.add(Double(DispatchTime.now().uptimeNanoseconds - asked) / 1_000_000)
          usleep(1500)
        }
        figures.finish()
      }
      thread.qualityOfService = .userInteractive
      thread.start()
      action()
      return await figures.result()
    }

    private final class Figures: @unchecked Sendable {
      private let lock = NSLock()
      private var worst = 0.0
      private var held = 0.0
      private var over = 0
      private var done = false
      private var waiting: CheckedContinuation<String, Never>?

      func add(_ ms: Double) {
        lock.withLock {
          worst = max(worst, ms)
          if ms > 8 { held += ms }
          if ms > 50 { over += 1 }
        }
      }

      func finish() {
        let resume = lock.withLock { () -> CheckedContinuation<String, Never>? in
          done = true
          defer { waiting = nil }
          return waiting
        }
        resume?.resume(returning: text)
      }

      func result() async -> String {
        await withCheckedContinuation { continuation in
          let now = lock.withLock { () -> Bool in
            if !done { waiting = continuation }
            return done
          }
          if now { continuation.resume(returning: text) }
        }
      }

      private var text: String {
        lock.withLock { "worst \(Int(worst)) ms\theld \(Int(held)) ms\tstalls \(over)" }
      }
    }
  }

  extension PreviewRecords {
    /// The sample company grown to `count` documents (`-MahamRecords`), with clients and payments to match.
    static func grown(_ tables: [String: [JSONValue]], to count: Int) -> [String: [JSONValue]] {
      var tables = tables
      func copies(_ table: String, _ wanted: Int, _ change: (Int, inout [String: JSONValue]) -> Void) {
        let samples = tables[table] ?? []
        guard !samples.isEmpty, wanted > samples.count else { return }
        for index in 0..<(wanted - samples.count) {
          guard case .object(var fields) = samples[index % samples.count] else { continue }
          fields["id"] = .string("\(fields["id"]?.string ?? "r")-x\(index)")
          if let number = fields["number"]?.string { fields["number"] = .string("\(number)-\(index)") }
          change(index, &fields)
          tables[table, default: []].append(.object(fields))
        }
      }
      func older(_ key: String, _ index: Int, _ fields: inout [String: JSONValue]) {
        guard let date = fields[key]?.string, date.count == 10 else { return }
        fields[key] = .string(ISODates.addDays(date, -(index % 700)))
      }
      copies("clients", count / 10) { index, fields in
        fields["name"] = .string("\(fields["name"]?.string ?? "Client") \(index)")
      }
      copies("documents", count) { index, fields in
        older("issueDate", index, &fields)
        older("dueDate", index, &fields)
      }
      copies("payments", count / 2) { index, fields in older("date", index, &fields) }
      copies("expenses", count / 4) { index, fields in older("date", index, &fields) }
      copies("products", count / 10) { index, fields in
        fields["name"] = .string("\(fields["name"]?.string ?? "Item") \(index)")
      }
      return tables
    }
  }
#endif
