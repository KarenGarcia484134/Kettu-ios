import KettuKit
import SwiftUI
import UIKit

/// Drives `SessionScreen`'s conversation `List` scroll position directly through the backing
/// `UICollectionView` outside SwiftUI's `UpdateCycle`, guarding every scroll against detached
/// windows, zero bounds, uncommitted batch updates, and stale out-of-bounds index paths.
///
/// Replacing `ScrollViewReader` + `ScrollViewProxy.scrollTo(_:anchor:)` on `List` avoids
/// `SwiftUI.UpdateCoalescingCollectionView.updateContent()` passing unvalidated index paths to
/// `UICollectionView.scrollToItem(at:at:animated:)`, which raises `NSInternalInconsistencyException`
/// (`SIGABRT`) on iOS 26 when the list shrinks or changes during reconnects.
final class ThreadListScroller {
  private struct Request {
    let generation: UInt64
    let position: UICollectionView.ScrollPosition
    let animated: Bool
    let stopIfUserDragging: Bool
    let onlyIf: () -> Bool
    let resolveTarget: () -> ThreadListScrollPlan.Target?
  }

  private static let maxRetries = 8
  private static let retryInterval = Duration.milliseconds(16)

  private weak var collectionView: UICollectionView?
  private var requestGeneration: UInt64 = 0
  private var pendingRequest: Request?
  private var pendingTask: Task<Void, Never>?

  isolated deinit {
    pendingTask?.cancel()
    pendingTask = nil
  }

  /// Records the conversation `List`'s backing `UICollectionView`. Never triggers synchronous
  /// scrolling or SwiftUI state mutations inside UIKit view-hierarchy callbacks.
  func attach(_ collectionView: UICollectionView) {
    let changed = self.collectionView !== collectionView
    self.collectionView = collectionView
    if changed, let request = pendingRequest {
      schedule(generation: request.generation)
    }
  }

  /// Cancels any pending scroll request, such as when the user begins dragging, the screen leaves
  /// the window, or the displayed session changes.
  func cancel() {
    requestGeneration &+= 1
    pendingRequest = nil
    pendingTask?.cancel()
    pendingTask = nil
  }

  /// Schedules a bounds-checked scroll to the trailing row of the conversation `List`.
  func scrollToBottom(
    animated: Bool,
    stopIfUserDragging: Bool = true,
    onlyIf: @escaping () -> Bool = { true },
    resolveTarget: @escaping () -> ThreadListScrollPlan.Target?
  ) {
    enqueue(
      position: .bottom,
      animated: animated,
      stopIfUserDragging: stopIfUserDragging,
      onlyIf: onlyIf,
      resolveTarget: resolveTarget
    )
  }

  /// Schedules a bounds-checked scroll to a specific row in section 0 of the conversation `List`.
  func scrollToRow(
    position: UICollectionView.ScrollPosition = .top,
    animated: Bool,
    stopIfUserDragging: Bool = false,
    onlyIf: @escaping () -> Bool = { true },
    resolveTarget: @escaping () -> ThreadListScrollPlan.Target?
  ) {
    enqueue(
      position: position,
      animated: animated,
      stopIfUserDragging: stopIfUserDragging,
      onlyIf: onlyIf,
      resolveTarget: resolveTarget
    )
  }

  private func enqueue(
    position: UICollectionView.ScrollPosition,
    animated: Bool,
    stopIfUserDragging: Bool,
    onlyIf: @escaping () -> Bool,
    resolveTarget: @escaping () -> ThreadListScrollPlan.Target?
  ) {
    requestGeneration &+= 1
    let request = Request(
      generation: requestGeneration,
      position: position,
      animated: animated,
      stopIfUserDragging: stopIfUserDragging,
      onlyIf: onlyIf,
      resolveTarget: resolveTarget
    )
    pendingRequest = request
    schedule(generation: request.generation)
  }

  private func schedule(generation: UInt64) {
    pendingTask?.cancel()
    pendingTask = Task { @MainActor [weak self] in
      await self?.execute(generation: generation)
    }
  }

