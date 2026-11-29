import Foundation

/// 套餐限额小组件展示用的快照数据：记录每个订阅账号的全部窗口与最紧窗口，
/// 由主 App 写入 App Group 共享容器，小组件自身不直连主机。
public struct UsageSnapshot: Codable, Hashable, Sendable {
  public struct Account: Codable, Hashable, Sendable {
    /// 读取到该账号的主机标识，点击小组件时用于打开对应主机的用量页。
    public var hostId: String
    public var agentId: String
    public var agentName: String
    /// 账号邮箱或自定义标签，用于区分同一智能体的多个账号。
    public var account: String?
    /// 跨电脑唯一账号键，旧版本快照中可能为空。
    public var accountKey: String?
    /// 完整套餐名称（如 "Claude Max"）；无订阅或旧快照中为空。
    public var plan: String?
    /// 精简套餐档位胶囊（如 "Max"、"Plus"、"Pro"），旧快照中为空。
    public var tier: String?
    /// 当前最紧的限额窗口，保留以兼容旧版本数据与单环展示。
    public var limit: PlanLimit
    /// 该账号上报的所有有效限额窗口，供同心多窗口环展示；旧快照中为空。
    public var limits: [PlanLimit]?
    /// 账号当前剩余的可手动重置次数（如 Codex 重置额），无则为空。
    public var resetsCount: Int?

    /// 返回用于同心环绘制的窗口列表，旧快照自动回退为单窗口数组。
    public var allLimits: [PlanLimit] {
      if let limits, !limits.isEmpty { return limits }
      return [limit]
    }

    init(
      hostId: String, agentId: String, agentName: String, account: String?, accountKey: String? = nil,
      plan: String? = nil, tier: String? = nil, limit: PlanLimit, limits: [PlanLimit]? = nil,
      resetsCount: Int? = nil
    ) {
      self.hostId = hostId
      self.agentId = agentId
      self.agentName = agentName
      self.account = account
      self.accountKey = accountKey
      self.plan = plan
      self.tier = tier
      self.limit = limit
      self.limits = limits
      self.resetsCount = resetsCount
    }

    init?(hostId: String, agent: AgentStatus) {
      guard let limit = agent.tightestLimit else { return nil }
      let account = agent.account.map { $0.email ?? $0.label }
      let all = agent.limits.filter { $0.usedPercent != nil }
      let resets = agent.resets.flatMap { $0.count > 0 ? $0.count : nil }
      self.init(
        hostId: hostId, agentId: agent.id, agentName: agent.name, account: account, accountKey: agent.accountKey,
        plan: agent.account?.planName, tier: agent.account?.planTier, limit: limit,
        limits: all.isEmpty ? nil : all, resetsCount: resets)
    }

    /// 同一账号在多台电脑上视为同一项；缺乏账号键时按主机加智能体区分。
    public var key: String { accountKey ?? "\(agentId)\n\(account ?? "host:" + hostId)" }
  }

  /// 按最紧程度降序排列的账号列表。
  public var accounts: [Account]
  /// 按主机 ID 映射的主机名称，旧快照中可能为空。
  public var hostNames: [String: String]?
  /// 按主机 ID 映射的操作系统名称（如 "macOS"），用于绘制系统图标。
  public var hostSystems: [String: String]?
  /// 今日累计 Token 用量（可选），有值时用于 Large 看板标题。
  public var todayTokens: Int?

  public init(accounts: [Account] = [], todayTokens: Int? = nil) {
    self.accounts = accounts
    self.todayTokens = todayTokens
  }

  /// 将用户指定的账号置顶；未指定或该账号已不存在时按默认最紧顺序返回。
  public func leading(_ chosen: String?) -> [Account] {
    guard let chosen, let index = accounts.firstIndex(where: { $0.key == chosen }) else { return accounts }
    var accounts = accounts
    accounts.insert(accounts.remove(at: index), at: 0)
    return accounts
  }

