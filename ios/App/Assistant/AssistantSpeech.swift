import AVFoundation
import Foundation
import MahamKit
import Speech
import UIKit

// Hearing and speaking: Apple's own speech recognition, in English and
// Arabic, on this iPhone when it can (else by Apple, as the permission
// says), and its voices to read an answer aloud. No sound is kept, and none
// goes to Maham One or to the AI service: only the words, as if typed.

/// The microphone and the voice are opened and closed here, off the main thread: each takes a moment
/// and would hold the screen. In the order asked for, so closing one never silences the other.
private let audio = DispatchQueue(label: "com.almailgroup.mahamone.speech", qos: .userInitiated)

/// The language spoken to the assistant.
enum SpeechLanguage: String, Sendable, CaseIterable {
  case english = "en"
  case arabic = "ar"

  /// Kuwait's first where the iPhone knows it.
  private var wanted: [String] {
    switch self {
    case .english: ["en-GB", "en-US", "en-AE", "en-IN"]
    case .arabic: ["ar-KW", "ar-SA", "ar-AE", "ar-QA", "ar-EG"]
    }
  }

  /// The recognizer for it: one that works without sending anything first, then any there is.
  nonisolated func recognizer() -> SFSpeechRecognizer? {
    let known = Set(SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") })
    // The iPhone's own kind of the language first: the one it most likely has ready for dictation.
    let own = Locale.preferredLanguages.filter { $0.hasPrefix(rawValue + "-") }
    let locales = (own + wanted).filter { known.contains($0) }
    var found = locales.compactMap { SFSpeechRecognizer(locale: Locale(identifier: $0)) }
    if found.isEmpty, let any = SFSpeechRecognizer(locale: Locale(identifier: rawValue)) { found = [any] }
    return found.first { $0.supportsOnDeviceRecognition } ?? found.first
  }

  /// The best voice there is for it, by its identifier; of voices as good, the one wanted first.
  nonisolated func voice() -> String? {
    let known = AVSpeechSynthesisVoice.speechVoices().filter { voice in
      voice.language.hasPrefix(rawValue) && !voice.voiceTraits.contains(.isNoveltyVoice)
    }
    let quality = known.map { $0.quality.rawValue }.max() ?? 0
    let best = known.filter { $0.quality.rawValue == quality }
    for language in wanted {
      let voices = best.filter { $0.language == language }
      guard let first = voices.first else { continue }
      // The one iOS itself uses for the language, when it is among them.
      let usual = AVSpeechSynthesisVoice(language: language)?.identifier
      return voices.first { $0.identifier == usual }?.identifier ?? first.identifier
    }
    return best.first?.identifier ?? AVSpeechSynthesisVoice(language: wanted[0])?.identifier
  }
}

/// What listening tells the screen.
enum SpeechEvent: Sendable {
  case words(String)
  /// `quiet`: only nothing was heard, else it can't listen here (Dictation is off, say).
  case failed(quiet: Bool)
  /// The microphone was taken from under it (a headset plugged in, a call): nothing more is heard.
  case cut
}

/// One stretch of listening: the microphone into the recognizer, and what it
/// hears as a stream. Its callbacks come on Apple's own threads, so nothing
/// here belongs to the main one; the microphone is touched only on `audio`.
nonisolated final class SpeechListener: @unchecked Sendable {
  private let engine = AVAudioEngine()
  private let request = SFSpeechAudioBufferRecognitionRequest()
  private var task: SFSpeechRecognitionTask?
  private var recognizer: SFSpeechRecognizer?
  private let lock = NSLock()
  private var stopped = false
  private var tapped = false
  private var loud = 0.0
  private var local = false
  private var events: AsyncStream<SpeechEvent>.Continuation?
  /// What tells it that the microphone was taken away.
  private var watching: [any NSObjectProtocol] = []

  /// How loud it is now, 0 to 1, smoothed.
  var level: Double { lock.withLock { loud } }

  /// It is heard on this iPhone: no sound goes to Apple.
  var onDevice: Bool { lock.withLock { local } }

  /// Starts listening; `hints` are names likely to be said, given only to a recognizer on this iPhone.
  /// `onDevice` false lets Apple hear it, for when this iPhone turned out not to be able to.
  func start(_ language: SpeechLanguage, hints: [String], onDevice: Bool = true) async throws
    -> AsyncStream<SpeechEvent>
  {
    try await withCheckedThrowingContinuation { (opened: CheckedContinuation<AsyncStream<SpeechEvent>, any Error>) in
      audio.async {
        do {
          let events = try self.open(language, hints: hints, onDevice: onDevice)
          opened.resume(returning: events)
        } catch {
          opened.resume(throwing: error)
        }
      }
    }
  }

  private func open(_ language: SpeechLanguage, hints: [String], onDevice: Bool) throws -> AsyncStream<SpeechEvent> {
    guard let recognizer = language.recognizer(), recognizer.isAvailable else {
      // A language this iPhone can't hear by itself needs Apple, and so the internet.
      throw Connectivity.online ? SpeechProblem.unavailable : SpeechProblem.offline
    }
    self.recognizer = recognizer
    let session = AVAudioSession.sharedInstance()
    // Other sound stops while it listens, as for dictation, and comes back after.
    try session.setCategory(.record, mode: .measurement, options: [])
    // Else no tap is felt while it listens, nor that it has started to.
    try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
    try session.setActive(true, options: .notifyOthersOnDeactivation)
    request.shouldReportPartialResults = true
    request.taskHint = .dictation
    if onDevice, recognizer.supportsOnDeviceRecognition {
      request.requiresOnDeviceRecognition = true
      request.contextualStrings = Array(hints.prefix(100))
      lock.withLock { local = true }
    }
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    // No microphone (a simulator): putting a tap on it would crash.
    guard format.sampleRate > 0, format.channelCount > 0 else {
      end()
      throw SpeechProblem.unavailable
    }
    let (stream, events) = AsyncStream.makeStream(of: SpeechEvent.self)
    lock.withLock { self.events = events }
    nonisolated(unsafe) let request = self.request
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
      request.append(buffer)
      self?.heard(Self.loudness(buffer))
    }
    tapped = true
    task = recognizer.recognitionTask(with: request) { result, error in
      if let result {
        events.yield(.words(result.bestTranscription.formattedString))
        if result.isFinal { events.finish() }
      } else if let error {
        // Apple's codes for silence and for being stopped.
        let quiet = [203, 209, 216, 301, 1110].contains((error as NSError).code)
        events.yield(.failed(quiet: quiet))
        events.finish()
      }
    }
    events.onTermination = { [weak self] _ in self?.end() }
    engine.prepare()
    do {
      try engine.start()
    } catch {
      end()
      throw SpeechProblem.busy
    }
    watch()
    return stream
  }

