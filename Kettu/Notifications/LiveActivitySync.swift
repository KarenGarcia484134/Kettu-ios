import Foundation
import KettuKit

/// 根据主机当前的实时会话、待审批请求与用量限额，按统一优先级挑选要在灵动岛和锁屏实时活动展示的状态。
/// 优先级顺序与桌面端和设计稿严格一致：
/// 1. waiting（待审批请求）> 2. error（最近出错）> 3. running（正在运行中）> 4. limit（套餐限额用完）> 5. turn-ended（刚完成未读回合）。
enum LiveActivityPicker {
  /// 最近出错态在灵动岛保留的最长时长（秒），避免陈旧报错长期占位。
  private static let errorMaxAge: TimeInterval = 15 * 60
  /// 刚完成未读回合在灵动岛短暂展示的时长（秒）。
  private static let endedMaxAge: TimeInterval = 2 * 60
  /// 因限额暂停的会话触发限额态的回溯窗口（秒）。
  private static let limitSessionMaxAge: TimeInterval = 30 * 60

  @MainActor
  static func pick(
    host: HostModel,
    knownHost: KnownHost?,
    asks: PendingAsks,
    showDetails: Bool,
    requireFaceIDToAllow: Bool,
    muted: Set<String>,
    now: Date = .now
  ) -> LocalActivityDraft? {
    guard !host.wasRemoved, host.isLive else { return nil }
    let nowMs = now.timeIntervalSince1970 * 1000
    let signingId = knownHost?.signingId ?? Relay.hostId(publicKey: Data(host.id.utf8))
    let hostName = host.displayName
    let platform = host.info.system

    let visible = host.summaries.values.filter {
      $0.archivedAt == nil && $0.prepared == nil && !muted.contains($0.id)
    }

    // P1：等待用户处理的审批请求（优先级最高）
    let waiting = visible.filter { $0.permissionCount > 0 }
    if !waiting.isEmpty {
      let totalCount = waiting.reduce(0) { $0 + $1.permissionCount }
      let latest = waiting.max { $0.updatedAt < $1.updatedAt }!
      var fields: [String: JSONValue] = [
        "kind": "waiting",
        "count": .int(totalCount),
      ]
      if showDetails {
        fields["sessionId"] = .string(latest.id)
        fields["title"] = .string(latest.shownTitle)
        fields["agentId"] = .string(latest.agentId)
        let since = asks.askedAt(host, latest.id) ?? latest.updatedAt
        fields["since"] = .double(since)

        if let ask = asks.ask(host, latest.id) {
          if let line = requestLine(ask, folder: latest.folder) {
            fields["body"] = .string(line)
          }
          switch ask {
          case .permission(let tool):
            fields["actionKind"] = .string(actionKind(for: tool.toolKind))
            let diff = diffCounts(in: tool.content)
            if let added = diff.added { fields["diffAdded"] = .int(added) }
            if let removed = diff.removed { fields["diffRemoved"] = .int(removed) }
            if !requireFaceIDToAllow, let perm = tool.permission {
              if let actions = pushActionsJSON(from: perm) {
                fields["requestId"] = .string(perm.requestId)
                fields["actions"] = actions
              }
              if let quick = permissionQuickOptionsJSON(from: perm, risky: tool.toolKind == .delete) {
                fields["requestId"] = .string(perm.requestId)
                fields["quickOptions"] = quick
              }
            }
          case .questions(let tool):
            fields["actionKind"] = "question"
            if let perm = tool.permission, let questions = perm.questions, !questions.isEmpty {
              if let first = questions.first, !first.question.isEmpty {
                fields["body"] = .string(first.question)
              }
              fields["requestId"] = .string(perm.requestId)
              if let quick = questionQuickOptionsJSON(from: questions) {
                fields["quickOptions"] = quick
              }
            }
          default:
            fields["actionKind"] = "review"
          }
        }
      }
      return makeDraft(
        hostId: host.id, signingId: signingId, hostName: hostName, platform: platform,
        fields: fields, nowMs: nowMs, staleDate: nil)
    }

    // P2：最近发生且未读的运行错误（排除套餐限额用完，后者由 P4 专属态呈现）
    let errored = visible.filter { summary in
      guard summary.attention == .error, summary.lastTurn?.reason != .limit else { return false }
      let at = summary.lastTurn?.endedAt ?? summary.updatedAt
      return (nowMs - at) <= errorMaxAge * 1000
    }
    if let latest = errored.max(by: { ($0.lastTurn?.endedAt ?? $0.updatedAt) < ($1.lastTurn?.endedAt ?? $1.updatedAt) })
    {
      var fields: [String: JSONValue] = [
        "kind": "error",
        "sessionId": .string(latest.id),
      ]
      if showDetails {
        fields["agentId"] = .string(latest.agentId)
        fields["title"] = .string(latest.shownTitle)
        if let err = latest.lastTurn?.error, !err.isEmpty {
          fields["body"] = .string(err)
        }
        let project = host.projectName(latest.projectPath)
        if !project.isEmpty { fields["project"] = .string(project) }
      }
      let stale = Date(timeIntervalSince1970: ((latest.lastTurn?.endedAt ?? latest.updatedAt) / 1000) + errorMaxAge)
      return makeDraft(
        hostId: host.id, signingId: signingId, hostName: hostName, platform: platform,
        fields: fields, nowMs: nowMs, staleDate: stale)
    }

    // P3：正在运行中的会话（优先展示顶层主会话，同级按本轮启动时间或最新活跃时间选出主焦点）
    let running = visible.filter { $0.status.isRunning }
    if let active = running.max(by: { lhs, rhs in
      let lhsTop = lhs.parentId == nil
      let rhsTop = rhs.parentId == nil
      if lhsTop != rhsTop { return !lhsTop && rhsTop }
      return (lhs.turnStartedAt ?? lhs.updatedAt) < (rhs.turnStartedAt ?? rhs.updatedAt)
    }) {
      var fields: [String: JSONValue] = [
        "kind": "running",
        "sessionId": .string(active.id),
        "turnStartedAt": .double(active.turnStartedAt ?? active.updatedAt),
        "runningCount": .int(running.count),
      ]
      if showDetails {
        fields["agentId"] = .string(active.agentId)
        fields["title"] = .string(active.shownTitle)
        let project = host.projectName(active.projectPath)
        if !project.isEmpty { fields["project"] = .string(project) }
        if let phase = active.phase, !phase.isEmpty {
          fields["phase"] = .string(phase)
        }
        if let activity = active.activity {
          fields["activityKind"] = .string(activity.toolKind.rawValue)
          if let text = activity.displayText {
            fields["body"] = .string(String(text.prefix(140)))
          }
        }
        if let plan = active.plan, plan.total > 0 {
          var planObj: [String: JSONValue] = [
            "done": .int(plan.done),
            "total": .int(plan.total),
          ]
          if let current = plan.current?.text, !current.isEmpty {
            planObj["current"] = .string(current)
          }
          if let lastCompleted = plan.lastCompleted?.text, !lastCompleted.isEmpty {
            planObj["lastCompleted"] = .string(lastCompleted)
          }
          fields["plan"] = .object(planObj)
        }
      }
      return makeDraft(
        hostId: host.id, signingId: signingId, hostName: hostName, platform: platform,
        fields: fields, nowMs: nowMs, staleDate: nil)
    }

    // P4：套餐限额已用完（有会话刚因限额暂停，或任一智能体窗口已到 100% 且尚未重置）
    let limitPaused = visible.filter { summary in
      guard summary.lastTurn?.reason == .limit else { return false }
      let at = summary.lastTurn?.endedAt ?? summary.updatedAt
      return (nowMs - at) <= limitSessionMaxAge * 1000
    }
    if let paused = limitPaused.max(by: {
      ($0.lastTurn?.endedAt ?? $0.updatedAt) < ($1.lastTurn?.endedAt ?? $1.updatedAt)
    }) {
      var fields: [String: JSONValue] = [
        "kind": "limit",
        "agentId": .string(paused.agentId),
        "pausedSessions": .int(limitPaused.count),
      ]
      if let lim = paused.lastTurn?.limit {
        if !lim.label.isEmpty { fields["label"] = .string(lim.label) }
        if !lim.account.isEmpty { fields["planLabel"] = .string(lim.account) }
        if let resetsAt = lim.resetsAt { fields["resetsAt"] = .double(resetsAt) }
      }
      let stale = paused.lastTurn?.limit?.resetsAt.map { Date(timeIntervalSince1970: $0 / 1000) }
      return makeDraft(
        hostId: host.id, signingId: signingId, hostName: hostName, platform: platform,
        fields: fields, nowMs: nowMs, staleDate: stale)
    }

    // 检查是否存在已触发限额且未来将重置的代理账号（仅在有重置时刻且在未来时展示）
    for agent in host.agents {
      if let reached = agent.limits.first(where: { limit in
        limit.state == .reached && (limit.resetsAt.map { $0 > nowMs } ?? false)
      }) {
        var fields: [String: JSONValue] = [
          "kind": "limit",
          "agentId": .string(agent.id),
          "label": .string(reached.label),
        ]
        if let label = agent.account?.label, !label.isEmpty {
          fields["planLabel"] = .string(label)
        } else if !agent.name.isEmpty {
          fields["planLabel"] = .string(agent.name)
        }
        if let resetsAt = reached.resetsAt {
          fields["resetsAt"] = .double(resetsAt)
        }
        let stale = reached.resetsAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        return makeDraft(
          hostId: host.id, signingId: signingId, hostName: hostName, platform: platform,
          fields: fields, nowMs: nowMs, staleDate: stale)
      }
    }

    // P5：刚刚完成且用户未读的回合（短暂保留 2 分钟，随后自动收起）
    let ended = visible.filter { summary in
      guard summary.attention == .unread,
        let last = summary.lastTurn,
        last.reason != .failed && last.reason != .limit && last.reason != .cancelled
      else { return false }
      return (nowMs - last.endedAt) <= endedMaxAge * 1000
    }
    if let latest = ended.max(by: { ($0.lastTurn?.endedAt ?? 0) < ($1.lastTurn?.endedAt ?? 0) }),
      let last = latest.lastTurn
    {
      var fields: [String: JSONValue] = [
        "kind": "turn-ended",
        "sessionId": .string(latest.id),
      ]
      if showDetails {
        fields["agentId"] = .string(latest.agentId)
        fields["title"] = .string(latest.shownTitle)
        let project = host.projectName(latest.projectPath)
        if !project.isEmpty { fields["project"] = .string(project) }
      }
      let stale = Date(timeIntervalSince1970: (last.endedAt / 1000) + endedMaxAge)
      return makeDraft(
        hostId: host.id, signingId: signingId, hostName: hostName, platform: platform,
        fields: fields, nowMs: nowMs, staleDate: stale)
    }

    return nil
  }

