import MahamKit
import SwiftUI

/// `/products/labels` (`src/apps/books/pages/products/item-labels-print.tsx`):
/// labels for items, with their QR code (of the SKU), name, SKU and price, on
/// an A4 sheet of 24 or on a thermal label printer; `ids` chooses the items
/// (all active items otherwise). The options are chosen here as on the web
/// (the paper and how far this iPhone's printer is off are remembered here,
/// under the web's keys); the labels are the web's own page, drawn by the
/// bundled print renderer, shown as they print, and printed at their real
/// size (ActualSizePrint) or shared as a PDF. It only reads.
struct InvLabelsPage: View {
  let ids: [String]?
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var layout = InvLabelSheets.rememberedLayout()
  @State private var offsetX = 0.0
  @State private var offsetY = 0.0
  @State private var copies = 1.0
  @State private var start = 1.0
  @State private var showPrice = true
  @State private var testPage = false
  @State private var preview: (path: String, url: URL)?
  @State private var failed: String?
  @State private var printing = false

  var body: some View {
    let inventory = InvInventoryCache.inventory(model.one)
    let chosen = InvLabelSheets.items(inventory.products, ids: ids)
    let spec = InvLabelSheets.layouts[layout] ?? InvLabelSheets.layouts[InvLabelSheets.defaultLayout]!
    let path = path(spec)
    let nothing = !testPage && chosen.coded == 0
    WebPage {
      PageHeader(
        t("Print labels"),
        description: "\(tp(chosen.coded, "{count} item", "{count} items")) · \(t("The QR code holds the SKU: a scanner types it into item search."))",
        breadcrumb: t("Products & services"), onBreadcrumb: { router.go(.products) }
      ) {
        WebButton(testPage ? t("Show the labels") : t("Test page"), icon: .grid3x3, variant: .outline) {
          testPage.toggle()
        }
        .accessibilityAddTraits(testPage ? .isSelected : [])
        WebButton(t("Print"), icon: .printer, size: .md, loading: printing) {
          Task { await print(path) }
        }
        .disabled(nothing)
      }
      Card {
        CardBody {
          VStack(alignment: .leading, spacing: 16) {
            Segmented(
              selection: Binding(get: { layout }, set: { choose($0) }),
              options: InvLabelSheets.order.compactMap { id in
                InvLabelSheets.layouts[id].map { SegmentOption(id, t($0.name)) }
              })
            Field(t("Copies of each")) {
              IwNumberField(value: $copies, allowNegative: false)
            }
            if spec.rows > 1 {
              Field(t("Start at label"), hint: t("To use a sheet that has labels missing.")) {
                IwNumberField(value: $start, allowNegative: false)
              }
            }
            Field(t("Move right (mm)"), hint: t("Remembered on this device.")) {
              IwNumberField(value: $offsetX)
            }
            Field(t("Move down (mm)")) {
              IwNumberField(value: $offsetY)
            }
            IwCheckRow(label: t("Show the price"), checked: showPrice) { showPrice.toggle() }
            if chosen.uncoded > 0 {
              IwNote(
                text: tp(
                  chosen.uncoded, "{count} item has no SKU, so it has no label.",
                  "{count} items have no SKU, so they have no label."),
                warning: true)
            }
            if testPage {
              Text(
                t(
                  "Print the grid on plain paper and hold it over a sheet of labels: if the lines are off, move the labels by that much."
                )
              )
              .font(.web(14))
              .foregroundStyle(palette.slate(600))
            }
          }
        }
      }
      previewCard(path: path, nothing: nothing)
    }
    .onAppear { loadOffset() }
    .onChange(of: offsetX) { _, _ in storeOffset() }
    .onChange(of: offsetY) { _, _ in storeOffset() }
    .task(id: nothing ? "" : path) {
      guard !nothing else { return }
      // A moment after the last change, the labels as they print.
      try? await Task.sleep(for: .milliseconds(450))
      guard !Task.isCancelled else { return }
      _ = await render(path)
    }
  }

  // MARK: Parts

  @ViewBuilder
  private func previewCard(path: String, nothing: Bool) -> some View {
    if nothing {
      Text(t("Nothing to print."))
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    } else if let preview, preview.path == path {
      PDFPreview(url: preview.url, revision: preview.path)
        .frame(height: 520)
        .clipShape(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: WebRadius.lg).stroke(palette.slate(200), lineWidth: 1))
        .padding(.top, 16)
    } else if let failed {
      IwNote(text: failed, warning: true).padding(.top, 16)
    } else {
      ProgressView()
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
  }

  // MARK: Options

