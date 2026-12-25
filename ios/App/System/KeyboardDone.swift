import SwiftUI
import UIKit

/// "Done" over the keyboard, for every box in the app: it puts the keyboard away. The keyboards of
/// numbers have no key for that, and in a box of several lines return only starts a new one. An
/// iPad's keyboard has its own key; a search box's return key does it.
@MainActor
final class KeyboardDone: NSObject {
  static let shared = KeyboardDone()

  func start() {
    guard UIDevice.current.userInterfaceIdiom == .phone else { return }
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(began), name: UITextField.textDidBeginEditingNotification, object: nil)
    center.addObserver(
      self, selector: #selector(began), name: UITextView.textDidBeginEditingNotification, object: nil)
  }

  @objc private func began(_ note: Notification) {
    if let field = note.object as? UITextField {
      guard !(field is UISearchTextField), field.returnKeyType != .search, field.inputView == nil,
        field.inputAccessoryView == nil
      else { return }
      let bar = KeyboardDoneBar(for: field)
      field.inputAccessoryView = bar
      field.reloadInputViews()
      again(field) { field in if field.inputAccessoryView !== bar { field.inputAccessoryView = bar } }
    } else if let view = note.object as? UITextView {
      guard view.isEditable, view.inputView == nil, view.inputAccessoryView == nil else { return }
      let bar = KeyboardDoneBar(for: view)
      view.inputAccessoryView = bar
      view.reloadInputViews()
      again(view) { view in if view.inputAccessoryView !== bar { view.inputAccessoryView = bar } }
    }
  }

  /// The keyboard may have been on its way up, or the box still being set up, when it was given
  /// its bar: a moment later the bar is looked for, and asked for again when it isn't there.
  private func again<Box: UIView>(_ box: Box, give: @escaping @MainActor (Box) -> Void) {
    Task { [weak box] in
      try? await Task.sleep(for: .milliseconds(120))
      guard let box, box.isFirstResponder else { return }
      give(box)
      if box.inputAccessoryView?.window == nil { box.reloadInputViews() }
    }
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
