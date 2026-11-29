import KettuKit
import Testing

@Suite("BlockRenderPolicy")
struct BlockRenderPolicyTests {
  @Test func snapshotPlanAvoids6xBitmapExplosionOn3xDisplays() {
    // Repro Mermaid sizes from a real iOS session on a 3x iPhone.
    let cases: [(Double, Double)] = [
      (814, 765),
      (828, 630),
      (283, 1029),
      (600, 240),
    ]
    for (width, height) in cases {
      let plan = BlockSnapshotSizing.plan(width: width, height: height, displayScale: 3, isMath: false)
      #expect(plan.estimatedPixelsWidth <= BlockSnapshotSizing.maxPixelSide + 1)
      #expect(plan.estimatedPixelsHeight <= BlockSnapshotSizing.maxPixelSide + 1)
      let pixels = plan.estimatedPixelsWidth * plan.estimatedPixelsHeight
      #expect(pixels <= BlockSnapshotSizing.maxImagePixels * 1.01)
      // At 4 bytes/pixel, each bitmap stays around 8 MB or less instead of 40-90 MB.
      #expect(pixels * 4 <= 8.5 * 1024 * 1024)
      // Still crisp enough for phone display and pinch-to-zoom.
      #expect(plan.estimatedPixelsWidth >= min(width * 1.5, BlockSnapshotSizing.maxPixelSide))
    }
  }

  @Test func inlineMathKeepsNativePointWidthAtScreenScale() {
    let plan = BlockSnapshotSizing.plan(width: 77, height: 31, displayScale: 3, isMath: true)
    #expect(abs(plan.snapshotWidth - 77) < 0.01)
    #expect(abs(plan.estimatedPixelsWidth - 231) < 0.1)
    #expect(abs(plan.estimatedPixelsHeight - 93) < 0.1)
  }

  @Test func cacheIndexNeverEvictsActiveOnScreenEntries() {
    var cache = BlockRenderCacheIndex<String>(maxKept: 4, maxBytes: 10 * 1024 * 1024)
    cache.retain("mermaid-1")
    cache.retain("mermaid-2")
    cache.retain("mermaid-3")
    cache.retain("svg-4")

    #expect(cache.record("mermaid-1", bytes: 8 * 1024 * 1024).isEmpty)
    #expect(cache.record("mermaid-2", bytes: 8 * 1024 * 1024).isEmpty)
    #expect(cache.record("mermaid-3", bytes: 8 * 1024 * 1024).isEmpty)
    #expect(cache.record("svg-4", bytes: 3 * 1024 * 1024).isEmpty)

    // None of the four on-screen diagrams were evicted even though total bytes exceed maxBytes.
    #expect(cache.order == ["mermaid-1", "mermaid-2", "mermaid-3", "svg-4"])
    #expect(cache.keptBytes == 27 * 1024 * 1024)

    // Once scrolled off-screen and released, excess entries are reclaimed in LRU order.
    let evicted1 = cache.release("mermaid-1")
    #expect(evicted1 == ["mermaid-1"])
    let evicted2 = cache.release("mermaid-2")
    #expect(evicted2 == ["mermaid-2"])
    #expect(cache.order == ["mermaid-3", "svg-4"])
    #expect(cache.keptBytes == 11 * 1024 * 1024)
  }

  @Test func trimMemoryPreservesActiveEntriesAndRecentOffScreenEntries() {
    var cache = BlockRenderCacheIndex<String>(maxKept: 64, maxBytes: 64 * 1024 * 1024)
    cache.retain("visible-1")
    _ = cache.record("visible-1", bytes: 1000)
    for index in 1...12 {
      _ = cache.record("off-\(index)", bytes: 1000)
    }
    cache.retain("visible-2")
    _ = cache.record("visible-2", bytes: 1000)

    let evicted = cache.trimMemory(keepingRecent: 4)
    #expect(evicted == (1...8).map { "off-\($0)" })
    #expect(cache.order.contains("visible-1"))
    #expect(cache.order.contains("visible-2"))
    #expect(cache.order.contains("off-9"))
    #expect(cache.order.contains("off-12"))
  }

  @Test func cacheIndexEvictsOldestOffScreenEntriesFirst() {
    var cache = BlockRenderCacheIndex<String>(maxKept: 2, maxBytes: 1024)
    _ = cache.record("a", bytes: 400)
    _ = cache.record("b", bytes: 400)
    cache.touch("a")
    let evicted = cache.record("c", bytes: 400)
    #expect(evicted == ["b"])
    #expect(cache.order == ["a", "c"])
    #expect(cache.keptBytes == 800)
  }
}
