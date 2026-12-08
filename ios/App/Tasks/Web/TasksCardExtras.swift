import MahamKit
import SwiftUI
import UIKit

// What a task card shows besides its details, as the website draws it: what
// a swipe will do (swipe-card.tsx), how long the task has been open
// (task-card.tsx), and the due date picked by hand (reschedule-menu.tsx).

/// What the swipe will do, revealed as the card slides off it: the move on
/// at the start of the line (primary), the next working day at its end
/// (slate); each fills in once letting go would act.
struct TasksSwipeUnderlay: View {
  /// 1: towards the end, the work moved on; -1: towards the start, put off.
  let side: Int
  /// Where the move on takes the task.
  let forward: TaskStatus?
  /// 0 at rest, 1 at the line.
  let progress: Double
  let armed: Bool
  @Environment(\.palette) private var palette

  var body: some View {
    let onward = side > 0
    HStack(spacing: 0) {
      if !onward { Spacer(minLength: 0) }
      // Stacked and narrow, so it fits the gap a swipe opens before the card
      // has gone far enough to act.
      VStack(spacing: 4) {
        IconView(onward ? forwardIcon : .calendarClock, size: 20)
        Text(onward ? forwardLabel : tt("quick.nextWorkingDay"))
          .font(.web(12, .semibold))
          .multilineTextAlignment(.center)
          .lineLimit(2)
      }
      .frame(width: 96)
      .scaleEffect(CGFloat(0.85 + 0.15 * progress))
      .opacity(0.4 + 0.6 * progress)
      if onward { Spacer(minLength: 0) }
    }
    .padding(.horizontal, 12)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .foregroundStyle(ink(onward))
    .background(fill(onward))
    .animation(WebMotion.standard, value: armed)
    .accessibilityHidden(true)
  }

  /// `swipe.done` "Done", `swipe.start` "Start", `swipe.review` "Send for review".
  private var forwardLabel: String {
    switch forward ?? .inReview {
    case .done: tt("swipe.done")
    case .inProgress: tt("swipe.start")
    default: tt("swipe.review")
    }
  }

  private var forwardIcon: Icon {
    switch forward ?? .inReview {
    case .done: .check
    case .inProgress: .play
    default: .eye
    }
  }

  private func ink(_ onward: Bool) -> Color {
    if onward { return armed ? palette.onPrimary : palette.primary(700) }
    return armed ? palette.slate(900) : palette.slate(500)
  }

  private func fill(_ onward: Bool) -> Color {
    if onward { return armed ? palette.primarySolid : palette.primary(50) }
    return armed ? palette.slate(300) : palette.slate(100)
  }
}

/// How long the task has been open (task-card.tsx's `ElapsedSinceCreated`):
/// "3d", folded onto the meta row, since it is context, not a headline.
struct TasksAgeBadge: View {
  let since: Date
  @Environment(\.palette) private var palette

  var body: some View {
    // The website's clock ticks every second; the badge is redrawn only when
    // its words change: each second in the first minute, then on the minute
    // to the hour, then on the hour.
    TimelineView(TasksAgeSchedule(since: since)) { context in
      let age = TasksAge.compact(from: since, now: context.date)
      let short = tt(age.key, ["n": String(age.n)])
      HStack(spacing: 4) {
        IconView(.timer, size: 12)
        Text(short)
      }
      .font(.web(12, tabular: true))
      .foregroundStyle(palette.slate(500))
      .fixedSize()
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(short + " " + tt("card.sinceCreated")))
      // The website's tooltip: the exact time open, and when it was made.
      .accessibilityHint(
        Text(
          tt(
            "card.openFor",
            ["elapsed": TasksAge.elapsed(from: since, now: context.date), "created": TasksWhen.dateTime(since)])))
    }
  }
}

/// The moments a card's age says something new (`TasksAge.nextChange`).
private struct TasksAgeSchedule: TimelineSchedule {
  let since: Date

  func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
    var next = startDate
    return AnyIterator {
      let current = next
      next = TasksAge.nextChange(from: since, after: current)
      return current
    }
  }
}

/// "Pick a date and time" (reschedule-menu.tsx): the new due date and time,
/// then Move, saved as the menu's quick moves are, with Undo.
struct TasksDueDateSheet: View {
  let task: TaskItem
  @Environment(AppModel.self) private var model
  @Environment(TasksRouter.self) private var router
  @Environment(\.dismiss) private var dismiss
  @Environment(\.palette) private var palette
  @State private var when = Date()
  @State private var saving = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          DatePicker(tt("resched.newDue"), selection: $when, displayedComponents: [.date, .hourAndMinute])
            .datePickerStyle(.graphical)
            .tint(palette.primarySolid)
          WebButton(tt("resched.move"), loading: saving) {
            Task { await save() }
          }
          .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
      }
      .background(palette.page.ignoresSafeArea())
      .navigationTitle(tt("resched.pick"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button(tt("common.cancel")) { dismiss() } }
      }
    }
    .presentationDetents([.fraction(0.8), .large])
    .onAppear {
      // From the task's own due date, as the website's box starts; without
      // one, from the next working day at five, where a swipe would put it.
      when = task.dueAt ?? TasksQuickDate.nextWorkingDay.value(holidays: model.tasks.holidayDays)
    }
  }

  private func save() async {
    guard !saving else { return }
    saving = true
    defer { saving = false }
    if await TasksTaskActions.reschedule(task, to: when, model: model, router: router) { dismiss() }
  }
}

/// A list card's swipe as UIKit's pan (swipe-card.tsx): it starts only on a
/// drag that has gone further sideways than up or down, so the list keeps
/// its scrolling; once it starts, the card's tap is cancelled.
struct TasksSidewaysPan: UIGestureRecognizerRepresentable {
  var enabled: Bool
  /// How far the finger has gone, on the screen.
  var onChanged: (CGSize) -> Void
  /// Let go (false), or taken away by the system (true).
  var onEnded: (Bool) -> Void

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.delegate = context.coordinator
    pan.maximumNumberOfTouches = 1
    pan.isEnabled = enabled
    return pan
  }

  func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
    recognizer.isEnabled = enabled
  }

  func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
    switch recognizer.state {
    case .began, .changed:
      let moved = recognizer.translation(in: nil)
      onChanged(CGSize(width: moved.x, height: moved.y))
    case .ended:
      onEnded(false)
    case .cancelled, .failed:
      onEnded(true)
    default:
      break
    }
  }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    /// Only a drag that has gone well more sideways than up or down
    /// (`TasksSwipe.isSideways`'s rule, without its distance, which the
    /// card still asks for before it moves).
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
      guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
      let moved = pan.translation(in: nil)
      return abs(moved.x) > abs(moved.y) * 1.5
    }

    /// Beside the list's own pan, which has nothing to scroll sideways.
    func gestureRecognizer(
      _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
      true
    }
  }
}
