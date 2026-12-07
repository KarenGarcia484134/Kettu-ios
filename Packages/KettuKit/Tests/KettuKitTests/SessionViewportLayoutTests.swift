import KettuKit
import Testing

@Suite("SessionViewportLayout")
struct SessionViewportLayoutTests {
  // MARK: Vertical Bar Edge Resolution

  @Test func prefersSystemVerticalBarEdgeWhenProvided() {
    #expect(
      SessionViewportLayout.resolveVerticalBarEdge(
        systemEdge: .trailing,
        leadingSafeArea: 0,
        trailingSafeArea: 0,
        inSplitLayout: false
      ) == .trailing
    )
    #expect(
      SessionViewportLayout.resolveVerticalBarEdge(
        systemEdge: .leading,
        leadingSafeArea: 0,
        trailingSafeArea: 84,
        inSplitLayout: true
      ) == .leading
    )
  }

  @Test func infersVerticalBarFromAsymmetricOuterDisplaySafeAreas() {
    // Compact outer screen LTR: leading 0, trailing ~84 pt for the side vertical bar.
    #expect(
      SessionViewportLayout.resolveVerticalBarEdge(
        systemEdge: nil,
        leadingSafeArea: 0,
        trailingSafeArea: 84,
        inSplitLayout: false
      ) == .trailing
    )

    // Compact outer screen RTL: leading ~84 pt, trailing 0.
    #expect(
      SessionViewportLayout.resolveVerticalBarEdge(
        systemEdge: nil,
        leadingSafeArea: 84,
        trailingSafeArea: 0,
        inSplitLayout: false
      ) == .leading
    )
  }

  @Test func ignoresSymmetricLandscapeAndSplitLayoutSafeAreas() {
    // Symmetric landscape notch / Dynamic Island insets must not be treated as a side vertical bar.
    #expect(
      SessionViewportLayout.resolveVerticalBarEdge(
        systemEdge: nil,
        leadingSafeArea: 59,
        trailingSafeArea: 59,
        inSplitLayout: false
      ) == nil
    )

    // Standard portrait iPhone has zero horizontal safe areas.
    #expect(
      SessionViewportLayout.resolveVerticalBarEdge(
        systemEdge: nil,
        leadingSafeArea: 0,
        trailingSafeArea: 0,
        inSplitLayout: false
      ) == nil
    )

    // Split layout does not use the compact side vertical bar heuristic.
    #expect(
      SessionViewportLayout.resolveVerticalBarEdge(
        systemEdge: nil,
        leadingSafeArea: 0,
        trailingSafeArea: 84,
        inSplitLayout: true
      ) == nil
    )
  }

  // MARK: Navigation Title Width

  @Test func adaptsTitleWidthForHorizontalAndVerticalBars() {
    // Standard 393 pt iPhone horizontal bar reserves 150 pt for flanking Back + panel controls.
    #expect(
      SessionViewportLayout.titleWidth(
        containerWidth: 393,
        hasBackButton: true,
        hasWaitingBadge: false,
        verticalBarEdge: nil
      ) == 243
    )

    // 方案 C：待处理角标附着在 44pt 返回圆钮右上角，不再额外扣减横向标题宽度。
    #expect(
      SessionViewportLayout.titleWidth(
        containerWidth: 393,
        hasBackButton: true,
        hasWaitingBadge: true,
        verticalBarEdge: nil
      ) == 243
    )

    // 侧边竖向栏模式下同理，待处理角标不占用水平标题空间。
    #expect(
      SessionViewportLayout.titleWidth(
        containerWidth: 382,
        hasBackButton: true,
        hasWaitingBadge: true,
        verticalBarEdge: .trailing
      ) == 342
    )

    // On an outer display with a trailing vertical bar (382 pt safe width), Back and panel controls
    // move into the vertical bar so the horizontal title gets clean room without overflowing.
    #expect(
      SessionViewportLayout.titleWidth(
        containerWidth: 382,
        hasBackButton: true,
        hasWaitingBadge: false,
        verticalBarEdge: .trailing
      ) == 342
    )

    // Narrow unmeasured or degenerate widths stay safely bounded.
    #expect(
      SessionViewportLayout.titleWidth(
        containerWidth: 0,
        hasBackButton: true,
        hasWaitingBadge: false,
        verticalBarEdge: nil
      ) == SessionViewportLayout.fallbackTitleWidth
    )
    #expect(
      SessionViewportLayout.titleWidth(
        containerWidth: 110,
        hasBackButton: true,
        hasWaitingBadge: true,
        verticalBarEdge: nil
      ) == 86
    )
  }

  // MARK: Floating Overlays, Outline & User Bubble Sizing

  @Test func clampsFloatingMenusAndOutlineListWithinCompactOuterWidth() {
    // Standard 393 pt keeps preferred widths untouched.
    #expect(SessionViewportLayout.floatingCardWidth(preferred: 286, containerWidth: 393) == 286)
    #expect(SessionViewportLayout.outlineListWidth(containerWidth: 393, trailingInset: 22) == 300)

    // Narrow 300 pt safe area clamps menus inside margins so nothing clips off the leading edge.
    #expect(SessionViewportLayout.floatingCardWidth(preferred: 286, containerWidth: 300) == 268)
    #expect(SessionViewportLayout.outlineListWidth(containerWidth: 320, trailingInset: 30) == 274)

    // Mode menu tightens its 44 pt leading offset on compact 382 pt outer width so 330 pt fits cleanly.
    #expect(SessionViewportLayout.modeMenuLeadingPadding(containerWidth: 393) == 44)
    #expect(SessionViewportLayout.modeMenuLeadingPadding(containerWidth: 382) == 40)
    #expect(SessionViewportLayout.modeMenuLeadingPadding(containerWidth: 340) == 12)
  }

  @Test func addsOutlineTrailingClearanceOnlyForTrailingVerticalBar() {
    #expect(SessionViewportLayout.outlineTrailingInset(verticalBarEdge: .trailing) == 8)
    #expect(SessionViewportLayout.outlineTrailingInset(verticalBarEdge: .leading) == 0)
    #expect(SessionViewportLayout.outlineTrailingInset(verticalBarEdge: nil) == 0)

    // Preview card stays inside leading margin even with trailing vertical-bar clearance.
    #expect(SessionViewportLayout.outlinePreviewCardWidth(containerWidth: 382, trailingInset: 8) == 268)
    #expect(SessionViewportLayout.outlinePreviewCardWidth(containerWidth: 300, trailingInset: 8) == 230)
  }

  @Test func scalesUserBubbleLeadingInsetOnlyBelowStandardWidth() {
    #expect(SessionViewportLayout.userBubbleLeadingInset(containerWidth: 0) == 59)
    #expect(SessionViewportLayout.userBubbleLeadingInset(containerWidth: 393) == 59)
    #expect(SessionViewportLayout.userBubbleLeadingInset(containerWidth: 382) == 53)
    #expect(SessionViewportLayout.userBubbleLeadingInset(containerWidth: 300) == 42)
    #expect(SessionViewportLayout.userBubbleLeadingInset(containerWidth: 140) == 24)
  }

  // MARK: PlainTextEditor Width Normalization

  @Test func normalizesInfiniteZeroAndNilPlainTextWidthProposals() {
    #expect(
      SessionViewportLayout.plainTextWidth(
        proposedWidth: 342,
        lastLayoutWidth: 393,
        boundsWidth: 393
      ) == .exact(342)
    )
    #expect(
      SessionViewportLayout.plainTextWidth(
        proposedWidth: 0,
        lastLayoutWidth: 342,
        boundsWidth: 342
      ) == .zero
    )
    #expect(
      SessionViewportLayout.plainTextWidth(
        proposedWidth: .infinity,
        lastLayoutWidth: 342,
        boundsWidth: 300
      ) == .fallback(342)
    )
    #expect(
      SessionViewportLayout.plainTextWidth(
        proposedWidth: .nan,
        lastLayoutWidth: .infinity,
        boundsWidth: 310
      ) == .fallback(310)
    )
    #expect(
      SessionViewportLayout.plainTextWidth(
        proposedWidth: nil,
        lastLayoutWidth: nil,
        boundsWidth: 0
      ) == .fallback(SessionViewportLayout.defaultPlainTextFallbackWidth)
    )
  }

  // MARK: Viewport Measurement Thresholding

  @Test func ignoresSubThresholdViewportJitterAndSanitizesNonFiniteValues() {
    let base = SessionViewportMeasurement(width: 382, leadingSafeArea: 0, trailingSafeArea: 84)
    let jitter = SessionViewportMeasurement(width: 382.2, leadingSafeArea: 0, trailingSafeArea: 84.3)
    let moved = SessionViewportMeasurement(width: 393, leadingSafeArea: 0, trailingSafeArea: 0)
    let sanitized = SessionViewportMeasurement(width: .infinity, leadingSafeArea: -10, trailingSafeArea: .nan)

    #expect(!base.differsMeaningfully(from: jitter))
    #expect(base.differsMeaningfully(from: moved))
    #expect(sanitized == .unmeasured)
  }
}
