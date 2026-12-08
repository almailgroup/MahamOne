import MahamKit
import SwiftUI

// Settings → Email alerts (src/pages/settings/alerts.tsx and
// change-alerts.tsx): the signed-in person's own morning email for this
// company (what it covers, which kinds of paper, sent now), and for the
// owner and approvers the team's changes by email. Kept in the cloud per
// person (MahamKit CloudAlerts).

struct SwAlertSettings: View {
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let role = SuRole(model)
    let cloud = model.one.cloud
    let documentAlerts = cloud?.has("document_alerts") == true
    let morning = Roles.getsEmailAlerts(role.role, documentAlerts: documentAlerts)
    // The changes of the team: the owner and approvers, once the server has the feed.
    let changes = cloud?.has("change_feed") == true && Roles.getsChangeFeed(role.role, role.allowed)
    VStack(alignment: .leading, spacing: 32) {
      if !morning && !changes {
        SwSettingsCard(t("Email alerts")) {
          VStack(spacing: 6) {
            IconView(.bellRing, size: 28).foregroundStyle(palette.slate(400))
            Text(t("For owners and admins")).font(.web(16, .semibold)).foregroundStyle(palette.slate(900))
            Text(t("Only the owner and admins of a company can get its email alerts."))
              .font(.web(14))
              .foregroundStyle(palette.slate(500))
              .multilineTextAlignment(.center)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 16)
        }
      }
      if morning {
        // The emails leave Maham Books out for whoever the owner gave no access to it.
        SwMorningAlerts(books: !documentAlerts || role.role == .owner || model.one.myLimits["books"] != "none")
      }
      if changes { SwChangeAlerts() }
    }
  }

  /// Where the button in the emails leads (`appAddress()`): the web app.
  static let appAddress = InviteLinks.base

  /// `alertEmailMessage(error)`.
  static func message(_ error: Error) -> String {
    guard let failure = error as? AlertEmailError else { return SwTeamWords.message(error) }
    switch failure.code {
    case "offline": return t("No connection. Try again when you are online.")
    case "auth": return t("Your session has ended. Sign in again.")
    case "permission": return t("Only the owner, admins and accountants can get email alerts.")
    case "not_enabled": return t("Turn email alerts on and save first.")
    case "too_soon": return t("Wait a minute before sending another email.")
    case "no_company": return t("This company is not in the cloud yet.")
    case "not_configured":
      return t(
        "The email sender is not set up yet: add RESEND_API_KEY and ALERTS_FROM to the secrets of the email-alerts function in Supabase."
      )
    case "not_ready": return t("The email alerts script has not been run in Supabase yet.")
    case "not_deployed": return t("The email-alerts function is not in Supabase yet.")
    case "send_failed":
      return t("The email service did not send it: {detail}", ["detail": failure.detail.isEmpty ? "—" : failure.detail])
    default: return t("The email could not be sent.")
    }
  }
}

/// The last email, or why it wasn't sent; and the sender not set up.
private struct SwAlertStatus: View {
  let enabled: Bool
  let functionReady: Bool
  let lastError: String
  let lastErrorAt: String?
  let lastSentAt: String?
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    if !functionReady {
      Text(
        t(
          "The email sender is not set up in Supabase yet, so no email goes out. The guide docs/email-alerts.md shows how."
        )
      )
      .font(.web(14))
      .foregroundStyle(palette[.amber(800)])
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette[.amber(50)], in: RoundedRectangle(cornerRadius: 8))
    }
    if enabled && !lastError.isEmpty {
      Text(
        t(
          "The last email could not be sent ({date}): {problem}",
          ["date": format.dateTime(lastErrorAt), "problem": lastError])
      )
      .font(.web(14))
      .foregroundStyle(palette[.red(800)])
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette[.red(50)], in: RoundedRectangle(cornerRadius: 8))
    } else if let lastSentAt {
      Text(t("Last email: {date}", ["date": format.dateTime(lastSentAt)]))
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
    }
  }
}

// MARK: The morning email

private struct SwMorningAlerts: View {
  /// The person may open Maham Books: its invoices, bills and cheques are offered.
  let books: Bool
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var saved: EmailAlertSettings?
  @State private var loaded = false
  /// The kinds of paper as saved: nil when the server can't keep them yet.
  @State private var scope: [String]?
  @State private var enabled = false
  @State private var topics: [String] = EmailAlertSettings.topics
  @State private var kinds: [String] = EmailAlertSettings.documentKinds
  @State private var error = ""
  @State private var saving = false
  @State private var sending = false
  @State private var version = 0

