import Foundation
import KettuKit
import Observation
import SwiftUI

/// Outcome tone for completed rows on the Done tab.
enum InboxDoneOutcomeTone: Hashable, Sendable {
  case ok
  case danger
  case info
  case mute
}

/// Locally recorded completion of a blocking (`Needs you`) item answered during this app session
/// so the Done tab immediately shows answered permissions, questions, plans, and decisions alongside
/// host-persisted `agentInbox` completed items.
struct DoneBlockingRecord: Identifiable, Hashable, Sendable {
  let id: String
  let hostId: String
  let sessionId: String?
  let taskId: String?
  let botId: String?
  let agentId: String?
  let agentName: String
  let title: String
  let taskTitle: String
  let projectName: String
  let branch: String?
  let context: String?
  let tagLabel: String
  let tagTone: AgentInboxTone
  let outcomeLabel: String
  let outcomeTone: InboxDoneOutcomeTone
  let answeredAt: Double
}

/// Unified entry displayed on the Done tab: either a host-persisted `AgentInboxItem` (`status == .done`)
/// or a locally answered blocking request (`DoneBlockingRecord`).
enum InboxDoneEntry: Identifiable, Hashable {
  case message(ScopedAgentInboxItem)
  case blocking(DoneBlockingRecord)

  var id: String {
    switch self {
    case .message(let scoped): "msg:\(scoped.id)"
    case .blocking(let record): "blk:\(record.id)"
    }
  }

  var hostId: String {
    switch self {
    case .message(let scoped): scoped.hostId
    case .blocking(let record): record.hostId
    }
  }

  var doneAt: Double {
    switch self {
    case .message(let scoped): scoped.item.doneAt
    case .blocking(let record): record.answeredAt
    }
  }
}

/// One reply sent by the user from the Inbox detail page, shown under the message until a newer
/// message arrives from that sender.
struct InboxSentReply: Equatable, Hashable, Identifiable, Sendable {
  let id: UUID
  let text: String
  let at: Double
  let restored: Bool

  init(id: UUID, text: String, at: Double, restored: Bool = false) {
    self.id = id
    self.text = text
    self.at = at
    self.restored = restored
  }
}

/// Multi-host reactive store for non-blocking `agentInbox` messages, sender grouping, mute/remove
/// actions, and local reply state.
@Observable
@MainActor
final class AgentInboxStore {
  private(set) var state = AgentInboxReducerState()
  /// Blocking items answered during this app session, retained for legacy compatibility.
  private(set) var doneBlocking: [DoneBlockingRecord] = []
  /// Per-message or per-sender inline error when an RPC fails.
  private(set) var errors: [String: String] = [:]
  /// Replies sent from the Inbox page keyed by `ScopedInboxSender.id`, kept until a newer message arrives.
  private(set) var sentReplies: [String: [InboxSentReply]] = [:]

  /// Owning app model used to resolve archived sessions and workflow tasks for Inbox visibility.
  @ObservationIgnored weak var app: AppModel?

  /// Hosts currently syncing `agentInbox.list`, avoiding redundant duplicate calls.
  @ObservationIgnored private var loadingHosts: Set<String> = []

  private func isSessionArchived(hostId: String, sessionId: String) -> Bool {
    app?.host(hostId)?.isArchived(sessionId) ?? false
  }

  private func isTaskArchived(hostId: String, taskId: String) -> Bool {
    app?.host(hostId)?.tasks[taskId]?.archivedAt != nil
  }

  private func taskIdForSession(hostId: String, sessionId: String) -> String? {
    app?.host(hostId)?.summary(sessionId)?.task?.taskId
  }

  // MARK: - Queries

  func openMessages(nowMs: Double = Date.now.timeIntervalSince1970 * 1000) -> [ScopedAgentInboxItem] {
    state.openItems(nowMs: nowMs)
  }

  var unreadOpenMessagesCount: Int {
    state.unreadOpenCount
  }

  /// All visible Inbox rows, one per sender across all computers, newest first.
  func senderThreads() -> [InboxSenderThread] {
    state.senderThreads(
      isSessionArchived: isSessionArchived,
      isTaskArchived: isTaskArchived,
      taskIdForSession: taskIdForSession
    )
  }

