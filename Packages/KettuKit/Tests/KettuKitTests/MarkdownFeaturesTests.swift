import Foundation
import Testing

@testable import KettuKit

struct MarkdownFeaturesTests {
  // MARK: - GitHub Alerts

  @Test func parsesAllFiveGitHubAlertKindsCaseInsensitively() {
    let cases: [(String, MarkdownAlertKind, String)] = [
      ("[!NOTE]\nUseful info", .note, "Useful info"),
      ("[!tip]  \nHelpful advice", .tip, "Helpful advice"),
      ("[!IMPORTANT]\r\nKey detail", .important, "Key detail"),
      ("[!Warning]\nBe careful", .warning, "Be careful"),
      ("[!CAUTION]", .caution, ""),
    ]
    for (input, expectedKind, expectedRest) in cases {
      let parsed = MarkdownAlerts.parseMarker(from: input)
      #expect(parsed?.kind == expectedKind)
      #expect(parsed?.remainder == expectedRest)
    }
  }

  @Test func ignoresInlineTextAfterAlertMarkerAndUnknownKinds() {
    #expect(MarkdownAlerts.parseMarker(from: "[!NOTE] inline text") == nil)
    #expect(MarkdownAlerts.parseMarker(from: "[!INFO]\nunknown") == nil)
    #expect(MarkdownAlerts.parseMarker(from: "Plain quote") == nil)
  }

  @Test func stripsAlertMarkerFromAttributedStringPreservingInlineStyles() throws {
    let md = "> [!TIP]  \n> 使用 **KaTeX** 渲染 `$x^2$` 与 [链接](https://kettu.sh)"
    let parsed = try AttributedString(
      markdown: md,
      options: .init(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
    )
    let stripped = MarkdownAlerts.parseMarker(from: parsed)
    #expect(stripped?.kind == .tip)
    let bodyText = stripped.map { String($0.body.characters) } ?? ""
    #expect(bodyText.contains("使用 KaTeX 渲染"))
    #expect(!bodyText.contains("[!TIP]"))
    let hasBold = stripped?.body.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
    let hasLink = stripped?.body.runs.contains { $0.link?.absoluteString == "https://kettu.sh" }
    #expect(hasBold == true)
    #expect(hasLink == true)
  }

  // MARK: - 裸 <svg> 自动围栏

  @Test func fencesSingleLineMultilineAndNestedInlineSvg() {
    let md = """
      示意图如下：

      <svg viewBox="0 0 100 100">
        <svg x="10" y="10"><circle cx="20" cy="20" r="10"/></svg>
        <rect width="100" height="100" fill="none"/>
      </svg> 后续正文

      <svg width="20" height="20"/>
      """
    let prepared = InlineSvgMarkup.prepare(md)
    #expect(prepared.contains("```svg\n<svg viewBox=\"0 0 100 100\">"))
    #expect(prepared.contains("</svg>\n```\n后续正文"))
    #expect(prepared.contains("```svg\n<svg width=\"20\" height=\"20\"/>\n```"))
  }

  @Test func protectsCodeFencesAndIndentedSvg() {
    let md = """
      ```html
      <svg><circle r="5"/></svg>
      ```

          <svg><rect width="10" height="10"/></svg>
      """
    #expect(InlineSvgMarkup.prepare(md) == md)
  }

  @Test func handlesStreamingVsFinishedUnclosedSvg() {
    let unclosed = "图示：\n<svg viewBox=\"0 0 200 100\">\n  <path d=\"M0 0 L10 10\"/>"
    #expect(InlineSvgMarkup.prepare(unclosed, streaming: false) == unclosed)
    let live = InlineSvgMarkup.prepare(unclosed, streaming: true)
    #expect(live.contains("```svg\n<svg viewBox=\"0 0 200 100\">"))
    #expect(!live.hasSuffix("```"))
  }

  @Test func usesLongerFenceWhenSvgContainsTripleBackticks() {
    let md = "<svg><text>```code```</text></svg>"
    let prepared = InlineSvgMarkup.prepare(md)
    #expect(prepared.hasPrefix("````svg\n"))
    #expect(prepared.hasSuffix("\n````"))
  }

  @Test func tracksSvgDepthForLongReplySplitting() {
    var depth = 0
    #expect(InlineSvgMarkup.startsInlineSvg("  <svg viewBox=\"0 0 10 10\">"))
    #expect(!InlineSvgMarkup.startsInlineSvg("    <svg viewBox=\"0 0 10 10\">"))
    InlineSvgMarkup.updateSvgDepth(in: "<svg><svg>", depth: &depth)
    #expect(depth == 2)
    InlineSvgMarkup.updateSvgDepth(in: "</svg>", depth: &depth)
    #expect(depth == 1)
    InlineSvgMarkup.updateSvgDepth(in: "</svg>", depth: &depth)
    #expect(depth == 0)
  }
}
