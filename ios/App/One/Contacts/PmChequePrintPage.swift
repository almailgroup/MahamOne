import MahamKit
import SwiftUI

// Printing a cheque issued onto its bank's leaf (`/payments-made/:id/cheque`,
// src/apps/books/pages/cheques/cheque-print.tsx) and a layout's test print
// on plain paper (`/cheques/test-print`, test-print.tsx). The leaf is the
// web's own page, drawn by the bundled print renderer with this iPhone's
// printer offset, and printed at its real size (ActualSizePrint); while the
// cheque can't be printed, only that page's leaf is drawn (`/print/cheque-face/:id`)
// and nothing prints. What the page works out (the notes, whether each field
// fits, the text a print records) comes from the web's code in the same
// bundle (`chequeInfo`).
// The print, a spoiled leaf and the next leaf are saved by the ports of
// src/db/cheque-print.ts (PmChequePrint).

/// How far this iPhone's printer is off for a layout, kept on this device only
/// (the web's `cheque-offset:<layout>` in `db.meta`): a company layout made
/// on another device starts from this printer's offset for its bank's built-in layout.
@MainActor
enum PmChequeOffsets {
  static func key(_ layoutId: String) -> String { "cheque-offset:\(layoutId)" }

  static func read(_ layoutId: String) -> (x: Double, y: Double)? {
    guard let raw = UserDefaults.standard.string(forKey: key(layoutId)),
      let value = try? JSONValue.parse(Data(raw.utf8)),
      let x = value["x"]?.double, let y = value["y"]?.double, x.isFinite, y.isFinite
    else { return nil }
    return (x, y)
  }

  /// `deviceChequeOffset(layout)`.
  static func device(_ layout: JSONValue) -> (x: Double, y: Double) {
    read(layout.str("id")) ?? read(PmChequePrint.presetLayoutId(layout.str("bank"))) ?? (0, 0)
  }

  /// `setDeviceChequeOffset(layoutId, offset)`: within 15 mm either way, to a tenth.
  static func set(_ layoutId: String, x: Double, y: Double) {
    func clamp(_ n: Double) -> Double { max(-15, min(15, (n * 10).rounded() / 10)) }
    let value: JSONValue = .object(["x": .number(clamp(x)), "y": .number(clamp(y))])
    if let data = try? value.data() {
      UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: key(layoutId))
    }
  }

  /// The offset as the web's pages read it (`db.meta` rows), for the print renderer.
  static func meta(_ layout: JSONValue) -> [JSONValue] {
    let offset = device(layout)
    return [
      .object([
        "key": .string(key(layout.str("id"))),
        "value": .object(["x": .number(offset.x), "y": .number(offset.y)]),
      ])
    ]
  }
}

/// The web's `Note`: information on slate, a warning on amber, a refusal on red, a print recorded on green.
struct PmPrintNote<Action: View>: View {
  enum Tone { case info, warning, danger, success }
  let tone: Tone
  let text: String
  @ViewBuilder var action: () -> Action
  @Environment(\.palette) private var palette

  init(_ tone: Tone, _ text: String, @ViewBuilder action: @escaping () -> Action) {
    self.tone = tone
    self.text = text
    self.action = action
  }

  var body: some View {
    let colors: (Color, Color) =
      switch tone {
      case .info: (palette.slate(50), palette.slate(700))
      case .warning: (palette[.amber(50)], palette[.amber(900)])
      case .danger: (palette[.red(50)], palette[.red(800)])
      case .success: (palette[.emerald(50)], palette[.emerald(900)])
      }
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 8) {
        if tone != .success {
          IconView(tone == .info ? Icon.info : Icon.triangleAlert, size: 16).padding(.top, 2)
        }
        Text(text).font(.web(14)).fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      action()
    }
    .foregroundStyle(colors.1)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(colors.0, in: RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous))
    .overlay {
      if tone == .info { RoundedRectangle(cornerRadius: WebRadius.md).stroke(palette.slate(200), lineWidth: 1) }
    }
    .accessibilityElement(children: .combine)
  }
}

extension PmPrintNote where Action == EmptyView {
  init(_ tone: Tone, _ text: String) {
    self.init(tone, text) { EmptyView() }
  }
}

