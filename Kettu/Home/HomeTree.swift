import KettuKit
import SwiftUI

/// A row under a parent on Home: a sub-session, or a task's started step. Sub-agents hang on no
/// row of their own; the row of the session that started them counts them in its badge.
struct HomeChild: Identifiable, Equatable {
  enum Kind: Equatable {
    case session(SessionSummary)
    /// A started step, with its session's summary once the list has it.
    case step(TaskStepSummary, session: SessionSummary?)
  }

  let kind: Kind
  /// 1 right under the parent; 2 for everything deeper, which aligns with the second level.
  let level: Int
  /// Its session's sub-agents, oldest first.
  var subagents: [SessionSummary] = []
  /// The conversation whose suggestion card started the task, which hangs first under it.
  var startedHere = false
  /// Latest execution time across all nested sub-agents beneath this child.
  var nestedSubagentLastExecutedAt: Double = 0
  /// Whether any nested sub-agent beneath this child has active background work.
  var nestedSubagentBackground = false
  /// IDs of nested sub-agents beneath this child so incremental updates rebuild the parent node.
  var nestedSubagentIds: [String] = []

  var id: String {
    switch kind {
    case .session(let summary): summary.id
    case .step(let step, _): "step/\(step.id)"
    }
  }

  /// The session it opens; a person's step has none.
  var sessionId: String? {
    switch kind {
    case .session(let summary): summary.id
    case .step(let step, _): step.sessionId
    }
  }

  var session: SessionSummary? {
    switch kind {
    case .session(let summary): summary
    case .step(_, let session): session
    }
  }

  /// The session whose request its row shows: its own, else one of its sub-agents'.
  var asking: SessionSummary? {
    if let session, session.waits { return session }
    return subagents.first(where: \.waits)
  }

  /// Its session or one of its sub-agents asks a permission, a question or a plan.
  var waits: Bool { asking != nil }

  /// It runs, or a sub-agent of its session still does after its turn ended.
  var running: Bool {
    let own =
      switch kind {
      case .session(let summary): summary.working
      case .step(let step, _): step.state == .running
      }
    return own || subagents.contains(where: \.working)
  }

  /// Background work is active on this child or any of its sub-agents.
  var hasBackgroundWork: Bool {
    (session?.hasBackgroundWork == true) || nestedSubagentBackground
      || subagents.contains(where: \.hasBackgroundWork)
  }

  /// Latest execution timestamp across this child, its step start, and its sub-agents.
  var lastExecutedAt: Double {
    let own: Double =
      switch kind {
      case .session(let summary): summary.lastExecutedAt
      case .step(let step, let session): max(session?.lastExecutedAt ?? 0, step.startedAt ?? 0)
      }
    return max(own, max(nestedSubagentLastExecutedAt, subagents.map(\.lastExecutedAt).max() ?? 0))
  }

  var agentId: String? {
    switch kind {
    case .session(let summary): summary.agentId
    case .step(let step, _): step.agentId
    }
  }
}

/// A parent on Home: a top-level session with every session under it, or a workflow task with
/// its started steps and what their sessions started.
struct HomeNode: Identifiable, Equatable {
  enum Kind: Equatable {
    case session(SessionSummary)
    case task(TaskSummary)
  }

  let host: HostModel
  let kind: Kind
  /// In tree order: each first-level child followed by what hangs under it.
  let children: [HomeChild]
  /// A session's own sub-agents, oldest first; a task has none of its own.
  var subagents: [SessionSummary] = []
  /// Latest execution time across all nested sub-agents beneath this node.
  var nestedSubagentLastExecutedAt: Double = 0
  /// Whether any nested sub-agent beneath this node has active background work.
  var nestedSubagentBackground = false
  /// IDs of nested sub-agents beneath this node so incremental updates rebuild this node.
  var nestedSubagentIds: [String] = []

