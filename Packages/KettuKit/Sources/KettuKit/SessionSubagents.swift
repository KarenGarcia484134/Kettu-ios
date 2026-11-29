import Foundation

/// Pure lookup helpers for resolving a session's unarchived sub-agents and child sub-sessions
/// from a host's session summary map, shared across Home and the regular-width split sidebar.
public enum SessionSubagents {
  /// Direct unarchived sub-agents (`origin == .subagent`) of `sessionId`, ordered oldest first
  /// by `(createdAt, id)` to match `HomeTree`.
  public static func directSubagents(
    of sessionId: String,
    in summaries: [String: SessionSummary]
  ) -> [SessionSummary] {
    summaries.values
      .filter { $0.parentId == sessionId && $0.origin == .subagent && $0.archivedAt == nil && $0.id != sessionId }
      .sorted(by: oldestFirst)
  }

  /// Unarchived user-originated child sub-sessions (`origin == .user`) hanging under `sessionId`
  /// at any depth (including ones spawned by intermediate sub-agents), in depth-first tree order
  /// with siblings ordered oldest first by `(createdAt, id)`.
  public static func childSessions(
    of sessionId: String,
    in summaries: [String: SessionSummary]
  ) -> [SessionSummary] {
    var kidsByParent: [String: [SessionSummary]] = [:]
    var subagentsByParent: [String: [SessionSummary]] = [:]
    for summary in summaries.values where summary.archivedAt == nil {
      guard let parentId = summary.parentId, summary.id != parentId else { continue }
      switch summary.origin {
      case .user:
        kidsByParent[parentId, default: []].append(summary)
      case .subagent:
        subagentsByParent[parentId, default: []].append(summary)
      default:
        break
      }
    }
    for key in kidsByParent.keys { kidsByParent[key]?.sort(by: oldestFirst) }
    for key in subagentsByParent.keys { subagentsByParent[key]?.sort(by: oldestFirst) }

    var seen: Set<String> = [sessionId]
    var out: [SessionSummary] = []

    func walk(under id: String) {
      for kid in kidsByParent[id] ?? [] where seen.insert(kid.id).inserted {
        out.append(kid)
        walk(under: kid.id)
      }
      for agent in subagentsByParent[id] ?? [] where seen.insert(agent.id).inserted {
        walk(under: agent.id)
      }
    }

    walk(under: sessionId)
    return out
  }

  /// Whether any direct sub-agent, child sub-session, or descendant sub-agent under `sessionId`
  /// is currently waiting on user input or ended with an error attention flag.
  public static func hasWaitingDescendant(
    of sessionId: String,
    in summaries: [String: SessionSummary]
  ) -> Bool {
    let direct = directSubagents(of: sessionId, in: summaries)
    if direct.contains(where: isWaiting) { return true }
    let children = childSessions(of: sessionId, in: summaries)
    if children.contains(where: isWaiting) { return true }
    for child in children {
      if directSubagents(of: child.id, in: summaries).contains(where: isWaiting) { return true }
    }
    return false
  }

  /// Whether any direct sub-agent, child sub-session, or descendant sub-agent under `sessionId`
  /// is currently running or starting.
  public static func hasRunningDescendant(
    of sessionId: String,
    in summaries: [String: SessionSummary]
  ) -> Bool {
    let direct = directSubagents(of: sessionId, in: summaries)
    if direct.contains(where: isWorking) { return true }
    let children = childSessions(of: sessionId, in: summaries)
    if children.contains(where: isWorking) { return true }
    for child in children {
      if directSubagents(of: child.id, in: summaries).contains(where: isWorking) { return true }
    }
    return false
  }

  private static func isWaiting(_ summary: SessionSummary) -> Bool {
    summary.permissionCount > 0 || summary.attention == .permission || summary.attention == .error
  }

  private static func isWorking(_ summary: SessionSummary) -> Bool {
    summary.status.isRunning || summary.status == .starting
  }

  private static func oldestFirst(_ lhs: SessionSummary, _ rhs: SessionSummary) -> Bool {
    (lhs.createdAt, lhs.id) < (rhs.createdAt, rhs.id)
  }
}