  func senderThread(hostId: String, sender: AgentInboxSender) -> InboxSenderThread? {
    state.senderThread(
      hostId: hostId,
      sender: sender,
      isSessionArchived: isSessionArchived,
      isTaskArchived: isTaskArchived,
      taskIdForSession: taskIdForSession
    )
  }

  /// Resolves an Inbox sender thread by session id (preferring an auto-archive summary when present),
  /// used as a fallback when opening a notification before `inboxItemId` has arrived.
  func senderThread(hostId: String, sessionId: String) -> InboxSenderThread? {
    if let direct = senderThread(hostId: hostId, sender: AgentInboxSender(kind: .session, id: sessionId)) {
      return direct
    }
    let matching = state.items.values
      .filter { $0.hostId == hostId && $0.item.sessionId == sessionId }
      .sorted { a, b in
        let aAuto = a.item.autoArchiveSummary == true
        let bAuto = b.item.autoArchiveSummary == true
        if aAuto != bAuto { return aAuto }
        return a.item.createdAt > b.item.createdAt
      }
    guard let first = matching.first else { return nil }
    return senderThread(hostId: hostId, sender: first.item.resolvedSender)
  }

  /// True when the user's recent reply on this thread restored an archived session.
  func restoredSession(for thread: InboxSenderThread) -> Bool {
    (sentReplies[thread.id] ?? []).contains { $0.at >= thread.latest.createdAt && $0.restored }
  }

  /// When the newest reply on this thread left this device, in ms of its clock; nil without one.
  func lastReplySentAt(for thread: InboxSenderThread) -> Double? {
    (sentReplies[thread.id] ?? []).map(\.at).filter { $0 >= thread.latest.createdAt }.max()
  }

  /// Inbox tab dot: orange when an unmuted hand-off waits, blue when unread, else none.
  var tabDot: InboxTabDot {
    state.tabDot(
      isSessionArchived: isSessionArchived,
      isTaskArchived: isTaskArchived,
      taskIdForSession: taskIdForSession
    )
  }

  /// Replies sent by the user after the thread's latest message was created (combines persisted
  /// `done.answer` reply text or chosen option title with any in-session follow-up replies).
  func replies(for thread: InboxSenderThread) -> [String] {
    var out: [String] = []
    if case .reply(let optionId, let text)? = thread.latest.done?.answer {
      let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if !trimmed.isEmpty {
        out.append(trimmed)
      } else if let optionId, !optionId.isEmpty {
        let title = thread.latest.options?.first(where: { $0.id == optionId })?.title
          .trimmingCharacters(in: .whitespacesAndNewlines)
        out.append((title?.isEmpty == false ? title! : nil) ?? optionId)
      }
    }
    let local = (sentReplies[thread.id] ?? [])
      .filter { $0.at >= thread.latest.createdAt }
      .map(\.text)
    for text in local where out.last != text {
      out.append(text)
    }
    return out
  }

  func item(hostId: String, itemId: String) -> ScopedAgentInboxItem? {
    state.items["\(hostId)/\(itemId)"]
  }

  func doneBlockingRecord(id: String) -> DoneBlockingRecord? {
    doneBlocking.first { $0.id == id }
  }

  /// All Done entries (both `agentInbox` done messages and locally answered blocking items),
  /// sorted newest first and bucketed into calendar days (`Today`, `Yesterday`, earlier days).
  func doneDaySections(now: Date = .now, calendar: Calendar = .current) -> [InboxDoneDaySection<InboxDoneEntry>] {
    let entries: [InboxDoneEntry] =
      state.doneItems().map(InboxDoneEntry.message) + doneBlocking.map(InboxDoneEntry.blocking)
    return InboxOrdering.groupDoneByDay(
      entries,
      doneAt: \.doneAt,
      id: \.id,
      now: now,
      calendar: calendar
    )
  }

  func error(for scopedId: String) -> String? {
    errors[scopedId]
  }

  /// Drops a message's error once it no longer holds, as when its computer is back.
  func forgetError(for scopedId: String) {
    errors[scopedId] = nil
  }