  private static func makeDraft(
    hostId: String, signingId: String, hostName: String, platform: String?,
    fields: [String: JSONValue], nowMs: Double, staleDate: Date?
  ) -> LocalActivityDraft {
    var fingerprint = fields
    fingerprint["host"] = .string(signingId)
    fingerprint["hostName"] = .string(hostName)

    let isRunning = fields["kind"] == "running"
    var urgent = fingerprint
    if isRunning {
      // Exclude high-frequency running progress text/phase churn from the urgent key so local
      // updates coalesce smoothly instead of bouncing the Dynamic Island icon every 2 seconds.
      urgent.removeValue(forKey: "body")
      urgent.removeValue(forKey: "phase")
      urgent.removeValue(forKey: "activityKind")
      urgent.removeValue(forKey: "turnStartedAt")
    }

    var payload = fingerprint
    payload["v"] = 1
    payload["at"] = .double(nowMs)
    payload["tag"] = "local-activity"

    return LocalActivityDraft(
      appHostId: hostId, platform: platform, fingerprint: .object(fingerprint),
      urgentFingerprint: .object(urgent), isRunning: isRunning,
      payload: .object(payload), staleDate: staleDate)
  }

  private static func actionKind(for kind: ToolEntry.Kind) -> String {
    switch kind {
    case .execute: "execute"
    case .edit, .delete, .move: "edit"
    default: "review"
    }
  }

