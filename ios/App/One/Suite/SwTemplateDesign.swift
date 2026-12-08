import MahamKit
import SwiftUI
import UIKit

// Templates (src/apps/books/pages/templates.tsx), changed: the design of
// invoices, quotes or credit notes (brand colour, logo size and position,
// SKU column, item pictures, customer acceptance box) and what prints on
// every document (font, paid and void stamp, amount in words, Hijri date).
// Saved with the company as the web's page saves it.

struct SwTemplateDesignFields: View {
  @Binding var draft: JSONValue
  let type: String
  @Environment(\.palette) private var palette

  /// `LOGO_SIZES`, `LOGO_POSITIONS`, `FONT_CHOICES`.
  private static let logoSizes = [("small", "Small"), ("medium", "Medium (as designed)"), ("large", "Large")]
  private static let logoPositions = [
    ("", "Where the template puts it"), ("start", "On top, left"), ("center", "On top, centred"),
    ("end", "On top, right"),
  ]
  private static let fonts = [
    ("", "Template default"), ("inter", "Inter (modern sans)"), ("manrope", "Manrope (geometric sans)"),
    ("plexsans", "IBM Plex Sans (technical)"), ("spacegrotesk", "Space Grotesk (bold)"),
    ("lora", "Lora (classic serif)"),
  ]

  var body: some View {
    let design = SuDesign(company: draft, type: type)
    let same = design.sameAsInvoices
    let layout = design.layout ?? .object([:])
    let title = type == "quote" ? t("Quote design") : type == "credit" ? t("Credit note design") : t("Invoice design")
    SwSettingsCard(
      title,
      description: same
        ? t("Turn this off to give them a template, colour and layout of their own.")
        : type == "invoice"
          ? t(
            "Proformas, orders and delivery notes print like invoices, and so do quotes and credit notes until they have a design of their own."
          )
          : t("They have a design of their own, set below.")
    ) {
      VStack(alignment: .leading, spacing: 16) {
        Field(t("Brand colour"), hint: t("Used for headings, highlights and the total.")) {
          ColorPicker(
            selection: Binding(
              get: { Color(uiColor: SwImages.color(design.accent) ?? .systemIndigo) },
              set: { draft = SwCompany.withTypeDesign(draft, type: type, ["accentColor": .string(SwImages.hex(UIColor($0)))]) }
            ),
            supportsOpacity: false
          ) {
            Text(design.accent.uppercased())
              .font(.web(14))
              .foregroundStyle(palette.slate(700))
              .environment(\.layoutDirection, .leftToRight)
          }
          .modifier(SwColourAccessibility(hex: design.accent))
        }
        Field(t("Logo size")) {
          Select(
            selection: layoutText("logoSize", fallback: "medium"),
            options: Self.logoSizes.map { SelectOption($0.0, t($0.1)) })
        }
        Field(t("Logo position"), hint: t("Arabic documents read from the right, so left and right swap.")) {
          Select(
            selection: layoutText("logoPosition", fallback: ""),
            options: Self.logoPositions.map { SelectOption($0.0, t($0.1)) })
        }
        Switch(
          t("SKU column"), description: t("The code of each line picked from your items."),
          isOn: layoutFlag("showSku"))
        let pictures = draft["items"]?["images"]?.bool == true
        Switch(
          t("Item pictures"),
          description: pictures
            ? t("The main picture of each item that has one, beside it.")
            : t("Turn on item pictures in Settings → Items and units first."),
          isOn: layoutFlag("showItemImages")
        )
        .disabled(!pictures && layout["showItemImages"]?.bool != true)
        if type != "credit" {
          Switch(
            t("Customer acceptance box"),
            description: t("On quotes and proformas: a box for the customer to sign, stamp and date."),
            isOn: layoutFlag("showAcceptance"))
        }
      }
      .disabled(same)
    }
    SwSettingsCard(t("On every document")) {
      Field(t("Font"), hint: t("Replaces the template’s typeface for English text.")) {
        Select(
          selection: Binding(
            get: { draft["branding"]?["fontId"]?.string ?? "" },
            set: { setBranding("fontId", $0.isEmpty ? .null : .string($0)) }),
          options: Self.fonts.map { SelectOption($0.0, t($0.1)) })
      }
      Switch(
        t("Paid and void stamp"), description: t("Stamp settled, cancelled and accepted documents."),
        isOn: Binding(
          get: { draft["branding"]?["showStatusStamp"]?.bool == true },
          set: { setBranding("showStatusStamp", .bool($0)) }))
      Switch(
        t("Amount in words"), description: t("Print the total in words under the totals."),
        isOn: Binding(get: { amountInWords }, set: { setDefaults("showAmountInWords", .bool($0)) }))
      Switch(
        t("Hijri date"), description: t("Print the Hijri date next to the issue date."),
        isOn: Binding(
          get: { draft["defaults"]?["showHijriDate"]?.bool == true }, set: { setDefaults("showHijriDate", .bool($0)) }))
      let qr = draft["payment"]?["showQrCode"]?.bool == true
      Field(
        t("The QR code opens"),
        hint: (qr ? t("The QR code is on.") : t("The QR code is off, so documents print none.")) + " "
          + t("Printed on unpaid invoices and proformas, for paying by phone.")
      ) {
        Select(
          selection: Binding(
            get: { draft["defaults"]?["qrContent"]?.string ?? "payment_link" },
            set: { setDefaults("qrContent", .string($0)) }),
          options: [SelectOption("payment_link", t("The payment link"))])
      }
      .disabled(!qr)
    }
  }

