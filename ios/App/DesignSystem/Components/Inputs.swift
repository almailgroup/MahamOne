import SwiftUI
import UIKit

private struct FieldInvalidKey: EnvironmentKey {
  static let defaultValue = false
}

private struct FieldLabelKey: EnvironmentKey {
  static let defaultValue: String? = nil
}

extension EnvironmentValues {
  /// Set by a `Field` with an error: its control draws the red border.
  var fieldInvalid: Bool {
    get { self[FieldInvalidKey.self] }
    set { self[FieldInvalidKey.self] = newValue }
  }

  /// Set by a `Field`: its label, which names its control for VoiceOver as
  /// the web's `<label htmlFor>` names the input.
  var fieldLabel: String? {
    get { self[FieldLabelKey.self] }
    set { self[FieldLabelKey.self] = newValue }
  }
}

/// A text field's VoiceOver name: its `Field`'s label, or else the
/// placeholder drawn over it; with both, the placeholder follows as the hint.
private struct FieldAccessibilityLabel: ViewModifier {
  let placeholder: String
  @Environment(\.fieldLabel) private var fieldLabel

  func body(content: Content) -> some View {
    let label = fieldLabel ?? ""
    content
      .accessibilityLabel(Text(label.isEmpty ? placeholder : label))
      .accessibilityHint(Text(label.isEmpty || label == placeholder ? "" : placeholder))
  }
}

/// A picker's VoiceOver name in a `Field`: the field's label, with what is
/// chosen as its value; outside a field it keeps its own (what it shows).
private struct FieldAccessibilityValue: ViewModifier {
  let value: String
  @Environment(\.fieldLabel) private var fieldLabel

  func body(content: Content) -> some View {
    if let fieldLabel, !fieldLabel.isEmpty {
      content.accessibilityLabel(Text(fieldLabel)).accessibilityValue(Text(value))
    } else {
      content
    }
  }
}

extension View {
  /// Names a text field for VoiceOver: its `Field`'s label, else `placeholder`.
  func fieldAccessibilityLabel(_ placeholder: String = "") -> some View {
    modifier(FieldAccessibilityLabel(placeholder: placeholder))
  }

  /// Names a picker for VoiceOver: its `Field`'s label, with `value` (what it shows) as the value.
  func fieldAccessibilityValue(_ value: String) -> some View {
    modifier(FieldAccessibilityValue(value: value))
  }
}

/// Label, control, then hint or error (`src/components/ui/form.tsx`): the
/// label 14pt weight 500 slate-700, 6pt above; the hint 12pt slate-500, the
/// error 12pt red-600.
struct Field<Content: View>: View {
  let label: String?
  var hint: String?
  var error: String?
  var optional: Bool
  private let content: Content
  @Environment(\.palette) private var palette

  init(
    _ label: String?, hint: String? = nil, error: String? = nil, optional: Bool = false,
    @ViewBuilder content: () -> Content
  ) {
    self.label = label
    self.hint = hint
    self.error = error
    self.optional = optional
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let label {
        HStack(spacing: 4) {
          Text(label).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
          if optional {
            Text(verbatim: "(\(t("optional")))").font(.web(14)).foregroundStyle(palette.slate(500))
          }
        }
      }
      content.environment(\.fieldInvalid, error != nil).environment(\.fieldLabel, label)
        .environment(\.selectLook, .field)
      if let error {
        Text(error).font(.web(12)).foregroundStyle(palette[.red(600)])
      } else if let hint {
        Text(hint).font(.web(12)).foregroundStyle(palette.slate(500))
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    // Refused: felt, as well as said in red. Only from a button (Save): a number still being typed
    // is not a mistake yet.
    .haptic(.error, trigger: error) { old, new in old == nil && new != nil && Haptics.justPressed }
  }
}

/// The look of an input: 8pt radius, a slate-300 border on surface, 12pt
/// side padding, shadow-xs, 44pt tall with 16pt text on a phone. Focused: a
/// primary-500 border and a 3pt ring at 15%; invalid: red-400; disabled:
/// slate-50 with slate-500 text.
struct InputChrome: ViewModifier {
  var focused: Bool
  var rounded = false
  @Environment(\.palette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.fieldInvalid) private var invalid

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: rounded ? 22 : WebRadius.md, style: .continuous)
    content
      .font(.web(16))
      .foregroundStyle(isEnabled ? palette.slate(900) : palette.slate(500))
      .frame(minHeight: 44)
      .background(isEnabled ? palette.surface : palette.slate(50), in: shape)
      .border(borderColor, in: shape)
      .background {
        if focused {
          shape.inset(by: -3).fill((invalid ? palette[.red(500)] : palette.primary(500)).opacity(0.15))
        }
      }
      .boxShadow(WebShadow.xs, in: shape)
      .animation(WebMotion.standard, value: focused)
  }

  private var borderColor: Color {
    if invalid { return palette[.red(400)] }
    return focused ? palette.primary(500) : palette.slate(300)
  }
}