  var id: String { "\(host.id)/\(parentId)" }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.host === rhs.host && lhs.kind == rhs.kind && lhs.children == rhs.children
      && lhs.subagents == rhs.subagents
      && lhs.nestedSubagentLastExecutedAt == rhs.nestedSubagentLastExecutedAt
      && lhs.nestedSubagentBackground == rhs.nestedSubagentBackground
  }

  var parentId: String {
    switch kind {
    case .session(let summary): summary.id
    case .task(let task): task.id
    }
  }

  var updatedAt: Double {
    let own: Double =
      switch kind {
      case .session(let summary): summary.lastExecutedAt
      case .task(let task): task.updatedAt
      }
    let subMax = max(nestedSubagentLastExecutedAt, subagents.map(\.lastExecutedAt).max() ?? 0)
    let childMax = children.map(\.lastExecutedAt).max() ?? 0
    return max(own, max(subMax, childMax))
  }

  var pinnedAt: Double? {
    switch kind {
    case .session(let summary): summary.pinnedAt
    case .task(let task): task.pinnedAt
    }
  }

  var projectPath: String {
    switch kind {
    case .session(let summary): summary.projectPath
    case .task(let task): task.projectPath
    }
  }

  var scratch: Bool {
    if case .session(let summary) = kind { summary.scratch } else { false }
  }

  var isTask: Bool {
    if case .task = kind { true } else { false }
  }

  /// The parent itself waits: a session's own request, or what a task waits for besides its
  /// steps' sessions. Read-only `bot_work` sessions delegate their own permissions to their Bot.
  var ownWaits: Bool {
    switch kind {
    case .session(let summary): summary.origin != .botWork && summary.waits
    case .task(let task): task.status == .running && task.needsYou
    }
  }

  /// The parent itself runs: a session's turn, or a task with a step at work.
  /// Bot-handled permissions on `bot_work` sessions display as running in project lists.
  var ownRuns: Bool {
    switch kind {
    case .session(let summary):
      summary.working || (summary.origin == .botWork && (summary.waits || summary.status == .awaitingPermission))
    case .task(let task): task.status == .running && task.running
    }
  }

  /// The parent's own sub-agent that asks, whose request shows on the parent's row.
  var askingSubagent: SessionSummary? { subagents.first(where: \.waits) }

  /// What waits for the user here or below: what puts the row in Needs you.
  var needsYou: Bool { ownWaits || askingSubagent != nil || children.contains(where: \.waits) }

  /// It runs, or something under it does: a sub-agent can run on after its session's turn ended.
  var running: Bool {
    ownRuns || subagents.contains(where: \.working) || children.contains(where: \.running)
  }

  /// Background work is active on this node, its sub-agents, or its sub-sessions.
  var hasBackgroundWork: Bool {
    (session?.hasBackgroundWork == true) || nestedSubagentBackground
      || subagents.contains(where: \.hasBackgroundWork)
      || children.contains(where: \.hasBackgroundWork)
  }

  /// Whether this node belongs in Home's top Running section (running, starting, waiting, or background work).
  var isActiveRunning: Bool {
    needsYou || running || task?.status == .running || hasBackgroundWork
  }

  /// The requests waiting here and below, each session that asks counting one; a task counts
  /// each step that waits for the user, and one when it is stuck.
  var requests: Int {
    var count = children.count { child in
      // A step's own request is counted with the task's steps below; its sub-agent's is not.
      if case .step = child.kind { return child.session?.waits == false && child.waits }
      return child.waits
    }
    count += subagents.count(where: \.waits)
    switch kind {
    case .session(let summary):
      if summary.origin != .botWork && summary.waits { count += 1 }
    case .task(let task):
      if task.status == .running && task.needsYou {
        count += max(1, task.steps.count { $0.state == .needsYou })
      }
    }
    return count
  }

  /// The agents of what waits for the user here and below.
  var requestAgents: [String] {
    var agents: [String] = []
    switch kind {
    case .session(let summary): if summary.origin != .botWork && summary.waits { agents.append(summary.agentId) }
    case .task(let task):
      if task.status == .running {
        agents += task.steps.filter { $0.state == .needsYou }.compactMap(\.agentId)
      }
    }
    agents += subagents.filter(\.waits).map(\.agentId)
    agents += children.compactMap { $0.asking?.agentId }
    return agents
  }

  /// The agents at work here and below; a task counts by the agent of its working step.
  var runningAgents: [String] {
    var agents: [String] = []
    switch kind {
    case .session(let summary): if ownRuns { agents.append(summary.agentId) }
    case .task(let task):
      if task.status == .running {
        agents += task.steps.filter { $0.state == .running || $0.state == .needsYou }.compactMap(\.agentId)
      }
    }
    agents += subagents.filter(\.working).map(\.agentId)
    agents += children.filter(\.running).compactMap(\.agentId)
    return agents
  }

  /// The parent and what hangs under it failed, for the iPad sidebar's count.
  var failed: Bool {
    switch kind {
    case .session(let summary): summary.attention == .error || summary.status == .failed
    case .task(let task): task.status == .running && task.error
    }
  }

  /// Folded by default, a session opens on its own while something under it runs or waits.
  var opensByItself: Bool {
    if isTask { return false }
    return children.contains { $0.running || $0.waits }
  }

  /// The session that asks on the parent's row while it is folded: its own, else the first child's.
  var askingChild: HomeChild? {
    children.first(where: \.waits)
  }
}