  /// Watches for the microphone being taken away, so the screen doesn't go on waiting for words
  /// that can't come. Apple tells both on its own threads.
  private func watch() {
    let center = NotificationCenter.default
    let changed = center.addObserver(
      forName: NSNotification.Name.AVAudioEngineConfigurationChange, object: engine, queue: nil
    ) { [weak self] _ in
      guard let self else { return }
      // The engine is stopped before this is told. One told late, when it runs again, is no loss.
      audio.async {
        if self.tapped, !self.engine.isRunning { self.cut() }
      }
    }
    let interrupted = center.addObserver(
      forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
    ) { [weak self] note in
      let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
      if type == AVAudioSession.InterruptionType.began.rawValue { self?.cut() }
    }
    watching = [changed, interrupted]
  }

  private func cut() {
    let events = lock.withLock { self.events }
    events?.yield(.cut)
  }

  /// No more sound; what was heard so far is finished.
  func finish() {
    audio.async {
      self.engine.stop()
      self.request.endAudio()
    }
  }

  /// Everything off, the microphone given back. While it still opens, it is closed right after.
  func end() {
    lock.lock()
    let first = !stopped
    stopped = true
    let events = self.events
    lock.unlock()
    guard first else { return }
    events?.finish()
    audio.async { self.close() }
  }

