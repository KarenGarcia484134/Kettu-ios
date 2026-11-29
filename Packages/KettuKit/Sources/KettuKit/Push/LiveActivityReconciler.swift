import Foundation

/// Minimal snapshot of an active Live Activity needed for reconciliation without ActivityKit types.
public struct LiveActivityDescriptor: Equatable, Sendable {
  public var id: String
  public var owner: LiveActivityOwner
  public var stateSealed: String
  public var staleDate: Date?

  public init(id: String, owner: LiveActivityOwner, stateSealed: String, staleDate: Date? = nil) {
    self.id = id
    self.owner = owner
    self.stateSealed = stateSealed
    self.staleDate = staleDate
  }
}

/// Reconciliation actions computed from current ActivityKit instances and desired host drafts.
public struct LiveActivitySyncPlan: Equatable, Sendable {
  /// Activity ids that should be ended immediately.
  public var idsToEnd: Set<String>
  /// Existing primary activity to update in place for each host that has a desired draft.
  public var primaryByHost: [String: LiveActivityDescriptor]
  /// Host ids whose local snapshot entries should be removed only AFTER `idsToEnd` finish ending.
  public var snapshotHostIdsToPrune: Set<String>

  public init(
    idsToEnd: Set<String> = [],
    primaryByHost: [String: LiveActivityDescriptor] = [:],
    snapshotHostIdsToPrune: Set<String> = []
  ) {
    self.idsToEnd = idsToEnd
    self.primaryByHost = primaryByHost
    self.snapshotHostIdsToPrune = snapshotHostIdsToPrune
  }
}

/// Pure reconciliation planner for local and remote-started Live Activities across multiple hosts.
public enum LiveActivityReconciler {
  /// Whether an activity's current state still has valid displayable content.
  /// Returns `nil` when a remote envelope cannot be inspected yet (e.g. keychain locked before
  /// first unlock) so reconciliation never prematurely ends a valid locked-device activity.
  public static func hasValidContent(
    stateSealed: String,
    staleDate: Date?,
    snapshot: LocalActivitySnapshot,
    opener: PushOpener?,
    now: Date
  ) -> Bool? {
    if let staleDate, staleDate <= now {
      return false
    }
    if let marker = LocalActivitySnapshot.parseStateMarker(stateSealed) {
      guard let entry = snapshot.entry(hostId: marker.hostId, token: marker.token),
        let content = PushContent(localJSON: entry.payload)
      else {
        return false
      }
      return LiveActivityShown(content).hasContent
    }
    guard let opener else { return nil }
    let content = opener.open(stateSealed)
    return LiveActivityShown(content).hasContent
  }

  /// 后台收到 `withdraw` 静默推送且主机尚未在线对账时，判断活跃灵动岛是否正展示该被撤回会话的唯一待审批请求。
  /// 仅当处于 `.requests` 态、数量不超过 1 且会话匹配时返回 true，避免误杀多条请求或运行中/报错态。
  public static func shouldEndOnWithdraw(
    descriptor: LiveActivityDescriptor,
    hostId: String,
    sessionId: String?,
    snapshot: LocalActivitySnapshot,
    opener: PushOpener?
  ) -> Bool {
    guard descriptor.owner == .host(hostId) else { return false }
    let content: PushContent?
    if let marker = LocalActivitySnapshot.parseStateMarker(descriptor.stateSealed) {
      guard let entry = snapshot.entry(hostId: marker.hostId, token: marker.token) else { return false }
      content = PushContent(localJSON: entry.payload)
    } else {
      guard let opener else { return false }
      content = opener.open(descriptor.stateSealed)
    }
    let shown = LiveActivityShown(content)
    guard shown.kind == .requests, (shown.count ?? 0) <= 1 else { return false }
    if let sessionId, let shownSession = shown.sessionId, shownSession != sessionId {
      return false
    }
    return true
  }

