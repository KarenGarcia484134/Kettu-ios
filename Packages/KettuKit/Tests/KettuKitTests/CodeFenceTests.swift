import Foundation
import KettuHighlight
import Testing

@testable import KettuKit

struct CodeFenceTests {
  @Test func parsesPlainLanguage() {
    let ts = CodeFence(info: "ts")
    #expect(ts.language == "ts")
    #expect(ts.title == nil)
    #expect(ts.header == "ts")

    let swift = CodeFence(info: "swift")
    #expect(swift.language == "swift")
    #expect(swift.title == nil)
    #expect(swift.header == "swift")
  }

  @Test func parsesDoubleQuotedTitle() {
    let path = CodeFence(info: #"ts title="src/clock.ts""#)
    #expect(path.language == "ts")
    #expect(path.title == "src/clock.ts")
    #expect(path.header == "src/clock.ts")

    let spaced = CodeFence(info: #"ts title="my file.ts""#)
    #expect(spaced.language == "ts")
    #expect(spaced.title == "my file.ts")
    #expect(spaced.header == "my file.ts")

    let escaped = CodeFence(info: #"ts title="say \"hi\".ts""#)
    #expect(escaped.language == "ts")
    #expect(escaped.title == #"say "hi".ts"#)
    #expect(escaped.header == #"say "hi".ts"#)

    let windowsPath = CodeFence(info: #"ts title="src\clock.ts""#)
    #expect(windowsPath.language == "ts")
    #expect(windowsPath.title == #"src\clock.ts"#)
    #expect(windowsPath.header == #"src\clock.ts"#)
  }

  @Test func parsesSingleQuotedTitle() {
    let python = CodeFence(info: "python title='app.py'")
    #expect(python.language == "python")
    #expect(python.title == "app.py")
    #expect(python.header == "app.py")

    let spaced = CodeFence(info: "python title='my app.py'")
    #expect(spaced.language == "python")
    #expect(spaced.title == "my app.py")
    #expect(spaced.header == "my app.py")

    let escaped = CodeFence(info: #"python title='it\'s.py'"#)
    #expect(escaped.language == "python")
    #expect(escaped.title == "it's.py")
    #expect(escaped.header == "it's.py")
  }

  @Test func parsesUnquotedTitle() {
    let shell = CodeFence(info: "sh title=deploy.sh")
    #expect(shell.language == "sh")
    #expect(shell.title == "deploy.sh")
    #expect(shell.header == "deploy.sh")
  }

  @Test func parsesDesktopFilenameAliasesAndPathShortcuts() {
    for info in [
      #"ts filename="src/clock.ts""#,
      #"ts file="src/clock.ts""#,
      #"ts name="src/clock.ts""#,
      "ts filename='src/clock.ts'",
      "ts filename=src/clock.ts",
      "ts:src/clock.ts",
      "ts src/clock.ts",
    ] {
      let fence = CodeFence(info: info)
      #expect(fence.language == "ts", "\(info)")
      #expect(fence.title == "src/clock.ts", "\(info)")
      #expect(fence.header == "src/clock.ts", "\(info)")
    }
  }

  @Test func stripsExtraFenceMetadataWithoutTitle() {
    let braced = CodeFence(info: "ts {1,3} showLineNumbers")
    #expect(braced.language == "ts")
    #expect(braced.title == nil)
    #expect(braced.header == "ts")

    let attributes = CodeFence(info: #"ts {1, 3} highlight=1-3 showLineNumbers subtitle="ignored""#)
    #expect(attributes.language == "ts")
    #expect(attributes.title == nil)
    #expect(attributes.header == "ts")
  }

  @Test func handlesMetadataAroundTitleAndEdgeCases() {
    let surrounded = CodeFence(info: #"ts {1,3} title="src/clock.ts" showLineNumbers"#)
    #expect(surrounded.language == "ts")
    #expect(surrounded.title == "src/clock.ts")
    #expect(surrounded.header == "src/clock.ts")

    let quotedFake = CodeFence(info: #"ts note="not title=wrong" title="real.ts""#)
    #expect(quotedFake.language == "ts")
    #expect(quotedFake.title == "real.ts")
    #expect(quotedFake.header == "real.ts")

    let titleOverFilename = CodeFence(info: #"ts filename="a.ts" title="Clock""#)
    #expect(titleOverFilename.language == "ts")
    #expect(titleOverFilename.title == "Clock")
    #expect(titleOverFilename.header == "Clock")

    for emptyTitle in [#"ts title="""#, #"ts title="   ""#, "ts title=''", #"ts title="unclosed"#] {
      let fence = CodeFence(info: emptyTitle)
      #expect(fence.language == "ts", "\(emptyTitle)")
      #expect(fence.title == nil, "\(emptyTitle)")
      #expect(fence.header == "ts", "\(emptyTitle)")
    }

    let titleOnly = CodeFence(info: #"title="my file.ts""#)
    #expect(titleOnly.language == nil)
    #expect(titleOnly.title == "my file.ts")
    #expect(titleOnly.header == "my file.ts")
  }

  @Test func handlesEmptyAndWhitespaceInfoStrings() {
    for info in [nil, "", "   ", "\t  \n"] {
      let fence = CodeFence(info: info)
      #expect(fence.language == nil)
      #expect(fence.title == nil)
      #expect(fence.header == nil)
    }
  }

  @Test func parsesFencesExtractedFromFoundationMarkdown() throws {
    let markdown = """
      ```ts title="src/clock.ts"
      export const now = () => Date.now()
      ```

      ~~~python title='app.py'
      print("hello")
      ~~~

      ```sh title=deploy.sh
      echo deploy
      ```

      ```ts {1,3} showLineNumbers
      const x = 1
      ```

      ```
      plain text
      ```
      """
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
    let parsed = try AttributedString(markdown: markdown, options: options)
    var fences: [CodeFence] = []
    var seen: Set<Int> = []
    for (intent, _) in parsed.runs[\.presentationIntent] {
      for component in intent?.components ?? [] {
        if case .codeBlock(let hint) = component.kind, seen.insert(component.identity).inserted {
          fences.append(CodeFence(info: hint))
        }
      }
    }
    #expect(
      fences == [
        CodeFence(language: "ts", title: "src/clock.ts"),
        CodeFence(language: "python", title: "app.py"),
        CodeFence(language: "sh", title: "deploy.sh"),
        CodeFence(language: "ts", title: nil),
        CodeFence(language: nil, title: nil),
      ])
    #expect(fences.map(\.header) == ["src/clock.ts", "app.py", "deploy.sh", "ts", nil])
  }

  @Test func syntaxHighlightingUsesParsedLanguageWhenTitleIsHeader() throws {
    let rawInfo = #"ts title="src/clock.ts""#
    let fence = CodeFence(info: rawInfo)
    #expect(fence.header == "src/clock.ts")
    #expect(fence.language == "ts")
    // The raw info string cannot resolve a grammar, whereas the parsed language does.
    #expect(CodeLanguage(fenceLanguage: rawInfo) == nil)
    let grammar = try #require(CodeLanguage(fenceLanguage: fence.language))
    #expect(grammar == .typescript)

    let spans = SyntaxHighlighter.shared.spans(in: "export const clock: number = 42", language: grammar)
    #expect(!spans.isEmpty)

    // Verify other fence language mappings when titles or metadata are present.
    #expect(CodeLanguage(fenceLanguage: CodeFence(info: "python title='app.py'").language) == .python)
    #expect(CodeLanguage(fenceLanguage: CodeFence(info: "sh title=deploy.sh").language) == .bash)
    #expect(CodeLanguage(fenceLanguage: CodeFence(info: "swift {1,3} showLineNumbers").language) == .swift)
    #expect(CodeLanguage(fenceLanguage: CodeFence(info: nil).language) == nil)
  }
}
