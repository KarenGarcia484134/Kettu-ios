/// Pure index mapping and bounds validation for scrolling a conversation `List` via UIKit without
/// passing stale index paths into `UICollectionView.scrollToItem(at:at:animated:)`.
///
/// On iOS 26, `SwiftUI.UpdateCoalescingCollectionView.updateContent()` applies `ScrollViewProxy`
/// scroll targets inside the UIKit update cycle without checking live section/item counts. When
/// the backing collection view shrinks, swaps sessions, or has uncommitted updates, UIKit raises
/// `NSInternalInconsistencyException` (`SIGABRT`). Resolving targets against the live section
/// counts outside the update cycle guarantees every scroll target is strictly in bounds.
public enum ThreadListScrollPlan: Sendable {
  /// The intended row in the conversation list.
  public enum Target: Equatable, Sendable {
    /// Scroll to the trailing row of the list (the end sentinel).
    /// `expectedMinimumRows` is the minimum total row count expected once the latest state update
    /// has been committed to the backing collection view.
    case bottom(expectedMinimumRows: Int)
    /// Scroll to a specific row index in section 0.
    /// `expectedMinimumRows` guards against scrolling before newly expanded or prepended rows
    /// have been committed to the backing collection view.
    case item(rowIndex: Int, expectedMinimumRows: Int)
  }

  /// Outcome of validating a scroll target against the live collection view snapshot.
  public enum Resolution: Equatable, Sendable {
    /// Safe to pass `IndexPath(item: item, section: section)` to `UICollectionView.scrollToItem`.
    case ready(section: Int, item: Int)
    /// The collection view is still laying out, has uncommitted batch updates, or has not yet
    /// committed the expected rows; retry on the next tick.
    case retry
    /// The request cannot be satisfied safely (detached window, invalid target, or retries
    /// exhausted without an in-bounds index path); discard it.
    case drop
  }

  /// Number of optional header rows rendered above the conversation items in section 0.
  public static func leadingRowCount(
    hasEarlierSentinel: Bool,
    hasStepSentBack: Bool
  ) -> Int {
    (hasEarlierSentinel ? 1 : 0) + (hasStepSentBack ? 1 : 0)
  }

  /// Maps an index in the full `items` array to its section-0 row index in the conversation `List`,
  /// or `nil` if the item lies outside the currently drawn window.
  public static func rowIndex(
    itemIndex: Int,
    itemCount: Int,
    drawnStart: Int,
    hasEarlierSentinel: Bool,
    hasStepSentBack: Bool
  ) -> Int? {
    let clampedStart = max(0, drawnStart)
    guard itemIndex >= clampedStart, itemIndex < itemCount else { return nil }
    return leadingRowCount(
      hasEarlierSentinel: hasEarlierSentinel,
      hasStepSentBack: hasStepSentBack
    ) + (itemIndex - clampedStart)
  }

  /// Minimum total row count the conversation `List` should contain once the current state is
  /// committed (leading rows + drawn conversation items + trailing end sentinel).
  public static func expectedMinimumRows(
    itemCount: Int,
    drawnStart: Int,
    hasEarlierSentinel: Bool,
    hasStepSentBack: Bool
  ) -> Int {
    let clampedStart = max(0, drawnStart)
    let visibleItems = max(0, itemCount - clampedStart)
    return leadingRowCount(
      hasEarlierSentinel: hasEarlierSentinel,
      hasStepSentBack: hasStepSentBack
    ) + visibleItems + 1
  }

  /// Validates a scroll target against live `UICollectionView` invariants.
  ///
  /// Whenever `.ready(section:item:)` is returned, the caller is guaranteed:
  /// - `hasWindow && hasNonZeroBounds && !hasUncommittedUpdates`
  /// - `0 <= section < sectionItemCounts.count`
  /// - `0 <= item < sectionItemCounts[section]`
  public static func resolve(
    target: Target,
    hasWindow: Bool,
    hasNonZeroBounds: Bool,
    hasUncommittedUpdates: Bool,
    sectionItemCounts: [Int],
    remainingRetries: Int
  ) -> Resolution {
    guard hasWindow else { return .drop }
    let canRetry = remainingRetries > 0

    guard hasNonZeroBounds, !hasUncommittedUpdates else {
      return canRetry ? .retry : .drop
    }
    guard !sectionItemCounts.isEmpty else {
      return canRetry ? .retry : .drop
    }

    switch target {
    case .bottom(let expectedMinimumRows):
      guard let lastNonEmptySection = sectionItemCounts.lastIndex(where: { $0 > 0 }) else {
        return canRetry ? .retry : .drop
      }
      let totalRows = sectionItemCounts.reduce(0) { $0 + max(0, $1) }
      if expectedMinimumRows > 0, totalRows < expectedMinimumRows, canRetry {
        return .retry
      }
      return .ready(section: lastNonEmptySection, item: sectionItemCounts[lastNonEmptySection] - 1)

    case .item(let rowIndex, let expectedMinimumRows):
      guard rowIndex >= 0 else { return .drop }
      let sectionZeroCount = max(0, sectionItemCounts[0])
      let neededRows = max(rowIndex + 1, expectedMinimumRows)
      if sectionZeroCount < neededRows {
        if canRetry { return .retry }
        // Retries exhausted: still allow scrolling if the requested row itself is strictly in bounds.
        if rowIndex < sectionZeroCount {
          return .ready(section: 0, item: rowIndex)
        }
        return .drop
      }
      return .ready(section: 0, item: rowIndex)
    }
  }
}
