import MahamKit
import SwiftUI
import UIKit

// The AI assistant on every page (src/features/ai/assistant.tsx and
// assistant-panel.tsx): the Ask AI button and its panel, for companies kept
// in the cloud once the owner or an admin turned it on. It is sent only what
// is typed, the app and page the person is on, their role and the app's
// language, never a record; ID numbers, IBANs and the like are hidden first.

enum AIAssistant {
  /// `useAiAvailability() === 'on'`: the company's switch on, kept in the
  /// cloud, shared with this person and they signed in to it.
  @MainActor
  static func available(_ model: AppModel) -> Bool {
    let one = model.one
    guard let link = one.syncState, let userId = one.userId, link.userId == userId, link.status != .removed else {
      return false
    }
    return one.company?["ai"]?["on"] == .bool(true)
  }

  /// `useAiContext()`: the system instruction, where the person is and the questions to start with.
  @MainActor
  static func context(_ suite: SuiteState, path: String) -> AIContext.PageContext {
    let current = suite.currentApp(path: path)
    let open = suite.visibleApps
    return AIContext.pageContext(
      pathname: PathMatch.pathOnly(path), current: guide(current, suite), open: open.map { guide($0, suite) },
      settings: SuSettings.items.map { (path: $0.path, label: $0.label) },
      language: LanguageStore.shared.isArabic ? .ar : .en, role: suite.role, translate: { t($0) })
  }

  /// An app's sidebar as this company shows it (`GuideApp`).
  @MainActor
  private static func guide(_ app: SuiteApp, _ suite: SuiteState) -> AIGuideApp {
    let nav = app.visibleNav(suite.flags).map { entry -> AIGuideEntry in
      switch entry {
      case .link(let link): return .link(AIGuideLink(to: link.to, label: link.label, end: link.end))
      case .group(let group):
        return .group(label: group.label, children: group.children.map { AIGuideLink(to: $0.to, label: $0.label) })
      }
    }
    return AIGuideApp(
      id: AIAppId(rawValue: app.id.rawValue) ?? .books, name: app.name, nameAr: app.nameAr, nav: nav,
      footer: app.footer.map { AIGuideLink(to: $0.to, label: $0.label, end: $0.end) })
  }

  /// `hiddenLine(kind, count)`: "1 ID number was hidden before sending".
  static func hiddenLine(_ kind: AIHiddenKind, _ count: Int) -> String {
    switch kind {
    case .id: tp(count, "{count} ID number was hidden before sending", "{count} ID numbers were hidden before sending")
    case .iban: tp(count, "{count} IBAN was hidden before sending", "{count} IBANs were hidden before sending")
    case .account:
      tp(count, "{count} account number was hidden before sending", "{count} account numbers were hidden before sending")
    case .phone:
      tp(count, "{count} phone number was hidden before sending", "{count} phone numbers were hidden before sending")
    case .email:
      tp(count, "{count} email address was hidden before sending", "{count} email addresses were hidden before sending")
    case .number:
      tp(count, "{count} long number was hidden before sending", "{count} long numbers were hidden before sending")
    }
  }

  /// `aiErrorMessage(error)`.
  static func message(_ error: Error?) -> String {
    let (key, vars) = AIError.messageKey(for: error ?? AIError(.internal))
    return t(key, vars)
  }
}

/// Ask AI, at the bottom corner on the end side, above the tab bar.
struct AskAIButton: View {
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    if AIAssistant.available(model) && !model.ai.isOpen {
      Button {
        Haptics.play(.tap)
        model.ai.open()
      } label: {
        HStack(spacing: 8) {
          IconView(.sparkles, size: 20).foregroundStyle(palette.primary(600))
          Text(t("Ask AI")).font(.web(14, .semibold)).foregroundStyle(palette.primary(700))
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(palette.surface, in: Capsule())
        .overlay(Capsule().stroke(palette.slate(900).opacity(0.1), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.18), radius: 14, y: 8)
      }
      .buttonStyle(.plain)
      .transition(.scale.combined(with: .opacity))
    }
  }
}

/// The panel over the shell, and whose conversation it is: another person,
/// company or role forgets it, and so does the switch turned off.
struct AIAssistantHost: ViewModifier {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite

  func body(content: Content) -> some View {
    @Bindable var ai = model.ai
    let owner = "\(model.one.userId ?? ""):\(model.one.companyId ?? ""):\(suite.role?.rawValue ?? "")"
    let available = AIAssistant.available(model)
    content
      .sheet(isPresented: $ai.isOpen) {
        AIAssistantPanel(path: router.currentPath)
          .environment(model)
          .environment(router)
          .environment(suite)
          .presentationDragIndicator(.visible)
      }
      .task(id: owner) {
        if model.one.userId != nil { ai.claim(owner) } else { ai.forget() }
      }
      .onChange(of: available) { _, on in
        if !on { ai.forget() }
      }
  }
}

/// The panel: the conversation, the questions to start with, and the box.
struct AIAssistantPanel: View {
  let path: String
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(SuiteState.self) private var suite
  @Environment(\.palette) private var palette
  @Environment(\.dismiss) private var dismiss
  @FocusState private var typing: Bool
  @State private var known: [AIKnownValue]?

