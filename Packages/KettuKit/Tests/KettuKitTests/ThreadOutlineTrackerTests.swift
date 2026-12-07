import KettuKit
import Testing

struct ThreadOutlineTrackerTests {
  private static func rows(_ count: Int) -> [String] {
    (0..<count).map { "u-\($0)" }
  }

  @Test func opensAtLatestMessageBeforeFirstScrollMeasurement() {
    var tracker = ThreadOutlineTracker()
    tracker.setRows(Self.rows(12))

    let resolved = tracker.resolve()
    #expect(resolved?.index == 11)
    #expect(resolved?.entryId == "u-11")
    #expect(resolved?.progress == 11)
  }

  @Test func highlightsLatestMessageAtBottomEvenWithInsetSlack() {
    var tracker = ThreadOutlineTracker()
    tracker.setViewTop(100)
    tracker.setRows(Self.rows(10))
    // Typical List at bottom after scrollTo(ConversationEnd): toEnd can be 6-12 pt due to bottom row insets.
    tracker.applyScroll(ThreadOutlineScroll(offset: 2400, toEnd: 10, viewportHeight: 700, contentHeight: 3110))
    tracker.setVisible("u-7", visible: true)
    tracker.recordMinY("u-7", minY: 130)
    tracker.setVisible("u-8", visible: true)
    tracker.recordMinY("u-8", minY: 360)
    tracker.setVisible("u-9", visible: true)
    tracker.recordMinY("u-9", minY: 590)

    let resolved = tracker.resolve()
    #expect(resolved?.index == 9)
    #expect(resolved?.entryId == "u-9")
    #expect(resolved?.progress == 9)
  }

  @Test func handlesAsyncOutlineRowsArrivingAfterInitialVisibilityCallbacks() {
    var tracker = ThreadOutlineTracker()
    tracker.setViewTop(100)
    tracker.setFollowing(false)
    tracker.applyScroll(ThreadOutlineScroll(offset: 1200, toEnd: 900, viewportHeight: 650, contentHeight: 2750))
    // Rows appear on screen before async sessions.outline returns.
    tracker.setVisible("u-4", visible: true)
    tracker.recordMinY("u-4", minY: 110)
    tracker.setVisible("u-5", visible: true)
    tracker.recordMinY("u-5", minY: 460)

    tracker.setRows(Self.rows(10))

    let resolved = tracker.resolve()
    #expect(resolved?.index == 4)
    #expect(resolved?.entryId == "u-4")
    #expect((resolved?.progress ?? -1) >= 4.0 && (resolved?.progress ?? 99) < 4.2)
  }

  @Test func staysAtLatestMessageWhenOpenedInsideLongReplyAndNudgedUp() {
    var tracker = ThreadOutlineTracker()
    tracker.setViewTop(100)
    tracker.setRows(Self.rows(20))
    // Last reply spans multiple screens: no user message has ever entered the viewport.
    tracker.applyScroll(ThreadOutlineScroll(offset: 8000, toEnd: 0, viewportHeight: 700, contentHeight: 8700))
    #expect(tracker.resolve()?.index == 19)

    // User nudges slightly upward so following turns off and toEnd > bottomTolerance, still inside u-19's reply.
    tracker.setFollowing(false)
    tracker.applyScroll(ThreadOutlineScroll(offset: 7940, toEnd: 60, viewportHeight: 700, contentHeight: 8700))

    let resolved = tracker.resolve()
    #expect(resolved?.index == 19)
    #expect(resolved?.entryId == "u-19")
  }

