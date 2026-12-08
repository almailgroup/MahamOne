import MahamKit
import SwiftUI

/// The shell's live updates (use-task-stream.ts and notification-bell.tsx):
/// a task changed by anyone the person can see it through shows on the page
/// at once, and a new notification rings the bell. Changes that come
/// together are shown together; the pages still read again on their own.
struct TasksLiveUpdates: ViewModifier {
  let router: TasksRouter
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var scenePhase
  @State private var pending: Task<Void, Never>?

  private var me: String { model.tasks.me?.id ?? "" }
  /// Kept through a moment away (Face ID, Notification Center); put down in the background.
  private var listening: String { scenePhase != .background ? me : "" }

  func body(content: Content) -> some View {
    content
      .task(id: listening) {
        guard !listening.isEmpty, let live = model.tasks.live() else { return }
        let events = await live.subscribe(
          "tasks-live", tables: [RealtimeTable("tasks"), RealtimeTable("task_assignments")])
        var joinedBefore = false
        for await event in events {
          if case .subscribed = event {
            // Joined again after the socket dropped: what changed meanwhile was missed.
            if joinedBefore { router.reload() }
            joinedBefore = true
            continue
          }
          guard case .change = event else { continue }
          pending?.cancel()
          pending = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            router.reload()
          }
        }
      }
      .task(id: listening) {
        guard !listening.isEmpty, let live = model.tasks.live() else { return }
        let events = await live.subscribe(
          "notifications:\(me)",
          tables: [RealtimeTable("notifications", event: "INSERT", filter: "user_id=eq.\(me)")])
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
          case .presence: break
          }
        }
      }
  }
}