/// What the web's print page works out about a cheque (`mahamPrint.chequeInfo`).
struct PmChequeInfo {
  let raw: JSONValue
  var layout: JSONValue? {
    guard let layout = raw["layout"], !layout.isNull else { return nil }
    return layout
  }
  var refusal: String? { raw["refusal"]?.string }
  var payee: String { raw["payee"]?.string ?? "" }
  var fits: Bool { raw["fit"]?["fits"]?.bool ?? false }
  var wordsFit: Bool { raw["fit"]?["words"]?.bool ?? false }
  var payeeFits: Bool { raw["fit"]?["payee"]?.bool ?? false }
  var figuresFit: Bool { raw["fit"]?["figures"]?.bool ?? false }
  var dateFits: Bool { raw["fit"]?["date"]?.bool ?? false }
  var text: JSONValue { raw["text"] ?? .null }
}

/// `/payments-made/:id/cheque`.
struct PmChequePrintPage: View {
  let id: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var crossed: Bool?
  @State private var info: PmChequeInfo?
  /// The leaf shown; `prints`: it is the web's print page, else only its leaf, which never reaches a printer.
  @State private var preview: (key: String, url: URL, prints: Bool)?
  @State private var failed: String?
  @State private var asking: Asking?
  @State private var printing = false

  enum Asking: Identifiable {
    case result, spoil, reprint, changed, next
    var id: Self { self }
  }

  var body: some View {
    let one = model.one
    let payment = one.record(.payments, id)
    let cheque = payment?["cheque"] ?? .null
    let number = cheque.str("number")
    WebPage {
      if let payment, payment.str("direction") == "out", payment.obj("cheque") != nil {
        page(payment, cheque: cheque, number: number)
      } else {
        WebEmptyState(icon: .fileQuestion, title: t("This cheque could not be found."))
      }
    }
    .onAppear { if crossed == nil { crossed = cheque["crossed"]?.bool == true } }
    .task(id: renderKey(payment)) {
      guard let payment else { return }
      await render(payment)
    }
    .modifier(dialogs(payment))
  }

  // MARK: The page

  @ViewBuilder
  private func page(_ payment: JSONValue, cheque: JSONValue, number: String) -> some View {
    let one = model.one
    let company = one.company
    let printingOn = company?["chequePrinting"]?.bool == true
    let edits = PmUI.payments && PmUI.edits(model)
    let layout = info?.layout
    let refusal = PmChequePrint.printRefusal(payment)
    let arabic = LanguageStore.shared.isArabic
    let bank = PmChequeRules.bankName(layout?.str("bank") ?? cheque.str("bank"), arabic: arabic)
    let layoutName = layout.map { arabic && !$0.str("nameAr").isEmpty ? $0.str("nameAr") : $0.str("name") } ?? ""
    let blocked = isBlocked(info, refusal: refusal, printingOn: printingOn, edits: edits)
    PageHeader(
      t("Print cheque {number}", ["number": number]),
      description: [bank, layoutName == bank ? "" : layoutName, one.format.money(payment.num("amount"), payment.text("currency"))]
        .filter { !$0.isEmpty }.joined(separator: " · "),
      breadcrumb: t("Payment {number}", ["number": payment.str("number")]),
      onBreadcrumb: { router.back() }
    ) {
      if layout != nil {
        WebButton(t("Test print"), icon: .ruler, variant: .outline) {
          router.push(.chequeTestPrint(bank: layout?.str("bank") ?? ""))
        }
      }
      WebButton(t("Print cheque"), icon: .printer, size: .md, loading: printing) {
        Task { await print(payment, number: number) }
      }
      // Only the leaf as it is now (crossed or not) prints: never a preview still being made again.
      .disabled(blocked || preview == nil || preview?.key != renderKey(payment))
    }
    if info != nil, layout == nil {
      PmPrintNote(
        .info,
        t(
          "There is no cheque layout for {bank}. Cheques on Burgan Bank and KFH are printed.",
          ["bank": bank.isEmpty ? t("this bank") : bank]))
    } else {
      Card {
        CardBody {
          VStack(alignment: .leading, spacing: 12) {
            notes(payment, cheque: cheque, refusal: refusal, printingOn: printingOn, edits: edits, blocked: blocked)
            if layout?["crossing"]?.bool == true {
              IwCheckRow(
                label: t("Cross the cheque: A/C payee only"),
                description: t("Prints “يصرف للمستفيد الأول / A/C Payee Only”."), checked: crossed == true
              ) { crossed = !(crossed ?? false) }
              .disabled(refusal != nil)
            }
          }
        }
      }
      leaf
    }
  }

