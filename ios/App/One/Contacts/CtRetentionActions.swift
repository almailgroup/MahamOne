import MahamKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// The retentions tab's actions (src/features/clients/retention-panel.tsx):
// a clearance certificate added or changed, with its scan; a retention
// released on one document or on all; a release undone; a certificate
// removed. Saved by the ports of src/db/retention.ts (MahamKit DcRetention).

/// What the tab is asking about.
enum CtRetentionSheet: Identifiable {
  case certificate(JSONValue?)
  case release([JSONValue])

  var id: String {
    switch self {
    case .certificate(let c): "certificate-\(c?.rid ?? "new")"
    case .release(let docs): "release-\(docs.map(\.rid).joined(separator: ","))"
    }
  }
}

/// `CertificateDialog`: the number, the dates, the scan and notes.
struct CtCertificateSheet: View {
  let clientId: String
  let certificate: JSONValue?
  let onClose: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var number = ""
  @State private var issueDate = ISODates.today()
  @State private var expiryDate = ""
  @State private var notes = ""
  @State private var file: SwFile?
  @State private var photo: PhotosPickerItem?
  @State private var importing = false
  @State private var saving = false
  @State private var loaded = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Field(t("Certificate number")) { TextInput(text: $number) }
          Field(t("Issue date")) { DateField(value: $issueDate, required: true) }
          Field(t("Expiry date"), hint: t("Leave empty if it doesn’t expire."), optional: true) {
            DateField(value: $expiryDate)
          }
          Field(t("Scan of the certificate"), hint: file?.name ?? t("PDF or photo, up to 10 MB."), optional: true) {
            FlowLayout(spacing: 8) {
              PhotosPicker(selection: $photo, matching: .images) {
                Label(t("Add a photo"), systemImage: "photo")
                  .font(.web(14, .medium))
                  .foregroundStyle(palette.slate(700))
                  .padding(.horizontal, 12)
                  .frame(height: 36)
                  .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
                  .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(300), lineWidth: 1))
              }
              WebButton(t("Add a PDF"), icon: .fileText, variant: .outline, size: .sm) { importing = true }
            }
          }
          Field(t("Notes"), optional: true) { TextInput(text: $notes) }
          HStack(spacing: 8) {
            WebButton(t("Cancel"), variant: .outline) { onClose() }
            WebButton(t("Save certificate"), loading: saving) { Task { await save() } }
          }
          .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
      }
      .navigationTitle(certificate != nil ? t("Edit clearance certificate") : t("Add clearance certificate"))
      .navigationBarTitleDisplayMode(.inline)
    }
    .onAppear {
      guard !loaded else { return }
      loaded = true
      if let certificate {
        number = certificate.str("number")
        issueDate = certificate.str("issueDate")
        expiryDate = certificate.str("expiryDate")
        notes = certificate.str("notes")
      }
    }
    .onChange(of: photo) { _, item in
      guard let item else { return }
      Task {
        let data = try? await item.loadTransferable(type: Data.self)
        photo = nil
        guard let data, let image = UIImage(data: data), let read = AppReceipts.fromImage(image) else {
          model.toast = Toast(kind: .error, message: t("Could not read the file."))
          return
        }
        file = SwFile(name: "certificate-\(ISODates.today()).jpg", type: read.type, dataUrl: read.dataUrl)
      }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
      guard case .success(let url) = result else { return }
      let open = url.startAccessingSecurityScopedResource()
      defer { if open { url.stopAccessingSecurityScopedResource() } }
      guard let data = try? Data(contentsOf: url) else {
        model.toast = Toast(kind: .error, message: t("Could not read the file."))
        return
      }
      guard data.count <= AppReceipts.maxBytes else {
        model.toast = Toast(kind: .error, message: t("Please choose a file smaller than 10 MB."))
        return
      }
      let read = AppReceipts.fromPDF(data)
      file = SwFile(name: url.lastPathComponent, type: read.type, dataUrl: read.dataUrl)
    }
  }

  private func save() async {
    saving = true
    defer { saving = false }
    let clientId = self.clientId
    let existing = certificate
    let fields: [String: JSONValue] = [
      "number": .string(number), "issueDate": .string(issueDate),
      "expiryDate": expiryDate.isEmpty ? .null : .string(expiryDate), "notes": .string(notes),
    ]
    let scan = file
    do {
      try await model.one.write { ctx in
        var input = existing ?? DcRetention.newCertificate(ctx)
        for (key, value) in fields { input.set(key, value) }
        try DcRetention.saveCertificate(ctx, clientId: clientId, input, file: scan)
      }
      model.toast = Toast(
        kind: .success,
        message: t(
          "Clearance certificate {number} saved", ["number": number.trimmingCharacters(in: .whitespacesAndNewlines)]))
      onClose()
    } catch {
      DcWrite.fail(model, error)
    }
  }
}

