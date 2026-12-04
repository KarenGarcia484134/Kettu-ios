import KettuKit
import Testing

@Suite("ThreadListScrollPlan")
struct ThreadListScrollPlanTests {
  // MARK: Row Index & Minimum Row Calculations

  @Test func mapsItemIndexWithOptionalLeadingRows() {
    #expect(
      ThreadListScrollPlan.rowIndex(
        itemIndex: 0,
        itemCount: 10,
        drawnStart: 0,
        hasEarlierSentinel: false,
        hasStepSentBack: false
      ) == 0
    )
    #expect(
      ThreadListScrollPlan.rowIndex(
        itemIndex: 35,
        itemCount: 50,
        drawnStart: 30,
        hasEarlierSentinel: true,
        hasStepSentBack: false
      ) == 6
    )
    #expect(
      ThreadListScrollPlan.rowIndex(
        itemIndex: 35,
        itemCount: 50,
        drawnStart: 30,
        hasEarlierSentinel: true,
        hasStepSentBack: true
      ) == 7
    )
  }

  @Test func returnsNilForItemsOutsideDrawnWindow() {
    #expect(
      ThreadListScrollPlan.rowIndex(
        itemIndex: 29,
        itemCount: 50,
        drawnStart: 30,
        hasEarlierSentinel: true,
        hasStepSentBack: false
      ) == nil
    )
    #expect(
      ThreadListScrollPlan.rowIndex(
        itemIndex: 50,
        itemCount: 50,
        drawnStart: 30,
        hasEarlierSentinel: true,
        hasStepSentBack: false
      ) == nil
    )
    #expect(
      ThreadListScrollPlan.rowIndex(
        itemIndex: -1,
        itemCount: 10,
        drawnStart: 0,
        hasEarlierSentinel: false,
        hasStepSentBack: false
      ) == nil
    )
  }

  @Test func computesExpectedMinimumRowsIncludingLeadingAndEndSentinel() {
    #expect(
      ThreadListScrollPlan.expectedMinimumRows(
        itemCount: 0,
        drawnStart: 0,
        hasEarlierSentinel: false,
        hasStepSentBack: false
      ) == 1
    )
    #expect(
      ThreadListScrollPlan.expectedMinimumRows(
        itemCount: 50,
        drawnStart: 30,
        hasEarlierSentinel: true,
        hasStepSentBack: true
      ) == 23
    )
    #expect(
      ThreadListScrollPlan.expectedMinimumRows(
        itemCount: 10,
        drawnStart: 20,
        hasEarlierSentinel: false,
        hasStepSentBack: false
      ) == 1
    )
  }

  // MARK: Bottom Target Resolution

  @Test func dropsImmediatelyWhenDetachedFromWindow() {
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 5),
        hasWindow: false,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [5],
        remainingRetries: 8
      ) == .drop
    )
    #expect(
      ThreadListScrollPlan.resolve(
        target: .item(rowIndex: 2, expectedMinimumRows: 5),
        hasWindow: false,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [5],
        remainingRetries: 8
      ) == .drop
    )
  }

  @Test func retriesWhileZeroBoundsOrUncommittedUpdatesThenDrops() {
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 5),
        hasWindow: true,
        hasNonZeroBounds: false,
        hasUncommittedUpdates: false,
        sectionItemCounts: [5],
        remainingRetries: 3
      ) == .retry
    )
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 5),
        hasWindow: true,
        hasNonZeroBounds: false,
        hasUncommittedUpdates: false,
        sectionItemCounts: [5],
        remainingRetries: 0
      ) == .drop
    )
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 5),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: true,
        sectionItemCounts: [5],
        remainingRetries: 2
      ) == .retry
    )
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 5),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: true,
        sectionItemCounts: [5],
        remainingRetries: 0
      ) == .drop
    )
  }

  @Test func retriesOnEmptyCollectionViewThenDropsWithoutOutOfBoundsIndexPath() {
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 1),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [],
        remainingRetries: 2
      ) == .retry
    )
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 1),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [],
        remainingRetries: 0
      ) == .drop
    )
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 1),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [0, 0],
        remainingRetries: 1
      ) == .retry
    )
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 1),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [0, 0],
        remainingRetries: 0
      ) == .drop
    )
  }

  @Test func resolvesBottomToLastNonEmptySectionAndWaitsForExpectedGrowth() {
    // Trailing empty section must be skipped so the returned index path stays in bounds.
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 5),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [3, 4, 0],
        remainingRetries: 4
      ) == .ready(section: 1, item: 3)
    )

    // Newly appended rows not yet committed: wait while retries remain.
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 22),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [20],
        remainingRetries: 3
      ) == .retry
    )

    // Retries exhausted with fewer rows than expected: clamp safely to the live last row.
    #expect(
      ThreadListScrollPlan.resolve(
        target: .bottom(expectedMinimumRows: 22),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [20],
        remainingRetries: 0
      ) == .ready(section: 0, item: 19)
    )
  }

  // MARK: Item Target Resolution

  @Test func resolvesInBoundsItemAndGuardsAgainstShrinkage() {
    #expect(
      ThreadListScrollPlan.resolve(
        target: .item(rowIndex: -1, expectedMinimumRows: 5),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [10],
        remainingRetries: 5
      ) == .drop
    )

    // Waiting for prepended/expanded rows to commit before scrolling to the target row.
    #expect(
      ThreadListScrollPlan.resolve(
        target: .item(rowIndex: 25, expectedMinimumRows: 52),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [21],
        remainingRetries: 4
      ) == .retry
    )

    // Once committed, scrolls directly to the target row.
    #expect(
      ThreadListScrollPlan.resolve(
        target: .item(rowIndex: 25, expectedMinimumRows: 52),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [52],
        remainingRetries: 3
      ) == .ready(section: 0, item: 25)
    )

    // If a reconnect shrank the list below the target row and retries run out, drop instead of crashing.
    #expect(
      ThreadListScrollPlan.resolve(
        target: .item(rowIndex: 25, expectedMinimumRows: 52),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [21],
        remainingRetries: 0
      ) == .drop
    )

    // If retries run out with fewer total rows than expected, still scroll when target itself is valid.
    #expect(
      ThreadListScrollPlan.resolve(
        target: .item(rowIndex: 10, expectedMinimumRows: 52),
        hasWindow: true,
        hasNonZeroBounds: true,
        hasUncommittedUpdates: false,
        sectionItemCounts: [21],
        remainingRetries: 0
      ) == .ready(section: 0, item: 10)
    )
  }
}