  @ViewBuilder
  private func notes(
    _ payment: JSONValue, cheque: JSONValue, refusal: String?, printingOn: Bool, edits: Bool, blocked: Bool
  ) -> some View {
    let format = model.one.format
    let canAct = edits && printingOn
    if !printingOn {
      PmPrintNote(.info, t("Cheque printing is off. The owner turns it on in Settings → Payment details."))
    }
    if !edits {
      PmPrintNote(.info, t("You can view this company but not change it."))
    }
    if refusal == "printed", let printedAt = cheque.text("printedAt") {
      PmPrintNote(
        .success,
        "\(t("Printed on {date} on leaf {number}.", ["date": format.dateTime(printedAt), "number": cheque.str("number")])) \(t("To print it again, mark that leaf spoiled first."))"
      ) {
        if canAct { WebButton(t("Print again on a new leaf"), variant: .outline, size: .sm) { asking = .reprint } }
      }
    } else if refusal == "changed", let printedAt = cheque.text("printedAt") {
      PmPrintNote(
        .warning,
        t(
          "Leaf {number} was printed on {date}, but the cheque was changed on another device afterwards: the leaf no longer matches it. Mark the leaf spoiled and destroy it, then print the cheque again.",
          ["date": format.dateTime(printedAt), "number": PmChequeRules.printedLeafNumber(cheque)])
      ) {
        if canAct { WebButton(t("Mark the leaf spoiled"), variant: .outline, size: .sm) { asking = .changed } }
      }
    } else if refusal == "leaf_spoiled" {
      PmPrintNote(
        .warning,
        t(
          "Leaf {number} was recorded as spoiled when the cheque changed after printing. Take the next leaf.",
          ["number": cheque.str("number")])
      ) {
        if canAct { WebButton(t("Take the next leaf"), variant: .outline, size: .sm) { asking = .next } }
      }
    } else if let refusal {
      PmPrintNote(.danger, t(PmChequePrint.refusalText[refusal] ?? refusal))
    }
    if let info {
      if info.payee.isEmpty {
        PmPrintNote(.danger, t("Enter who the cheque is payable to (Pay to) on the payment first."))
      }
      if !info.wordsFit {
        PmPrintNote(
          .danger,
          t(
            "The amount in words doesn’t fit on the two lines of the leaf. Make the lines longer in the cheque layout."
          ))
      }
      if !info.payee.isEmpty, !info.payeeFits {
        PmPrintNote(
          .danger,
          t(
            "The payee’s name doesn’t fit on its line. Shorten it on the payment, or make the line longer in the cheque layout."
          ))
      }
      if !info.figuresFit || !info.dateFits {
        PmPrintNote(
          .danger,
          t("The amount in figures or the date doesn’t fit in its box. Make the box wider in the cheque layout."))
      }
      if info.layout?["calibrated"]?.bool != true {
        PmPrintNote(
          .warning,
          t(
            "This layout has not been checked against a real leaf yet. Make a test print on plain paper first and hold it over a leaf."
          ))
      }
    }
    if !blocked {
      PmPrintNote(
        .info, t("Put leaf {number} in the printer. It prints at its real size, with no margins.", ["number": cheque.str("number")]))
    }
    if let failed {
      PmPrintNote(.danger, failed)
    }
  }

