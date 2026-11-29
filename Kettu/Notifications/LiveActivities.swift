import ActivityKit
import Foundation
import KettuKit
import UIKit
import os

/// Desired local Live Activity state with a stable fingerprint to skip redundant disk/ActivityKit writes.
struct LocalActivityDraft: Equatable {
  var appHostId: String
  var platform: String?
  /// Stable payload fingerprint excluding volatile timestamps (`at`).
  var fingerprint: JSONValue
  /// Full v=1 payload JSON written to the App Group container for the Widget Extension.
  var payload: JSONValue
  /// Optional expiry date (for example, 2 minutes after a turn finishes).
  var staleDate: Date?
}

/// Coordinates remote push-to-start and app-driven local Live Activities:
/// - Observes `pushToStartTokenUpdates` and per-activity `pushTokenUpdates` so hosts can seamlessly
///   take over updates and endings via APNs once the app is suspended in the background.
/// - Reconciles local and remote activities across hosts, preserves recent local tokens across
///   in-flight transitions, and ends stale/empty/orphaned activities before pruning local snapshots.
@MainActor
final class LiveActivities {
  private typealias Waiting = Activity<WaitingRequestsAttributes>

  private(set) var startToken: String?
  private var tokenTracker = LiveActivityTokenTracker()
  private var followed: Set<String> = []
  /// Activity ids created locally by this process so `activityUpdates` does not double-reconcile them.
  private var localActivityIds: Set<String> = []
  private var changed: () -> Void = {}
  private var onActivityUpdate: () -> Void = {}
  /// Most recent fingerprint applied per host to avoid redundant ActivityKit updates.
  private var lastFingerprints: [String: JSONValue] = [:]
  /// Serializes local sync and end operations so App Group writes and ActivityKit calls never race.
  private var syncTask: Task<Void, Never>?
  /// Wakes reconciliation when the earliest future `staleDate` passes.
  private var expiryTask: Task<Void, Never>?

  /// Subscribes to push-to-start tokens and activity lifecycle updates.
  func start(changed: @escaping () -> Void, onActivityUpdate: @escaping () -> Void = {}) {
    self.changed = changed
    self.onActivityUpdate = onActivityUpdate
    // 启动时先同步读取已有的 push-to-start 令牌与活跃实时活动，避免首次对账前误把主机端令牌清空。
    if let token = Waiting.pushToStartToken {
      startToken = PushTarget.hex(token)
    }
    for activity in Waiting.activities { follow(activity) }
    Task { [weak self] in
      for await token in Waiting.pushToStartTokenUpdates {
        guard let self else { return }
        let hex = PushTarget.hex(token)
        guard hex != self.startToken else { continue }
        self.startToken = hex
        self.changed()
      }
    }
    Task { [weak self] in
      for await activity in Waiting.activityUpdates {
        guard let self else { return }
        self.follow(activity)
        if !self.localActivityIds.contains(activity.id) {
          self.handleExternalActivity(activity)
        }
      }
    }
  }

  func updateToken(host: String) -> String? { tokenTracker.token(for: host) }

  /// Whether at least one Live Activity is currently active.
  var hasActive: Bool { !Waiting.activities.isEmpty }

  /// Immediately ends the Live Activity for a host, then prunes its local snapshot.
  func end(host: String) {
    enqueue {
      self.lastFingerprints[host] = nil
      await Self.end { Self.owner(of: $0) == .host(host) }
      self.pruneLocalEntries(hostIds: [host])
    }
  }

