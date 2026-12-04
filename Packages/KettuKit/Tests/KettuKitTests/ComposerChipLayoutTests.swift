import Foundation
import KettuKit
import Testing

@Suite("ComposerChipSpec & LayoutMath")
struct ComposerChipLayoutTests {
  // Deterministic monospace width estimator (8pt per UTF-16 unit, 12pt for ellipsis) for unit tests.
  private static func monoWidth(_ text: String) -> Double {
    text.reduce(0) { sum, ch in
      if ch == "\u{2026}" { return sum + 12 }
      if ch.isASCII { return sum + 8 }
      return sum + 16
    }
  }

  @Test func extractsLinksAndTrimsUnbalancedTrailingPunctuation() {
    let text =
      "分析这个 review 是否需要修复？ https://github.com/owner/repo/pull/1103#pullrequestreview-6143013632, "
      + "再看 https://github.com/owner/repo/pull/58，以及 https://en.wikipedia.org/wiki/Swift_(programming_language)."
    let links = PlainTextStylePlanner.links(in: text)
    #expect(
      links == [
        "https://github.com/owner/repo/pull/1103#pullrequestreview-6143013632",
        "https://github.com/owner/repo/pull/58",
        "https://en.wikipedia.org/wiki/Swift_(programming_language)",
      ])

