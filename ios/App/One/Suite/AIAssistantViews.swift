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

  /// `accessKey(role, permissions)`: the role and the owner's limits on the
  /// person, in a fixed order, as one comparable text; nil while not known.
  static func accessKey(known: Bool, role: MemberRole?, limits: [String: String]) -> String? {
    guard known else { return nil }
    let sorted = limits.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
    return "\(role?.rawValue ?? "")|\(sorted)"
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
    let owner = "\(model.one.userId ?? ""):\(model.one.companyId ?? "")"
    let access = AIAssistant.accessKey(known: suite.roleKnown, role: suite.role, limits: model.one.myLimits)
    let available = AIAssistant.available(model)
    content
      // ⌘J opens it too, as Ctrl J or ⌘J does on the web (a keyboard on an iPad or iPhone).
      .background {
        if available {
          Button(t("Ask AI")) { ai.open() }
            .keyboardShortcut("j", modifiers: .command)
            .opacity(0)
            .accessibilityHidden(true)
        }
      }
      .sheet(isPresented: $ai.isOpen) {
        Group {
          AIAssistantPanel(path: router.currentPath)
            .environment(model)
            .environment(router)
            .environment(suite)
            .presentationDragIndicator(.visible)
        }
        .ownPage()
      }
      .task(id: "\(owner) \(access ?? "")") {
        if model.one.userId != nil { ai.claim(owner, access: access) } else { ai.forget() }
      }
      .onChange(of: available, initial: true) { _, on in
        // Not while the company is still opening (its link not read yet).
        if !on && model.one.syncState != nil { ai.forget() }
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
          // Offline, nothing is asked (`disabled={!online}`).
          .disabled(!OnlineStatus.shared.online)
          .opacity(OnlineStatus.shared.online ? 1 : 0.5)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel(Text(t("Suggested questions")))
    }
  }

  private func composer(system: String) -> some View {
    @Bindable var ai = model.ai
    let online = OnlineStatus.shared.online
    return VStack(spacing: 8) {
      if !online {
        // The web's amber notice above the box while the device is offline.
        HStack(spacing: 8) {
          IconView(.wifiOff, size: 16)
          Text(t("The AI assistant needs an internet connection.")).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
        }
        .font(.web(14))
        .foregroundStyle(palette[.amber(900)])
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette[.amber(50)], in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
      }
      HStack(alignment: .bottom, spacing: 8) {
        TextField(t("Ask how to do something in Maham One…"), text: $ai.draft, axis: .vertical)
          .font(.web(16))
          .lineLimit(1...6)
          .focused($typing)
          .submitLabel(.send)
          .onSubmit { ask(ai.draft, system: system) }
          // `maxLength`, counted as the browser counts (UTF-16 units: a vowel mark is one).
          .onChange(of: ai.draft) { _, text in
            if text.utf16.count > AIConfig.maxQuestionLength {
              // Cut between whole characters, so an emoji is never split in half.
              var kept = ""
              var units = 0
              for character in text {
                units += character.utf16.count
                if units > AIConfig.maxQuestionLength { break }
                kept.append(character)
              }
              ai.draft = kept
            }
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .accessibilityLabel(Text(t("Your question")))
        if ai.answering {
          WebButton(icon: .square, label: t("Stop"), variant: .outline, size: .icon) { ai.stop() }
        } else {
          WebButton(icon: .arrowUp, label: t("Send"), size: .icon) { ask(ai.draft, system: system) }
            .disabled(ai.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !online)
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
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !ai.answering, Connectivity.online
    else { return }
    ai.send(
      text, system: system, known: model.one.aiKnownValues,
      language: LanguageStore.shared.isArabic ? .ar : .en, auth: model.services?.auth)
    ai.draft = ""
  }

  private func retry(_ id: String, _ system: String) {
    model.ai.retry(id, system: system, known: model.one.aiKnownValues, auth: model.services?.auth)
  }

  /// A link in an answer: a page of Maham One opens here; nothing opens the website.
  private func follow(_ url: URL) -> OpenURLAction.Result {
    if MahamLinks.isTasks(url) {
      dismiss()
      // The exact page of Maham Tasks, in the app (as a company link opens it).
      suite.tasksLink = url.path + (url.query.map { "?" + $0 } ?? "")
      suite.department = .tasks
      return .handled
    }
    if let path = MahamLinks.path(url) {
      dismiss()
      router.push(path: path)
      return .handled
    }
    // Another of Maham's sites never opens the website; another https site opens in the browser.
    if MahamLinks.isMaham(url) { return .discarded }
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
          AIAnswerMarkdown(text: turn.text)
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

/// The answer's Markdown (`Markdown`, src/features/ai/markdown.tsx), read
/// by MahamKit's `AIMarkdown` as the web reads it: paragraphs with their
/// line breaks, headings, lists (nested, numbered from where they start),
/// quotes, tables, rules and code; bold, italics, code and https links inline.
private struct AIAnswerMarkdown: View {
  let text: String
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(Array(AIMarkdown.blocks(text).enumerated()), id: \.offset) { _, block in
        blockView(block)
      }
    }
    .font(.web(14))
    .foregroundStyle(palette.slate(800))
    .textSelection(.enabled)
  }

  @ViewBuilder
  private func blockView(_ block: AIMarkdown.Block) -> some View {
    switch block {
    case .heading(let line):
      Text(inline(line)).font(.web(14, .semibold)).foregroundStyle(palette.slate(900)).autoDirection(line)
    case .paragraph(let lines):
      Text(inline(lines.joined(separator: "\n"))).autoDirection(lines.first ?? "")
    case .list(let ordered, let start, let items):
      AIListView(items: items, ordered: ordered, start: start)
    case .code(let code):
      ScrollView(.horizontal, showsIndicators: false) {
        Text(verbatim: code)
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(palette.slate(800))
          .padding(12)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.slate(100), in: RoundedRectangle(cornerRadius: 8))
      .environment(\.layoutDirection, .leftToRight)
    case .quote(let lines):
      Text(inline(lines.joined(separator: "\n")))
        .foregroundStyle(palette.slate(600))
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(palette.slate(200)).frame(width: 2) }
        .autoDirection(lines.first ?? "")
    case .table(let head, let rows):
      ScrollView(.horizontal, showsIndicators: false) {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
          GridRow {
            ForEach(Array(head.enumerated()), id: \.offset) { _, cell in
              Text(inline(cell)).font(.web(12, .semibold)).padding(.horizontal, 8).padding(.vertical, 6)
            }
          }
          // A line under each row, across every column.
          Rectangle().fill(palette.slate(200)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
          ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            GridRow {
              ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                Text(inline(cell)).font(.web(12)).padding(.horizontal, 8).padding(.vertical, 6)
              }
            }
            Rectangle().fill(palette.slate(100)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
          }
        }
      }
      .autoDirection(head.first ?? "")
    case .rule:
      Rectangle().fill(palette.slate(200)).frame(height: 1)
    }
  }

  private func inline(_ line: String) -> AttributedString {
    AIAnswerInline.string(AIMarkdown.inline(line), link: palette.primary(700), code: palette.slate(100))
  }
}

/// A list and the lists in its items: bullets, or numbers from where it starts.
private struct AIListView: View {
  let items: [AIMarkdown.ListItem]
  let ordered: Bool
  var start = 1
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(Array(items.enumerated()), id: \.offset) { index, item in
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(verbatim: ordered ? "\(start + index)." : "•")
            .foregroundStyle(palette.slate(500))
            .monospacedDigit()
            .frame(minWidth: 14, alignment: .trailing)
          VStack(alignment: .leading, spacing: 4) {
            Text(AIAnswerInline.string(AIMarkdown.inline(item.text), link: palette.primary(700), code: palette.slate(100)))
            if let first = item.children.first {
              AIListView(items: item.children, ordered: first.ordered)
            }
          }
        }
      }
    }
    .autoDirection(items.first?.text ?? "")
  }
}

