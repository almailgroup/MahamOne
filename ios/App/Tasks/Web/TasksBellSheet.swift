import MahamKit
import SwiftUI

/// The bell's list (notification-bell.tsx): the latest 30, an icon by kind,
/// unread first marked with a dot; a tap marks it read and opens what it is
/// about (the conversation, else the task, else the project).
struct TasksBellSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette

  var body: some View {
    let items = Array(model.tasks.notifications.prefix(30))
    NavigationStack {
      ScrollView {
        VStack(spacing: 0) {
          if items.isEmpty {
            WebEmptyState(icon: .bell, title: tt("bell.label"), description: tt("bell.empty"))
          }
          ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            row(item)
              .overlay(alignment: .top) {
                if index > 0 { Rectangle().fill(palette.slate(100)).frame(height: 1) }
              }
          }
        }
        .padding(.vertical, 8)
      }
      .background(palette.surface.ignoresSafeArea())
      .refreshable {
        await Haptics.refresh()
        await model.tasks.refresh()
        Haptics.play(.refreshed)
      }
      .navigationTitle(tt("bell.label"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(tt("common.close")) { dismiss() }
        }
        if model.tasks.unreadCount > 0 {
          ToolbarItem(placement: .primaryAction) {
            Button(tt("bell.markAllRead")) {
              Haptics.play(.success)
              Task { await model.tasks.markAllRead() }
            }
          }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }

  private func row(_ item: TaskNotification) -> some View {
    Button {
      Haptics.play(.tap)
      Task { await open(item) }
    } label: {
      HStack(alignment: .top, spacing: 12) {
        EmojiIcon(icon(item.kind), size: 16)
          .foregroundStyle(item.isUnread ? palette.primary(600) : palette.slate(400))
          .frame(width: 32, height: 32)
          .background(item.isUnread ? palette.primary(50) : palette.slate(100), in: Circle())
        VStack(alignment: .leading, spacing: 2) {
          Text(item.title)
            .font(.web(14, item.isUnread ? .semibold : .medium))
            .foregroundStyle(palette.slate(900))
            .multilineTextAlignment(.leading)
          if let body = item.body, !body.isEmpty {
            Text(body).font(.web(13)).foregroundStyle(palette.slate(600)).lineLimit(3).multilineTextAlignment(.leading)
          }
          Text(TasksWhen.ago(item.createdAt)).font(.web(12)).foregroundStyle(palette.slate(400))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if item.isUnread {
          Circle().fill(palette.primarySolid).frame(width: 8, height: 8).padding(.top, 6)
            .accessibilityLabel(Text(t("Unread")))
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressedFill(radius: 0, color: .slate(50)))
  }

  private func icon(_ kind: NotificationKind) -> Icon {
    switch kind {
    case .taskAssigned: .userPlus
    case .taskUnassigned: .userMinus
    case .taskCommented: .messageSquare
    case .taskMentioned: .atSign
    case .taskReviewRequested: .eye
    case .taskCompleted: .circleCheck
    case .directMessage: .send
    case .reminderFailed: .bellOff
    case .taskUnblocked: .lockOpen
    case .other: .bell
    }
  }

  private func open(_ item: TaskNotification) async {
    await model.tasks.markRead(item)
    dismiss()
    if let conversation = item.conversationId {
      router.go(.messages)
      router.push(.thread(conversation))
    } else if let taskId = item.taskId, let task = try? await model.tasks.task(taskId) {
      // After the list has gone: one sheet at a time.
      try? await Task.sleep(for: .milliseconds(450))
      router.open(task)
    } else if let project = item.projectId {
      router.go(.project(project))
    } else {
      router.go(.home)
    }
  }
}