  /// 后台收到 `withdraw` 静默推送且主机未连线时，联动结束正展示该会话唯一待审批请求的过期灵动岛。
  func endWaitingActivityIfWithdrawn(hostId: String, sessionId: String?) async -> Bool {
    #if DEBUG
      if SystemGallery.isOn { return false }
    #endif
    let opener = PushOpener.shared()
    let hosts = AppGroup.container.flatMap { AppGroupFile.pushHosts(in: $0).read() }
    let snapshot = AppGroup.container.flatMap { AppGroupFile.liveActivity(in: $0).read() } ?? LocalActivitySnapshot()
    var idsToEnd: Set<String> = []
    for activity in Waiting.activities {
      let descriptor = LiveActivityDescriptor(
        id: activity.id,
        owner: Self.owner(of: activity, opener: opener, hosts: hosts),
        stateSealed: activity.content.state.sealed,
        staleDate: activity.content.staleDate)
      if LiveActivityReconciler.shouldEndOnWithdraw(
        descriptor: descriptor, hostId: hostId, sessionId: sessionId, snapshot: snapshot, opener: opener)
      {
        idsToEnd.insert(activity.id)
      }
    }
    guard !idsToEnd.isEmpty else { return false }
    let ending = idsToEnd
    await Self.end { ending.contains($0.id) }
    lastFingerprints[hostId] = nil
    pruneLocalEntries(hostIds: [hostId])
    return true
  }

  /// Immediately ends all Live Activities, then clears local snapshots.
  func endAll() {
    enqueue {
      self.lastFingerprints.removeAll()
      self.expiryTask?.cancel()
      self.expiryTask = nil
      await Self.end { _ in true }
      self.clearLocalEntriesSync()
    }
  }

  /// Reconciles active Live Activities against live hosts' drafts (serialized, idempotent,
  /// ending stale/empty/orphaned activities before removing their App Group entries).
  func syncLocal(
    drafts: [String: LocalActivityDraft], liveHostIds: Set<String>, activeHostIds: Set<String>, enabled: Bool
  ) {
    enqueue {
      await self.applyLocalSync(
        drafts: drafts, liveHostIds: liveHostIds, activeHostIds: activeHostIds, enabled: enabled)
    }
  }

  private func enqueue(_ work: @escaping @MainActor () async -> Void) {
    let previous = syncTask
    syncTask = Task { [weak self] in
      _ = await previous?.value
      guard self != nil, !Task.isCancelled else { return }
      await work()
    }
  }

  private func handleExternalActivity(_ activity: Waiting) {
    #if DEBUG
      if SystemGallery.isOn { return }
    #endif
    let now = Date.now
    let snapshot = AppGroup.container.flatMap { AppGroupFile.liveActivity(in: $0).read() } ?? LocalActivitySnapshot()
    let opener = PushOpener.shared()
    if LiveActivityReconciler.hasValidContent(
      stateSealed: activity.content.state.sealed, staleDate: activity.content.staleDate,
      snapshot: snapshot, opener: opener, now: now
    ) == false {
      let id = activity.id
      enqueue {
        await Self.end { $0.id == id }
      }
      return
    }
    onActivityUpdate()
  }