  private func close() {
    for watcher in watching { NotificationCenter.default.removeObserver(watcher) }
    watching = []
    task?.cancel()
    task = nil
    if tapped { engine.inputNode.removeTap(onBus: 0) }
    tapped = false
    if engine.isRunning { engine.stop() }
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }

  private func heard(_ now: Double) {
    lock.withLock { loud += (now - loud) * (now > loud ? 0.5 : 0.15) }
  }

  private static func loudness(_ buffer: AVAudioPCMBuffer) -> Double {
    guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
    var sum: Float = 0
    for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
    let decibels = 10 * log10(Double(sum) / Double(buffer.frameLength) + 1e-10)
    return min(1, max(0, (decibels + 50) / 40))
  }

  /// Asks for the microphone and speech recognition, the first time.
  static func allowed() async -> Bool {
    let speech = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
      SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) }
    }
    guard speech else { return false }
    return await AVAudioApplication.requestRecordPermission()
  }
}

/// Why it can't listen: not in this language here, no internet for it, or the microphone is in use (a call).
enum SpeechProblem: Error { case unavailable, offline, busy }

/// Listening to the person, as the panel shows it.
@MainActor
@Observable
final class AssistantVoice {
  enum Problem: Equatable {
    case notAllowed, unavailable, offline, busy, nothingHeard

    /// Why it isn't listening, and what to do about it.
    var words: String {
      switch self {
      case .notAllowed: t("Allow the microphone and speech recognition for Maham One in Settings to speak to me.")
      case .unavailable:
        t("I can’t listen in this language on this iPhone. Check that Dictation is on in Settings, General, Keyboard.")
      case .offline: t("Connect to the internet to speak to me in this language.")
      case .busy: t("End the call or close what is using the microphone, then try again.")
      case .nothingHeard: t("I didn’t hear anything. Tap the microphone and try again.")
      }
    }
  }

  private(set) var listening = false
  /// The microphone is open: what is said before that isn't heard.
  private(set) var ready = false
  /// Permission was given: before it, its question comes up over the app, which is no reason to stop.
  private(set) var permitted = false
  private(set) var words = ""
  private(set) var problem: Problem?
  /// How loud it is; read only by the light while it listens, at each of its frames.
  var level: Double { listener?.level ?? previewLevel }
  @ObservationIgnored private var previewLevel = 0.0
  var language: SpeechLanguage {
    didSet { UserDefaults.standard.set(language.rawValue, forKey: Self.languageKey(LanguageStore.shared.isArabic)) }
  }

  @ObservationIgnored private var listener: SpeechListener?
  @ObservationIgnored private var run: Task<Void, Never>?
  /// Ends it at its longest time.
  @ObservationIgnored private var cap: Task<Void, Never>?
  /// It ran into its longest time.
  @ObservationIgnored private var capped = false
  /// It is being ended: by a pause, Done, its longest time or the microphone going.
  @ObservationIgnored private var closing = false

  /// Said, then this long without a word: that was all.
  private static let pause = Duration.milliseconds(1300)
  /// As much, when what was said is whole as it stands ("what is our profit?", "yes"): a new record
  /// may still be given its amount or its date.
  private static let shortPause = Duration.milliseconds(800)
  /// Nothing said at all.
  private static let patience = Duration.seconds(8)
  /// However much is still being said: in a room where others talk it would never end.
  private static let longest = Duration.seconds(30)

  init() { language = Self.remembered }

  /// Remembered apart for the app in English and in Arabic.
  private static func languageKey(_ arabic: Bool) -> String { "almail-assistant-speech:\(arabic ? "ar" : "en")" }

  private static var remembered: SpeechLanguage {
    let arabic = LanguageStore.shared.isArabic
    return UserDefaults.standard.string(forKey: languageKey(arabic)).flatMap(SpeechLanguage.init(rawValue:))
      ?? (arabic ? .arabic : .english)
  }

