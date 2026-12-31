import Foundation
import KettuKit
import Observation
import SwiftUI
import UIKit

/// Navigation payload pushed when tapping an item in Overview.
enum OverviewDetailRoute: Hashable {
  case workflow(hostId: String, taskId: String)
  case session(hostId: String, sessionId: String)
  case routine(hostId: String, routineId: String)

  var hostId: String {
    switch self {
    case .workflow(let hostId, _), .session(let hostId, _), .routine(let hostId, _): hostId
    }
  }
}

/// One deduplicated item in Overview's waiting queue (shared by the Away card count, Inbox switch
/// badge, and the step-by-step Review sheet).
struct OverviewWaitingEntry: Identifiable {
  enum Kind {
    /// One or more blocking requests (permissions, questions, plans, workflow review, routine run)
    /// belonging to the same canonical session, workflow task, or routine.
    case need([NeedItem])
    /// An unmuted Inbox hand-off waiting for user action, not already represented by a blocking need.
    case handOff(InboxSenderThread)
  }

  let key: OverviewWaitingKey
  let id: String
  let title: String
  let updatedAt: Double
  let kind: Kind

  var primaryNeed: NeedItem? {
    if case .need(let items) = kind { items.first } else { nil }
  }

  var handOffThread: InboxSenderThread? {
    if case .handOff(let thread) = kind { thread } else { nil }
  }
}

/// One unified item displayed in Overview's project-grouped list across all paired computers.
struct OverviewWorkItem: Identifiable {
  enum Payload {
    case workflow(TaskSummary)
    case session(SessionSummary, bot: BotView?, botName: String?, subSessions: [SessionSummary])
    case routine(Routine)
    case inboxHandOff(InboxSenderThread)
  }

  let id: String
  let host: HostModel
  let projectPath: String?
  let projectName: String
  let kind: OverviewKind
  let bucket: OverviewBucket
  let title: String
  let activityLine: String
  let updatedAt: Double
  let unread: Bool
  let payload: Payload

  var task: TaskSummary? {
    if case .workflow(let task) = payload { task } else { nil }
  }

  var session: SessionSummary? {
    if case .session(let summary, _, _, _) = payload { summary } else { nil }
  }

  var routine: Routine? {
    if case .routine(let routine) = payload { routine } else { nil }
  }

  var inboxHandOff: InboxSenderThread? {
    if case .inboxHandOff(let thread) = payload { thread } else { nil }
  }

  var bot: BotView? {
    if case .session(_, let bot, _, _) = payload { bot } else { nil }
  }

  var botName: String? {
    if case .session(_, _, let name, _) = payload { name } else { nil }
  }

  var subSessions: [SessionSummary] {
    if case .session(_, _, _, let subs) = payload { subs } else { [] }
  }

  /// True when the item can be stopped from Overview (running or waiting session/workflow, or active routine run).
  var canStop: Bool {
    switch payload {
    case .workflow(let task):
      return task.status == .running
    case .session:
      return bucket == .running || bucket == .waiting
    case .routine(let routine):
      return routine.activeRun?.status == .running || routine.activeRun?.status == .starting
    case .inboxHandOff:
      return false
    }
  }

  /// True when a workflow was stopped/cancelled — stopped workflows cannot be resumed.
  var isStoppedWorkflow: Bool {
    if case .workflow(let task) = payload {
      return task.status == .cancelled
    }
    return false
  }

  /// True when a disconnected/interrupted session can be resumed with one tap (never workflows).
  var canResume: Bool {
    guard case .session(let summary, _, _, _) = payload else { return false }
    if summary.interrupted != nil { return true }
    if bucket == .stopped && summary.lastTurn?.reason == .cancelled { return true }
    return false
  }

  /// True when the item can be archived (not running, and not a routine or inbox hand-off).
  var canArchive: Bool {
    switch payload {
    case .workflow(let task):
      return task.status != .running
    case .session:
      return !canStop
    case .routine, .inboxHandOff:
      return false
    }
  }

  /// Step progress for planned sessions (`4/6`).
  var stepProgress: (current: Int, total: Int)? {
    guard case .session(let summary, _, _, _) = payload, let plan = summary.plan, plan.total > 0 else { return nil }
    let current = min(
      plan.total, max(plan.done + (plan.done < plan.total ? 1 : 0), (plan.current?.index ?? plan.done) + 1))
    return (current, plan.total)
  }

  var detailRoute: OverviewDetailRoute? {
    switch payload {
    case .workflow(let task): .workflow(hostId: host.id, taskId: task.id)
    case .session(let summary, _, _, _): .session(hostId: host.id, sessionId: summary.id)
    case .routine(let routine): .routine(hostId: host.id, routineId: routine.id)
    case .inboxHandOff: nil
    }
  }
}

/// One project section in Overview (all computers merged under matching project names or "No project").
struct OverviewProjectGroup: Identifiable {
  let id: String
  let name: String
  let isNoProject: Bool
  let items: [OverviewWorkItem]

  var waitingCount: Int { items.count { $0.bucket == .waiting } }
  var runningCount: Int { items.count { $0.bucket == .running } }
  var hasWaiting: Bool { waitingCount > 0 }
}

/// Central reactive state & host-action coordinator for the Overview / Inbox tab.
@Observable
@MainActor
final class OverviewStore {
  /// Remembered active side (`Overview` vs `Inbox`), defaulting to `.overview` on first open.
  var side: OverviewSide =
    UserDefaults.standard.string(forKey: "overviewSide").flatMap(OverviewSide.init(rawValue:)) ?? .overview
  {
    didSet {
      UserDefaults.standard.set(side.rawValue, forKey: "overviewSide")
      if side == .inbox && editing {
        exitEditMode()
      }
    }
  }

  /// Active kind filter chip in Overview.
  var kind: OverviewKind = .all