/// A text input in the web's look. `leadingIcon` sits inside at the start
/// (the search boxes); `rounded` makes it a pill (the home's find box).
struct TextInput: View {
  @Binding var text: String
  var placeholder: String
  var leadingIcon: Icon?
  var rounded: Bool
  var secure: Bool
  var keyboard: UIKeyboardType
  var contentType: UITextContentType?
  var submitLabel: SubmitLabel
  var onSubmit: (() -> Void)?
  /// Told when the field is typed in, and when it no longer is.
  var onFocusChange: ((Bool) -> Void)?
  @FocusState private var focused: Bool
  @Environment(\.palette) private var palette

  init(
    text: Binding<String>, placeholder: String = "", leadingIcon: Icon? = nil, rounded: Bool = false,
    secure: Bool = false, keyboard: UIKeyboardType = .default, contentType: UITextContentType? = nil,
    submitLabel: SubmitLabel = .done, onSubmit: (() -> Void)? = nil, onFocusChange: ((Bool) -> Void)? = nil
  ) {
    _text = text
    self.placeholder = placeholder
    self.leadingIcon = leadingIcon
    self.rounded = rounded
    self.secure = secure
    self.keyboard = keyboard
    self.contentType = contentType
    self.submitLabel = submitLabel
    self.onSubmit = onSubmit
    self.onFocusChange = onFocusChange
  }

  var body: some View {
    HStack(spacing: 8) {
      if let leadingIcon {
        IconView(leadingIcon, size: 16).foregroundStyle(palette.slate(400))
      }
      ZStack(alignment: .leading) {
        if text.isEmpty {
          Text(placeholder)
            .foregroundStyle(palette.slate(400))
            .lineLimit(1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        field
          // The placeholder is drawn above, so VoiceOver gets the field's
          // label (`Field`) or the placeholder as the name.
          .fieldAccessibilityLabel(placeholder)
          .focused($focused)
          .keyboardType(keyboard)
          .textContentType(contentType)
          .submitLabel(submitLabel)
          .onSubmit { onSubmit?() }
      }
      if leadingIcon == .search, !text.isEmpty {
        Button {
          Haptics.play(.tap)
          text = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 17))
            .foregroundStyle(palette.slate(400))
            .frame(width: 32, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, -8)
        .accessibilityLabel(Text(t("Clear")))
      }
    }
    .padding(.horizontal, 12)
    .modifier(TextInputChrome(search: leadingIcon == .search, focused: focused, rounded: rounded))
    .contentShape(Rectangle())
    .onTapGesture { focused = true }
    .onChange(of: focused) { _, now in onFocusChange?(now) }
  }

  @ViewBuilder
  private var field: some View {
    if secure {
      SecureField("", text: $text)
    } else {
      TextField("", text: $text)
    }
  }
}

/// A search box is the iPhone's: a grey capsule with no border. Any other
/// input keeps the form's look.
private struct TextInputChrome: ViewModifier {
  let search: Bool
  let focused: Bool
  let rounded: Bool
  @Environment(\.palette) private var palette

  func body(content: Content) -> some View {
    if search {
      content
        .font(.web(17))
        .foregroundStyle(palette.slate(900))
        .frame(minHeight: 44)
        .background(palette.fill, in: Capsule())
    } else {
      content.modifier(InputChrome(focused: focused, rounded: rounded))
    }
  }
}

/// One choice of a `Select`.
struct SelectOption<Value: Hashable>: Identifiable {
  let value: Value
  let label: String
  var id: Value { value }