  /// Listens until the person stops talking, then hands over what was said. `capped`: it ran into
  /// its longest time or lost the microphone, so what was heard may not be all of it, or not the
  /// person's: that is for them to look at, not to be asked by itself.
  func start(hints: [String], heard: @escaping @MainActor (String, Bool) -> Void) {
    let before = run
    stop()
    listening = true
    // The app's language may have changed since the last time.
    let kept = Self.remembered
    if kept != language { language = kept }
    let language = self.language
    run = Task { [weak self] in
      // The one before gives the microphone back first.
      await before?.value
      guard await SpeechListener.allowed() else {
        if !Task.isCancelled { self?.fail(.notAllowed) }
        return
      }
      guard !Task.isCancelled, let self else { return }
      permitted = true
      // On this iPhone first. When that breaks before a word is heard (its language not ready,
      // say), once more with Apple hearing it, as the permission says.
      for onDevice in [true, false] {
        let listener = SpeechListener()
        let events: AsyncStream<SpeechEvent>
        do {
          events = try await listener.start(language, hints: hints, onDevice: onDevice)
        } catch {
          if !Task.isCancelled { fail(Self.problem(error)) }
          return
        }
        guard !Task.isCancelled else {
          listener.end()
          return
        }
        self.listener = listener
        ready = true
        if onDevice { Haptics.play(.start) }
        closing = false
        capped = false
        var ending = finishing(after: Self.patience)
        cap = Task { [weak self] in
          try? await Task.sleep(for: Self.longest)
          guard !Task.isCancelled, let self else { return }
          capped = true
          done()
        }
        var broken = false
        var cut = false
        for await event in events {
          switch event {
          case .words(let text):
            guard text != words, !text.isEmpty else { continue }
            words = text
            ending.cancel()
            ending = finishing(after: AssistantParser.isWhole(text) ? Self.shortPause : Self.pause)
          case .failed(let quiet): broken = !quiet
          case .cut:
            cut = true
            done()
          }
        }
        ending.cancel()
        cap?.cancel()
        listener.end()
        guard !Task.isCancelled, self.listener === listener else { return }
        self.listener = nil
        let said = words.trimmingCharacters(in: .whitespacesAndNewlines)
        // Broken by itself, not by being ended: this iPhone can't after all.
        let again = onDevice && listener.onDevice && broken && !closing && said.isEmpty && Connectivity.online
        if again {
          ready = false
          continue
        }
        if said.isEmpty {
          let cause: Problem = Connectivity.online ? .unavailable : .offline
          // Without its microphone it heard nothing: that says nothing about the language.
          fail(broken && !cut ? cause : .nothingHeard)
        } else {
          listening = false
          ready = false
          Haptics.play(.stop)
          heard(said, capped || cut)
        }
        return
      }
    }
  }

  /// Why the microphone didn't open; an error of Apple's own is another app or a call holding it.
  private static func problem(_ error: any Error) -> Problem {
    guard let known = error as? SpeechProblem else { return .busy }
    switch known {
    case .unavailable: return .unavailable
    case .offline: return .offline
    case .busy: return .busy
    }
  }

  private func finishing(after time: Duration) -> Task<Void, Never> {
    Task { [weak self] in
      try? await Task.sleep(for: time)
      if !Task.isCancelled { self?.done() }
    }
  }

  /// That was all: what was heard is used.
  func done() {
    // Ended already by a pause or by Done, it didn't run into its longest time.
    cap?.cancel()
    guard let listener else {
      stop()
      return
    }
    closing = true
    listener.finish()
    // The last words normally come within a moment; without them, what is there is used.
    Task {
      try? await Task.sleep(for: .milliseconds(600))
      listener.end()
    }
  }

  /// Stops and forgets what was heard. The run is kept: the next one waits for it to be over.
  func stop() {
    run?.cancel()
    cap?.cancel()
    capped = false
    listener?.end()
    listener = nil
    listening = false
    ready = false
    words = ""
    problem = nil
  }

  #if DEBUG
    /// Preview mode: as it looks while listening, without a microphone.
    func showPreview(_ text: String) {
      listening = true
      ready = true
      words = text
      previewLevel = 0.6
    }
  #endif

  func clearProblem() { problem = nil }

