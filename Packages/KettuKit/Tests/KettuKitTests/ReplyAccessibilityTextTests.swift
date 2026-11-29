import Foundation
import Testing

@testable import KettuKit

#if canImport(AppKit)
  import AppKit
#elseif canImport(UIKit)
  import UIKit
#endif

struct ReplyAccessibilityTextTests {
  /// Mirrors `ReplyAttributes.KeyedTextAttachment` equality semantics so Foundation merges
  /// adjacent equal attachment runs the same way it does in the iOS app.
  private final class LabeledAttachment: NSTextAttachment {
    let key: String
    let spokenLabel: String?

    init(key: String, label: String?) {
      self.key = key
      self.spokenLabel = label
      super.init(data: nil, ofType: nil)
    }

    required init?(coder: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func isEqual(_ object: Any?) -> Bool {
      guard let other = object as? LabeledAttachment else { return false }
      return key == other.key && spokenLabel == other.spokenLabel
    }

    override var hash: Int {
      var hasher = Hasher()
      hasher.combine(key)
      hasher.combine(spokenLabel)
      return hasher.finalize()
    }
  }

  private func spoken(_ text: NSAttributedString, range: NSRange? = nil) -> String {
    ReplyAccessibilityText.spoken(in: text, range: range, attachmentKey: .attachment) { value in
      (value as? LabeledAttachment)?.spokenLabel
    }
  }

  private func formula(_ tex: String) -> NSAttributedString {
    NSAttributedString(attachment: LabeledAttachment(key: "math:\(tex)", label: tex))
  }

  private func decorativeIcon(_ name: String) -> NSAttributedString {
    NSAttributedString(attachment: LabeledAttachment(key: "icon:\(name)", label: nil))
  }

  @Test func expandsInlineMathWithinSurroundingProse() {
    let text = NSMutableAttributedString(string: "The energy is ")
    text.append(formula("E = mc^2"))
    text.append(NSAttributedString(string: " in special relativity."))

    #expect(spoken(text) == "The energy is E = mc^2 in special relativity.")
  }

  @Test func expandsMultipleInlineFormulasAtBoundariesAndMiddle() {
    let text = NSMutableAttributedString()
    text.append(formula("a^2 + b^2 = c^2"))
    text.append(NSAttributedString(string: " implies "))
    text.append(formula(#"\sqrt{a^2 + b^2} = c"#))
    text.append(NSAttributedString(string: " for "))
    text.append(formula("c > 0"))

    #expect(spoken(text) == #"a^2 + b^2 = c^2 implies \sqrt{a^2 + b^2} = c for c > 0"#)
  }

  @Test func expandsStandaloneInlineFormula() {
    let text = formula(#"\sum_{i=1}^{n} i = \frac{n(n+1)}{2}"#)
    #expect(spoken(text) == #"\sum_{i=1}^{n} i = \frac{n(n+1)}{2}"#)
  }

  @Test func omitsDecorativeIconsAndThinSpacesWhileKeepingLabeledAttachments() {
    let text = NSMutableAttributedString(string: "See ")
    text.append(decorativeIcon("globe"))
    text.append(NSAttributedString(string: "\u{2009}the paper for "))
    text.append(formula(#"\alpha + \beta"#))
    text.append(decorativeIcon("badge"))
    text.append(NSAttributedString(string: "."))

    #expect(spoken(text) == #"See the paper for \alpha + \beta."#)
  }

  @Test func omitsEmptyAttachmentLabels() {
    let text = NSMutableAttributedString(string: "Before ")
    text.append(NSAttributedString(attachment: LabeledAttachment(key: "empty", label: "")))
    text.append(NSAttributedString(string: "after"))

    #expect(spoken(text) == "Before after")
  }

  @Test func preservesTaskCheckboxLabelsAlongsideInlineMath() {
    let text = NSMutableAttributedString()
    text.append(NSAttributedString(attachment: LabeledAttachment(key: "task:true", label: "Done")))
    text.append(NSAttributedString(string: "\tVerify "))
    text.append(formula("x^2 >= 0"))
    text.append(NSAttributedString(string: "\n"))
    text.append(NSAttributedString(attachment: LabeledAttachment(key: "task:false", label: "Not done")))
    text.append(NSAttributedString(string: "\tProve "))
    text.append(formula("y > 0"))

    #expect(spoken(text) == "Done\tVerify x^2 >= 0\nNot done\tProve y > 0")
  }

  @Test func expandsAdjacentEqualAttachmentsMergedIntoOneAttributeRun() {
    let text = NSMutableAttributedString()
    text.append(formula("x"))
    text.append(formula("x"))

    // Verify Foundation actually merged the two equal attachments into a single 2-unit run.
    var effective = NSRange(location: 0, length: 0)
    _ = text.attribute(.attachment, at: 0, effectiveRange: &effective)
    #expect(effective == NSRange(location: 0, length: 2))

    #expect(spoken(text) == "xx")
  }

  @Test func preservesCharactersInsideFormulaLabelAndHandlesPlainFastPath() {
    let plainText = NSAttributedString(string: "  Hello\u{2009}world  \n")
    #expect(spoken(plainText) == "Helloworld")
    #expect(ReplyAccessibilityText.plain("  \u{FFFC}\u{2009}Hello  ") == "Hello")

    // A thin space inside the formula's own label must not be stripped.
    let mathWithThinSpace = NSMutableAttributedString(string: "dx = ")
    mathWithThinSpace.append(formula("a\u{2009}b"))
    #expect(spoken(mathWithThinSpace) == "dx = a\u{2009}b")
  }

  @Test func respectsSubrangesWithSurrogatePairsAndOutOfBoundsRanges() {
    let text = NSMutableAttributedString(string: "🚀 Link to ")
    let linkStart = text.length
    text.append(decorativeIcon("globe"))
    text.append(NSAttributedString(string: "\u{2009}formula "))
    text.append(formula("f(x)"))
    let linkRange = NSRange(location: linkStart, length: text.length - linkStart)
    text.append(NSAttributedString(string: " trailing"))

    #expect(spoken(text, range: linkRange) == "formula f(x)")
    #expect(spoken(text, range: NSRange(location: 999, length: 5)) == "")
    #expect(spoken(NSAttributedString(string: "")) == "")
    #expect(spoken(decorativeIcon("only")) == "")
  }

  @Test func matchesPreRenderFallbackTextAndDefaultAttachmentKey() {
    let tex = #"\int_0^1 x^2 \, dx = \frac{1}{3}"#
    let beforeRender = NSAttributedString(string: "Integral \(tex) done.")

    let afterRender = NSMutableAttributedString(string: "Integral ")
    afterRender.append(formula(tex))
    afterRender.append(NSAttributedString(string: " done."))

    // Default attachmentKey ("NSAttachment") must match platform `.attachment`.
    let fromDefaultKey = ReplyAccessibilityText.spoken(in: afterRender) { value in
      (value as? LabeledAttachment)?.spokenLabel
    }
    #expect(NSAttributedString.Key.attachment == NSAttributedString.Key("NSAttachment"))
    #expect(fromDefaultKey == spoken(beforeRender))
    #expect(fromDefaultKey == "Integral \(tex) done.")
  }
}
