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
      }
    }
  }
#endif
