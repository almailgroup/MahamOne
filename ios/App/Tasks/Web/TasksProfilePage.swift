import CoreImage.CIFilterBuiltins
import MahamKit
import PhotosUI
import SwiftUI

/// Profile (profile/page.tsx): your name, your password, two-step sign-in,
/// where your task reminders go, and your access.
struct TasksProfilePage: View {
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @Environment(\.openURL) private var openURL

  /// Maham Tasks' Telegram bot from the app's settings (`TasksTelegramBot`),
  /// when one is set: letters, digits and _ only, as Telegram's names are.
  static var telegramBot: String? {
    let given = (Bundle.main.object(forInfoDictionaryKey: "TasksTelegramBot") as? String) ?? ""
    let name = given.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "")
    guard name.count >= 5, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
    return name
  }
  @State private var name = ""
  @State private var savingName = false
  @State private var current = ""
  @State private var password = ""
  @State private var confirmPassword = ""
  @State private var savingPassword = false
  @State private var prefs: TasksReminderPrefs?
  @State private var savingPrefs = false
  @State private var telegramCode: String?
  @State private var enrollment: TOTPEnrollment?
  @State private var twoStepCode = ""
  @State private var twoStepBusy = false
  @State private var confirm: AwConfirm?
  /// Reminders that couldn't be delivered (yours; the team's for an admin)
  /// and, for an admin, the recent faults (delivery-failures.tsx, error-log.tsx).
  @State private var myFailures: [TasksReminderFailure] = []
  @State private var teamFailures: [TasksReminderFailure] = []
  @State private var faults: [TasksAppError] = []
  @State private var picture: PhotosPickerItem?
  @State private var pictureBusy = false

  /// `/profile#two-step` (two-step-needed.tsx's "Set it up"): the page opens on the two-step card.
  @MainActor static var jumpToTwoStep = false
  /// `/profile#reminders` (the guide's "Link Telegram"): the page opens on the reminders card.
  @MainActor static var jumpToReminders = false

  var body: some View {
    let me = model.tasks.me
    ScrollViewReader { proxy in
      WebPage(spacing: 16, refresh: { await load() }) {
        TasksPageHeader(
          title: tt("shell.profile"), description: tt("profile.description"), keepsActions: true
        ) {
          if let job = me?.jobTitle, !job.isEmpty { Badge(job, tone: .slate) }
          if let role = me?.role { Badge(tt("role.\(role.rawValue)"), tone: .violet) }
        }
        if let me {
          profileCard(me)
          passwordCard
          twoStepCard(me).id("two-step")
          remindersCard(me).id("reminders")
          accessCard(me)
          if me.role == .admin && !faults.isEmpty { faultsCard }
          if !myFailures.isEmpty || !teamFailures.isEmpty { failuresCard }
        } else {
          Spinner().frame(maxWidth: .infinity).padding(.vertical, 40)
        }
      }
      .task {
        let jump: String? = Self.jumpToTwoStep ? "two-step" : Self.jumpToReminders ? "reminders" : nil
        Self.jumpToTwoStep = false
        Self.jumpToReminders = false
        if let jump, me != nil {
          // After the page has laid out, so the card is there to scroll to.
          try? await Task.sleep(for: .milliseconds(150))
          withAnimation { proxy.scrollTo(jump, anchor: .top) }
        }
        await load()
      }
    }
    .awConfirm($confirm)
  }

  // MARK: Name

  private func profileCard(_ me: TasksProfile) -> some View {
    Card {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 12) {
          AvatarView(profile: me, size: 64)
          VStack(alignment: .leading, spacing: 2) {
            Text(me.displayName).font(.web(16, .semibold)).foregroundStyle(palette.slate(900))
            Text(me.email).font(.web(13)).foregroundStyle(palette.slate(500))
          }
        }
        pictureControls(me)
        Field(tt("auth.fullName")) { TextInput(text: $name, contentType: .name) }
        Text(tt("profile.emailNote", ["email": me.email])).font(.web(12)).foregroundStyle(palette.slate(500))
        WebButton(tt("task.saveChanges"), loading: savingName) { Task { await saveName(me) } }
          .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines) == (me.fullName ?? ""))
      }
      .padding(16)
    }
  }

  // MARK: Picture

  /// avatar-upload.tsx: upload or change the picture, or remove it.
  private func pictureControls(_ me: TasksProfile) -> some View {
    let has = !(me.avatarURL ?? "").isEmpty
    return VStack(alignment: .leading, spacing: 6) {
      FlowLayout(spacing: 8, lineSpacing: 8) {
        PhotoPickButton(selection: $picture) {
          GlassLabel {
            HStack(spacing: 6) {
              if pictureBusy {
                ProgressView().controlSize(.small)
              } else {
                IconView(.camera, size: 14)
              }
              Text(has ? tt("avatar.change") : tt("avatar.upload"))
            }
            .font(.web(14, .medium))
            .foregroundStyle(palette.slate(700))
            .padding(.horizontal, 12)
            .frame(height: 36)
          }
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .disabled(pictureBusy)
        if has {
          WebButton(tt("avatar.remove"), icon: .trash2, variant: .ghost, size: .sm) {
            Task { await setPicture(nil, me: me) }
          }
          .disabled(pictureBusy)
        }
      }
      Text(tt("avatar.hint")).font(.web(12)).foregroundStyle(palette.slate(500))
    }
    .onChange(of: picture) { _, item in
      guard let item else { return }
      picture = nil
      Task {
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
          let jpeg = Self.avatarJPEG(image)
        else {
          model.show(TasksActionError("avatar.badType"))
          return
        }
        await setPicture(jpeg, me: me)
      }
    }
  }

  /// The picture as a square-ish JPEG no wider than 512 points' worth of
  /// pixels: well under the bucket's 2 MB.
  private static func avatarJPEG(_ image: UIImage) -> Data? {
    let longest = max(image.size.width, image.size.height)
    let scale = longest > 512 ? 512 / longest : 1
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
    }
    return resized.jpegData(compressionQuality: 0.85)
  }

  private func setPicture(_ jpeg: Data?, me: TasksProfile) async {
    guard let repo = model.tasks.repository, !pictureBusy else { return }
    pictureBusy = true
    defer { pictureBusy = false }
    do {
      if let jpeg {
        let url = try await repo.uploadAvatar(userId: me.id, data: jpeg, mimeType: "image/jpeg", fileName: "avatar.jpg")
        try await repo.setOwnAvatar(url, userId: me.id)
        model.confirm(tt("avatar.updated"))
      } else {
        try await repo.setOwnAvatar("", userId: me.id)
        model.confirm(tt("avatar.removed"), haptic: .delete)
      }
      Haptics.play(.success)
      await model.tasks.refresh()
    } catch {
      model.show(error)
    }
  }

  // MARK: Password

  private var passwordCard: some View {
    Card {
      CardHeader(tt("auth.password"), description: tt("password.chooseNew"))
      VStack(alignment: .leading, spacing: 12) {
        Field(tt("password.current")) { TextInput(text: $current, secure: true, contentType: .password) }
        Field(tt("auth.newPassword")) { TextInput(text: $password, secure: true, contentType: .newPassword) }
        Field(tt("auth.confirmNewPassword")) {
          TextInput(text: $confirmPassword, secure: true, contentType: .newPassword)
        }
        WebButton(tt("password.save"), loading: savingPassword) { Task { await savePassword() } }
          .disabled(password.isEmpty)
      }
      .padding(16)
    }
  }

  // MARK: Two-step sign-in

  private func twoStepCard(_ me: TasksProfile) -> some View {
    let on = model.session?.user.verifiedTOTP != nil
    let admin = me.role == .admin
    return Card {
      CardHeader(tt("twoStep.title"))
      VStack(alignment: .leading, spacing: 12) {
        if on {
          HStack(spacing: 8) {
            Badge(tt("twoStep.isOn"), tone: .green)
            Spacer(minLength: 0)
            WebButton(tt("twoStep.turnOff"), variant: .outline, size: .sm) { askTurnOff(admin: admin) }
          }
          Text(tt("twoStep.isOnHint")).font(.web(13)).foregroundStyle(palette.slate(500))
        } else if let enrollment {
          Text("1. " + tt("twoStep.step1")).font(.web(13)).foregroundStyle(palette.slate(700))
          Text("2. " + tt("twoStep.step2")).font(.web(13)).foregroundStyle(palette.slate(700))
          if let qr = TasksQRCode.image(enrollment.uri) {
            Image(uiImage: qr)
              .interpolation(.none)
              .resizable()
              .frame(width: 180, height: 180)
              .padding(8)
              .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
              .accessibilityLabel(Text(tt("twoStep.qrAlt")))
              .frame(maxWidth: .infinity)
          }
          FlowLayout(spacing: 8, lineSpacing: 8) {
            if let url = URL(string: enrollment.uri) {
              Link(destination: url) {
                Text(tt("twoStep.addToPhone")).font(.web(13, .medium)).foregroundStyle(palette.primary(700))
              }
            }
            WebButton(tt("twoStep.copyKey"), icon: .copy, variant: .outline, size: .sm) {
              UIPasteboard.general.string = enrollment.secret
              model.confirm(tt("remind.copied"))
            }
          }
          Text(tt("twoStep.orKey") + ": " + enrollment.secret)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(palette.slate(600))
            .textSelection(.enabled)
          Text("3. " + tt("twoStep.step3")).font(.web(13)).foregroundStyle(palette.slate(700))
          TextInput(text: $twoStepCode, placeholder: "123456", keyboard: .numberPad, contentType: .oneTimeCode)
          HStack(spacing: 8) {
            WebButton(tt("twoStep.cancel"), variant: .outline) {
              self.enrollment = nil
              twoStepCode = ""
            }
            WebButton(tt("twoStep.finish"), loading: twoStepBusy) { Task { await finishTwoStep(enrollment) } }
              .disabled(twoStepCode.filter(\.isNumber).count != 6)
          }
        } else {
          Text(admin ? tt("twoStep.offAdmin") : tt("twoStep.offMember")).font(.web(13)).foregroundStyle(palette.slate(500))
          WebButton(tt("twoStep.setUp"), icon: .shieldCheck, loading: twoStepBusy) { Task { await startTwoStep() } }
        }
      }
      .padding(16)
    }
  }

  // MARK: Reminders

  @ViewBuilder
  private func remindersCard(_ me: TasksProfile) -> some View {
    if let binding = Binding($prefs) {
      Card {
        CardHeader(tt("profile.reminders"))
        VStack(alignment: .leading, spacing: 14) {
          Switch(tt("remind.channelLabel", ["channel": t("Email")]), description: me.email, isOn: binding.emailEnabled)
          telegramRow(binding)
          Switch(
            tt("remind.channelLabel", ["channel": tt("remind.whatsapp")]), description: tt("remind.intlFormat"),
            isOn: binding.whatsappEnabled)
          if binding.wrappedValue.whatsappEnabled {
            Field(tt("remind.whatsappNumber")) {
              TextInput(
                text: Binding(get: { binding.wrappedValue.whatsappNumber ?? "" }, set: { binding.wrappedValue.whatsappNumber = $0 }),
                placeholder: "+965…", keyboard: .phonePad, contentType: .telephoneNumber)
            }
          }
          Divider()
          Text(tt("remind.when")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
          Switch(tt("remind.assigned"), isOn: binding.remindAssigned)
          Switch(tt("remind.dueSoon"), isOn: binding.remindDueSoon)
          Switch(tt("remind.overdue"), isOn: binding.remindOverdue)
          Switch(tt("remind.followUp"), isOn: binding.remindFollowUp)
          if binding.wrappedValue.morningSummary != nil {
            Switch(
              tt("remind.summary"),
              isOn: Binding(get: { binding.wrappedValue.morningSummary ?? false }, set: { binding.wrappedValue.morningSummary = $0 }))
          }
          Stepper(value: binding.dueSoonLeadHours, in: 1...168) {
            VStack(alignment: .leading, spacing: 2) {
              Text(tt("remind.leadHours")).font(.web(14)).foregroundStyle(palette.slate(800))
              Text(String(binding.wrappedValue.dueSoonLeadHours)).font(.web(14, .semibold, tabular: true))
                .foregroundStyle(palette.slate(900))
            }
          }
          .stepHaptic(binding.wrappedValue.dueSoonLeadHours)
          Text(tt("remind.officeHours")).font(.web(12)).foregroundStyle(palette.slate(500))
          WebButton(tt("remind.save"), loading: savingPrefs) { Task { await savePrefs(me) } }
        }
        .padding(16)
      }
    }
  }

  private func telegramRow(_ prefs: Binding<TasksReminderPrefs>) -> some View {
    let connected = prefs.wrappedValue.telegramChatId != nil
    return VStack(alignment: .leading, spacing: 8) {
      if connected {
        Switch(
          tt("remind.channelLabel", ["channel": tt("remind.telegram")]), description: tt("remind.telegramConnected"),
          isOn: prefs.telegramEnabled)
        WebButton(tt("remind.disconnectTelegram"), variant: .outline, size: .sm) { Task { await unlinkTelegram() } }
      } else {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(tt("remind.channelLabel", ["channel": tt("remind.telegram")])).font(.web(14, .medium))
              .foregroundStyle(palette.slate(900))
            Text(tt("remind.notConnected")).font(.web(12)).foregroundStyle(palette.slate(500))
          }
          Spacer(minLength: 0)
          WebButton(tt("remind.connectTelegram"), variant: .outline, size: .sm) { Task { await linkTelegram() } }
        }
        if let telegramCode {
          let bot = Self.telegramBot
          VStack(alignment: .leading, spacing: 6) {
            Text(tt("remind.openBot", ["bot": bot.map { "@" + $0 } ?? tt("remind.yourBot")]))
              .font(.web(13)).foregroundStyle(palette.slate(700))
            // reminder-settings.tsx: the bot opened with the code, or "/start <code>" to send it.
            if let bot, let link = URL(string: "https://t.me/\(bot)?start=\(telegramCode)") {
              WebButton("@" + bot, icon: .send, size: .sm) { openURL(link) }
            }
            HStack(spacing: 8) {
              Text("/start \(telegramCode)").font(.system(size: 16, weight: .semibold, design: .monospaced))
                .foregroundStyle(palette.slate(900)).textSelection(.enabled)
              WebButton(tt("remind.copyCode"), icon: .copy, variant: .outline, size: .sm) {
                UIPasteboard.general.string = "/start \(telegramCode)"
                model.confirm(tt("remind.copied"))
              }
            }
            Text(tt("remind.codeOnce")).font(.web(12)).foregroundStyle(palette.slate(500))
          }
          .padding(12)
          .background(palette.slate(50), in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
        }
      }
    }
  }

  // MARK: Access

  private func accessCard(_ me: TasksProfile) -> some View {
    Card {
      CardHeader(tt("profile.access"))
      VStack(alignment: .leading, spacing: 6) {
        Text(tt("role.\(me.role.rawValue)")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
        Text(tt("role.\(me.role.rawValue).description")).font(.web(13)).foregroundStyle(palette.slate(600))
        Text("\(tt("person.position")): \(me.jobTitle?.isEmpty == false ? me.jobTitle! : tt("profile.notSet"))")
          .font(.web(13))
          .foregroundStyle(palette.slate(600))
        Text(tt("profile.assignedByAdmin")).font(.web(12)).foregroundStyle(palette.slate(500))
      }
      .padding(16)
    }
  }

  // MARK: Reading and writing

  private func load() async {
    guard let me = model.tasks.me, let repo = model.tasks.repository else { return }
    if name.isEmpty { name = me.fullName ?? "" }
    prefs = (try? await repo.reminderPrefs(userId: me.id)) ?? prefs
    myFailures = (try? await repo.myReminderFailures()) ?? []
    // Only an admin may ask about the team's, and the faults.
    if me.role == .admin {
      teamFailures = (try? await repo.teamReminderFailures()) ?? []
      faults = (try? await repo.recentErrors()) ?? []
    }
  }

  // MARK: What went wrong

  private var failuresCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(tt("delivery.title")).font(.web(14, .medium)).foregroundStyle(palette[.amber(800)])
      Text(tt("delivery.subtitle")).font(.web(12)).foregroundStyle(palette[.amber(700)])
      ForEach(Array(myFailures.prefix(10).enumerated()), id: \.offset) { _, failure in
        failureLine(failure, person: nil)
      }
      if !teamFailures.isEmpty {
        Text(tt("delivery.acrossTeam")).font(.web(12, .medium)).foregroundStyle(palette[.amber(800)]).padding(.top, 4)
        ForEach(Array(teamFailures.prefix(20).enumerated()), id: \.offset) { _, failure in
          failureLine(failure, person: failure.person)
        }
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette[.amber(50)], in: RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: WebRadius.xl, style: .continuous).strokeBorder(palette[.amber(200)]))
  }

  private func failureLine(_ failure: TasksReminderFailure, person: String?) -> some View {
    let parts = [person, tt(failure.channelKey), TasksWhen.dateTime(failure.failedAt)].compactMap { $0 }
    return VStack(alignment: .leading, spacing: 1) {
      Text(parts.joined(separator: " · ")).font(.web(12, .medium)).foregroundStyle(palette[.amber(800)])
      if let reason = failure.lastError, !reason.isEmpty {
        Text(reason).font(.web(12)).foregroundStyle(palette[.amber(700)]).lineLimit(3)
      }
    }
  }

  private var faultsCard: some View {
    Card {
      CardHeader(tt("errors.title"), description: tt("errors.subtitle"))
      VStack(alignment: .leading, spacing: 10) {
        ForEach(Array(faults.prefix(20).enumerated()), id: \.offset) { _, fault in
          VStack(alignment: .leading, spacing: 2) {
            Text(fault.message).font(.web(13, .medium)).foregroundStyle(palette.slate(900)).lineLimit(3)
            Text(
              [
                fault.route, tt(fault.source == "browser" ? "errors.browser" : "errors.server"),
                fault.seen > 1 ? tt("errors.times", ["n": String(fault.seen)]) : nil,
                TasksWhen.dateTime(fault.occurredAt),
              ].compactMap { $0 }.joined(separator: " · ")
            )
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
          }
        }
      }
      .padding(16)
    }
  }

  private func saveName(_ me: TasksProfile) async {
    guard let repo = model.tasks.repository else { return }
    savingName = true
    defer { savingName = false }
    do {
      try await repo.setMyName(name, userId: me.id)
      await model.tasks.refresh()
      model.confirm(tt("profile.updated"))
    } catch {
      model.show(error)
    }
  }

  private func savePassword() async {
    guard let auth = model.services?.auth else { return }
    if current.isEmpty { return model.show(TasksActionError("action.enterCurrentPassword")) }
    if password.count < 8 || password.count > 72 { return model.show(TasksActionError("action.checkFields")) }
    if password != confirmPassword { return model.show(TasksActionError("action.passwordsMismatch")) }
    if password == current { return model.show(TasksActionError("action.samePassword")) }
    savingPassword = true
    defer { savingPassword = false }
    do {
      guard try await auth.isCurrentPassword(current) else {
        return model.show(TasksActionError("action.notCurrentPassword"))
      }
      try await auth.updatePassword(password, clearsOneTimeFlag: true)
      current = ""
      password = ""
      confirmPassword = ""
      Haptics.play(.success)
      model.confirm(tt("password.wasChanged"))
    } catch let refusal as TasksActionError {
      model.show(refusal)
    } catch {
      if error is CancellationError { return }
      model.toast = Toast(kind: .error, message: AppModel.passwordWords(for: error))
    }
  }

  private func startTwoStep() async {
    guard let auth = model.services?.auth else { return }
    twoStepBusy = true
    defer { twoStepBusy = false }
    do {
      // The website's names: "Authenticator app", from "Maham Tasks" in the authenticator.
      enrollment = try await auth.startTwoStep(name: "Authenticator app", issuer: "Maham Tasks")
    } catch {
      model.show(TasksActionError("twoStep.couldNotStart"))
    }
  }

  private func finishTwoStep(_ enrollment: TOTPEnrollment) async {
    guard let auth = model.services?.auth else { return }
    twoStepBusy = true
    defer { twoStepBusy = false }
    do {
      let session = try await auth.finishTwoStep(factorId: enrollment.factorId, code: twoStepCode)
      model.adopt(session)
      self.enrollment = nil
      twoStepCode = ""
      Haptics.play(.success)
      model.confirm(tt("twoStep.turnedOn"))
    } catch {
      model.show(error)
    }
  }

  private func askTurnOff(admin: Bool) {
    confirm = AwConfirm(
      title: tt("twoStep.turnOffTitle"), description: admin ? tt("twoStep.turnOffAdmin") : tt("twoStep.turnOffMember"),
      confirmLabel: tt("twoStep.turnOff"), cancelLabel: tt("common.cancel"), danger: true
    ) {
      Task {
        guard let auth = model.services?.auth else { return }
        do {
          model.adopt(try await auth.turnOffTwoStep())
          model.confirm(tt("twoStep.turnedOff"))
        } catch {
          model.show(TasksActionError("twoStep.couldNotTurnOff"))
        }
      }
    }
  }

  private func linkTelegram() async {
    guard let me = model.tasks.me, let repo = model.tasks.repository else { return }
    do {
      telegramCode = try await repo.telegramLinkCode(userId: me.id)
    } catch {
      model.show(error)
    }
  }

  private func unlinkTelegram() async {
    guard let me = model.tasks.me, let repo = model.tasks.repository else { return }
    do {
      try await repo.unlinkTelegram(userId: me.id)
      prefs?.telegramChatId = nil
      prefs?.telegramEnabled = false
      // The code shown before is gone on the server too (`setLinkCode(null)`).
      telegramCode = nil
      model.confirm(tt("remind.telegramOff"))
    } catch {
      model.show(error)
    }
  }

  private func savePrefs(_ me: TasksProfile) async {
    guard let prefs, let repo = model.tasks.repository else { return }
    savingPrefs = true
    defer { savingPrefs = false }
    do {
      try await repo.saveReminderPrefs(prefs, userId: me.id)
      Haptics.play(.success)
      model.confirm(tt("remind.saved"))
    } catch {
      model.show(error)
    }
  }
}

/// A QR code drawn on the iPhone (an authenticator app's address).
enum TasksQRCode {
  static func image(_ text: String) -> UIImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
      let cg = CIContext().createCGImage(output, from: output.extent)
    else { return nil }
    return UIImage(cgImage: cg)
  }
}