/// Inline pieces as one attributed text: bold, italics, code, and links that
/// open (https only; others are their text).
private enum AIAnswerInline {
  static func string(_ pieces: [AIMarkdown.Inline], link: Color, code: Color) -> AttributedString {
    var out = AttributedString()
    for piece in pieces { out += string(piece, link: link, code: code) }
    return out
  }

  private static func string(_ piece: AIMarkdown.Inline, link: Color, code: Color) -> AttributedString {
    switch piece {
    case .text(let text):
      return AttributedString(text)
    case .code(let text):
      var part = AttributedString(text)
      part.inlinePresentationIntent = .code
      part.backgroundColor = code
      return part
    case .link(let href, let children):
      var part = string(children, link: link, code: code)
      if let href, let url = URL(string: href) {
        part.link = url
        part.foregroundColor = link
        part.underlineStyle = Text.LineStyle.single
      }
      return part
    case .strong(let children):
      var part = string(children, link: link, code: code)
      for run in part.runs {
        let intent = run.inlinePresentationIntent ?? []
        part[run.range].inlinePresentationIntent = intent.union(.stronglyEmphasized)
      }
      return part
    case .em(let children):
      var part = string(children, link: link, code: code)
      for run in part.runs {
        let intent = run.inlinePresentationIntent ?? []
        part[run.range].inlinePresentationIntent = intent.union(.emphasized)
      }
      return part
    }
  }
}

extension View {
  /// `dir="auto"`: the first strong letter of the text decides the direction.
  fileprivate func autoDirection(_ text: String) -> some View {
    environment(\.layoutDirection, AIAnswerDirection.arabic(text) ? .rightToLeft : .leftToRight)
  }
}

private enum AIAnswerDirection {
  static func arabic(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
      if (0x0600...0x06FF).contains(scalar.value) || (0x0750...0x077F).contains(scalar.value) { return true }
      if CharacterSet.letters.contains(scalar) { return false }
    }
    return false
  }
}