  private func applyLocalSync(
    drafts: [String: LocalActivityDraft], liveHostIds: Set<String>, activeHostIds: Set<String>, enabled: Bool
  ) async {
    #if DEBUG
      if SystemGallery.isOn { return }
    #endif
    let allowed = enabled && ActivityAuthorizationInfo().areActivitiesEnabled
    let now = Date.now
    let file = AppGroup.container.map { AppGroupFile.liveActivity(in: $0) }
    var snapshot = file?.read() ?? LocalActivitySnapshot()
    let opener = PushOpener.shared()
    let hosts = AppGroup.container.flatMap { AppGroupFile.pushHosts(in: $0).read() }

    let existing = Waiting.activities
    let descriptors = existing.map { activity in
      LiveActivityDescriptor(
        id: activity.id,
        owner: Self.owner(of: activity, opener: opener, hosts: hosts),
        stateSealed: activity.content.state.sealed,
        staleDate: activity.content.staleDate)
    }

    let plan = LiveActivityReconciler.plan(
      activities: descriptors,
      draftHostIds: Set(drafts.keys),
      liveHostIds: liveHostIds,
      activeHostIds: activeHostIds,
      snapshot: snapshot,
      opener: opener,
      enabled: allowed,
      now: now)

    if !allowed {
      lastFingerprints.removeAll()
      expiryTask?.cancel()
      expiryTask = nil
      if !plan.idsToEnd.isEmpty {
        let ending = plan.idsToEnd
        await Self.end { ending.contains($0.id) }
      }
      if !plan.snapshotHostIdsToPrune.isEmpty, let file {
        try? file.write(LocalActivitySnapshot())
      }
      return
    }

    let canRequestNew = UIApplication.shared.applicationState != .background
    var nextStaleDates: [Date] = []

    // Apply updates and new starts first while retaining ending hosts' entries until `end` finishes.
    for (hostId, draft) in drafts {
      if let stale = draft.staleDate, stale > now {
        nextStaleDates.append(stale)
      }
      let primary = plan.primaryByHost[hostId]
      let activeLocalToken: String? =
        primary.flatMap { LocalActivitySnapshot.parseStateMarker($0.stateSealed) }
        .flatMap { $0.hostId == hostId ? $0.token : nil }
      if let primary, lastFingerprints[hostId] == draft.fingerprint, let entry = snapshot.entries[hostId],
        primary.stateSealed == LocalActivitySnapshot.stateMarker(hostId: hostId, token: entry.token)
      {
        continue
      }
      // Once the app is in the background and APNs has already taken over with a valid remote
      // envelope, keep the remote state instead of fighting APNs during the background task window.
      if !canRequestNew, let primary, activeLocalToken == nil,
        LiveActivityReconciler.hasValidContent(
          stateSealed: primary.stateSealed, staleDate: primary.staleDate,
          snapshot: snapshot, opener: opener, now: now
        ) == true
      {
        continue
      }

      let token = String(UUID().uuidString.prefix(8)).lowercased()
      let entry = LocalActivityEntry(
        token: token, appHostId: draft.appHostId, platform: draft.platform, payload: draft.payload)
      snapshot.set(entry, for: hostId, preservingToken: activeLocalToken)

      // Persist before invoking ActivityKit update/request so the Widget Extension resolves the token immediately.
      if let file {
        do {
          try file.write(snapshot)
        } catch {
          Logger.notifications.error("Could not write local Live Activity state: \(error.localizedDescription)")
          continue
        }
      }

      let state = WaitingRequestsAttributes.ContentState(
        sealed: LocalActivitySnapshot.stateMarker(hostId: hostId, token: token))
      let content = ActivityContent(state: state, staleDate: draft.staleDate)

      if let primary {
        await Self.update(id: primary.id, content: content)
        lastFingerprints[hostId] = draft.fingerprint
      } else if canRequestNew {
        do {
          // Request with `pushType: .token` so the host receives an update token for background takeover.
          let attributes = WaitingRequestsAttributes(
            sealed: LocalActivitySnapshot.attributesMarker(hostId: hostId))
          let activity = try Waiting.request(attributes: attributes, content: content, pushType: .token)
          localActivityIds.insert(activity.id)
          follow(activity)
          lastFingerprints[hostId] = draft.fingerprint
        } catch {
          Logger.notifications.error("Could not start local Live Activity: \(error.localizedDescription)")
        }
      }
    }

    // End obsolete, duplicate, expired, and empty activities before pruning their local snapshots.
    if !plan.idsToEnd.isEmpty {
      let ending = plan.idsToEnd
      await Self.end { ending.contains($0.id) }
      for descriptor in descriptors where ending.contains(descriptor.id) {
        if case .host(let hostId) = descriptor.owner, drafts[hostId] == nil {
          lastFingerprints[hostId] = nil
        }
      }
    }

    // Prune local entries only after their corresponding activities have finished ending.
    if !plan.snapshotHostIdsToPrune.isEmpty, let file {
      var changed = false
      for hostId in plan.snapshotHostIdsToPrune where snapshot.remove(hostId: hostId) {
        changed = true
      }
      if changed {
        try? file.write(snapshot)
      }
    }

    for descriptor in descriptors where !plan.idsToEnd.contains(descriptor.id) {
      if let stale = descriptor.staleDate, stale > now {
        nextStaleDates.append(stale)
      }
    }
    scheduleExpiry(nextDate: nextStaleDates.min(), now: now)
  }