  /// System-style Edit Mode active in Overview.
  var editing = false
  var selectedIds: Set<String> = []
  var foldedGroups: Set<String> = []
  var expandedSubSessionParents: Set<String> = []

  /// Local away-return tracker for the "While you were away" summary card (no extra permissions).
  var awayTracker = OverviewAwayTracker(
    dismissedBatchKey: UserDefaults.standard.string(forKey: "overviewAwayDismissedBatch")
  )

  /// Pending confirmation state for stopping a single workflow or batch of items.
  var pendingStopWorkflow: OverviewWorkItem?
  var pendingBatchStop: [OverviewWorkItem]?
  var batchBusy = false
  var batchFailure: OverviewBatchSummary?

  /// Presents the unified step-by-step waiting review drawer opened by "Review" on the Away card.
  var reviewQueueSheet = false

  /// Failures from deferred workflow answers (either in background or after leaving the detail page)
  /// surfaced unmistakably on the main window so an unconfirmed approval is never silently lost.
  var sendFailureAlert: [DeferredWorkflowAnswerCoordinator.SendFailure] = []

  /// Deferred workflow review / person-step answers held during the 5-second Undo toast window or
  /// currently sending to the host. Keyed by `"\(hostId)/\(taskId)/\(roundId)"`.
  var pendingWorkflowAnswers: [String: DeferredWorkflowAnswerCoordinator.PendingEntry] = [:]

  @ObservationIgnored private let defaults = UserDefaults.standard
  @ObservationIgnored private let deferredAnswers = DeferredWorkflowAnswerCoordinator()
  @ObservationIgnored private var pendingToastIds: [String: UUID] = [:]
  @ObservationIgnored private weak var toastApp: AppModel?
  @ObservationIgnored private var flushBackgroundTask: UIBackgroundTaskIdentifier = .invalid

  init() {
    deferredAnswers.onChange = { [weak self] in
      guard let self else { return }
      self.pendingWorkflowAnswers = self.deferredAnswers.pending
    }
    deferredAnswers.onToastDismiss = { [weak self] key in
      guard let self, let toastId = self.pendingToastIds.removeValue(forKey: key) else { return }
      if self.toastApp?.toast?.id == toastId {
        self.toastApp?.toast = nil
      }
    }
    deferredAnswers.onForegroundFailure = { [weak self] failure in
      guard let self else { return }
      self.enqueueSendFailures([failure])
    }
  }

  // MARK: - Lifecycle (While you were away & Background Flush)

  func handleForegroundChange(
    _ foreground: Bool,
    in app: AppModel? = nil,
    nowMs: Double = Date.now.timeIntervalSince1970 * 1000
  ) {
    if let app { toastApp = app }
    deferredAnswers.isForeground = foreground
    if foreground {
      awayTracker.didBecomeActive(at: nowMs)
      endFlushBackgroundTask()
      let failures = deferredAnswers.consumeDeferredFailures()
      if !failures.isEmpty {
        enqueueSendFailures(failures)
        if let app {
          for hostId in Set(failures.map(\.hostId)) {
            app.host(hostId)?.requestsMayDiffer()
          }
        }
      }
    } else {
      awayTracker.didLeaveForeground(at: nowMs)
      flushOnBackgroundIfNeeded()
    }
  }

  /// Flushes all waiting/in-flight workflow answers belonging to `hostId` (or all hosts if nil).
  func flushPendingAnswers(hostId: String? = nil) async {
    if let hostId {
      await deferredAnswers.flush(hostId: hostId)
    } else {
      await deferredAnswers.flushAll()
    }
  }

  /// Returns true when any deferred workflow answer is currently waiting or sending for `hostId`.
  func hasPendingAnswers(for hostId: String) -> Bool {
    pendingWorkflowAnswers.values.contains { $0.hostId == hostId }
  }

  /// Immediately attempts to flush pending answers if a host drops offline so they fail cleanly,
  /// revert to waiting, and notify the user instead of lingering in an unconfirmed state.
  func handleHostDisconnected(hostId: String) {
    guard hasPendingAnswers(for: hostId) else { return }
    Task { @MainActor [weak self] in
      await self?.deferredAnswers.flush(hostId: hostId)
    }
  }

  func clearSendFailureAlert() {
    sendFailureAlert.removeAll()
  }

  private func enqueueSendFailures(_ failures: [DeferredWorkflowAnswerCoordinator.SendFailure]) {
    for failure in failures {
      sendFailureAlert.removeAll { $0.id == failure.id }
      sendFailureAlert.append(failure)
    }
  }

  /// Flushes pending deferred workflow answers immediately when the app starts leaving the
  /// foreground (e.g. `.active -> .inactive` on Lock or Home) so approvals do not wait for the
  /// background transition animation to complete. Idempotent with `handleForegroundChange(false)`.
  func flushOnLeavingForeground() {
    flushOnBackgroundIfNeeded()
  }

  private func flushOnBackgroundIfNeeded() {
    guard deferredAnswers.hasPendingWork else { return }
    beginFlushBackgroundTask()
    Task { @MainActor [weak self] in
      guard let self else { return }
      await self.deferredAnswers.flushAll()
      self.endFlushBackgroundTask()
    }
  }

