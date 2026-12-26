import MahamKit
import MessageUI
import SwiftUI
import UIKit

// Sending a document (`send-dialog.tsx`): by email, from the company's email
// template, with the PDF attached in Mail (the web can only download it to
// attach by hand); on WhatsApp, the web's message in English, Arabic or both;
// or the PDF to any app. A draft numbered when it is issued is issued first;
// "Mark as sent" marks a draft as sent once it went out, and the log notes it.

/// What the send sheets are doing.
@MainActor
@Observable
final class DcSendState {
  enum Mode: Equatable {
    case email(reminder: Bool)
    case whatsapp
  }

  var mode: Mode?
  var loading = false
  var busy: String?
  var markAsSent = false
  // Email
  var to = ""
  var subject = ""
  var body = ""
  // WhatsApp
  var phone = ""
  var language = "both"
  var text = ""
  var messages: [String: String] = [:]
}

/// A document to open with its message ready (the assistant's "Send reminder"): its page takes it
/// once, also when it is on screen already.
@MainActor
@Observable
final class DcSendRequest {
  static let shared = DcSendRequest()

  private struct Wanted {
    let id: String
    let mode: DcSendState.Mode
    let ticket = UUID()
    let at = Date()
  }

  private var wanted: Wanted?

  func ask(_ id: String, _ mode: DcSendState.Mode) { wanted = Wanted(id: id, mode: mode) }

  /// What a document's page watches: changes each time its message is asked for.
  func ticket(_ id: String) -> UUID? { wanted?.id == id ? wanted?.ticket : nil }

  func take(_ ticket: UUID) -> DcSendState.Mode? {
    guard let asked = wanted, asked.ticket == ticket else { return nil }
    wanted = nil
    return Date().timeIntervalSince(asked.at) < 60 ? asked.mode : nil
  }
}

/// The types sent by email (`EMAILED`) and on WhatsApp.
enum DcSend {
  static let emailed: [DocType] = [.invoice, .quote, .credit]
  static let whatsapp: [DocType] = [.invoice, .quote]

  /// `whatsappNumber(phone)`: country code and digits, or nil.
  static func whatsappNumber(_ phone: String) -> String? {
    guard !phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    if let kuwaiti = Kuwait.normalizeKuwaitPhone(phone) {
      return String(kuwaiti.unicodeScalars.filter { $0.value >= 48 && $0.value <= 57 }.map(Character.init))
    }
    let compact = phone.filter { !($0.isWhitespace || "().-".contains($0)) }
    var digits = Substring(compact)
    if digits.hasPrefix("+") {
      digits = digits.dropFirst()
    } else if digits.hasPrefix("00") {
      digits = digits.dropFirst(2)
    } else {
      return nil
    }
    let ascii = digits.allSatisfy { $0.isASCII && $0.isNumber }
    return ascii && (8...15).contains(digits.count) ? String(digits) : nil
  }

  /// `whatsappUrl(phone, text)`.
  static func whatsappURL(_ phone: String, _ text: String) -> URL? {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-_.!~*'()")
    let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    return URL(string: "https://wa.me/\(whatsappNumber(phone) ?? "")?text=\(encoded)")
  }

  /// The recipients typed (`to.split(/[,;\s]+/)`).
  static func recipients(_ to: String) -> [String] {
    to.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init).filter { !$0.isEmpty }
  }

  static func isValidEmail(_ value: String) -> Bool {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
  }
}

/// Send, Send reminder and WhatsApp on a document's page.
struct DcSendButtons: View {
  let type: DocType
  let doc: JSONValue
  let state: DcSendState
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let status = DocRules.displayStatus(doc)
    if DcSend.emailed.contains(type) {
      // A draft's main step is Send; once out of drafts the web's menu says "Send by email".
      WebButton(
        doc.str("status") == "draft" ? t("Send") : t("Send by email"), icon: .send, variant: .outline, size: .sm,
        loading: state.loading
      ) {
        open(.email(reminder: false))
      }
    }
    if type == .invoice && (status == "overdue" || doc.str("status") == "partial" || doc.str("status") == "sent") {
      WebButton(t("Send reminder"), icon: .bellRing, variant: .outline, size: .sm) {
        open(.email(reminder: true))
      }
    }
    if DcSend.whatsapp.contains(type) {
      WebButton(t("WhatsApp"), icon: .messageCircle, variant: .outline, size: .sm) { open(.whatsapp) }
    }
  }

  private func open(_ mode: DcSendState.Mode) {
    DcSend.open(mode, type: type, doc: doc, state: state, model: model, router: router)
  }
}

