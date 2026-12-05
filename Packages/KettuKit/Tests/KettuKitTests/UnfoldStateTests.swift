import Foundation
import KettuKit
import Testing

@Suite("UnfoldState")
struct UnfoldStateTests {
  @Test func startsClosedAndUnmounted() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    let state = UnfoldState(open: false)

    #expect(!state.mounted)
    #expect(!state.settled)
    #expect(!state.fading)
    #expect(!state.isAnimating)
    #expect(state.height(at: t0) == 0)
  }

  @Test func startsOpenAndSettledAtNaturalHeight() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = UnfoldState(open: true)

    #expect(state.mounted)
    #expect(state.settled)
    #expect(!state.isAnimating)
    #expect(state.height(at: t0) == nil)

    let started = state.measured(180, open: true, opening: 0.32, reduceMotion: false, at: t0)
    #expect(started == nil)
    #expect(state.natural == 180)
    #expect(state.settled)
    #expect(state.height(at: t0) == nil)
  }

  @Test func openingLifecycleKeepsMountedContinuouslyAndSettlesOnce() throws {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = UnfoldState(open: false)

    let openTransition = state.setOpen(true, opening: 0.38, reduceMotion: false, at: t0)
    #expect(openTransition.animateMount)
    #expect(openTransition.started == nil)
    #expect(state.mounted)
    #expect(!state.settled)
    #expect(!state.isAnimating)
    #expect(state.height(at: t0) == 0)

    // Initial zero height (for example ToolCallDetails before its onAppear flips `shown`) does not
    // start a zero-height run prematurely.
    let zeroRun = state.measured(0, open: true, opening: 0.38, reduceMotion: false, at: t0)
    #expect(zeroRun == nil)
    #expect(!state.isAnimating)
    #expect(state.mounted)

    // First positive height starts the single opening pass.
    let t1 = t0.addingTimeInterval(0.016)
    let startedRun = state.measured(200, open: true, opening: 0.38, reduceMotion: false, at: t1)
    let run = try #require(startedRun)
    #expect(run == UnfoldState.Run(from: 0, to: 200, start: t1, duration: 0.38, opening: true))
    #expect(state.mounted)
    #expect(state.isAnimating)
    #expect(state.height(at: t1) == 0)

    let mid = try #require(state.height(at: t1.addingTimeInterval(0.19)))
    #expect(mid > 180 && mid < 200)
    #expect(state.height(at: t1.addingTimeInterval(0.38)) == 200)

    // Dynamic growth while opening follows the larger natural height without starting a new run.
    let extraRun = state.measured(260, open: true, opening: 0.38, reduceMotion: false, at: t1.addingTimeInterval(0.2))
    #expect(extraRun == nil)
    #expect(state.height(at: t1.addingTimeInterval(0.38)) == 260)

    // Finishing the run keeps `mounted` true and releases the height constraint.
    let finished = state.finish(run)
    #expect(finished)
    #expect(state.mounted)
    #expect(state.settled)
    #expect(!state.isAnimating)
    #expect(state.height(at: t1.addingTimeInterval(0.4)) == nil)
  }

  @Test func closingFadesThenCollapsesAndUnmountsOnCompletion() throws {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = UnfoldState(open: true)
    state.measured(200, open: true, opening: 0.38, reduceMotion: false, at: t0)

    let closeTransition = state.setOpen(false, opening: 0.38, reduceMotion: false, at: t0)
    #expect(!closeTransition.animateMount)
    let run = try #require(closeTransition.started)
    #expect(run.from == 200)
    #expect(run.to == 0)
    #expect(!run.opening)
    #expect(state.fading)
    #expect(state.mounted)
    #expect(!state.settled)
    #expect(state.isAnimating)

    // Height holds during the initial fade-out lead-in.
    #expect(state.height(at: t0.addingTimeInterval(0.03)) == 200)
    // Halfway through the collapse pass (0.06 + 0.12 = 0.18s) ease-in-out quad sits at 100.
    let midClose = try #require(state.height(at: t0.addingTimeInterval(0.18)))
    #expect(abs(midClose - 100) < 0.0001)
    #expect(state.height(at: t0.addingTimeInterval(0.30)) == 0)
    #expect(state.mounted)

    let finished = state.finish(run)
    #expect(finished)
    #expect(!state.mounted)
    #expect(!state.settled)
    #expect(!state.isAnimating)
  }

  @Test func closingMidOpenStartsFromCurrentHeightAndIgnoresStaleFinish() throws {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = UnfoldState(open: false)
    state.setOpen(true, opening: 0.4, reduceMotion: false, at: t0)
    let startedOpen = state.measured(200, open: true, opening: 0.4, reduceMotion: false, at: t0)
    let openRun = try #require(startedOpen)

    let tMid = t0.addingTimeInterval(0.1)
    let expectedCurrent = try #require(state.height(at: tMid))
    let closeTransition = state.setOpen(false, opening: 0.4, reduceMotion: false, at: tMid)
    let closeRun = try #require(closeTransition.started)

    #expect(closeRun.from == expectedCurrent)
    #expect(closeRun.to == 0)

    // The superseded opening completion callback must not clear the closing run.
    let staleApplied = state.finish(openRun)
    #expect(!staleApplied)
    #expect(state.run == closeRun)
    #expect(state.mounted)

    let closeApplied = state.finish(closeRun)
    #expect(closeApplied)
    #expect(!state.mounted)
  }

  @Test func reopeningMidCloseResumesSmoothlyWithoutUnmountingOrStickingAtZero() throws {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = UnfoldState(open: true)
    state.measured(200, open: true, opening: 0.32, reduceMotion: false, at: t0)

    let closeTransition = state.setOpen(false, opening: 0.32, reduceMotion: false, at: t0)
    let closeRun = try #require(closeTransition.started)

    // Reopen midway through the closing pass while content is still mounted.
    let tMid = t0.addingTimeInterval(0.18)
    let reopenTransition = state.setOpen(true, opening: 0.32, reduceMotion: false, at: tMid)
    #expect(!reopenTransition.animateMount)
    let reopenRun = try #require(reopenTransition.started)
    #expect(abs(reopenRun.from - 100) < 0.0001)
    #expect(reopenRun.to == 200)
    #expect(reopenRun.opening)
    #expect(state.mounted)
    #expect(!state.fading)
    #expect(state.natural == 200)

    // Stale close timer must be ignored so the reopened content stays mounted.
    let staleCloseApplied = state.finish(closeRun)
    #expect(!staleCloseApplied)
    #expect(state.mounted)
    #expect(state.run == reopenRun)

    let reopenApplied = state.finish(reopenRun)
    #expect(reopenApplied)
    #expect(state.mounted)
    #expect(state.settled)
    #expect(state.height(at: tMid.addingTimeInterval(0.4)) == nil)
  }

  @Test func closingBeforeAnyHeightIsMeasuredUnmountsImmediately() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = UnfoldState(open: false)
    state.setOpen(true, opening: 0.32, reduceMotion: false, at: t0)
    #expect(state.mounted)

    let closeTransition = state.setOpen(false, opening: 0.32, reduceMotion: false, at: t0)
    #expect(closeTransition.started == nil)
    #expect(!state.mounted)
    #expect(!state.settled)
    #expect(!state.fading)
    #expect(!state.isAnimating)
  }

  @Test func reduceMotionSkipsAnimationAndResetsFading() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = UnfoldState(open: false)

    let openTransition = state.setOpen(true, opening: 0.38, reduceMotion: true, at: t0)
    #expect(!openTransition.animateMount)
    #expect(openTransition.started == nil)
    #expect(state.mounted)
    #expect(state.settled)
    #expect(!state.isAnimating)
    #expect(state.height(at: t0) == nil)

    let measuredRun = state.measured(150, open: true, opening: 0.38, reduceMotion: true, at: t0)
    #expect(measuredRun == nil)

    let closeTransition = state.setOpen(false, opening: 0.38, reduceMotion: true, at: t0)
    #expect(closeTransition.started == nil)
    #expect(!state.mounted)
    #expect(!state.settled)
    #expect(!state.fading)
    #expect(!state.isAnimating)
  }

  @Test func dynamicHeightChangeWhileSettledUpdatesNaturalForNextClose() throws {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = UnfoldState(open: true)
    state.measured(120, open: true, opening: 0.38, reduceMotion: false, at: t0)
    // Content grows while open and settled (for example nested StepRow opened or Show all tapped).
    let run = state.measured(340, open: true, opening: 0.38, reduceMotion: false, at: t0.addingTimeInterval(1))
    #expect(run == nil)
    #expect(state.height(at: t0.addingTimeInterval(1)) == nil)

    let closeTransition = state.setOpen(false, opening: 0.38, reduceMotion: false, at: t0.addingTimeInterval(2))
    let closeRun = try #require(closeTransition.started)
    #expect(closeRun.from == 340)
  }

  @Test func completionDelayIncludesSlackAndClampsToZero() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    let closeRun = UnfoldState.Run(from: 100, to: 0, start: t0.addingTimeInterval(0.06), duration: 0.24, opening: false)
    let delay = UnfoldState.completionDelay(for: closeRun, at: t0)
    #expect(abs(delay - 0.32) < 0.0001)

    let pastDelay = UnfoldState.completionDelay(for: closeRun, at: t0.addingTimeInterval(1.0))
    #expect(pastDelay == 0)
  }

  @Test func ignoresNonFiniteAndNegativeHeightMeasurements() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = UnfoldState(open: false)
    _ = state.setOpen(true, opening: 0.25, reduceMotion: false, at: t0)

    #expect(state.measured(.nan, open: true, opening: 0.25, reduceMotion: false, at: t0) == nil)
    #expect(state.measured(.infinity, open: true, opening: 0.25, reduceMotion: false, at: t0) == nil)
    #expect(state.measured(-40, open: true, opening: 0.25, reduceMotion: false, at: t0) == nil)
    #expect(state.natural == 0)
    #expect(state.run == nil)

    let started = state.measured(120, open: true, opening: 0.25, reduceMotion: false, at: t0)
    #expect(started != nil)
    let height = state.height(at: t0.addingTimeInterval(0.1))
    #expect(height != nil && height!.isFinite && height! >= 0)
  }
}
