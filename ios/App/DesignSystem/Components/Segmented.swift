import SwiftUI

/// One segment: its value, label and an optional count.
struct SegmentOption<Value: Hashable>: Identifiable {
  let value: Value
  let label: String
  var count: Int?
  var id: Value { value }

  init(_ value: Value, _ label: String, count: Int? = nil) {
    self.value = value
    self.label = label
    self.count = count
  }
}

/// The iPhone's segmented control (status filters, small toggles), with a
/// count on a segment: a grey track, the selected segment white on it. It hugs its segments, and scrolls sideways when they don't fit.
/// Changing segment plays the selection haptic.
struct Segmented<Value: Hashable>: View {
  @Binding var selection: Value
  let options: [SegmentOption<Value>]
  var small: Bool
  @Environment(\.palette) private var palette

  init(selection: Binding<Value>, options: [SegmentOption<Value>], small: Bool = false) {
    _selection = selection
    self.options = options
    self.small = small
  }

  var body: some View {
    if options.count > 5, UIDevice.current.userInterfaceIdiom == .phone {
      // Never on one line of an iPhone: not measured first to find that out.
      scroller
    } else {
      ViewThatFits(in: .horizontal) {
        track
        scroller
      }
    }
  }

  private var scroller: some View {
    SegmentedScroller(selection: selection) { track }
      .clipShape(RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
  }

  private var track: some View {
    HStack(spacing: 0) {
      ForEach(options) { option in
        segment(option).id(option.value)
      }
    }
    // The segments a scrolling row can be scrolled to (nothing when it fits).
    .scrollTargetLayout()
    .padding(3)
    .background(palette.fill, in: RoundedRectangle(cornerRadius: WebRadius.lg, style: .continuous))
    .fixedSize()
  }

  private func segment(_ option: SegmentOption<Value>) -> some View {
    let selected = option.value == selection
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    return Button {
      guard option.value != selection else { return }
      Haptics.play(.selection)
      withAnimation(WebMotion.standard) { selection = option.value }
    } label: {
      HStack(spacing: 6) {
        Text(option.label).lineLimit(1)
        if let count = option.count {
          Text(String(count))
            .font(.web(12, tabular: true))
            // A count of two or more figures keeps them on one line.
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .background(palette.fill, in: Capsule())
            .foregroundStyle(selected ? palette.slate(700) : palette.slate(600))
        }
      }
      .font(.web(small ? 12 : 14, .medium))
      .foregroundStyle(selected ? palette.slate(900) : palette.slate(600))
      .padding(.horizontal, small ? 8 : 12)
      .frame(minHeight: small ? 34 : 36)
      .background {
        if selected {
          shape.fill(palette.surface).boxShadow(WebShadow.sm, in: shape)
        }
      }
      .contentShape(shape)
    }
    .buttonStyle(PressedFill(radius: 9, color: .slate(200)))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

/// A row of segments too long for its place: it scrolls sideways to the
/// chosen one when it changes and when the page opens (once laid out: right
/// to left, an earlier scroll is lost). Only the row moves, never the page.
private struct SegmentedScroller<Value: Hashable, Content: View>: View {
  let selection: Value
  @ViewBuilder let content: () -> Content
  @State private var shown: Value?

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) { content() }
      .scrollPosition(id: $shown, anchor: .center)
      .onChange(of: selection) { _, value in
        withAnimation(WebMotion.standard) { shown = value }
      }
      .task {
        try? await Task.sleep(for: .milliseconds(60))
        shown = selection
      }
  }
}