  // MARK: - Sync & Live Events

  func applyList(hostId: String, items: [AgentInboxItem], muted: [AgentInboxSender]? = nil) {
    state.applyList(hostId: hostId, items: items, muted: muted)
  }

  func applyEvent(hostId: String, event: AgentInboxChangedEvent) {
    state.applyEvent(hostId: hostId, event: event)
    if let item = event.item, !item.unread {
      Task { await NotificationsModel.shared.clearMessageNotifications(hostId: hostId, sessionId: item.sessionId) }
    } else if event.allRead == true {
      Task { await NotificationsModel.shared.clearMessageNotifications(hostId: hostId, sessionId: nil) }
    }
  }

  func removeHost(_ hostId: String) {
    state.removeHost(hostId)
    doneBlocking.removeAll { $0.hostId == hostId }
    errors = errors.filter { !$0.key.hasPrefix("\(hostId)/") }
    sentReplies = sentReplies.filter { !$0.key.hasPrefix("\(hostId)/") }
  }

  /// Refreshes `agentInbox.list` across all connected hosts concurrently (with `finished: true`).
  /// Older hosts that do not support `agentInbox.list` degrade silently to empty lists.
  func refresh(hosts: [HostModel]) async {
    let connected = hosts.filter { $0.state.isConnected && !loadingHosts.contains($0.id) }
    guard !connected.isEmpty else { return }
    for host in connected { loadingHosts.insert(host.id) }
    defer {
      for host in connected { loadingHosts.remove(host.id) }
    }
    await withTaskGroup(of: (String, AgentInboxListResponse?).self) { group in
      for host in connected {
        let hostId = host.id
        let client = host.client
        group.addTask {
          let response = try? await client.agentInboxListResponse(status: .all, finished: true)
          return (hostId, response)
        }
      }
      for await (hostId, response) in group {
        if let response {
          state.applyList(hostId: hostId, items: response.items, muted: response.muted)
        }
      }
    }
  }

  // MARK: - Blocking Item Local Helpers

  func recordDoneBlocking(_ record: DoneBlockingRecord) {
    doneBlocking.removeAll { $0.id == record.id }
    doneBlocking.insert(record, at: 0)
    if doneBlocking.count > 200 {
      doneBlocking = Array(doneBlocking.prefix(200))
    }
  }

  // MARK: - Read State Actions (with rollback on offline/failure)

