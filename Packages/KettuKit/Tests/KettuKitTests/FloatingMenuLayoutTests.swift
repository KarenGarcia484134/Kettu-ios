import CoreGraphics
import KettuKit
import Testing

@Suite("FloatingMenuLayout")
struct FloatingMenuLayoutTests {
  @Test func hugsShortContentWithoutExtraSpace() {
    // 3 projects + "No project" + divider + "Open a folder" ~= 236 pt, well below iPhone portrait room.
    let room = FloatingMenuLayout.maxHeightAbove(anchorY: 792, containerTop: 114)
    #expect(room == 670)

    let fit = FloatingMenuLayout.fit(contentHeight: 236, maxHeight: room)
    #expect(fit.height == 236)
    #expect(!fit.scrolls)
  }

  @Test func boundsLongProjectListBelowDynamicIslandNavigationBar() {
    // iPhone Pro portrait (852 pt tall): top safe area + nav bar = 114 pt, anchor at 792 pt.
    let containerTop: CGFloat = 114
    let anchorY: CGFloat = 792
    let room = FloatingMenuLayout.maxHeightAbove(anchorY: anchorY, containerTop: containerTop)
    #expect(room == 670)

    // 30 projects (~1380 pt) must scroll and keep the card top below safe area + margin.
    let fit = FloatingMenuLayout.fit(contentHeight: 1380, maxHeight: room)
    #expect(fit.scrolls)
    #expect(fit.height == 670)
    #expect(anchorY - fit.height == containerTop + FloatingMenuLayout.defaultTopMargin)
  }

  @Test func adaptsToSmallScreenIPhoneSEPortrait() {
    // iPhone SE (375x667): status bar (20) + nav bar (44) = 64 pt, tray anchor around 623 pt.
    let room = FloatingMenuLayout.maxHeightAbove(anchorY: 623, containerTop: 64)
    #expect(room == 551)

    let shortFit = FloatingMenuLayout.fit(contentHeight: 180, maxHeight: room)
    #expect(shortFit == FloatingMenuFit(height: 180, scrolls: false))

    let longFit = FloatingMenuLayout.fit(contentHeight: 960, maxHeight: room)
    #expect(longFit == FloatingMenuFit(height: 551, scrolls: true))
  }

  @Test func shrinksBelowNavigationBarWhenKeyboardIsOpenOnSmallScreen() {
    // iPhone SE with keyboard up (~260 pt): composer moves up, anchorY drops to 312 pt.
    let containerTop: CGFloat = 64
    let anchorY: CGFloat = 312
    let room = FloatingMenuLayout.maxHeightAbove(anchorY: anchorY, containerTop: containerTop)
    #expect(room == 240)
    #expect(anchorY - room >= containerTop + FloatingMenuLayout.defaultTopMargin)

    // Even in landscape with the keyboard up, never push past the top safe boundary.
    let landscapeRoom = FloatingMenuLayout.maxHeightAbove(anchorY: 168, containerTop: 32)
    #expect(landscapeRoom == 128)
    #expect(168 - landscapeRoom == 40)
  }

  @Test func adaptsToLargeScreenAndIPadSheetCoordinates() {
    // iPad sheet starting at y = 60 with 56 pt navigation bar -> containerTop = 116, anchor at 904.
    let sheetRoom = FloatingMenuLayout.maxHeightAbove(anchorY: 904, containerTop: 116)
    #expect(sheetRoom == 780)

    // Optional visual cap still honors the smaller of cap and safe room.
    let capped = FloatingMenuLayout.maxHeightAbove(anchorY: 904, containerTop: 116, maxCap: 640)
    #expect(capped == 640)
  }

  @Test func usesSafeFallbacksBeforeGeometryIsMeasured() {
    let unmeasuredAbove = FloatingMenuLayout.maxHeightAbove(anchorY: 0, containerTop: nil)
    #expect(unmeasuredAbove == FloatingMenuLayout.unmeasuredFallbackHeight)

    // When anchorY is known but containerTop is not yet measured, fall back to conservative top inset.
    let fallbackTopRoom = FloatingMenuLayout.maxHeightAbove(anchorY: 780, containerTop: nil)
    #expect(fallbackTopRoom == 780 - (FloatingMenuLayout.fallbackTopInset + FloatingMenuLayout.defaultTopMargin))

    let unmeasuredBelow = FloatingMenuLayout.maxHeightBelow(containerHeight: 0, topOffset: 100)
    #expect(unmeasuredBelow == FloatingMenuLayout.unmeasuredFallbackHeight)
  }

