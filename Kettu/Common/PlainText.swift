import KettuKit
import SwiftUI
import UIKit

// Text typed for an agent or a shell goes as typed: the keyboard's smart dashes turn `--flag`
// into an em dash, and its smart quotes curl the quotes around an argument. SwiftUI's TextField
// and alert cannot turn either off, so prompts and renames are typed in UIKit's fields.

/// A growing multi-line field, as `TextField(axis: .vertical)` with `lineLimit(lines)` draws it.
struct PlainTextEditor: View {
  let placeholder: LocalizedStringResource
  @Binding var text: String
  var lines: ClosedRange<Int> = 1...8
  @Binding var isFocused: Bool
  /// A hardware key pressed in the field; true when it was handled, so the field does not insert it.
  var onKey: ((UIKeyboardHIDUsage) -> Bool)?
  /// The color TextField gives its placeholder, unless a design asks for its own.
  var placeholderColor = Color(uiColor: .placeholderText)
  var style = UIFont.TextStyle.body
  /// Words drawn as references, in the accent color, and deleted whole, such as `@report.ts`.
  var references: [String] = []
  /// Words drawn as raised chips with an icon and deleted whole, such as `@report.ts`; web
  /// addresses in the text are drawn as chips too where there are any.
  var chips: [String] = []
  /// Titles a chip shows after its text, by token, such as a pull request's.
  var chipTitles: [String: String] = [:]
  /// A stretch drawn in the accent color but edited as plain text, such as the `@` word being typed.
  var tinted: NSRange?
  /// Where the caret is, in UTF-16 units, as the user moves it.
  var caret: Binding<Int>?
  /// Where to put the caret next, after the text was changed from outside; cleared once it is.
  var moveCaret: Binding<Int?>?
  /// A paste of text, before it goes in; true when it was taken, so nothing is pasted.
  var onPaste: ((String) -> Bool)?
  /// When true, Return submits the message (and the soft keyboard shows a Send key).
  var returnToSend = false
  /// Whether the field currently has submittable content when Return or Cmd+Return is pressed.
  var canSubmit = true
  /// Invoked when the user submits via Return (when `returnToSend` is on) or Cmd+Return.
  var onSubmit: (() -> Void)?

  /// Where each of `words` stands whole in `text`, as references are found.
  static func references(_ words: [String], in text: String) -> [NSRange] {
    PlainTextView.ranges(of: words, in: text)
  }

