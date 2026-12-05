import Foundation

/// What the device keeps of one host's lists: its sessions, projects and agents, as the host last
/// sent them. None of it outlasts the host removing the device.
public struct HostCache: Sendable {
  public private(set) var summaries: [String: SessionSummary] = [:]
  public private(set) var projects: [Project] = []
  public private(set) var agents: [AgentStatus] = []
  public private(set) var agentOptions: [AgentOptions] = []
  /// The host's workflow tasks; empty on a host from before them.
  public private(set) var tasks: [String: TaskSummary] = [:]
  /// The host's Bots, dispatch requests, and installed plugin Bot channels.
  public private(set) var bots: [String: BotView] = [:]
  public private(set) var botRequests: [String: BotRequest] = [:]
  public private(set) var botChannels: [BotChannelView] = []
  /// This connection's prepared session, which the host sends to this device alone.
  public private(set) var prepared: SessionSummary?
  /// The lists have been read at least once, from the host or from what this device saved of it.
  public private(set) var loaded = false
  /// 主机会话列表的增量同步修订号（仅在收到支持 `session-list-delta` 的响应或带 `rev` 的事件后维护）。
  public private(set) var sessionsRevision: Int?
  /// Sessions archived here that the host has not answered for yet, with when.
  private var archiving: [String: Double] = [:]
  /// Sub-sessions an archive here leaves in the list, by that archive's time, with their parent and
  /// the parent the host last reported for them.
  private var leaving: [String: (at: Double, parentId: String, reported: String?)] = [:]
  /// Counts the changes to `summaries`, which `changedSessions(since:)` reads.
  public private(set) var summaryRevision = 0
  /// The sessions each of the latest changes to `summaries` touched, by revision; nil for one that
  /// may have touched any of them.
  private var touches: [(revision: Int, ids: Set<String>?)] = []

  public init() {}

  /// The sessions whose summaries may have changed since `revision`, so a reader of the lists goes
  /// over only those; nil when any of them may have.
  public func changedSessions(since revision: Int) -> Set<String>? {
    guard revision < summaryRevision else { return [] }
    guard let first = touches.first, first.revision <= revision + 1 else { return nil }
    var ids: Set<String> = []
    for touch in touches where touch.revision > revision {
      guard let touched = touch.ids else { return nil }
      ids.formUnion(touched)
    }
    return ids
  }

  private mutating func touched(_ ids: Set<String>?) {
    summaryRevision += 1
    touches.append((summaryRevision, ids))
    if touches.count > 16 { touches.removeFirst(touches.count - 16) }
  }