/// `ReleaseDialog`: one document's retention (all of it or part), or every one held, on a date,
/// because of a clearance certificate or the handover.
struct CtReleaseSheet: View {
  let client: JSONValue
  let docs: [JSONValue]
  let onClose: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var date = ISODates.today()
  @State private var amount = 0.0
  @State private var basis = "certificate"
  @State private var reference = ""
  @State private var saving = false
  @State private var loaded = false

  private var single: JSONValue? { docs.count == 1 ? docs[0] : nil }
  private var currency: String {
    docs.first?.text("currency") ?? client.text("currency") ?? model.one.format.currency
  }

  /// `validCertificate(client, today)`: of those valid today, the one that
  /// lasts longest (one without an expiry first).
  private var certificate: JSONValue? {
    DcRules.validCertificate(client, ISODates.today())
  }

  var body: some View {
    let format = model.one.format
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Field(t("Release date")) { DateField(value: $date, required: true) }
          if let single {
            Field(
              t("Amount"),
              hint: t("Held: {amount}", ["amount": format.money(CtContacts.heldRetention(single), currency)])
            ) {
              SwNumberField(value: $amount, blankZero: false)
            }
          } else {
            VStack(alignment: .leading, spacing: 4) {
              Text(t("Amount")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
              Text(format.money(total, currency))
                .font(.web(16, .semibold, tabular: true))
                .foregroundStyle(palette.slate(900))
            }
          }
          Field(t("Released because of")) {
            Segmented(
              selection: $basis,
              options: [
                SegmentOption("certificate", t("Clearance certificate")), SegmentOption("handover", t("Handover")),
              ])
          }
          Field(
            basis == "certificate" ? t("Certificate number") : t("Handover note"),
            hint: basis == "certificate"
              ? (certificate.map { c in
                t("Valid until {date}", ["date": c.text("expiryDate").map { format.date($0) } ?? "—"])
              }
                ?? t("No valid certificate is on file. Add it under Clearance certificates."))
              : t("For example the handover certificate or the date work was accepted."),
            optional: basis != "certificate"
          ) {
            TextInput(text: $reference)
          }
          HStack(spacing: 8) {
            WebButton(t("Cancel"), variant: .outline) { onClose() }
            WebButton(t("Release"), loading: saving) { Task { await release() } }
          }
          .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
      }
      .navigationTitle(
        single.map { t("Release retention on {number}", ["number": $0.str("number")]) } ?? t("Release all retentions"))
      .navigationBarTitleDisplayMode(.inline)
    }
    .onAppear {
      guard !loaded else { return }
      loaded = true
      let kind = single?.text("retentionKind") ?? client.text("retentionKind") ?? "tax"
      basis = kind == "contract" ? "handover" : "certificate"
      reference = kind == "contract" ? "" : (certificate?.str("number") ?? "")
      amount = single.map { CtContacts.heldRetention($0) } ?? 0
    }
  }

  private var total: Double {
    Money.toNumber(docs.reduce(Decimal(0)) { $0 + Money.dec(CtContacts.heldRetention($1)) })
  }

  private func release() async {
    saving = true
    defer { saving = false }
    let ids = docs.map(\.rid)
    let one = single
    let given = (date: date, amount: amount, basis: basis, reference: reference)
    let words = Localization.translator
    do {
      // One document at a time, as the website: those before a refusal stay released.
      for id in ids {
        try await model.one.write { ctx in
          let doc = ctx.get("documents", id) ?? .null
          let places = Money.precision(doc.text("currency") ?? "KWD")
          let value = one != nil ? Money.toNumber(Money.round(given.amount, places)) : DcRetention.held(doc)
          try DcRetention.release(
            ctx, documentId: id, date: given.date, amount: value, basis: given.basis, reference: given.reference,
            tr: words)
        }
      }
      model.toast = Toast(
        kind: .success,
        message: one.map { t("Retention released on {number}", ["number": $0.str("number")]) }
          ?? tp(ids.count, "{count} retention released", "{count} retentions released"))
      onClose()
    } catch {
      DcWrite.fail(model, error)
    }
  }
}