  /// The leaf, on screen even while printing is blocked (the web hides it only on paper): the notes
  /// above say why it can't print, and Print cheque stays off.
  @ViewBuilder
  private var leaf: some View {
    if let preview {
      PDFPreview(url: preview.url, revision: preview.key)
        .frame(height: 260)
        .clipShape(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: WebRadius.lg).stroke(palette.slate(200), lineWidth: 1))
        .padding(.top, 16)
        .accessibilityLabel(Text(t("Cheque {number}", ["number": model.one.record(.payments, id)?["cheque"]?.str("number") ?? ""])))
    } else if failed == nil {
      ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
    }
  }

  /// Nothing reaches a leaf that can't be printed (the page's `blocked`).
  private func isBlocked(_ info: PmChequeInfo?, refusal: String?, printingOn: Bool, edits: Bool) -> Bool {
    guard let info else { return true }
    return !printingOn || !edits || refusal != nil || info.payee.isEmpty || !info.fits || info.layout == nil
  }

  // MARK: Rendering

  /// The cheque as the leaf prints it, crossed as ticked here.
  private func printed(_ payment: JSONValue) -> JSONValue {
    var copy = payment
    var cheque = payment["cheque"] ?? .object([:])
    cheque.set("crossed", crossed == true ? .bool(true) : nil)
    copy.set("cheque", cheque)
    return copy
  }

  /// The web's print page (`/payments-made/:id/cheque`), the file Print cheque sends; or, while the
  /// cheque can't be printed, only the leaf that page draws (`/print/cheque-face/:id`, whatever
  /// refuses it): the web's page shows the leaf on screen then, keeps it off paper, and says why.
  private func leafPDF(face: Bool, name: String, overrides: [String: [JSONValue]]) async throws -> URL {
    try await PrintRenderer.shared.pdf(
      model, page: .cheque, path: face ? "/print/cheque-face/\(id)" : "/payments-made/\(id)/cheque", name: name,
      key: face ? "cheque-face-\(id)" : "cheque-\(id)", overrides: overrides)
  }

  private func renderKey(_ payment: JSONValue?) -> String {
    guard let payment else { return "" }
    let layouts = model.one.records(.chequeLayouts).map { $0.str("updatedAt") }.joined()
    let printingOn = model.one.company?["chequePrinting"]?.bool == true
    return "\(payment.str("updatedAt"))|\(crossed == true)|\(layouts)|\(printingOn)|\(PmUI.edits(model))"
  }

  private func render(_ payment: JSONValue) async {
    // One render at a time on the shared page: a newer one (the cheque crossed meanwhile) waits,
    // and an older one's leaf is never kept under the newer key (`guard` below).
    await PrintRenderer.shared.serially { await renderNow(payment) }
  }

  private func renderNow(_ payment: JSONValue) async {
    let one = model.one
    let saved = one.records(.chequeLayouts).filter { $0.str("companyId") == one.companyId ?? "" }
    let layout = PmChequePrint.layoutFor(
      payment["cheque"]?.str("bank") ?? "", saved: saved, companyId: one.companyId ?? "")
    let overrides: [String: [JSONValue]] = [
      "payments": [printed(payment)], "meta": layout.map { PmChequeOffsets.meta($0) } ?? [],
    ]
    let name = FileNames.fileName([t("Cheque {number}", ["number": payment["cheque"]?.str("number") ?? ""])], "pdf")
    let printingOn = one.company?["chequePrinting"]?.bool == true
    let edits = PmUI.payments && PmUI.edits(model)
    let refusal = PmChequePrint.printRefusal(payment)
    let key = renderKey(payment)
    do {
      // Blocked before the leaf is measured (printing off, view only, a refusal): only its leaf is drawn.
      let refused = layout != nil && (!printingOn || !edits || refusal != nil)
      var url = try await leafPDF(face: refused, name: name, overrides: overrides)
      let found = try await PmChequeInfo(raw: PrintRenderer.shared.answer("chequeInfo", id))
      let prints = !isBlocked(found, refusal: refusal, printingOn: printingOn, edits: edits)
      // Blocked by the leaf itself (no payee, a field that doesn't fit): drawn again, only its leaf.
      if !refused, !prints, found.layout != nil {
        url = try await leafPDF(face: true, name: name, overrides: overrides)
      }
      // Another render asked for meanwhile (the cheque crossed, a layout saved): its leaf is the one kept.
      guard key == renderKey(model.one.record(.payments, id) ?? payment) else { return }
      info = found
      preview = (key, url, prints)
      failed = nil
    } catch {
      // A render no longer wanted says nothing.
      guard key == renderKey(model.one.record(.payments, id) ?? payment) else { return }
      failed = DcPdf.message(error)
    }
  }

  // MARK: Printing

  /// Every print is logged (`recordChequePrintAttempt`), then asked about.
  private func print(_ payment: JSONValue, number: String) async {
    guard let preview, preview.prints, preview.key == renderKey(payment), !printing else { return }
    let url = preview.url
    printing = true
    defer { printing = false }
    let paymentId = id
    do {
      try await model.one.write { ctx in
        try PmChequePrint.recordAttempt(ctx, paymentId: paymentId)
        return JSONValue.null
      }
    } catch {
      DcWrite.fail(model, error)
    }
    ActualSizePrint.present(url, jobName: t("Cheque {number}", ["number": number])) { _ in
      asking = .result
    }
  }

  /// `recordChequePrinted`: the print, with what was printed on the leaf.
  private func recordPrint(_ payment: JSONValue) async {
    guard let info, let layout = info.layout else { return }
    let number = payment["cheque"]?.str("number") ?? ""
    do {
      let ticked = crossed == true
      let paymentId = id
      let layoutId = layout.str("id")
      let text = info.text
      try await model.one.write { ctx in
        try PmChequePrint.recordPrinted(ctx, paymentId: paymentId, layoutId: layoutId, text: text, crossed: ticked)
      }
      asking = nil
      model.toast = Toast(kind: .success, message: t("Cheque {number} printed", ["number": number]))
      router.back()
    } catch {
      DcWrite.fail(model, error)
    }
  }

  private func dialogs(_ payment: JSONValue?) -> PmChequeDialogsModifier {
    PmChequeDialogsModifier(
      payment: payment, asking: $asking, misprint: info?.text,
      onRecord: { if let payment { Task { await recordPrint(payment) } } })
  }
}

