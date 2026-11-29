import Foundation
import KettuKit
import Testing

@Suite("TreeFoldState")
struct TreeFoldStateTests {
  @Test func startsClosedAndUnmounted() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    let state = TreeFoldState(open: false)

    #expect(!state.mounted)
    #expect(!state.fading)
    #expect(!state.isAnimating)
    #expect(state.height(at: t0) == nil)
  }

  @Test func startsOpenAndSettledAtNaturalHeight() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = TreeFoldState(open: true)

    #expect(state.mounted)
    #expect(!state.fading)
    #expect(!state.isAnimating)
    #expect(state.height(at: t0) == nil)

    state.measured(96)
    #expect(state.natural == 96)
    #expect(!state.isAnimating)
    #expect(state.height(at: t0) == nil)
  }

  @Test func openingLifecycleKeepsMountedContinuouslyAndSettlesOnce() throws {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = TreeFoldState(open: false)

    let transition = state.setOpen(true, opening: 0.4, closing: 0.3, reduceMotion: false, at: t0)
    #expect(!transition.animateReduceMotion)
    let run = try #require(transition.started)
    #expect(run == TreeFoldState.Run(from: 0, to: nil, start: t0, duration: 0.4))
    #expect(state.mounted)
    #expect(!state.fading)
    #expect(state.isAnimating)
    #expect(state.height(at: t0) == 0)

    // 首次测量到子行高度后，高度按四次方缓出平滑跟随。
    state.measured(120)
    let mid = try #require(state.height(at: t0.addingTimeInterval(0.2)))
    #expect(abs(mid - 112.5) < 0.0001)
    #expect(state.height(at: t0.addingTimeInterval(0.4)) == 120)

    // 展开中途若新增子行导致自然高度增长，目标高度实时跟随而不重启新动画。
    state.measured(180)
    #expect(state.height(at: t0.addingTimeInterval(0.4)) == 180)

    // 动画完成后保持挂载、暂停时间轴并释放高度约束。
    let finished = state.finish(run)
    #expect(finished)
    #expect(state.mounted)
    #expect(!state.fading)
    #expect(!state.isAnimating)
    #expect(state.height(at: t0.addingTimeInterval(0.42)) == nil)

    // 静止展开状态下重复收到 open=true 不应再次启动动画。
    let duplicate = state.setOpen(true, opening: 0.4, closing: 0.3, reduceMotion: false, at: t0.addingTimeInterval(0.5))
    #expect(duplicate.started == nil)
    #expect(!state.isAnimating)
    #expect(state.mounted)
  }

  @Test func closingFadesThenCollapsesAndUnmountsOnCompletion() throws {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = TreeFoldState(open: true)
    state.measured(120)

    let transition = state.setOpen(false, opening: 0.4, closing: 0.3, reduceMotion: false, at: t0)
    #expect(!transition.animateReduceMotion)
    let run = try #require(transition.started)
    #expect(run.from == 120)
    #expect(run.to == 0)
    #expect(!run.isOpening)
    #expect(state.mounted)
    #expect(state.fading)
    #expect(state.isAnimating)

    // 50ms 淡出前导期内保持原高度。
    #expect(state.height(at: t0.addingTimeInterval(0.03)) == 120)
    // 收起过程过半（0.05 + 0.15 = 0.20s）处于一半高度。
    let mid = try #require(state.height(at: t0.addingTimeInterval(0.20)))
    #expect(abs(mid - 60) < 0.0001)
    #expect(state.height(at: t0.addingTimeInterval(0.35)) == 0)
    #expect(state.mounted)

    let finished = state.finish(run)
    #expect(finished)
    #expect(!state.mounted)
    #expect(!state.fading)
    #expect(!state.isAnimating)
  }

  @Test func closingMidOpenStartsFromCurrentHeightAndIgnoresStaleFinish() throws {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = TreeFoldState(open: false)
    let openTransition = state.setOpen(true, opening: 0.4, closing: 0.3, reduceMotion: false, at: t0)
    let openRun = try #require(openTransition.started)
    state.measured(160)

    let tMid = t0.addingTimeInterval(0.1)
    let expectedCurrent = try #require(state.height(at: tMid))
    let closeTransition = state.setOpen(false, opening: 0.4, closing: 0.3, reduceMotion: false, at: tMid)
    let closeRun = try #require(closeTransition.started)

    #expect(abs(closeRun.from - expectedCurrent) < 0.0001)
    #expect(closeRun.to == 0)
    #expect(state.mounted)
    #expect(state.fading)

    // 已被取代的展开结束回调必须被忽略，不能打断正在进行的收起动画。
    let staleApplied = state.finish(openRun)
    #expect(!staleApplied)
    #expect(state.run == closeRun)
    #expect(state.mounted)

    let closeApplied = state.finish(closeRun)
    #expect(closeApplied)
    #expect(!state.mounted)
    #expect(!state.fading)
  }

  @Test func reopeningMidCloseResumesFromCurrentHeightWithoutUnmounting() throws {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = TreeFoldState(open: true)
    state.measured(120)

    let closeTransition = state.setOpen(false, opening: 0.4, closing: 0.3, reduceMotion: false, at: t0)
    let closeRun = try #require(closeTransition.started)

    let tMid = t0.addingTimeInterval(0.20)
    let reopenTransition = state.setOpen(true, opening: 0.4, closing: 0.3, reduceMotion: false, at: tMid)
    let reopenRun = try #require(reopenTransition.started)
    #expect(abs(reopenRun.from - 60) < 0.0001)
    #expect(reopenRun.isOpening)
    #expect(state.mounted)
    #expect(!state.fading)

    // 过期的收起结束回调不得卸载已重新展开的内容。
    let staleApplied = state.finish(closeRun)
    #expect(!staleApplied)
    #expect(state.mounted)
    #expect(state.run == reopenRun)

    let reopenApplied = state.finish(reopenRun)
    #expect(reopenApplied)
    #expect(state.mounted)
    #expect(!state.isAnimating)
    #expect(state.height(at: tMid.addingTimeInterval(0.42)) == nil)
  }

  @Test func closingBeforeHeightMeasuredUnmountsImmediately() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = TreeFoldState(open: true)

    let transition = state.setOpen(false, opening: 0.4, closing: 0.3, reduceMotion: false, at: t0)
    #expect(transition.started == nil)
    #expect(!state.mounted)
    #expect(!state.fading)
    #expect(!state.isAnimating)
  }

  @Test func reduceMotionSkipsHeightRunAndSignalsFadeTransition() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var state = TreeFoldState(open: false)

    let openTransition = state.setOpen(true, opening: 0.4, closing: 0.3, reduceMotion: true, at: t0)
    #expect(openTransition.animateReduceMotion)
    #expect(openTransition.started == nil)
    #expect(state.mounted)
    #expect(!state.fading)
    #expect(!state.isAnimating)
    #expect(state.height(at: t0) == nil)

    let closeTransition = state.setOpen(false, opening: 0.4, closing: 0.3, reduceMotion: true, at: t0)
    #expect(closeTransition.animateReduceMotion)
    #expect(closeTransition.started == nil)
    #expect(!state.mounted)
    #expect(!state.fading)
    #expect(!state.isAnimating)
  }

  @Test func completionDelayIncludesSlackAndClampsToZero() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    let closeRun = TreeFoldState.Run(from: 100, to: 0, start: t0.addingTimeInterval(0.05), duration: 0.3)
    let delay = TreeFoldState.completionDelay(for: closeRun, at: t0)
    #expect(abs(delay - 0.37) < 0.0001)

    let pastDelay = TreeFoldState.completionDelay(for: closeRun, at: t0.addingTimeInterval(1.0))
    #expect(pastDelay == 0)
  }
}