extension DcSend {
  /// `issueFirst`: a draft numbered on issue is issued before it goes out; then the sheet.
  @MainActor
  static func open(
    _ mode: DcSendState.Mode, type: DocType, doc: JSONValue, state: DcSendState, model: AppModel, router: ShellRouter
  ) {
    guard !state.loading else { return }
    state.loading = true
    Task { @MainActor in
      defer { state.loading = false }
      do {
        var current = doc
        // Never sent without its number: someone who may only view is refused here, as on the web.
        if mode != .email(reminder: true), DcRules.waitsForNumber(company: model.one.company, doc) {
          try await DcActionRunner(model: model, router: router, state: DcActionState(), type: type, doc: doc).markSent()
          current = model.one.record(.documents, doc.rid) ?? doc
        }
        let client = current.text("clientId").flatMap { model.one.record(.clients, $0) }
        let kind = mode == .email(reminder: true) ? "reminder" : "document"
        let texts = try await PDFRenderer.shared.sendTexts(
          current, company: model.one.company ?? .null, client: client, kind: kind)
        state.to = texts.to
        state.subject = texts.subject
        state.body = texts.body
        state.phone = texts.phone
        state.messages = texts.whatsapp
        state.language = "both"
        state.text = texts.whatsapp["both"] ?? ""
        state.markAsSent = current.str("status") == "draft" && DcWrite.edits(model)
        state.mode = mode
      } catch {
        DcWrite.fail(model, error)
      }
    }
  }
}

/// The email and WhatsApp sheets.
struct DcSendSheets: ViewModifier {
  let type: DocType
  let doc: JSONValue?
  let state: DcSendState
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  func body(content: Content) -> some View {
    content
      .webDialog(isPresented: emailShown, title: emailTitle, description: emailDescription) {
        emailFields
      } footer: {
        WebButton(t("Copy text"), icon: .copy, variant: .ghost) {
          UIPasteboard.general.string = "\(state.subject)\n\n\(state.body)"
          model.toast = Toast(kind: .success, message: t("Email text copied"))
        }
        WebButton(t("Cancel"), variant: .outline) { state.mode = nil }
        WebButton(t("Share PDF…"), icon: .share2, variant: .outline, loading: state.busy == "share") { share() }
        // Off while an address isn't one, as the web's.
        WebButton(t("Email with PDF"), icon: .mail, loading: state.busy == "mail") { email() }
          .disabled(invalidText != nil)
      }
      .webDialog(
        isPresented: whatsappShown, title: t("Share {number} on WhatsApp", ["number": doc?.str("number") ?? ""]),
        description: t("Opens WhatsApp with the message ready to send.")
      ) {
        whatsappFields
      } footer: {
        WebButton(t("Copy text"), icon: .copy, variant: .ghost) {
          UIPasteboard.general.string = state.text
          model.toast = Toast(kind: .success, message: t("Message copied"))
        }
        WebButton(t("Cancel"), variant: .outline) { state.mode = nil }
        WebButton(t("Share PDF…"), icon: .share2, variant: .outline, loading: state.busy == "share") { share() }
        WebButton(t("Open WhatsApp"), icon: .messageCircle) { openWhatsApp() }
      }
  }

  // MARK: Email

  private var reminder: Bool { state.mode == .email(reminder: true) }

  private var emailShown: Binding<Bool> {
    Binding(
      get: { if case .email = state.mode { return true } else { return false } },
      set: { if !$0 { state.mode = nil } })
  }

  private var emailTitle: String {
    reminder ? t("Send a payment reminder") : t("Send {number}", ["number": doc?.str("number") ?? ""])
  }

  /// The web says its PDF is downloaded to attach by hand; here Mail attaches it, reminders too.
  private var emailDescription: String { t("The PDF is attached to the email.") }

  private var invalid: [String] { DcSend.recipients(state.to).filter { !DcSend.isValidEmail($0) } }

