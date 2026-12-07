import KettuKit
import Observation
import SwiftUI

/// A request waiting in a session: a tool's permission, a question or a plan to approve, an
/// agent's first use of a mobile device, a change to Kettu's settings, or a use of a terminal or
/// tab the user opened.
enum PendingAsk {
  case tool(ToolEntry)
  case device(DeviceAccessEntry)
  case settings(SettingsChangeEntry)
  case routineChange(RoutineChangeEntry)
  case surface(SurfaceAccessEntry)
  case genui(GenUiEntry)

  /// The request in a thread's entries that waits, the latest first.
  static func latest(in entries: [ThreadEntry]) -> PendingAsk? {
    for entry in entries.reversed() {
      switch entry {
      case .tool(let tool) where tool.permission != nil && tool.permissionResult == nil: return .tool(tool)
      case .botWorkRequest(let work) where work.waits: return .tool(work.syntheticToolEntry)
      case .deviceAccess(let access) where access.decision == nil: return .device(access)
      case .settingsChange(let change) where change.asked && change.outcome == nil: return .settings(change)
      case .routineChange(let change) where change.outcome == nil: return .routineChange(change)
      case .surfaceAccess(let access) where access.decision == nil: return .surface(access)
      case .genui(let card) where card.status == .waiting: return .genui(card)
      default: continue
      }
    }
    return nil
  }
}

/// A session whose request Home shows, with what changes when the request may have.
struct AskSource {
  let host: HostModel
  let sessionId: String
  let changedAt: Double
}

/// The requests waiting on Home, read for each waiting session, since the session list says only
/// how many there are.
@Observable
final class PendingAsks {
  /// 每个会话当前所有待用户处理（非 calm）的请求列表，按线程顺序排列，支持同一 Bot 对话并发多条上报请求。
  private var allAsks: [SessionRef: [OpenRequest]] = [:]
  /// When each session's request began to wait, and its workflow suggestion, from hosts that say.
  private var times: [SessionRef: Double] = [:]
  private var suggestions: [SessionRef: KettuKit.WorkflowSuggestion] = [:]
  /// What each waiting session was last read at, so only the sessions that changed since are read
  /// again, coming back to Home too.
  @ObservationIgnored private var readKeys: [SessionRef: String] = [:]
  /// How many sessions' requests are read at once.
  private static let parallelReads = 4
  /// What a card hid as it was answered, until the requests are read again, to put back if the
  /// answer fails. Observed, so the request bar drops a request the moment it is answered.
  private var hidden: [SessionRef: (asks: [OpenRequest], suggestion: KettuKit.WorkflowSuggestion?)] = [:]
  /// 按条目 ID 乐观隐藏的单条请求（同一 Bot 对话并发多条 `bot_work_request` 时互不影响）。
  private var hiddenEntries: [SessionRef: Set<String>] = [:]
  /// Why the last answer on a session's card failed, keyed by session and request entry id.
  private var failures: [SessionRef: [String: String]] = [:]

  /// What is picked and written so far for the questions and plans on the card.
  @ObservationIgnored let drafts = RequestDrafts()

  /// 返回会话当前待审批请求；指定 `entryId` 时精确匹配该条目，避免同一 Bot 对话多并发上报时串台。
  func ask(_ host: HostModel, _ sessionId: String, entryId: String? = nil) -> OpenRequest? {
    guard host.state.isConnected else { return nil }
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    let hiddenIds = hiddenEntries[ref] ?? []
    let visible = (allAsks[ref] ?? []).filter { !hiddenIds.contains($0.id) }
    if let entryId {
      return visible.first { $0.id == entryId }
    }
    return visible.first
  }

  /// When the session's open request began to wait, from hosts that say.
  func askedAt(_ host: HostModel, _ sessionId: String) -> Double? {
    times[SessionRef(hostId: host.id, sessionId: sessionId)]
  }

  /// A workflow suggestion that waits in the session, from hosts that list them.
  func suggestion(_ host: HostModel, _ sessionId: String) -> KettuKit.WorkflowSuggestion? {
    guard host.state.isConnected else { return nil }
    return suggestions[SessionRef(hostId: host.id, sessionId: sessionId)]
  }

