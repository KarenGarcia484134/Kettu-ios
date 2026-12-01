import Foundation
import KettuKit
import Testing

@Suite("PlainTextStylePlanner")
struct PlainTextStylePlannerTests {
  private let base = PlainTextBaseStyle(enabled: true, dark: false, fontPointSize: 16, hasChipLineSpacing: false)
  private let chipBase = PlainTextBaseStyle(enabled: true, dark: false, fontPointSize: 16, hasChipLineSpacing: true)

  @Test func plainTypingAndImeCommitsSkipStorageRewrites() {
    // Initial empty field establishes base style with no storage rewrite.
    let emptyUpdate = PlainTextStylePlanner.planUpdate(
      previousBase: nil,
      nextBase: base,
      actualSpans: .empty,
      desiredSpans: .empty,
      textLength: 0,
      forceFullRewrite: false
    )
    #expect(emptyUpdate == .none)

    // Subsequent plain text keystrokes and Chinese IME commits stay a no-op.
    let draft = "第一行长文本\n第二行继续输入中文内容\n第三行\n第四行\n第五行\n第六行\n第七行末尾上屏"
    let desired = PlainTextStylePlanner.desiredSpans(
      in: draft, references: [], chips: [], links: [], chipTitles: [:], tinted: nil)
    #expect(desired.isEmpty)

    let typingUpdate = PlainTextStylePlanner.planUpdate(
      previousBase: base,
      nextBase: base,
      actualSpans: .empty,
      desiredSpans: desired,
      textLength: (draft as NSString).length,
      forceFullRewrite: false
    )
    #expect(typingUpdate == .none)
  }

  @Test func typingAfterExistingChipOrReferenceSkipsStorageRewrites() {
    let draft = "/review @report.ts 请帮我仔细检查下面这一大段中文长文本的滚动表现\n第二行\n第三行\n第四行\n第五行\n第六行\n第七行"
    let desired = PlainTextStylePlanner.desiredSpans(
      in: draft,
      references: ["/review"],
      chips: ["@report.ts"],
      links: [],
      chipTitles: [:],
      tinted: nil
    )
    #expect(desired.references == [NSRange(location: 0, length: 7)])
    #expect(desired.chips == [PlainTextChipSpan(range: NSRange(location: 8, length: 10), token: "@report.ts")])

    // When storage already carries those exact spans, typing at the end performs zero edits.
    let update = PlainTextStylePlanner.planUpdate(
      previousBase: chipBase,
      nextBase: chipBase,
      actualSpans: desired,
      desiredSpans: desired,
      textLength: (draft as NSString).length,
      forceFullRewrite: false
    )
    #expect(update == .none)
  }

  @Test func liveMentionTintUpdatesOnlyAffectedRange() {
    let draft = "@report.ts " + String(repeating: "长文本内容", count: 40) + " @foo"
    let length = (draft as NSString).length
    let chipSpan = PlainTextChipSpan(range: NSRange(location: 0, length: 10), token: "@report.ts")
    let actual = PlainTextStyledSpans(chips: [chipSpan])
    let mentionRange = NSRange(location: length - 4, length: 4)
    let desired = PlainTextStyledSpans(tinted: [mentionRange], chips: [chipSpan])

    let update = PlainTextStylePlanner.planUpdate(
      previousBase: chipBase,
      nextBase: chipBase,
      actualSpans: actual,
      desiredSpans: desired,
      textLength: length,
      forceFullRewrite: false
    )
    #expect(update == .incremental(resetRanges: [mentionRange], apply: PlainTextStyledSpans(tinted: [mentionRange])))
  }

  @Test func clearingLiveMentionTintResetsOnlyOldRange() {
    let oldMention = NSRange(location: 120, length: 5)
    let actual = PlainTextStyledSpans(tinted: [oldMention])

    let update = PlainTextStylePlanner.planUpdate(
      previousBase: base,
      nextBase: base,
      actualSpans: actual,
      desiredSpans: .empty,
      textLength: 200,
      forceFullRewrite: false
    )
    #expect(update == .incremental(resetRanges: [oldMention], apply: .empty))
  }