/// Home's groups, in the order they show; a parent sits in the first that holds it or anything
/// under it, as the desktop's status priority has it. Pinned ones lead Recent.
enum HomeGroup {
  case needsYou, running, recent

  init(_ node: HomeNode) {
    if node.needsYou {
      self = .needsYou
    } else if node.running || node.task?.status == .running {
      self = .running
    } else {
      self = .recent
    }
  }
}

extension HomeNode {
  var task: TaskSummary? {
    if case .task(let task) = kind { task } else { nil }
  }

  var session: SessionSummary? {
    if case .session(let summary) = kind { summary } else { nil }
  }
}

extension SessionSummary {
  /// It asks the user something, a permission, a question or a plan.
  var waits: Bool { permissionCount > 0 || attention == .permission }

  /// Its turn runs or starts.
  var working: Bool { status.isRunning || status == .starting }
}

extension TaskSummary {
  /// The steps that started, in the order they first started, as rows under the task.
  var startedSteps: [TaskStepSummary] {
    steps.filter { $0.rounds > 0 && $0.startedAt != nil }
      .sorted { ($0.startedAt ?? 0, $0.id) < ($1.startedAt ?? 0, $1.id) }
  }
}

/// Home's parents on one computer by group, each in the order it shows: Needs you and Running the
/// latest first, Recent with the pinned ones leading in the order they were pinned.
struct HomeGroups {
  var needsYou: [HomeNode] = []
  var running: [HomeNode] = []
  var recent: [HomeNode] = []

  init() {}

  init(_ nodes: [HomeNode]) {
    for node in nodes { self[HomeGroup(node)].append(node) }
    needsYou.sort(by: Self.latestFirst)
    running.sort(by: Self.latestFirst)
    recent.sort(by: Self.pinnedFirst)
  }

  /// Several computers' groups as one.
  init(merging groups: [HomeGroups]) {
    guard groups.count != 1 else {
      self = groups[0]
      return
    }
    needsYou = groups.flatMap(\.needsYou).sorted(by: Self.latestFirst)
    running = groups.flatMap(\.running).sorted(by: Self.latestFirst)
    recent = groups.flatMap(\.recent).sorted(by: Self.pinnedFirst)
  }

  var all: [HomeNode] { needsYou + running + recent }

