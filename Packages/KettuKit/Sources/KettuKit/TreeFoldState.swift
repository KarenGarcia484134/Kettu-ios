import Foundation

/// 管理首页会话树展开容器（`TreeFold`）的挂载、淡出与逐帧高度过渡状态，
/// 让内容视图在展开、静止与收起全程保持单一结构身份，不因切换分支重置子视图状态。
public struct TreeFoldState: Equatable, Sendable {
  /// 单次展开或收起的高度动画过程。
  public struct Run: Equatable, Sendable {
    public var from: Double
    /// 展开时为 `nil`，目标高度实时跟随内容自然高度；收起时为 `0`。
    public var to: Double?
    public var start: Date
    public var duration: Double

    /// 当前过程是否为展开方向。
    public var isOpening: Bool { to == nil }

    public init(from: Double, to: Double?, start: Date, duration: Double) {
      self.from = from
      self.to = to
      self.start = start
      self.duration = duration
    }
  }

  /// 状态切换后视图层需要执行的副作用。
  public struct Transition: Equatable, Sendable {
    /// 是否应在减弱动态效果模式下以淡入/淡出动画应用本次挂载变更。
    public var animateReduceMotion: Bool
    /// 新启动的高度过渡过程，需要在结束后调用 `finish(_:)`。
    public var started: Run?

    public init(animateReduceMotion: Bool = false, started: Run? = nil) {
      self.animateReduceMotion = animateReduceMotion
      self.started = started
    }
  }

  /// 收起时先淡出内容再开始折合高度的延迟时间（秒）。
  public static let closeDelay: Double = 0.05
  /// 结束回调的额外缓冲时间（秒），确保最后一帧按终值绘制完成。
  public static let settleSlack: Double = 0.02

  /// 子内容当前是否挂载在视图树中。
  public private(set) var mounted: Bool
  /// 收起前是否处于淡出透明状态。
  public private(set) var fading = false
  /// 最近一次测量到的子内容自然高度。
  public private(set) var natural: Double = 0
  /// 进行中的高度过渡过程；静止时为 `nil`。
  public private(set) var run: Run?

  public init(open: Bool) {
    mounted = open
  }

  /// 当前是否处于高度过渡动画期间，用于控制时间轴启停与底部裁剪。
  public var isAnimating: Bool { run != nil }

  /// 在 `now` 时刻响应外部 `open` 变化并推进状态机。
  @discardableResult
  public mutating func setOpen(
    _ nowOpen: Bool,
    opening: Double,
    closing: Double,
    reduceMotion: Bool,
    at now: Date
  ) -> Transition {
    if reduceMotion {
      let changed = mounted != nowOpen || fading || run != nil
      run = nil
      fading = false
      mounted = nowOpen
      return Transition(animateReduceMotion: changed)
    }
    let current = mounted ? (height(at: now) ?? natural) : 0
    if nowOpen {
      // 已经展开且处于静止态时直接忽略重复打开，避免多余动画与重绘。
      if mounted, run == nil, !fading { return Transition() }
      fading = false
      mounted = true
      let next = Run(from: current, to: nil, start: now, duration: opening)
      run = next
      return Transition(started: next)
    }
    guard mounted else {
      run = nil
      fading = false
      return Transition()
    }
    guard current > 0 || natural > 0 else {
      run = nil
      fading = false
      mounted = false
      return Transition()
    }
    fading = true
    let next = Run(from: current, to: 0, start: now.addingTimeInterval(Self.closeDelay), duration: closing)
    run = next
    return Transition(started: next)
  }

  /// 记录子内容最新测得的自然高度。
  public mutating func measured(_ height: Double) {
    natural = max(0, height)
  }

  /// 结束指定的高度过渡过程；若已被后续过渡取代则忽略并返回 `false`。
  @discardableResult
  public mutating func finish(_ finished: Run) -> Bool {
    guard run == finished else { return false }
    run = nil
    if !finished.isOpening {
      mounted = false
      fading = false
    }
    return true
  }

  /// 计算从 `now` 到应触发 `finish(_:)` 回调的延迟秒数。
  public static func completionDelay(for run: Run, at now: Date) -> Double {
    max(0, run.start.timeIntervalSince(now) + run.duration + settleSlack)
  }

  /// 计算 `date` 时刻应约束的帧高度；静止展开态返回 `nil` 以采用自然高度。
  public func height(at date: Date) -> Double? {
    guard let run else { return nil }
    let time = run.duration > 0 ? max(0, min(1, date.timeIntervalSince(run.start) / run.duration)) : 1
    // 展开采用四次方快速缓出，收起采用二次方缓入缓出。
    let eased = run.isOpening ? 1 - pow(1 - time, 4) : time < 0.5 ? 2 * time * time : 1 - pow(-2 * time + 2, 2) / 2
    let to = run.to ?? natural
    return run.from + (to - run.from) * eased
  }
}