  var body: some View {
    PlainTextView(
      placeholder: String(shown: placeholder), text: $text, lines: lines, style: style, isFocused: $isFocused,
      onKey: onKey, references: references, chips: chips, tinted: tinted, chipTitles: chipTitles, caret: caret,
      moveCaret: moveCaret,
      onPaste: onPaste,
      returnToSend: returnToSend,
      canSubmit: canSubmit,
      onSubmit: onSubmit
    )
    .overlay(alignment: .topLeading) {
      if text.isEmpty {
        Text(placeholder.shown)
          .font(Font(Typography.preferred(style)))
          .lineLimit(lines.lowerBound)
          .foregroundStyle(placeholderColor)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
  }
}

private struct PlainTextView: UIViewRepresentable {
  let placeholder: String
  @Binding var text: String
  let lines: ClosedRange<Int>
  let style: UIFont.TextStyle
  @Binding var isFocused: Bool
  let onKey: ((UIKeyboardHIDUsage) -> Bool)?
  let references: [String]
  let chips: [String]
  let tinted: NSRange?
  let chipTitles: [String: String]
  let caret: Binding<Int>?
  let moveCaret: Binding<Int?>?
  let onPaste: ((String) -> Bool)?
  let returnToSend: Bool
  let canSubmit: Bool
  let onSubmit: (() -> Void)?

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> KeyTextView {
    let view = KeyTextView()
    view.delegate = context.coordinator
    view.textLayoutManager?.delegate = context.coordinator
    view.smartDashesType = .no
    view.smartQuotesType = .no
    view.returnKeyType = (returnToSend && onSubmit != nil) ? .send : .default
    view.font = Typography.preferred(style)
    view.adjustsFontForContentSizeCategory = true
    view.backgroundColor = .clear
    view.textContainerInset = .zero
    view.textContainer.lineFragmentPadding = 0
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return view
  }

  func updateUIView(_ view: KeyTextView, context: Context) {
    context.coordinator.parent = self
    // Text being composed with an input method is in the view only; setting it would end that.
    if view.text != text && view.markedTextRange == nil { view.text = text }
    let enabled = context.environment.isEnabled
    let colorScheme = context.environment.colorScheme
    view.textColor = UIColor(enabled ? Palette.ink : Palette.disabled)
    view.tintColor = UIColor(Palette.ink)
    view.accessibilityLabel = placeholder
    view.onKey = onKey
    view.onPaste = onPaste
    view.returnToSend = returnToSend
    view.canSubmit = canSubmit
    view.onSubmit = onSubmit
    let desiredReturnKey: UIReturnKeyType = (returnToSend && onSubmit != nil) ? .send : .default
    if view.returnKeyType != desiredReturnKey {
      view.returnKeyType = desiredReturnKey
      if view.isFirstResponder { view.reloadInputViews() }
    }
    let font = view.font ?? Typography.preferred(style)
    let markKey = Coordinator.MarkKey(
      text: view.text ?? "", references: references, chips: chips, tinted: tinted, chipTitles: chipTitles,
      enabled: enabled, dark: colorScheme == .dark, fontSize: font.pointSize)
    // 仅在内容或高亮样式真正变化时才重写 textStorage，避免无关父视图刷新强制 TextKit 2 全量重排。
    if view.markedTextRange == nil && context.coordinator.lastMark != markKey {
      context.coordinator.lastMark = markKey
      context.coordinator.cachedSize = nil
      mark(view)
    }
    if let target = moveCaret?.wrappedValue, view.markedTextRange == nil {
      let length = (view.text as NSString).length
      view.selectedRange = NSRange(location: min(max(0, target), length), length: 0)
      DispatchQueue.main.async { moveCaret?.wrappedValue = nil }
    }
    view.onFocusCleared = { [weak coordinator = context.coordinator] in
      DispatchQueue.main.async {
        if coordinator?.parent.isFocused == true { coordinator?.parent.isFocused = false }
      }
    }
    view.wantsEditable = enabled
    let effect = view.focus.update(isFocused: isFocused, isEnabled: enabled)
    if effect.shouldClearBinding {
      DispatchQueue.main.async { [weak coordinator = context.coordinator] in
        if coordinator?.parent.isFocused == true { coordinator?.parent.isFocused = false }
      }
    }
    // Focusing or resigning while SwiftUI updates the hierarchy makes it look up the responder in
    // that same update, which never returns, so the field settles on the next turn.
    if view.needsSettling { view.scheduleSettle() }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView view: KeyTextView, context: Context) -> CGSize? {
    guard let width = proposal.width, width > 0 else { return nil }
    let textNow = view.text ?? ""
    if let cached = context.coordinator.cachedSize, cached.width == width, cached.text == textNow,
      cached.lines == lines
    {
      return cached.size
    }
    let lineHeight = view.font?.lineHeight ?? Typography.preferred(.body).lineHeight
    let fitting = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
    let height = min(max(fitting, lineHeight * CGFloat(lines.lowerBound)), lineHeight * CGFloat(lines.upperBound))
    let size = CGSize(width: width, height: ceil(height))
    context.coordinator.cachedSize = (width, textNow, lines, size)
    return size
  }

  /// Draws the references in the accent color over the plain text, changing no character.
  private func mark(_ view: KeyTextView) {
    let storage = view.textStorage
    let whole = NSRange(location: 0, length: storage.length)
    let font = view.font ?? Typography.preferred(style)
    storage.beginEditing()
    storage.addAttribute(.foregroundColor, value: view.textColor ?? .label, range: whole)
    storage.addAttribute(.font, value: font, range: whole)
    storage.removeAttribute(.composerChip, range: whole)
    storage.removeAttribute(.kern, range: whole)
    storage.removeAttribute(.paragraphStyle, range: whole)
    for range in Self.ranges(of: references, in: view.text) {
      storage.addAttribute(.foregroundColor, value: UIColor(Palette.control), range: range)
      storage.addAttribute(
        .font, value: UIFont.systemFont(ofSize: font.pointSize, weight: .medium), range: range)
    }
    if let tinted, NSMaxRange(tinted) <= storage.length {
      storage.addAttribute(.foregroundColor, value: UIColor(Palette.control), range: tinted)
    }
    let chipRanges = Self.chipRanges(chips, in: view.text)
    for range in chipRanges {
      let token = (view.text as NSString).substring(with: range)
      if let chip = ComposerChip.of(token, title: chipTitles[token]) {
        ComposerChip.apply(chip, to: storage, range: range, font: font)
      }
    }
    // The spell checker would underline a chip and the characters it hides, and autocorrect would
    // change them; marks it already drew go once the text is laid out again.
    let spelling: UITextSpellCheckingType = chipRanges.isEmpty ? .default : .no
    let clearMarks = view.spellCheckingType != spelling && spelling == .no
    if view.spellCheckingType != spelling {
      view.spellCheckingType = spelling
      view.autocorrectionType = chipRanges.isEmpty ? .default : .no
      // A field being typed in reads its traits again only when asked.
      if view.isFirstResponder { view.reloadInputViews() }
    }
    if !chipRanges.isEmpty {
      // Room between lines for the chips' boxes.
      let paragraph = NSMutableParagraphStyle()
      paragraph.lineSpacing = 8
      storage.addAttribute(.paragraphStyle, value: paragraph, range: whole)
    }
    storage.endEditing()
    if clearMarks {
      let selection = view.selectedRange
      view.attributedText = NSAttributedString(attributedString: storage)
      view.selectedRange = selection
    }
    view.typingAttributes = [.font: font, .foregroundColor: view.textColor ?? .label]
  }

  /// The chips' tokens and the web addresses in `text`, where each stands whole.
  static func chipRanges(_ chips: [String], in text: String) -> [NSRange] {
    guard !chips.isEmpty || text.contains("://") else { return [] }
    return ranges(of: chips + ComposerChip.links(in: text), in: text)
  }

  /// Where each word stands as a whole word in `text`: after the start or a space, and before the
  /// end, a space or a sentence's punctuation.
  static func ranges(of words: [String], in text: String) -> [NSRange] {
    let string = text as NSString
    var found: [NSRange] = []
    for word in Set(words) where !word.isEmpty {
      var from = 0
      while from < string.length {
        let range = string.range(of: word, range: NSRange(location: from, length: string.length - from))
        guard range.location != NSNotFound else { break }
        from = range.location + range.length
        let before =
          range.location == 0 ? " " : string.substring(with: NSRange(location: range.location - 1, length: 1))
        let after = from >= string.length ? " " : string.substring(with: NSRange(location: from, length: 1))
        if before.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
          && (after.rangeOfCharacter(from: .whitespacesAndNewlines) != nil || ".,;:!?)".contains(after))
        {
          found.append(range)
        }
      }
    }
    return found
  }

  final class Coordinator: NSObject, UITextViewDelegate, NSTextLayoutManagerDelegate {
    struct MarkKey: Equatable {
      let text: String
      let references: [String]
      let chips: [String]
      let tinted: NSRange?
      let chipTitles: [String: String]
      let enabled: Bool
      let dark: Bool
      let fontSize: CGFloat
    }

    var parent: PlainTextView
    var lastMark: MarkKey?
    var cachedSize: (width: CGFloat, text: String, lines: ClosedRange<Int>, size: CGSize)?

    func textLayoutManager(
      _ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
      in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
      ComposerChipFragment(textElement: textElement, range: textElement.elementRange)
    }

    /// A chip stays on one line: a line breaks before it or after it, never inside.
    func textLayoutManager(
      _ textLayoutManager: NSTextLayoutManager, shouldBreakLineBefore location: any NSTextLocation,
      hyphenating: Bool
    ) -> Bool {
      guard let storage = (textLayoutManager.textContentManager as? NSTextContentStorage)?.textStorage else {
        return true
      }
      let offset = textLayoutManager.offset(from: textLayoutManager.documentRange.location, to: location)
      guard offset > 0, offset < storage.length else { return true }
      var range = NSRange()
      guard storage.attribute(.composerChip, at: offset, effectiveRange: &range) != nil else { return true }
      return offset == range.location
    }

    init(_ parent: PlainTextView) {
      self.parent = parent
    }

    func textViewDidChange(_ textView: UITextView) {
      parent.text = textView.text
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
      guard let caret = parent.caret, textView.markedTextRange == nil else { return }
      let location = textView.selectedRange.location
      if caret.wrappedValue != location { caret.wrappedValue = location }
    }

    /// Submits on Return when `returnToSend` is enabled (preserving IME composition and paste),
    /// and deletes a whole reference on backspace inside it.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
      let keyView = textView as? KeyTextView
      if ReturnKeyPolicy.shouldSubmitSoftReturn(
        returnToSend: parent.returnToSend,
        hasSubmitHandler: parent.onSubmit != nil,
        isComposing: textView.markedTextRange != nil,
        isPasting: keyView?.isPasting ?? false,
        isInsertingNewline: keyView?.isInsertingNewline ?? false,
        replacementText: text
      ) {
        if parent.canSubmit { parent.onSubmit?() }
        return false
      }
      guard text.isEmpty, range.length <= 1, !parent.references.isEmpty || !parent.chips.isEmpty,
        let reference = PlainTextView.ranges(of: parent.references + parent.chips, in: textView.text).first(where: {
          NSIntersectionRange($0, range).length > 0
        })
      else { return true }
      let next = (textView.text as NSString).replacingCharacters(in: reference, with: "")
      textView.text = next
      textView.selectedRange = NSRange(location: reference.location, length: 0)
      parent.text = next
      return false
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
      (textView as? KeyTextView)?.focus.didBeginEditing()
      if !parent.isFocused { parent.isFocused = true }
    }

    func textViewDidEndEditing(_ textView: UITextView) {
      (textView as? KeyTextView)?.focus.didEndEditing()
      if parent.isFocused { parent.isFocused = false }
    }
  }
}

private final class KeyTextView: UITextView {
  var onKey: ((UIKeyboardHIDUsage) -> Bool)?
  var onPaste: ((String) -> Bool)?
  var onFocusCleared: (() -> Void)?
  var returnToSend = false
  var canSubmit = true
  var onSubmit: (() -> Void)?
  /// True while `super.paste(_:)` is running so pasted newlines never trigger submission.
  private(set) var isPasting = false
  /// True while inserting a newline from Shift+Return / Option+Return on a hardware keyboard.
  private(set) var isInsertingNewline = false