extension PmChequePrintPage {
  /// `printable` (the payment's page, the register's menu): a cheque issued, once the company prints
  /// cheques, on a bank with a layout, that prints now or after a leaf is marked spoiled.
  @MainActor
  static func printable(_ payment: JSONValue, model: AppModel) -> Bool {
    let one = model.one
    guard one.company?["chequePrinting"]?.bool == true, payment.str("direction") == "out", PmUI.payments,
      PmUI.edits(model), let cheque = payment.obj("cheque")
    else { return false }
    let saved = one.records(.chequeLayouts).filter { $0.str("companyId") == one.companyId ?? "" }
    let hasLayout = PmChequePrint.layoutFor(cheque.str("bank"), saved: saved, companyId: one.companyId ?? "") != nil
    return hasLayout && PmChequePrint.printableAfterLeaf(PmChequePrint.printRefusal(payment))
  }
}

/// The page's two questions: did it print, and the spoiled leaf (or the next one).
struct PmChequeDialogsModifier: ViewModifier {
  let payment: JSONValue?
  @Binding var asking: PmChequePrintPage.Asking?
  let misprint: JSONValue?
  let onRecord: () -> Void

  func body(content: Content) -> some View {
    let number = payment?["cheque"]?.str("number") ?? ""
    content
      .webDialog(
        isPresented: Binding(get: { asking == .result }, set: { if !$0, asking == .result { asking = nil } }),
        title: t("Did the cheque print correctly?"),
        description: t(
          "Check leaf {number}: the date, the payee, and the amount in words and in figures.", ["number": number])
      ) {
        EmptyView()
      } footer: {
        WebButton(t("It didn’t print"), variant: .ghost) { asking = nil }
        WebButton(t("No, the leaf is spoiled"), variant: .outline) { asking = .spoil }
        WebButton(t("Yes, record the print")) { onRecord() }
      }
      .sheet(
        item: Binding(
          get: { asking == .result ? nil : asking },
          set: { if $0 == nil { asking = nil } })
      ) { mode in
        Group {
          if let payment {
            PmSpoilLeafSheet(
              payment: payment, misprint: mode == .spoil ? misprint : nil, nextOnly: mode == .next,
              changed: mode == .changed
            ) { asking = nil }
            .presentationDetents([.medium, .large])
          }
        }
        .ownPage()
      }
  }
}

/// `SpoilDialog`: the leaf recorded as spoiled (or only the next leaf taken), and its number.
struct PmSpoilLeafSheet: View {
  let payment: JSONValue
  /// What was just printed on the leaf, when it printed wrongly.
  let misprint: JSONValue?
  /// The leaf is already recorded as spoiled: only the next one is asked for.
  let nextOnly: Bool
  /// The printed cheque was changed on another device: its leaf no longer matches it.
  let changed: Bool
  let onClose: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var reason = ""
  @State private var next = ""
  @State private var busy = false
  @State private var loaded = false