  private func fail(_ problem: Problem) {
    listener = nil
    listening = false
    ready = false
    self.problem = problem
    Haptics.play(.warning)
    // Said to VoiceOver too, after what it is saying: the sentence shows where it isn't looking.
    let spoken = NSAttributedString(string: problem.words, attributes: [.accessibilitySpeechQueueAnnouncement: true])
    UIAccessibility.post(notification: .announcement, argument: spoken)
  }

  /// The other language, listening again in it.
  func other() -> SpeechLanguage { language == .english ? .arabic : .english }
}

/// Reads answers aloud.
@MainActor
@Observable
final class AssistantSpeaker: NSObject, AVSpeechSynthesizerDelegate {
  private(set) var speaking = false
  @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
  /// What is being read, or is about to be.
  @ObservationIgnored private var current: AVSpeechUtterance?

  override init() {
    super.init()
    synthesizer.delegate = self
  }

  /// Whether most of its letters are Arabic: a name or two in the other language don't change the voice.
  static func mostlyArabic(_ text: String) -> Bool {
    var arabic = 0
    var latin = 0
    for scalar in text.unicodeScalars {
      if (0x0600...0x06FF).contains(scalar.value) {
        arabic += 1
      } else if scalar.isASCII && scalar.properties.isAlphabetic {
        latin += 1
      }
    }
    return arabic == latin ? LanguageStore.shared.isArabic : arabic > latin
  }

  /// Reads it with an Arabic or an English voice; the phone's own words are in the app's language.
  func speak(_ text: String, arabic: Bool = LanguageStore.shared.isArabic) {
    stop()
    guard !text.isEmpty else { return }
    let utterance = AVSpeechUtterance(string: text)
    current = utterance
    speaking = true
    Task {
      let voice = await Self.open(arabic ? .arabic : .english)
      // Stopped meanwhile, or something else is read now.
      guard current === utterance else { return }
      utterance.voice = voice.flatMap { AVSpeechSynthesisVoice(identifier: $0) }
      synthesizer.speak(utterance)
    }
  }

  func stop() {
    guard speaking else { return }
    synthesizer.stopSpeaking(at: .immediate)
    ended()
  }

  private func ended() {
    current = nil
    speaking = false
    Self.close()
  }

  /// The iPhone's sound made ready for reading, and the voice to read with.
  private nonisolated static func open(_ language: SpeechLanguage) async -> String? {
    await withCheckedContinuation { (opened: CheckedContinuation<String?, Never>) in
      audio.async {
        let session = AVAudioSession.sharedInstance()
        // Music goes quieter under it; another app's talking stops, and comes back after.
        try? session.setCategory(
          .playback, mode: .spokenAudio, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        opened.resume(returning: language.voice())
      }
    }
  }

  private nonisolated static func close() {
    audio.async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    let finished = ObjectIdentifier(utterance)
    Task { @MainActor in
      // Not one read before it.
      guard let current = self.current, ObjectIdentifier(current) == finished else { return }
      self.ended()
    }
  }
}

extension AIMarkdown {
  /// An answer as it is read aloud: its words, without Markdown's signs or a link's address.
  static func spoken(_ source: String) -> String {
    blocks(source).flatMap { lines(of: $0) }.joined(separator: "\n")
  }

  private static func lines(of block: Block) -> [String] {
    switch block {
    case .paragraph(let text), .quote(let text): return [words(text.joined(separator: "\n"))]
    case .heading(let line): return [words(line)]
    case .list(_, _, let items): return items.flatMap { lines(of: $0) }
    case .code(let code): return [code]
    case .table(let head, let rows):
      return ([head] + rows).map { row in row.map { words($0) }.joined(separator: ", ") }
    case .rule: return []
    }
  }

  private static func lines(of item: ListItem) -> [String] {
    [words(item.text)] + item.children.flatMap { lines(of: $0) }
  }

  private static func words(_ line: String) -> String { words(inline(line)) }

  private static func words(_ pieces: [Inline]) -> String {
    pieces.map { piece -> String in
      switch piece {
      case .text(let text), .code(let text): return text
      case .link(_, let children), .strong(let children), .em(let children): return words(children)
      }
    }.joined()
  }
}
