import LocalAuthentication
import MahamKit
import Observation
import SwiftUI
import UIKit

/// The tabs of the app. Home and Search are the app's own; Business is the
/// Maham One department, Tasks the Maham Tasks one.
enum AppTab: String, Hashable, CaseIterable {
  case home, business, tasks, inbox, search
}

/// A short message at the bottom of the screen.
struct Toast: Identifiable, Equatable {
  enum Kind { case success, error }
  let id = UUID()
  let kind: Kind
  let message: String
  /// A button on the toast (Undo), which then stays ten seconds.
  var action: ToastAction?
  /// What it feels like: saved, unless it says more (deleted, sent, money recorded).
  var haptic: Haptic = .success

  static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

/// A toast's button: its words, and what it does.
struct ToastAction {
  let label: String
  let run: @MainActor () -> Void
}

/// The whole app's state: who is signed in, whether the app is locked, the
/// two departments' stores, and where to go next.
@MainActor
@Observable
final class AppModel {
  enum Phase: Equatable {
    /// The publishable key isn't in the build (Config/Local.xcconfig).
    case notConfigured
    case starting
    case signedOut
    /// Password accepted; the authenticator app's code is next.
    case secondStep
    /// Signed in, waiting for Face ID.
    case locked
    case ready
  }

  private(set) var phase: Phase = .starting
  private(set) var session: AuthSession?
  let services: AppServices?
  let tasks: TasksStore
  let business: BusinessStore
  /// Every record of the company on screen, kept in step with the cloud.
  let one: OneData
  /// The team's changes not read yet (the Updates bell).
  let changes = ChangeFeedStore()
  /// The AI assistant's conversation, on this iPhone only.
  let ai = AIAssistantStore()

  var selectedTab: AppTab = .home
  /// A link the shell should follow once it is on screen.
  var pendingLink: DeepLink?
  /// When `pendingLink` was asked for: the assistant isn't opened for one left waiting.
  @ObservationIgnored private(set) var linkAsked = Date.distantPast
  /// The address to sign in with next (an invitation sent to another address).
  var pendingSignInEmail: String?
  var toast: Toast?
  /// The file being fetched to open (`openFile`).
  var openingFile: String?
  /// An employees file being imported, batch by batch: kept here (not on the page) so the Import
  /// page opened again meanwhile shows it and can't start a second import of the same people.
  var employeeImport: EmployeeImportProgress?

  /// Face ID when the app comes back after a while.
  var lockEnabled: Bool {
    didSet { UserDefaults.standard.set(lockEnabled, forKey: Preferences.lockKey) }
  }
  private var backgroundedAt: Date?
  /// Back after five minutes away with the lock on: it closes as the app comes to the front
  /// (`scenePhaseChanged`), and nothing asked for from outside opens before it.
  var locksOnReturn: Bool {
    guard phase == .ready, lockEnabled, let away = backgroundedAt, Date().timeIntervalSince(away) > 300 else {
      return false
    }
    return Biometrics.isAvailable
  }
  /// Started while in the background (iOS woke the closed app for a
  /// refresh, a reminder's button or Siri): what a launch brings in waits
  /// for the app to be opened.
  @ObservationIgnored private var refreshWhenOpened = false
  /// Started while the iPhone was locked with no session: the last account is forgotten once
  /// its files can be reached (`forgetAccount`), when the app comes to the front.
  @ObservationIgnored private var forgetWhenOpened = false
  /// Signing out is under way: no company is opened (or removed) meanwhile,
  /// whatever answer arrives late.
  @ObservationIgnored private var signingOut = false
  /// The account's other kept copies were asked to send what they owe, this sign-in.
  @ObservationIgnored private var keptSent = false

  #if DEBUG
    /// The one model, shared by every window, the delegate and the intents.
    /// Preview mode (App/Preview): on the made-up services, which never reach the network.
    static let shared = PreviewMode.isOn ? AppModel(services: PreviewMode.services) : AppModel()
  #else
    /// The one model, shared by every window, the delegate and the intents.
    static let shared = AppModel()
  #endif

