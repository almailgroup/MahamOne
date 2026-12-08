import MahamKit
import SwiftUI

// Cheque layouts (`/cheques/layouts`, src/apps/books/pages/cheques/layouts.tsx):
// where each bank's leaf takes the date, the payee, the amount in words and
// in figures, and the crossing, in millimetres. The built-in Burgan Bank and
// KFH layouts print until the company saves its own. The preview is the
// web's own leaf with a sample cheque, drawn by the bundled print renderer
// from the layout as it is edited (and whether the sample fits, `layoutFit`);
// saving and going back to the built-in layout are the ports of
// src/db/cheque-print.ts (PmChequePrint).

/// `/cheques/layouts?bank=`.
struct CtChequeLayoutsPage: View {
  /// This page's own address: a link's query is taken only when it names this page.
  @Environment(\.pagePath) private var pagePath
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite: SuiteState?
  @State private var bank = ""

  init() {}

  var body: some View {
    let one = model.one
    let companyId = one.companyId ?? ""
    let saved = one.records(.chequeLayouts).filter { $0.str("companyId") == companyId }
    let banks = PmChequePrint.layoutBanks(saved)
    let chosen = banks.contains(bank) ? bank : (banks.first ?? "BRGN")
    let layout = PmChequePrint.layoutFor(chosen, saved: saved, companyId: companyId)
    let printingOn = one.company?["chequePrinting"]?.bool == true
    let mayEdit = AwAccess(model, suite).accounting
    // Layouts are records of a table the server must know (database version 16).
    let tables = one.cloud.map { $0.has("tables_v16") } ?? true
    // Layouts are looked at, not changed, until the company prints cheques.
    let locked = !mayEdit || !printingOn
    WebPage {
      PageHeader(
        t("Cheque layouts"),
        description: t(
          "Where each bank’s cheque leaf takes the date, the payee and the amount, for printing cheques issued."),
        breadcrumb: t("Cheques"),
        onBreadcrumb: {
          if router.path.isEmpty { router.go(.cheques) } else { router.back() }
        }
      ) {
        WebButton(t("Test print"), icon: .ruler, variant: .outline) {
          router.push(.chequeTestPrint(bank: chosen))
        }
      }
      VStack(alignment: .leading, spacing: 12) {
        if !printingOn {
          PmPrintingOffNote()
        }
        if !mayEdit {
          CtNote(.info, lines: [t("Owners, admins and accountants change cheque layouts. You can look at them.")])
        } else if !tables {
          CtNote(
            .warning,
            lines: [
              t(
                "Saving layouts needs the latest database script on the server: ask the owner to run it (Settings → Cloud and sync). The built-in layouts print meanwhile."
              )
            ])
        }
        Segmented(
          selection: Binding(get: { chosen }, set: { bank = $0 }),
          options: banks.map { SegmentOption($0, CtCheques.bankName($0)) }
        )
        .padding(.bottom, 8)
      }
      .padding(.bottom, 12)
      if let layout {
        PmLayoutEditor(layout: layout, locked: locked, canSave: !locked && tables)
          .id("\(layout.str("id")):\(layout.str("updatedAt"))")
      }
    }
    // `?bank=`: opened on that bank's layout (a test print's way back).
    .onAppear { takeBank() }
    .onChange(of: ListChipRequest.shared.serial) { _, _ in takeBank() }
  }

  /// `(params.get('bank') ?? '').toUpperCase()`: a bank with no layout shows the first.
  private func takeBank() {
    guard let asked = ListChipRequest.shared.takeQuery(page: pagePath)?["bank"] else { return }
    bank = asked.uppercased()
  }
}