  @Test func iPadTallViewportSweepsSmoothlyFromBottomToTopWithoutJumpingToMiddle() {
    // 10 short turns (150 pt each = 1500 pt total) on an iPad viewport (1000 pt tall, 500 pt scroll travel).
    let turnHeight = 150.0
    let viewport = 1000.0
    let contentHeight = 1500.0
    let viewTop = 80.0

    var tracker = ThreadOutlineTracker()
    tracker.setViewTop(viewTop)
    tracker.setRows(Self.rows(10))
    tracker.setFollowing(false)

    var previousProgress = Double.infinity
    for offset in stride(from: 500.0, through: 0.0, by: -25.0) {
      let toEnd = contentHeight - viewport - offset
      tracker.applyScroll(
        ThreadOutlineScroll(offset: offset, toEnd: toEnd, viewportHeight: viewport, contentHeight: contentHeight)
      )
      for i in 0..<10 {
        let minY = viewTop + Double(i) * turnHeight - offset
        let onScreen = minY + turnHeight > viewTop && minY < viewTop + viewport
        tracker.setVisible("u-\(i)", visible: onScreen)
        if onScreen { tracker.recordMinY("u-\(i)", minY: minY) }
      }
      let resolved = try! #require(tracker.resolve())
      // Progress must move monotonically upward (non-increasing as offset decreases from bottom to top).
      #expect(resolved.progress <= previousProgress + 0.001)
      previousProgress = resolved.progress
    }

    // Verify exact endpoints: bottom highlights u-9, top highlights u-0.
    tracker.applyScroll(
      ThreadOutlineScroll(offset: 500, toEnd: 0, viewportHeight: viewport, contentHeight: contentHeight))
    #expect(tracker.resolve()?.index == 9)

    tracker.applyScroll(
      ThreadOutlineScroll(offset: 0, toEnd: 500, viewportHeight: viewport, contentHeight: contentHeight)
    )
    for i in 0..<10 {
      let minY = viewTop + Double(i) * turnHeight
      let onScreen = minY < viewTop + viewport
      tracker.setVisible("u-\(i)", visible: onScreen)
      if onScreen { tracker.recordMinY("u-\(i)", minY: minY) }
    }
    #expect(tracker.resolve()?.index == 0)
  }

  @Test func ignoresEarlyMinYRecordedBeforeFirstScrollOffsetAndSurvivesOffsetDrift() {
    var tracker = ThreadOutlineTracker()
    tracker.setViewTop(100)
    tracker.setRows(Self.rows(10))
    // Before first scroll callback arrives, row reports its screen minY.
    tracker.setVisible("u-9", visible: true)
    tracker.recordMinY("u-9", minY: 500)

    // Scroll settles at offset 4000 (not 0).
    tracker.applyScroll(ThreadOutlineScroll(offset: 4000, toEnd: 0, viewportHeight: 700, contentHeight: 4700))
    #expect(tracker.resolve()?.index == 9)

    // Scroll up into u-8's reply while u-9 moves down below focusY.
    tracker.setFollowing(false)
    tracker.applyScroll(ThreadOutlineScroll(offset: 3500, toEnd: 500, viewportHeight: 700, contentHeight: 4700))
    tracker.recordMinY("u-9", minY: 600)

    let resolved = tracker.resolve()
    // u-9 is below the focus line, so reading belongs to u-8 (never snaps to u-0).
    #expect(resolved?.index == 8)
    #expect(resolved?.entryId == "u-8")
  }

  @Test func invalidatingOffscreenPositionsPreservesOnScreenAndAnchorPosition() {
    var tracker = ThreadOutlineTracker()
    tracker.setViewTop(100)
    tracker.setRows(Self.rows(20))
    tracker.setFollowing(false)
    tracker.applyScroll(ThreadOutlineScroll(offset: 3000, toEnd: 2000, viewportHeight: 700, contentHeight: 5700))
    tracker.setVisible("u-12", visible: true)
    tracker.recordMinY("u-12", minY: 110)
    tracker.setVisible("u-13", visible: true)
    tracker.recordMinY("u-13", minY: 510)
    #expect(tracker.resolve()?.index == 12)

    // Earlier items are prepended above the window and contentOffset shifts by +1800 pt.
    tracker.invalidateOffscreenPositions()
    tracker.applyScroll(ThreadOutlineScroll(offset: 4800, toEnd: 2000, viewportHeight: 700, contentHeight: 7500))

    let resolved = tracker.resolve()
    #expect(resolved?.index == 12)
    #expect(resolved?.entryId == "u-12")
  }

