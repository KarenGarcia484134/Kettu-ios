import CoreGraphics
import Foundation
import KettuKit
import Testing

@Suite("GeometrySafety")
struct GeometrySafetyTests {
  @Test func finiteAndNonNegativeHelpersRejectNaNAndInfinities() {
    #expect(GeometrySafety.finite(42.5) == 42.5)
    #expect(GeometrySafety.finite(-12.0) == -12.0)
    #expect(GeometrySafety.finite(Double.nan, fallback: 7) == 7)
    #expect(GeometrySafety.finite(Double.infinity, fallback: 9) == 9)
    #expect(GeometrySafety.finite(-Double.infinity, fallback: .nan) == 0)

    #expect(GeometrySafety.nonNegativeFinite(CGFloat(24)) == 24)
    #expect(GeometrySafety.nonNegativeFinite(CGFloat(-18)) == 0)
    #expect(GeometrySafety.nonNegativeFinite(CGFloat.nan, fallback: 10) == 10)
    #expect(GeometrySafety.nonNegativeFinite(CGFloat.infinity, fallback: -5) == 0)
  }

  @Test func clampedAndProposalHelpersNeverPropagateNaNOrNegativeDimensions() {
    #expect(GeometrySafety.clamped(Double.nan, min: 8, max: 100) == 8)
    #expect(GeometrySafety.clamped(Double.infinity, min: 8, max: 100) == 100)
    #expect(GeometrySafety.clamped(-Double.infinity, min: 8, max: 100) == 8)
    #expect(GeometrySafety.clamped(50.0, min: 8, max: 100) == 50)

    #expect(GeometrySafety.proposalWidth(nil) == nil)
    #expect(GeometrySafety.proposalWidth(.infinity) == nil)
    #expect(GeometrySafety.proposalWidth(.nan) == nil)
    #expect(GeometrySafety.proposalWidth(-20) == 0)
    #expect(GeometrySafety.proposalWidth(320) == 320)

    #expect(GeometrySafety.cappedDimension(nil, max: 180) == 180)
    #expect(GeometrySafety.cappedDimension(.nan, max: 180) == 180)
    #expect(GeometrySafety.cappedDimension(.infinity, max: 180) == 180)
    #expect(GeometrySafety.cappedDimension(-12, max: 180) == 0)
    #expect(GeometrySafety.cappedDimension(120, max: 180) == 120)
    #expect(GeometrySafety.cappedDimension(240, max: 180) == 180)
  }

  @Test func quantizedBucketReturnsNilForNullOrInfiniteCoordinates() {
    #expect(GeometrySafety.quantizedBucket(CGRect.null.minY, step: 8) == nil)
    #expect(GeometrySafety.quantizedBucket(CGFloat.nan, step: 8) == nil)
    #expect(GeometrySafety.quantizedBucket(CGFloat.infinity, step: 8) == nil)
    #expect(GeometrySafety.quantizedBucket(-CGFloat.infinity, step: 8) == nil)
    #expect(GeometrySafety.quantizedBucket(Double.greatestFiniteMagnitude, step: 8) == nil)
    #expect(GeometrySafety.quantizedBucket(Double(120), step: 0) == nil)
    #expect(GeometrySafety.quantizedBucket(CGFloat(120), step: -4) == nil)

    #expect(GeometrySafety.quantizedBucket(CGFloat(124), step: 8) == 16)
    #expect(GeometrySafety.quantizedBucket(CGFloat(-20), step: 8) == -3)
  }

  @Test func safeIntClampsNaNInfinitiesAndOverflowBounds() {
    #expect(GeometrySafety.safeInt(Double.nan, in: 0...10) == 0)
    #expect(GeometrySafety.safeInt(Double.infinity, in: 0...10) == 10)
    #expect(GeometrySafety.safeInt(-Double.infinity, in: 0...10) == 0)
    #expect(GeometrySafety.safeInt(Double.greatestFiniteMagnitude, in: 0...Int.max) == Int.max)
    #expect(GeometrySafety.safeInt(-Double.greatestFiniteMagnitude, in: Int.min...0) == Int.min)
    #expect(GeometrySafety.safeInt(3.6, in: 0...10) == 4)
    #expect(GeometrySafety.safeInt(3.6, rounding: .down, in: 0...10) == 3)
    #expect(GeometrySafety.safeInt(3.1, rounding: .up, in: 0...10) == 4)
  }