  /// The lists as the host just read them out.
  public mutating func load(
    sessions: [SessionSummary], projects: [Project], agents: [AgentStatus], agentOptions: [AgentOptions]
  ) {
    // The host lists no step session, so a reload keeps the ones known, which their task's page
    // and its row read; they go with their task.
    let steps = summaries.filter { $0.value.origin == .task }
    let shown = sessions.map { listed($0) }
    summaries = Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0) }).merging(steps) { listed, _ in listed }
    touched(nil)
    self.projects = projects
    self.agents = agents
    self.agentOptions = agentOptions
    // The host drops a connection's prepared session with the connection.
    prepared = nil
    loaded = true
  }

  /// 应用主机返回的 `SessionListDelta`（支持 `full == true` 全量基线替换与 `full == false` 增量 upsert/删除），
  /// 并一并更新其余列表与 `sessionsRevision`。
  public mutating func load(
    sessions delta: SessionListDelta, projects: [Project], agents: [AgentStatus], agentOptions: [AgentOptions]
  ) {
    apply(delta: delta)
    self.projects = projects
    self.agents = agents
    self.agentOptions = agentOptions
    prepared = nil
    loaded = true
  }

  /// 仅应用一条 `SessionListDelta` 会话列表增量或全量响应。
  public mutating func apply(delta: SessionListDelta) {
    if delta.full {
      // 全量替换时保留步骤会话（origin == .task），并直接采用主机新基线修订号（兼容主机重启后修订号重置）
      let steps = summaries.filter { $0.value.origin == .task }
      let shown = delta.changed.map { listed($0) }
      summaries = Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0) }).merging(steps) { listed, _ in listed }
      touched(nil)
      sessionsRevision = delta.revision
    } else {
      var changedIds: Set<String> = []
      for item in delta.changed {
        if prepared?.id == item.id { prepared = nil }
        summaries[item.id] = listed(item)
        changedIds.insert(item.id)
      }
      for removedId in delta.removed {
        if summaries.removeValue(forKey: removedId) != nil {
          changedIds.insert(removedId)
        }
        if prepared?.id == removedId { prepared = nil }
      }
      if !changedIds.isEmpty { touched(changedIds) }
      sessionsRevision = max(sessionsRevision ?? 0, delta.revision)
    }
  }

  /// 清空会话列表增量修订号（用于切换账号、重置缓存或强制下次全量基线拉取）。
  public mutating func resetSessionsRevision() {
    sessionsRevision = nil
  }

  /// 推进本地记录的主机列表修订号，仅在事件携带更高的 `rev` 时前移。
  private mutating func advanceSessionsRevision(_ rev: Int?) {
    guard let rev, rev > (sessionsRevision ?? 0) else { return }
    sessionsRevision = rev
  }

  /// The tasks as the host just listed them, read apart from the other lists since an older host
  /// has none.
  public mutating func load(tasks: [TaskSummary]) {
    self.tasks = Dictionary(tasks.map { ($0.id, $0) }) { _, last in last }
    let live = Set(self.tasks.keys)
    dropSteps { !live.contains($0) }
  }

  /// Bots, requests, and installed plugin Bot channels read from `bots.list`.
  public mutating func load(bots list: BotList) {
    bots = Dictionary(list.bots.map { ($0.id, $0) }) { _, last in last }
    botRequests = Dictionary(list.requests.map { ($0.id, $0) }) { _, last in last }
    botChannels = list.channels
  }

  /// Replaces the installed plugin Bot channel snapshots with `channels`.
  public mutating func load(botChannels channels: [BotChannelView]) {
    botChannels = channels
  }

  /// Upserts a single updated plugin Bot channel snapshot in place.
  public mutating func upsert(botChannel channel: BotChannelView) {
    if let index = botChannels.firstIndex(where: { $0.channelKey == channel.channelKey }) {
      botChannels[index] = channel
    } else {
      botChannels.append(channel)
    }
  }

  /// Inserts or replaces a single project entry in place without reordering existing items.
  public mutating func upsert(project: Project) {
    if let index = projects.firstIndex(where: { $0.path == project.path }) {
      projects[index] = project
    } else {
      projects.append(project)
    }
    loaded = true
  }

  /// Sessions read apart from the list, such as a task's steps, which the list leaves out.
  public mutating func add(sessions: [SessionSummary]) {
    for session in sessions { summaries[session.id] = session }
    touched(Set(sessions.map(\.id)))
  }

  /// Lets go of the step sessions of the tasks `gone` names.
  private mutating func dropSteps(of gone: (String) -> Bool) {
    let kept = summaries.filter { $0.value.task.map { !gone($0.taskId) } ?? true }
    guard kept.count != summaries.count else { return }
    let dropped = Set(summaries.keys).subtracting(kept.keys)
    summaries = kept
    touched(dropped)
  }

  /// An event that changes one of the lists; the others are left to the screens that read them.
  public mutating func apply(_ event: HostEvent) {
    switch event {
    case .sessionSummary(let summary, let rev):
      advanceSessionsRevision(rev)
      if let info = summary.prepared {
        // One the host opened in place of the one held is newer; a late answer of an older one is not.
        let newer = prepared.map { $0.id == summary.id || ($0.prepared?.openedAt ?? 0) <= info.openedAt } ?? true
        if newer && summary.status == .ready { prepared = summary }
      } else {
        if prepared?.id == summary.id { prepared = nil }
        summaries[summary.id] = listed(summary)
        touched([summary.id])
      }
    case .sessionRemoved(let id, let rev):
      advanceSessionsRevision(rev)
      summaries[id] = nil
      touched([id])
      if prepared?.id == id { prepared = nil }
    case .agentStatus(let status):
      if let index = agents.firstIndex(where: { $0.id == status.id }) {
        agents[index] = status
      } else {
        agents.append(status)
      }
    case .agentOptions(let options):
      if let index = agentOptions.firstIndex(where: { $0.agentId == options.agentId }) {
        agentOptions[index] = options
      } else {
        agentOptions.append(options)
      }
    case .projectsChanged(let projects): self.projects = projects
    case .taskChanged(let task): tasks[task.id] = task
    case .taskRemoved(let id):
      tasks[id] = nil
      dropSteps { $0 == id }
    case .botChanged(let bot):
      bots[bot.id] = bot
    case .botRemoved(let id):
      bots[id] = nil
      botRequests = botRequests.filter { $0.value.botId != id }
    case .botRequest(let request):
      botRequests[request.id] = request
    case .botChannelsChanged(let channels):
      botChannels = channels
    case .botHostOnline, .sessionPatches, .other: break
    }
  }

  /// Shows a session archived before the host has closed it, with the sub-sessions it leaves in the
  /// list on their own when `subSessions` is false; `archiveSettled` says how the host's went.
  public mutating func archiveNow(_ id: String, subSessions: Bool, at: Double) {
    archiving[id] = at
    var ids: Set<String> = [id]
    defer { touched(ids) }
    if summaries[id]?.archivedAt == nil { summaries[id]?.archivedAt = at }
    guard !subSessions else { return }
    for kid in listedSubSessions(of: id) {
      guard let parentId = kid.parentId else { continue }
      leaving[kid.id] = (at, parentId, parentId)
      summaries[kid.id]?.parentId = nil
      ids.insert(kid.id)
    }
  }

  /// How the host's archive asked for `at` went; one that failed brings the session back.
  public mutating func archiveSettled(_ id: String, at: Double, archived: Bool) {
    guard archiving[id] == at else { return }
    archiving[id] = nil
    var ids: Set<String> = [id]
    defer { touched(ids) }
    if !archived && summaries[id]?.archivedAt == at { summaries[id]?.archivedAt = nil }
    for (kidId, left) in leaving where left.at == at {
      leaving[kidId] = nil
      // A host from before archiving alone archives the whole tree and keeps its sub-sessions
      // under the session.
      if !archived || left.reported != nil {
        summaries[kidId]?.parentId = left.parentId
        ids.insert(kidId)
      }
    }
  }

  /// A summary as the list shows it: one archived here stays archived, and a sub-session it leaves
  /// stays on its own, until the host answers.
  private mutating func listed(_ summary: SessionSummary) -> SessionSummary {
    var shown = summary
    if let at = archiving[summary.id], shown.archivedAt == nil { shown.archivedAt = at }
    if leaving[summary.id] != nil {
      leaving[summary.id]?.reported = summary.parentId
      shown.parentId = nil
    }
    return shown
  }

  /// The sub-sessions right under a session that the list shows, reached through its sub-agents.
  private func listedSubSessions(of id: String) -> [SessionSummary] {
    summaries.values.filter { $0.parentId == id }.flatMap { kid -> [SessionSummary] in
      if kid.origin == .subagent { return listedSubSessions(of: kid.id) }
      return kid.archivedAt == nil ? [kid] : []
    }
  }

  /// An agent by the name the host gives it, or "the agent" when the host lists none by its id.
  public func agentName(_ agentId: String?) -> String {
    agents.first { $0.id == agentId }?.name ?? t("the agent")
  }

  /// The host ended the connection for `reason`; one that forgets this device leaves nothing.
  public mutating func closed(_ reason: ClosingReason) {
    guard reason.forgetsDevice else { return }
    let revision = summaryRevision
    self = HostCache()
    summaryRevision = revision
    touched(nil)
  }
}
