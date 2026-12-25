import SwiftUI
import UIKit

/// "Done" over the keyboard, for every box in the app: it puts the keyboard away. The keyboards of
/// numbers have no key for that, and in a box of several lines return only starts a new one. An
/// iPad's keyboard has its own key; the return key of a search box and of signing in does it.
@MainActor
final class KeyboardDone: NSObject {
  static let shared = KeyboardDone()
  private var refused = false
  private var bar: KeyboardDoneBar?
  private weak var barBox: UIView?

  func start() {
    guard UIDevice.current.userInterfaceIdiom == .phone else { return }
    let center = NotificationCenter.default
    for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
      center.addObserver(self, selector: #selector(began), name: name, object: nil)
    }
    for name in [UITextField.textDidChangeNotification, UITextView.textDidChangeNotification] {
      center.addObserver(self, selector: #selector(changed), name: name, object: nil)
    }
  }

  @objc private func began(_ note: Notification) {
    guard let box = note.object as? UIView else { return }
    give(box)
    // The box may still have been being set up: looked at again a moment later.
    Task { [weak box] in
      try? await Task.sleep(for: .milliseconds(120))
      if let box, box.isFirstResponder { self.give(box) }
    }
  }

  /// SwiftUI may have given the box its own bar again as what is typed was drawn.
  @objc private func changed(_ note: Notification) {
    if let box = note.object as? UIView, box.isFirstResponder { give(box) }
  }

  private func give(_ box: UIView) {
    guard !refused, !KeyboardDoneOwner.owns(box) else { return }
    let had = box.inputAccessoryView
    // SwiftUI gives each of its boxes an empty bar of no height; one with something in it stays.
    guard !(had is KeyboardDoneBar), (had?.bounds.height ?? 0) < 1 else { return }
    // Still over the keyboard, only forgotten by the box as it was drawn again: said again, with
    // nothing to load, as this may be at every letter.
    if barBox === box, let bar, bar.window != nil {
      (box as? UITextField)?.inputAccessoryView = bar
      (box as? UITextView)?.inputAccessoryView = bar
      return
    }
    let bar = KeyboardDoneBar(for: box)
    if let field = box as? UITextField {
      guard !(field is UISearchTextField), ![.search, .go].contains(field.returnKeyType), field.inputView == nil else { return }
      field.inputAccessoryView = bar
    } else if let view = box as? UITextView {
      guard view.isEditable, view.inputView == nil else { return }
      view.inputAccessoryView = bar
    } else {
      return
    }
    // A box that keeps its own whatever it is given isn't asked again at every letter.
    guard box.inputAccessoryView is KeyboardDoneBar else {
      refused = true
      return
    }
    self.bar = bar
    barBox = box
    box.reloadInputViews()
  }
}

/// The button alone, at the end of a clear strip: what is beside it can still be tapped.
private final class KeyboardDoneBar: UIView {
  private static let height: CGFloat = 48
  private let button: UIButton

  init(for box: UIView) {
    let dark = box.traitCollection.userInterfaceStyle == .dark
    let palette = Palette.of(ThemeStore.shared.activeTheme(systemScheme: dark ? .dark : .light))
    var look = UIButton.Configuration.filled()
    look.title = t("Done")
    look.cornerStyle = .capsule
    look.baseBackgroundColor = UIColor(palette.primarySolid)
    look.baseForegroundColor = UIColor(palette.onPrimary)
    look.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 18, bottom: 7, trailing: 18)
    look.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { text in
      var text = text
      text.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
      return text
    }
    button = UIButton(configuration: look)
    super.init(frame: CGRect(x: 0, y: 0, width: 320, height: Self.height))
    autoresizingMask = .flexibleWidth
    backgroundColor = .clear
    semanticContentAttribute = LanguageStore.shared.isArabic ? .forceRightToLeft : .forceLeftToRight
    button.addAction(
      UIAction { _ in
        Haptics.play(.tap)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
      }, for: .primaryActionTriggered)
    button.translatesAutoresizingMaskIntoConstraints = false
    addSubview(button)
    NSLayoutConstraint.activate([
      button.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -12),
      button.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Made in code only") }

  override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height) }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    button.frame.insetBy(dx: -8, dy: -6).contains(point)
  }
}

// MARK: A chat's box

/// Lies behind a box that has its own Done (`ownsKeyboardDone`), so none comes over the keyboard for it.
final class KeyboardDoneOwner: UIView {
  private static let all = NSHashTable<KeyboardDoneOwner>.weakObjects()

  init() {
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    Self.all.add(self)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Made in code only") }

  /// Whether `box` is over one of them, on the same page or sheet.
  static func owns(_ box: UIView) -> Bool {
    guard let window = box.window else { return false }
    let middle = box.convert(CGPoint(x: box.bounds.midX, y: box.bounds.midY), to: nil)
    return all.allObjects.contains { owner in
      owner.window === window && sheet(of: owner) === sheet(of: box)
        && owner.convert(owner.bounds, to: nil).insetBy(dx: -4, dy: -4).contains(middle)
    }
  }

  /// What is presented is directly in the window, each by itself.
  private static func sheet(of view: UIView) -> UIView {
    var view = view
    while let above = view.superview, !(above is UIWindow) { view = above }
    return view
  }

  fileprivate struct Marker: UIViewRepresentable {
    func makeUIView(context: Context) -> KeyboardDoneOwner { KeyboardDoneOwner() }
    func updateUIView(_ view: KeyboardDoneOwner, context: Context) {}
  }
}

extension View {
  /// The box of a chat, which sits right on the keyboard: its Done floats above it instead (`ChatDone`).
  func ownsKeyboardDone() -> some View { background(KeyboardDoneOwner.Marker()) }
}

/// Done above a chat's box while it is typed in: the button alone, with the page behind it.
struct ChatDone: View {
  let shown: Bool
  let action: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    // An iPad's keyboard has its own key.
    if shown, UIDevice.current.userInterfaceIdiom == .phone {
      HStack(spacing: 0) {
        Spacer(minLength: 0)
        Button {
          Haptics.play(.tap)
          action()
        } label: {
          Text(t("Done"))
            .font(.web(16, .semibold))
            .foregroundStyle(palette.onPrimary)
            .padding(.horizontal, 18)
            .frame(height: 36)
            .background(palette.primarySolid, in: Capsule())
            .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(PressedScale())
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .transition(.opacity)
    }
  }
}