  private static let labels: [String: (label: String, description: String)] = [
    "documents": (
      "Papers and licences",
      "Civil IDs, residencies, passports, contracts and company licences, at your reminder days and when they expire."
    ),
    "deadlines": ("Deadlines", "PIFSS payments, filings and the other dates of the compliance calendar."),
    "cheques": (
      "Cheques", "Cheques to deposit this week or not deposited yet, and cheques you wrote that fall due."
    ),
    "bills": ("Bills to pay", "Bills due this week or late."),
    "invoices": ("Overdue invoices", "Invoices your customers have not paid by their due date."),
  ]

  private static let kindLabels: [String: String] = [
    "company": "Company papers and licences", "vehicle": "Vehicles’ papers", "staff": "Employees’ papers",
    "client": "Customers’ papers",
  ]

  private var topicsShown: [String] {
    EmailAlertSettings.topics.filter { books || !EmailAlertSettings.booksTopics.contains($0) }
  }

  private var name: String { model.one.company.map { localName($0) } ?? "" }

  var body: some View {
    Group {
      if !loaded {
        SwSettingsCard(t("Email alerts")) {
          ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
        }
      } else if let saved {
        form(saved)
      } else {
        SwSettingsCard(t("Email alerts")) {
          VStack(spacing: 8) {
            Text(error.isEmpty ? t("Not set up in the cloud yet") : t("Email alerts could not be loaded"))
              .font(.web(16, .semibold))
              .foregroundStyle(palette.slate(900))
            Text(
              error.isEmpty
                ? t(
                  "The owner of the cloud runs the email alerts script in Supabase first (see the guide, docs/email-alerts.md)."
                ) : error
            )
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
            .multilineTextAlignment(.center)
            WebButton(t("Try again"), variant: .outline) { version += 1 }
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 12)
        }
      }
    }
    .task(id: version) { await load() }
  }

  private func load() async {
    guard let api = model.one.teamAPI, let company = model.one.companyId else { return }
    do {
      let settings = try await api.emailAlerts(company: company)
      // An older server keeps no kinds of paper: the page stays as it was.
      let chosen = try? await api.emailAlertScope(company: company)
      saved = settings
      if case .kinds(let list) = chosen { scope = list } else { scope = nil }
      if let settings {
        enabled = settings.enabled
        topics = settings.topics
        kinds = scope ?? EmailAlertSettings.documentKinds
      }
      error = ""
    } catch {
      self.error = SwTeamWords.message(error)
    }
    loaded = true
  }

  private func dirty(_ saved: EmailAlertSettings) -> Bool {
    enabled != saved.enabled || Set(topics) != Set(saved.topics)
      || Set(kinds) != Set(scope ?? EmailAlertSettings.documentKinds)
  }