  @Test func cleansLeakedChipAttributeOnAdjacentTypedSpace() {
    // Simulates a typed space inheriting `.composerChip` from `@report.ts` (0..<10 -> 0..<11).
    let leaked = PlainTextChipSpan(range: NSRange(location: 0, length: 11), token: "@report.ts ")
    let desiredChip = PlainTextChipSpan(range: NSRange(location: 0, length: 10), token: "@report.ts")

    let update = PlainTextStylePlanner.planUpdate(
      previousBase: chipBase,
      nextBase: chipBase,
      actualSpans: PlainTextStyledSpans(chips: [leaked]),
      desiredSpans: PlainTextStyledSpans(chips: [desiredChip]),
      textLength: 50,
      forceFullRewrite: false
    )
    #expect(
      update
        == .incremental(
          resetRanges: [NSRange(location: 0, length: 11)],
          apply: PlainTextStyledSpans(chips: [desiredChip])
        ))
  }

  @Test func updatingOneChipTitleLeavesOtherChipsUntouched() {
    let firstChip = PlainTextChipSpan(range: NSRange(location: 0, length: 10), token: "@report.ts")
    let prURL = "https://github.com/acme/repo/pull/42"
    let prRange = NSRange(location: 100, length: (prURL as NSString).length)
    let oldPR = PlainTextChipSpan(range: prRange, token: prURL, title: nil)
    let newPR = PlainTextChipSpan(range: prRange, token: prURL, title: "Fix scroll")

    let update = PlainTextStylePlanner.planUpdate(
      previousBase: chipBase,
      nextBase: chipBase,
      actualSpans: PlainTextStyledSpans(chips: [firstChip, oldPR]),
      desiredSpans: PlainTextStyledSpans(chips: [firstChip, newPR]),
      textLength: 180,
      forceFullRewrite: false
    )
    #expect(
      update
        == .incremental(
          resetRanges: [prRange],
          apply: PlainTextStyledSpans(chips: [newPR])
        ))
  }

  @Test func overlappingReferenceIsPreservedWhenTintedRangeIsRemoved() {
    let refRange = NSRange(location: 0, length: 7)
    let actual = PlainTextStyledSpans(references: [refRange], tinted: [refRange])
    let desired = PlainTextStyledSpans(references: [refRange])

    let update = PlainTextStylePlanner.planUpdate(
      previousBase: base,
      nextBase: base,
      actualSpans: actual,
      desiredSpans: desired,
      textLength: 20,
      forceFullRewrite: false
    )
    #expect(
      update
        == .incremental(
          resetRanges: [refRange],
          apply: PlainTextStyledSpans(references: [refRange])
        ))
  }

  @Test func splitStaleTintedSpansAreBothCleared() {
    let first = NSRange(location: 10, length: 3)
    let second = NSRange(location: 20, length: 4)
    let actual = PlainTextStyledSpans(tinted: [second, first])

    let update = PlainTextStylePlanner.planUpdate(
      previousBase: base,
      nextBase: base,
      actualSpans: actual,
      desiredSpans: .empty,
      textLength: 40,
      forceFullRewrite: false
    )
    #expect(update == .incremental(resetRanges: [first, second], apply: .empty))
  }

  @Test func baseStyleOrChipLineSpacingChangesTriggerFullRewrite() {
    let darkBase = PlainTextBaseStyle(enabled: true, dark: true, fontPointSize: 16, hasChipLineSpacing: false)
    let disabledBase = PlainTextBaseStyle(enabled: false, dark: false, fontPointSize: 16, hasChipLineSpacing: false)
    let largerFont = PlainTextBaseStyle(enabled: true, dark: false, fontPointSize: 18, hasChipLineSpacing: false)
    let chipSpan = PlainTextChipSpan(range: NSRange(location: 0, length: 10), token: "@report.ts")
    let withChip = PlainTextStyledSpans(chips: [chipSpan])

    #expect(
      PlainTextStylePlanner.planUpdate(
        previousBase: base, nextBase: darkBase, actualSpans: .empty, desiredSpans: .empty,
        textLength: 25, forceFullRewrite: false
      ) == .fullRewrite(.empty))
    #expect(
      PlainTextStylePlanner.planUpdate(
        previousBase: base, nextBase: disabledBase, actualSpans: .empty, desiredSpans: .empty,
        textLength: 25, forceFullRewrite: false
      ) == .fullRewrite(.empty))
    #expect(
      PlainTextStylePlanner.planUpdate(
        previousBase: base, nextBase: largerFont, actualSpans: .empty, desiredSpans: .empty,
        textLength: 25, forceFullRewrite: false
      ) == .fullRewrite(.empty))
    #expect(
      PlainTextStylePlanner.planUpdate(
        previousBase: base, nextBase: chipBase, actualSpans: .empty, desiredSpans: withChip,
        textLength: 25, forceFullRewrite: false
      ) == .fullRewrite(withChip))
    #expect(
      PlainTextStylePlanner.planUpdate(
        previousBase: chipBase, nextBase: base, actualSpans: withChip, desiredSpans: .empty,
        textLength: 25, forceFullRewrite: false
      ) == .fullRewrite(.empty))
  }

  @Test func wholeWordRangesAreSortedAndRespectBoundaries() {
    let text = "Check @b.ts, @a.ts and not@a.ts or @a.tsx then @b.ts."
    let ranges = PlainTextStylePlanner.wholeWordRanges(of: ["@b.ts", "@a.ts"], in: text)
    let substrings = ranges.map { (text as NSString).substring(with: $0) }
    #expect(substrings == ["@b.ts", "@a.ts", "@b.ts"])
    #expect(ranges[0].location < ranges[1].location)
    #expect(ranges[1].location < ranges[2].location)
  }
}

