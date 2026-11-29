import Foundation

/// The port of printing a cheque issued onto its bank's leaf: the rules of
/// src/lib/cheque-print.ts (which cheques may be printed, the leaf numbers)
/// and src/lib/cheque-layouts.ts (the built-in layouts, what makes a layout
/// valid), and the writes of src/db/cheque-print.ts (a print sent, a print
/// recorded, a spoiled leaf, a company's layout saved or put away). Every
/// print and every spoiled leaf is logged: two printed leaves would be two
/// cheques. Printing posts nothing.
public enum PmChequePrint {
  // MARK: Which cheques print

  /// `REFUSAL_TEXT`: why a cheque can't be printed now (English keys).
  public static let refusalText: [String: String] = [
    "not_cheque": "This payment has no cheque.",
    "received": "Only cheques the company issues are printed.",
    "void": "This cheque is void.",
    "cancelled": "This cheque was cancelled.",
    "cleared": "This cheque has cleared.",
    "returned": "This cheque came back unpaid.",
    "presented": "Only a cheque not yet presented can be printed.",
    "currency": "Only cheques in Kuwaiti dinars are printed.",
    "amount": "The cheque has no amount.",
    "printed": "This cheque was printed. To print it again, mark its leaf spoiled first.",
    "changed":
      "This cheque was changed after it was printed: its leaf no longer matches it. Mark the leaf spoiled first.",
    "leaf_spoiled": "The leaf with this number is spoiled. Enter the number of the next leaf.",
  ]

  /// `printRefusal(payment)`: why the cheque can't be printed now, or nil when it can.
  public static func printRefusal(_ payment: JSONValue) -> String? {
    guard payment.dcText("method") == "cheque", let cheque = WebJS.present(payment["cheque"]), WebJS.truthy(cheque)
    else { return "not_cheque" }
    if payment.dcText("direction") != "out" { return "received" }
    let status = cheque.dcText("status")
    if status == "cancelled" { return "cancelled" }
    if status == "returned" { return "returned" }
    if status == "cleared" { return "cleared" }
    if WebJS.truthy(payment["voided"]) { return "void" }
    if status != "held" { return "presented" }
    // Before the amount and currency: a leaf printed, then changed, is marked spoiled first.
    if WebJS.truthy(cheque["printedAt"]) { return printedLeafChanged(payment) ? "changed" : "printed" }
    if WebJS.trim(payment.dcText("currency")).uppercased() != "KWD" { return "currency" }
    if !(Money.round(DcJS.dec(payment["amount"]), 3) > 0) { return "amount" }
    if PmChequeRules.onSpoiledLeaf(cheque) { return "leaf_spoiled" }
    return nil
  }

  /// `printableAfterLeaf(refusal)`: refusals cleared on the print page, by marking a leaf spoiled or taking the next.
  public static func printableAfterLeaf(_ refusal: String?) -> Bool {
    refusal == nil || refusal == "printed" || refusal == "changed" || refusal == "leaf_spoiled"
  }

  /// `chequeDate(date)`: 2026-10-12 → 12/10/2026.
  public static func chequeDate(_ date: String) -> String {
    let parts = date.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
    func part(_ i: Int) -> String { i < parts.count ? parts[i] : "undefined" }
    return "\(part(2))/\(part(1))/\(part(0))"
  }