  init(services: AppServices? = AppServices.shared) {
    self.services = services
    // Whether the iPhone is online, known before anything asks (`navigator.onLine`).
    Connectivity.start()
    tasks = TasksStore(services: services)
    business = BusinessStore(services: services)
    one = OneData(services: services)
    lockEnabled = UserDefaults.standard.object(forKey: Preferences.lockKey) as? Bool ?? true
    tasks.onError = { [weak self] in self?.show($0) }
    tasks.onNotice = { [weak self] in self?.confirm($0) }
    tasks.onRefused = { [weak self] in self?.toast = Toast(kind: .error, message: $0) }
    business.onError = { [weak self] in self?.show($0) }
    // The company record comes from the company's copy once it has it.
    business.hasCompanyRecord = { [weak self] id in
      guard let one = self?.one else { return false }
      return one.companyId == id && one.company != nil
    }
    // Spotlight lists the clients of the company open, from its copy.
    one.onClientsChanged = { [weak self] in
      guard let self else { return }
      #if DEBUG
        // Preview mode (App/Preview): the made-up clients stay out of the iPhone's search.
        if PreviewMode.isOn { return }
      #endif
      SystemSync.clientsChanged(self.one)
    }
    one.onPutAside = { [weak self] in
      self?.toast = Toast(
        kind: .error,
        message: t(
          "A copy of this company on this device could not be opened and was put aside. See Settings → Cloud and sync."
        ))
    }
    Navigator.handler = { [weak self] in self?.open($0) }
    // The connection came back (the web's `online` event): Maham One syncs now.
    OnlineStatus.shared.onReconnect = { [weak self] in self?.one.networkBecameAvailable() }
    // People given a task hear of it now, as from the website, not on the
    // daily run: Maham Tasks' server sends what the assignment queued.
    if let auth = services?.auth {
      TasksAssignedNotice.setSender { taskId in
        Task {
          guard let token = try? await auth.validSession().accessToken else { return }
          _ = try? await URLSession.shared.data(for: TasksAssignedNotice.request(taskId: taskId, token: token))
        }
      }
    }
  }

  // MARK: Starting

  private var starting: Task<Void, Never>?

  /// Starts once, however many times it is asked (launch, a reminder's
  /// button, a background refresh).
  func ensureStarted() async {
    if let starting { return await starting.value }
    let task = Task { await start() }
    starting = task
    await task.value
  }

  private func start() async {
    #if DEBUG
      // Preview mode (App/Preview): signed in as the made-up person, no lock, no refresh.
      if PreviewMode.isOn, let services {
        session = await services.auth.currentSession
        phase = .ready
        return
      }
    #endif
    guard let services else {
      phase = .notConfigured
      return
    }
    guard let saved = await services.auth.currentSession else {
      // The session ended while the app was closed (it expired, or a widget found it revoked):
      // what the last account left here goes, as signing out takes it. While the iPhone is
      // locked its files can't be reached: then once the app is opened.
      if UIApplication.shared.isProtectedDataAvailable {
        forgetAccount(services)
      } else {
        forgetWhenOpened = true
      }
      phase = .signedOut
      return
    }
    session = saved
    if !saved.complete {
      phase = .secondStep
      return
    }
    phase = lockEnabled && Biometrics.isAvailable ? .locked : .ready
    guard phase == .ready else { return }
    if UIApplication.shared.applicationState == .background {
      // Woken while closed: only what woke it is done now (the tasks, for
      // the widgets and the reminders); the rest comes once it is opened.
      refreshWhenOpened = true
      return
    }
    await refreshAll()
  }

  /// Both departments at once (pull to refresh on Home, coming back): Maham
  /// Tasks, the list of companies, and the company open, synced.
  func refreshAll() async {
    async let tasksLoad: Void = tasks.refresh()
    async let businessLoad: Void = business.refresh()
    async let oneLoad: Void = one.sync()
    _ = await (tasksLoad, businessLoad, oneLoad)
    sendKept()
  }

  /// Once per sign-in or launch, when the account's companies are known as
  /// the cloud lists them now: the copies kept on this iPhone for its other
  /// companies send the changes they still hold (the sign-out dialog's
  /// "sent the next time you sign in here"), as the website syncs every
  /// company of the account, not only the one on screen.
  private func sendKept() {
    // Again after a pass that couldn't send a copy (offline, no answer).
    guard !keptSent || one.keptUnsent, !signingOut, phase == .ready, business.listed,
      let userId = session?.user.id
    else { return }
    #if DEBUG
      if PreviewMode.isOn { return }
    #endif
    keptSent = true
    one.sendKept(userId: userId, companies: business.companies)
  }

  /// Opens the company on screen's records (downloading them the first time).
  func openCompanyData() {
    // Not while signing out: a companies answer that arrives late must not
    // open the account's copy again behind the sign-out.
    guard !signingOut else { return }
    guard let company = business.company, let userId = session?.user.id else {
      one.close()
      return
    }
    #if DEBUG
      if PreviewMode.isOn {
        let sample = PreviewRecords.all(company: company)
        one.openPreview(
          company, userId: userId,
          records: PreviewMode.options.records.map { PreviewRecords.grown(sample, to: $0) } ?? sample)
        return
      }
    #endif
    one.open(company, userId: userId, authorName: session?.user.authorName ?? "")
  }