  override func paste(_ sender: Any?) {
    if let onPaste, let text = UIPasteboard.general.string, onPaste(text) { return }
    isPasting = true
    defer { isPasting = false }
    super.paste(sender)
  }

  /// Tracks desired and active focus across SwiftUI updates and window detach/re-attach cycles.
  var focus = PlainTextFocusState()
  var wantsEditable = true
  private var handled: Set<UIKeyboardHIDUsage> = []
  private var awaitingTransition = false

  var needsSettling: Bool {
    isEditable != wantsEditable || isFirstResponder != (focus.wantsFocus && window != nil)
  }

  /// Schedules `settle()` on the next turn, or after any active navigation/sheet transition so
  /// calling `becomeFirstResponder()` never breaks SwiftUI's keyboard safe-area layout.
  func scheduleSettle() {
    guard needsSettling else { return }
    if focus.wantsFocus, window != nil, !isFirstResponder, activeTransitionCoordinator != nil {
      scheduleFocusAfterTransition()
      return
    }
    DispatchQueue.main.async { [weak self] in self?.settle() }
  }

  /// Takes the focus and editability last asked for; a field made read-only loses focus first.
  func settle() {
    if !focus.wantsFocus, isFirstResponder { resignFirstResponder() }
    isEditable = wantsEditable
    if focus.wantsFocus, window != nil, !isFirstResponder {
      if activeTransitionCoordinator != nil {
        scheduleFocusAfterTransition()
      } else {
        becomeFirstResponder()
      }
    }
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    let effect = focus.willMove(toWindow: newWindow != nil)
    if effect.shouldResign, isFirstResponder { resignFirstResponder() }
    if effect.shouldClearBinding { onFocusCleared?() }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    let effect = focus.didMoveToWindow(hasWindow: window != nil)
    if effect.shouldFocus { scheduleSettle() }
  }