  /// The amount in printed figures: "KD **1,250.750**" → 1250.75; nil when there is none.
  static func printedAmount(_ figures: String) -> Double? {
    guard
      let regex = try? NSRegularExpression(pattern: #"(\d{1,3}(?:,\d{3})+|\d+)\.(\d{3})(?!\d)"#),
      let match = regex.firstMatch(in: figures, range: NSRange(figures.startIndex..., in: figures)),
      let whole = Range(match.range(at: 1), in: figures), let fils = Range(match.range(at: 2), in: figures)
    else { return nil }
    return Double("\(figures[whole].replacingOccurrences(of: ",", with: "")).\(figures[fils])")
  }

  /// `printedLeafChanged(payment)`: a printed cheque no longer says what was printed on its leaf.
  public static func printedLeafChanged(_ payment: JSONValue) -> Bool {
    guard let cheque = WebJS.present(payment["cheque"]), WebJS.truthy(cheque["printedAt"]),
      let text = WebJS.present(cheque["printedText"]), WebJS.truthy(text)
    else { return false }
    if PmChequeRules.printedLeafNumber(cheque) != WebJS.trim(cheque.dcText("number")) { return true }
    if let bank = text["bank"], WebJS.trim(bank.string ?? "").uppercased() != WebJS.trim(cheque.dcText("bank")).uppercased() {
      return true
    }
    if text["date"] != .string(chequeDate(cheque.dcText("date"))) { return true }
    // Printed in dinars only.
    if WebJS.trim(payment.dcText("currency")).uppercased() != "KWD" { return true }
    if let amount = printedAmount(text.dcText("figures")),
      Money.toMinor(Money.dec(amount), 3) != Money.toMinor(Money.round(DcJS.dec(payment["amount"]), 3), 3)
    {
      return true
    }
    let typed = WebJS.trim(cheque.dcText("drawer"))
    if !typed.isEmpty { return WebJS.trim(text.dcText("payee")) != typed }
    // Printed to the name typed in Pay to, which was cleared: the payee is now the vendor's name.
    if WebJS.truthy(text["typedPayee"]) { return true }
    guard let vendor = text["vendorId"] else { return false }
    return vendor != payment["clientId"]
  }

  /// `nextLeafNumber(number)`: 000123 → 000124; "" when it has no number at the end.
  public static func nextLeafNumber(_ number: String) -> String {
    let text = WebJS.trim(number)
    let scalars = Array(text.unicodeScalars)
    var start = scalars.count
    while start > 0, ("0"..."9").contains(scalars[start - 1]) { start -= 1 }
    guard start < scalars.count else { return "" }
    var head = String.UnicodeScalarView()
    head.append(contentsOf: scalars[..<start])
    var digits = scalars[start...].map { Int($0.value) - 48 }
    var index = digits.count - 1
    while index >= 0 {
      if digits[index] == 9 {
        digits[index] = 0
        index -= 1
      } else {
        digits[index] += 1
        break
      }
    }
    if index < 0 { digits.insert(1, at: 0) }
    return String(head) + digits.map(String.init).joined()
  }

  // MARK: Layouts

  /// `PRESET_BANKS`: banks with a built-in layout.
  public static let presetBanks = ["BRGN", "KFHO"]
  static let presetPrefix = "preset-"
  static let presetStamp = "2026-10-21T00:00:00.000Z"

  /// `isPresetLayoutId(id)`.
  public static func isPresetLayoutId(_ id: String) -> Bool { id.hasPrefix(presetPrefix) }

  /// `presetLayoutId(bank)`.
  public static func presetLayoutId(_ bank: String) -> String { presetPrefix + bank }

  private static func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> JSONValue {
    .object(["x": .number(x), "y": .number(y), "width": .number(width), "height": .number(height)])
  }

  /// `presetLayout(bank, companyId)`: the built-in layout of a bank, for a company; nil for banks without one.
  public static func presetLayout(_ bank: String, companyId: String) -> JSONValue? {
    let code = WebJS.trim(bank).uppercased()
    let names = Kuwait.banks.first { $0.code == code }
    let size: (Double, Double)
    let fields: [String: JSONValue]
    let dateStyle: String
    switch code {
    case "BRGN":
      size = (178, 82)
      fields = [
        "date": box(128, 8, 44, 7), "payee": box(24, 22, 112, 7), "wordsLine1": box(30, 31, 106, 7),
        "wordsLine2": box(8, 39, 128, 7), "figures": box(138, 31, 34, 8), "crossing": box(6, 4, 42, 9),
      ]
      dateStyle = "boxes"
    case "KFHO":
      size = (175, 80)
      fields = [
        "date": box(130, 9, 38, 7), "payee": box(22, 23, 112, 7), "wordsLine1": box(28, 32, 106, 7),
        "wordsLine2": box(8, 40, 126, 7), "figures": box(136, 32, 33, 8), "crossing": box(6, 4, 42, 9),
      ]
      dateStyle = "slashes"
    default:
      return nil
    }
    return .object([
      "id": .string(presetLayoutId(code)), "bank": .string(code), "name": .string(names?.name.en ?? code),
      "nameAr": .string(names?.name.ar ?? code), "version": 1,
      "size": .object(["width": .number(size.0), "height": .number(size.1)]), "offset": .object(["x": 0, "y": 0]),
      "fields": .object(fields), "dateStyle": .string(dateStyle), "wordsLanguage": "ar",
      "figures": .object(["prefix": "", "guard": "**"]), "calibrated": false, "archived": false,
      "createdAt": .string(presetStamp), "updatedAt": .string(presetStamp), "companyId": .string(companyId),
    ])
  }

  /// `layoutFor(bank, saved, companyId)`: the layout a cheque on `bank` prints with: the company's own
  /// (the one changed last, should two devices have made one), else the built-in one.
  public static func layoutFor(_ bank: String, saved: [JSONValue], companyId: String) -> JSONValue? {
    let code = WebJS.trim(bank).uppercased()
    let own = saved.filter { !WebJS.truthy($0["archived"]) && WebJS.trim($0.dcText("bank")).uppercased() == code }
      .sorted { WebJS.less($1.dcText("updatedAt"), $0.dcText("updatedAt")) }.first
    return own ?? presetLayout(code, companyId: companyId)
  }

  /// `layoutBanks(saved)`: the built-in banks, then any other the company made a layout for.
  public static func layoutBanks(_ saved: [JSONValue]) -> [String] {
    var banks = presetBanks
    for layout in saved where !WebJS.truthy(layout["archived"]) {
      let code = WebJS.trim(layout.dcText("bank")).uppercased()
      if !banks.contains(code) { banks.append(code) }
    }
    return banks
  }

  /// `LAYOUT_FIELDS`, in the order they are shown.
  public static let layoutFields = ["date", "payee", "wordsLine1", "wordsLine2", "figures", "crossing"]

  /// `MAX_OFFSET`: how far a whole layout may be moved, in millimetres.
  public static let maxOffset = 15.0

  private static func number(_ value: JSONValue?) -> Double {
    guard case .number(let n)? = value else { return .nan }
    return n
  }

  /// `layoutProblem(layout)`: what is wrong with a layout (an English key), or nil.
  public static func layoutProblem(_ layout: JSONValue) -> String? {
    let width = number(layout["size"]?["width"])
    let height = number(layout["size"]?["height"])
    if WebJS.trim(layout.dcText("name")).isEmpty { return "Give the layout a name." }
    if !(width >= 100 && width <= 250) || !(height >= 50 && height <= 120) {
      return "A cheque leaf is between 100 and 250 mm wide and 50 and 120 mm high."
    }
    let dx = number(layout["offset"]?["x"])
    let dy = number(layout["offset"]?["y"])
    if abs(dx) > maxOffset || abs(dy) > maxOffset { return "The layout can be moved by up to 15 mm." }
    for key in layoutFields {
      guard let b = WebJS.present(layout["fields"]?[key]), WebJS.truthy(b) else {
        if key == "crossing" { continue }
        return "Every field needs a place on the leaf."
      }
      let x = number(b["x"])
      let y = number(b["y"])
      let w = number(b["width"])
      let h = number(b["height"])
      if ![x, y, w, h].allSatisfy(\.isFinite) || w <= 0 || h <= 0 || x < 0 || y < 0 || x + w > width + 0.001
        || y + h > height + 0.001
      {
        return "Every field must be inside the leaf."
      }
    }
    return nil
  }

  /// `sameMeasurements(a, b)`: the fields in the same places (names and the calibrated mark aside).
  public static func sameMeasurements(_ a: JSONValue, _ b: JSONValue) -> Bool {
    func measured(_ l: JSONValue) -> String {
      let fields: [JSONValue] = layoutFields.map { key in
        guard let b = WebJS.present(l["fields"]?[key]), WebJS.truthy(b) else { return .null }
        return .array([b["x"] ?? .null, b["y"] ?? .null, b["width"] ?? .null, b["height"] ?? .null])
      }
      return WebJS.json(
        .array([
          l["size"]?["width"] ?? .null, l["size"]?["height"] ?? .null, l["offset"]?["x"] ?? .null,
          l["offset"]?["y"] ?? .null, .array(fields), l["dateStyle"] ?? .null, l["wordsLanguage"] ?? .null,
          l["figures"]?["prefix"] ?? .null, l["figures"]?["guard"] ?? .null,
        ]))
    }
    return measured(a) == measured(b)
  }

  /// `assertLayoutsAllowed(companyId)`: layouts change only once the company prints cheques,
  /// and are kept with the company's records, which a cloud company's server must know.
  static func assertLayoutsAllowed(_ ctx: WriteContext, _ companyId: String, cloud: SwCloud?) throws {
    guard WebJS.truthy(ctx.get("companies", companyId)?["chequePrinting"]) else {
      throw WriteFailure("Cheque printing is off for this company.")
    }
    if !SwCloud.allows(cloud, "tables_v16") {
      throw WriteFailure("Saving cheque layouts needs the latest database script. Ask the owner to run it.")
    }
  }

  /// `saveChequeLayout(input)`: a company's layout of a bank. A built-in layout is saved as the company's own;
  /// its version goes up when its measurements change, and it is then no longer marked as checked on a real leaf.
  @discardableResult
  public static func saveLayout(_ ctx: WriteContext, _ input: JSONValue, cloud: SwCloud? = nil) throws -> JSONValue {
    let companyId = input.dcText("companyId")
    try assertLayoutsAllowed(ctx, companyId, cloud: cloud)
    if let problem = layoutProblem(input) { throw WriteFailure(problem) }
    let fromPreset = isPresetLayoutId(input.dcText("id"))
    let existing = fromPreset ? nil : ctx.get("chequeLayouts", input.dcText("id"))
    if let existing, existing["companyId"] != input["companyId"] { throw WriteFailure("Cheque layout not found.") }
    let base = existing ?? presetLayout(input.dcText("bank"), companyId: companyId)
    let stamp = ctx.stamp
    let moved = base.map { !sameMeasurements($0, input) } ?? false
    var layout = WebJS.spread(input)
    // Checked against a real leaf with the old measurements, not the new ones (unless the check is what this change records).
    if moved, WebJS.truthy(input["calibrated"]) { layout["calibrated"] = .bool(!WebJS.truthy(base?["calibrated"])) }
    layout["id"] = .string(fromPreset ? ctx.newId() : input.dcText("id"))
    layout["bank"] = .string(WebJS.trim(input.dcText("bank")).uppercased())
    layout["name"] = .string(WebJS.trim(input.dcText("name")))
    let nameAr = WebJS.trim(input["nameAr"]?.string ?? "")
    if nameAr.isEmpty { layout.removeValue(forKey: "nameAr") } else { layout["nameAr"] = .string(nameAr) }
    if let base {
      let version = (existing?["version"]?.double ?? base["version"]?.double ?? 0) + (moved ? 1 : 0)
      layout["version"] = .number(version)
    } else {
      layout["version"] = 1
    }
    layout["archived"] = false
    layout["createdAt"] = existing?["createdAt"] ?? .string(stamp)
    layout["updatedAt"] = .string(stamp)
    let saved = JSONValue.object(layout)
    ctx.put("chequeLayouts", saved)
    let name = layout["name"]?.string ?? ""
    ctx.logActivity(
      entity: "cheque", entityId: saved.dcId, action: existing != nil ? "updated" : "created",
      message: existing != nil
        ? ActivityMessage("Cheque layout {name} updated", vars: ["name": name])
        : ActivityMessage("Cheque layout {name} saved", vars: ["name": name]))
    return saved
  }

  /// `archiveChequeLayout(id)`: stops using the company's layout of a bank; its built-in layout prints again.
  public static func archiveLayout(_ ctx: WriteContext, id: String, cloud: SwCloud? = nil) throws {
    guard let layout = ctx.get("chequeLayouts", id) else { throw WriteFailure("Cheque layout not found.") }
    try assertLayoutsAllowed(ctx, layout.dcText("companyId"), cloud: cloud)
    ctx.put("chequeLayouts", DcJS.merge(layout, [("archived", true), ("updatedAt", .string(ctx.stamp))]))
    ctx.logActivity(
      entity: "cheque", entityId: layout.dcId, action: "archived",
      message: ActivityMessage(
        "Cheque layout {name} put away: the built-in layout prints again", vars: ["name": layout.dcText("name")]))
  }

  // MARK: Printing

  /// `loadIssued(paymentId)`.
  static func loadIssued(_ ctx: WriteContext, _ paymentId: String) throws -> JSONValue {
    guard let payment = ctx.get("payments", paymentId), let cheque = WebJS.present(payment["cheque"]),
      WebJS.truthy(cheque), payment.dcText("method") == "cheque"
    else { throw WriteFailure("Cheque not found.") }
    return payment
  }

  /// `recordChequePrintAttempt(paymentId)`: logs that the cheque went to the printer, before anyone says
  /// whether it printed: a leaf that printed but was never recorded still leaves a trace.
  public static func recordAttempt(_ ctx: WriteContext, paymentId: String) throws {
    let payment = try loadIssued(ctx, paymentId)
    ctx.logActivity(
      entity: "payment", entityId: payment.dcId, action: "cheque_print_sent",
      message: ActivityMessage(
        "Cheque {number} on payment {payment} sent to the printer", vars: PmCheques.vars(payment)),
      refs: PmCheques.refs(payment))
  }

  /// `recordChequePrinted(paymentId, { layout, text, crossed })`: the cheque printed correctly on its leaf.
  @discardableResult
  public static func recordPrinted(
    _ ctx: WriteContext, paymentId: String, layoutId: String, text: JSONValue, crossed: Bool
  ) throws -> JSONValue {
    let payment = try loadIssued(ctx, paymentId)
    guard WebJS.truthy(ctx.get("companies", payment.dcText("companyId"))?["chequePrinting"]) else {
      throw WriteFailure("Cheque printing is off for this company.")
    }
    if let refusal = printRefusal(payment) { throw WriteFailure(refusalText[refusal] ?? refusal) }
    let old = PmCheques.cheque(payment)
    var cheque = WebJS.spread(old)
    cheque["printedAt"] = .string(ctx.stamp)
    cheque["printCount"] = .number((old["printCount"]?.double ?? 0) + 1)
    cheque["printedLayoutId"] = .string(layoutId)
    // With its leaf: a change made where printing isn't known shows (printedLeafChanged).
    var printed = WebJS.spread(text)
    printed["number"] = .string(WebJS.trim(old.dcText("number")))
    printed["bank"] = .string(WebJS.trim(old.dcText("bank")).uppercased())
    if let vendor = payment.dcNonEmpty("clientId") { printed["vendorId"] = .string(vendor) }
    if !WebJS.trim(old.dcText("drawer")).isEmpty { printed["typedPayee"] = true }
    cheque["printedText"] = .object(printed)
    if crossed { cheque["crossed"] = true } else { cheque.removeValue(forKey: "crossed") }
    let next = DcJS.merge(payment, [("cheque", .object(cheque)), ("updatedAt", .string(ctx.stamp))])
    ctx.put("payments", next)
    ctx.logActivity(
      entity: "payment", entityId: payment.dcId, action: "cheque_printed",
      message: ActivityMessage(
        "Cheque {number} on payment {payment} printed",
        vars: ["number": old.dcText("number"), "payment": payment.dcText("number")]),
      refs: PmCheques.refs(payment))
    return next
  }

  /// `recordSpoiledLeaf(paymentId, { reason, nextNumber, text })`: a leaf that printed wrongly (`text` is what
  /// was just printed), or the printed one, to print the cheque again. The cheque moves to the next leaf.
  /// `spoiled` is the reason given when none is (the web's `t('Spoiled')`, in the app's language).
  @discardableResult
  public static func recordSpoiledLeaf(
    _ ctx: WriteContext, paymentId: String, reason: String, nextNumber: String, text: JSONValue? = nil,
    spoiled: String = "Spoiled"
  ) throws -> JSONValue {
    let payment = try loadIssued(ctx, paymentId)
    let refusal = printRefusal(payment)
    if !printableAfterLeaf(refusal), let refusal { throw WriteFailure(refusalText[refusal] ?? refusal) }
    let old = PmCheques.cheque(payment)
    let misprint = text.flatMap { WebJS.truthy($0) ? $0 : nil }
    // The leaf spoiled: the one printed, unless this is a misprint just now.
    let leaf =
      WebJS.truthy(old["printedAt"]) && misprint == nil
      ? PmChequeRules.printedLeafNumber(old) : WebJS.trim(old.dcText("number"))
    let number = WebJS.trim(nextNumber)
    if number.isEmpty { throw WriteFailure("Enter the number of the next leaf.") }
    // A number given to the cheque on another device after printing was never printed: it may be the next.
    let used = [leaf] + old.dcList("spoiledLeaves").map { $0.dcText("number") }
    if used.contains(where: { WebJS.trim($0) == number }) {
      throw WriteFailure("Leaf {number} is spoiled: enter the next one.", ["number": number])
    }
    let bank = WebJS.trim(old.dcText("bank")).uppercased()
    let others = ctx.all("payments") { p in
      p["companyId"] == payment["companyId"] && p.dcId != payment.dcId && p.dcText("direction") == "out"
        && WebJS.present(p["cheque"]).map { WebJS.trim($0.dcText("bank")).uppercased() == bank } == true
    }
    if let taken = others.first(where: {
      !WebJS.truthy($0["voided"]) && WebJS.trim(PmCheques.cheque($0).dcText("number")) == number
    }) {
      throw WriteFailure(
        "Cheque {number} is already recorded on payment {payment}.",
        ["number": number, "payment": taken.dcText("number")])
    }
    if others.contains(where: { p in
      PmCheques.cheque(p).dcList("spoiledLeaves").contains { WebJS.trim($0.dcText("number")) == number }
    }) {
      throw WriteFailure("Leaf {number} is spoiled: enter the next one.", ["number": number])
    }
    let printed = misprint.map { DcJS.merge(old, [("printedText", $0)]) } ?? old
    // Its leaf was recorded spoiled when the cheque changed after printing: the cheque only moves to the next leaf.
    let moveOnly = misprint == nil && !WebJS.truthy(old["printedAt"]) && PmChequeRules.onSpoiledLeaf(old)
    var cheque = WebJS.spread(
      moveOnly
        ? old : PmChequeRules.spoilPrintedLeaf(printed, old, reason: reason.isEmpty ? spoiled : reason, at: ctx.stamp))
    cheque["number"] = .string(number)
    // A misprint just now is a print too.
    if misprint != nil { cheque["printCount"] = .number((old["printCount"]?.double ?? 0) + 1) }
    // The reference was the cheque's number: it follows it.
    let reference =
      WebJS.trim(payment.dcText("reference")) == WebJS.trim(old.dcText("number"))
      ? JSONValue.string(number) : payment["reference"] ?? .null
    let next = DcJS.merge(
      payment, [("reference", reference), ("cheque", .object(cheque)), ("updatedAt", .string(ctx.stamp))])
    ctx.put("payments", next)
    if moveOnly {
      ctx.logActivity(
        entity: "payment", entityId: payment.dcId, action: "cheque_leaf_changed",
        message: ActivityMessage(
          "Payment {payment} is now on cheque leaf {next}", vars: ["payment": payment.dcText("number"), "next": number]),
        refs: PmCheques.refs(payment))
    } else {
      ctx.logActivity(
        entity: "payment", entityId: payment.dcId, action: "cheque_leaf_spoiled",
        message: ActivityMessage(
          "Cheque leaf {number} spoiled; payment {payment} is now on leaf {next}",
          vars: ["number": leaf, "payment": payment.dcText("number"), "next": number]),
        refs: PmCheques.refs(payment))
    }
    return next
  }
}