    let ranges = PlainTextStylePlanner.wholeWordRanges(of: links, in: text)
    let matched = ranges.map { (text as NSString).substring(with: $0) }
    #expect(matched == links)
  }

  @Test func trimsExtraClosingParenWithoutBreakingBalancedUrls() {
    let text =
      "Docs https://en.wikipedia.org/wiki/Swift_(programming_language)) and (https://github.com/owner/repo/pull/58) "
      + "（https://github.com/owner/repo/issues/99） done"
    let links = PlainTextStylePlanner.links(in: text)
    #expect(
      links == [
        "https://en.wikipedia.org/wiki/Swift_(programming_language)",
        "https://github.com/owner/repo/pull/58",
        "https://github.com/owner/repo/issues/99",
      ])
    let ranges = PlainTextStylePlanner.wholeWordRanges(of: links, in: text)
    #expect(ranges.map { (text as NSString).substring(with: $0) } == links)
  }

  @Test func parsesGitHubPullAndIssueLinksIncludingWwwAndAnchors() throws {
    let prReview = "https://github.com/owner/repo/pull/1103#pullrequestreview-6143013632"
    let prSpec = try #require(ComposerChipSpec.parse(prReview))
    #expect(prSpec.kind == .githubPull)
    #expect(prSpec.mark == "#")
    #expect(prSpec.hiddenLead == ("https://github.com/owner/repo/pull/" as NSString).length)
    #expect(prSpec.dimmedFrom == ("https://github.com/owner/repo/pull/1103" as NSString).length)
    #expect(prSpec.visibleBodyText(in: prReview) == "1103#pullrequestreview-6143013632")

    let plainPR = "https://github.com/owner/repo/pull/1103"
    let plainSpec = try #require(ComposerChipSpec.parse(plainPR))
    #expect(plainSpec.kind == .githubPull)
    #expect(plainSpec.dimmedFrom == nil)
    #expect(plainSpec.visibleBodyText(in: plainPR) == "1103")

    let wwwIssue = "https://www.github.com/owner/repo/issues/58#issuecomment-7349716006"
    let issueSpec = try #require(ComposerChipSpec.parse(wwwIssue))
    #expect(issueSpec.kind == .githubIssue)
    #expect(issueSpec.mark == "#")
    #expect(issueSpec.hiddenLead == ("https://www.github.com/owner/repo/issues/" as NSString).length)
    #expect(issueSpec.dimmedFrom == ("https://www.github.com/owner/repo/issues/58" as NSString).length)

    // Non-numeric PR segment should fall back to a regular web link instead of matching a prefix.
    let notAPR = "https://github.com/owner/repo/pull/1103abc"
    let webSpec = try #require(ComposerChipSpec.parse(notAPR))
    #expect(webSpec.kind == .webLink)
    #expect(webSpec.mark == nil)
  }

  @Test func parsesMentionsAndWebUrlsWithUtf16Safety() throws {
    #expect(ComposerChipSpec.parse("@") == nil)
    #expect(ComposerChipSpec.parse("https://www.") == nil)

    let fileMention = try #require(ComposerChipSpec.parse("@report.ts"))
    #expect(fileMention == ComposerChipSpec(kind: .mention(.file), mark: nil, hiddenLead: 1))
    let folderMention = try #require(ComposerChipSpec.parse("@src/"))
    #expect(folderMention.kind == .mention(.folder))
    let terminalMention = try #require(ComposerChipSpec.parse("@terminal:ab12"))
    #expect(terminalMention.kind == .mention(.terminal))

    let rfc = "https://www.rfc-editor.org/rfc/foo/bar/rfc4180#section-2"
    let rfcSpec = try #require(ComposerChipSpec.parse(rfc))
    #expect(rfcSpec.kind == .webLink)
    #expect(rfcSpec.hiddenLead == ("https://www." as NSString).length)
    #expect(rfcSpec.visibleBodyText(in: rfc) == "rfc-editor.org/\u{2026}/rfc4180#section-2")

    // Emoji inside the collapsed middle uses 2 UTF-16 code units; middle range must stay UTF-16 aligned.
    let emojiUrl = "https://example.com/a/🦊/b/file.txt"
    let emojiSpec = try #require(ComposerChipSpec.parse(emojiUrl))
    let middle = try #require(emojiSpec.middle)
    let nsEmojiUrl = emojiUrl as NSString
    #expect(nsEmojiUrl.substring(with: middle) == "a/🦊/b")
    #expect(emojiSpec.visibleBodyText(in: emojiUrl) == "example.com/\u{2026}/file.txt")
  }

  @Test func truncatesLongPrTitlesToFitContainerAndTrailingPunctuation() throws {
    let leadWidth = ComposerChipLayoutMath.leadWidth(mark: "#", measure: Self.monoWidth)
    let shortBodyWidth = Self.monoWidth("1103")
    let longTitle = "perf(outline): two-pointer bucketing and gap handling for large documents"

    // Short PR number leaves generous space for a truncated single-line title.
    let fitted = try #require(
      ComposerChipLayoutMath.fittedTrail(
        longTitle,
        leadWidth: leadWidth,
        bodyWidth: shortBodyWidth,
        maxChipWidth: 330,
        trailingReserve: 0,
        measure: Self.monoWidth
      ))
    #expect(fitted.hasSuffix(ComposerChipLayoutMath.ellipsis))
    let totalChipWidth =
      leadWidth + shortBodyWidth + ComposerChipLayoutMath.gap + Self.monoWidth(fitted) + ComposerChipLayoutMath.padding
    #expect(totalChipWidth <= 330 - ComposerChipLayoutMath.edgeSafetyInset)

    // Reserving width for immediately trailing Chinese comma keeps chip + comma within the line.
    let commaReserve = Self.monoWidth("，")
    let fittedWithComma = try #require(
      ComposerChipLayoutMath.fittedTrail(
        longTitle,
        leadWidth: leadWidth,
        bodyWidth: shortBodyWidth,
        maxChipWidth: 330,
        trailingReserve: commaReserve,
        measure: Self.monoWidth
      ))
    let totalWithComma =
      leadWidth + shortBodyWidth + ComposerChipLayoutMath.gap + Self.monoWidth(fittedWithComma)
      + ComposerChipLayoutMath.padding + commaReserve
    #expect(totalWithComma <= 330 - ComposerChipLayoutMath.edgeSafetyInset)

    // When a long review anchor consumes almost the entire line, omit trail instead of overflowing.
    let reviewBodyWidth = Self.monoWidth("1103#pullrequestreview-6143013632")
    let omitted = ComposerChipLayoutMath.fittedTrail(
      longTitle,
      leadWidth: leadWidth,
      bodyWidth: reviewBodyWidth,
      maxChipWidth: 330,
      trailingReserve: 0,
      measure: Self.monoWidth
    )
    #expect(omitted == nil)
  }

  @Test func trailingPunctuationRangeCapturesImmediateClosingMarks() {
    let text = "看 https://github.com/o/r/pull/1103，谢谢" as NSString
    let urlRange = text.range(of: "https://github.com/o/r/pull/1103")
    let trailing = ComposerChipLayoutMath.trailingPunctuationRange(after: urlRange, in: text)
    #expect(trailing != nil)
    if let trailing {
      #expect(text.substring(with: trailing) == "，")
    }

    let spaced = "看 https://github.com/o/r/pull/1103 谢谢" as NSString
    let spacedRange = spaced.range(of: "https://github.com/o/r/pull/1103")
    #expect(ComposerChipLayoutMath.trailingPunctuationRange(after: spacedRange, in: spaced) == nil)
  }

  @Test func continuationSegmentsNeverDrawIconOrMarkAndAvoidNegativeBox() {
    let tokenRange = NSRange(location: 20, length: 68)
    let hiddenLead = 35
    let leadWidth = 37.0

    // First line of a wrapped chip: draws icon and mark, does not draw trail.
    let firstLine = ComposerChipLayoutMath.segmentGeometry(
      tokenRange: tokenRange,
      segmentRange: NSRange(location: 20, length: 62),
      hiddenLead: hiddenLead,
      leadWidth: leadWidth,
      hasMark: true,
      hasTrail: true,
      lineOriginX: 0,
      segmentStartX: 0,
      textEndX: 250,
      visibleStartX: 37,
      trailingKern: 0
    )
    #expect(firstLine.startsToken)
    #expect(!firstLine.endsToken)
    #expect(firstLine.drawsIcon)
    #expect(firstLine.drawsMark)
    #expect(!firstLine.drawsTrail)
    #expect(firstLine.iconMinX == ComposerChipLayoutMath.padding)
    #expect(
      firstLine.markMinX == ComposerChipLayoutMath.padding + ComposerChipLayoutMath.iconSide
        + ComposerChipLayoutMath.gap)

    // Continuation line of the same chip: must NOT repeat icon or mark.
    let continuationLine = ComposerChipLayoutMath.segmentGeometry(
      tokenRange: tokenRange,
      segmentRange: NSRange(location: 82, length: 6),
      hiddenLead: hiddenLead,
      leadWidth: leadWidth,
      hasMark: true,
      hasTrail: false,
      lineOriginX: 0,
      segmentStartX: 0,
      textEndX: 54,
      visibleStartX: nil,
      trailingKern: 8
    )
    #expect(!continuationLine.startsToken)
    #expect(continuationLine.endsToken)
    #expect(!continuationLine.drawsIcon)
    #expect(!continuationLine.drawsMark)
    #expect(continuationLine.boxMinX == 0)
    #expect(continuationLine.boxMaxX == 62)
  }

  @Test func collapsesIconAndMarkIfVisibleTextWouldCollideOnStartingLine() {
    // Defensive guard: if TextKit ever fails to reserve leading width before visible glyphs,
    // never draw the icon or "#" over top of the visible characters.
    let tokenRange = NSRange(location: 0, length: 39)
    let collapsed = ComposerChipLayoutMath.segmentGeometry(
      tokenRange: tokenRange,
      segmentRange: tokenRange,
      hiddenLead: 35,
      leadWidth: 37,
      hasMark: true,
      hasTrail: false,
      lineOriginX: 0,
      segmentStartX: 0,
      textEndX: 32,
      visibleStartX: 2,
      trailingKern: 8
    )
    #expect(!collapsed.drawsIcon)
    #expect(!collapsed.drawsMark)
  }

  @Test func hiddenOnlyLeadingSegmentStillHasValidBoxWidth() {
    // Defensive guard: if an ultra-narrow container splits after the hidden prefix,
    // boxMaxX still covers leadWidth instead of collapsing to a zero-width sliver.
    let tokenRange = NSRange(location: 10, length: 39)
    let hiddenOnly = ComposerChipLayoutMath.segmentGeometry(
      tokenRange: tokenRange,
      segmentRange: NSRange(location: 10, length: 35),
      hiddenLead: 35,
      leadWidth: 37,
      hasMark: true,
      hasTrail: false,
      lineOriginX: 0,
      segmentStartX: 100,
      textEndX: 100.2,
      visibleStartX: nil,
      trailingKern: 0
    )
    #expect(hiddenOnly.startsToken)
    #expect(!hiddenOnly.endsToken)
    #expect(hiddenOnly.boxMinX == 100)
    #expect(hiddenOnly.boxMaxX >= 137)
  }
}