  init(_ value: Value, _ label: String) {
    self.value = value
    self.label = label
  }
}

/// The web's native select: the field look with a `ChevronDown` at the end;
/// it opens the iPhone's own list, as Safari's select does. A new choice
/// plays the selection haptic.
struct Select<Value: Hashable>: View {
  @Binding var selection: Value
  let options: [SelectOption<Value>]
  var placeholder: String
  @Environment(\.palette) private var palette
  /// A form's field, or a small round menu over a list (`FilterStack`).
  @Environment(\.selectLook) private var look

  init(selection: Binding<Value>, options: [SelectOption<Value>], placeholder: String = "") {
    _selection = selection
    self.options = options
    self.placeholder = placeholder
  }

  var body: some View {
    Menu {
      Picker(selection: choice) {
        ForEach(options) { option in
          Text(option.label).tag(option.value)
        }
      } label: {
        Text(placeholder)
      }
      .pickerStyle(.inline)
    } label: {
      if look == .field {
        HStack(spacing: 8) {
          Text(current ?? placeholder)
            .foregroundStyle(current == nil ? palette.slate(400) : palette.slate(900))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
          IconView(.chevronDown, size: 16).foregroundStyle(palette.slate(400))
        }
        .padding(.leading, 12)
        .padding(.trailing, 12)
        .modifier(InputChrome(focused: false))
        .contentShape(Rectangle())
      } else {
        FilterChipLabel(
          text: current ?? placeholder, narrowed: options.first.map { $0.value != selection } ?? false, look: look)
      }
    }
    .menuIndicator(.hidden)
    .menuStyle(.button)
    .buttonStyle(.plain)
    .fieldAccessibilityValue(current ?? placeholder)
    .layoutValue(key: HugsLineKey.self, value: look != .field)
  }

  private var current: String? {
    options.first { $0.value == selection }?.label
  }

  /// The selection, with a haptic when the person picks another option.
  private var choice: Binding<Value> {
    Binding(
      get: { selection },
      set: { picked in
        if picked != selection { Haptics.play(.selection) }
        selection = picked
      })
  }
}

/// The web's `Switch`: a 24×44pt track (primary-solid on, slate-300 off)
/// with a 20pt white knob, after its label and description. The whole row
/// is the touch target (at least 44pt tall); turning it plays the toggle haptic.
struct Switch: View {
  @Binding var isOn: Bool
  let label: String
  var description: String?
  @Environment(\.palette) private var palette
  @Environment(\.isEnabled) private var isEnabled

  init(_ label: String, description: String? = nil, isOn: Binding<Bool>) {
    self.label = label
    self.description = description
    _isOn = isOn
  }

  var body: some View {
    HStack(alignment: .top, spacing: 16) {
      VStack(alignment: .leading, spacing: 2) {
        Text(label).font(.web(14, .medium)).foregroundStyle(palette.slate(800))
        if let description {
          Text(description).font(.web(14)).foregroundStyle(palette.slate(500))
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      SwitchTrack(isOn: isOn)
        .opacity(isEnabled ? 1 : 0.5)
    }
    .frame(minHeight: 44)
    .contentShape(Rectangle())
    .onTapGesture {
      guard isEnabled else { return }
      Haptics.play(isOn ? .off : .on)
      // A date still being typed is used first, as the web's click leaves the field
      // (a deposit's due date takes the issue date as typed).
      DateFieldTyping.use()
      withAnimation(WebMotion.standard) { isOn.toggle() }
    }
    .accessibilityRepresentation {
      Toggle(isOn: $isOn) { Text(label) }
    }
  }
}

/// The switch's track and knob alone.
struct SwitchTrack: View {
  let isOn: Bool
  @Environment(\.palette) private var palette

  var body: some View {
    Capsule()
      .fill(isOn ? palette.primarySolid : palette.slate(300))
      .frame(width: 44, height: 24)
      .overlay(alignment: isOn ? .trailing : .leading) {
        Circle()
          .fill(Color.white)
          .frame(width: 20, height: 20)
          .boxShadow(WebShadow.sm, in: Circle())
          .padding(2)
      }
  }
}