  @Test func prunesStaleOffscreenTopsThatBreakMonotonicityAfterReflow() {
    var tracker = ThreadOutlineTracker()
    tracker.setViewTop(100)
    tracker.setRows(Self.rows(10))
    tracker.setFollowing(false)

    // Record u-3 offscreen at an old offset before a TextKit reflow shifted content down.
    tracker.applyScroll(ThreadOutlineScroll(offset: 1000, toEnd: 3000, viewportHeight: 700, contentHeight: 4700))
    tracker.setVisible("u-3", visible: true)
    tracker.recordMinY("u-3", minY: 200)  // offscreen top = 1200
    tracker.setVisible("u-3", visible: false)

    // After reflow, u-5 is actually on screen at top 1100 (smaller than stale u-3 = 1200).
    tracker.applyScroll(ThreadOutlineScroll(offset: 980, toEnd: 3000, viewportHeight: 700, contentHeight: 4680))
    tracker.setVisible("u-5", visible: true)
    tracker.recordMinY("u-5", minY: 120)  // live top = 1100

    let resolved = tracker.resolve()
    #expect(resolved?.index == 5)
    #expect(resolved?.entryId == "u-5")
  }

  @Test func shortThreadFitsViewportHighlightsLatestOnOpenAndRespectsExplicitSelection() {
    var tracker = ThreadOutlineTracker()
    tracker.setViewTop(100)
    tracker.setRows(Self.rows(3))
    tracker.applyScroll(ThreadOutlineScroll(offset: -100, toEnd: -300, viewportHeight: 700, contentHeight: 400))

    #expect(tracker.resolve()?.index == 2)

    tracker.setFollowing(false)
    tracker.setAnchor("u-0")
    #expect(tracker.resolve()?.index == 0)
  }

  @Test func resetClearsPreviousSessionState() {
    var tracker = ThreadOutlineTracker()
    tracker.setRows(Self.rows(10))
    tracker.setFollowing(false)
    tracker.setAnchor("u-2")
    tracker.applyScroll(ThreadOutlineScroll(offset: 500, toEnd: 2000, viewportHeight: 700, contentHeight: 3200))
    #expect(tracker.resolve()?.index == 2)

    tracker.reset()
    tracker.setRows(Self.rows(5))
    #expect(tracker.following == true)
    #expect(tracker.resolve()?.index == 4)
  }

  @Test func barLayoutAlignsEndpointsAndExpandsHitAreaAcrossFullTrack() {
    let layout = ThreadOutlineBarLayout(height: 600, count: 5)
    #expect(layout.span == 4 * layout.step)
    #expect(layout.y(forPosition: 0) == layout.top)
    #expect(layout.y(forPosition: 4) == layout.bottom)
    #expect(layout.y(forIndex: 4) == layout.bottom)
    // Symmetrically centered within container height.
    #expect(abs((layout.top - 0) - (600 - layout.bottom)) < 0.001)

    // Hit frame spans the full track plus vertical padding and clamps inside container.
    #expect(layout.hitFrameTop <= layout.top - ThreadOutlineBarLayout.defaultHitPadding + 0.001)
    #expect(
      layout.hitFrameTop + layout.hitFrameHeight >= layout.bottom + ThreadOutlineBarLayout.defaultHitPadding - 0.001)

