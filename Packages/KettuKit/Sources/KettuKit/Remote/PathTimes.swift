import Foundation

/// A path to a host as ranking knows it: a key that names it, and whether it goes through a relay.
struct PathRef: Hashable, Sendable {
  let key: String
  let relay: Bool

  init(key: String, relay: Bool) {
    self.key = key
    self.relay = relay
  }

  init(_ reach: HostReach) {
    self.init(key: reach.pathKey, relay: reach.isRelay)
  }
}

/// The round trips and failures of each path to a host, ranked as the hosts' `paths.ts` ranks
/// them: a path's round trip is the median of its last samples, pings on open connections and
/// handshakes on candidates; recent failures push a path down, a path without a relay wins when
/// round trips are close, and a device moves only to a clearly faster path or off a failing one.
struct PathTimes: Sendable {
  /// Samples a path's round trip is the median of.
  static let samples = 5
  /// How long a failure counts against a path.
  static let failureWindow: Duration = .seconds(600)
  /// Each recent failure doubles a path's round trip for ranking, at most this many times.
  static let maxDoublings = 3
  /// A path without a relay ranks first while its round trip is within this factor of a relay's.
  static let noRelayMargin = 1.2
  /// A device moves when the best path's round trip is at most this share of the current one's.
  static let moveRatio = 0.7
  /// A ping on the current path over this many times its median makes the device compare again.
  static let slowRatio = 2.0

  /// Milliseconds, oldest first.
  private var times: [String: [Double]] = [:]
  private var failures: [String: [ContinuousClock.Instant]] = [:]

  /// A round trip measured on `key`; true when it is over `slowRatio` times the median before it.
  @discardableResult
  mutating func sample(_ key: String, _ rtt: Duration) -> Bool {
    let ms = Double(rtt.components.seconds) * 1000 + Double(rtt.components.attoseconds) / 1e15
    guard ms.isFinite, ms >= 0 else { return false }
    let before = self.rtt(key)
    var kept = times[key] ?? []
    kept.append(ms)
    if kept.count > Self.samples { kept.removeFirst() }
    times[key] = kept
    return before.map { ms > $0 * Self.slowRatio } ?? false
  }

  /// The path failed or timed out.
  mutating func failed(_ key: String, at now: ContinuousClock.Instant = .now) {
    var kept = recentFailures(key, at: now)
    kept.append(now)
    failures[key] = kept
  }

  /// The median of the path's samples in milliseconds, or nil before the first.
  func rtt(_ key: String) -> Double? {
    guard let kept = times[key], !kept.isEmpty else { return nil }
    let sorted = kept.sorted()
    let mid = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
  }

  /// What ranks the path: its round trip doubled for each recent failure, or nil when unknown.
  func score(_ path: PathRef, at now: ContinuousClock.Instant = .now) -> Double? {
    guard let rtt = rtt(path.key) else { return nil }
    let doublings = min(Self.maxDoublings, recentFailures(path.key, at: now).count)
    let score = rtt * Double(1 << doublings)
    return path.relay ? score : score / Self.noRelayMargin
  }

  /// The paths best first; those whose round trip is unknown last, in the order given.
  func rank(_ paths: [PathRef], at now: ContinuousClock.Instant = .now) -> [PathRef] {
    paths.enumerated()
      .map { (path: $0.element, order: $0.offset, score: score($0.element, at: now)) }
      .sorted { a, b in
        switch (a.score, b.score) {
        case (let x?, let y?) where x != y: x < y
        case (nil, _?): false
        case (_?, nil): true
        default: a.order < b.order
        }
      }
      .map(\.path)
  }

  /// Whether to move from `current` to `best`: off a failing path, or to one clearly faster.
  func shouldMove(from current: PathRef, to best: PathRef, failing: Bool) -> Bool {
    guard best.key != current.key else { return false }
    if failing { return true }
    guard let to = rtt(best.key) else { return false }
    guard let from = rtt(current.key) else { return true }
    return to <= from * Self.moveRatio
  }

  private func recentFailures(_ key: String, at now: ContinuousClock.Instant) -> [ContinuousClock.Instant] {
    (failures[key] ?? []).filter { now - $0 < Self.failureWindow }
  }
}

/// 路径比较冷却调度器（对应主机 `paths.ts` 的 `CompareTimer` 与 `ios#330`）：
/// 仅因单次保活 ping 超过中位数两倍而触发的路径比较，距离上一次比较至少间隔 `slowGap`（默认 2 分钟）；
/// 未满间隔时延迟排到满间隔时刻再比。网络切换、回到前台或当前路径失败等主动事件不受冷却限制（零等待）。
struct CompareSchedule: Sendable {
  /// 单次慢 ping 触发路径比较的默认最小间隔（120 秒）。
  static let slowCompareGap: Duration = .seconds(120)

  let slowGap: Duration
  private(set) var lastStartedAt: ContinuousClock.Instant?

  init(slowGap: Duration = Self.slowCompareGap) {
    self.slowGap = slowGap
  }

  /// 记录一次路径比较正式开始探测的时间。
  mutating func started(at now: ContinuousClock.Instant = .now) {
    lastStartedAt = now
  }

  /// 计算由单次慢 ping 触发路径比较时的等待时长：未满 `slowGap` 则返回剩余冷却时间，否则立刻返回 `.zero`。
  func slowPingDelay(at now: ContinuousClock.Instant = .now) -> Duration {
    guard let lastStartedAt else { return .zero }
    let elapsed = now - lastStartedAt
    return elapsed >= slowGap ? .zero : slowGap - elapsed
  }

  /// 计算主动事件（切网、回到前台、当前路径失败）的延迟：始终零等待。
  func immediateDelay() -> Duration { .zero }
}

extension HostReach {
  /// The key that names the path when ranking.
  var pathKey: String {
    switch self {
    case .direct(let address): "direct \(address.key)"
    case .relay(let origin, _, _, _): "relay \(origin)"
    case .missed: "missed"
    }
  }

  var isRelay: Bool {
    if case .relay = self { true } else { false }
  }
}