  private static func requestLine(_ ask: OpenRequest, folder: String?) -> String? {
    guard case .permission(let tool) = ask else { return nil }
    let subject = PermissionSubject.of(tool, folder: folder)
    if tool.toolKind != .execute ? tool.locations.isEmpty : tool.rawInput == nil { return tool.title }
    switch tool.toolKind {
    case .execute: return "Run \(subject)"
    case .edit: return "Edit \(subject)"
    case .delete: return "Delete \(subject)"
    case .move: return "Move \(subject)"
    case .read: return "Read \(subject)"
    case .fetch: return "Fetch \(subject)"
    default: return tool.title
    }
  }

  private static func diffCounts(in content: [ToolContent]) -> (added: Int?, removed: Int?) {
    var added = 0
    var removed = 0
    var hasDiff = false
    for item in content {
      switch item {
      case .digest(let d) where d.of == .diff:
        if let a = d.added {
          added += a
          hasDiff = true
        }
        if let r = d.removed {
          removed += r
          hasDiff = true
        }
      case .diff(_, let oldText, let newText):
        let oldLines = oldText?.split(separator: "\n", omittingEmptySubsequences: false).count ?? 0
        let newLines = newText.split(separator: "\n", omittingEmptySubsequences: false).count
        if newLines >= oldLines {
          added += newLines - oldLines
        } else {
          removed += oldLines - newLines
        }
        hasDiff = true
      default:
        break
      }
    }
    return hasDiff ? (added, removed) : (nil, nil)
  }

