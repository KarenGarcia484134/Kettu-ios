import Foundation

/// Tracks the mount, opacity fade, and frame-by-frame height animation state of an unfolding
/// disclosure container (`Unfold`) without swapping the content's view identity across transitions.
public struct UnfoldState: Equatable, Sendable {
  /// One active height animation pass, either opening or closing.
  public struct Run: Equatable, Sendable {
    public var from: Double
    public var to: Double
    public var start: Date
    public var duration: Double
    public var opening: Bool

    public init(from: Double, to: Double, start: Date, duration: Double, opening: Bool) {
      self.from = from
      self.to = to
      self.start = start
      self.duration = duration
      self.opening = opening
    }
  }

  /// Side effects the hosting view should apply after a state transition.
  public struct Transition: Equatable, Sendable {
    /// Animate mounting the content when opening from a closed state.
    public var animateMount: Bool
    /// New height run to finish once its duration elapses.
    public var started: Run?

    public init(animateMount: Bool = false, started: Run? = nil) {
      self.animateMount = animateMount
      self.started = started
    }
  }

  /// Delay before height starts collapsing so the content fades out first.
  public static let closeDelay: Double = 0.06
  /// Duration of the height collapse pass.
  public static let closeDuration: Double = 0.24
  /// Extra margin before settling or unmounting so the final frame renders at the end value.
  public static let settleSlack: Double = 0.02

  /// Whether the content view is mounted in the view hierarchy.
  public private(set) var mounted: Bool
  /// Open and at rest, when the content takes its unconstrained natural height.
  public private(set) var settled: Bool
  /// Whether the content is faded out while closing.
  public private(set) var fading = false
  /// Latest measured natural height of the content.
  public private(set) var natural: Double = 0
  /// Active height animation pass, or `nil` when idle.
  public private(set) var run: Run?

  public init(open: Bool) {
    mounted = open
    settled = open
  }

  /// Whether the height timeline should tick.
  public var isAnimating: Bool { run != nil }

  /// Applies a change to `open` at `now`.
  @discardableResult
  public mutating func setOpen(
    _ nowOpen: Bool,
    opening: Double,
    reduceMotion: Bool,
    at now: Date
  ) -> Transition {
    if reduceMotion {
      run = nil
      fading = false
      mounted = nowOpen
      settled = nowOpen
      return Transition()
    }
    let safeOpening = GeometrySafety.nonNegativeFinite(opening)
    if nowOpen {
      if mounted, natural > 0 {
        // Reopened before a closing pass finished unmounting: resume smoothly from the current
        // height instead of zeroing `natural`, since geometry may not re-report an unchanged size.
        let current = GeometrySafety.nonNegativeFinite(height(at: now) ?? natural)
        fading = false
        let next = Run(from: current, to: natural, start: now, duration: safeOpening, opening: true)
        settled = false
        run = next
        return Transition(started: next)
      }
      fading = false
      settled = false
      natural = 0
      run = nil
      let needsMount = !mounted
      mounted = true
      return Transition(animateMount: needsMount)
    }
    guard mounted else {
      run = nil
      settled = false
      fading = false
      return Transition()
    }
    let current = GeometrySafety.nonNegativeFinite(height(at: now) ?? natural)
    guard current > 0 || natural > 0 else {
      run = nil
      fading = false
      settled = false
      mounted = false
      return Transition()
    }
    fading = true
    let next = Run(
      from: current, to: 0, start: now.addingTimeInterval(Self.closeDelay),
      duration: Self.closeDuration, opening: false)
    settled = false
    run = next
    return Transition(started: next)
  }

  /// Records a measured natural height of the content.
  @discardableResult
  public mutating func measured(
    _ height: Double,
    open: Bool,
    opening: Double,
    reduceMotion: Bool,
    at now: Date
  ) -> Run? {
    guard height.isFinite, height >= 0 else { return nil }
    natural = height
    guard open, !settled, run == nil, mounted, !reduceMotion, height > 0 else { return nil }
    let next = Run(
      from: 0, to: height, start: now, duration: GeometrySafety.nonNegativeFinite(opening), opening: true)
    settled = false
    run = next
    return next
  }

  /// Finishes `finished` if it is still the active run.
  /// Returns `true` when the completion was applied.
  @discardableResult
  public mutating func finish(_ finished: Run) -> Bool {
    guard run == finished else { return false }
    run = nil
    settled = finished.opening
    if !finished.opening { mounted = false }
    return true
  }

  /// Delay in seconds from `now` until `run` should be marked finished.
  public static func completionDelay(for run: Run, at now: Date) -> Double {
    GeometrySafety.nonNegativeFinite(run.start.timeIntervalSince(now) + run.duration + settleSlack)
  }

  /// The constrained frame height at `date`, or `nil` once open and settled at natural height.
  public func height(at date: Date) -> Double? {
    guard let run else { return settled ? nil : 0 }
    let time =
      run.duration.isFinite && run.duration > 0
      ? GeometrySafety.clamped(date.timeIntervalSince(run.start) / run.duration, min: 0, max: 1) : 1
    let eased: Double =
      if run.opening {
        1 - pow(1 - time, 5)
      } else if time < 0.5 {
        2 * time * time
      } else {
        1 - pow(-2 * time + 2, 2) / 2
      }
    // Content that grew meanwhile, as a step that came, is followed to its end.
    let to =
      run.opening
      ? max(GeometrySafety.nonNegativeFinite(run.to), natural)
      : GeometrySafety.nonNegativeFinite(run.to)
    let from = GeometrySafety.nonNegativeFinite(run.from)
    return GeometrySafety.nonNegativeFinite(from + (to - from) * eased)
  }
}