@Suite("PlainTextScrollMath")
struct PlainTextScrollMathTests {
  @Test func nonOverflowingContentDoesNotScrollAndResetsStaleOffset() {
    let atTop = PlainTextScrollMath.caretScroll(
      caretMinY: 42,
      caretMaxY: 63,
      currentOffsetY: 0,
      viewportHeight: 126,
      contentHeight: 63,
      topInset: 0,
      textTopInset: 0,
      textBottomInset: 0
    )
    #expect(atTop == PlainTextCaretScrollResult(targetOffsetY: nil, needsDeferredPass: false))

    let stale = PlainTextScrollMath.caretScroll(
      caretMinY: 42,
      caretMaxY: 63,
      currentOffsetY: 40,
      viewportHeight: 126,
      contentHeight: 84,
      topInset: 0,
      textTopInset: 0,
      textBottomInset: 0
    )
    #expect(stale == PlainTextCaretScrollResult(targetOffsetY: 0, needsDeferredPass: false))
  }

  @Test func scrollsLastLineIntoViewWhenCaretIsBelowViewport() {
    // 6-line viewport (126pt), 7 lines of content (147pt), caret on line 7 (126..147).
    let result = PlainTextScrollMath.caretScroll(
      caretMinY: 126,
      caretMaxY: 147,
      currentOffsetY: 0,
      viewportHeight: 126,
      contentHeight: 147,
      topInset: 0,
      textTopInset: 0,
      textBottomInset: 0
    )
    #expect(result == PlainTextCaretScrollResult(targetOffsetY: 21, needsDeferredPass: false))
  }

  @Test func keepsViewportStillWhenCaretIsAlreadyVisible() {
    // Viewport covers 80..206, caret is on line inside 120..141.
    let result = PlainTextScrollMath.caretScroll(
      caretMinY: 120,
      caretMaxY: 141,
      currentOffsetY: 80,
      viewportHeight: 126,
      contentHeight: 300,
      topInset: 0,
      textTopInset: 0,
      textBottomInset: 0
    )
    #expect(result == PlainTextCaretScrollResult(targetOffsetY: nil, needsDeferredPass: false))
  }