  /// A company left or deleted (Settings → Team): its copy leaves this
  /// iPhone and the next company opens (`deleteCompany(id, { force: true })`).
  func forgetCompany(_ id: String) async {
    guard !signingOut else { return }
    // Every copy of it kept for this account: the one in use, one still in
    // the earlier place, and those put aside.
    if let userId = session?.user.id { await one.forget(companyId: id, userId: userId) }
    AppFiles.clear()
    await business.refresh()
    openCompanyData()
  }

  // MARK: Signing in and out

  func signIn(email: String, password: String) async throws {
    guard let services else { return }
    switch try await services.auth.signIn(email: email, password: password) {
    case .signedIn(let session):
      self.session = session
      phase = .ready
      await signedIn()
    case .needsSecondStep(let session):
      self.session = session
      phase = .secondStep
    }
  }

  func verify(code: String) async throws {
    guard let services else { return }
    session = try await services.auth.verifySecondStep(code: code)
    phase = .ready
    await signedIn()
  }

  private func signedIn() async {
    // "Your language follows you to every device" (the web's sign-in page).
    if let services, let userId = session?.user.id {
      await LanguageStore.shared.followAccount(db: services.db, userId: userId)
    }
    await refreshAll()
    if Preferences.reminders { await Reminders.requestPermission() }
    // Due-date reminders need the permission first; schedule them now.
    SystemSync.tasksChanged(tasks.myTasks, plan: tasks.plan, projects: tasks.projects)
  }

  /// A newer session from the account's own settings (two-step turned on or off).
  func adopt(_ newer: AuthSession) {
    session = newer
  }

  /// The account's new full name, used at once (`updateCloudUser`); the next
  /// session refresh brings it back from the account's data, where it is saved too.
  func renamed(_ fullName: String) {
    session?.user.fullName = fullName
  }

  func sendPasswordReset(email: String) async throws {
    try await services?.auth.sendPasswordReset(email: email)
  }

  /// Signs out on this iPhone. The order matters for what the account made
  /// here and has not sent yet, and for whoever signs in next:
  /// 1. every sync engine stops and is waited for, while the session is
  ///    still this account's (none of its requests can go out later, with
  ///    the next person's session);
  /// 2. it is decided which company copies stay (`OneData.signOut`);
  /// 3. only then the session is cleared, and what was loaded for the
  ///    account is dropped (answers still on their way are ignored).
  func signOut() async {
    // Asked twice (two requests that both found the session ended): once.
    guard !signingOut else { return }
    signingOut = true
    defer { signingOut = false }
    let userId = session?.user.id
    // The AI conversation, with the answer being written, goes wherever the app is.
    ai.signedOut()
    // The company copies leave this iPhone, but for those with changes the
    // cloud hasn't had yet: they stay for this account, to be sent when it
    // signs in here again (never opened for anyone else).
    if let userId { await one.signOut(userId: userId) } else { await one.shutDown() }
    await services?.auth.signOut()
    if let services { forgetAccount(services) }
    session = nil
    keptSent = false
    selectedTab = .home
    phase = .signedOut
  }

  /// What was loaded or given to iOS for the account signed in last, gone: its cached tasks and
  /// companies, files opened, Spotlight, reminders, the widgets' day and a link waiting to open.
  private func forgetAccount(_ services: AppServices) {
    services.cache.clear()
    // Payslips, papers and cost sheets opened here don't wait for the next person.
    AppFiles.clear()
    tasks.reset()
    business.reset()
    SystemSync.signedOut()
    pendingLink = nil
  }

  // MARK: The lock

  func unlock() async {
    if await Biometrics.authenticate(reason: String(localized: "Unlock Maham One")) {
      Haptics.play(.unlock)
      phase = .ready
      await refreshAll()
    }
  }

  /// Put away with changes not sent yet (an invoice saved a moment ago,
  /// recurring invoices just made): iOS is asked for the time to send them
  /// before it suspends the app, so they don't wait on the iPhone for hours
  /// while the website, not seeing them, makes them again.
  private func sendBeforeSuspending() {
    guard phase == .ready, one.sendable else { return }
    #if DEBUG
      if PreviewMode.isOn { return }
    #endif
    let sending = BackgroundSend()
    sending.task = UIApplication.shared.beginBackgroundTask(withName: "Send changes") {
      // Out of time: told on the main thread.
      MainActor.assumeIsolated { sending.end() }
    }
    guard sending.task != .invalid else { return }
    Task {
      await one.syncNow()
      sending.end()
    }
  }

