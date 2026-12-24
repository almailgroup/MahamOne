import MahamKit
import SwiftUI

/// The shell's live updates (use-task-stream.ts and notification-bell.tsx):
/// a task changed by anyone the person can see it through shows on the page
/// at once, when the page shows tasks (another reads them when it next
/// appears), and a new notification rings the bell. Changes that come
/// together are shown together. The channels are put down in the background
/// (where the website's tab would have kept hearing them): joined again on
/// the way back, the page on screen reads again, for what was missed.
struct TasksLiveUpdates: ViewModifier {
  let router: TasksRouter
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var scenePhase
  @State private var pending: Task<Void, Never>?
  /// The task channel was joined before (this launch): joined again after
  /// the socket dropped or the app was away, what changed meanwhile was missed.
  @State private var joinedBefore = false

  private var me: String { model.tasks.me?.id ?? "" }
  /// Kept through a moment away (Face ID, Notification Center); put down in the background.
  private var listening: String { scenePhase != .background ? me : "" }
  /// The page on screen shows tasks (those under it read again as they reappear).
  private var showsTasks: Bool { router.current?.showsTasks(model.tasks.can) ?? false }

  /// The bell's channel (`notifications:<me>`), which Messages listens on too.
  static func notificationsChannel(_ me: String) -> (name: String, tables: [RealtimeTable]) {
    ("notifications:\(me)", [RealtimeTable("notifications", event: "INSERT", filter: "user_id=eq.\(me)")])
  }

  func body(content: Content) -> some View {
    content
      .task(id: listening) {
        guard !listening.isEmpty, let live = model.tasks.live() else { return }
        let events = await live.subscribe(
          "tasks-live", tables: [RealtimeTable("tasks"), RealtimeTable("task_assignments")])
        for await event in events {
          if case .subscribed = event {
            if joinedBefore, showsTasks { router.reload() }
            joinedBefore = true
            continue
          }
          guard case .change = event else { continue }
          pending?.cancel()
          pending = Task {
            try? await Task.sleep(for: .milliseconds(800))
            // Not Team, Settings, Messages or a list of notes (Team reads the
            // whole of Maham Tasks again): none shows tasks.
            guard !Task.isCancelled, showsTasks else { return }
            router.reload()
          }
        }
      }
      .task(id: listening) {
        guard !listening.isEmpty, let live = model.tasks.live() else { return }
        let channel = Self.notificationsChannel(me)
        let events = await live.subscribe(channel.name, tables: channel.tables)
        for await event in events {
          switch event {
          case .change(let change):
            // A notification arriving while the app is open shows its title and text (`toast(row.title, …)`).
            if change.type == "INSERT", let title = change.record["title"]?.string, !title.isEmpty {
              let body = change.record["body"]?.string ?? ""
              model.toast = Toast(kind: .success, message: body.isEmpty ? title : "\(title)\n\(body)")
            }
            await model.tasks.refreshNotifications()
          case .subscribed: await model.tasks.refreshNotifications()
          case .unsubscribed, .presence: break
          }
        }
      }
  }
}