    // Touch-to-index mapping hits every endpoint and interior tick reliably.
    #expect(layout.index(forY: 0) == 0)
    #expect(layout.index(forY: layout.top) == 0)
    #expect(layout.index(forY: layout.y(forIndex: 2)) == 2)
    #expect(layout.index(forY: layout.bottom) == 4)
    #expect(layout.index(forY: 600) == 4)
  }

  @Test func barLayoutSubsampledTicksAlwaysIncludeEndpointsAndMapHighlights() {
    let layout = ThreadOutlineBarLayout(height: 300, count: 200)
    let ticks = layout.tickIndices(minSpacing: 4)
    #expect(ticks.first == 0)
    #expect(ticks.last == 199)
    #expect(ticks.count < 200)

    // Every message index maps to a drawn representative tick.
    #expect(layout.representedTickIndex(for: 199, in: ticks) == 199)
    #expect(layout.representedTickIndex(for: 0, in: ticks) == 0)
    let midTick = try! #require(layout.representedTickIndex(for: 100, in: ticks))
    #expect(ticks.contains(midTick))

    // A find match between subsampled tick indices still lights up its nearest bucket tick.
    let hitSlot = ticks.indices.first { layout.tickHasHit(at: $0, in: ticks, hitIndices: [101]) }
    #expect(hitSlot != nil)
  }

  @Test func barLayoutTopClearanceKeepsTicksAndTouchStripBelowFloatingFindBar() {
    let layout = ThreadOutlineBarLayout(height: 300, count: 50, topClearance: 56)
    // 顶部刻度与触控条均须严格位于 FindBar 避让区域下方，不遮挡或抢占右侧关闭按钮。
    #expect(layout.top >= 56 + ThreadOutlineBarLayout.defaultRoomTop - 0.001)
    #expect(layout.bottom <= 300 - ThreadOutlineBarLayout.defaultRoomTop + 0.001)
    #expect(layout.hitFrameTop >= 56 - 0.001)
    #expect(layout.hitFrameTop + layout.hitFrameHeight <= 300 + 0.001)

    // 非法或超界 topClearance 自动收口到安全区间，不产生负高度或 NaN。
    let clamped = ThreadOutlineBarLayout(height: 200, count: 10, topClearance: 500)
    #expect(clamped.topClearance == 200)
    #expect(clamped.hitFrameHeight == 0)
    #expect(clamped.hitFrameTop == 200)

    let nanClearance = ThreadOutlineBarLayout(height: 300, count: 10, topClearance: .nan)
    #expect(nanClearance.topClearance == 0)
    #expect(nanClearance.top.isFinite)
  }

  @Test func rejectsNonFiniteGeometryAndDuplicateRowIdsWithoutTrapping() {
    let scroll = ThreadOutlineScroll.quantized(
      contentOffsetY: .nan,
      contentHeight: .infinity,
      containerHeight: -.infinity,
      topInset: .nan,
      bottomInset: .infinity
    )
    #expect(scroll.offset.isFinite)
    #expect(scroll.toEnd.isFinite)
    #expect(scroll.viewportHeight == 0)
    #expect(scroll.contentHeight == 0)

    let degenerateBar = ThreadOutlineBarLayout(
      height: .infinity,
      count: 50,
      roomTop: .nan,
      maxStep: .infinity
    )
    #expect(degenerateBar.containerHeight == 0)
    #expect(degenerateBar.top.isFinite)
    #expect(degenerateBar.clamp(.nan).isFinite)
    #expect(degenerateBar.index(forY: .nan) == 0)
    #expect(degenerateBar.index(forY: .infinity) == 0)
    #expect(!degenerateBar.tickIndices(minSpacing: .nan).isEmpty)
    #expect(!degenerateBar.tickHasHit(at: 1, in: [10, 5, 2], hitIndices: [7]))

    var tracker = ThreadOutlineTracker()
    tracker.setRows(["u-0", "u-1", "u-1", "u-2"])
    #expect(tracker.rowIds == ["u-0", "u-1", "u-2"])
    tracker.setViewTop(.infinity)
    #expect(tracker.viewTop == 0)
    tracker.recordMinY("u-1", minY: .nan)
    tracker.recordMinY("u-2", minY: .infinity)
    tracker.applyScroll(scroll)
    let resolved = tracker.resolve()
    #expect(resolved != nil)
    #expect(resolved?.progress.isFinite == true)
  }
}
