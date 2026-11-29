import KettuKit
import Testing

@Suite("PlainTextFocusState")
struct PlainTextFocusStateTests {
  @Test func preservesInitialFocusRequestedBeforeEnteringWindow() {
    var state = PlainTextFocusState()

    let update = state.update(isFocused: true, isEnabled: true)
    #expect(state.wantsFocus)
    #expect(!update.shouldFocus)
    #expect(!update.shouldClearBinding)

    let attach = state.didMoveToWindow(hasWindow: true)
    #expect(state.hasEnteredWindow)
    #expect(state.inWindow)
    #expect(attach.shouldFocus)
    #expect(!attach.shouldResign)

    state.didBeginEditing()
    #expect(state.isFirstResponder)
    #expect(state.wantsFocus)
    #expect(!state.needsFocusSettling)
  }

  @Test func clearsFocusWhenLeavingWindowAndDoesNotReclaimOnReturn() {
    var state = PlainTextFocusState()
    state.didMoveToWindow(hasWindow: true)
    state.didBeginEditing()
    _ = state.update(isFocused: true, isEnabled: true)

    // Pushing an artifact detaches the session screen from its window.
    let detach = state.willMove(toWindow: false)
    #expect(!state.inWindow)
    #expect(!state.wantsFocus)
    #expect(detach.shouldResign)
    #expect(detach.shouldClearBinding)

    state.didEndEditing()
    _ = state.didMoveToWindow(hasWindow: false)
    #expect(!state.isFirstResponder)
    #expect(!state.wantsFocus)

    // Returning from the artifact re-attaches the session screen to the window.
    let reattach = state.didMoveToWindow(hasWindow: true)
    #expect(state.inWindow)
    #expect(!state.wantsFocus)
    #expect(!reattach.shouldFocus)
    #expect(!reattach.shouldResign)
    #expect(!state.needsFocusSettling)
  }

  @Test func ignoresStaleFocusUpdateWhileDetachedAfterBeingShown() {
    var state = PlainTextFocusState()
    state.didMoveToWindow(hasWindow: true)
    state.didBeginEditing()

    _ = state.willMove(toWindow: false)
    state.didEndEditing()
    _ = state.didMoveToWindow(hasWindow: false)

    // A SwiftUI update carrying a stale `isFocused = true` while off-screen must not re-arm focus.
    let stale = state.update(isFocused: true, isEnabled: true)
    #expect(!state.wantsFocus)
    #expect(!stale.shouldFocus)
    #expect(stale.shouldClearBinding)

    // Popping back must not pop the keyboard up over the composer.
    let reattach = state.didMoveToWindow(hasWindow: true)
    #expect(!reattach.shouldFocus)
  }

  @Test func handlesCancelledInteractivePopWithoutReclaimingFocus() {
    var state = PlainTextFocusState()
    state.didMoveToWindow(hasWindow: true)
    state.didBeginEditing()

    // Push artifact.
    _ = state.willMove(toWindow: false)
    state.didEndEditing()
    _ = state.didMoveToWindow(hasWindow: false)

    // Interactive edge-swipe begins (re-attaches) and is cancelled (detaches again).
    let swipeStart = state.didMoveToWindow(hasWindow: true)
    #expect(!swipeStart.shouldFocus)
    let swipeCancel = state.willMove(toWindow: false)
    #expect(!swipeCancel.shouldResign)
    #expect(!swipeCancel.shouldClearBinding)
    _ = state.didMoveToWindow(hasWindow: false)

    // Subsequent full pop completes cleanly with no stray focus.
    let popComplete = state.didMoveToWindow(hasWindow: true)
    #expect(!popComplete.shouldFocus)
    #expect(!state.wantsFocus)

    // User can tap the composer normally after returning.
    state.didBeginEditing()
    #expect(state.isFirstResponder)
    #expect(state.wantsFocus)
  }

  @Test func clearsWantsFocusWhenEditingEndsNaturally() {
    var state = PlainTextFocusState()
    state.didMoveToWindow(hasWindow: true)
    state.didBeginEditing()
    #expect(state.wantsFocus)

    state.didEndEditing()
    #expect(!state.isFirstResponder)
    #expect(!state.wantsFocus)

    // Detaching and returning after keyboard was dismissed naturally keeps focus off.
    _ = state.willMove(toWindow: false)
    _ = state.didMoveToWindow(hasWindow: false)
    let reattach = state.didMoveToWindow(hasWindow: true)
    #expect(!reattach.shouldFocus)
  }

  @Test func allowsExplicitRefocusAfterReturningToWindow() {
    var state = PlainTextFocusState()
    state.didMoveToWindow(hasWindow: true)
    state.didBeginEditing()
    _ = state.willMove(toWindow: false)
    state.didEndEditing()
    _ = state.didMoveToWindow(hasWindow: false)
    _ = state.didMoveToWindow(hasWindow: true)

    // Programmatic focus request (such as closing the model menu or tapping reply) works once back in window.
    let focus = state.update(isFocused: true, isEnabled: true)
    #expect(state.wantsFocus)
    #expect(focus.shouldFocus)
    #expect(state.needsFocusSettling)

    // Disabling the editor clears focus and resigns.
    state.didBeginEditing()
    let disabled = state.update(isFocused: true, isEnabled: false)
    #expect(!state.wantsFocus)
    #expect(disabled.shouldResign)
  }
}