  subscript(group: HomeGroup) -> [HomeNode] {
    get {
      switch group {
      case .needsYou: needsYou
      case .running: running
      case .recent: recent
      }
    }
    set {
      switch group {
      case .needsYou: needsYou = newValue
      case .running: running = newValue
      case .recent: recent = newValue
      }
    }
  }

  /// Puts a parent built again where it now belongs, in place of the one it replaces.
  mutating func replace(_ old: HomeNode, with new: HomeNode) {
    let from = HomeGroup(old)
    if let at = self[from].firstIndex(where: { $0.id == old.id }) { self[from].remove(at: at) }
    let to = HomeGroup(new)
    let order = to == .recent ? Self.pinnedFirst : Self.latestFirst
    let at = self[to].partitioningIndex { order(new, $0) }
    self[to].insert(new, at: at)
  }

  private static func latestFirst(_ a: HomeNode, _ b: HomeNode) -> Bool {
    a.updatedAt != b.updatedAt ? a.updatedAt > b.updatedAt : a.id < b.id
  }

  private static func pinnedFirst(_ a: HomeNode, _ b: HomeNode) -> Bool {
    switch (a.pinnedAt, b.pinnedAt) {
    case (let x?, let y?): x != y ? x < y : a.id < b.id
    case (_?, nil): true
    case (nil, _?): false
    case (nil, nil): latestFirst(a, b)
    }
  }
}

extension Array {
  /// The first index whose element `belongsAfter` holds for, in an array where it holds for a tail.
  fileprivate func partitioningIndex(where belongsAfter: (Element) -> Bool) -> Int {
    var low = 0
    var high = count
    while low < high {
      let middle = (low + high) / 2
      if belongsAfter(self[middle]) { high = middle } else { low = middle + 1 }
    }
    return low
  }
}

/// The counts the notifications and the Overview follow of one computer's parents, kept as
/// parents change.
struct HomeTotals: Equatable {
  /// The requests below the parents that need the user.
  var needsYou = 0
  /// The parents ready to look at or waiting for the user, as the Overview marks them.
  var overview = 0
  /// The parents ready to deliver, for the Overview badge fallback when nothing waits.
  var ready = 0

  init(_ nodes: [HomeNode] = []) {
    for node in nodes { add(node, 1) }
  }

  mutating func replace(_ old: HomeNode, with new: HomeNode) {
    add(old, -1)
    add(new, 1)
  }

  private mutating func add(_ node: HomeNode, _ sign: Int) {
    if node.needsYou { needsYou += sign * node.requests }
    let state = OverviewRow.state(node)
    if state == .ready || state == .you { overview += sign }
    if state == .ready { ready += sign }
  }
}

/// What Home's tree is made of besides the summaries and tasks themselves, kept between builds so
/// a summary that moves no session builds again only the parent it hangs under.
struct HomeTreeIndex {
  /// The sub-sessions and the sub-agents right under each session, oldest first.
  fileprivate var kids: [String: [String]] = [:]
  fileprivate var agents: [String: [String]] = [:]
  /// The conversation each task was started from, which hangs first under it.
  fileprivate var origins: [String: String] = [:]
  /// The parent each session shows under, by the parent's id.
  fileprivate(set) var parents: [String: String] = [:]
  /// Each parent's place in the tree, by its id.
  fileprivate(set) var places: [String: Int] = [:]

  /// Whether going from `old` to `new` moves a session in the tree, or into it or out of it, so the
  /// tree is built again whole.
  static func moves(_ old: SessionSummary?, _ new: SessionSummary?) -> Bool {
    guard let old, let new else { return true }
    return old.parentId != new.parentId || old.origin != new.origin || old.archivedAt != new.archivedAt
      || old.createdAt != new.createdAt || old.task != new.task
  }
}

extension HostModel {
  /// Home's parents on this computer: the top-level sessions the user started and the tasks, each
  /// with what hangs under it. Archived ones and what is under them are left out.
  var homeTree: [HomeNode] { cachedHomeTree }