  private var activeTransitionCoordinator: (any UIViewControllerTransitionCoordinator)? {
    var responder: UIResponder? = next
    while let current = responder {
      if let controller = current as? UIViewController,
        let coordinator = controller.transitionCoordinator ?? controller.navigationController?.transitionCoordinator
      {
        return coordinator
      }
      responder = current.next
    }
    return nil
  }

  private func scheduleFocusAfterTransition() {
    guard !awaitingTransition, let coordinator = activeTransitionCoordinator else { return }
    awaitingTransition = true
    coordinator.animate(alongsideTransition: nil) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.awaitingTransition = false
        DispatchQueue.main.async { self.settle() }
      }
    }
  }

  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    // Never intercept hardware keys while an IME composition session is active.
    if markedTextRange != nil {
      super.pressesBegan(presses, with: event)
      return
    }
    var rest = Set<UIPress>()
    for press in presses {
      if let key = press.key?.keyCode {
        if onKey?(key) == true {
          handled.insert(key)
          continue
        }
        if key == .keyboardReturnOrEnter || key == .keypadEnter {
          let modifiers = Self.returnModifiers(press.key?.modifierFlags ?? [])
          let action = ReturnKeyPolicy.resolveHardwareReturn(
            returnToSend: returnToSend,
            hasSubmitHandler: onSubmit != nil,
            isComposing: markedTextRange != nil,
            modifiers: modifiers
          )
          switch action {
          case .submit:
            handled.insert(key)
            if canSubmit { onSubmit?() }
            continue
          case .insertNewline:
            handled.insert(key)
            isInsertingNewline = true
            insertText("\n")
            isInsertingNewline = false
            continue
          case .passthrough:
            break
          }
        }
      }
      rest.insert(press)
    }
    if !rest.isEmpty { super.pressesBegan(rest, with: event) }
  }

  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let rest = presses.filter { press in press.key.map { handled.remove($0.keyCode) == nil } ?? true }
    if !rest.isEmpty { super.pressesEnded(rest, with: event) }
  }

  override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let rest = presses.filter { press in press.key.map { handled.remove($0.keyCode) == nil } ?? true }
    if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
  }

  private static func returnModifiers(_ flags: UIKeyModifierFlags) -> ReturnKeyModifiers {
    var out: ReturnKeyModifiers = []
    if flags.contains(.shift) { out.insert(.shift) }
    if flags.contains(.alternate) { out.insert(.alternate) }
    if flags.contains(.command) { out.insert(.command) }
    if flags.contains(.control) { out.insert(.control) }
    return out
  }
}