  @Test func rectValidationAndMeaningfulDeltaRejectNullAndInfiniteFrames() {
    let valid = CGRect(x: 0, y: 44, width: 744, height: 1133)
    let jitter = CGRect(x: 0.2, y: 44.3, width: 744.1, height: 1133.2)
    let moved = CGRect(x: 0, y: 44, width: 820, height: 1133)

    #expect(GeometrySafety.isValidRect(valid))
    #expect(!GeometrySafety.isValidRect(.null))
    #expect(!GeometrySafety.isValidRect(.infinite))
    #expect(!GeometrySafety.isValidRect(CGRect(x: CGFloat.nan, y: 0, width: 100, height: 100)))
    #expect(!GeometrySafety.isValidRect(CGRect(x: 0, y: 0, width: -10, height: 100)))

    #expect(!GeometrySafety.rectChangedMeaningfully(from: valid, to: .null))
    #expect(!GeometrySafety.rectChangedMeaningfully(from: valid, to: .infinite))
    #expect(!GeometrySafety.rectChangedMeaningfully(from: valid, to: jitter))
    #expect(GeometrySafety.rectChangedMeaningfully(from: valid, to: moved))
    #expect(GeometrySafety.rectChangedMeaningfully(from: .null, to: valid))
  }

  @Test func splitSidebarVisibilityHandlesCompactToRegularTransitionsSafely() {
    let container = CGRect(x: 0, y: 0, width: 780, height: 840)
    let visibleSidebar = CGRect(x: 0, y: 0, width: 320, height: 840)
    let hiddenSidebar = CGRect(x: -320, y: 0, width: 320, height: 840)

    #expect(GeometrySafety.splitSidebarIsVisible(sidebarFrame: visibleSidebar, containerFrame: container) == true)
    #expect(GeometrySafety.splitSidebarIsVisible(sidebarFrame: hiddenSidebar, containerFrame: container) == false)
    #expect(GeometrySafety.splitSidebarIsVisible(sidebarFrame: .null, containerFrame: container) == nil)
    #expect(GeometrySafety.splitSidebarIsVisible(sidebarFrame: visibleSidebar, containerFrame: .null) == nil)
    #expect(GeometrySafety.splitSidebarIsVisible(sidebarFrame: visibleSidebar, containerFrame: .zero) == nil)
  }

  @Test func detentHeightsAndFitScaleRemainStrictlyPositiveAndFinite() {
    #expect(GeometrySafety.detentHeight(0, fallback: 260) == 260)
    #expect(GeometrySafety.detentHeight(.nan, fallback: 260) == 260)
    #expect(GeometrySafety.detentHeight(.infinity, fallback: 260) == 260)
    #expect(GeometrySafety.detentHeight(180, minimum: 260, fallback: 260) == 260)
    #expect(GeometrySafety.detentHeight(340, minimum: 260, fallback: 260) == 340)

    #expect(GeometrySafety.fittedDetentHeight(content: 0, extras: [44]) == nil)
    #expect(GeometrySafety.fittedDetentHeight(content: 200, extras: [.nan]) == nil)
    #expect(GeometrySafety.fittedDetentHeight(content: 200, extras: [44, 52], padding: 8) == 304)

    #expect(
      GeometrySafety.fitScale(contentWidth: 0, contentHeight: 100, containerWidth: 300, containerHeight: 200) == 1
    )
    #expect(
      GeometrySafety.fitScale(contentWidth: 1280, contentHeight: 720, containerWidth: 640, containerHeight: 720) == 0.5
    )
    #expect(
      GeometrySafety.fitScale(
        contentWidth: .nan, contentHeight: 720, containerWidth: 640, containerHeight: 360
      ) == 1
    )
  }

  @Test func overlayVerticalBoundsHandlesNullAreaAndNonFiniteControlTop() {
    let invalid = GeometrySafety.overlayVerticalBounds(area: .null, controlTop: .nan)
    #expect(invalid.above == 0)
    #expect(invalid.bottom == 7)
    #expect(invalid.totalHeight == 0)
    #expect(invalid.anchorY == 0)

    let normal = GeometrySafety.overlayVerticalBounds(
      area: CGRect(x: 0, y: 680, width: 390, height: 120),
      controlTop: 72,
      extraBottom: 7
    )
    #expect(normal.above == 680)
    #expect(normal.bottom == 55)
    #expect(normal.totalHeight == 800)
    #expect(normal.anchorY == 745)
  }
}
