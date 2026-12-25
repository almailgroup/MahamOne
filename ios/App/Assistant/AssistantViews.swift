import MahamKit
import SwiftUI
import UIKit

// The assistant on screen: its card on Today, the bar over the tabs, the
// daily report, and listening.

// MARK: The bar over the tabs

/// Over the tabs on every page: type or say what you need. While it takes
/// the person through the day, the next thing to do instead.
struct AssistantBar: View {
  let brain: AssistantBrain
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite
  @Environment(\.palette) private var palette

  var body: some View {
    if model.ai.guiding {
      AssistantGuideBar(brain: brain)
    } else {
      HStack(spacing: 0) {
        Button {
          Haptics.play(.open)
          model.ai.open()
        } label: {
          HStack(spacing: 10) {
            IconView(.sparkles, size: 18).foregroundStyle(palette.primary(600))
            Text(t("Ask or tell me what to do"))
              .font(.web(15))
              .foregroundStyle(palette.slate(600))
              .lineLimit(1)
              .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
          }
          .padding(.leading, 16)
          .frame(maxHeight: .infinity)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(t("AI assistant")))
        .accessibilityHint(Text(t("Ask or tell me what to do")))
        Button {
          model.ai.listen()
        } label: {
          Image(systemName: "mic.fill")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(palette.primary(600))
            .frame(width: 52)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(t("Speak to the assistant")))
        // VoiceOver stops talking once this is tapped: the microphone would hear it.
        .accessibilityAddTraits(.startsMediaSession)
      }
    }
  }
}

/// "Next: remind Blue Harbour to pay": do it, put it off, or stop.
private struct AssistantGuideBar: View {
  let brain: AssistantBrain
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite
  @Environment(\.palette) private var palette