  func markRead(host: HostModel, item: AgentInboxItem, unread: Bool = false) {
    guard item.unread != unread else { return }
    let key = "\(host.id)/\(item.id)"
    errors[key] = nil
    let previous = item
    var optimistic = item
    optimistic.unread = unread
    state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: optimistic))
    guard host.state.isConnected else {
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: previous))
      errors[key] = host.words(for: HostRequestError(code: "offline", message: ""))
      return
    }
    Task { @MainActor in
      do {
        let updated = try await host.client.agentInboxMarkRead(id: item.id, unread: unread)
        state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: updated))
        if !unread {
          await NotificationsModel.shared.clearMessageNotifications(hostId: host.id, sessionId: item.sessionId)
        }
      } catch let err as HostRequestError where err.isUnsupportedMethod || err.code == "not_found" {
      } catch {
        state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: previous))
        errors[key] = host.words(for: error)
      }
    }
  }

  /// Marks every visible unread message of a sender as read, or marks its newest visible message unread.
  func markSenderRead(host: HostModel, sender: AgentInboxSender, unread: Bool = false) {
    guard let thread = senderThread(hostId: host.id, sender: sender) else { return }
    if unread {
      markRead(host: host, item: thread.latest, unread: true)
      return
    }
    for item in thread.allItems where item.unread {
      markRead(host: host, item: item, unread: false)
    }
  }

  func markAllRead(hosts: [HostModel]) {
    let unreadSnapshots = Dictionary(grouping: state.unreadItems(), by: \.hostId)
    let affected = state.markAllRead()
    guard !affected.isEmpty else { return }
    let hostsById = Dictionary(hosts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    Task { @MainActor in
      var toCall: [(hostId: String, host: HostModel, client: HostClient)] = []
      for hostId in affected {
        let snapshot = unreadSnapshots[hostId] ?? []
        guard let host = hostsById[hostId], host.state.isConnected else {
          for scoped in snapshot {
            state.applyEvent(hostId: hostId, event: AgentInboxChangedEvent(item: scoped.item))
          }
          if let host = hostsById[hostId] {
            errors[hostId] = host.words(for: HostRequestError(code: "offline", message: ""))
          }
          continue
        }
        errors[hostId] = nil
        toCall.append((hostId, host, host.client))
      }
      await withTaskGroup(of: (String, (any Error)?).self) { group in
        for entry in toCall {
          let hostId = entry.hostId
          let client = entry.client
          group.addTask {
            do {
              _ = try await client.agentInboxMarkAllRead()
              return (hostId, nil)
            } catch let err as HostRequestError where err.isUnsupportedMethod {
              return (hostId, nil)
            } catch {
              return (hostId, error)
            }
          }
        }
        for await (hostId, error) in group {
          if let error, let host = hostsById[hostId] {
            for scoped in unreadSnapshots[hostId] ?? [] {
              state.applyEvent(hostId: hostId, event: AgentInboxChangedEvent(item: scoped.item))
            }
            errors[hostId] = host.words(for: error)
          } else {
            await NotificationsModel.shared.clearMessageNotifications(hostId: hostId, sessionId: nil)
          }
        }
      }
    }
  }

  // MARK: - Sender Actions (Mute / Remove / Restore)

  @discardableResult
  func setMuted(host: HostModel, sender: AgentInboxSender, muted: Bool) async -> Bool {
    let key = ScopedInboxSender(hostId: host.id, sender: sender).id
    errors[key] = nil
    let previous = state.isMuted(hostId: host.id, sender: sender)
    guard previous != muted else { return true }
    state.setMuted(hostId: host.id, sender: sender, muted: muted)
    guard host.state.isConnected else {
      state.setMuted(hostId: host.id, sender: sender, muted: previous)
      errors[key] = host.words(for: HostRequestError(code: "offline", message: ""))
      return false
    }
    do {
      let updated = try await host.client.agentInboxMute(sender: sender, muted: muted)
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(muted: updated))
      return true
    } catch {
      state.setMuted(hostId: host.id, sender: sender, muted: previous)
      errors[key] = host.words(for: error)
      return false
    }
  }

  /// Removes a sender from Inbox on the host, returning the removed items snapshot for Undo.
  func removeSender(host: HostModel, sender: AgentInboxSender) async -> [AgentInboxItem]? {
    let key = ScopedInboxSender(hostId: host.id, sender: sender).id
    errors[key] = nil
    let snapshot = state.removeSender(hostId: host.id, sender: sender)
    guard host.state.isConnected else {
      state.restoreItems(hostId: host.id, items: snapshot)
      errors[key] = host.words(for: HostRequestError(code: "offline", message: ""))
      return nil
    }
    do {
      _ = try await host.client.agentInboxRemoveSender(sender)
      return snapshot
    } catch {
      state.restoreItems(hostId: host.id, items: snapshot)
      errors[key] = host.words(for: error)
      return nil
    }
  }

  /// Restores a recently removed sender's messages (Undo action).
  @discardableResult
  func restoreSender(host: HostModel, sender: AgentInboxSender, fallbackItems: [AgentInboxItem]) async -> Bool {
    let key = ScopedInboxSender(hostId: host.id, sender: sender).id
    errors[key] = nil
    state.restoreItems(hostId: host.id, items: fallbackItems)
    guard host.state.isConnected else {
      state.removeSender(hostId: host.id, sender: sender)
      errors[key] = host.words(for: HostRequestError(code: "offline", message: ""))
      return false
    }
    do {
      let restored = try await host.client.agentInboxRestoreSender(sender)
      state.restoreItems(hostId: host.id, items: restored.isEmpty ? fallbackItems : restored)
      return true
    } catch {
      state.removeSender(hostId: host.id, sender: sender)
      errors[key] = host.words(for: error)
      return false
    }
  }

  // MARK: - Reply & Message Actions

  /// Sends a reply from the Inbox message page into the session. Uses `agentInbox.answer` for open
  /// items (allowing an option-only submission with empty text when `optionId` matches one of the
  /// open item's options) and falls back to `sessions.queue` when the newest item was already done.
  /// Automatically restores archived sessions (including auto-archived summaries) before sending.
  @discardableResult
  func sendReply(
    host: HostModel,
    thread: InboxSenderThread,
    text: String,
    optionId: String? = nil
  ) async -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let selectedOption: AgentInboxOption? = {
      guard thread.latest.status == .open,
        let optionId, !optionId.isEmpty,
        let options = thread.latest.options
      else { return nil }
      return options.first { $0.id == optionId }
    }()
    guard !trimmed.isEmpty || selectedOption != nil else { return false }
    let key = "\(host.id)/\(thread.latest.id)"
    errors[key] = nil
    let optionLabel = selectedOption?.title.trimmingCharacters(in: .whitespacesAndNewlines)
    let displayText =
      trimmed.isEmpty
      ? ((optionLabel?.isEmpty == false ? optionLabel! : nil) ?? selectedOption?.id ?? "")
      : trimmed
    let sessionId = thread.latest.sessionId
    let summary = host.summary(sessionId)
    let isArchived =
      InboxArchiveState.isSessionArchived(summary: summary, item: thread.latest)
      || isSessionArchived(hostId: host.id, sessionId: sessionId)
    let entry: InboxSentReply? =
      displayText.isEmpty
      ? nil
      : InboxSentReply(id: UUID(), text: displayText, at: Date.now.timeIntervalSince1970 * 1000, restored: isArchived)
    if let entry {
      sentReplies[thread.id, default: []].append(entry)
    }

    guard host.state.isConnected else {
      if let entry {
        sentReplies[thread.id]?.removeAll { $0.id == entry.id }
      }
      errors[key] =
        host.words(for: HostRequestError(code: "offline", message: ""))
        ?? String(localized: "Computer is offline")
      return false
    }

    if thread.latest.status == .open {
      let ok = await answerWithArchiveFallback(
        host: host,
        item: thread.latest,
        answer: .reply(option: selectedOption?.id, text: trimmed.isEmpty ? nil : trimmed),
        label: nil,
        unarchiveOnLegacyError: isArchived
      )
      if !ok, let entry {
        sentReplies[thread.id]?.removeAll { $0.id == entry.id }
      }
      return ok
    }
    let requestId = UUID().uuidString
    do {
      let client = host.client
      _ = try await client.restoringArchived(sessionId, unarchive: isArchived) { unarchive in
        try await client.queue(
          sessionId, content: [.text(trimmed)], requestId: requestId, unarchive: unarchive)
      }
      return true
    } catch {
      if let entry {
        sentReplies[thread.id]?.removeAll { $0.id == entry.id }
      }
      errors[key] = host.words(for: error) ?? error.localizedDescription
      return false
    }
  }

  /// Submits an answer to an open Inbox item. On hosts supporting atomic unarchive-on-answer,
  /// sends `agentInbox.answer` directly; falls back to `sessions.unarchive` + retry only when an
  /// older host rejects answering an archived session.
  @discardableResult
  private func answerWithArchiveFallback(
    host: HostModel,
    item: AgentInboxItem,
    answer: AgentInboxAnswer,
    label: String?,
    unarchiveOnLegacyError: Bool
  ) async -> Bool {
    let key = "\(host.id)/\(item.id)"
    errors[key] = nil
    let previous = item
    var optimistic = item
    optimistic.status = .done
    optimistic.unread = false
    optimistic.laterAt = nil
    if unarchiveOnLegacyError {
      optimistic.sessionArchived = false
    }
    optimistic.done = AgentInboxDone(
      answer: answer,
      at: Date.now.timeIntervalSince1970 * 1000,
      label: label
    )
    state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: optimistic))
    do {
      // `agentInbox.answer` restores the session itself, so the flag only allows the older host's way.
      let client = host.client
      let itemId = item.id
      let updated = try await client.restoringArchived(
        item.sessionId, unarchive: unarchiveOnLegacyError
      ) { _ in
        try await client.agentInboxAnswer(id: itemId, answer: answer, label: label)
      }
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: updated))
      await NotificationsModel.shared.clearMessageNotifications(hostId: host.id, sessionId: item.sessionId)
      return true
    } catch let err as HostRequestError where err.answeredAlready || err.code == "not_found" {
      return true
    } catch {
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: previous))
      errors[key] = host.words(for: error) ?? error.localizedDescription
      return false
    }
  }

  /// Submits an answer immediately (no 1.2s undo hold on mobile). Returns true on success.
  @discardableResult
  func answer(
    host: HostModel,
    item: AgentInboxItem,
    answer: AgentInboxAnswer,
    label: String? = nil
  ) async -> Bool {
    let key = "\(host.id)/\(item.id)"
    errors[key] = nil
    let previous = item
    var optimistic = item
    optimistic.status = .done
    optimistic.unread = false
    optimistic.laterAt = nil
    optimistic.done = AgentInboxDone(
      answer: answer,
      at: Date.now.timeIntervalSince1970 * 1000,
      label: label
    )
    state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: optimistic))
    do {
      let updated = try await host.client.agentInboxAnswer(id: item.id, answer: answer, label: label)
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: updated))
      await NotificationsModel.shared.clearMessageNotifications(hostId: host.id, sessionId: item.sessionId)
      return true
    } catch let err as HostRequestError where err.answeredAlready || err.code == "not_found" {
      return true
    } catch {
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: previous))
      errors[key] = host.words(for: error)
      return false
    }
  }

  /// Archives an open message immediately without notifying the session.
  @discardableResult
  func archive(host: HostModel, item: AgentInboxItem) async -> Bool {
    let key = "\(host.id)/\(item.id)"
    errors[key] = nil
    let previous = item
    var optimistic = item
    optimistic.status = .done
    optimistic.unread = false
    optimistic.laterAt = nil
    optimistic.done = AgentInboxDone(
      answer: .archive,
      at: Date.now.timeIntervalSince1970 * 1000,
      label: "Archived",
      outcome: ["Archived"]
    )
    state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: optimistic))
    do {
      let updated = try await host.client.agentInboxArchive(id: item.id)
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: updated))
      return true
    } catch let err as HostRequestError where err.answeredAlready || err.code == "not_found" {
      return true
    } catch {
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: previous))
      errors[key] = host.words(for: error)
      return false
    }
  }

  /// Defers an open message to the end of the Messages list via `agentInbox.later`.
  @discardableResult
  func later(host: HostModel, item: AgentInboxItem) async -> Bool {
    let key = "\(host.id)/\(item.id)"
    errors[key] = nil
    let previous = item
    var optimistic = item
    optimistic.unread = false
    optimistic.laterAt = Date.now.timeIntervalSince1970 * 1000 + 60 * 60_000
    state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: optimistic))
    do {
      let updated = try await host.client.agentInboxLater(id: item.id)
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: updated))
      return true
    } catch let err as HostRequestError where err.code == "not_found" {
      return true
    } catch {
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: previous))
      errors[key] = host.words(for: error)
      return false
    }
  }

  /// Reopens a completed message back to the Open Messages list via `agentInbox.reopen`.
  @discardableResult
  func reopen(host: HostModel, item: AgentInboxItem) async -> Bool {
    let key = "\(host.id)/\(item.id)"
    errors[key] = nil
    let previous = item
    var optimistic = item
    optimistic.status = .open
    optimistic.done = nil
    optimistic.laterAt = nil
    state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: optimistic))
    do {
      let updated = try await host.client.agentInboxReopen(id: item.id)
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: updated))
      return true
    } catch {
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: previous))
      errors[key] = host.words(for: error)
      return false
    }
  }

  #if DEBUG
    func seedDoneBlockingForGallery(_ records: [DoneBlockingRecord]) {
      doneBlocking = records
    }

    func seedSentReplyForGallery(
      hostId: String, sender: AgentInboxSender, text: String, at: Double, restored: Bool = false
    ) {
      let key = ScopedInboxSender(hostId: hostId, sender: sender).id
      sentReplies[key] = [InboxSentReply(id: UUID(), text: text, at: at, restored: restored)]
    }
  #endif
}