  func scenePhaseChanged(_ scenePhase: ScenePhase) {
    switch scenePhase {
    case .background:
      backgroundedAt = Date()
      one.appWentToBackground()
      sendBeforeSuspending()
    case .active:
      if forgetWhenOpened, phase == .signedOut, let services {
        forgetWhenOpened = false
        forgetAccount(services)
      }
      one.appCameToForeground()
      // Started in the background: opened now, as at a launch.
      let launchedAway = refreshWhenOpened
      refreshWhenOpened = false
      // Locked again after five minutes away.
      if locksOnReturn {
        phase = .locked
      } else if phase == .ready, launchedAway {
        Task { await refreshAll() }
      } else if phase == .ready, let away = backgroundedAt, Date().timeIntervalSince(away) > 60 {
        Task { await refreshAll() }
      } else if phase == .ready {
        Task { await one.appBecameActive() }
      }
      backgroundedAt = nil
    default:
      break
    }
  }

  // MARK: Away from the screen

  /// iOS woke the app to refresh: tasks only (for the widgets and the
  /// reminders), and only with a session. The lock doesn't matter here,
  /// nothing is shown.
  func backgroundRefresh() async {
    await ensureStarted()
    guard phase == .ready || phase == .locked else { return }
    await tasks.refresh()
  }

  /// The reminder's Mark Done button.
  func completeFromReminder(_ id: String) async {
    await ensureStarted()
    guard phase == .ready || phase == .locked else { return }
    do {
      guard let task = try await tasks.task(id), !task.isDone else { return }
      let updated = try await tasks.complete(task)
      confirm(updated.isDone ? t("Marked done.") : t("Sent for review."))
    } catch {
      show(error)
    }
  }

  // MARK: Going places

  func open(_ link: DeepLink) {
    // Signed out: a link from a widget or a reminder left from before isn't kept for whoever signs in.
    guard phase != .signedOut else { return }
    switch link {
    case .today, .newTask, .task, .project: selectedTab = .tasks
    case .invoice, .client, .report, .ask: selectedTab = .business
    case .inbox: selectedTab = .inbox
    }
    pendingLink = link
    linkAsked = Date()
  }

  func open(url: URL) {
    if let link = DeepLink(url: url) { open(link) }
  }

  // MARK: Messages

  func show(_ error: Error) {
    guard let message = message(for: error) else { return }
    if (error as? MahamError) == .sessionExpired {
      Task { await signOut() }
    }
    toast = Toast(kind: .error, message: message)
  }

  /// What an error says to the person, in their language; nil for one
  /// that needs no word (a load a newer one replaced, a page that closed).
  func message(for error: Error) -> String? {
    if error is CancellationError { return nil }
    if let refusal = error as? TasksActionError { return tt(refusal.key) }
    // Maham Tasks' database says some things itself: in the person's language.
    if let key = TasksRaised.key(for: error) { return tt(key) }
    return Self.words(for: error)
  }

  /// A refused new password in Maham Tasks' words (the sign-in service's codes), or `words(for:)`.
  static func passwordWords(for error: Error) -> String {
    if case MahamError.server(_, let code, _) = error {
      switch code {
      case "weak_password": return tt("auth.weakPassword")
      case "same_password": return tt("action.chooseDifferent")
      case "over_request_rate_limit", "over_email_send_rate_limit": return tt("auth.tooManyAttempts")
      default: break
      }
    }
    return words(for: error)
  }

  /// Any other error in the person's language, as the website's `describeDatabaseError` puts it:
  /// never the server's or the system's own text, a status number or a database code.
  static func words(for error: Error) -> String {
    guard let error = error as? MahamError else { return tt("common.somethingWrong") }
    switch error {
    case .offline: return tt("offline.needsConnection")
    case .server(let status, let code, _):
      // No answer at all (the network failed on the way): the website's "could not reach".
      if status == 0 { return tt("auth.noNetwork") }
      switch code {
      case "23505": return tt("db.exists")
      case "23503": return tt("db.gone")
      case "23514": return tt("db.notAllowed")
      case "PGRST116": return tt("db.notFound")
      case "42501": return tt("db.noPermission")
      default: return tt("common.somethingWrong")
      }
    case .permission: return tt("db.noPermission")
    case .decoding: return tt("common.somethingWrong")
    case .notInTasks: return tt("auth.notInTasks")
    default: return t(error.message)
    }
  }

  func confirm(_ message: String, haptic: Haptic = .success, action: ToastAction? = nil) {
    toast = Toast(kind: .success, message: message, action: action, haptic: haptic)
  }
}

/// Face ID, Touch ID or the passcode.
enum Biometrics {
  static var isAvailable: Bool {
    LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
  }

  static var kind: LABiometryType {
    let context = LAContext()
    _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    return context.biometryType
  }

  static func authenticate(reason: String) async -> Bool {
    let context = LAContext()
    context.localizedFallbackTitle = String(localized: "Use Passcode")
    do {
      return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    } catch {
      return false
    }
  }
}

/// The time iOS gave to send changes once the app is put away, ended once.
@MainActor
private final class BackgroundSend {
  var task = UIBackgroundTaskIdentifier.invalid

  func end() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }
}
