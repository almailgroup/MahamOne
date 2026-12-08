import MahamKit
import SwiftUI

/// The guide asked for from search (`/dashboard?guide=1`): shown even with every step done,
/// until Home is left.
@MainActor
@Observable
final class TasksGuideAsk {
  static let shared = TasksGuideAsk()
  var asked = false
}

/// "Getting started" (getting-started.tsx): the steps for the person's role,
/// each done by what is true or ticked on this iPhone, until all are done or
/// the guide is hidden.
struct TasksGuideCard: View {
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var ticked: Set<String> = []
  @State private var hidden = true
  @State private var telegramLinked = false

  private var userId: String { model.tasks.me?.id ?? "" }
  // The website's storage names, per person.
  private var tickedKey: String { "almail-guide-ticked:\(userId)" }
  private var hiddenKey: String { "almail-guide-hidden:\(userId)" }

  var body: some View {
    let role = model.tasks.me?.role ?? .member
    let facts = TasksGuide.Facts(
      telegramLinked: telegramLinked, twoStep: model.session?.signedInWithSecondStep ?? false,
      holidays: model.tasks.holidays.count, teamSize: model.tasks.team.count, projects: model.tasks.projects.count)
    let items = TasksGuide.items(role: role, facts: facts, ticked: ticked)
    let done = items.filter(\.done).count
    // A stack, not a Group: an empty Group never appears, and its task would never run.
    VStack(spacing: 0) {
      if !hidden && (done < items.count || TasksGuideAsk.shared.asked) {
        Card {
          CardHeader(
            tt("guide.title"),
            description: tt("guide.intro.\(role.rawValue)") + " "
              + tt("guide.progress", ["done": String(done), "total": String(items.count)])
          ) {
            WebButton(icon: .x, label: tt("guide.hide")) { hide() }
          }
          VStack(alignment: .leading, spacing: 12) {
            ForEach(items, id: \.step) { item in row(item) }
          }
          .padding(16)
        }
      }
    }
    // Read again when the search's "Getting started guide" brings it back.
    .task(id: "\(userId)-\(router.reloadTick)") { await load() }
    .onDisappear { TasksGuideAsk.shared.asked = false }
  }

  private func row(_ item: TasksGuide.Item) -> some View {
    let step = item.step.rawValue
    return HStack(alignment: .top, spacing: 10) {
      Button {
        Haptics.play(item.done ? .change : .success)
        toggle(step)
      } label: {
        IconView(item.done ? .circleCheck : .circle, size: 20)
          .foregroundStyle(item.done ? palette[.emerald(600)] : palette.slate(400))
          .frame(width: 32, height: 32)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(item.done ? tt("guide.done") : tt("guide.toDo")))
      VStack(alignment: .leading, spacing: 4) {
        Text(tt("guide.\(step).title"))
          .font(.web(14, .semibold))
          .foregroundStyle(item.done ? palette.slate(500) : palette.slate(900))
          .strikethrough(item.done)
        if !item.done {
          Text(tt("guide.\(step).body")).font(.web(13)).foregroundStyle(palette.slate(600))
          if let action = action(item.step) {
            // Following a step's button ticks it (`tick(step)` on the link, and `openSearch`).
            WebButton(tt("guide.\(step).action"), variant: .outline, size: .sm) {
              tick(step)
              action()
            }
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func action(_ step: TasksGuide.Step) -> (() -> Void)? {
    switch step {
    case .telegram, .twoStep: { router.go(.profile) }
    case .team: { router.go(.team) }
    case .holidays: { router.go(.settings) }
    case .flow: { router.go(.tasks(.pending)) }
    case .reports: { router.go(.reports) }
    case .search: { router.wantsSearch = true }
    case .project: nil
    }
  }

  private func load() async {
    guard !userId.isEmpty else { return }
    let defaults = UserDefaults.standard
    hidden = defaults.string(forKey: hiddenKey) == "1"
    if let data = defaults.string(forKey: tickedKey)?.data(using: .utf8),
      let list = try? JSONDecoder().decode([String].self, from: data)
    {
      ticked = Set(list)
    }
    if !hidden, let repo = model.tasks.repository {
      telegramLinked = (try? await repo.reminderPrefs(userId: userId))?.telegramChatId != nil
    }
  }

  private func toggle(_ step: String) {
    if ticked.contains(step) { ticked.remove(step) } else { ticked.insert(step) }
    store()
  }

  private func tick(_ step: String) {
    ticked.insert(step)
    store()
  }

  private func store() {
    if let data = try? JSONEncoder().encode(Array(ticked).sorted()), let text = String(data: data, encoding: .utf8) {
      UserDefaults.standard.set(text, forKey: tickedKey)
    }
  }

  private func hide() {
    Haptics.play(.close)
    withAnimation(WebMotion.standard) { hidden = true }
    UserDefaults.standard.set("1", forKey: hiddenKey)
  }
}