  @Test func boundsTopAnchoredMenusAboveBottomSafeArea() {
    // Full-screen ComputerMenuLayer ignoring safe area: 852 pt tall, pill ends at 112, bottom safe = 34.
    let portraitRoom = FloatingMenuLayout.maxHeightBelow(
      containerHeight: 852,
      topOffset: 118,
      bottomInset: 34,
      bottomMargin: 16
    )
    #expect(portraitRoom == 684)

    // Landscape phone (393 pt tall): tight vertical room must stay inside bounds.
    let landscapeRoom = FloatingMenuLayout.maxHeightBelow(
      containerHeight: 393,
      topOffset: 62,
      bottomInset: 21,
      bottomMargin: 16
    )
    #expect(landscapeRoom == 294)

    // Offset past container bottom clamps cleanly to zero instead of negative height.
    let cramped = FloatingMenuLayout.maxHeightBelow(containerHeight: 200, topOffset: 240, bottomInset: 20)
    #expect(cramped == 0)
  }

  @Test func splitsPinnedChromeAndScrollableBodyCorrectly() {
    // Project menu footer (~55 pt: MenuRule + Open a folder row) stays pinned in normal room.
    let normalBody = FloatingMenuLayout.scrollRegionMaxHeight(
      cardMaxHeight: 520,
      fixedFooterHeight: 55
    )
    #expect(normalBody == 453)
    #expect(FloatingMenuLayout.keepsPinnedChrome(cardMaxHeight: 520, fixedChromeHeight: 55))

    // Keyboard up on portrait SE (240 pt): 240 - 12 - 55 = 173 pt >= 88 pt -> still pinned.
    #expect(FloatingMenuLayout.keepsPinnedChrome(cardMaxHeight: 240, fixedChromeHeight: 55))

    // Landscape + keyboard (128 pt): 128 - 12 - 55 = 61 pt < 88 pt -> scroll entire card instead.
    #expect(!FloatingMenuLayout.keepsPinnedChrome(cardMaxHeight: 128, fixedChromeHeight: 55))

    // When chrome exceeds card height, scroll region clamps at zero.
    #expect(
      FloatingMenuLayout.scrollRegionMaxHeight(
        cardMaxHeight: 80,
        fixedHeaderHeight: 60,
        fixedFooterHeight: 55
      ) == 0
    )
  }

  @Test func clampsWidthAndLeadingOffsetSafely() {
    // Before container width is measured (0), keep natural clamped width instead of going negative.
    let unmeasuredWidth = FloatingMenuLayout.clampedWidth(
      naturalWidth: 260,
      minWidth: 232,
      maxWidth: 420,
      containerWidth: 0
    )
    #expect(unmeasuredWidth == 260)

    // Narrow screen clamps to container minus margins.
    let seWidth = FloatingMenuLayout.clampedWidth(
      naturalWidth: 410,
      minWidth: 232,
      maxWidth: 420,
      containerWidth: 375
    )
    #expect(seWidth == 351)

    // Leading offset keeps the card inside both left and right margins.
    let leftClamped = FloatingMenuLayout.leadingOffset(
      anchorMinX: 20,
      anchorLeadInset: 50,
      menuWidth: 260,
      containerWidth: 393
    )
    #expect(leftClamped == 12)

    let rightClamped = FloatingMenuLayout.leadingOffset(
      anchorMinX: 280,
      anchorLeadInset: 50,
      menuWidth: 260,
      containerWidth: 393
    )
    #expect(rightClamped == 121)
  }

  @Test func handlesNonFiniteAndNegativeInputsGracefully() {
    #expect(FloatingMenuLayout.maxHeightAbove(anchorY: .nan, containerTop: 100) == FloatingMenuLayout.unmeasuredFallbackHeight)
    #expect(FloatingMenuLayout.maxHeightAbove(anchorY: -40, containerTop: 100) == FloatingMenuLayout.unmeasuredFallbackHeight)
    #expect(FloatingMenuLayout.maxHeightAbove(anchorY: 80, containerTop: 114) == 0)
    #expect(FloatingMenuLayout.fit(contentHeight: -10, maxHeight: 200) == FloatingMenuFit(height: 0, scrolls: false))
    #expect(FloatingMenuLayout.fit(contentHeight: .infinity, maxHeight: 300) == FloatingMenuFit(height: 0, scrolls: false))
  }
}