  /// The address the web's page reads its options from.
  private func path(_ spec: InvLabelSheets.Layout) -> String {
    var items: [URLQueryItem] = []
    if let ids, !ids.isEmpty { items.append(URLQueryItem(name: "ids", value: ids.joined(separator: ","))) }
    items.append(URLQueryItem(name: "layout", value: layout))
    if !showPrice { items.append(URLQueryItem(name: "price", value: "0")) }
    items.append(URLQueryItem(name: "copies", value: Money.jsString(InvLabelSheets.copies(copies))))
    if spec.rows > 1 {
      items.append(URLQueryItem(name: "start", value: Money.jsString(InvLabelSheets.start(start, spec))))
    }
    items.append(URLQueryItem(name: "x", value: Money.jsString(InvLabelSheets.offset(offsetX))))
    items.append(URLQueryItem(name: "y", value: Money.jsString(InvLabelSheets.offset(offsetY))))
    if testPage { items.append(URLQueryItem(name: "test", value: "1")) }
    var parts = URLComponents()
    parts.path = "/products/labels"
    parts.queryItems = items
    return parts.string ?? "/products/labels"
  }

  private func choose(_ next: String) {
    layout = next
    InvLabelSheets.rememberLayout(next)
    loadOffset()
  }

  private func loadOffset() {
    let offset = InvLabelSheets.rememberedOffset(layout)
    offsetX = offset.x
    offsetY = offset.y
  }

  private func storeOffset() {
    InvLabelSheets.rememberOffset(layout, x: InvLabelSheets.offset(offsetX), y: InvLabelSheets.offset(offsetY))
  }

  // MARK: Printing

  /// The labels as a PDF, from the web's page (the one shown, if it is current).
  private func render(_ path: String) async -> URL? {
    if let preview, preview.path == path { return preview.url }
    do {
      let url = try await PrintRenderer.shared.pdf(
        model, page: .labels, path: path, name: testPage ? "Label test page.pdf" : "Labels.pdf",
        key: "labels-\(path)")
      preview = (path, url)
      failed = nil
      return url
    } catch {
      failed = DcPdf.message(error)
      return nil
    }
  }

  private func print(_ path: String) async {
    guard !printing else { return }
    printing = true
    defer { printing = false }
    guard let url = await render(path) else {
      model.toast = Toast(kind: .error, message: failed ?? t("Could not create the PDF."))
      return
    }
    ActualSizePrint.present(url, jobName: testPage ? t("Test page") : t("Print labels"))
  }
}

/// The web's label layouts and what this device remembers
/// (`src/apps/books/features/inventory/item-labels.ts`, the page's `remembered`).
enum InvLabelSheets {
  struct Layout {
    let name: String
    let columns: Int
    let rows: Int
  }

  static let defaultLayout = "a4-3x8"
  static let order = ["a4-3x8", "thermal-50x25"]
  static let layouts: [String: Layout] = [
    "a4-3x8": Layout(name: "A4 sheet, 3 × 8 labels", columns: 3, rows: 8),
    "thermal-50x25": Layout(name: "Thermal label, 50 × 25 mm", columns: 1, rows: 1),
  ]

  static let layoutKey = "item-labels:layout"
  static func offsetKey(_ layout: String) -> String { "item-labels:offset:\(layout)" }

  static func rememberedLayout() -> String {
    let saved = UserDefaults.standard.string(forKey: layoutKey) ?? ""
    return layouts[saved] == nil ? defaultLayout : saved
  }

  static func rememberLayout(_ layout: String) {
    UserDefaults.standard.set(layout, forKey: layoutKey)
  }

  static func rememberedOffset(_ layout: String) -> (x: Double, y: Double) {
    guard let raw = UserDefaults.standard.string(forKey: offsetKey(layout)),
      let value = try? JSONValue.parse(Data(raw.utf8)),
      let x = value["x"]?.double, let y = value["y"]?.double, x.isFinite, y.isFinite
    else { return (0, 0) }
    return (x, y)
  }

  static func rememberOffset(_ layout: String, x: Double, y: Double) {
    let value: JSONValue = .object(["x": .number(x), "y": .number(y)])
    if let data = try? value.data() { UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: offsetKey(layout)) }
  }

  /// `clampOffset`: within 20 mm either way, to a tenth.
  static func offset(_ value: Double) -> Double {
    guard value.isFinite else { return 0 }
    return max(-20, min(20, (value * 10).rounded() / 10))
  }

  /// `clampCopies`: 1 to 100.
  static func copies(_ value: Double) -> Double {
    guard value.isFinite else { return 1 }
    return max(1, min(100, value.rounded()))
  }

  /// The first label used on a sheet, from 1.
  static func start(_ value: Double, _ layout: Layout) -> Double {
    guard value.isFinite else { return 1 }
    return max(1, min(Double(layout.columns * layout.rows), value.rounded()))
  }

  /// The items asked for (active ones otherwise): how many have an SKU, and how many don't.
  static func items(_ products: [JSONValue], ids: [String]?) -> (coded: Int, uncoded: Int) {
    let wanted = ids.flatMap { $0.isEmpty ? nil : Set($0) }
    let chosen = products.filter { wanted?.contains($0.rid) ?? !$0.flag("archived") }
    let coded = chosen.filter { !$0.str("sku").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    return (coded, chosen.count - coded)
  }
}