/// "Cheque printing is off. The owner turns it on in Settings → Payment details.", as `CtNote(.info)`,
/// the place underlined and opening that settings section in the app (`layouts.tsx`).
struct PmPrintingOffNote: View {
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  private static let marker = "\u{E000}"

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.md, style: .continuous)
    HStack(alignment: .top, spacing: 10) {
      IconView(.info, size: 16)
        .padding(.top, 1)
      sentence
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .foregroundStyle(palette.slate(600))
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(palette.slate(50), in: shape)
    .border(palette.slate(200), in: shape)
  }

  private var sentence: some View {
    let parts = t("Cheque printing is off. The owner turns it on in {place}.", ["place": Self.marker])
      .components(separatedBy: Self.marker)
    var text = AttributedString(parts.first ?? "")
    var place = AttributedString(t("Settings → Payment details"))
    place.link = URL(string: "maham-settings://payments")
    place.underlineStyle = Text.LineStyle.single
    place.font = Font.web(14, .medium)
    text += place
    text += AttributedString(parts.dropFirst().joined(separator: Self.marker))
    return Text(text)
      .font(.web(14))
      .fixedSize(horizontal: false, vertical: true)
      .tint(palette.slate(600))
      .environment(\.openURL, OpenURLAction { url in follow(url) })
  }

  /// Settings → Payment details, in the app; any other address goes nowhere.
  private func follow(_ url: URL) -> OpenURLAction.Result {
    guard url.scheme == "maham-settings" else { return .discarded }
    Haptics.play(.tap)
    router.push(.settings(section: "payments"))
    return .handled
  }
}

/// `LayoutEditor`: one bank's layout, changed and saved as a whole.
struct PmLayoutEditor: View {
  let layout: JSONValue
  let locked: Bool
  let canSave: Bool
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var draft: JSONValue
  @State private var saving = false
  @State private var crossed = true
  @State private var preview: (key: String, url: URL)?
  @State private var fit: JSONValue?
  @State private var failed: String?
  @State private var confirm: AwConfirm?

  /// A crossing's place for layouts saved without one.
  private static let crossing: JSONValue = .object(["x": 6, "y": 4, "width": 42, "height": 9])

  init(layout: JSONValue, locked: Bool, canSave: Bool) {
    self.layout = layout
    self.locked = locked
    self.canSave = canSave
    _draft = State(initialValue: layout)
  }

  private var dirty: Bool { draft != layout }
  private var own: Bool { !PmChequePrint.isPresetLayoutId(layout.str("id")) }

  var body: some View {
    let problem = PmChequePrint.layoutProblem(draft)
    VStack(alignment: .leading, spacing: 24) {
      previewCard
      leafCard
      fieldsCard
      if !locked { saveBar(problem: problem) }
    }
    .task(id: previewKey) {
      // A moment after the last change, the leaf as it prints.
      try? await Task.sleep(for: .milliseconds(preview == nil ? 0 : 400))
      guard !Task.isCancelled else { return }
      await render()
    }
    // Changes not saved yet: the language or company switch asks first.
    .unsavedChanges(dirty)
    .awConfirm($confirm)
  }

  // MARK: Preview