  var body: some View {
    // While the company still downloads nothing is known yet, and what was put off is not done.
    let ready = AssistantDay.ready(model)
    let steps = ready ? AssistantDay.steps(model, suite) : []
    let later = ready ? AssistantDay.later(model, suite, shown: steps.count) : 0
    HStack(spacing: 4) {
      if let step = steps.first {
        VStack(alignment: .leading, spacing: 0) {
          Text(tp(steps.count, "Next · {count} left", "Next · {count} left"))
            .font(.web(11, .medium))
            .foregroundStyle(palette.slate(500))
          Text(step.title).font(.web(14, .semibold)).foregroundStyle(palette.slate(900)).lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        AssistantPill(step.button) { brain.perform(step) }
        Button(t("Later")) {
          Haptics.play(.tap)
          withAnimation(WebMotion.standard) { AssistantLater.shared.putOff(step) }
        }
        .font(.web(14, .medium))
        .foregroundStyle(palette.slate(600))
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .buttonStyle(.plain)
      } else if !ready {
        Text(t("Getting today’s report ready…")).font(.web(15, .medium)).foregroundStyle(palette.slate(600))
          .frame(maxWidth: .infinity, alignment: .leading)
      } else if later > 0 {
        Text(AssistantDay.summary(steps, later: later)).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
          .lineLimit(2)
          .minimumScaleFactor(0.8)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        IconView(.circleCheck, size: 18).foregroundStyle(RowTint.green.color(palette))
        Text(t("All done for today")).font(.web(15, .medium)).foregroundStyle(palette.slate(900))
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      Button {
        withAnimation(WebMotion.standard) { model.ai.guiding = false }
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(palette.slate(500))
          .frame(width: 34)
          .frame(maxHeight: .infinity)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(t("Stop guiding me")))
    }
    .padding(.leading, 16)
    .padding(.trailing, 4)
  }
}

/// A small filled button.
private struct AssistantPill: View {
  let title: String
  let action: () -> Void
  @Environment(\.palette) private var palette

  init(_ title: String, action: @escaping () -> Void) {
    self.title = title
    self.action = action
  }

  var body: some View {
    Button {
      Haptics.play(.press)
      action()
    } label: {
      Text(title)
        .font(.web(14, .semibold))
        .foregroundStyle(palette.onPrimary)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(palette.primarySolid, in: Capsule())
        .contentShape(Rectangle().inset(by: -6))
    }
    .buttonStyle(PressedScale())
  }
}

// MARK: Rows

/// Something to do: what and why, and the word of what a tap does.
struct AssistantStepRow: View {
  let step: AssistantStep
  let brain: AssistantBrain
  /// May be put off until tomorrow (hold it).
  var putsOff = false

  var body: some View {
    Button {
      Haptics.play(.tap)
      brain.perform(step)
    } label: {
      GroupedRowLabel(
        title: step.title, subtitle: step.detail, icon: step.icon, tint: step.tint, pill: step.button)
    }
    .buttonStyle(PressedFill(radius: 0, color: .slate(100)))
    .contextMenu {
      if putsOff {
        Button {
          AssistantLater.shared.putOff(step)
        } label: {
          Label(t("Remind me tomorrow"), systemImage: "clock")
        }
      }
    }
  }
}

private struct AssistantFactRow: View {
  let fact: AssistantFact
  let brain: AssistantBrain

  var body: some View {
    GroupedRow(
      fact.title, subtitle: fact.detail, value: fact.value, icon: fact.icon, tint: fact.tint,
      accessory: fact.path == nil ? .none : .chevron
    ) {
      if let path = fact.path { brain.perform(.path(path)) }
    }
  }
}

// MARK: Today's card

/// On Today: the greeting, how much there is to do, the first thing with its button, and the report.
struct AssistantCard: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite
  @Environment(ShellChrome.self) private var chrome
  @Environment(\.palette) private var palette

  var body: some View {
    let brain = AssistantBrain(model: model, router: router, suite: suite, chrome: chrome)
    let ready = AssistantDay.ready(model)
    let steps = ready ? AssistantDay.steps(model, suite) : []
    let later = ready ? AssistantDay.later(model, suite, shown: steps.count) : 0
    GroupedCard {
      HStack(alignment: .top, spacing: 12) {
        IconView(.sparkles, size: 18)
          .foregroundStyle(palette.onPrimary)
          .frame(width: NativeMetrics.icon, height: NativeMetrics.icon)
          .background(palette.primarySolid, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          Text(AssistantDay.greeting(model)).font(.web(17, .semibold)).foregroundStyle(palette.slate(900))
          Text(ready ? AssistantDay.summary(steps, later: later) : t("Getting today’s report ready…"))
            .font(.web(15))
            .foregroundStyle(palette.slate(600))
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
      .accessibilityElement(children: .combine)
      if let first = steps.first { AssistantStepRow(step: first, brain: brain, putsOff: true) }
      GroupedRow(t("Daily report")) { model.ai.openReport() }
    }
  }
}

// MARK: The daily report

/// The day: what to do next, each with its button, and the figures.
struct AssistantReport: View {
  let brain: AssistantBrain
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite
  @Environment(\.palette) private var palette
  @State private var cash: Int?
  @State private var all = false

  private static let first = 5

  var body: some View {
    let ready = AssistantDay.ready(model)
    let steps = ready ? AssistantDay.steps(model, suite) : []
    let later = ready ? AssistantDay.later(model, suite, shown: steps.count) : 0
    let facts = ready ? AssistantDay.facts(model, suite, cash: cash) : []
    let speaker = model.ai.speaker
    VStack(alignment: .leading, spacing: 24) {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text(AssistantDay.greeting(model))
            .font(.web(26, .bold))
            .foregroundStyle(palette.slate(900))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
          Text(ready ? AssistantDay.summary(steps, later: later) : t("Getting today’s report ready…"))
            .font(.web(17))
            .foregroundStyle(palette.slate(600))
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if ready {
          Button {
            Haptics.play(.tap)
            if speaker.speaking {
              speaker.stop()
            } else {
              speaker.speak(AssistantDay.spoken(model, facts: facts, steps: steps, later: later))
            }
          } label: {
            Image(systemName: speaker.speaking ? "stop.fill" : "speaker.wave.2.fill")
              .font(.system(size: 16, weight: .medium))
              .foregroundStyle(palette.primary(700))
              .frame(width: 44, height: 44)
              .background(palette.fill, in: Circle())
          }
          .buttonStyle(PressedScale())
          .accessibilityLabel(Text(speaker.speaking ? t("Stop") : t("Read it to me")))
        }
      }
      .padding(.horizontal, 4)
      if !ready {
        GroupedCard { DataLoadingRow() }
      } else {
        if !steps.isEmpty {
          VStack(spacing: 12) {
            GroupedSection(t("Do next")) {
              ForEach(all ? steps : Array(steps.prefix(Self.first))) { step in
                AssistantStepRow(step: step, brain: brain, putsOff: true)
              }
              if steps.count > Self.first && !all {
                GroupedRow(t("Show all {count}", ["count": "\(steps.count)"]), accessory: .none) {
                  withAnimation(WebMotion.standard) { all = true }
                }
              }
            }
            if steps.count > 1 {
              WebButton(t("Take me through them"), icon: .listChecks) { brain.perform(.guide) }
                .environment(\.webButtonFullWidth, true)
            }
          }
        }
        if !facts.isEmpty {
          GroupedSection(t("Today in figures")) {
            ForEach(facts) { AssistantFactRow(fact: $0, brain: brain) }
          }
        }
      }
    }
    .task(id: "\(model.one.companyId ?? "")#\(model.one.revision)#\(ready)") {
      guard ready, suite.access(.books).canOpen else { return }
      try? await Task.sleep(for: .milliseconds(cash == nil ? 250 : 900))
      guard !Task.isCancelled else { return }
      let now = await HomeMoney.cashPrepared(model.one)
      if !Task.isCancelled { cash = now }
    }
  }
}

/// What can be asked, to start with: figures, records and what the app can do.
struct AssistantSuggestions: View {
  let brain: AssistantBrain
  let path: String
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite

  var body: some View {
    GroupedSection(t("You can say"), note: note) {
      ForEach(questions, id: \.self) { question in
        GroupedRow(question, accessory: .none) { brain.perform(.ask(question)) }
      }
    }
  }

  private var questions: [String] {
    var all: [String] = []
    // On an invoice's or a client's page, what can be said of it comes first.
    let about = brain.subject(of: path)
    let edits = suite.access(.books).canEdit
    if let doc = about.document, doc.str("type") == "invoice" {
      if edits {
        // Money sentences only while something is left to pay on it.
        let status = doc.str("status")
        let open = (status == "sent" || status == "partial") && (doc.obj("totals")?.num("balance") ?? 0) > 0
        if open { all.append(t("Record a payment for this")) }
        all.append(t("Send it on WhatsApp"))
        if open { all.append(t("Remind them to pay")) }
      }
    } else if about.document == nil, about.contact != nil, !about.vendor, suite.access(.books).canOpen {
      all.append(t("What do they owe?"))
      if edits { all += [t("New invoice for them"), t("Send them their statement")] }
    }
    if suite.access(.books).canOpen { all.append(t("How much do clients owe me?")) }
    if suite.access(.books).canEdit { all += [t("Make a new invoice"), t("Remind late clients to pay")] }
    if suite.opensPeople { all.append(t("Who is on leave today?")) }
    if AIAssistant.available(model), let first = AIAssistant.context(suite, path: path).starters.first { all.append(first) }
    return all
  }

  private var note: String {
    AIAssistant.available(model)
      ? t(
        "Your records and figures are read on this iPhone. Other questions go to the AI service with only your words and the page you are on. Don’t type Civil IDs, IBANs or salaries."
      )
      : t("Your records and figures are read on this iPhone and never leave it for this.")
  }
}

/// An answer worked out on the phone, under its words: figures and what can be done.
struct AssistantReplyBody: View {
  let reply: AssistantReply
  let brain: AssistantBrain

  var body: some View {
    if reply.report {
      AssistantReport(brain: brain)
    } else {
      if !reply.facts.isEmpty {
        GroupedCard { ForEach(reply.facts) { AssistantFactRow(fact: $0, brain: brain) } }
      }
      if !reply.steps.isEmpty {
        GroupedCard { ForEach(reply.steps) { AssistantStepRow(step: $0, brain: brain) } }
      }
    }
  }
}

// MARK: Listening

/// Listening: what is heard as it is said, the language, and done.
struct AssistantListening: View {
  let voice: AssistantVoice
  /// Listens again, in the other language.
  let restart: () -> Void
  @Environment(\.palette) private var palette

  /// What is heard, or whether to speak yet.
  private var shown: String {
    if !voice.words.isEmpty { return Self.newest(voice.words) }
    return voice.ready ? t("Listening… say what you need") : t("One moment…")
  }

  /// The end of what was heard once it is long, so the newest words always show. It is cut about a
  /// line at a time: the rest doesn't move with every word.
  private static func newest(_ text: String) -> String {
    let most = 140
    let line = 40
    let over = text.count - most
    guard over > 0 else { return text }
    let rest = text.dropFirst((over + line - 1) / line * line)
    guard let space = rest.firstIndex(of: " ") else { return "…" + String(rest) }
    return "…" + String(rest[rest.index(after: space)...])
  }

  var body: some View {
    VStack(spacing: 20) {
      Text(shown)
        .font(.web(22, .semibold))
        .foregroundStyle(voice.words.isEmpty ? palette.slate(500) : palette.slate(900))
        .multilineTextAlignment(.center)
        .lineLimit(5)
        .truncationMode(.head)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, minHeight: 84)
        .contentTransition(.opacity)
        .animation(WebMotion.fade, value: shown)
      HStack(spacing: 12) {
        round("xmark", t("Cancel")) { voice.stop() }
        Spacer()
        Button {
          Haptics.play(.press)
          voice.done()
        } label: {
          Image(systemName: "checkmark")
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(palette.onPrimary)
            .frame(width: 68, height: 68)
            .background(palette.primarySolid, in: Circle())
        }
        .buttonStyle(PressedScale())
        .accessibilityLabel(Text(t("Done")))
        Spacer()
        Button {
          Haptics.play(.selection)
          voice.language = voice.other()
          restart()
        } label: {
          // The language it hears now; a tap changes to the other.
          Text(verbatim: voice.language == .arabic ? "عربي" : "EN")
            .font(.web(15, .semibold))
            .foregroundStyle(palette.primary(700))
            .frame(width: 52, height: 52)
            .background(palette.surface, in: Circle())
        }
        .buttonStyle(PressedScale())
        .accessibilityLabel(
          Text(voice.language == .arabic ? t("Listening in Arabic. Change to English") : t("Listening in English. Change to Arabic")))
        // It listens again at once: VoiceOver stays quiet, as for the microphone button.
        .accessibilityAddTraits(.startsMediaSession)
      }
      .padding(.horizontal, 24)
    }
    .padding(.horizontal, 20)
    .padding(.top, 24)
    .padding(.bottom, 16)
    // Its own ground, faded in at the top: nothing of the page shows through what is heard.
    .background {
      ZStack(alignment: .bottom) {
        VStack(spacing: 0) {
          LinearGradient(
            colors: [palette.grouped.opacity(0), palette.grouped], startPoint: .top, endPoint: .bottom
          )
          .frame(height: 56)
          palette.grouped
        }
        .padding(.top, -40)
        ListeningLight(voice: voice)
      }
      .ignoresSafeArea()
    }
  }

  private func round(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
    Button {
      Haptics.play(.tap)
      action()
    } label: {
      Image(systemName: symbol)
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(palette.slate(700))
        .frame(width: 52, height: 52)
        .background(palette.surface, in: Circle())
    }
    .buttonStyle(PressedScale())
    .accessibilityLabel(Text(name))
  }
}

/// The light behind listening: it swells with the voice.
private struct ListeningLight: View {
  let voice: AssistantVoice
  @Environment(\.palette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var began = Date()

  var body: some View {
    let tint = GlowTint(palette)
    // It shows that the voice is heard, so Low Power Mode draws it half as often instead of not at all.
    let pace: Double = ProcessInfo.processInfo.isLowPowerModeEnabled ? 1.0 / 30 : 1.0 / 60
    Group {
      if reduceMotion {
        LinearGradient(
          colors: [tint.color(warmth: 0, opacity: 0), tint.color(warmth: 0.2, opacity: tint.rest)], startPoint: .top,
          endPoint: .bottom)
      } else {
        TimelineView(.animation(minimumInterval: pace)) { timeline in
          Canvas { context, size in
            VoiceDrawing(tint: tint, time: timeline.date.timeIntervalSince(began), level: voice.level)
              .draw(&context, size: size)
          }
        }
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// One moment of listening: two soft lights that drift, and rows of dots that rise with the voice.
private struct VoiceDrawing {
  let tint: GlowTint
  let time: Double
  let level: Double

  func draw(_ context: inout GraphicsContext, size: CGSize) {
    guard size.width > 0, size.height > 0 else { return }
    let begin = min(1, time / 0.6)
    let swell = begin * (0.55 + 0.45 * level)
    for (side, warmth) in [(-1.0, 0.0), (1.0, 0.75)] {
      let reach = size.height * (0.7 + 0.35 * level)
      var light = context
      light.translateBy(
        x: size.width * (0.5 + side * 0.24 + 0.07 * sin(time * 0.9 + side)), y: size.height + 24)
      light.scaleBy(x: max(1, size.width * 0.7 / reach), y: 1)
      light.fill(
        Path(CGRect(x: -reach, y: -reach, width: reach * 2, height: reach)),
        with: .radialGradient(
          Gradient(colors: [
            tint.color(warmth: warmth, opacity: (tint.dark ? 0.42 : 0.24) * swell),
            tint.color(warmth: warmth, opacity: 0),
          ]), center: .zero, startRadius: 0, endRadius: reach))
    }
    let spacing = 8.0
    let columns = Int(size.width / spacing) + 1
    for row in 0..<9 {
      let height = Double(row) / 9
      var path = Path()
      for column in 0...columns {
        let x = Double(column) * spacing + (row % 2 == 0 ? 0 : spacing / 2)
        let across = x / size.width
        let wave = 0.5 + 0.5 * sin(across * 9 + time * 2.6 + sin(across * 4 - time * 1.4))
        let top = begin * (0.25 + 0.75 * level) * (0.35 + 0.65 * wave) * sin(.pi * min(1, max(0, across)))
        let power = min(1, max(0, (top - height) * 3))
        guard power > 0.05 else { continue }
        let dot = spacing * 0.6 * power.squareRoot()
        path.addEllipse(
          in: CGRect(x: x - dot / 2, y: size.height - (Double(row) + 0.8) * spacing - dot / 2, width: dot, height: dot))
      }
      context.fill(
        path, with: .color(tint.color(warmth: 0.6 * height, opacity: (tint.dark ? 0.55 : 0.4) * (1 - height * 0.7))))
    }
  }
}

/// Why it isn't listening, and what to do about it.
struct AssistantVoiceProblem: View {
  let voice: AssistantVoice
  @Environment(\.palette) private var palette

  var body: some View {
    if let problem = voice.problem {
      HStack(spacing: 10) {
        Image(systemName: "mic.slash").font(.system(size: 15, weight: .medium)).accessibilityHidden(true)
        Text(problem.words).font(.web(14)).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        if problem == .notAllowed, let settings = URL(string: UIApplication.openSettingsURLString) {
          Button(t("Settings")) { UIApplication.shared.open(settings) }
            .font(.web(14, .semibold))
            .buttonStyle(.plain)
            .foregroundStyle(palette.primary(700))
        }
        Button {
          voice.clearProblem()
        } label: {
          Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(t("Close")))
      }
      .foregroundStyle(palette[.amber(900)])
      .padding(.leading, 14)
      .padding(.trailing, 6)
      .padding(.vertical, 8)
      .background(palette[.amber(50)], in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
  }
}