  /// Changes whenever a waiting session or its host does, so the requests are read again.
  func key(_ sources: [AskSource]) -> String {
    sources.map { "\($0.host.id)/\($0.sessionId)/\(Self.key($0))" }.joined(separator: ",")
  }

  private static func key(_ source: AskSource) -> String {
    "\(source.changedAt)/\(source.host.state.isConnected)"
  }

  /// Reads the requests of the sessions that changed since they were last read, a few at a time,
  /// and lets go of those of sessions that no longer wait.
  func refresh(_ sources: [AskSource]) async {
    let waiting = Set(sources.map(Self.ref))
    for ref in readKeys.keys where !waiting.contains(ref) { set(ref, nil, key: nil) }
    var seen: Set<SessionRef> = []
    var pending: [(ref: SessionRef, key: String, host: HostModel, connected: Bool)] = []
    for source in sources {
      let ref = Self.ref(source)
      let key = Self.key(source)
      guard seen.insert(ref).inserted, readKeys[ref] != key else { continue }
      pending.append((ref: ref, key: key, host: source.host, connected: source.host.state.isConnected))
    }
    var changed = pending.makeIterator()
    await withTaskGroup(of: (ref: SessionRef, key: String, read: Waiting?).self) { group in
      func readNext() {
        guard !Task.isCancelled, let item = changed.next() else { return }
        guard item.connected else { return group.addTask { (item.ref, item.key, nil) } }
        group.addTask { (item.ref, item.key, await Self.waiting(item.host, item.ref.sessionId)) }
      }
      for _ in 0..<Self.parallelReads { readNext() }
      for await done in group {
        // A read given up as Home went or its sessions changed is not taken for nothing waiting.
        if done.read != nil || !Task.isCancelled { set(done.ref, done.read, key: done.key) }
        readNext()
      }
    }
  }

  private static func ref(_ source: AskSource) -> SessionRef {
    SessionRef(hostId: source.host.id, sessionId: source.sessionId)
  }

  /// What a session's requests read as, read at `key`; nil when it no longer waits or could not be
  /// read.
  private func set(_ ref: SessionRef, _ read: Waiting?, key: String?) {
    let list = read.map { OpenRequest.waiting(in: $0.entries).filter { !$0.calm } } ?? []
    let next: [OpenRequest]? = list.isEmpty ? nil : list
    if allAsks[ref] != next { allAsks[ref] = next }
    if times[ref] != read?.askedAt { times[ref] = read?.askedAt }
    if suggestions[ref] != read?.suggestion { suggestions[ref] = read?.suggestion }
    readKeys[ref] = key
    if hidden[ref] != nil { hidden[ref] = nil }
    if hiddenEntries[ref] != nil { hiddenEntries[ref] = nil }
    if let existingFailures = failures[ref] {
      let alive = Set(list.map(\.id))
      let kept = existingFailures.filter { alive.contains($0.key) }
      failures[ref] = kept.isEmpty ? nil : kept
    }
  }

  /// The session's request was answered here and stays hidden until its session is read again.
  func answeredHere(_ host: HostModel, _ sessionId: String, entryId: String? = nil) -> Bool {
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    if let entryId {
      return hiddenEntries[ref]?.contains(entryId) == true || hidden[ref] != nil
    }
    return hidden[ref] != nil
  }

  /// Hides the request at once; the session's next summary says what is still waiting.
  func answered(_ host: HostModel, _ sessionId: String, entryId: String? = nil) {
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    if let entryId {
      var ids = hiddenEntries[ref] ?? []
      ids.insert(entryId)
      hiddenEntries[ref] = ids
      failures[ref]?.removeValue(forKey: entryId)
      let remaining = (allAsks[ref] ?? []).filter { !ids.contains($0.id) }
      if remaining.isEmpty && suggestions[ref] == nil {
        hidden[ref] = (allAsks[ref] ?? [], suggestions[ref])
      }
      return
    }
    hidden[ref] = (allAsks[ref] ?? [], suggestions[ref])
    failures[ref] = nil
    allAsks[ref] = nil
    suggestions[ref] = nil
  }