  /// `showsAmountInWords(company)`: on for Kuwait and dinars unless turned off.
  private var amountInWords: Bool {
    if let own = draft["defaults"]?["showAmountInWords"]?.bool { return own }
    return draft["address"]?["country"]?.string == "KW" || draft["currency"]?.string == "KWD"
  }

  // MARK: Changing

  /// `setLayout(patch)`: the type's layout, leaving out what prints as before (`tidyLayout`).
  private func setLayout(_ key: String, _ value: JSONValue?) {
    var layout = SuDesign(company: draft, type: type).layout?.object ?? [:]
    layout[key] = value
    let tidy = layout.filter { _, value in value != .bool(false) && value != .string("medium") && value != .null }
    draft = SwCompany.withTypeDesign(draft, type: type, ["layout": .object(tidy)])
  }

  private func layoutText(_ key: String, fallback: String) -> Binding<String> {
    Binding(
      get: { SuDesign(company: draft, type: type).layout?[key]?.string ?? fallback },
      set: { setLayout(key, $0.isEmpty ? nil : .string($0)) })
  }

  private func layoutFlag(_ key: String) -> Binding<Bool> {
    Binding(
      get: { SuDesign(company: draft, type: type).layout?[key]?.bool == true },
      set: { setLayout(key, .bool($0)) })
  }

  private func setBranding(_ key: String, _ value: JSONValue) {
    var branding = draft["branding"] ?? .object([:])
    branding.set(key, value)
    draft.set("branding", branding)
  }

  private func setDefaults(_ key: String, _ value: JSONValue) {
    var defaults = draft["defaults"] ?? .object([:])
    defaults.set(key, value)
    draft.set("defaults", defaults)
  }
}

/// A template's preview PDF, kept on the phone.
struct SuTemplatePreview: Identifiable {
  let url: URL
  let key: String
  var id: String { key }
}

/// `PreviewDialog`: the design previewed with the company's details, and Use as default.
struct SuTemplatePreviewSheet: View {
  let preview: SuTemplatePreview
  let template: SuTemplate
  let type: String
  let active: Bool
  let onClose: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var busy = false

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        Text(t("Previewed with your company details and sample items."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.vertical, 12)
        PDFPreview(url: preview.url, revision: preview.key)
          .background(palette.slate(100))
        HStack(spacing: 8) {
          Spacer(minLength: 0)
          WebButton(t("Close"), variant: .outline) { onClose() }
          if canUse {
            WebButton(t("Use as default"), loading: busy) { use() }
          }
        }
        .padding(16)
      }
      .navigationTitle(t("{name} template", ["name": t(template.name)]))
      .navigationBarTitleDisplayMode(.inline)
    }
  }

  /// `canUse`: who changes designs, for a type with its own (or invoices), not the one in use.
  private var canUse: Bool {
    SwTemplates.editable(model) && !active && !SuDesign(company: model.one.company, type: type).sameAsInvoices
  }

  private func use() {
    guard let company = model.one.company else { return }
    let next = SwCompany.withTemplate(company, type: type, templateId: template.id)
    let done = SwTemplates.applied(t(template.name), type: type)
    busy = true
    Task {
      let ok = await SwSave.run(model, done: done) { ctx in SwCompany.save(ctx, next) }
      busy = false
      if ok { onClose() }
    }
  }
}
