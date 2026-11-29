import Foundation
import Testing

@testable import KettuKit

@Suite struct BotContextPreambleTests {
  @Test func stripsLeadingBotContextWithLFAndRoleInstructions() {
    let raw = """
      <kettu-bot-context>
      You are Kettu Bot "Dev Manager" (@dev, id=bot_123).
      Do NOT modify business project code directly from this main conversation.

      ## Role instructions (ROLE.md)
      Coordinate @dev work across repositories.
      </kettu-bot-context>

      Please check the release status for iOS.
      """
    let stripped = BotContextPreamble.strip(from: raw)
    #expect(stripped == "Please check the release status for iOS.")
    #expect(!stripped.contains("@dev"))
    #expect(!stripped.contains("ROLE.md"))
  }

  @Test func stripsLeadingBotContextWithCRLFAndMultipleBlankLinesWhileKeepingIndentation() {
    let raw =
      "<kettu-bot-context>\r\nYou are Kettu Bot \"Dev Manager\" (@dev, id=bot_1).\r\n</kettu-bot-context>\r\n   \r\n\t\r\n  indented first line\r\nsecond line"
    #expect(BotContextPreamble.strip(from: raw) == "  indented first line\r\nsecond line")
  }

  @Test func stripsConsecutiveLeadingBotContextBlocks() {
    let raw =
      "<kettu-bot-context>\nfirst\n</kettu-bot-context>\n\n<kettu-bot-context>\nsecond\n</kettu-bot-context>\n\nActual message"
    #expect(BotContextPreamble.strip(from: raw) == "Actual message")
  }

  @Test func returnsEmptyWhenMessageContainsOnlyBotContext() {
    let raw = "<kettu-bot-context>\nYou are Kettu Bot\n</kettu-bot-context>\n\n"
    #expect(BotContextPreamble.strip(from: raw) == "")
    #expect(BotContextPreamble.strip(from: "<kettu-bot-context>\nOnly context\n</kettu-bot-context>") == "")
  }

  @Test func preservesOrdinaryMessagesUnclosedTagsAndMidBodyTags() {
    let ordinary = "Regular message mentioning @dev and ROLE.md"
    #expect(BotContextPreamble.strip(from: ordinary) == ordinary)

    let midBody = "Inspect this block:\n<kettu-bot-context>\nYou are Kettu Bot\n</kettu-bot-context>\nthanks"
    #expect(BotContextPreamble.strip(from: midBody) == midBody)

    let unclosed = "<kettu-bot-context>\nNo closing tag here\nhello"
    #expect(BotContextPreamble.strip(from: unclosed) == unclosed)

    let inlineAfterOpen = "<kettu-bot-context> is a tag\n</kettu-bot-context>\nhello"
    #expect(BotContextPreamble.strip(from: inlineAfterOpen) == inlineAfterOpen)

    let inlineAfterClose = "<kettu-bot-context>\nbody\n</kettu-bot-context> inline text"
    #expect(BotContextPreamble.strip(from: inlineAfterClose) == inlineAfterClose)
  }

  @Test func sanitizesUserContentPlainTextDisplayContentAndOptimisticEchoMatching() {
    let preamble = "<kettu-bot-context>\nYou are Kettu Bot (@dev)\n</kettu-bot-context>"
    let legacyWithText: [UserContent] = [
      .text("\(preamble)\n\nShip build 21"),
      .ref(.link(uri: "https://kettu.sh", name: "Kettu")),
    ]
    #expect(legacyWithText.plainText == "Ship build 21")
    #expect(
      legacyWithText.displayContent == [.text("Ship build 21"), .ref(.link(uri: "https://kettu.sh", name: "Kettu"))])

    // Legacy host unshifted a standalone preamble text block ahead of an attachment-only message.
    let attachment = Attachment(id: "att_1", type: "image", name: "shot.png", mimeType: "image/png", size: 128)
    let legacyAttachmentOnly: [UserContent] = [
      .text(preamble),
      .ref(.attachment(attachment)),
    ]
    #expect(legacyAttachmentOnly.plainText == "")
    #expect(legacyAttachmentOnly.displayContent == [.ref(.attachment(attachment))])

    // Optimistic send matching recognizes the echoed message from a legacy host.
    let localSent: [UserContent] = [.text("Ship build 21")]
    let legacyEcho: [UserContent] = [.text("\(preamble)\r\n\r\nShip build 21")]
    #expect(OptimisticSendQueue.sameContent(localSent, legacyEcho))
  }
}