  /// The answer did not go: the request it hid comes back at once, with why on its card.
  func answerFailed(_ host: HostModel, _ sessionId: String, entryId: String? = nil, _ words: String?) {
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    if let entryId {
      if var ids = hiddenEntries[ref] {
        ids.remove(entryId)
        hiddenEntries[ref] = ids.isEmpty ? nil : ids
      }
      if let kept = hidden.removeValue(forKey: ref), (allAsks[ref] ?? []).isEmpty, suggestions[ref] == nil {
        if !kept.asks.isEmpty { allAsks[ref] = kept.asks }
        suggestions[ref] = kept.suggestion
      }
      if let words, let id = ask(host, sessionId, entryId: entryId)?.id {
        var map = failures[ref] ?? [:]
        map[id] = words
        failures[ref] = map
      }
      return
    }
    // Requests read again meanwhile say what waits better than what was hidden.
    if let kept = hidden.removeValue(forKey: ref), (allAsks[ref] ?? []).isEmpty, suggestions[ref] == nil {
      if !kept.asks.isEmpty { allAsks[ref] = kept.asks }
      suggestions[ref] = kept.suggestion
    }
    if let words, let id = ask(host, sessionId)?.id {
      var map = failures[ref] ?? [:]
      map[id] = words
      failures[ref] = map
    }
  }

  /// Why answering the request the session's card shows failed, until it is answered again.
  func failure(_ host: HostModel, _ sessionId: String, entryId: String? = nil) -> String? {
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    guard let id = ask(host, sessionId, entryId: entryId)?.id else { return nil }
    return failures[ref]?[id]
  }

  /// Answers a session's request on a card: it hides at once and comes back, with why, if the
  /// answer fails.
  func answerer(
    _ host: HostModel, _ sessionId: String, entryId: String? = nil, sent: @escaping @MainActor () -> Void = {}
  ) -> RequestAnswerer {
    RequestAnswerer(
      host: host, sessionId: sessionId,
      failed: { [weak self] in self?.answerFailed(host, sessionId, entryId: entryId, $0) },
      sent: { [weak self] in
        self?.answered(host, sessionId, entryId: entryId)
        sent()
      })
  }

  private typealias Waiting = (entries: [ThreadEntry], askedAt: Double?, suggestion: KettuKit.WorkflowSuggestion?)

  /// The session's entries that wait for an answer, when the latest of them began to wait and a
  /// waiting workflow suggestion; or its latest page on a host without a call for them.
  private static func waiting(_ host: HostModel, _ sessionId: String) async -> Waiting? {
    if host.reportsRunState {
      guard let read = try? await host.client.requests(sessionId) else { return nil }
      let entries: [ThreadEntry] = read.entries.map { ThreadEntry(json: $0) }
      let waiting: KettuKit.WorkflowSuggestion? = read.suggestions?.last
      var times: [Double] = entries.compactMap { entry in read.askedAt?[entry.id] }
      if let waiting { times.append(waiting.createdAt) }
      return (entries, times.max(), waiting)
    }
    guard let snapshot = try? await host.client.snapshot(sessionId),
      let thread = try? await ThreadState.reading(snapshot)
    else { return nil }
    return (thread.entries, nil, nil)
  }
}

/// The whole of the tasks Home shows more than a summary of: what one in Needs you waits for, and
/// the rounds of one whose steps hang open. Read again whenever the task's summary changes.
@Observable
final class TaskViews {
  private var views: [TaskRef: TaskView] = [:]

  func view(_ host: HostModel, _ taskId: String) -> TaskView? {
    views[TaskRef(hostId: host.id, taskId: taskId)]
  }

  func key(_ nodes: [HomeNode]) -> String {
    nodes.compactMap { node in
      node.task.map { "\(node.host.id)/\($0.id)/\($0.updatedAt)/\(node.host.state.isConnected)" }
    }
    .joined(separator: ",")
  }

  func refresh(_ nodes: [HomeNode]) async {
    var found: [TaskRef: TaskView] = [:]
    for node in nodes {
      guard let task = node.task else { continue }
      let ref = TaskRef(hostId: node.host.id, taskId: task.id)
      if node.host.state.isConnected, let view = try? await node.host.client.task(task.id) {
        found[ref] = view
      } else if let kept = views[ref] {
        found[ref] = kept
      }
    }
    views = found
  }
}
