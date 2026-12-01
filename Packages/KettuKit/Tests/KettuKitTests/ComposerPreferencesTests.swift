import Foundation
import Testing

@testable import KettuKit

@Suite struct ComposerPreferencesTests {
  @Test func runningSendModeDefaultsAndUserDefaultsPersistence() {
    let suiteName = "sh.kettu.tests.composer-prefs.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    #expect(RunningSendMode.current(in: defaults) == .queue)
    #expect(!ComposerPreferences.returnToSend(in: defaults))

    defaults.set(RunningSendMode.steer.rawValue, forKey: RunningSendMode.storageKey)
    defaults.set(true, forKey: ComposerPreferences.returnToSendKey)
    #expect(RunningSendMode.current(in: defaults) == .steer)
    #expect(ComposerPreferences.returnToSend(in: defaults))

    // Unknown stored strings fall back safely to queueing.
    defaults.set("unexpected", forKey: RunningSendMode.storageKey)
    #expect(RunningSendMode.current(in: defaults) == .queue)
  }

  @Test func effectiveRunningSendModeRespectsAgentSteeringCapability() {
    #expect(RunningSendMode.queue.effectiveMode(supportsSteering: true) == .queue)
    #expect(RunningSendMode.queue.effectiveMode(supportsSteering: false) == .queue)
    #expect(RunningSendMode.steer.effectiveMode(supportsSteering: true) == .steer)
    #expect(RunningSendMode.steer.effectiveMode(supportsSteering: false) == .queue)
  }

  @Test func agentCapabilitiesDecodesSteeringFlagAndLegacyOmission() throws {
    let steered = try JSONDecoder().decode(
      AgentStatus.Capabilities.self,
      from: Data(#"{"steering":true,"forkSession":true}"#.utf8)
    )
    #expect(steered.steering == true)
    #expect(steered.forkSession == true)

    let nonSteered = try JSONDecoder().decode(
      AgentStatus.Capabilities.self,
      from: Data(#"{"steering":false}"#.utf8)
    )
    #expect(nonSteered.steering == false)

    let legacy = try JSONDecoder().decode(
      AgentStatus.Capabilities.self,
      from: Data(#"{"reports":true}"#.utf8)
    )
    #expect(legacy.steering == nil)
  }

  @Test func hardwareReturnWhenReturnToSendIsOn() {
    // Plain Return and Cmd+Return submit; Shift+Return and Option+Return insert a newline.
    #expect(
      ReturnKeyPolicy.resolveHardwareReturn(
        returnToSend: true, hasSubmitHandler: true, isComposing: false, modifiers: []
      ) == .submit
    )
    #expect(
      ReturnKeyPolicy.resolveHardwareReturn(
        returnToSend: true, hasSubmitHandler: true, isComposing: false, modifiers: .command
      ) == .submit
    )
    #expect(
      ReturnKeyPolicy.resolveHardwareReturn(
        returnToSend: true, hasSubmitHandler: true, isComposing: false, modifiers: .shift
      ) == .insertNewline
    )
    #expect(
      ReturnKeyPolicy.resolveHardwareReturn(
        returnToSend: true, hasSubmitHandler: true, isComposing: false, modifiers: .alternate
      ) == .insertNewline
    )
    #expect(
      ReturnKeyPolicy.resolveHardwareReturn(
        returnToSend: true, hasSubmitHandler: true, isComposing: false, modifiers: .control
      ) == .passthrough
    )
  }

  @Test func hardwareReturnWhenReturnToSendIsOff() {
    // Plain Return and Shift+Return pass through for newlines; Cmd+Return still submits.
    #expect(
      ReturnKeyPolicy.resolveHardwareReturn(
        returnToSend: false, hasSubmitHandler: true, isComposing: false, modifiers: []
      ) == .passthrough
    )
    #expect(
      ReturnKeyPolicy.resolveHardwareReturn(
        returnToSend: false, hasSubmitHandler: true, isComposing: false, modifiers: .shift
      ) == .passthrough
    )
    #expect(
      ReturnKeyPolicy.resolveHardwareReturn(
        returnToSend: false, hasSubmitHandler: true, isComposing: false, modifiers: .command
      ) == .submit
    )
  }

  @Test func hardwareReturnNeverInterceptsDuringIMECompositionOrWithoutHandler() {
    for modifiers: ReturnKeyModifiers in [[], .shift, .alternate, .command] {
      #expect(
        ReturnKeyPolicy.resolveHardwareReturn(
          returnToSend: true, hasSubmitHandler: true, isComposing: true, modifiers: modifiers
        ) == .passthrough
      )
      #expect(
        ReturnKeyPolicy.resolveHardwareReturn(
          returnToSend: true, hasSubmitHandler: false, isComposing: false, modifiers: modifiers
        ) == .passthrough
      )
    }
  }

  @Test func softReturnInterceptionGuardsIMECompositionPasteAndHardwareNewline() {
    #expect(
      ReturnKeyPolicy.shouldSubmitSoftReturn(
        returnToSend: true, hasSubmitHandler: true, isComposing: false, isPasting: false,
        isInsertingNewline: false, replacementText: "\n"
      )
    )
    // IME composition must commit marked text instead of sending prematurely.
    #expect(
      !ReturnKeyPolicy.shouldSubmitSoftReturn(
        returnToSend: true, hasSubmitHandler: true, isComposing: true, isPasting: false,
        isInsertingNewline: false, replacementText: "\n"
      )
    )
    // Pasted newline or hardware Shift+Return newline must not trigger submission.
    #expect(
      !ReturnKeyPolicy.shouldSubmitSoftReturn(
        returnToSend: true, hasSubmitHandler: true, isComposing: false, isPasting: true,
        isInsertingNewline: false, replacementText: "\n"
      )
    )
    #expect(
      !ReturnKeyPolicy.shouldSubmitSoftReturn(
        returnToSend: true, hasSubmitHandler: true, isComposing: false, isPasting: false,
        isInsertingNewline: true, replacementText: "\n"
      )
    )
    // Disabled setting, non-newline edits, and multi-line pastes pass through.
    #expect(
      !ReturnKeyPolicy.shouldSubmitSoftReturn(
        returnToSend: false, hasSubmitHandler: true, isComposing: false, isPasting: false,
        isInsertingNewline: false, replacementText: "\n"
      )
    )
    #expect(
      !ReturnKeyPolicy.shouldSubmitSoftReturn(
        returnToSend: true, hasSubmitHandler: true, isComposing: false, isPasting: false,
        isInsertingNewline: false, replacementText: "line1\nline2"
      )
    )
    #expect(
      !ReturnKeyPolicy.shouldSubmitSoftReturn(
        returnToSend: true, hasSubmitHandler: false, isComposing: false, isPasting: false,
        isInsertingNewline: false, replacementText: "\n"
      )
    )
  }
}
