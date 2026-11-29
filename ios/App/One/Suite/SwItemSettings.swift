import MahamKit
import SwiftUI

// Settings → Items and units (`src/pages/settings/items.tsx`): units from a
// list (the built-in ones and the company's own, archived or not), codes for
// new items (with Give codes to items without one), and item pictures.

enum SwItemChange {
  /// `withItems(company, patch)`: a setting set to nil is left out, and so are the settings when none is left.
  static func withItems(_ company: JSONValue, _ patch: [String: JSONValue?]) -> JSONValue {
    var items = company["items"]?.object ?? [:]
    for (key, value) in patch {
      if let value { items[key] = value } else { items.removeValue(forKey: key) }
    }
    var fields = company.object ?? [:]
    fields.removeValue(forKey: "items")
    if !items.isEmpty { fields["items"] = .object(items) }
    return .object(fields)
  }

  /// `tidyUnits(units, saved)`: names trimmed; a new unit left without any name is dropped.
  static func tidyUnits(_ units: [JSONValue], saved: [JSONValue]) -> [JSONValue]? {
    let known = Set(saved.map(\.rid))
    let tidy = units.map { unit -> JSONValue in
      var next = unit
      next.set("name", .string(unit.str("name").trimmingCharacters(in: .whitespacesAndNewlines)))
      next.set("nameAr", .string(unit.str("nameAr").trimmingCharacters(in: .whitespacesAndNewlines)))
      return next
    }.filter { !$0.str("name").isEmpty || !$0.str("nameAr").isEmpty || known.contains($0.rid) }
    return tidy.isEmpty ? nil : tidy
  }

  /// `onSave`: the units tidied against those saved.
  static func saving(savedUnits: [JSONValue]) -> (JSONValue) throws -> JSONValue {
    { draft in
      let units = tidyUnits(draft["items"]?["customUnits"]?.array ?? [], saved: savedUnits)
      return withItems(draft, ["customUnits": units.map { .array($0) }])
    }
  }
}

/// The section, editing a copy of the company as the others do.
struct SwItemSettings: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    let saved = model.one.company?["items"]?["customUnits"]?.array ?? []
    SwCompanyEditor(change: SwItemChange.saving(savedUnits: saved)) { SwItemFields(draft: $0) }
  }
}

private struct SwItemFields: View {
  @Binding var draft: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var giving = false
  @State private var busy = false

  var body: some View {
    let role = SuRole(model)
    // Part of the company record: staff and viewers only look at it.
    let locked = role.readOnly || role.role == .staff
    let items = draft["items"] ?? .object([:])
    let dirty = draft != (model.one.company ?? .null)
    let uncoded = model.one.records(.products).filter {
      $0.str("companyId") == draft.rid && !$0.flag("archived")
        && $0.str("sku").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }.count
    VStack(alignment: .leading, spacing: 24) {
      if locked {
        Text(t("Owners, admins and accountants set up items. You can look at it."))
          .font(.web(14))
          .foregroundStyle(palette.slate(600))
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
      }
      units(items, locked: locked)
      codes(items, locked: locked, dirty: dirty, uncoded: uncoded)
      pictures(items, locked: locked)
    }
    .webDialog(
      isPresented: $giving,
      title: tp(uncoded, "Give a code to {count} item?", "Give codes to {count} items?"),
      description: t("They get the next codes, in the order they were added. You can print their labels afterwards.")
    ) {
      EmptyView()
    } footer: {
      WebButton(t("Cancel"), variant: .outline) { giving = false }
      WebButton(t("Give codes"), loading: busy) { Task { await giveCodes() } }
    }
  }

  private func set(_ patch: [String: JSONValue?]) {
    draft = SwItemChange.withItems(draft, patch)
  }

  // MARK: Units

