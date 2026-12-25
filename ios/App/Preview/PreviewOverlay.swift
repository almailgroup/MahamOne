#if DEBUG
  // Preview mode's overlay (see PreviewMode.swift): what `-MahamOverlay` asks
  // for, opened once the shell is on screen, as a tap would open it.

  import SwiftUI

  extension View {
    /// Opens search when the launch asks for it (nothing outside preview mode).
    /// Everything else over a page is a native menu, which the screenshot
    /// script opens with a tap (AXe).
    func previewOverlay(search: @escaping () -> Void) -> some View {
      modifier(PreviewOverlayModifier(openSearch: search))
    }
  }

  private struct PreviewOverlayModifier: ViewModifier {
    let openSearch: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(ShellRouter.self) private var router
    @Environment(SuiteState.self) private var suite
    @Environment(ShellChrome.self) private var chrome

    /// Once a launch: nothing opens again when the shell is rebuilt.
    @MainActor private static var opened = false

    func body(content: Content) -> some View {
      content.task { await openOnce() }
    }

    private func openOnce() async {
      guard PreviewMode.isOn, !Self.opened else { return }
      Self.opened = true
      // The shell first fades in and measures the screen.
      try? await Task.sleep(for: .milliseconds(500))
      guard !Task.isCancelled else { return }
      switch PreviewMode.options.overlay {
      case .none: break
      case .search: openSearch()
      case .report, .typing: model.ai.openReport()
      case .chat:
        model.ai.openReport()
        if LanguageStore.shared.isArabic {
          model.ai.showPreview(
            "كيف أسجل إجازة لموظف؟",
            "لتسجيل إجازة:\n\n1. افتح تبويب **الأشخاص** ثم اضغط **الإجازات**.\n2. اضغط **+** واختر الموظف.\n3. اختر نوع الإجازة وتاريخ البداية والنهاية، ثم اضغط **حفظ**.\n\nيظهر الرصيد المتبقي (مثلاً 12 يوماً) تحت اسم الموظف.")
        } else {
          model.ai.showPreview(
            "How do I record leave for an employee?",
            "To record leave:\n\n1. Open the **People** tab and tap **Leave**.\n2. Tap **+** and choose the employee.\n3. Pick the kind of leave with its first and last day, then tap **Save**.\n\nThe days left (say 12) show under the employee's name.")
        }
      case .voice:
        model.ai.openReport()
        model.ai.voice.showPreview(
          LanguageStore.shared.isArabic ? "كم المستحق على العملاء؟" : "How much do clients owe me?")
      case .guide: model.ai.guiding = true
      case .answer:
        model.ai.openReport()
        await AssistantBrain(model: model, router: router, suite: suite, chrome: chrome)
          .ask(PreviewMode.options.ask ?? t("How much do clients owe me?"), path: router.currentPath)
      }
    }
  }
#endif
