import Foundation
import Testing

@testable import KettuKit

@Suite struct PromptSuggestionTests {
  @Test func previewCollapsesWhitespaceAndDropsBlankText() {
    #expect(PromptSuggestion.previewText(nil) == nil)
    #expect(PromptSuggestion.previewText("   \n\t  ") == nil)
    #expect(PromptSuggestion.previewText("  Run\tthe\r\n  tests  \n now ") == "Run the tests now")
    #expect(PromptSuggestion.acceptedText("   \n  ") == nil)
    #expect(PromptSuggestion.acceptedText("Line 1\nLine 2") == "Line 1\nLine 2")
  }

  @Test func visibilityGuardMatchesDesktopIdleContract() {
    let base = PromptSuggestion.VisibilityInput(
      isConnected: true,
      status: .ready,
      isActivelyRunning: false,
      origin: .user
    )
    #expect(PromptSuggestion.canDisplay(base))

    // Waiting on background work is still idle for the user's next turn, and Bot main chats qualify too.
    var waitingBg = base
    waitingBg.status = .running
    waitingBg.isActivelyRunning = false
    waitingBg.origin = .botMain
    #expect(PromptSuggestion.canDisplay(waitingBg))

    // Any active run, modal state, non-empty draft, or read-only origin hides the suggestion.
    var offline = base
    offline.isConnected = false
    #expect(!PromptSuggestion.canDisplay(offline))

    var running = base
    running.isActivelyRunning = true
    #expect(!PromptSuggestion.canDisplay(running))

    var starting = base
    starting.status = .starting
    #expect(!PromptSuggestion.canDisplay(starting))

    var awaiting = base
    awaiting.status = .awaitingPermission
    #expect(!PromptSuggestion.canDisplay(awaiting))

    var taskOrigin = base
    taskOrigin.origin = .task
    #expect(!PromptSuggestion.canDisplay(taskOrigin))

    var botWork = base
    botWork.origin = .botWork
    #expect(!PromptSuggestion.canDisplay(botWork))

    var withDraft = base
    withDraft.hasDraftText = true
    #expect(!PromptSuggestion.canDisplay(withDraft))

    var withAttachments = base
    withAttachments.hasAttachments = true
    #expect(!PromptSuggestion.canDisplay(withAttachments))

    var withPicker = base
    withPicker.isPickerOpen = true
    #expect(!PromptSuggestion.canDisplay(withPicker))

    var rewound = base
    rewound.isRewound = true
    #expect(!PromptSuggestion.canDisplay(rewound))

    var limitReached = base
    limitReached.hasLimitReached = true
    #expect(!PromptSuggestion.canDisplay(limitReached))

    var switching = base
    switching.isSwitchingAgent = true
    #expect(!PromptSuggestion.canDisplay(switching))
  }

  @Test func stateHandlesDismissalOptimisticSuppressionAndFailureRollback() {
    var state = PromptSuggestionState()
    state.observe(suggestion: "Run tests", isActivelyRunning: false)
    #expect(state.visible(from: "Run tests") == "Run tests")

    // Dismissing hides the current suggestion until a fresh one arrives.
    state.dismiss(current: "Run tests")
    #expect(state.visible(from: "Run tests") == nil)

    state.observe(suggestion: "Open a PR", isActivelyRunning: false)
    #expect(state.visible(from: "Open a PR") == "Open a PR")

    // Failed send before the host supersedes restores the suggestion.
    let failedHold = state.beginSend(current: "Open a PR")
    #expect(state.visible(from: "Open a PR") == nil)
    state.endSend(failedHold, failed: true)
    #expect(state.visible(from: "Open a PR") == "Open a PR")

    // Successful send keeps the sent turn's suggestion hidden until the host replaces or clears it.
    let sentHold = state.beginSend(current: "Open a PR")
    #expect(state.visible(from: "Open a PR") == nil)
    state.endSend(sentHold, failed: false)
    #expect(state.visible(from: "Open a PR") == nil)

    // A host clear followed by a new turn's suggestion makes the new one visible again.
    state.observe(suggestion: nil, isActivelyRunning: true)
    state.observe(suggestion: "Open a PR", isActivelyRunning: false)
    #expect(state.visible(from: "Open a PR") == "Open a PR")
  }

  @Test func threadStateDecodesAndClearsSuggestionPatch() throws {
    let snapshot = SessionSnapshot(
      session: [
        "id": "s-1",
        "agentId": "claude-code",
        "projectPath": "/tmp/app",
        "status": "ready",
        "config": [],
        "commands": [],
        "createdAt": 1,
        "updatedAt": 2,
        "origin": "user",
        "queue": [],
        "queuePaused": false,
        "suggestion": "Run unit tests",
      ],
      entries: [],
      seq: 1
    )
    var thread = try ThreadState(snapshot: snapshot)
    #expect(thread.session.suggestion == "Run unit tests")

    // Host clears suggestion with explicit null when the next turn starts.
    try thread.apply([.sessionUpdate(["suggestion": .null, "status": "running"])])
    #expect(thread.session.suggestion == nil)

    // Host delivers a new suggestion after the turn completes.
    try thread.apply([.sessionUpdate(["suggestion": "Ship to TestFlight", "status": "ready"])])
    #expect(thread.session.suggestion == "Ship to TestFlight")
  }

  @Test func hostSettingsDecodesAndPatchesPromptSuggestions() throws {
    let withSetting: JSONValue = ["sessionTitles": true, "promptSuggestions": true]
    let decoded: HostSettings.General = try withSetting.decode()
    #expect(decoded.promptSuggestions == true)

    let olderHost: JSONValue = ["sessionTitles": true]
    let decodedOlder: HostSettings.General = try olderHost.decode()
    #expect(decodedOlder.promptSuggestions == nil)

    let patch = HostSettingsPatch().promptSuggestions(false)
    #expect(patch.json["general"]?.objectValue?["promptSuggestions"]?.boolValue == false)
  }
}
