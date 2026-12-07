import Foundation
import Testing

@testable import KettuKit

struct MathMarkupTests {
  /// 使用与 iOS 端一致的 Foundation Markdown 解析器提取所有行内公式与块级 `math` 代码块。
  private func extractFormulas(from markdown: String) throws -> (inline: [String], display: [String]) {
    let prepared = MathMarkup.prepare(markdown)
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
    let parsed = try AttributedString(markdown: prepared, options: options)

    var inline: [String] = []
    var displayBlocks: [Int: String] = [:]
    var displayOrder: [Int] = []

    for run in parsed.runs {
      let text = String(parsed[run.range].characters)
      if let intent = run.presentationIntent,
        let codeBlock = intent.components.first(where: {
          if case .codeBlock(let lang) = $0.kind, lang?.lowercased() == "math" { return true }
          return false
        })
      {
        if displayBlocks[codeBlock.identity] == nil {
          displayOrder.append(codeBlock.identity)
        }
        displayBlocks[codeBlock.identity, default: ""] += text
        continue
      }
      if run.inlinePresentationIntent?.contains(.code) == true, let tex = MathMarkup.tex(text) {
        inline.append(tex)
      }
    }

    let display = displayOrder.compactMap {
      displayBlocks[$0]?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return (inline, display)
  }

  @Test func parsesScreenshotMarkdownWithBoldListAndTableBackslashParens() throws {
    let markdown = #"""
      - **二阶行列式因子 \(D_2\)** 取整个矩阵的行列式，因为二阶子式只有这一个。

      结果统一写成**首一多项式**，也就是把最高次项的系数化为 \(1\)。公因式只有非零常数时，\(D_1\) 就写成 \(1\)。

      | 矩阵 | \(D_1\) | \(D_2\) |
      | --- | --- | --- |
      | \(\lambda I - M\) | \(1\) | \((\lambda - 2)^2\) |
      | \(\lambda I - D\) | \(\lambda - 2\) | \((\lambda - 2)^2\) |

      这就看出了一阶因子的作用：这两个矩阵的行列式相同，\(D_1\) 却能把它们区分开。
      """#

    let extracted = try extractFormulas(from: markdown)
    #expect(extracted.display.isEmpty)
    #expect(
      extracted.inline == [
        "D_2",
        "1",
        "D_1",
        "1",
        "D_1",
        "D_2",
        #"\lambda I - M"#,
        "1",
        #"(\lambda - 2)^2"#,
        #"\lambda I - D"#,
        #"\lambda - 2"#,
        #"(\lambda - 2)^2"#,
        "D_1",
      ])
  }

  @Test func parsesSingleDollarByPandocCurrencySafeRules() throws {
    let markdown = #"""
      欧拉公式 $e^{i\pi} + 1 = 0$，以及设 $x_1, x_2 \in \mathbb{R}$。
      价格 $5 to $10、区间 $10-$20、比例 $5/$10、转义 \$x\$ 与变量 $5. Use `$HOME` 保持普通文本。
      公式内含转义美元符号：$\text{\$5} + x$，以及反斜杠后接公式：\\$a+b$。
      """#

    let extracted = try extractFormulas(from: markdown)
    #expect(extracted.display.isEmpty)
    #expect(
      extracted.inline == [
        #"e^{i\pi} + 1 = 0"#,
        #"x_1, x_2 \in \mathbb{R}"#,
        #"\text{\$5} + x"#,
        "a+b",
      ])

    // 验证价格文本原样保留，不含哨兵字符。
    let prepared = MathMarkup.prepare(markdown)
    #expect(prepared.contains("价格 $5 to $10"))
    #expect(prepared.contains("$10-$20"))
    #expect(prepared.contains("$5/$10"))
    #expect(prepared.contains("`$HOME`"))
  }

  @Test func parsesDoubleDollarDisplayAndInline() throws {
    let markdown = #"""
      行内双美元 $$a^2 + b^2 = c^2$$ 与另一个 $$x_0$$ 在同一行。

      $$E = mc^2$$

      $$
      \int_0^1 x^2 \, dx = \frac{1}{3}
      $$

      未闭合 $$x + y 保持原文。
      """#

    let extracted = try extractFormulas(from: markdown)
    #expect(extracted.inline == ["a^2 + b^2 = c^2", "x_0"])
    #expect(
      extracted.display == [
        "E = mc^2",
        #"\int_0^1 x^2 \, dx = \frac{1}{3}"#,
      ])
    #expect(MathMarkup.prepare(markdown).contains("未闭合 $$x + y"))
  }

  @Test func parsesBracketDisplayAndInlineMath() throws {
    let markdown = #"""
      行内方括号 \[a + b\] 与 \[c + d\] 都在同一行。

      \[ \det(\lambda I - M) = (\lambda - 2)^2 \]

      \[
      A = \begin{pmatrix}
        2 & 1 \\
        0 & 2
      \end{pmatrix}
      \]

      > \[
      > x^2 + y^2 = 1
      > \]

      - \[
        \sum_{i=1}^n i = \frac{n(n+1)}{2}
        \]
      """#

    let extracted = try extractFormulas(from: markdown)
    #expect(extracted.inline == ["a + b", "c + d"])
    #expect(extracted.display.count == 4)
    #expect(extracted.display[0] == #"\det(\lambda I - M) = (\lambda - 2)^2"#)
    #expect(extracted.display[1].contains(#"\begin{pmatrix}"#))
    #expect(extracted.display[2] == "x^2 + y^2 = 1")
    #expect(extracted.display[3] == #"\sum_{i=1}^n i = \frac{n(n+1)}{2}"#)
  }

  @Test func protectsCodeFencesIndentedCodeInlineCodeAndEscapes() throws {
    let markdown = #"""
      行内代码 `$x^2$`、`\(D_1\)`、`\[a+b\]`、`` `$y$` `` 不应被解析。
      转义括号 \\(not math\) 与 \\[not block\\] 不应被解析。

      ```tex
      $x^2$
      \[
      y = mx + b
      \]
      ```

          \[
          indented code stays text
          \]
      """#

    let extracted = try extractFormulas(from: markdown)
    #expect(extracted.inline.isEmpty)
    #expect(extracted.display.isEmpty)
  }

  @Test func keepsUnclosedMultilineDisplayMathUnchangedWhileStreaming() {
    let unclosedBracket = """
      推导过程：
      \\[
      x = 1 + 2
      """
    #expect(MathMarkup.prepare(unclosedBracket) == unclosedBracket)
    #expect(MathMarkup.opensMultilineBracketBlock("\\["))
    #expect(!MathMarkup.opensMultilineBracketBlock("\\[ x = 1 \\]"))
    #expect(MathMarkup.closesMultilineBracketBlock("\\]"))
    #expect(MathMarkup.closesMultilineBracketBlock("  x + 1 \\]  "))
    #expect(!MathMarkup.closesMultilineBracketBlock("\\] trailing text"))

    let unclosedDollar = """
      $$
      x = 1
      """
    #expect(MathMarkup.prepare(unclosedDollar) == unclosedDollar)
  }

  @Test func stripsSentinelSafely() {
    let raw = "\(MathMarkup.inlineMark)D_1"
    #expect(MathMarkup.tex(raw) == "D_1")
    #expect(MathMarkup.stripSentinel(raw) == "D_1")
    #expect(MathMarkup.tex("plain") == nil)
  }
}