  /// Non-archived Bot work sessions (`origin == .botWork`) belonging to registered projects,
  /// immediately visible while running and after completion unless the owning Bot opts out.
  func projectBotWorkNodes(hiddenBotIds: Set<String> = []) -> [HomeNode] {
    var nodes: [HomeNode] = []
    for summary in summaries.values
    where summary.origin == .botWork && summary.isProjectListed(hiddenBotIds: hiddenBotIds)
      && !isArchived(summary.id)
    {
      if let parent = summary.parentId, summaries[parent] != nil { continue }
      nodes.append(sessionNode(summary, homeIndex))
    }
    return nodes
  }

  /// Builds the tree whole, as `HostModel.publish()` does when a session moved or the tasks
  /// changed, with what lets a later change build again only the parent it touched.
  func buildHomeTree() -> (nodes: [HomeNode], index: HomeTreeIndex) {
    var index = HomeTreeIndex()
    var kids: [String: [SessionSummary]] = [:]
    var agents: [String: [SessionSummary]] = [:]
    for summary in summaries.values where summary.archivedAt == nil {
      guard let parent = summary.parentId else { continue }
      switch summary.origin {
      case .user: kids[parent, default: []].append(summary)
      case .subagent: agents[parent, default: []].append(summary)
      default: break
      }
    }
    let oldestFirst = { (a: SessionSummary, b: SessionSummary) in (a.createdAt, a.id) < (b.createdAt, b.id) }
    index.kids = kids.mapValues { $0.sorted(by: oldestFirst).map(\.id) }
    index.agents = agents.mapValues { $0.sorted(by: oldestFirst).map(\.id) }
    let liveTasks = tasks.values.filter { $0.archivedAt == nil }
    let stepSessions = Set(tasks.values.flatMap { $0.steps.compactMap(\.sessionId) })
    // A task started from a top-level conversation takes its row, the conversation hanging first
    // under it; one conversation goes under one task, the latest.
    var startedFrom: [String: String] = [:]
    for task in liveTasks.sorted(by: { $0.createdAt > $1.createdAt }) {
      guard let id = task.from?.sessionId, startedFrom[id] == nil, let summary = summaries[id],
        summary.origin == .user, summary.parentId == nil, !isArchived(id)
      else { continue }
      startedFrom[id] = task.id
    }
    index.origins = Dictionary(startedFrom.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })

    var nodes: [HomeNode] = []
    for summary in summaries.values where summary.origin == .user && !isArchived(summary.id) {
      if let parent = summary.parentId, summaries[parent] != nil || stepSessions.contains(parent) { continue }
      if startedFrom[summary.id] != nil { continue }
      nodes.append(sessionNode(summary, index))
    }
    for task in liveTasks { nodes.append(taskNode(task, index)) }
    for (place, node) in nodes.enumerated() {
      index.places[node.parentId] = place
      for id in node.sessionIds { index.parents[id] = node.parentId }
    }
    return (nodes, index)
  }

  /// `node` built again from the summaries and tasks as they are now; nil once it is gone.
  func rebuilt(_ node: HomeNode, _ index: HomeTreeIndex) -> HomeNode? {
    switch node.kind {
    case .session(let summary): summaries[summary.id].map { sessionNode($0, index) }
    case .task(let task): tasks[task.id].map { taskNode($0, index) }
    }
  }

  private func sessionNode(_ summary: SessionSummary, _ index: HomeTreeIndex) -> HomeNode {
    var seen: Set<String> = [summary.id]
    let children = homeRows(under: summary.id, level: 1, &seen, index)
    let nested = nestedSubagentStats(summary.id, index)
    return HomeNode(
      host: self,
      kind: .session(summary),
      children: children,
      subagents: subagents(summary.id, index),
      nestedSubagentLastExecutedAt: nested.latest,
      nestedSubagentBackground: nested.background,
      nestedSubagentIds: nested.ids
    )
  }

  private func taskNode(_ task: TaskSummary, _ index: HomeTreeIndex) -> HomeNode {
    var seen: Set<String> = []
    var children: [HomeChild] = []
    if let id = index.origins[task.id], let origin = summaries[id] {
      seen.insert(id)
      let nested = nestedSubagentStats(id, index)
      children.append(
        HomeChild(
          kind: .session(origin),
          level: 1,
          subagents: subagents(id, index),
          startedHere: true,
          nestedSubagentLastExecutedAt: nested.latest,
          nestedSubagentBackground: nested.background,
          nestedSubagentIds: nested.ids
        ))
      children += homeRows(under: id, level: 2, &seen, index)
    }
    children += task.startedSteps.flatMap { step -> [HomeChild] in
      let session = step.sessionId.flatMap { summaries[$0] }
      let stepSubagents = step.sessionId.map { self.subagents($0, index) } ?? []
      let nested =
        step.sessionId.map { self.nestedSubagentStats($0, index) } ?? (latest: 0, background: false, ids: [])
      let row = HomeChild(
        kind: .step(step, session: session),
        level: 1,
        subagents: stepSubagents,
        nestedSubagentLastExecutedAt: nested.latest,
        nestedSubagentBackground: nested.background,
        nestedSubagentIds: nested.ids
      )
      guard let sessionId = step.sessionId, seen.insert(sessionId).inserted else { return [row] }
      return [row] + homeRows(under: sessionId, level: 2, &seen, index)
    }
    return HomeNode(host: self, kind: .task(task), children: children)
  }

  /// The sub-sessions under a session, depth first, each followed by its own; what its sub-agents
  /// started hangs where they would. Everything below the first level aligns with the second.
  private func homeRows(under id: String, level: Int, _ seen: inout Set<String>, _ index: HomeTreeIndex)
    -> [HomeChild]
  {
    var out: [HomeChild] = []
    for kidId in index.kids[id] ?? [] {
      guard let kid = summaries[kidId], seen.insert(kidId).inserted else { continue }
      let nested = nestedSubagentStats(kidId, index)
      out.append(
        HomeChild(
          kind: .session(kid),
          level: level,
          subagents: subagents(kidId, index),
          nestedSubagentLastExecutedAt: nested.latest,
          nestedSubagentBackground: nested.background,
          nestedSubagentIds: nested.ids
        ))
      out += homeRows(under: kidId, level: 2, &seen, index)
    }
    for agentId in index.agents[id] ?? [] {
      guard seen.insert(agentId).inserted else { continue }
      out += homeRows(under: agentId, level: level, &seen, index)
    }
    return out
  }

  private func subagents(_ id: String, _ index: HomeTreeIndex) -> [SessionSummary] {
    (index.agents[id] ?? []).compactMap { summaries[$0] }
  }

  private func nestedSubagentStats(_ id: String, _ index: HomeTreeIndex)
    -> (latest: Double, background: Bool, ids: [String])
  {
    var seen: Set<String> = []
    var latest: Double = 0
    var background = false
    var ids: [String] = []
    func walk(_ parentId: String) {
      for agentId in index.agents[parentId] ?? [] {
        guard seen.insert(agentId).inserted, let summary = summaries[agentId] else { continue }
        ids.append(agentId)
        latest = max(latest, summary.lastExecutedAt)
        if summary.hasBackgroundWork { background = true }
        walk(agentId)
      }
    }
    walk(id)
    return (latest, background, ids)
  }
}

extension HomeNode {
  /// The sessions its row and the rows under it show, which a change to builds it again.
  fileprivate var sessionIds: [String] {
    var ids = subagents.map(\.id) + nestedSubagentIds
    if let session { ids.append(session.id) }
    for child in children {
      if let id = child.session?.id ?? child.sessionId { ids.append(id) }
      ids += child.subagents.map(\.id)
      ids += child.nestedSubagentIds
    }
    return ids
  }
}