  @Test func scrollsUpWhenEditingAboveViewport() {
    let result = PlainTextScrollMath.caretScroll(
      caretMinY: 0,
      caretMaxY: 21,
      currentOffsetY: 126,
      viewportHeight: 126,
      contentHeight: 252,
      topInset: 0,
      textTopInset: 0,
      textBottomInset: 0
    )
    #expect(result == PlainTextCaretScrollResult(targetOffsetY: 0, needsDeferredPass: false))
  }

  @Test func requestsDeferredPassWhenTrailingNewlineExceedsReportedContentHeight() {
    // TextKit 2 reports caret on line 8 (147..168) before `contentSize.height` grows past 147.
    let result = PlainTextScrollMath.caretScroll(
      caretMinY: 147,
      caretMaxY: 168,
      currentOffsetY: 21,
      viewportHeight: 126,
      contentHeight: 147,
      topInset: 0,
      textTopInset: 0,
      textBottomInset: 0
    )
    #expect(result.needsDeferredPass)
  }

  @Test func reusesMaxHeightDuringImeCompositionAndMonotonicInserts() {
    let composing = PlainTextScrollMath.canReuseMaxHeight(
      cachedWidth: 320,
      proposedWidth: 320,
      cachedLines: 2...6,
      lines: 2...6,
      cachedFontSize: 16,
      fontSize: 16,
      cachedHasChipLineSpacing: false,
      hasChipLineSpacing: false,
      cachedClampedAtMax: true,
      cachedTextLength: 200,
      currentTextLength: 198,
      cachedChipCount: 0,
      currentChipCount: 0,
      isComposing: true,
      hadDeletionSinceCache: true
    )
    #expect(composing)

    let monotonicInsert = PlainTextScrollMath.canReuseMaxHeight(
      cachedWidth: 320,
      proposedWidth: 320,
      cachedLines: 2...6,
      lines: 2...6,
      cachedFontSize: 16,
      fontSize: 16,
      cachedHasChipLineSpacing: false,
      hasChipLineSpacing: false,
      cachedClampedAtMax: true,
      cachedTextLength: 200,
      currentTextLength: 205,
      cachedChipCount: 0,
      currentChipCount: 0,
      isComposing: false,
      hadDeletionSinceCache: false
    )
    #expect(monotonicInsert)

    let afterDeletion = PlainTextScrollMath.canReuseMaxHeight(
      cachedWidth: 320,
      proposedWidth: 320,
      cachedLines: 2...6,
      lines: 2...6,
      cachedFontSize: 16,
      fontSize: 16,
      cachedHasChipLineSpacing: false,
      hasChipLineSpacing: false,
      cachedClampedAtMax: true,
      cachedTextLength: 200,
      currentTextLength: 199,
      cachedChipCount: 0,
      currentChipCount: 0,
      isComposing: false,
      hadDeletionSinceCache: true
    )
    #expect(!afterDeletion)

    let widthChanged = PlainTextScrollMath.canReuseMaxHeight(
      cachedWidth: 320,
      proposedWidth: 380,
      cachedLines: 2...6,
      lines: 2...6,
      cachedFontSize: 16,
      fontSize: 16,
      cachedHasChipLineSpacing: false,
      hasChipLineSpacing: false,
      cachedClampedAtMax: true,
      cachedTextLength: 200,
      currentTextLength: 205,
      cachedChipCount: 0,
      currentChipCount: 0,
      isComposing: false,
      hadDeletionSinceCache: false
    )
    #expect(!widthChanged)

    let notYetClamped = PlainTextScrollMath.canReuseMaxHeight(
      cachedWidth: 320,
      proposedWidth: 320,
      cachedLines: 2...6,
      lines: 2...6,
      cachedFontSize: 16,
      fontSize: 16,
      cachedHasChipLineSpacing: false,
      hasChipLineSpacing: false,
      cachedClampedAtMax: false,
      cachedTextLength: 50,
      currentTextLength: 55,
      cachedChipCount: 0,
      currentChipCount: 0,
      isComposing: false,
      hadDeletionSinceCache: false
    )
    #expect(!notYetClamped)
  }
}