  var body: some View {
    let ai = model.ai
    let context = AIAssistant.context(suite, path: path)
    VStack(spacing: 0) {
      header(context.place.page, empty: ai.turns.isEmpty)
      Divider().overlay(palette.slate(100))
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if ai.turns.isEmpty {
              welcome(context.starters)
            } else {
              ForEach(ai.turns) { turn in
                AITurnView(turn: turn, answering: ai.answering) { retry(turn.id, context.system) }
              }
            }
            Color.clear.frame(height: 1).id("end")
          }
          .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: ai.turns.last?.text) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        .onChange(of: ai.turns.count) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
      }
      Divider().overlay(palette.slate(100))
      composer(system: context.system)
    }
    .background(palette.surface)
    .environment(\.openURL, OpenURLAction { url in follow(url) })
    .task { known = model.one.aiKnownValues }
  }

  private func header(_ page: String, empty: Bool) -> some View {
    HStack(spacing: 8) {
      IconView(.sparkles, size: 16)
        .foregroundStyle(palette.primary(700))
        .frame(width: 32, height: 32)
        .background(palette.primary(50), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        Text(t("AI assistant")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
        Text(page).font(.web(12)).foregroundStyle(palette.slate(500)).lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      WebButton(t("New chat"), icon: .squarePen, variant: .ghost, size: .sm) { model.ai.newChat() }
        .disabled(empty)
      WebButton(icon: .x, label: t("Close"), variant: .ghost, size: .iconSmall) { dismiss() }
    }
    .padding(.leading, 16)
    .padding(.trailing, 8)
    .padding(.vertical, 10)
  }

  private func welcome(_ starters: [String]) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 6) {
        Text(t("Ask how to do something in Maham One.")).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
        Text(
          t(
            "The assistant sees only what you type and the page you are on, not your records. Don’t type Civil IDs, IBANs or salaries."
          )
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(500))
        .fixedSize(horizontal: false, vertical: true)
      }
      VStack(spacing: 8) {
        ForEach(starters, id: \.self) { question in
          Button {
            Haptics.play(.tap)
            ask(question, system: AIAssistant.context(suite, path: path).system)
          } label: {
            Text(question)
              .font(.web(14))
              .foregroundStyle(palette.slate(700))
              .multilineTextAlignment(.leading)
              .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
              .padding(.horizontal, 12)
              .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.slate(200), lineWidth: 1))
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel(Text(t("Suggested questions")))
    }
  }

  private func composer(system: String) -> some View {
    @Bindable var ai = model.ai
    return VStack(spacing: 8) {
      HStack(alignment: .bottom, spacing: 8) {
        TextField(t("Ask how to do something in Maham One…"), text: $ai.draft, axis: .vertical)
          .font(.web(16))
          .lineLimit(1...6)
          .focused($typing)
          .submitLabel(.send)
          .onSubmit { ask(ai.draft, system: system) }
          .onChange(of: ai.draft) { _, text in
            if text.count > AIConfig.maxQuestionLength { ai.draft = String(text.prefix(AIConfig.maxQuestionLength)) }
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .accessibilityLabel(Text(t("Your question")))
        if ai.answering {
          WebButton(icon: .square, label: t("Stop"), variant: .outline, size: .icon) { ai.stop() }
        } else {
          WebButton(icon: .arrowUp, label: t("Send"), size: .icon) { ask(ai.draft, system: system) }
            .disabled(ai.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      .padding(6)
      .background(palette.slate(50), in: RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.slate(200), lineWidth: 1))
      Text(t("AI can make mistakes. Check important answers."))
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
    }
    .padding(.horizontal, 12)
    .padding(.top, 12)
    .padding(.bottom, 8)
  }

  private func ask(_ text: String, system: String) {
    let ai = model.ai
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !ai.answering else { return }
    ai.send(
      text, system: system, known: known ?? model.one.aiKnownValues,
      language: LanguageStore.shared.isArabic ? .ar : .en, auth: model.services?.auth)
    ai.draft = ""
  }

  private func retry(_ id: String, _ system: String) {
    model.ai.retry(id, system: system, known: known ?? model.one.aiKnownValues, auth: model.services?.auth)
  }

  /// A link in an answer: a page of Maham One opens here; nothing opens the website.
  private func follow(_ url: URL) -> OpenURLAction.Result {
    let host = url.host?.lowercased() ?? ""
    if url.scheme == nil || host == "mahamone.com" || host.hasSuffix(".mahamone.com") {
      var path = url.fragment.map { $0.hasPrefix("/") ? $0 : "/" + $0 } ?? url.path
      if path.isEmpty { path = "/" }
      if let query = url.query, url.fragment == nil { path += "?" + query }
      dismiss()
      router.push(path: path)
      return .handled
    }
    return url.scheme == "https" ? .systemAction : .discarded
  }
}

/// A question as it was sent, or an answer as it is written.
private struct AITurnView: View {
  let turn: AIChat.Turn
  let answering: Bool
  let onRetry: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    if turn.role == .user {
      VStack(alignment: .trailing, spacing: 4) {
        Text(turn.text)
          .font(.web(14))
          .foregroundStyle(palette.onPrimary)
          .padding(.horizontal, 14)
          .padding(.vertical, 8)
          .background(palette.primarySolid, in: UnevenRoundedRectangle(
            topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 6, topTrailingRadius: 16))
          .frame(maxWidth: 300, alignment: .trailing)
        if let hidden = turn.hidden {
          let lines = AIPrivacy.hiddenKinds.compactMap { kind -> String? in
            guard let count = hidden[kind], count > 0 else { return nil }
            return AIAssistant.hiddenLine(kind, count)
          }
          if !lines.isEmpty {
            HStack(alignment: .top, spacing: 6) {
              IconView(.eyeOff, size: 14)
              Text(lines.joined(separator: "\n"))
            }
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    } else {
      VStack(alignment: .leading, spacing: 8) {
        if !turn.text.isEmpty {
          AIMarkdown(text: turn.text)
        } else if turn.status == .streaming {
          HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(t("Writing the answer…")).font(.web(14)).foregroundStyle(palette.slate(500))
          }
        }
        if turn.status == .error {
          VStack(alignment: .leading, spacing: 8) {
            Text(AIAssistant.message(turn.error)).font(.web(14)).foregroundStyle(palette[.red(800)])
            WebButton(t("Try again"), icon: .rotateCcw, variant: .outline, size: .xs, action: onRetry)
              .disabled(answering)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(palette[.red(50)], in: RoundedRectangle(cornerRadius: 8))
        }
        if turn.status == .stopped {
          HStack(spacing: 8) {
            Text(t("Stopped")).font(.web(12)).foregroundStyle(palette.slate(500))
            WebButton(t("Try again"), icon: .rotateCcw, variant: .ghost, size: .xs, action: onRetry)
              .disabled(answering)
          }
        }
        if !turn.text.isEmpty && (turn.status == .done || turn.status == .stopped) {
          WebButton(t("Copy"), icon: .copy, variant: .ghost, size: .xs) {
            UIPasteboard.general.string = turn.text
            model.confirm(t("Copied"))
          }
          .padding(.leading, -8)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

/// The answer's Markdown (src/features/ai/markdown.tsx): paragraphs,
/// headings, lists and code, with bold, italics, code and links inline.
private struct AIMarkdown: View {
  let text: String
  @Environment(\.palette) private var palette

  private enum Block: Hashable {
    case heading(String)
    case paragraph(String)
    case bullet(String)
    case numbered(String, String)
    case code(String)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
        switch block {
        case .heading(let line):
          Text(inline(line)).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
        case .paragraph(let line):
          Text(inline(line)).font(.web(14)).foregroundStyle(palette.slate(800))
        case .bullet(let line):
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "•").foregroundStyle(palette.slate(500))
            Text(inline(line)).foregroundStyle(palette.slate(800))
          }
          .font(.web(14))
        case .numbered(let number, let line):
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: number + ".").foregroundStyle(palette.slate(500)).monospacedDigit()
            Text(inline(line)).foregroundStyle(palette.slate(800))
          }
          .font(.web(14))
        case .code(let code):
          Text(verbatim: code)
            .font(.system(size: 13, design: .monospaced))
            .foregroundStyle(palette.slate(800))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.slate(50), in: RoundedRectangle(cornerRadius: 8))
        }
      }
    }
    .textSelection(.enabled)
    .environment(\.layoutDirection, Self.arabic(text) ? .rightToLeft : .leftToRight)
  }

  /// `dir="auto"`: the first strong letter decides.
  private static func arabic(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
      if (0x0600...0x06FF).contains(scalar.value) || (0x0750...0x077F).contains(scalar.value) { return true }
      if CharacterSet.letters.contains(scalar) { return false }
    }
    return false
  }

  private var blocks: [Block] {
    var out: [Block] = []
    var paragraph: [String] = []
    var code: [String]?
    func flush() {
      if !paragraph.isEmpty { out.append(.paragraph(paragraph.joined(separator: " "))) }
      paragraph = []
    }
    for raw in text.components(separatedBy: "\n") {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("```") {
        if let lines = code {
          out.append(.code(lines.joined(separator: "\n")))
          code = nil
        } else {
          flush()
          code = []
        }
        continue
      }
      if code != nil {
        code?.append(raw)
        continue
      }
      if line.isEmpty {
        flush()
      } else if let heading = line.firstMatch(of: #/^#{1,6}\s+(.+)$/#) {
        flush()
        out.append(.heading(String(heading.1)))
      } else if let item = line.firstMatch(of: #/^[-*•]\s+(.+)$/#) {
        flush()
        out.append(.bullet(String(item.1)))
      } else if let item = line.firstMatch(of: #/^(\d{1,3})[.)]\s+(.+)$/#) {
        flush()
        out.append(.numbered(String(item.1), String(item.2)))
      } else {
        paragraph.append(line)
      }
    }
    if let lines = code { out.append(.code(lines.joined(separator: "\n"))) }
    flush()
    return out
  }

  private func inline(_ line: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: line, options: options)) ?? AttributedString(line)
  }
}