  /// "Check: {emails}", every address that isn't one.
  private var invalidText: String? {
    invalid.isEmpty ? nil : t("Check: {emails}", ["emails": invalid.joined(separator: ", ")])
  }

  @ViewBuilder private var emailFields: some View {
    @Bindable var state = state
    Field(t("To"), hint: t("Separate several addresses with commas."), error: invalidText) {
      TextInput(text: $state.to, placeholder: "client@example.com", keyboard: .emailAddress, contentType: .emailAddress)
        .environment(\.layoutDirection, .leftToRight)
    }
    // The contact's other people with an email, added with a tap.
    let people = (doc?.text("clientId").flatMap { model.one.record(.clients, $0) }?["contacts"]?.array ?? [])
      .filter { !($0.text("email") ?? "").isEmpty }
    if people.count > 1 {
      FlowLayout(spacing: 8, lineSpacing: 8) {
        ForEach(Array(people.enumerated()), id: \.offset) { _, person in
          let address = person.str("email")
          Button {
            Haptics.play(.tap)
            if !state.to.contains(address) {
              state.to = [state.to, address].filter { !$0.isEmpty }.joined(separator: ", ")
            }
          } label: {
            Text("+ \(person.text("name") ?? address)")
              .font(.web(12))
              .foregroundStyle(palette.slate(700))
              .padding(.horizontal, 10)
              .padding(.vertical, 4)
              .background(palette.slate(100), in: Capsule())
              .frame(minHeight: 44)
          }
          .buttonStyle(.plain)
        }
      }
    }
    Field(t("Subject")) { TextInput(text: $state.subject) }
    Field(t("Message")) { DcTextArea(text: $state.body, lines: 8) }
    markSentSwitch
  }

  @ViewBuilder private var markSentSwitch: some View {
    @Bindable var state = state
    if doc?.str("status") == "draft" && DcWrite.edits(model) {
      Switch(
        t("Mark as sent"),
        description: state.markAsSent
          ? t("Moves the document out of drafts.")
          : t("The PDF stays a draft: a DRAFT watermark, without the signature and stamp."),
        isOn: $state.markAsSent)
    }
  }

  private func email() {
    guard let doc, state.busy == nil else { return }
    if let invalidText {
      model.toast = Toast(kind: .error, message: invalidText)
      return
    }
    let recipients = DcSend.recipients(state.to)
    withPdf("mail") { url in
      guard MFMailComposeViewController.canSendMail() else {
        // No Mail account on this iPhone: the share sheet has every other way.
        Presenter.share(url, text: state.body, subject: state.subject) { done in
          if done { note(via: t("share"), recipients: recipients, doc: doc) }
        }
        return
      }
      Presenter.mail(to: recipients, subject: state.subject, body: state.body, attachment: url) { sent in
        if sent { note(via: t("email app"), recipients: recipients, doc: doc) }
      }
    }
  }

  // MARK: WhatsApp

  private var whatsappShown: Binding<Bool> {
    Binding(get: { state.mode == .whatsapp }, set: { if !$0 { state.mode = nil } })
  }

  @ViewBuilder private var whatsappFields: some View {
    @Bindable var state = state
    Field(t("Mobile number"), hint: phoneHint) {
      TextInput(text: $state.phone, placeholder: "+965 5XXX XXXX", keyboard: .phonePad, contentType: .telephoneNumber)
        .environment(\.layoutDirection, .leftToRight)
    }
    Field(t("Language of the message")) {
      // Each language named in itself, as on the web.
      Segmented(
        selection: languageBinding,
        options: [
          SegmentOption("both", t("English and Arabic")), SegmentOption("en", "English"),
          SegmentOption("ar", "العربية"),
        ])
    }
    if let expired = expiredLinkText {
      CtNote(.warning, lines: [expired])
    }
    Field(t("Message")) { DcTextArea(text: $state.text, lines: 8) }
    markSentSwitch
  }

  /// Who the chat opens with: the Kuwaiti number as written there, else "+" and the digits.
  private var phoneHint: String {
    guard let number = DcSend.whatsappNumber(state.phone) else {
      return t("No number: WhatsApp asks who to send it to.")
    }
    return t("Opens a chat with {number}.", ["number": Kuwait.normalizeKuwaitPhone(state.phone) ?? "+\(number)"])
  }