  /// Computes which activities to keep, update, or end and which local snapshot entries to prune
  /// once ending completes.
  public static func plan(
    activities: [LiveActivityDescriptor],
    draftHostIds: Set<String>,
    liveHostIds: Set<String>,
    activeHostIds: Set<String>,
    snapshot: LocalActivitySnapshot,
    opener: PushOpener?,
    enabled: Bool,
    now: Date = .now
  ) -> LiveActivitySyncPlan {
    let allSnapshotHosts = Set(snapshot.entries.keys).union(snapshot.previous.keys)
    if !enabled {
      return LiveActivitySyncPlan(
        idsToEnd: Set(activities.map(\.id)),
        primaryByHost: [:],
        snapshotHostIdsToPrune: allSnapshotHosts)
    }

    var byHost: [String: [LiveActivityDescriptor]] = [:]
    var idsToEnd: Set<String> = []

    for activity in activities {
      switch activity.owner {
      case .host(let hostId):
        if !activeHostIds.contains(hostId) {
          idsToEnd.insert(activity.id)
        } else {
          byHost[hostId, default: []].append(activity)
        }
      case .nobody:
        idsToEnd.insert(activity.id)
      case .unknown:
        // If the remote opener is available and the state itself is definitely empty/expired, end it.
        if hasValidContent(
          stateSealed: activity.stateSealed, staleDate: activity.staleDate, snapshot: snapshot, opener: opener, now: now
        ) == false {
          idsToEnd.insert(activity.id)
        }
      }
    }

    var primaryByHost: [String: LiveActivityDescriptor] = [:]

    for (hostId, list) in byHost {
      if draftHostIds.contains(hostId) {
        if let primary = list.last {
          primaryByHost[hostId] = primary
          if list.count > 1 {
            idsToEnd.formUnion(list.dropLast().map(\.id))
          }
        }
        continue
      }

      if liveHostIds.contains(hostId) {
        // The host is live and confirms nothing should be shown: end every activity for it.
        idsToEnd.formUnion(list.map(\.id))
        continue
      }

      // Host is temporarily offline or not yet live: keep at most one valid activity and end
      // duplicates, expired activities, empty count==0 activities, or orphaned local markers.
      var valid: [LiveActivityDescriptor] = []
      for activity in list {
        let stateValid = hasValidContent(
          stateSealed: activity.stateSealed, staleDate: activity.staleDate, snapshot: snapshot, opener: opener, now: now
        )
        if stateValid == false {
          idsToEnd.insert(activity.id)
        } else {
          valid.append(activity)
        }
      }
      if valid.count > 1 {
        idsToEnd.formUnion(valid.dropLast().map(\.id))
      }
    }

    // Track local snapshot host ids still referenced by any activity that is NOT being ended.
    var survivingLocalHosts: Set<String> = []
    for activity in activities where !idsToEnd.contains(activity.id) {
      if let marker = LocalActivitySnapshot.parseStateMarker(activity.stateSealed) {
        survivingLocalHosts.insert(marker.hostId)
      }
    }

    var snapshotHostIdsToPrune: Set<String> = []
    for hostId in allSnapshotHosts where !draftHostIds.contains(hostId) && !survivingLocalHosts.contains(hostId) {
      if !activeHostIds.contains(hostId) || liveHostIds.contains(hostId) || byHost[hostId] == nil
        || (byHost[hostId]?.allSatisfy { idsToEnd.contains($0.id) } == true)
      {
        snapshotHostIdsToPrune.insert(hostId)
      }
    }

    return LiveActivitySyncPlan(
      idsToEnd: idsToEnd, primaryByHost: primaryByHost, snapshotHostIdsToPrune: snapshotHostIdsToPrune)
  }
}

/// Tracks ActivityKit update push tokens per activity instance so ending a duplicate or stale
/// activity never clears a newer active activity's token for the same host.
public struct LiveActivityTokenTracker: Equatable, Sendable {
  private struct Entry: Equatable, Sendable {
    var hostId: String
    var token: String?
    var order: UInt64
  }

  private var entries: [String: Entry] = [:]
  private var nextOrder: UInt64 = 0

  public init() {}

  public mutating func register(activityId: String, hostId: String) {
    guard entries[activityId] == nil else { return }
    nextOrder += 1
    entries[activityId] = Entry(hostId: hostId, token: nil, order: nextOrder)
  }

  /// Stores an updated push token for `activityId`. Returns true if the host's effective token changed.
  @discardableResult
  public mutating func setToken(_ token: String, for activityId: String, hostId: String) -> Bool {
    let before = self.token(for: hostId)
    if var existing = entries[activityId] {
      existing.hostId = hostId
      existing.token = token
      entries[activityId] = existing
    } else {
      nextOrder += 1
      entries[activityId] = Entry(hostId: hostId, token: token, order: nextOrder)
    }
    return self.token(for: hostId) != before
  }

  /// Removes a finished activity and reports whether the host still has another active activity
  /// and whether its effective update token changed.
  @discardableResult
  public mutating func remove(activityId: String) -> (hostId: String, hostStillActive: Bool, tokenChanged: Bool)? {
    guard let existing = entries[activityId] else { return nil }
    let before = token(for: existing.hostId)
    entries.removeValue(forKey: activityId)
    let after = token(for: existing.hostId)
    let stillActive = entries.values.contains { $0.hostId == existing.hostId }
    return (existing.hostId, stillActive, before != after)
  }

  public func token(for hostId: String) -> String? {
    entries.values
      .filter { $0.hostId == hostId && $0.token != nil }
      .max(by: { $0.order < $1.order })?
      .token
  }

  public func hasActivity(for hostId: String) -> Bool {
    entries.values.contains { $0.hostId == hostId }
  }
}

/// Decision for whether a local Live Activity update should apply immediately, skip, or wait for
/// the running-state cooldown to expire.
public enum LiveActivityUpdateDecision: Equatable, Sendable {
  case skip
  case applyNow
  case deferFor(TimeInterval)
}

/// Coalesces minor in-flight `running` local Live Activity updates (such as tool `body`, `phase`,
/// or `activityKind` churn) so ActivityKit does not repeatedly bounce the Dynamic Island icon,
/// while applying urgent state transitions immediately.
public enum LiveActivityThrottle {
  /// Minimum interval between minor local `running` refreshes.
  public static let runningMinInterval: TimeInterval = 10

  public static func decision(
    previousFingerprint: JSONValue?,
    previousUrgentFingerprint: JSONValue?,
    previousAppliedAt: Date?,
    activeMatchesCurrentEntry: Bool,
    nextFingerprint: JSONValue,
    nextUrgentFingerprint: JSONValue,
    isRunning: Bool,
    force: Bool,
    now: Date,
    minInterval: TimeInterval = runningMinInterval
  ) -> LiveActivityUpdateDecision {
    if activeMatchesCurrentEntry, previousFingerprint == nextFingerprint {
      return .skip
    }
    guard !force, isRunning, activeMatchesCurrentEntry,
      previousUrgentFingerprint == nextUrgentFingerprint,
      let previousAppliedAt
    else {
      return .applyNow
    }
    let elapsed = now.timeIntervalSince(previousAppliedAt)
    if elapsed >= minInterval {
      return .applyNow
    }
    return .deferFor(max(0.25, minInterval - elapsed))
  }
}