  @ViewBuilder
  private func form(_ saved: EmailAlertSettings) -> some View {
    let changed = dirty(saved)
    SwSettingsCard(
      t("Email alerts"),
      description: t(
        "Every morning at 8:00 (Kuwait time) when something in {company} needs attention, and every Sunday a summary of everything still open.",
        ["company": name])
    ) {
      if saved.enabled && !changed {
        WebButton(t("Send me the email now"), icon: .send, variant: .outline, loading: sending) {
          Task { await sendNow(first: false, functionReady: saved.functionReady) }
        }
      }
      Switch(
        t("Email me alerts for {company}", ["company": name]),
        description: t("Sent to {email}, the address of your account.", ["email": model.session?.user.email ?? ""]),
        isOn: $enabled)
      VStack(alignment: .leading, spacing: 12) {
        Text(t("What to include")).font(.web(14, .medium)).foregroundStyle(palette.slate(800))
        ForEach(topicsShown, id: \.self) { topic in
          IwCheckRow(
            label: t(Self.labels[topic]?.label ?? topic), description: Self.labels[topic].map { t($0.description) },
            checked: topics.contains(topic)
          ) { toggleTopic(topic) }
          if topic == "documents" && scope != nil {
            VStack(alignment: .leading, spacing: 8) {
              ForEach(EmailAlertSettings.documentKinds, id: \.self) { kind in
                IwCheckRow(label: t(Self.kindLabels[kind] ?? kind), checked: kinds.contains(kind)) { toggleKind(kind) }
              }
            }
            .padding(.leading, 28)
            .disabled(!topics.contains("documents"))
          }
        }
        if !books {
          Text(t("Invoices, bills and cheques are left out: the owner has given you no access to Maham Books."))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
        }
      }
      .disabled(!enabled)
      .opacity(enabled ? 1 : 0.6)
      SwAlertStatus(
        enabled: saved.enabled, functionReady: saved.functionReady, lastError: saved.lastError,
        lastErrorAt: saved.lastErrorAt, lastSentAt: saved.lastSentAt)
      if enabled {
        Text(
          tp(
            topics.filter(topicsShown.contains).count,
            "The email covers {count} kind of alert. Nothing is sent on days without anything new, except Sundays.",
            "The email covers {count} kinds of alert. Nothing is sent on days without anything new, except Sundays.")
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
      }
      if changed {
        HStack(spacing: 8) {
          Spacer(minLength: 0)
          WebButton(t("Reset"), variant: .outline) {
            enabled = saved.enabled
            topics = saved.topics
            kinds = scope ?? EmailAlertSettings.documentKinds
          }
          WebButton(t("Save"), loading: saving) { Task { await save(saved) } }
        }
      }
    }
  }

  private func toggleTopic(_ topic: String) {
    topics =
      topics.contains(topic)
      ? topics.filter { $0 != topic }
      : EmailAlertSettings.topics.filter { $0 == topic || topics.contains($0) }
  }

  private func toggleKind(_ kind: String) {
    kinds =
      kinds.contains(kind)
      ? kinds.filter { $0 != kind }
      : EmailAlertSettings.documentKinds.filter { $0 == kind || kinds.contains($0) }
  }

  private func save(_ before: EmailAlertSettings) async {
    if enabled && !topics.contains(where: topicsShown.contains) {
      model.toast = Toast(kind: .error, message: t("Choose at least one kind of alert."))
      return
    }
    if scope != nil && topics.contains("documents") && kinds.isEmpty {
      model.toast = Toast(kind: .error, message: t("Choose at least one kind of paper."))
      return
    }
    guard let api = model.one.teamAPI, let company = model.one.companyId else { return }
    saving = true
    defer { saving = false }
    do {
      // The kinds first: the first email, sent as alerts are turned on, follows them.
      var chosen = scope
      if let scope, !kinds.isEmpty, Set(kinds) != Set(scope) {
        let all = kinds.count == EmailAlertSettings.documentKinds.count
        if try await api.setEmailAlertScope(company: company, kinds: all ? nil : kinds) {
          chosen = EmailAlertSettings.documentKinds.filter(kinds.contains)
          self.scope = chosen
        }
      }
      guard
        let next = try await api.setEmailAlerts(
          company: company, enabled: enabled, topics: topics, appUrl: SwAlertSettings.appAddress)
      else {
        saved = nil
        return
      }
      let turnedOn = next.enabled && !before.enabled
      saved = next
      enabled = next.enabled
      topics = next.topics
      kinds = chosen ?? EmailAlertSettings.documentKinds
      if turnedOn {
        await sendNow(first: true, functionReady: next.functionReady)
      } else {
        model.confirm(next.enabled ? t("Email alerts saved") : t("Email alerts are off"))
      }
    } catch {
      model.toast = Toast(kind: .error, message: SwTeamWords.message(error))
    }
  }

  private func sendNow(first: Bool, functionReady: Bool) async {
    guard let api = model.one.teamAPI, let db = model.one.database, let company = model.one.companyId else { return }
    sending = true
    defer {
      sending = false
      version += 1
    }
    do {
      let sent = try await api.sendAlertEmail(company: company, db: db)
      model.confirm(
        first
          ? t("Email alerts are on. The first email is on its way to {email}.", ["email": sent.to])
          : t("Email sent to {email}.", ["email": sent.to]))
    } catch {
      // A function that was never published fails like a lost connection; offline, it is the connection.
      let missing = (error as? AlertEmailError)?.code == "offline" && !functionReady && Connectivity.online
      model.toast = Toast(
        kind: .error,
        message: missing ? t("The email-alerts function is not in Supabase yet.") : SwAlertSettings.message(error))
    }
  }
}

// MARK: The team's changes

private struct SwChangeAlerts: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var saved: ChangeNotificationSettings?
  @State private var loaded = false
  @State private var enabled = false
  @State private var kinds: [String] = ChangeNotificationSettings.immediateKinds
  @State private var daily = true
  @State private var error = ""
  @State private var saving = false
  @State private var version = 0

  private static let labels: [String: (label: String, description: String)] = [
    "document": (
      "Invoices and credit notes", "An issued invoice or credit note changed, voided, restored or deleted."
    ),
    "cheque": ("Cheques", "A cheque recorded, changed, returned, cancelled or deleted, and security cheques."),
    "approval": ("Approval requests", "A request for approval, and each approval or rejection."),
    "member": ("Team", "Someone joined or left, a role or a member’s permissions changed."),
    "settings": ("Company settings", "The numbering, the lock date or the approval rules changed."),
    "people": ("Payroll", "A pay run added, approved, paid or deleted (without names or amounts)."),
  ]

