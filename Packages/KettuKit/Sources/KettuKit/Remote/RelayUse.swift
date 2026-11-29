import Foundation

/// Read-only host snapshot used to summarize device relay usage.
public struct RelayHostSnapshot: Hashable, Sendable {
  /// Current host connection state.
  public var state: ConnectionState
  /// Current host route or the reason the latest attempt missed.
  public var reach: HostReach?
  /// Owner-run relay origin when the host advertises one; nil otherwise.
  public var ownRelay: String?
  /// Whether the host can also use official Kettu relays (`nil` preserves legacy own-only inference).
  public var usesKettuRelay: Bool?

  public init(state: ConnectionState, reach: HostReach?, ownRelay: String? = nil, usesKettuRelay: Bool? = nil) {
    self.state = state
    self.reach = reach
    self.ownRelay = ownRelay
    self.usesKettuRelay = usesKettuRelay
  }
}

/// 单个自建中继在「连接」页面中的实时状态。
public struct OwnRelayStatus: Hashable, Sendable, Identifiable {
  /// 自建中继的当前状态。
  public enum State: Hashable, Sendable {
    /// 至少有一台主机当前正通过该自建中继连接。
    case inUse
    /// 当前无主机通过该自建中继连接，且最近一次尝试不可达。
    case unreachable
    /// 当前无主机通过该自建中继连接（如走局域网直连或主机离线）。
    case standby
  }

  /// 自建中继的规范化 origin。
  public var origin: String
  /// 自建中继的实时状态。
  public var state: State

  public var id: String { origin }

  /// 页面展示名（主机名，含非默认端口）。
  public var name: String { OwnRelay.name(origin) }

  public init(origin: String, state: State) {
    self.origin = origin
    self.state = state
  }
}

/// 设备当前的中继使用汇总：分别追踪官方 Kettu 中继与主机自建中继。
/// 官方区域列表仅展示 `kettuOrigins`，不会把自建中继混入官方区域；
/// 同时在自建中继活跃时，即使未登录或本机关闭官方 Kettu 中继开关，也能在设置页准确体现正在使用的中继。
public struct RelayUse: Hashable, Sendable {
  /// 设置页「连接」入口行应展示的摘要状态。
  public enum Summary: Hashable, Sendable {
    /// 仅官方 Kettu 中继在用（按 origin 升序）。
    case kettu([String])
    /// 仅自建中继在用（按 origin 升序）。
    case own([String])
    /// 官方 Kettu 中继与自建中继同时在用（各自按 origin 升序）。
    case both(kettu: [String], own: [String])
    /// 当前无任何中继在用，且存在官方或自建中继不可达。
    case unreachable
    /// 无自建中继活跃或配置，且未登录 Kettu 账号。
    case signedOut
    /// 无自建中继活跃或配置，且已登录但本机关闭了 Kettu 中继开关。
    case off
    /// 当前无主机经中继连接（例如全部直连、离线或暂无主机）。
    case standby
  }

  /// 当前是否已登录 Kettu 账号。
  public var isSignedIn: Bool
  /// 本机是否开启了官方 Kettu 中继开关。
  public var kettuRelayOn: Bool
  /// 当前正通过官方 Kettu 中继连接的区域 origin 集合。
  public var kettuOrigins: Set<String>
  /// 当前正通过自建中继连接的 origin 集合。
  public var ownOrigins: Set<String>
  /// 是否存在官方 Kettu 中继主机处于不可达状态。
  public var kettuUnreachable: Bool
  /// 是否存在自建中继主机处于不可达状态。
  public var ownUnreachable: Bool
  /// 所有已配置或正在使用的自建中继状态列表（按在用 > 不可达 > 待命，同级按 origin 升序）。
  public var ownRelays: [OwnRelayStatus]

  /// 是否至少有一台主机配置了或正在使用自建中继。
  public var hasOwnRelay: Bool { !ownRelays.isEmpty }

  /// 是否有任意主机正在通过官方或自建中继连接。
  public var isConnected: Bool { !kettuOrigins.isEmpty || !ownOrigins.isEmpty }

  /// 设置页「连接」入口行应展示的摘要状态。
  public var summary: Summary {
    let kettu = kettuOrigins.sorted()
    let own = ownOrigins.sorted()
    if !kettu.isEmpty && !own.isEmpty { return .both(kettu: kettu, own: own) }
    if !kettu.isEmpty { return .kettu(kettu) }
    if !own.isEmpty { return .own(own) }
    if ownUnreachable || (isSignedIn && kettuRelayOn && kettuUnreachable) { return .unreachable }
    if !hasOwnRelay {
      if !isSignedIn { return .signedOut }
      if !kettuRelayOn { return .off }
    }
    return .standby
  }

  /// 判断一条 `.relay(origin:region:)` 路由是否属于自建中继。
  /// 自建中继连接恒以 `region == nil` 建立且不在官方主中继信任域下；
  /// 官方裸 IP 区域节点携带非空 `region`，不会被误判为自建中继。
  public static func isOwnReach(origin: String, region: String?, main: String = Relay.main) -> Bool {
    if let region, !region.isEmpty { return false }
    return Relay.isOwn(origin, main: main)
  }

  public init(
    isSignedIn: Bool,
    kettuRelayOn: Bool,
    hosts: [RelayHostSnapshot],
    main: String = Relay.main
  ) {
    self.isSignedIn = isSignedIn
    self.kettuRelayOn = kettuRelayOn

    var kettuOrigins = Set<String>()
    var ownOrigins = Set<String>()
    var configuredOwn = Set<String>()
    var unreachableOwn = Set<String>()
    var kettuUnreachable = false
    var ownUnreachable = false

    for host in hosts {
      let hostOwn = host.ownRelay.map { Relay.origin(of: $0) ?? $0 }
      if let hostOwn { configuredOwn.insert(hostOwn) }

      switch host.reach {
      case .relay(let rawOrigin, let region)? where host.state == .connected:
        let origin = Relay.origin(of: rawOrigin) ?? rawOrigin
        if Self.isOwnReach(origin: origin, region: region, main: main) {
          ownOrigins.insert(origin)
          configuredOwn.insert(origin)
        } else {
          kettuOrigins.insert(origin)
        }
      case .missed(.unreachable)? where host.state != .connected:
        let usesKettu = host.usesKettuRelay ?? (hostOwn == nil)
        if let hostOwn {
          ownUnreachable = true
          unreachableOwn.insert(hostOwn)
        }
        if usesKettu {
          kettuUnreachable = true
        }
      default:
        break
      }
    }

    self.kettuOrigins = kettuOrigins
    self.ownOrigins = ownOrigins
    self.kettuUnreachable = kettuUnreachable
    self.ownUnreachable = ownUnreachable
    self.ownRelays = configuredOwn.map { origin in
      let state: OwnRelayStatus.State =
        ownOrigins.contains(origin)
        ? .inUse : unreachableOwn.contains(origin) ? .unreachable : .standby
      return OwnRelayStatus(origin: origin, state: state)
    }.sorted { lhs, rhs in
      let rank: (OwnRelayStatus.State) -> Int = { state in
        switch state {
        case .inUse: 0
        case .unreachable: 1
        case .standby: 2
        }
      }
      let leftRank = rank(lhs.state)
      let rightRank = rank(rhs.state)
      if leftRank != rightRank { return leftRank < rightRank }
      return lhs.origin < rhs.origin
    }
  }
}