  private static func pushActionsJSON(from perm: PendingPermission) -> JSONValue? {
    guard
      let allow = perm.options.first(where: { $0.kind == .allowOnce }) ?? perm.options.first(where: { $0.kind.allows })
    else { return nil }
    var obj: [String: JSONValue] = [
      "allow": ["optionId": .string(allow.id), "label": .string(allow.name)]
    ]
    if let deny = perm.options.first(where: { $0.kind == .rejectOnce })
      ?? perm.options.first(where: { !$0.kind.allows })
    {
      obj["deny"] = ["optionId": .string(deny.id), "label": .string(deny.name)]
    }
    return .object(obj)
  }

  /// 按 v2 克制可读策略 X 构造单选提问的灵动岛快捷选项：
  /// - 多题 / 多选 / 密码题：不直选，items 为空以引导进 App；
  /// - 2–3 项单选：全部直选；
  /// - 4+ 项单选：只放 1 条推荐首选（无推荐则首项）+ 附带 total 引导进 App 查看全部。
  private static func questionQuickOptionsJSON(from questions: [PendingQuestion]) -> JSONValue? {
    guard let first = questions.first else { return nil }
    let count = questions.count
    let total = first.options.count
    if count > 1 || first.multiSelect || first.secret || total == 0 {
      return .object([
        "target": "question",
        "total": .int(total),
        "questionCount": .int(count),
        "multiSelect": .bool(first.multiSelect),
        "items": .array([]),
      ])
    }

    let parsed: [(index: Int, label: String, recommended: Bool)] = first.options.enumerated().map { idx, opt in
      let (clean, rec) = stripRecommended(opt.label)
      return (idx, clean, rec)
    }

    let chosen: [(index: Int, label: String, recommended: Bool)] =
      if parsed.count <= LiveQuickOptions.maxItems {
        parsed
      } else {
        // 策略 X：4 项及以上仅展示 1 条首推项，其余收口至「查看全部 N 项」。
        [parsed.first(where: \.recommended) ?? parsed[0]]
      }

    let items: [JSONValue] = chosen.map { item in
      .object([
        "id": .string(String(item.index)),
        "label": .string(String(item.label.prefix(64))),
        "style": .string(item.recommended ? "recommended" : "normal"),
      ])
    }
    return .object([
      "target": "question",
      "total": .int(total),
      "questionCount": 1,
      "multiSelect": false,
      "items": .array(items),
    ])
  }

  /// 非高危命令/文件权限存在 allow_always 时，组装三选一快捷选项（拒绝 / 允许一次 / 始终允许）。
  private static func permissionQuickOptionsJSON(from perm: PendingPermission, risky: Bool) -> JSONValue? {
    guard !risky,
      let allowOnce = perm.options.first(where: { $0.kind == .allowOnce }),
      let allowAlways = perm.options.first(where: { $0.kind == .allowAlways }),
      let deny = perm.options.first(where: { $0.kind == .rejectOnce })
        ?? perm.options.first(where: { !$0.kind.allows })
    else { return nil }
    return .object([
      "target": "permission",
      "total": 3,
      "questionCount": 1,
      "multiSelect": false,
      "items": .array([
        .object(["id": .string(allowOnce.id), "label": .string(String(allowOnce.name.prefix(48))), "style": "allow"]),
        .object(["id": .string(deny.id), "label": .string(String(deny.name.prefix(48))), "style": "deny"]),
        .object([
          "id": .string(allowAlways.id),
          "label": .string(String(allowAlways.name.prefix(64))),
          "style": "recommended",
        ]),
      ]),
    ])
  }

  private static func stripRecommended(_ raw: String) -> (String, Bool) {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    for marker in ["(Recommended)", "（推荐）", "(推荐)"] {
      if trimmed.hasPrefix(marker) {
        return (String(trimmed.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces), true)
      }
      if trimmed.hasSuffix(marker) {
        return (String(trimmed.dropLast(marker.count)).trimmingCharacters(in: .whitespaces), true)
      }
    }
    return (trimmed, false)
  }
}