extension View {
  /// An alert with one text field starting at `text`, as `.alert` with a `TextField` draws it;
  /// `action` gets what the field holds.
  func textAlert(
    _ title: LocalizedStringResource, isPresented: Binding<Bool>, text: String,
    placeholder: LocalizedStringResource, confirm: LocalizedStringResource, action: @escaping (String) -> Void
  ) -> some View {
    background(
      TextAlert(
        title: String(shown: title), placeholder: String(shown: placeholder),
        confirm: String(shown: confirm), isPresented: isPresented, text: text, action: action))
  }
}

private struct TextAlert: UIViewControllerRepresentable {
  let title: String
  let placeholder: String
  let confirm: String
  @Binding var isPresented: Bool
  let text: String
  let action: (String) -> Void

  func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

  func updateUIViewController(_ controller: UIViewController, context: Context) {
    guard isPresented, controller.presentedViewController == nil else { return }
    let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
    alert.addTextField { [text, placeholder] field in
      field.text = text
      field.placeholder = placeholder
      field.clearButtonMode = .whileEditing
      field.smartDashesType = .no
      field.smartQuotesType = .no
    }
    let isPresented = $isPresented
    let action = action
    alert.addAction(
      UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in isPresented.wrappedValue = false })
    alert.addAction(
      UIAlertAction(title: confirm, style: .default) { [weak alert] _ in
        isPresented.wrappedValue = false
        action(alert?.textFields?.first?.text ?? "")
      })
    // Presenting while SwiftUI updates the hierarchy is refused, so it waits for the next turn.
    DispatchQueue.main.async {
      guard controller.presentedViewController == nil, controller.view.window != nil else { return }
      controller.present(alert, animated: true)
    }
  }
}
