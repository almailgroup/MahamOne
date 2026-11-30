import MahamKit
import SwiftUI

// Settings → Cloud and sync (`src/pages/settings/cloud.tsx`): where the
// company on screen stands with the cloud (its status, what waits, the last
// sync), Sync now and, for the owner, Clean up files; then what needs the
// person: changes the cloud refused (Try again, Undo my change, Send for
// approval or confirmation instead), documents and items that share a
// number or an SKU, and deleted files the cloud kept.

/// A refused change about to be sent for an approver instead.
private struct SuParkedAsk: Identifiable {
  let id = UUID()
  let entry: OutboxEntry
  /// A cheque, sent for confirmation; otherwise a document, sent for approval.
  let confirmation: Bool
}

/// The company on screen and its problems with the cloud (`CompanyCloud`).
struct SuCloudSettings: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  /// The action under way: "sync", "files", "cleanup", "retry", "ask", or a record's key.
  @State private var busy: String?
  @State private var asking: SuParkedAsk?
  @State private var reason = ""
  @State private var reasonError: String?
  @State private var confirm: DcConfirm?

  var body: some View {
    let one = model.one
    let status = ShellSync.status(model)
    let link = one.link
    let problems = one.problems
    let email = model.session?.user.email ?? ""
    Card {
      CardHeader(
        t("Cloud and sync"),
        description: email.isEmpty
          ? nil : t("Signed in as {email}. Companies in the cloud sync on their own.", ["email": email]))
      CardBody {
        company(status: status, link: link, refused: !problems.refused.isEmpty)
        if !problems.refused.isEmpty { refused(problems, role: link?.role) }
        if !problems.numbers.isEmpty { numbers(problems.numbers) }
        if !problems.skus.isEmpty { skus(problems.skus) }
        if !problems.files.isEmpty { files(problems.files) }
      }
    }
    .webDialog(
      isPresented: askingShown,
      title: asking?.confirmation == true ? t("Send for confirmation instead") : t("Send for approval instead"),
      description: asking?.confirmation == true
        ? t(
          "The cheque goes back to the cloud’s copy (a new one leaves this device), and your change waits for an approver. It is made when they confirm it."
        )
        : t(
          "The document goes back to the cloud’s copy, and your change waits for an approver. It is made when they approve."
        )
    ) {
      Field(
        asking?.confirmation == true ? t("Note for the approver") : t("Reason"), error: reasonError,
        optional: asking?.confirmation == true
      ) {
        DcTextArea(text: reasonBinding, lines: 3)
      }
    } footer: {
      WebButton(t("Cancel"), variant: .ghost) { asking = nil }
      WebButton(
        asking?.confirmation == true ? t("Send for confirmation") : t("Send for approval"), loading: busy == "ask"
      ) { send() }
    }
    .dcConfirm($confirm)
  }

  // MARK: The company

  @ViewBuilder
  private func company(status: CloudStatusView, link: SyncState?, refused: Bool) -> some View {
    let name = model.one.company.map { localName($0) } ?? link?.name ?? model.business.company?.name ?? ""
    let tile = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 12) {
        IconView(.cloud, size: 20)
          .foregroundStyle(palette.slate(500))
          .frame(width: 40, height: 40)
          .background(palette.slate(100), in: tile)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 8) {
            Text(name).font(.web(16, .medium)).foregroundStyle(palette.slate(900)).lineLimit(1)
            if let role = link?.role { Badge(t(Roles.roleLabels[role] ?? "Member")) }
          }
          SyncStatusLine(status: status, showPending: true, size: 14)
          if let link, link.status != .removed {
            Text(lastSynced(link.lastSyncAt)).font(.web(12)).foregroundStyle(palette.slate(500))
          }
          if status.kind == .problem, let error = status.error, !refused {
            note(t(SyncProblems.errorMessage(error)), tone: palette[.red(700)])
          }
          if link == nil, case .failed(let message) = model.one.phase {
            note(message, tone: palette[.red(700)])
          }
          if status.kind == .removed {
            note(
              t(
                "It was deleted by its owner, or you were removed from it. The copy on this device is kept until you decide."
              ), tone: palette.slate(600))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      FlowLayout(spacing: 8, lineSpacing: 8) {
        if status.kind != .removed {
          WebButton(
            t("Sync now"), icon: .refreshCw, variant: .outline, size: .sm,
            loading: busy == "sync" || model.one.syncing
          ) { syncNow() }
        }
        if link?.role == .owner {
          WebButton(t("Clean up files"), icon: .folderX, variant: .outline, size: .sm, loading: busy == "cleanup") {
            cleanUp()
          }
        }
      }
    }
  }

  private func note(_ text: String, tone: Color) -> some View {
    Text(text)
      .font(.web(14))
      .foregroundStyle(tone)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 4)
  }

  /// "Last synced 10:42" (`LastSynced`).
  private func lastSynced(_ at: Date?) -> String {
    guard let at else { return t("Not synced yet") }
    let format = model.one.format
    return t("Last synced {time}", ["time": Format.dateTime(at, locale: format.locale, dateFormat: format.dateFormat)])
  }

  // MARK: Refused changes

  /// `Problems`: each refused record once, and the records changed together once.
  private func refused(_ problems: OneSyncProblems, role: MemberRole?) -> some View {
    SuProblemBox(fill: palette[.red(50)].opacity(0.6), ring: palette[.red(600)].opacity(0.15)) {
      HStack(alignment: .center, spacing: 8) {
        Text(
          tp(
            problems.refused.count, "{count} change was not accepted by the cloud",
            "{count} changes were not accepted by the cloud")
        )
        .font(.web(14, .medium))
        .foregroundStyle(palette[.red(800)])
        .frame(maxWidth: .infinity, alignment: .leading)
        WebButton(t("Try again"), icon: .rotateCcw, variant: .outline, size: .sm, loading: busy == "retry") {
          retry()
        }
      }
      ForEach(problems.refused) { shown in
        refusedRow(shown, rules: problems.rules, role: role)
      }
    }
  }

  private func refusedRow(_ shown: SyncProblems.Shown, rules: JSONValue?, role: MemberRole?) -> some View {
    let entry = shown.entry
    return VStack(alignment: .leading, spacing: 4) {
      Rectangle().fill(palette[.red(600)].opacity(0.1)).frame(height: 1).padding(.bottom, 4)
      Text(t(SyncProblems.recordLabel(entry.table)))
        .font(.web(14, .medium))
        .foregroundStyle(palette.slate(900))
      Text(Self.reason(shown, role: role))
        .font(.web(14))
        .foregroundStyle(palette.slate(600))
        .fixedSize(horizontal: false, vertical: true)
      FlowLayout(spacing: 4, lineSpacing: 4) {
        WebButton(t("Undo my change"), icon: .undo2, variant: .ghost, size: .xs, loading: busy == Self.key(entry)) {
          undo(entry)
        }
        if SyncProblems.canSendForApproval(entry, rules: rules) {
          WebButton(t("Send for approval instead"), icon: .send, variant: .ghost, size: .xs) {
            ask(entry, confirmation: false)
          }
        }
        if SyncProblems.canSendForConfirmation(entry) {
          WebButton(t("Send for confirmation instead"), icon: .send, variant: .ghost, size: .xs) {
            ask(entry, confirmation: true)
          }
        }
      }
    }
  }

  /// Why it was refused, what waits with it, and whether this iPhone tries again by itself.
  static func reason(_ shown: SyncProblems.Shown, role: MemberRole?) -> String {
    let entry = shown.entry
    var parts: [String] = []
    if entry.file { parts.append(t("The cloud did not take its file.")) }
    parts.append(t(SyncProblems.parkedReason(entry.error)))
    if shown.withIt > 0 {
      parts.append(
        tp(
          shown.withIt, "{count} change made with it waits with it.", "{count} changes made with it wait with it."))
    }
    if entry.retryAt != nil && Roles.canEdit(role) { parts.append(t("This device tries again by itself.")) }
    return parts.joined(separator: " ")
  }

  private static func key(_ entry: OutboxEntry) -> String { "\(entry.table)/\(entry.id)" }

  // MARK: Numbers, SKUs and files

  /// `NumberProblems`: documents numbered on several devices at once, without the cloud.
  private func numbers(_ groups: [[JSONValue]]) -> some View {
    SuProblemBox(fill: palette[.amber(50)].opacity(0.7), ring: palette[.amber(600)].opacity(0.2)) {
      Text(
        tp(
          groups.count, "{count} number is used by more than one document",
          "{count} numbers are each used by more than one document")
      )
      .font(.web(14, .medium))
      .foregroundStyle(palette[.amber(900)])
      Text(t("They were numbered on several devices at once, without the cloud. Open one and give it a new number."))
        .font(.web(14))
        .foregroundStyle(palette[.amber(900)].opacity(0.8))
        .fixedSize(horizontal: false, vertical: true)
      ForEach(groups.indices, id: \.self) { index in
        let docs = groups[index]
        let first = docs.first ?? .null
        VStack(alignment: .leading, spacing: 2) {
          Rectangle().fill(palette[.amber(600)].opacity(0.1)).frame(height: 1).padding(.bottom, 4)
          Text(verbatim: "\(t((DocType(rawValue: first.str("type")) ?? .invoice).singular)) \(first.str("number"))")
            .font(.web(14, .medium))
            .foregroundStyle(palette.slate(900))
          FlowLayout(spacing: 12, lineSpacing: 0) {
            ForEach(docs.map(Rec.init)) { doc in
              SuLink(t("Dated {date}", ["date": model.one.format.date(doc.raw.str("issueDate"))])) {
                router.push(DcWrite.viewRoute(doc.raw))
              }
            }
          }
        }
      }
    }
  }

  /// `SkuProblems`: item codes given on several devices at once, without the cloud.
  private func skus(_ groups: [[JSONValue]]) -> some View {
    SuProblemBox(fill: palette[.amber(50)].opacity(0.7), ring: palette[.amber(600)].opacity(0.2)) {
      Text(
        tp(groups.count, "{count} SKU is used by more than one item", "{count} SKUs are each used by more than one item")
      )
      .font(.web(14, .medium))
      .foregroundStyle(palette[.amber(900)])
      Text(
        t(
          "The codes were given on several devices at once, without the cloud. Give one of the items a new SKU, and print its labels again."
        )
      )
      .font(.web(14))
      .foregroundStyle(palette[.amber(900)].opacity(0.8))
      .fixedSize(horizontal: false, vertical: true)
      ForEach(groups.indices, id: \.self) { index in
        let items = groups[index]
        VStack(alignment: .leading, spacing: 2) {
          Rectangle().fill(palette[.amber(600)].opacity(0.1)).frame(height: 1).padding(.bottom, 4)
          SuLink((items.first?.str("sku") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) {
            router.push(.products)
          }
          .environment(\.layoutDirection, .leftToRight)
          Text(items.map { localName($0) }.joined(separator: " · "))
            .font(.web(14))
            .foregroundStyle(palette.slate(600))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }

  /// `FileProblems`: files whose removal from the cloud kept failing (their records are deleted).
  private func files(_ tasks: [FileTask]) -> some View {
    SuProblemBox(fill: palette[.red(50)].opacity(0.6), ring: palette[.red(600)].opacity(0.15)) {
      HStack(alignment: .center, spacing: 8) {
        Text(
          tp(
            tasks.count, "{count} deleted file could not be removed from the cloud.",
            "{count} deleted files could not be removed from the cloud.")
        )
        .font(.web(14))
        .foregroundStyle(palette[.red(800)])
        .frame(maxWidth: .infinity, alignment: .leading)
        WebButton(t("Try again"), icon: .rotateCcw, variant: .outline, size: .sm, loading: busy == "files") {
          busy = "files"
          Task {
            await model.one.retryFileRemovals()
            busy = nil
          }
        }
      }
    }
  }

  // MARK: Actions

  private func syncNow() {
    guard busy == nil else { return }
    busy = "sync"
    Task {
      await model.refreshAll()
      busy = nil
    }
  }

  /// "Clean up files" (owners): the files no attachment uses any more.
  private func cleanUp() {
    guard busy == nil else { return }
    busy = "cleanup"
    Task {
      do {
        let removed = try await model.one.cleanupFiles()
        model.confirm(
          removed > 0 ? tp(removed, "{count} unused file removed", "{count} unused files removed") : t("No unused files"))
      } catch {
        fail(error)
      }
      busy = nil
    }
  }

  /// "Try again": every refused change goes again.
  private func retry() {
    guard busy == nil else { return }
    busy = "retry"
    Task {
      await model.one.retryParked()
      busy = nil
    }
  }

  /// "Undo my change": the cloud's copy back; a record the cloud never had
  /// leaves this iPhone only once the person agrees.
  private func undo(_ entry: OutboxEntry) {
    guard busy == nil else { return }
    busy = Self.key(entry)
    Task {
      do {
        if try await model.one.undoParked(entry) == .undone {
          model.confirm(t("Your change was undone."))
        } else if entry.table == "companies" {
          model.toast = Toast(kind: .error, message: t("The cloud has no copy of the company settings to go back to."))
        } else {
          confirm = DcConfirm(
            title: t("Not in the cloud yet"),
            description: t(
              "The cloud never received this record, so undoing your change deletes it from this device."),
            confirmLabel: t("Delete from this device"), danger: true
          ) { undoNew(entry) }
        }
      } catch {
        fail(error)
      }
      busy = nil
    }
  }

  private func undoNew(_ entry: OutboxEntry) {
    busy = Self.key(entry)
    Task {
      do {
        _ = try await model.one.undoParked(entry, deleteNew: true)
        model.confirm(t("Your change was undone."))
      } catch {
        fail(error)
      }
      busy = nil
    }
  }

  private func ask(_ entry: OutboxEntry, confirmation: Bool) {
    reason = ""
    reasonError = nil
    asking = SuParkedAsk(entry: entry, confirmation: confirmation)
  }

  /// Sends the refused change for an approver instead; a refusal is said in
  /// the dialog, which stays open with the reason (`ReasonDialog`).
  private func send() {
    guard let ask = asking, busy == nil else { return }
    let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
    if !ask.confirmation && text.isEmpty {
      reasonError = t("Say why, for the approver.")
      return
    }
    busy = "ask"
    reasonError = nil
    Task {
      do {
        if ask.confirmation {
          try await model.one.sendParkedForConfirmation(ask.entry, reason: text)
          model.confirm(t("Sent for confirmation"))
        } else {
          try await model.one.sendParkedForApproval(ask.entry, reason: text)
          model.confirm(t("Sent for approval"))
        }
        asking = nil
        reason = ""
        busy = nil
        await model.one.syncNow()
      } catch {
        reasonError = Self.message(error)
        busy = nil
      }
    }
  }

  private func fail(_ error: Error) {
    model.toast = Toast(kind: .error, message: Self.message(error))
  }

  /// The web's words for what went wrong (`cloudErrorMessage`, or the
  /// refusal's own words).
  static func message(_ error: Error) -> String {
    if let cloud = error as? CloudError { return t(SyncProblems.errorMessage(cloud.code)) }
    return DcWrite.message(error)
  }

  private var askingShown: Binding<Bool> {
    Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })
  }

  /// At most 1000 characters, as the web's text area.
  private var reasonBinding: Binding<String> {
    Binding(
      get: { reason },
      set: {
        reason = String($0.prefix(1000))
        reasonError = nil
      })
  }
}

/// A tinted box of problems (amber: to look at; red: refused).
private struct SuProblemBox<Content: View>: View {
  let fill: Color
  let ring: Color
  let content: Content

  init(fill: Color, ring: Color, @ViewBuilder content: () -> Content) {
    self.fill = fill
    self.ring = ring
    self.content = content()
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous)
    VStack(alignment: .leading, spacing: 8) { content }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(12)
      .background(fill, in: shape)
      .ring(ring, in: shape)
  }
}