  private var previewCard: some View {
    Card {
      CardHeader(
        t("Preview"),
        description: draft["calibrated"]?.bool == true
          ? t("At the leaf’s real size, with a sample cheque of 1,250.750 dinars.")
          : t(
            "At the leaf’s real size, with a sample cheque of 1,250.750 dinars. Not checked against a real leaf yet."
          ))
      CardBody {
        VStack(alignment: .leading, spacing: 12) {
          Group {
            if let preview {
              PDFPreview(url: preview.url, revision: preview.key)
            } else if let failed {
              PmPrintNote(.danger, failed)
            } else {
              ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          }
          .frame(height: 200)
          .clipShape(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
          .accessibilityLabel(Text(t("Preview")))
          if fit?["words"]?.bool == false {
            fitProblem(
              t(
                "The amount in words doesn’t fit on the two lines of the leaf. Make the lines longer in the cheque layout."
              ))
          }
          if fit?["figures"]?.bool == false || fit?["date"]?.bool == false {
            fitProblem(
              t("The amount in figures or the date doesn’t fit in its box. Make the box wider in the cheque layout."))
          }
          IwCheckRow(label: t("Show the crossing"), checked: crossed) { crossed.toggle() }
        }
      }
    }
  }

  private func fitProblem(_ text: String) -> some View {
    Text(text)
      .font(.web(14))
      .foregroundStyle(palette[.red(700)])
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityAddTraits(.isStaticText)
  }

  private var previewKey: String {
    "\(draft.hashValue)|\(crossed)"
  }

  private func render() async {
    let key = previewKey
    let extra: JSONValue = .object([
      "layout": draft, "date": .string(ISODates.today()), "crossed": .bool(crossed),
    ])
    do {
      let url = try await PrintRenderer.shared.pdf(
        model, page: .chequeLayout, path: "/print/cheque-layout", name: "\(t("Preview")).pdf",
        key: "cheque-layout-preview", extra: extra)
      let argument = String(decoding: try extra.data(), as: UTF8.self)
      fit = try await PrintRenderer.shared.answer("layoutFit", argument)
      preview = (key, url)
      failed = nil
    } catch {
      if !Task.isCancelled { failed = DcPdf.message(error) }
    }
  }

  // MARK: The leaf

  private var leafCard: some View {
    Card {
      CardHeader(t("Leaf"), description: t("Measured from the top left corner of the leaf, in millimetres."))
      CardBody {
        VStack(alignment: .leading, spacing: 16) {
          Field(t("Name")) { TextInput(text: text(["name"])) }
          Field(t("Name in Arabic"), optional: true) {
            TextInput(text: text(["nameAr"])).environment(\.layoutDirection, .rightToLeft)
          }
          HStack(alignment: .top, spacing: 12) {
            Field(t("Width (mm)")) { SwNumberField(value: number(["size", "width"]), blankZero: false) }
            Field(t("Height (mm)")) { SwNumberField(value: number(["size", "height"]), blankZero: false) }
          }
          Field(
            t("Move every field right (mm)"),
            hint: t("For every printer; each printer also has its own, in the test print.")
          ) {
            SwNumberField(value: number(["offset", "x"]), blankZero: false, keyboard: .numbersAndPunctuation)
          }
          Field(t("Move every field down (mm)")) {
            SwNumberField(value: number(["offset", "y"]), blankZero: false, keyboard: .numbersAndPunctuation)
          }
          Field(t("Amount in words")) {
            Segmented(
              selection: choice("wordsLanguage", fallback: "ar"),
              options: [SegmentOption("ar", t("Arabic")), SegmentOption("en", t("English"))])
          }
          Field(t("Date written as")) {
            Segmented(
              selection: choice("dateStyle", fallback: "slashes"),
              options: [SegmentOption("slashes", "12/10/2026"), SegmentOption("boxes", t("One digit per box"))])
          }
          Field(t("Before the figures"), hint: t("Such as KD, when the leaf has none.")) {
            TextInput(text: text(["figures", "prefix"])).environment(\.layoutDirection, .leftToRight)
          }
          Field(t("Around the figures"), hint: t("So that nothing can be added, such as **.")) {
            TextInput(text: text(["figures", "guard"])).environment(\.layoutDirection, .leftToRight)
          }
          Switch(
            t("Checked against a real leaf"),
            description: t(
              "Turn on once a test print on plain paper lines up with a real leaf on the office printer."),
            isOn: Binding(
              get: { draft["calibrated"]?.bool == true },
              set: { draft.set("calibrated", .bool($0)) }))
        }
        .disabled(locked)
      }
    }
  }

  // MARK: The fields

  private var fieldsCard: some View {
    Card {
      CardHeader(t("Fields"))
      CardBody {
        VStack(alignment: .leading, spacing: 20) {
          ForEach(PmChequePrint.layoutFields, id: \.self) { key in
            fieldRow(key)
          }
        }
        .disabled(locked)
      }
    }
  }

  private func fieldRow(_ key: String) -> some View {
    let field = t(Self.fieldLabels[key] ?? key)
    let parts: [(part: String, label: String, spoken: String)] = [
      ("x", t("From the left"), t("{field}: from the left (mm)", ["field": field])),
      ("y", t("From the top"), t("{field}: from the top (mm)", ["field": field])),
      ("width", t("Width"), t("{field}: width (mm)", ["field": field])),
      ("height", t("Height"), t("{field}: height (mm)", ["field": field])),
    ]
    return VStack(alignment: .leading, spacing: 8) {
      Text(field)
        .font(.web(14, .medium))
        .foregroundStyle(palette.slate(700))
        .accessibilityAddTraits(.isHeader)
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
        ForEach(parts, id: \.part) { item in
          VStack(alignment: .leading, spacing: 4) {
            Text(item.label)
              .font(.web(12, .medium))
              .foregroundStyle(palette.slate(500))
            SwNumberField(value: box(key, item.part), blankZero: false)
              .accessibilityLabel(Text(item.spoken))
          }
        }
      }
    }
  }

  /// `LAYOUT_FIELD_LABELS`.
  private static let fieldLabels = [
    "date": "Date", "payee": "Pay to", "wordsLine1": "Amount in words, line 1",
    "wordsLine2": "Amount in words, line 2", "figures": "Amount in figures", "crossing": "A/C payee only",
  ]

  // MARK: Saving

  private func saveBar(problem: String?) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(
        problem.map { t($0) }
          ?? (dirty
            ? t("You have unsaved changes.")
            : own
              ? t("This company’s layout prints cheques on this bank.")
              : t("The built-in layout prints cheques on this bank."))
      )
      .font(.web(14))
      .foregroundStyle(problem != nil ? palette[.red(700)] : palette.slate(600))
      .fixedSize(horizontal: false, vertical: true)
      FlowLayout(spacing: 8) {
        if own && PmChequePrint.presetBanks.contains(layout.str("bank").uppercased()) {
          WebButton(t("Use the built-in layout"), icon: .rotateCcw, variant: .ghost) { askBuiltIn() }
            .disabled(!canSave)
        }
        if dirty {
          WebButton(t("Discard"), variant: .ghost) { draft = layout }
            .disabled(saving)
        }
        WebButton(t("Save layout"), loading: saving) { Task { await save() } }
          .disabled(!canSave || !dirty || problem != nil)
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.surface, in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.xl).stroke(palette.slate(200), lineWidth: 1))
  }

  private func save() async {
    saving = true
    let input = draft
    let cloud = model.one.cloud
    let saved = await SwSave.run(model, done: t("Cheque layout saved")) { ctx in
      _ = try PmChequePrint.saveLayout(ctx, input, cloud: cloud)
    }
    // A saved layout comes back as a new record and the editor starts again from it.
    if !saved { saving = false }
  }

  private func askBuiltIn() {
    let id = layout.str("id")
    confirm = AwConfirm(
      title: t("Use the built-in layout again?"),
      description: t(
        "Cheques on this bank print with the built-in layout. This layout is kept with the cheques printed with it."),
      confirmLabel: t("Use the built-in layout")
    ) {
      Task {
        let cloud = model.one.cloud
        await SwSave.run(model, done: t("The built-in layout prints again")) { ctx in
          try PmChequePrint.archiveLayout(ctx, id: id, cloud: cloud)
        }
      }
    }
  }

  // MARK: Bindings

  private static func mm(_ value: Double) -> Double { (value * 10).rounded() / 10 }

  private static func get(_ value: JSONValue, _ path: [String]) -> JSONValue? {
    var at: JSONValue? = value
    for key in path { at = at?[key] }
    return at
  }

  private static func put(_ value: JSONValue, _ path: [String], _ new: JSONValue) -> JSONValue {
    guard let head = path.first else { return new }
    var copy = value
    let child = value[head] ?? .object([:])
    copy.set(head, path.count == 1 ? new : put(child, Array(path.dropFirst()), new))
    return copy
  }

  private func text(_ path: [String]) -> Binding<String> {
    Binding(
      get: { Self.get(draft, path)?.string ?? "" },
      set: { draft = Self.put(draft, path, .string($0)) })
  }

  private func number(_ path: [String]) -> Binding<Double> {
    Binding(
      get: { Self.get(draft, path)?.double ?? 0 },
      set: { draft = Self.put(draft, path, .number(Self.mm($0))) })
  }

  private func choice(_ key: String, fallback: String) -> Binding<String> {
    Binding(
      get: { draft[key]?.string ?? fallback },
      set: { value in if !locked { draft.set(key, .string(value)) } })
  }

  /// A field's measurement; a crossing missing from an older layout starts from its usual place.
  private func box(_ key: String, _ part: String) -> Binding<Double> {
    Binding(
      get: { (draft["fields"]?[key] ?? Self.crossing)[part]?.double ?? 0 },
      set: { value in
        var field = draft["fields"]?[key] ?? Self.crossing
        field.set(part, .number(Self.mm(value)))
        draft = Self.put(draft, ["fields", key], field)
      })
  }
}