  private func beginFlushBackgroundTask() {
    guard flushBackgroundTask == .invalid else { return }
    flushBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Send pending workflow answers") {
      [weak self] in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.deferredAnswers.markExpiredInBackground(
          reason: String(localized: "The app was suspended before the request finished.")
        )
        self.endFlushBackgroundTask()
      }
    }
  }

  private func endFlushBackgroundTask() {
    guard flushBackgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(flushBackgroundTask)
    flushBackgroundTask = .invalid
  }

  func dismissAway(batchKey: String) {
    awayTracker.dismiss(batchKey: batchKey)
    defaults.set(batchKey, forKey: "overviewAwayDismissedBatch")
  }

  #if DEBUG
    func seedAwayForGallery(durationMs: Double, sinceMs: Double) {
      awayTracker = OverviewAwayTracker(
        backgroundedAt: nil,
        awayDurationMs: durationMs,
        awaySinceMs: sinceMs,
        dismissedBatchKey: nil
      )
    }
  #endif

  // MARK: - Edit Mode

  func enterEditMode() {
    editing = true
    selectedIds = []
  }

  func exitEditMode() {
    editing = false
    selectedIds = []
  }

  func toggleSelection(_ id: String) {
    if selectedIds.contains(id) {
      selectedIds.remove(id)
    } else {
      selectedIds.insert(id)
    }
  }

  func toggleSelectAll(visibleIds: [String]) {
    let visible = Set(visibleIds)
    if !visible.isEmpty && visible.isSubset(of: selectedIds) {
      selectedIds.subtract(visible)
    } else {
      selectedIds.formUnion(visible)
    }
  }

  func toggleFold(_ groupId: String) {
    if foldedGroups.contains(groupId) {
      foldedGroups.remove(groupId)
    } else {
      foldedGroups.insert(groupId)
    }
  }

  func toggleSubSessions(_ itemId: String) {
    if expandedSubSessionParents.contains(itemId) {
      expandedSubSessionParents.remove(itemId)
    } else {
      expandedSubSessionParents.insert(itemId)
    }
  }

  // MARK: - Canonical Waiting Queue (Single Source of Truth)

  /// Deduplicated waiting items across sessions, workflow tasks, routines, and Inbox hand-offs.
  /// Guarantees identical counts across Overview's "Needs you" rows, the "While you were away"
  /// summary card, the Inbox switcher badge, and the step-by-step Review queue.
  func waitingEntries(in app: AppModel) -> [OverviewWaitingEntry] {
    var blockingOrder: [OverviewWaitingKey] = []
    var blockingNeeds: [OverviewWaitingKey: [NeedItem]] = [:]
    var blockingTitle: [OverviewWaitingKey: String] = [:]
    var blockingUpdatedAt: [OverviewWaitingKey: Double] = [:]

    for item in app.requests.items(in: app) {
      let key = canonicalWaitingKey(for: item)
      if blockingNeeds[key] == nil {
        blockingOrder.append(key)
        blockingTitle[key] = item.name(in: app)
        blockingUpdatedAt[key] = item.askedAt
      } else {
        blockingUpdatedAt[key] = max(blockingUpdatedAt[key] ?? 0, item.askedAt)
      }
      blockingNeeds[key, default: []].append(item)
    }

    var handOffOrder: [OverviewWaitingKey] = []
    var handOffByKey: [OverviewWaitingKey: InboxSenderThread] = [:]
    for thread in app.agentInbox.senderThreads() where thread.hasWaitingHandOff {
      let key = OverviewWaitingKey.fromInboxSender(
        hostId: thread.hostId,
        sender: thread.sender,
        taskId: thread.latest.taskId,
        routineId: thread.latest.routineId,
        sessionId: thread.latest.sessionId
      )
      if case .task(let hostId, let taskId) = key, app.host(hostId)?.tasks[taskId]?.status == .cancelled {
        continue
      }
      if handOffByKey[key] == nil {
        handOffOrder.append(key)
        handOffByKey[key] = thread
      }
    }

    let orderedKeys = OverviewWaitingDeduplicator.uniqueKeys(blocking: blockingOrder, handOffs: handOffOrder)
    var entries: [OverviewWaitingEntry] = []
    for key in orderedKeys {
      if let items = blockingNeeds[key], !items.isEmpty {
        entries.append(
          OverviewWaitingEntry(
            key: key,
            id: waitingKeyId(key),
            title: blockingTitle[key] ?? items[0].name(in: app),
            updatedAt: blockingUpdatedAt[key] ?? items[0].askedAt,
            kind: .need(items)
          )
        )
      } else if let thread = handOffByKey[key] {
        let info = InboxSenderInfo.resolve(thread: thread, in: app)
        entries.append(
          OverviewWaitingEntry(
            key: key,
            id: waitingKeyId(key),
            title: info.name,
            updatedAt: thread.sortTimestamp,
            kind: .handOff(thread)
          )
        )
      }
    }
    return entries.sorted { a, b in
      a.updatedAt != b.updatedAt ? a.updatedAt > b.updatedAt : a.id < b.id
    }
  }

  private func canonicalWaitingKey(for item: NeedItem) -> OverviewWaitingKey {
    switch item.kind {
    case .task(let task):
      return .task(hostId: item.host.id, taskId: task.id)
    case .run(let need):
      return .routine(hostId: item.host.id, routineId: need.routine.id)
    case .session(let summary):
      if let node = item.node {
        switch node.kind {
        case .task(let task):
          return .task(hostId: item.host.id, taskId: task.id)
        case .session(let parent):
          return .session(hostId: item.host.id, sessionId: parent.id)
        }
      }
      return .session(hostId: item.host.id, sessionId: summary.id)
    }
  }

  private func waitingKeyId(_ key: OverviewWaitingKey) -> String {
    switch key {
    case .session(let hostId, let sessionId): "session:\(hostId)/\(sessionId)"
    case .task(let hostId, let taskId): "task:\(hostId)/\(taskId)"
    case .routine(let hostId, let routineId): "routine:\(hostId)/\(routineId)"
    case .bot(let hostId, let botId): "bot:\(hostId)/\(botId)"
    }
  }

  // MARK: - Projection (Zero per-row detail calls)

  /// Collects all non-archived active items across all paired computers from existing list summaries.
  func allItems(in app: AppModel) -> (active: [OverviewWorkItem], idle: [OverviewWorkItem], quietProjects: Int) {
    var active: [OverviewWorkItem] = []
    var idle: [OverviewWorkItem] = []
    var seenSessions: Set<SessionRef> = []
    var seenWaitingKeys: Set<OverviewWaitingKey> = []
    var activeProjectKeys: Set<String> = []
    var totalProjectKeys: Set<String> = []

    let failedRoutineMessages = Dictionary(
      grouping: app.agentInbox.state.items.values.filter { $0.item.kind == .failed && $0.item.routineId != nil },
      by: { "\($0.hostId)/\($0.item.routineId ?? "")" }
    )
    let waitingHandOffThreads = app.agentInbox.senderThreads().filter(\.hasWaitingHandOff)
    var waitingHandOffKeys: Set<OverviewWaitingKey> = []
    for thread in waitingHandOffThreads {
      waitingHandOffKeys.insert(
        OverviewWaitingKey.fromInboxSender(
          hostId: thread.hostId,
          sender: thread.sender,
          taskId: thread.latest.taskId,
          routineId: thread.latest.routineId,
          sessionId: thread.latest.sessionId
        )
      )
    }

    for host in app.hosts {
      for project in host.projects where project.archivedAt == nil {
        totalProjectKeys.insert("\(host.id)/\(project.path)")
      }

      // 1. Workflow tasks and top-level sessions from `host.homeTree`.
      for node in host.homeTree {
        switch node.kind {
        case .task(let task):
          guard task.archivedAt == nil else { continue }
          for step in task.steps {
            if let sid = step.sessionId { seenSessions.insert(SessionRef(hostId: host.id, sessionId: sid)) }
          }
          let taskKey = OverviewWaitingKey.task(hostId: host.id, taskId: task.id)
          let hasHandOff = waitingHandOffKeys.contains(taskKey)
          let bucket = task.status == .cancelled ? .stopped : (hasHandOff ? .waiting : taskBucket(task, node: node))
          if bucket == .waiting { seenWaitingKeys.insert(taskKey) }
          let isNoProj = task.projectPath.isEmpty
          let projName = isNoProj ? String(localized: "No project") : host.projectName(task.projectPath)
          let item = OverviewWorkItem(
            id: "task:\(host.id)/\(task.id)",
            host: host,
            projectPath: isNoProj ? nil : task.projectPath,
            projectName: projName,
            kind: .workflow,
            bucket: bucket,
            title: task.title,
            activityLine: taskActivityLine(task),
            updatedAt: task.updatedAt,
            unread: task.unread,
            payload: .workflow(task)
          )
          if bucket == .idle {
            idle.append(item)
          } else {
            active.append(item)
            if !isNoProj { activeProjectKeys.insert("\(host.id)/\(task.projectPath)") }
          }

        case .session(let summary):
          guard summary.archivedAt == nil, summary.prepared == nil else { continue }
          let ref = SessionRef(hostId: host.id, sessionId: summary.id)
          guard seenSessions.insert(ref).inserted else { continue }

          let childSessions = node.children.compactMap(\.session).filter { $0.archivedAt == nil }
          for sub in childSessions {
            seenSessions.insert(SessionRef(hostId: host.id, sessionId: sub.id))
          }

          let sessionKey = OverviewWaitingKey.session(hostId: host.id, sessionId: summary.id)
          let hasHandOff = waitingHandOffKeys.contains(sessionKey)
          let bucket = hasHandOff ? .waiting : sessionBucket(summary, node: node, childSessions: childSessions)
          if bucket == .waiting { seenWaitingKeys.insert(sessionKey) }
          let isBot = summary.isBotWork
          let resolvedBot = summary.bot.flatMap { b in
            app.host(b.homeHostId ?? host.id)?.bot(b.botId) ?? host.bot(b.botId)
          }
          let resolvedBotName = resolvedBot?.name ?? summary.bot?.botName
          let isNoProj = summary.scratch || summary.projectPath.isEmpty
          let projName = isNoProj ? String(localized: "No project") : host.projectName(summary.projectPath)
          let unread = summary.attention == .unread || childSessions.contains { $0.attention == .unread }

          let item = OverviewWorkItem(
            id: "session:\(host.id)/\(summary.id)",
            host: host,
            projectPath: isNoProj ? nil : summary.projectPath,
            projectName: projName,
            kind: isBot ? .bot : .session,
            bucket: bucket,
            title: summary.shownTitle,
            activityLine: sessionActivityLine(summary, bucket: bucket, childSessions: childSessions),
            updatedAt: max(summary.updatedAt, childSessions.map(\.updatedAt).max() ?? 0),
            unread: unread,
            payload: .session(summary, bot: resolvedBot, botName: resolvedBotName, subSessions: childSessions)
          )
          if bucket == .idle {
            idle.append(item)
          } else {
            active.append(item)
            if !isNoProj { activeProjectKeys.insert("\(host.id)/\(summary.projectPath)") }
          }
        }
      }

      // 2. Private Bot work sessions and escalated `bot_main` waiting sessions not listed in project tree.
      for summary in host.summaries.values {
        guard summary.archivedAt == nil, summary.prepared == nil else { continue }
        let isBotWork = summary.isBotWork
        let isWaitingBotMain = summary.origin == .botMain && summary.waits
        guard isBotWork || isWaitingBotMain else { continue }
        let ref = SessionRef(hostId: host.id, sessionId: summary.id)
        guard seenSessions.insert(ref).inserted else { continue }
        let sessionKey = OverviewWaitingKey.session(hostId: host.id, sessionId: summary.id)
        let hasHandOff = waitingHandOffKeys.contains(sessionKey)
        let bucket = hasHandOff ? .waiting : standaloneSessionBucket(summary)
        guard bucket != .idle else { continue }
        if bucket == .waiting { seenWaitingKeys.insert(sessionKey) }
        let resolvedBot = summary.bot.flatMap { b in
          app.host(b.homeHostId ?? host.id)?.bot(b.botId) ?? host.bot(b.botId)
        }
        let resolvedBotName = resolvedBot?.name ?? summary.bot?.botName
        let isNoProj = summary.scratch || summary.projectPath.isEmpty
        let projName = isNoProj ? String(localized: "No project") : host.projectName(summary.projectPath)
        active.append(
          OverviewWorkItem(
            id: "session:\(host.id)/\(summary.id)",
            host: host,
            projectPath: isNoProj ? nil : summary.projectPath,
            projectName: projName,
            kind: .bot,
            bucket: bucket,
            title: summary.shownTitle,
            activityLine: sessionActivityLine(summary, bucket: bucket, childSessions: []),
            updatedAt: summary.updatedAt,
            unread: summary.attention == .unread,
            payload: .session(summary, bot: resolvedBot, botName: resolvedBotName, subSessions: [])
          )
        )
        if !isNoProj { activeProjectKeys.insert("\(host.id)/\(summary.projectPath)") }
      }

      // 3. Routines with waiting runs, active runs, failures, or unseen completions.
      for routine in app.requests.routines.lists[host.id]?.routines ?? [] {
        let activeRun = routine.activeRun
        let isWaitingRun: Bool = {
          if case .waiting = routine.rowStatus { return true }
          return activeRun?.sessionId.flatMap { host.summary($0)?.waits } == true
        }()
        let routineKey = OverviewWaitingKey.routine(hostId: host.id, routineId: routine.id)
        let hasHandOff = waitingHandOffKeys.contains(routineKey)
        let isRunning = activeRun?.status == .running || activeRun?.status == .starting
        let failedInbox = failedRoutineMessages["\(host.id)/\(routine.id)"]?.first?.item
        let isFailed =
          routine.lastRun?.status == .failed || failedInbox != nil || routine.unseen.failed > 0
        let isUnseen = routine.unseen.ended > 0 || routine.unseen.failed > 0
        guard isWaitingRun || hasHandOff || isRunning || isFailed || isUnseen else { continue }

        let bucket: OverviewBucket =
          if isWaitingRun || hasHandOff {
            .waiting
          } else if isRunning {
            .running
          } else if isFailed {
            .stopped
          } else {
            .doneUnread
          }
        if bucket == .waiting { seenWaitingKeys.insert(routineKey) }
        let projPath = routine.projectPath.flatMap { $0.isEmpty ? nil : $0 }
        let projName = projPath.map { host.projectName($0) } ?? String(localized: "No project")
        let activity: String =
          if isWaitingRun {
            String(localized: "Waiting for you")
          } else if let failedInbox, !failedInbox.title.isEmpty {
            failedInbox.title
          } else if isFailed {
            routine.lastRun?.error?.message ?? String(localized: "Last run failed")
          } else if isRunning {
            String(localized: "Running")
          } else {
            String(localized: "Finished")
          }
        let updated = max(
          activeRun?.startedAt ?? 0,
          routine.lastRun?.endedAt ?? routine.lastRun?.startedAt ?? 0,
          failedInbox?.createdAt ?? 0,
          routine.updatedAt
        )
        active.append(
          OverviewWorkItem(
            id: "routine:\(host.id)/\(routine.id)",
            host: host,
            projectPath: projPath,
            projectName: projName,
            kind: .routine,
            bucket: bucket,
            title: routine.name.isEmpty ? String(localized: "Routine") : routine.name,
            activityLine: activity,
            updatedAt: updated,
            unread: isUnseen || failedInbox?.unread == true,
            payload: .routine(routine)
          )
        )
        if let projPath { activeProjectKeys.insert("\(host.id)/\(projPath)") }
      }
    }

    // 4. Waiting Inbox hand-offs whose routine/session/task/bot is not already listed above.
    for thread in waitingHandOffThreads {
      let key = OverviewWaitingKey.fromInboxSender(
        hostId: thread.hostId,
        sender: thread.sender,
        taskId: thread.latest.taskId,
        routineId: thread.latest.routineId,
        sessionId: thread.latest.sessionId
      )
      guard !seenWaitingKeys.contains(key), let host = app.host(thread.hostId) else { continue }
      seenWaitingKeys.insert(key)
      let info = InboxSenderInfo.resolve(thread: thread, in: app)
      let projPath = thread.latest.projectPath.flatMap { $0.isEmpty ? nil : $0 }
      let projName = projPath.map { host.projectName($0) } ?? String(localized: "No project")
      let kind: OverviewKind =
        switch thread.sender.kind {
        case .task: .workflow
        case .routine: .routine
        case .bot: .bot
        case .session: .session
        }
      active.append(
        OverviewWorkItem(
          id: "handoff:\(thread.id)",
          host: host,
          projectPath: projPath,
          projectName: projName,
          kind: kind,
          bucket: .waiting,
          title: info.name,
          activityLine: thread.latest.title,
          updatedAt: thread.sortTimestamp,
          unread: thread.hasUnread,
          payload: .inboxHandOff(thread)
        )
      )
      if let projPath { activeProjectKeys.insert("\(host.id)/\(projPath)") }
    }

    idle.sort { $0.updatedAt > $1.updatedAt }
    let quietProjects = max(0, totalProjectKeys.subtracting(activeProjectKeys).count)
    return (active, idle, quietProjects)
  }

  /// Counts per filter kind (used by the horizontal kind filter chips).
  func kindCounts(active: [OverviewWorkItem]) -> [OverviewKind: Int] {
    var counts: [OverviewKind: Int] = [.all: active.count]
    for item in active {
      counts[item.kind, default: 0] += 1
    }
    return counts
  }

  /// Project-grouped active items filtered by `kind`, sorted with waiting groups first and
  /// within each group by `OverviewBucket` then newest first.
  func groups(active: [OverviewWorkItem], kind: OverviewKind) -> [OverviewProjectGroup] {
    let filtered = kind == .all ? active : active.filter { $0.kind == kind }
    let byGroup = Dictionary(grouping: filtered) { item -> String in
      item.projectPath == nil ? "__no_project__" : item.projectName
    }
    return byGroup.map { key, list in
      let sorted = list.sorted { a, b in
        if a.bucket != b.bucket { return a.bucket < b.bucket }
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        return a.id < b.id
      }
      let isNoProject = key == "__no_project__"
      return OverviewProjectGroup(
        id: key,
        name: isNoProject ? String(localized: "No project") : key,
        isNoProject: isNoProject,
        items: sorted
      )
    }
    .sorted { a, b in
      if a.isNoProject != b.isNoProject { return !a.isNoProject }
      if a.hasWaiting != b.hasWaiting { return a.hasWaiting }
      let aTop = a.items.first?.updatedAt ?? 0
      let bTop = b.items.first?.updatedAt ?? 0
      return aTop > bTop
    }
  }

  // MARK: - Bucket & Activity Line Helpers

  private func taskBucket(_ task: TaskSummary, node: HomeNode) -> OverviewBucket {
    if task.status == .cancelled { return .stopped }
    if task.status == .done || task.status == .dropped { return task.unread ? .doneUnread : .idle }
    if task.needsYou || node.needsYou { return .waiting }
    if task.error { return .stopped }
    if task.running || task.status == .running { return .running }
    return task.unread ? .doneUnread : .idle
  }

  private func sessionBucket(_ summary: SessionSummary, node: HomeNode, childSessions: [SessionSummary])
    -> OverviewBucket
  {
    // Respect `node.needsYou` (read-only `bot_work` sessions delegate permissions to their Bot and
    // run rather than waiting on the user, matching Home and RequestStore).
    if node.needsYou { return .waiting }
    if summary.interrupted != nil { return .stopped }
    if summary.attention == .error || summary.status == .failed { return .stopped }
    if case .limit? = RowEnding(summary) { return .stopped }
    if case .failed? = RowEnding(summary) { return .stopped }
    if node.running || summary.working || summary.status == .starting || summary.isBotWork && summary.waits
      || childSessions.contains(where: \.working)
    {
      return .running
    }
    if summary.attention == .unread || childSessions.contains(where: { $0.attention == .unread }) {
      return .doneUnread
    }
    return .idle
  }

  private func standaloneSessionBucket(_ summary: SessionSummary) -> OverviewBucket {
    if !summary.isBotWork && summary.waits { return .waiting }
    if summary.interrupted != nil || summary.attention == .error || summary.status == .failed { return .stopped }
    if summary.working || summary.status == .starting || (summary.isBotWork && summary.waits) { return .running }
    if summary.attention == .unread { return .doneUnread }
    return .idle
  }

  private func taskActivityLine(_ task: TaskSummary) -> String {
    if task.status == .cancelled { return String(localized: "Stopped") }
    if task.status == .done || task.status == .dropped {
      return (task.status == .dropped || task.end == .dropped)
        ? String(localized: "Dropped") : String(localized: "Done")
    }
    let waiting = task.steps.filter { $0.state == .needsYou }
    let running = task.steps.filter { $0.state == .running }
    if let firstWait = waiting.first {
      if running.isEmpty {
        return String(localized: "\(firstWait.shownName) needs your review")
      }
      return String(localized: "\(firstWait.shownName) ready, \(running.count) running")
    }
    if let firstRun = running.first {
      if firstRun.rounds > 1 {
        return String(localized: "\(firstRun.shownName) round \(firstRun.rounds)")
      }
      if running.count > 1 {
        return String(localized: "\(firstRun.shownName) +\(running.count - 1)")
      }
      return firstRun.shownName
    }
    if task.error { return String(localized: "Stopped with an error") }
    return task.shownWorkflowName
  }

  private func sessionActivityLine(
    _ summary: SessionSummary,
    bucket: OverviewBucket,
    childSessions: [SessionSummary]
  ) -> String {
    if bucket == .waiting {
      if childSessions.contains(where: \.waits) && !summary.waits {
        return String(localized: "A sub-session needs you")
      }
      if let text = summary.plan?.current?.text, !text.isEmpty {
        return String(localized: "Waiting · \(text)")
      }
      return String(localized: "Waiting for you")
    }
    if summary.interrupted != nil {
      return String(localized: "Overview status: Interrupted", defaultValue: "Interrupted")
    }
    if bucket == .stopped {
      if let err = summary.lastTurn?.error, !err.isEmpty { return err }
      if summary.lastTurn?.reason == .cancelled { return String(localized: "Stopped") }
      return String(localized: "Stopped")
    }
    if bucket == .running {
      if let detail = summary.activity?.detail, !detail.isEmpty { return detail }
      if let current = summary.plan?.current?.text, !current.isEmpty { return current }
      if let phase = summary.phase, !phase.isEmpty { return phase }
      return String(localized: "Working")
    }
    if let summaryText = summary.lastTurn?.summary, !summaryText.isEmpty { return summaryText }
    if let files = summary.lastTurn?.changedFiles, files > 0 {
      return files == 1 ? String(localized: "Done, changed 1 file") : String(localized: "Done, changed \(files) files")
    }
    return bucket == .doneUnread ? String(localized: "Done") : (summary.branch ?? String(localized: "Quiet"))
  }

  // MARK: - Single-Row & Batch Actions

  func stopItem(_ item: OverviewWorkItem, in app: AppModel) {
    if item.task != nil {
      pendingStopWorkflow = item
      return
    }
    Task {
      await performStop(item, in: app)
    }
  }

  func confirmStopWorkflow(_ item: OverviewWorkItem, in app: AppModel) {
    pendingStopWorkflow = nil
    Task {
      await performStop(item, in: app)
    }
  }

  // MARK: - Deferred Workflow Answers (5-Second Background-Safe Undo Window)

  func pendingWorkflowAnswerKey(hostId: String, taskId: String, roundId: String) -> String {
    "\(hostId)/\(taskId)/\(roundId)"
  }

  /// Cancels a deferred workflow answer if it is still within its 5-second Undo window.
  @discardableResult
  func undoPendingWorkflowAnswer(key: String) -> Bool {
    deferredAnswers.undo(key: key)
  }

  /// Holds a workflow review answer for 5 seconds with an Undo toast before committing to the host.
  /// Immediately flushes on backgrounding (with iOS background execution time) or host removal/disconnect,
  /// sends at most once, and reports failures unmistakably even after leaving the page or backgrounding.
  func scheduleWorkflowReview(
    host: HostModel,
    taskId: String,
    roundId: String,
    taskTitle: String,
    approve: Bool,
    note: String?,
    in app: AppModel,
    onComplete: @escaping @MainActor (TaskView) -> Void,
    onError: @escaping @MainActor (String) -> Void,
    onUndo: @escaping @MainActor () -> Void
  ) {
    toastApp = app
    let key = pendingWorkflowAnswerKey(hostId: host.id, taskId: taskId, roundId: roundId)
    let actionLabel = approve ? String(localized: "Approve") : String(localized: "Send back")
    let waitingMessage =
      approve
      ? String(localized: "Sending approval in 5s")
      : String(localized: "Sending back in 5s")

    let toast = Toast(message: waitingMessage, seconds: DeferredWorkflowAnswerCoordinator.holdSeconds) { [weak self] in
      self?.deferredAnswers.undo(key: key)
    }
    pendingToastIds[key] = toast.id
    app.toast = toast

    deferredAnswers.schedule(
      key: key,
      hostId: host.id,
      taskId: taskId,
      roundId: roundId,
      title: taskTitle,
      actionLabel: actionLabel,
      waitingMessage: waitingMessage,
      holdDuration: .seconds(DeferredWorkflowAnswerCoordinator.holdSeconds),
      send: {
        guard host.state.isConnected else {
          throw HostRequestError(code: "offline", message: String(localized: "Computer is offline"))
        }
        let updated = try await host.client.reviewRound(
          taskId: taskId, roundId: roundId, approve: approve, note: note)
        host.applyTaskSummary(updated.summary)
        onComplete(updated)
      },
      onFailure: { rawReason in
        let msg = rawReason.isEmpty ? String(localized: "Computer is offline") : rawReason
        onError(msg)
      },
      onUndo: onUndo
    )
  }

  /// Holds a workflow person-step outcome choice for 5 seconds with an Undo toast before committing.
  /// Immediately flushes on backgrounding (with iOS background execution time) or host removal/disconnect.
  func scheduleWorkflowOutcome(
    host: HostModel,
    taskId: String,
    roundId: String,
    taskTitle: String,
    outcome: String,
    note: String?,
    in app: AppModel,
    onComplete: @escaping @MainActor (TaskView) -> Void,
    onError: @escaping @MainActor (String) -> Void,
    onUndo: @escaping @MainActor () -> Void
  ) {
    toastApp = app
    let key = pendingWorkflowAnswerKey(hostId: host.id, taskId: taskId, roundId: roundId)
    let waitingMessage = String(localized: "Sending \u{201C}\(outcome)\u{201D} in 5s")

    let toast = Toast(message: waitingMessage, seconds: DeferredWorkflowAnswerCoordinator.holdSeconds) { [weak self] in
      self?.deferredAnswers.undo(key: key)
    }
    pendingToastIds[key] = toast.id
    app.toast = toast

    deferredAnswers.schedule(
      key: key,
      hostId: host.id,
      taskId: taskId,
      roundId: roundId,
      title: taskTitle,
      actionLabel: outcome,
      waitingMessage: waitingMessage,
      holdDuration: .seconds(DeferredWorkflowAnswerCoordinator.holdSeconds),
      send: {
        guard host.state.isConnected else {
          throw HostRequestError(code: "offline", message: String(localized: "Computer is offline"))
        }
        let updated = try await host.client.answerStep(
          taskId: taskId, roundId: roundId, outcome: outcome, note: note)
        host.applyTaskSummary(updated.summary)
        onComplete(updated)
      },
      onFailure: { rawReason in
        let msg = rawReason.isEmpty ? String(localized: "Computer is offline") : rawReason
        onError(msg)
      },
      onUndo: onUndo
    )
  }

  @discardableResult
  private func performStop(_ item: OverviewWorkItem, in app: AppModel) async -> String? {
    let host = item.host
    guard host.state.isConnected else {
      return host.words(for: HostRequestError(code: "offline", message: ""))
    }
    do {
      switch item.payload {
      case .workflow(let task):
        let updated = try await host.client.cancelTask(task.id)
        host.applyTaskSummary(updated.summary)
      case .session(let summary, _, _, _):
        try await host.client.cancel(summary.id)
      case .routine(let routine):
        if let run = routine.activeRun {
          try await host.client.cancelRun(run.id)
        }
      case .inboxHandOff:
        break
      }
      return nil
    } catch {
      let words = host.words(for: error)?.trimmingCharacters(in: .whitespacesAndNewlines)
      return (words?.isEmpty == false ? words : nil) ?? error.localizedDescription
    }
  }

  func archiveItem(_ item: OverviewWorkItem, in app: AppModel) {
    switch item.payload {
    case .workflow(let task):
      app.archiveTask(item.host, task)
    case .session(let summary, _, _, _):
      app.archive(item.host, summary)
    case .routine, .inboxHandOff:
      break
    }
  }

  func resumeItem(_ item: OverviewWorkItem, in app: AppModel) {
    guard case .session(let summary, _, _, _) = item.payload else { return }
    let host = item.host
    guard host.state.isConnected else {
      host.actionError = host.words(for: HostRequestError(code: "offline", message: ""))
      return
    }
    let text = String(localized: "Continue", comment: "The message Resume sends")
    let isInterrupted = summary.interrupted != nil
    Task {
      do {
        if isInterrupted {
          do {
            _ = try await host.client.resumeInterrupted(summary.id)
          } catch let error as HostRequestError where error.code == "unknown_method" || error.code == "method_not_found"
          {
            _ = try await host.client.queue(summary.id, content: [.text(text)], requestId: UUID().uuidString)
          }
        } else {
          _ = try await host.client.queue(summary.id, content: [.text(text)], requestId: UUID().uuidString)
        }
        app.toast = Toast(
          message: String(localized: "Resumed \u{201C}\(summary.shownTitle)\u{201D}"),
          action: String(localized: "OK")
        ) {}
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  func toggleUnread(_ item: OverviewWorkItem) {
    let host = item.host
    guard host.state.isConnected else { return }
    let nextUnread = !item.unread
    Task {
      do {
        switch item.payload {
        case .workflow(let task):
          let updated = try await host.client.updateTask(task.id, unread: nextUnread)
          host.applyTaskSummary(updated.summary)
        case .session(let summary, _, _, _):
          try await host.client.markUnread(summary.id, unread: nextUnread)
        case .routine, .inboxHandOff:
          break
        }
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  func renameItem(_ item: OverviewWorkItem, to newTitle: String) {
    let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    let host = item.host
    guard host.state.isConnected else { return }
    Task {
      do {
        switch item.payload {
        case .workflow(let task):
          let updated = try await host.client.updateTask(task.id, title: trimmed)
          host.applyTaskSummary(updated.summary)
        case .session(let summary, _, _, _):
          try await host.client.rename(summary.id, title: trimmed)
        case .routine, .inboxHandOff:
          break
        }
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  func deleteItem(_ item: OverviewWorkItem, in app: AppModel) {
    let host = item.host
    switch item.payload {
    case .workflow(let task):
      Task {
        do {
          try await host.client.deleteTask(task.id)
        } catch {
          host.actionError = host.words(for: error)
        }
      }
    case .session(let summary, _, _, _):
      host.delete(summary.id)
    case .routine(let routine):
      app.requests.routines.delete(host, routine)
    case .inboxHandOff:
      break
    }
  }

  func pinItem(_ item: OverviewWorkItem, in app: AppModel) {
    switch item.payload {
    case .workflow(let task):
      app.pinning = PinPickerTarget(subject: .task(item.host, task))
    case .session(let summary, _, _, _):
      app.pinning = PinPickerTarget(subject: .session(item.host, summary))
    case .routine, .inboxHandOff:
      break
    }
  }

  // MARK: - Batch Stop & Archive (Partial failure reporting)

  func requestBatchStop(selected items: [OverviewWorkItem]) {
    let stoppable = items.filter(\.canStop)
    guard !stoppable.isEmpty else { return }
    pendingBatchStop = stoppable
  }

  func executeBatchStop(_ items: [OverviewWorkItem], in app: AppModel) {
    pendingBatchStop = nil
    guard !items.isEmpty, !batchBusy else { return }
    batchBusy = true
    Task { @MainActor in
      defer { batchBusy = false }
      var succeeded = 0
      var failures: [OverviewBatchSummary.Failure] = []
      let tasks: [Task<OverviewBatchSummary.Failure?, Never>] = items.map { item in
        Task { @MainActor in
          if let err = await self.performStop(item, in: app) {
            return OverviewBatchSummary.Failure(id: item.id, title: item.title, reason: err)
          }
          return nil
        }
      }
      for task in tasks {
        if let failure = await task.value {
          failures.append(failure)
        } else {
          succeeded += 1
        }
      }
      exitEditMode()
      let summary = OverviewBatchSummary(succeeded: succeeded, failures: failures)
      if summary.isAllSucceeded {
        app.toast = Toast(
          message: succeeded == 1
            ? String(localized: "Stopped 1 item") : String(localized: "Stopped \(succeeded) items"),
          action: String(localized: "OK")
        ) {}
      } else {
        batchFailure = summary
      }
    }
  }

  func executeBatchArchive(_ items: [OverviewWorkItem], in app: AppModel) {
    let archivable = items.filter(\.canArchive)
    guard !archivable.isEmpty, !batchBusy else { return }
    batchBusy = true
    Task { @MainActor in
      defer { batchBusy = false }
      var succeeded = 0
      var failures: [OverviewBatchSummary.Failure] = []
      let tasks: [Task<OverviewBatchSummary.Failure?, Never>] = archivable.map { item in
        Task { @MainActor in
          let host = item.host
          guard host.state.isConnected else {
            return OverviewBatchSummary.Failure(
              id: item.id,
              title: item.title,
              reason: host.words(for: HostRequestError(code: "offline", message: ""))
                ?? String(localized: "Computer is offline")
            )
          }
          do {
            switch item.payload {
            case .workflow(let task):
              let updated = try await host.client.updateTask(task.id, archived: true)
              host.applyTaskSummary(updated.summary)
            case .session(let summary, _, _, _):
              try await host.client.archive(summary.id, subSessions: true)
            case .routine, .inboxHandOff:
              break
            }
            return nil
          } catch {
            let words = host.words(for: error)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return OverviewBatchSummary.Failure(
              id: item.id,
              title: item.title,
              reason: (words?.isEmpty == false ? words : nil) ?? error.localizedDescription
            )
          }
        }
      }
      for task in tasks {
        if let failure = await task.value {
          failures.append(failure)
        } else {
          succeeded += 1
        }
      }
      exitEditMode()
      let summary = OverviewBatchSummary(succeeded: succeeded, failures: failures)
      if summary.isAllSucceeded {
        app.toast = Toast(
          message: succeeded == 1
            ? String(localized: "Archived 1 item") : String(localized: "Archived \(succeeded) items"),
          action: String(localized: "OK")
        ) {}
      } else {
        batchFailure = summary
      }
    }
  }
}