  private func scheduleExpiry(nextDate: Date?, now: Date) {
    expiryTask?.cancel()
    expiryTask = nil
    guard let nextDate else { return }
    let delay = max(1, nextDate.timeIntervalSince(now) + 0.5)
    expiryTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(delay))
      guard let self, !Task.isCancelled else { return }
      self.onActivityUpdate()
    }
  }

  private func pruneLocalEntries(hostIds: Set<String>) {
    guard let container = AppGroup.container else { return }
    let file = AppGroupFile.liveActivity(in: container)
    guard var snapshot = file.read() else { return }
    var changed = false
    for hostId in hostIds where snapshot.remove(hostId: hostId) {
      changed = true
    }
    if changed {
      try? file.write(snapshot)
    }
  }

  private func clearLocalEntriesSync() {
    guard let container = AppGroup.container else { return }
    let file = AppGroupFile.liveActivity(in: container)
    guard let snapshot = file.read(), !snapshot.entries.isEmpty || !snapshot.previous.isEmpty else { return }
    try? file.write(LocalActivitySnapshot())
  }

  private nonisolated static func update(
    id: String, content: ActivityContent<WaitingRequestsAttributes.ContentState>
  ) async {
    guard let activity = Waiting.activities.first(where: { $0.id == id }) else { return }
    await activity.update(content)
  }

  private nonisolated static func end(where matches: (Waiting) -> Bool) async {
    let active = Waiting.activities
    guard !active.isEmpty else { return }
    for activity in active where matches(activity) {
      await activity.end(nil, dismissalPolicy: .immediate)
    }
  }

  /// Re-checks activities that could not be followed earlier (for example before first unlock).
  func followAgain() {
    let active = Waiting.activities
    guard !active.isEmpty else { return }
    for activity in active { follow(activity) }
  }

  private func follow(_ activity: Waiting) {
    guard !followed.contains(activity.id) else { return }
    #if DEBUG
      if SystemGallery.isOn { return }
    #endif
    let host: String
    switch Self.owner(of: activity) {
    case .host(let id): host = id
    case .nobody:
      let id = activity.id
      enqueue { await Self.end { $0.id == id } }
      return
    case .unknown: return
    }
    let activityId = activity.id
    followed.insert(activityId)
    tokenTracker.register(activityId: activityId, hostId: host)
    // 若活动已有 update 令牌则立即可用，防止异步流尚未产出前触发同步将主机端旧令牌抹空。
    if let token = activity.pushToken,
      tokenTracker.setToken(PushTarget.hex(token), for: activityId, hostId: host)
    {
      changed()
    }
    Task { [weak self] in
      for await token in activity.pushTokenUpdates {
        guard let self else { return }
        if self.tokenTracker.setToken(PushTarget.hex(token), for: activityId, hostId: host) {
          self.changed()
        }
      }
    }
    Task { [weak self] in
      for await state in activity.activityStateUpdates where state == .ended || state == .dismissed {
        guard let self else { return }
        self.followed.remove(activityId)
        self.localActivityIds.remove(activityId)
        if let result = self.tokenTracker.remove(activityId: activityId) {
          if !result.hostStillActive {
            self.lastFingerprints[result.hostId] = nil
          }
          if result.tokenChanged {
            self.changed()
          }
        }
        return
      }
    }
  }

  /// Resolves which app host owns a Live Activity from its local marker or sealed remote attributes.
  private nonisolated static func owner(
    of activity: Waiting, opener: PushOpener? = PushOpener.shared(),
    hosts: PushHosts? = AppGroup.container.flatMap { AppGroupFile.pushHosts(in: $0).read() }
  ) -> LiveActivityOwner {
    LiveActivityOwner(attributes: activity.attributes.sealed, opener: opener, hosts: hosts)
  }
}
