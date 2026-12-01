import KettuKit
import Testing

@Suite("ComputerMenuState")
struct ComputerMenuStateTests {
  @Test func startsClosedWithoutBlockingBackground() {
    let state = ComputerMenuState()
    #expect(!state.isOpen)
    #expect(!state.isTrackingPill)
    #expect(!state.blocksBackground)
  }

  @Test func tapOnPillOpensAndBlocksBackgroundAfterRelease() {
    var state = ComputerMenuState()

    let wasOpen = state.beginPillPress()
    #expect(!wasOpen)
    #expect(state.isOpen)
    #expect(state.isTrackingPill)
    #expect(!state.blocksBackground)

    let staysOpen = state.endPillPress(sliding: false, pickedRow: false, wasOpen: wasOpen)
    #expect(staysOpen)
    #expect(state.isOpen)
    #expect(!state.isTrackingPill)
    #expect(state.blocksBackground)
  }

  @Test func slideFromPillKeepsGestureUnblockedUntilReleaseThenCloses() {
    var state = ComputerMenuState()

    let wasOpen = state.beginPillPress()
    #expect(!wasOpen)
    #expect(!state.blocksBackground)

    let staysOpen = state.endPillPress(sliding: true, pickedRow: true, wasOpen: wasOpen)
    #expect(!staysOpen)
    #expect(!state.isOpen)
    #expect(!state.isTrackingPill)
    #expect(!state.blocksBackground)
  }

  @Test func slideFromPillReleasedOutsideRowsClosesCleanly() {
    var state = ComputerMenuState()

    let wasOpen = state.beginPillPress()
    let staysOpen = state.endPillPress(sliding: true, pickedRow: false, wasOpen: wasOpen)
    #expect(!staysOpen)
    #expect(!state.isOpen)
    #expect(!state.blocksBackground)
  }

  @Test func secondTapOnPillClosesAlreadyOpenMenu() {
    var state = ComputerMenuState()
    _ = state.open()
    #expect(state.blocksBackground)

    let wasOpen = state.beginPillPress()
    #expect(wasOpen)
    let staysOpen = state.endPillPress(sliding: false, pickedRow: false, wasOpen: wasOpen)
    #expect(!staysOpen)
    #expect(!state.isOpen)
    #expect(!state.blocksBackground)
  }

  @Test func cancelledPillPressRestoresBackgroundBarrier() {
    var state = ComputerMenuState()

    _ = state.beginPillPress()
    #expect(state.isOpen)
    #expect(state.isTrackingPill)
    #expect(!state.blocksBackground)

    state.cancelPillPress()
    #expect(state.isOpen)
    #expect(!state.isTrackingPill)
    #expect(state.blocksBackground)
  }

  @Test func dismissIsIdempotentAndClearsTrackingState() {
    var state = ComputerMenuState()
    let dismissedClosed = state.dismiss()
    #expect(!dismissedClosed)

    _ = state.beginPillPress()
    let dismissedOpen = state.dismiss()
    #expect(dismissedOpen)
    #expect(!state.isOpen)
    #expect(!state.isTrackingPill)
    #expect(!state.blocksBackground)
    let dismissedAgain = state.dismiss()
    #expect(!dismissedAgain)
  }

  @Test func toggleOpensAndClosesWithBarrier() {
    var state = ComputerMenuState()
    let opened = state.toggle()
    #expect(opened)
    #expect(state.isOpen)
    #expect(state.blocksBackground)

    let closed = state.toggle()
    #expect(!closed)
    #expect(!state.isOpen)
    #expect(!state.blocksBackground)
  }
}