  private func execute(generation: UInt64) async {
    // Always step out of the active SwiftUI UpdateCycle / layout pass before reading
    // UICollectionView data source counts or invoking scrollToItem.
    await Task.yield()

    for attempt in 0...Self.maxRetries {
      guard !Task.isCancelled,
        generation == requestGeneration,
        let request = pendingRequest,
        request.generation == generation
      else {
        return
      }
      guard request.onlyIf() else {
        clearIfCurrent(generation)
        return
      }
      guard let target = request.resolveTarget() else {
        clearIfCurrent(generation)
        return
      }

      let remainingRetries = Self.maxRetries - attempt
      guard let collectionView else {
        if remainingRetries > 0 {
          try? await Task.sleep(for: Self.retryInterval)
          continue
        }
        clearIfCurrent(generation)
        return
      }

      if request.stopIfUserDragging, collectionView.isTracking || collectionView.isDragging {
        clearIfCurrent(generation)
        return
      }

      let bounds = collectionView.bounds
      let hasNonZeroBounds =
        bounds.width.isFinite && bounds.height.isFinite && bounds.width > 0 && bounds.height > 0
      let hasWindow = collectionView.window != nil
      let hasUncommittedUpdates = collectionView.hasUncommittedUpdates

      let sectionItemCounts: [Int]
      if hasWindow, hasNonZeroBounds, !hasUncommittedUpdates, collectionView.dataSource != nil {
        let sectionCount = collectionView.numberOfSections
        var counts: [Int] = []
        counts.reserveCapacity(max(0, sectionCount))
        if sectionCount > 0 {
          for section in 0..<sectionCount {
            counts.append(collectionView.numberOfItems(inSection: section))
          }
        }
        sectionItemCounts = counts
      } else {
        sectionItemCounts = []
      }

      switch ThreadListScrollPlan.resolve(
        target: target,
        hasWindow: hasWindow,
        hasNonZeroBounds: hasNonZeroBounds,
        hasUncommittedUpdates: hasUncommittedUpdates,
        sectionItemCounts: sectionItemCounts,
        remainingRetries: remainingRetries
      ) {
      case .ready(let section, let item):
        clearIfCurrent(generation)
        // Final defensive guard directly before UIKit's bounds assertion.
        guard collectionView.window != nil,
          !collectionView.hasUncommittedUpdates,
          collectionView.dataSource != nil,
          section >= 0,
          section < collectionView.numberOfSections,
          item >= 0,
          item < collectionView.numberOfItems(inSection: section)
        else {
          return
        }
        collectionView.scrollToItem(
          at: IndexPath(item: item, section: section),
          at: request.position,
          animated: request.animated
        )
        return

      case .retry:
        try? await Task.sleep(for: Self.retryInterval)

      case .drop:
        clearIfCurrent(generation)
        return
      }
    }

    clearIfCurrent(generation)
  }

  private func clearIfCurrent(_ generation: UInt64) {
    if pendingRequest?.generation == generation {
      pendingRequest = nil
      pendingTask = nil
    }
  }
}

/// Non-interactive probe placed inside conversation `List` sentinel rows so `ThreadListScroller`
/// captures the exact ancestor `UICollectionView` backing this `SessionScreen` (never a sibling
/// sidebar `List` in split view).
struct ThreadListProbe: UIViewRepresentable {
  let scroller: ThreadListScroller

  func makeUIView(context: Context) -> ProbeView {
    let view = ProbeView()
    view.isUserInteractionEnabled = false
    view.backgroundColor = .clear
    view.scroller = scroller
    return view
  }

  func updateUIView(_ view: ProbeView, context: Context) {
    view.scroller = scroller
    view.attachIfPossible()
  }

  final class ProbeView: UIView {
    weak var scroller: ThreadListScroller?

    override func didMoveToSuperview() {
      super.didMoveToSuperview()
      attachIfPossible()
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      attachIfPossible()
    }

    func attachIfPossible() {
      guard let scroller else { return }
      var candidate = superview
      while let view = candidate {
        if let collectionView = view as? UICollectionView {
          scroller.attach(collectionView)
          return
        }
        candidate = view.superview
      }
    }
  }
}