  /// The leaf spoiled is the one printed on; a number given to the cheque since then was never printed.
  private var number: String {
    let cheque = payment["cheque"] ?? .null
    return cheque.text("printedAt") != nil && misprint == nil
      ? PmChequeRules.printedLeafNumber(cheque) : cheque.str("number").trimmingCharacters(in: .whitespaces)
  }

  var body: some View {
    let cheque = payment["cheque"] ?? .null
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(
            nextOnly
              ? t("Leaf {number} is spoiled. The cheque prints on the next leaf.", ["number": number])
              : t(
                "Leaf {number} is recorded as spoiled: destroy it. The cheque then prints on the next leaf.",
                ["number": number])
          )
          .font(.web(14))
          .foregroundStyle(palette.slate(600))
          if !nextOnly {
            Field(t("Reason")) { TextInput(text: $reason) }
          }
          Field(
            t("Number of the next leaf"), hint: t("The number the bank printed on the next leaf of the cheque book.")
          ) {
            TextInput(text: $next, keyboard: .numberPad).environment(\.layoutDirection, .leftToRight)
          }
          HStack(spacing: 8) {
            WebButton(t("Close"), variant: .outline) { onClose() }
            WebButton(
              nextOnly ? t("Use this leaf") : t("Record the spoiled leaf"), variant: nextOnly ? .primary : .danger,
              loading: busy
            ) { Task { await save() } }
          }
          .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
      }
      .navigationTitle(nextOnly ? t("Take the next leaf") : t("Spoiled leaf"))
      .navigationBarTitleDisplayMode(.inline)
    }
    .onAppear {
      guard !loaded else { return }
      loaded = true
      reason = misprint != nil ? t("Printed wrongly") : changed ? t("Changed on another device after printing") : t("Printed again")
      let current = cheque.str("number").trimmingCharacters(in: .whitespaces)
      next = number == current ? PmChequePrint.nextLeafNumber(number) : current
    }
  }

  private func save() async {
    busy = true
    defer { busy = false }
    let id = payment.rid
    let given = (reason, next, misprint, t("Spoiled"))
    do {
      try await model.one.write { ctx in
        try PmChequePrint.recordSpoiledLeaf(
          ctx, paymentId: id, reason: given.0, nextNumber: given.1, text: given.2, spoiled: given.3)
      }
      let leaf = next.trimmingCharacters(in: .whitespaces)
      model.toast = Toast(
        kind: .success,
        message: nextOnly
          ? t("Put leaf {next} in the printer.", ["next": leaf])
          : t("Leaf {number} recorded as spoiled. Put leaf {next} in the printer.", ["number": number, "next": leaf]))
      onClose()
    } catch {
      DcWrite.fail(model, error)
    }
  }
}

// MARK: Test print

/// `/cheques/test-print?bank=`: a 10 mm grid, millimetre rulers and the fields' outlines with a sample
/// cheque, to print on plain paper and hold over a real leaf; the nudges move every field for this iPhone only.
struct PmChequeTestPrintPage: View {
  let bank: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var offset: (x: Double, y: Double) = (0, 0)
  @State private var preview: (key: String, url: URL)?
  @State private var failed: String?

  /// How far each press moves the print, in millimetres.
  private static let step = 0.5