  @ViewBuilder
  private func units(_ items: JSONValue, locked: Bool) -> some View {
    let custom = items["customUnits"]?.array ?? []
    SwSettingsCard(
      t("Units"),
      description: t(
        "Pick units from a list with Arabic names, printed on Arabic documents. Units typed before stay as they are.")
    ) {
      Switch(
        t("Units from a list"),
        description: t(
          "Items and lines take their unit from the list: a unit picked on an English document prints in Arabic on an Arabic one."
        ),
        isOn: Binding(get: { items["units"]?.bool == true }, set: { set(["units": $0 ? .bool(true) : nil]) })
      )
      .disabled(locked)
      if items["units"]?.bool == true {
        Text(t("Built-in units")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
        FlowLayout(spacing: 8, lineSpacing: 8) {
          ForEach(Units.builtIn, id: \.id) { unit in
            HStack(spacing: 6) {
              Text(verbatim: unit.name).environment(\.layoutDirection, .leftToRight)
              Text(verbatim: "·").foregroundStyle(palette.slate(400))
              Text(verbatim: unit.nameAr).environment(\.layoutDirection, .rightToLeft)
            }
            .font(.web(14))
            .foregroundStyle(palette.slate(700))
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(palette.slate(100), in: Capsule())
          }
        }
        Text(t("Your units")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
        if custom.isEmpty {
          Text(t("Add the units you use that are not in the list, such as roll or bag."))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
        }
        ForEach(Array(custom.enumerated()), id: \.element.rid) { index, unit in
          unitRow(unit, index: index, locked: locked)
        }
        if custom.contains(where: { $0.flag("archived") }) {
          Text(t("Archived units are no longer offered; documents that have them still print them."))
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
        }
        WebButton(t("Add unit"), icon: .plus, variant: .outline, size: .sm) {
          let unit: JSONValue = ["id": .string(UUID().uuidString.lowercased()), "name": "", "nameAr": ""]
          set(["customUnits": .array(custom + [unit])])
        }
        .disabled(locked)
      }
    }
  }

  private func unitRow(_ unit: JSONValue, index: Int, locked: Bool) -> some View {
    let archived = unit.flag("archived")
    return HStack(alignment: .bottom, spacing: 12) {
      Field(t("Unit {number}", ["number": String(index + 1)])) {
        TextInput(text: unitText(unit.rid, "name"), placeholder: "roll").environment(\.layoutDirection, .leftToRight)
      }
      .disabled(locked || archived)
      Field(t("Arabic name")) {
        TextInput(text: unitText(unit.rid, "nameAr"), placeholder: "لفة").environment(\.layoutDirection, .rightToLeft)
      }
      .disabled(locked || archived)
      Button {
        Haptics.play(.tap)
        changeUnit(unit.rid) { $0.set("archived", archived ? nil : .bool(true)) }
      } label: {
        IconView(archived ? .archiveRestore : .archive, size: 16)
          .foregroundStyle(palette.slate(600))
          .frame(width: 44, height: 44)
      }
      .buttonStyle(.plain)
      .disabled(locked)
      .accessibilityLabel(
        Text(
          archived
            ? t("Restore unit {number}", ["number": String(index + 1)])
            : t("Archive unit {number}", ["number": String(index + 1)])))
    }
  }

  private func unitText(_ id: String, _ key: String) -> Binding<String> {
    Binding(
      get: { (draft["items"]?["customUnits"]?.array ?? []).first { $0.rid == id }?.str(key) ?? "" },
      set: { value in changeUnit(id) { $0.set(key, .string(value)) } })
  }

  private func changeUnit(_ id: String, _ change: (inout JSONValue) -> Void) {
    let units = (draft["items"]?["customUnits"]?.array ?? []).map { unit -> JSONValue in
      guard unit.rid == id else { return unit }
      var next = unit
      change(&next)
      return next
    }
    set(["customUnits": .array(units)])
  }

  // MARK: Codes

  @ViewBuilder
  private func codes(_ items: JSONValue, locked: Bool, dirty: Bool, uncoded: Int) -> some View {
    let rule = InventoryWrites.itemCodeRule(draft)
    Card {
      CardHeader(
        t("Item codes (SKU)"),
        description: t("Codes for items, printed on labels as a QR code that any scanner types into item search.")
      ) {
        WebButton(t("Numbering"), variant: .ghost, size: .sm) { router.push(.settings(section: "numbering")) }
      }
      CardBody {
        Switch(
          t("Give new items a code"),
          description: t(
            "A new item saved without an SKU gets the next code, such as {code}. SKUs typed by hand stay as they are.",
            ["code": Numbering.previewNumber(rule, ISODates.today())]),
          isOn: Binding(
            get: { items["autoSku"]?.bool == true },
            set: { on in
              var next = SwItemChange.withItems(draft, ["autoSku": on ? .bool(true) : nil])
              // The cloud gives codes only once the company has the rule.
              if on, draft["numbering"]?["product"].map({ $0.isNull }) ?? true {
                var numbering = next["numbering"] ?? .object([:])
                numbering.set("product", InventoryWrites.itemCodeRule(draft).raw)
                next.set("numbering", numbering)
              }
              draft = next
            })
        )
        .disabled(locked)
        if items["autoSku"]?.bool == true, !dirty, uncoded > 0 {
          HStack(spacing: 12) {
            Text(tp(uncoded, "{count} item has no code yet.", "{count} items have no code yet."))
              .font(.web(14))
              .foregroundStyle(palette.slate(700))
              .frame(maxWidth: .infinity, alignment: .leading)
            WebButton(t("Give codes to items without one"), icon: .qrCode, variant: .outline, size: .sm) {
              giving = true
            }
            .disabled(locked || !IwGate.items)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
        }
      }
    }
  }

  /// `giveCodes`: the codes taken on the server first for a company kept in the cloud (`reserveItemCodes`),
  /// given (`assignItemCodes`), then the server's counter moved past the last one (`coverItemCodes`).
  private func giveCodes() async {
    busy = true
    defer { busy = false }
    let one = model.one
    let today = ISODates.today()
    var first: ReservedCounter?
    var last: Int?
    if let request = one.peek({ ctx in InventoryWrites.itemCodesRequest(ctx) }) ?? nil {
      first = await one.reserveNumber(DcCounterRequest(kind: request.kind, date: request.date, min: request.min))
      if let taken = first {
        last = taken.counter
        let end = one.peek { ctx in InventoryWrites.itemCodesBlockEnd(ctx, first: taken) } ?? taken.counter
        if end > taken.counter {
          last = await one.reserveNumber(DcCounterRequest(kind: "product", date: today, min: end))?.counter ?? end
        }
      }
    }
    let reserved = first
    do {
      let count = try await one.write { ctx in try InventoryWrites.assignItemCodes(ctx, reserved: reserved) }
      if let reserved, let last,
        let cover = one.peek({ ctx in InventoryWrites.itemCodesCover(ctx, period: reserved.period, last: last) }) ?? nil
      {
        _ = await one.reserveNumber(DcCounterRequest(kind: cover.kind, date: cover.date, min: cover.min))
      }
      giving = false
      model.toast = Toast(kind: .success, message: tp(count, "{count} item has a code now", "{count} items have codes now"))
    } catch {
      giving = false
      DcWrite.fail(model, error)
    }
  }

  // MARK: Pictures

  private func pictures(_ items: JSONValue, locked: Bool) -> some View {
    Card {
      CardHeader(
        t("Item pictures"),
        description: t(
          "Pictures of your items, to tell them apart in lists and to show customers on quotes and invoices.")
      ) {
        WebButton(t("Templates"), variant: .ghost, size: .sm) { router.push(.templates) }
      }
      CardBody {
        Switch(
          t("Give items pictures"),
          description: t(
            "Up to five pictures per item, the first one its main picture: shown in Products & services and when picking items, and printed on documents whose design shows item pictures (Templates)."
          ),
          isOn: Binding(get: { items["images"]?.bool == true }, set: { set(["images": $0 ? .bool(true) : nil]) })
        )
        .disabled(locked)
        if items["images"]?.bool == true {
          HStack(alignment: .top, spacing: 8) {
            IconView(.imagePlus, size: 16).foregroundStyle(palette.slate(400)).padding(.top, 2)
            Text(t("Add pictures to each item in Products & services. Staff can add them too."))
              .font(.web(14))
              .foregroundStyle(palette.slate(600))
          }
        }
      }
    }
  }
}