  /// `isLinkExpired(doc.paymentLink, today())`: the invoice's own payment
  /// link is past its day, so the message carries the company's link
  /// instead (`documentPaymentLink`), or none.
  private var expiredLinkText: String? {
    guard let doc else { return nil }
    let today = ISODates.today()
    let link = doc["paymentLink"]
    guard DcPaymentLinks.isExpired(link, today: today) else { return nil }
    let date = model.one.format.date(link?["expiresAt"]?.string)
    return DcPaymentLinks.documentLink(doc, company: model.one.company, today: today).isEmpty
      ? t("The payment link expired on {date}, so it is left out.", ["date": date])
      : t("The payment link expired on {date}; the company link is sent instead.", ["date": date])
  }

  private var languageBinding: Binding<String> {
    Binding(
      get: { state.language },
      set: { language in
        state.language = language
        state.text = state.messages[language] ?? state.text
      })
  }

  /// `openWhatsApp`: the message carries no PDF, so nothing signed leaves before the change.
  private func openWhatsApp() {
    guard let doc, let url = DcSend.whatsappURL(state.phone, state.text) else { return }
    UIApplication.shared.open(url)
    note(via: "WhatsApp", recipients: [], doc: doc, shared: true)
  }

  // MARK: Sharing the PDF

  private func share() {
    guard let doc, state.busy == nil else { return }
    let text = state.mode == .whatsapp ? state.text : state.body
    let whatsapp = state.mode == .whatsapp
    let recipients = whatsapp ? [] : DcSend.recipients(state.to)
    // The email's subject goes with it (`navigator.share({ title: subject })`); WhatsApp's message has none.
    let subject = whatsapp ? "" : state.subject
    withPdf("share") { url in
      Presenter.share(url, text: text, subject: subject) { done in
        if done { note(via: t("share"), recipients: recipients, doc: doc, shared: whatsapp) }
      }
    }
  }

  /// The PDF to send: a draft's copy as sent when it is marked as sent too
  /// (`getPdf(markAsSent)`), after checking it can be (`readyToMark`).
  private func withPdf(_ key: String, _ then: @escaping @MainActor (URL) -> Void) {
    guard let doc else { return }
    state.busy = key
    let model = self.model
    let state = self.state
    let type = self.type
    Task { @MainActor in
      defer { state.busy = nil }
      do {
        if state.markAsSent && doc.str("status") == "draft" { try checkMarkSent(doc) }
        then(try await DcPdf.make(model, type: type, doc: doc, issued: state.markAsSent))
      } catch {
        DcWrite.fail(model, error)
      }
    }
  }

  /// `checkMarkSent`: marking it as sent is tried on a copy of the company, so
  /// its signed copy never leaves while it must stay a draft.
  private func checkMarkSent(_ doc: JSONValue) throws {
    guard let companyId = model.one.companyId else { return }
    let one = model.one
    var tables: [String: [String: JSONValue]] = [:]
    for kind in RecordKind.allCases {
      var byId: [String: JSONValue] = [:]
      for record in one.records(kind) { byId[record.rid] = record }
      tables[kind.rawValue] = byId
    }
    let context = WriteContext(
      companyId: companyId, userId: nil, role: one.writeLink?.role ?? .viewer, records: { tables[$0] ?? [:] })
    try DcDocuments.markSent(context, id: doc.rid, link: one.writeLink)
  }