  var body: some View {
    let one = model.one
    let saved = one.records(.chequeLayouts).filter { $0.str("companyId") == one.companyId ?? "" }
    let code = bank.trimmingCharacters(in: .whitespaces).uppercased()
    let layout = PmChequePrint.layoutFor(code.isEmpty ? "BRGN" : code, saved: saved, companyId: one.companyId ?? "")
    let arabic = LanguageStore.shared.isArabic
    WebPage {
      if let layout {
        let name = arabic && !layout.str("nameAr").isEmpty ? layout.str("nameAr") : layout.str("name")
        PageHeader(
          t("Test print: {name}", ["name": name]),
          description: t(
            "Print on plain paper at 100% (actual size) with no margins, then hold it over a real leaf against the light. If the fields are off, move them by that much and print again."
          ),
          breadcrumb: t("Cheque layouts"), onBreadcrumb: { router.back() }
        ) {
          WebButton(t("Print"), icon: .printer, size: .md) {
            if let url = preview?.url { ActualSizePrint.present(url, jobName: t("Test print")) }
          }
          .disabled(preview == nil)
        }
        Card {
          CardBody {
            VStack(alignment: .leading, spacing: 12) {
              nudges(layout)
              Text(
                t(
                  "Kept on this device only: each printer has its own. Moving the layout for every printer is in Cheque layouts."
                )
              )
              .font(.web(12))
              .foregroundStyle(palette.slate(500))
            }
          }
        }
        if let preview {
          PDFPreview(url: preview.url, revision: preview.key)
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: WebRadius.lg).stroke(palette.slate(200), lineWidth: 1))
            .padding(.top, 16)
        } else if let failed {
          PmPrintNote(.danger, failed).padding(.top, 16)
        } else {
          ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        }
      } else {
        PmPrintNote(
          .info,
          t(
            "There is no cheque layout for {bank}. Cheques on Burgan Bank and KFH are printed.",
            ["bank": PmChequeRules.bankName(code, arabic: arabic)]))
      }
    }
    .onAppear { if let layout { offset = PmChequeOffsets.device(layout) } }
    .task(id: layout.map { "\($0.str("id"))|\($0.str("updatedAt"))|\(offset.x)|\(offset.y)" } ?? "") {
      guard let layout else { return }
      await render(layout)
    }
  }

  private func nudges(_ layout: JSONValue) -> some View {
    func signed(_ n: Double) -> String { "\(n > 0 ? "+" : "")\(String(format: "%.1f", n))" }
    return VStack(alignment: .leading, spacing: 8) {
      // The leaf doesn't turn round in Arabic: left is left.
      HStack(spacing: 4) {
        nudge(.arrowLeft, t("Move 0.5 mm left"), layout, dx: -Self.step, dy: 0)
        nudge(.arrowUp, t("Move 0.5 mm up"), layout, dx: 0, dy: -Self.step)
        nudge(.arrowDown, t("Move 0.5 mm down"), layout, dx: 0, dy: Self.step)
        nudge(.arrowRight, t("Move 0.5 mm right"), layout, dx: Self.step, dy: 0)
      }
      .environment(\.layoutDirection, .leftToRight)
      HStack(spacing: 8) {
        Text(t("This printer: {x} mm across, {y} mm down", ["x": signed(offset.x), "y": signed(offset.y)]))
          .font(.web(14))
          .foregroundStyle(palette.slate(700))
          .accessibilityAddTraits(.updatesFrequently)
        if offset.x != 0 || offset.y != 0 {
          WebButton(t("Reset"), icon: .rotateCcw, variant: .ghost, size: .sm) {
            PmChequeOffsets.set(layout.str("id"), x: 0, y: 0)
            offset = PmChequeOffsets.device(layout)
          }
        }
      }
    }
  }

  private func nudge(_ icon: Icon, _ label: String, _ layout: JSONValue, dx: Double, dy: Double) -> some View {
    Button {
      Haptics.play(.tap)
      PmChequeOffsets.set(layout.str("id"), x: offset.x + dx, y: offset.y + dy)
      offset = PmChequeOffsets.device(layout)
    } label: {
      IconView(icon, size: 16)
        .foregroundStyle(palette.slate(700))
        .frame(width: 44, height: 44)
    }
    .buttonStyle(.webGlass(.rounded(WebRadius.md)))
    .accessibilityLabel(Text(label))
  }

  private func render(_ layout: JSONValue) async {
    let key = "\(layout.str("id"))|\(offset.x)|\(offset.y)"
    do {
      let url = try await PrintRenderer.shared.pdf(
        model, page: .chequeTest, path: "/cheques/test-print?bank=\(layout.str("bank"))",
        name: FileNames.fileName([t("Test print")], "pdf"), key: "cheque-test-\(layout.str("bank"))",
        overrides: ["meta": PmChequeOffsets.meta(layout)])
      preview = (key, url)
      failed = nil
    } catch {
      failed = DcPdf.message(error)
    }
  }
}