  /// 汇总各主机上已启用的智能体订阅限额；跨主机重复账号仅保留最新读数。
  public init(hosts: [(id: String, agents: [AgentStatus]?)], previous: UsageSnapshot?) {
    var latest: [String: Account] = [:]
    for host in hosts {
      let accounts =
        host.agents.map { agents in agents.listedAgents.compactMap { Account(hostId: host.id, agent: $0) } }
        ?? previous?.accounts.filter { $0.hostId == host.id } ?? []
      for account in accounts {
        if let kept = latest[account.key], kept.limit.observedAt >= account.limit.observedAt { continue }
        latest[account.key] = account
      }
    }
    accounts = latest.values.sorted(by: Self.tighter)
    todayTokens = previous?.todayTokens
  }

  private static func tighter(_ a: Account, _ b: Account) -> Bool {
    let used = (a.limit.usedPercent ?? 0, b.limit.usedPercent ?? 0)
    if used.0 != used.1 { return used.0 > used.1 }
    if a.agentName != b.agentName { return a.agentName < b.agentName }
    return a.key < b.key
  }

  /// 供小组件画廊与占位视图使用的多窗口高保真样例数据。
  public static func sample(now: Date) -> UsageSnapshot {
    let ms = now.timeIntervalSince1970 * 1000
    let hour = 3_600_000.0
    let codex5h = PlanLimit(
      window: "five_hour", label: "5-hour", usedPercent: 100, resetsAt: ms + 2 * hour, state: .reached,
      observedAt: ms)
    let codex7d = PlanLimit(
      window: "seven_day", label: "weekly", usedPercent: 96, resetsAt: ms + 60 * hour, state: .warning,
      observedAt: ms)
    let claude7d = PlanLimit(
      window: "seven_day", label: "weekly", usedPercent: 84, resetsAt: ms + 74 * hour, state: .warning,
      observedAt: ms)
    let claude5h = PlanLimit(
      window: "five_hour", label: "5-hour", usedPercent: 39, resetsAt: ms + 1.6 * hour, state: .ok,
      observedAt: ms)
    let work7d = PlanLimit(
      window: "seven_day", label: "weekly", usedPercent: 90, resetsAt: ms + 52 * hour, state: .warning,
      observedAt: ms)
    let work5h = PlanLimit(
      window: "five_hour", label: "5-hour", usedPercent: 5, resetsAt: ms + 4 * hour, state: .ok,
      observedAt: ms)
    let agy7d = PlanLimit(
      window: "seven_day", label: "weekly", usedPercent: 18, resetsAt: ms + 120 * hour, state: .ok,
      observedAt: ms)
    let agy5h = PlanLimit(
      window: "five_hour", label: "5-hour", usedPercent: 42, resetsAt: ms + 2.5 * hour, state: .ok,
      observedAt: ms)

    var snapshot = UsageSnapshot(
      accounts: [
        Account(
          hostId: "", agentId: "codex", agentName: "Codex", account: nil, plan: "ChatGPT Plus", tier: "Plus",
          limit: codex5h, limits: [codex7d, codex5h], resetsCount: 1),
        Account(
          hostId: "", agentId: "claude-code", agentName: "Personal", account: "Personal", plan: "Claude Max",
          tier: "Max", limit: claude7d, limits: [claude7d, claude5h]),
        Account(
          hostId: "", agentId: "claude-code~work", agentName: "Company", account: "Company", plan: "Claude Ultra",
          tier: "Ultra", limit: work7d, limits: [work7d, work5h]),
        Account(
          hostId: "", agentId: "antigravity", agentName: "Antigravity", account: nil, plan: "Google AI Pro",
          tier: "Pro", limit: agy5h, limits: [agy7d, agy5h]),
      ],
      todayTokens: 398_200_000)
    snapshot.hostNames = ["": "MacBook Pro"]
    snapshot.hostSystems = ["": "macOS"]
    return snapshot
  }
}

extension AgentStatus {
  /// 返回已上报使用百分比中最紧的窗口。
  public var tightestLimit: PlanLimit? {
    limits.filter { $0.usedPercent != nil }.max { ($0.usedPercent ?? 0) < ($1.usedPercent ?? 0) }
  }
}