  /// `noteSent`: once it went out, marks it as sent and notes it in the log.
  private func note(via: String, recipients: [String], doc: JSONValue, shared: Bool = false) {
    let model = self.model
    let router = self.router
    let type = self.type
    let marking = state.markAsSent && doc.str("status") == "draft"
    let reminder = self.reminder
    state.mode = nil
    Haptics.play(.send)
    // The assistant doesn't ask for this client's reminder again for a few days.
    if reminder { AssistantLater.shared.reminded(doc.str("clientId")) }
    // A quote that went out again is not asked for again for a week.
    if type == .quote { AssistantLater.shared.followedUp(doc.rid) }
    Task { @MainActor in
      if marking {
        do {
          try await DcActionRunner(model: model, router: router, state: DcActionState(), type: type, doc: doc).markSent()
        } catch {
          model.toast = Toast(
            kind: .error,
            message: t(
              "{number} went out, but could not be marked as sent: {reason}",
              ["number": doc.str("number"), "reason": DcWrite.message(error)]))
          return
        }
      }
      // Viewers can't write to the log; what was sent went out all the same.
      guard DcWrite.edits(model) else { return }
      let vars = ["number": doc.str("number"), "recipients": recipients.joined(separator: ", "), "via": via]
      let message: ActivityMessage
      let action: String
      if shared {
        action = "shared"
        message = ActivityMessage("{number} shared on {via}", vars: ["number": doc.str("number"), "via": via])
      } else if reminder {
        action = "reminded"
        message = ActivityMessage(
          recipients.isEmpty ? "Reminder for {number} sent ({via})" : "Reminder for {number} sent to {recipients} ({via})",
          vars: vars)
      } else {
        action = "emailed"
        message = ActivityMessage(
          recipients.isEmpty ? "{number} sent ({via})" : "{number} sent to {recipients} ({via})", vars: vars)
      }
      let clientId = doc.text("clientId").flatMap { $0.isEmpty ? nil : $0 }
      try? await model.one.write { ctx in
        ctx.logActivity(
          entity: type.rawValue, entityId: doc.rid, action: action, message: message,
          refs: ActivityRefs(clientId: clientId, documentId: doc.rid))
      }
    }
  }
}

/// Mail and the share sheet, over whatever is on screen.
@MainActor
enum Presenter {
  private static var mailDelegate: MailDelegate?
  private static var top: UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    guard let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first,
      var top = window.rootViewController
    else { return nil }
    while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
    return top
  }

  /// Mail with the PDF attached; `done(true)` when it was sent.
  static func mail(
    to: [String], subject: String, body: String, attachment: URL?, done: @escaping @MainActor (Bool) -> Void
  ) {
    let controller = MFMailComposeViewController()
    controller.setToRecipients(to)
    controller.setSubject(subject)
    controller.setMessageBody(body, isHTML: false)
    if let attachment, let data = try? Data(contentsOf: attachment) {
      controller.addAttachmentData(data, mimeType: "application/pdf", fileName: attachment.lastPathComponent)
    }
    let delegate = MailDelegate(done: done)
    mailDelegate = delegate
    controller.mailComposeDelegate = delegate
    top?.present(controller, animated: true)
  }

  /// The share sheet with the file (and the message, and an email's subject as
  /// `navigator.share({ title })` gives it); `done(true)` when it went somewhere.
  static func share(_ url: URL, text: String, subject: String = "", done: @escaping @MainActor (Bool) -> Void) {
    var items: [Any] = [url]
    if !text.isEmpty && !subject.isEmpty {
      items.append(SubjectText(text: text, subject: subject))
    } else if !text.isEmpty {
      items.append(text)
    }
    let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
    // UIKit calls it on the main thread.
    controller.completionWithItemsHandler = { _, completed, _, _ in
      MainActor.assumeIsolated { done(completed) }
    }
    if let popover = controller.popoverPresentationController, let view = top?.view {
      popover.sourceView = view
      popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
    }
    top?.present(controller, animated: true)
  }

  @MainActor
  private final class MailDelegate: NSObject, @preconcurrency MFMailComposeViewControllerDelegate {
    let done: @MainActor (Bool) -> Void
    init(done: @escaping @MainActor (Bool) -> Void) {
      self.done = done
      super.init()
    }
    func mailComposeController(
      _ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?
    ) {
      controller.dismiss(animated: true)
      done(result == .sent)
    }
  }
}

/// A shared message with the subject Mail and other email apps put on it.
/// Only constants: the share sheet may ask from any thread.
private final class SubjectText: NSObject, UIActivityItemSource {
  let text: String
  let subject: String

  init(text: String, subject: String) {
    self.text = text
    self.subject = subject
    super.init()
  }

  nonisolated func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
    text
  }

  nonisolated func activityViewController(
    _ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?
  ) -> Any? { text }

  nonisolated func activityViewController(
    _ activityViewController: UIActivityViewController, subjectForActivityType activityType: UIActivity.ActivityType?
  ) -> String { subject }
}