  private var name: String { model.one.company.map { localName($0) } ?? "" }

  var body: some View {
    let title = t("Changes by your team")
    Group {
      if !loaded {
        SwSettingsCard(title) { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24) }
      } else if let saved {
        form(saved)
      } else {
        SwSettingsCard(title) {
          VStack(spacing: 8) {
            Text(t("The changes of the team could not be loaded"))
              .font(.web(16, .semibold))
              .foregroundStyle(palette.slate(900))
            if !error.isEmpty {
              Text(error).font(.web(14)).foregroundStyle(palette.slate(500)).multilineTextAlignment(.center)
            }
            WebButton(t("Try again"), variant: .outline) { version += 1 }
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 12)
        }
      }
    }
    .task(id: version) { await load() }
  }

  private func load() async {
    guard let api = model.one.teamAPI, let company = model.one.companyId else { return }
    do {
      let settings = try await api.changeNotifications(company: company)
      saved = settings
      if let settings { reset(to: settings) }
      error = ""
    } catch {
      self.error = SwTeamWords.message(error)
    }
    loaded = true
  }

  private func reset(to settings: ChangeNotificationSettings) {
    enabled = settings.enabled
    kinds = settings.immediateKinds
    daily = settings.digest == "daily"
  }

  @ViewBuilder
  private func form(_ saved: ChangeNotificationSettings) -> some View {
    let changed =
      enabled != saved.enabled || Set(kinds) != Set(saved.immediateKinds) || daily != (saved.digest == "daily")
    SwSettingsCard(
      t("Changes by your team"),
      description: t(
        "What the rest of the team changes in {company}: important changes by email within a few minutes, everything else in a summary at 8:00 in the morning (Kuwait time), and all of it under Updates, the bell at the top.",
        ["company": name])
    ) {
      if saved.enabled {
        WebButton(t("Open Updates"), variant: .outline) { router.push(.notifications) }
      }
      Switch(
        t("Tell me about changes by my team in {company}", ["company": name]),
        description: t(
          "The emails go to {email}, the address of your account. Your own changes are left out.",
          ["email": model.session?.user.email ?? ""]),
        isOn: $enabled)
      VStack(alignment: .leading, spacing: 12) {
        Text(t("Email at once (within about 5 minutes)")).font(.web(14, .medium)).foregroundStyle(palette.slate(800))
        ForEach(ChangeNotificationSettings.immediateKinds, id: \.self) { kind in
          IwCheckRow(
            label: t(Self.labels[kind]?.label ?? kind), description: Self.labels[kind].map { t($0.description) },
            checked: kinds.contains(kind)
          ) {
            kinds =
              kinds.contains(kind)
              ? kinds.filter { $0 != kind }
              : ChangeNotificationSettings.immediateKinds.filter { $0 == kind || kinds.contains($0) }
          }
        }
        Switch(
          t("Everything else in a morning summary"),
          description: t(
            "At 8:00 Kuwait time, on days the team changed something. Off: only the changes above are emailed."),
          isOn: $daily)
      }
      .disabled(!enabled)
      .opacity(enabled ? 1 : 0.6)
      Text(
        t(
          "At most one email every 15 minutes and 20 a day; whatever waits goes in the next one. Payroll changes never name anyone or show amounts."
        )
      )
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
      SwAlertStatus(
        enabled: saved.enabled, functionReady: saved.functionReady, lastError: saved.lastError,
        lastErrorAt: saved.lastErrorAt, lastSentAt: saved.lastSentAt)
      if changed {
        HStack(spacing: 8) {
          Spacer(minLength: 0)
          WebButton(t("Discard"), variant: .ghost) { reset(to: saved) }
            .disabled(saving)
          WebButton(t("Save"), loading: saving) { Task { await save() } }
        }
      }
    }
  }

  private func save() async {
    guard let api = model.one.teamAPI, let company = model.one.companyId else { return }
    saving = true
    defer { saving = false }
    do {
      guard
        let next = try await api.setChangeNotifications(
          company: company, enabled: enabled, immediateKinds: kinds, digest: daily ? "daily" : "off",
          appUrl: SwAlertSettings.appAddress)
      else {
        saved = nil
        return
      }
      saved = next
      reset(to: next)
      model.confirm(next.enabled ? t("Changes by your team are on") : t("Changes by your team are off"))
      // The bell shows or goes at once (not with an answer asked before the save).
      await model.changes.refresh(model.one, again: true)
    } catch {
      model.toast = Toast(kind: .error, message: SwTeamWords.message(error))
    }
  }
}
