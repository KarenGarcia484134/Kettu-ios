import Foundation

/// Interaction and hit-test barrier state for the root computer-switcher overlay.
///
/// The overlay renders over UIKit-backed tab and split containers (`TabView` and
/// `NavigationSplitView`). While the menu is open and the user is not actively dragging down from
/// the trigger pill, background hit-testing must be blocked so taps or drags on the dimmed scrim
/// cannot fall through to underlying session rows or controls.
public struct ComputerMenuState: Equatable, Sendable {
  /// Whether the dropdown card and scrim are currently presented.
  public private(set) var isOpen = false
  /// Whether a press-and-slide gesture started on the trigger pill is still active.
  public private(set) var isTrackingPill = false

  public init() {}

  /// Whether background views behind the overlay should disable hit-testing.
  ///
  /// Kept `false` while the user's finger is still sliding down from the trigger pill so the
  /// ongoing drag gesture hosted inside the top bar is not interrupted; switches to `true` as soon
  /// as the finger lifts with the menu left open.
  public var blocksBackground: Bool {
    isOpen && !isTrackingPill
  }

  /// Opens the menu directly (for example via accessibility activation).
  @discardableResult
  public mutating func open() -> Bool {
    guard !isOpen else { return false }
    isOpen = true
    return true
  }

  /// Toggles the menu directly (for example via accessibility activation).
  @discardableResult
  public mutating func toggle() -> Bool {
    if isOpen {
      isOpen = false
      isTrackingPill = false
    } else {
      isOpen = true
    }
    return isOpen
  }

  /// Records the start of a press-and-slide gesture on the computer scope pill.
  ///
  /// - Returns: `true` if the menu was already open before this touch began.
  public mutating func beginPillPress() -> Bool {
    let wasOpen = isOpen
    isTrackingPill = true
    if !isOpen {
      isOpen = true
    }
    return wasOpen
  }

  /// Finishes a press-and-slide gesture on the computer scope pill.
  ///
  /// - Parameters:
  ///   - sliding: Whether the finger moved far enough off the pill to enter slide-to-select mode.
  ///   - pickedRow: Whether the finger released over a selectable row.
  ///   - wasOpen: Whether the menu was already open when the touch began.
  /// - Returns: `true` if the menu remains open after release.
  @discardableResult
  public mutating func endPillPress(sliding: Bool, pickedRow: Bool, wasOpen: Bool) -> Bool {
    isTrackingPill = false
    if sliding || pickedRow || wasOpen {
      isOpen = false
    }
    return isOpen
  }

  /// Cleans up an active pill press when the system cancels the gesture without calling `onEnded`.
  ///
  /// Leaving `isTrackingPill` stuck at `true` would permanently disable the background hit-test
  /// barrier, so cancellation always clears it while preserving the current open state.
  public mutating func cancelPillPress() {
    isTrackingPill = false
  }

  /// Dismisses the menu idempotently (on outside tap/drag, row pick, or any navigation change).
  ///
  /// - Returns: `true` if the menu transitioned from open to closed.
  @discardableResult
  public mutating func dismiss() -> Bool {
    isTrackingPill = false
    guard isOpen else { return false }
    isOpen = false
    return true
  }
}
