import Foundation

/// Coarse failure reason bucket used to summarize not-done jobs in the bottom dock bar.
public enum BotNotDoneCategory: String, Hashable, Sendable, CaseIterable {
  case usageLimit
  case worktree
  case auth
  case api
  case timeout
  case expired
  case failed
}

/// Aggregated count for one not-done failure reason bucket.
public struct BotNotDoneBucket: Equatable, Hashable, Sendable {
  public var category: BotNotDoneCategory
  public var count: Int

  public init(category: BotNotDoneCategory, count: Int) {
    self.category = category
    self.count = count
  }
}

/// Live sections computed for the Bot Tasks view, aligned with desktop `botTaskLists`.
public struct BotTaskSections: Equatable, Sendable {
  public var needsYou: [BotRequest]
  public var running: [BotRequest]
  public var queued: [BotRequest]
  public var waitingHost: [BotRequest]
  public var notDone: [BotRequest]
  public var todayDone: [BotRequest]
  /// Count of requests that ended in the last 7 days (including archived ones).
  public var weekCount: Int

  public init(
    needsYou: [BotRequest] = [],
    running: [BotRequest] = [],
    queued: [BotRequest] = [],
    waitingHost: [BotRequest] = [],
    notDone: [BotRequest] = [],
    todayDone: [BotRequest] = [],
    weekCount: Int = 0
  ) {
    self.needsYou = needsYou
    self.running = running
    self.queued = queued
    self.waitingHost = waitingHost
    self.notDone = notDone
    self.todayDone = todayDone
    self.weekCount = weekCount
  }

  /// Groups requests into live Tasks view sections after collapsing earlier retry attempts.
  public static func build(
    from requests: [BotRequest],
    now: Date = Date(),
    calendar: Calendar = .current
  ) -> BotTaskSections {
    let rows = BotRequest.groupedAttempts(requests).rows
    let startOfTodayMs = calendar.startOfDay(for: now).timeIntervalSince1970 * 1000
    let weekStartMs = now.timeIntervalSince1970 * 1000 - 7 * 24 * 60 * 60 * 1000

    var sections = BotTaskSections()
    for req in rows {
      if req.isEndedForRecord && req.endTimestampMs >= weekStartMs {
        sections.weekCount += 1
      }
      guard req.archivedAt == nil else { continue }

      if req.status == .delivered && req.awaitsDeliveryAction {
        sections.needsYou.append(req)
        continue
      }

      switch req.status {
      case .waitingUser:
        sections.needsYou.append(req)
      case .running:
        sections.running.append(req)
      case .queued, .received:
        sections.queued.append(req)
      case .waitingHost:
        sections.waitingHost.append(req)
      case .approvalTimeout:
        sections.notDone.append(req)
      case .failed, .expired:
        if req.endTimestampMs >= startOfTodayMs {
          sections.notDone.append(req)
        }
      case .delivered:
        if req.endTimestampMs >= startOfTodayMs {
          sections.todayDone.append(req)
        }
      case .cancelled, .other:
        break
      }
    }

    sections.needsYou.sort { $0.createdAt < $1.createdAt }
    sections.running.sort { ($0.startedAt ?? $0.createdAt) > ($1.startedAt ?? $1.createdAt) }
    sections.queued.sort { $0.queueOrderKey < $1.queueOrderKey }
    sections.waitingHost.sort { $0.createdAt < $1.createdAt }
    sections.notDone.sort { ($0.releasedAt ?? $0.endTimestampMs) > ($1.releasedAt ?? $1.endTimestampMs) }
    sections.todayDone.sort { $0.endTimestampMs > $1.endTimestampMs }
    return sections
  }
}

/// One grouped day section for the Last 7 days screen.
public struct BotDoneDaySection: Equatable, Sendable, Identifiable {
  public var id: Double { dayStartMs }
  public var dayStartMs: Double
  public var requests: [BotRequest]

  public init(dayStartMs: Double, requests: [BotRequest]) {
    self.dayStartMs = dayStartMs
    self.requests = requests
  }
}

/// One grouped chat section for the Last 7 days screen.
public struct BotDoneChatSection: Equatable, Sendable, Identifiable {
  public var id: String
  public var title: String
  public var requests: [BotRequest]

  public init(id: String, title: String, requests: [BotRequest]) {
    self.id = id
    self.title = title
    self.requests = requests
  }
}

private enum BotNotDonePatterns {
  // swiftlint:disable force_try
  static let usageLimit = try! NSRegularExpression(
    pattern:
      "usage limit|rate limit|quota|too many requests|\\b429\\b|billing|credit balance|limit has been reached|hit your .*limit",
    options: [.caseInsensitive]
  )
  static let worktree = try! NSRegularExpression(
    pattern: "git worktree|worktree|branch .* already|already checked out|preparing worktree",
    options: [.caseInsensitive]
  )
  static let auth = try! NSRegularExpression(
    pattern:
      "unauthorized|invalid api key|authentication|not logged in|sign in|login required|\\b401\\b|\\b403\\b|permission denied",
    options: [.caseInsensitive]
  )
  static let api = try! NSRegularExpression(
    pattern:
      "badrequesterror|openaiexception|anthropicerror|apierror|econnrefused|etimedout|enotfound|network error|fetch failed|status code 5\\d\\d|\\b50[0234]\\b|bad request|invalid_request_error",
    options: [.caseInsensitive]
  )
  static let timeout = try! NSRegularExpression(
    pattern: "timed?\\s*out|timeout|deadline exceeded",
    options: [.caseInsensitive]
  )
  // swiftlint:enable force_try

  static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return regex.firstMatch(in: text, options: [], range: range) != nil
  }
}

extension BotRequest {
  /// Effective completion timestamp in milliseconds.
  public var endTimestampMs: Double {
    endedAt ?? updatedAt
  }

  /// True when this request counts as ended for the 7-day tasks list and entry badge count.
  public var isEndedForRecord: Bool {
    status.isTerminal || status == .approvalTimeout
  }

  /// Collapses retry attempts first, then returns work record rows sorted newest-first.
  /// When `withinLast7Days` is true, keeps only tasks whose latest attempt ended within the last
  /// 7 days relative to `now`, keeping the list and `BotTaskSections.weekCount` strictly aligned.
  public static func workRecordRows(
    from requests: [BotRequest],
    withinLast7Days: Bool,
    now: Date = Date()
  ) -> [BotRequest] {
    let weekStartMs = now.timeIntervalSince1970 * 1000 - 7 * 24 * 60 * 60 * 1000
    let latest = BotRequest.groupedAttempts(requests).rows
    let filtered =
      withinLast7Days
      ? latest.filter { $0.isEndedForRecord && $0.endTimestampMs >= weekStartMs }
      : latest
    return filtered.sorted { $0.endTimestampMs > $1.endTimestampMs }
  }

  /// True when a delivered change still waits for the user to pick an action or finish steps.
  public var awaitsDeliveryAction: Bool {
    delivery?.waits == true
  }

  /// Whether this request can be dismissed from the live Tasks list without affecting active or
  /// awaiting-delivery jobs.
  public var canArchive: Bool {
    guard archivedAt == nil else { return false }
    if status == .delivered && awaitsDeliveryAction { return false }
    return status.isTerminal || status == .approvalTimeout
  }

  /// Collapses a raw error string into a single compact line suitable for list rows.
  public var oneLineError: String? {
    guard let raw = error else { return nil }
    let flat =
      raw
      .components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
    return flat.isEmpty ? nil : flat
  }

  /// Classifies a not-done request into a short failure reason bucket for dock summaries.
  public var notDoneCategory: BotNotDoneCategory {
    if status == .approvalTimeout { return .timeout }
    if status == .expired { return .expired }
    if let text = oneLineError {
      if BotNotDonePatterns.matches(BotNotDonePatterns.usageLimit, in: text) { return .usageLimit }
      if BotNotDonePatterns.matches(BotNotDonePatterns.worktree, in: text) { return .worktree }
      if BotNotDonePatterns.matches(BotNotDonePatterns.auth, in: text) { return .auth }
      if BotNotDonePatterns.matches(BotNotDonePatterns.api, in: text) { return .api }
      if BotNotDonePatterns.matches(BotNotDonePatterns.timeout, in: text) { return .timeout }
    }
    return .failed
  }

  /// Counts not-done requests per category, ordered by count descending (ties preserve first seen).
  public static func notDoneBuckets(
    _ requests: [BotRequest],
    maxBuckets: Int = 3
  ) -> [BotNotDoneBucket] {
    var order: [BotNotDoneCategory] = []
    var counts: [BotNotDoneCategory: Int] = [:]
    for req in requests {
      let category = req.notDoneCategory
      if counts[category] == nil {
        order.append(category)
      }
      counts[category, default: 0] += 1
    }
    let ranked =
      order
      .map { BotNotDoneBucket(category: $0, count: counts[$0] ?? 0) }
      .sorted { lhs, rhs in
        if lhs.count != rhs.count { return lhs.count > rhs.count }
        return (order.firstIndex(of: lhs.category) ?? 0) < (order.firstIndex(of: rhs.category) ?? 0)
      }
    return Array(ranked.prefix(max(0, maxBuckets)))
  }

  /// Groups requests into descending day sections using their effective completion timestamp.
  public static func groupDoneByDay(
    _ requests: [BotRequest],
    calendar: Calendar = .current
  ) -> [BotDoneDaySection] {
    var byDay: [Double: [BotRequest]] = [:]
    for req in requests {
      let date = Date(timeIntervalSince1970: req.endTimestampMs / 1000)
      let dayStartMs = calendar.startOfDay(for: date).timeIntervalSince1970 * 1000
      byDay[dayStartMs, default: []].append(req)
    }
    return byDay.keys
      .sorted(by: >)
      .map { day in
        BotDoneDaySection(
          dayStartMs: day,
          requests: (byDay[day] ?? []).sorted { $0.endTimestampMs > $1.endTimestampMs }
        )
      }
  }

  /// Groups requests by originating chat, ordered by each chat's most recent completion timestamp.
  public static func groupDoneByChat(
    _ requests: [BotRequest],
    resolveChat: (BotRequest) -> (id: String, title: String)
  ) -> [BotDoneChatSection] {
    var byId: [String: (title: String, requests: [BotRequest])] = [:]
    for req in requests {
      let info = resolveChat(req)
      if var existing = byId[info.id] {
        existing.requests.append(req)
        byId[info.id] = existing
      } else {
        byId[info.id] = (info.title, [req])
      }
    }
    return byId.map { id, entry in
      BotDoneChatSection(
        id: id,
        title: entry.title,
        requests: entry.requests.sorted { $0.endTimestampMs > $1.endTimestampMs }
      )
    }
    .sorted { lhs, rhs in
      let lTop = lhs.requests.first?.endTimestampMs ?? 0
      let rTop = rhs.requests.first?.endTimestampMs ?? 0
      if lTop != rTop { return lTop > rTop }
      return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }
  }
}

extension BotChat {
  /// Effective latest activity timestamp in epoch ms, merging `BotChat.updatedAt` with the
  /// corresponding session summary's latest turn and update timestamps so iOS ordering matches desktop.
  public func activityTimestamp(summary: SessionSummary?) -> Double {
    max(updatedAt, max(summary?.lastTurn?.endedAt ?? 0, summary?.updatedAt ?? 0))
  }

  /// Sorts Bot chats by merged activity timestamp descending (newest activity first).
  public static func sortedByActivity(
    _ chats: [BotChat],
    summaryFor: (String) -> SessionSummary?
  ) -> [BotChat] {
    chats.sorted { lhs, rhs in
      let lAt = lhs.activityTimestamp(summary: lhs.sessionId.flatMap(summaryFor))
      let rAt = rhs.activityTimestamp(summary: rhs.sessionId.flatMap(summaryFor))
      if lAt != rAt { return lAt > rAt }
      return lhs.updatedAt > rhs.updatedAt
    }
  }
}

/// One granted project offered in a Bot webhook or channel picker, keeping both the protocol
/// `BotChannelProject` (with `hostId`) and its computer display name so same-path projects on
/// different computers remain distinct and clearly labeled.
public struct BotGrantedProjectChoice: Equatable, Hashable, Sendable, Identifiable {
  public var project: BotChannelProject
  public var hostName: String?

  /// Unique identity combining target computer (`hostId`, or `__self__` for home host) and path.
  public var id: String {
    "\(project.hostId ?? "__self__"):\(project.path)"
  }

  public init(project: BotChannelProject, hostName: String? = nil) {
    self.project = project
    self.hostName = hostName
  }

  /// Builds picker choices from effective Bot grants, deduplicating identical `(hostId, path)`
  /// pairs while preserving same-path projects on different computers.
  public static func choices(
    from grants: [BotGrant],
    homeHostName: String,
    resolveHostName: (String) -> String? = { _ in nil }
  ) -> [BotGrantedProjectChoice] {
    var seen: Set<String> = []
    var result: [BotGrantedProjectChoice] = []
    for grant in grants {
      guard case .project(let hostId, let grantHostName, let path, let name, _) = grant else { continue }
      let lastComponent = (path as NSString).lastPathComponent
      let projectName = (name?.isEmpty == false ? name! : nil) ?? (lastComponent.isEmpty ? path : lastComponent)
      let project = BotChannelProject(hostId: hostId, path: path, name: projectName)
      let resolvedHostName: String? =
        if let grantHostName, !grantHostName.isEmpty {
          grantHostName
        } else if let hostId, !hostId.isEmpty {
          resolveHostName(hostId) ?? hostId
        } else {
          homeHostName.isEmpty ? nil : homeHostName
        }
      let choice = BotGrantedProjectChoice(project: project, hostName: resolvedHostName)
      if seen.insert(choice.id).inserted {
        result.append(choice)
      }
    }
    return result
  }

  /// True when two `BotChannelProject` values target the same `(hostId, path)`, normalizing
  /// `homeHostId` and `nil` to the Bot's home computer.
  public static func matches(
    _ lhs: BotChannelProject?,
    _ rhs: BotChannelProject?,
    homeHostId: String? = nil
  ) -> Bool {
    guard let lhs, let rhs else { return lhs == nil && rhs == nil }
    guard lhs.path == rhs.path else { return false }
    let leftHost = lhs.hostId == homeHostId ? nil : lhs.hostId
    let rightHost = rhs.hostId == homeHostId ? nil : rhs.hostId
    return leftHost == rightHost
  }

  /// Resolves a selected `BotChannelProject` against the offered choices by `(hostId, path)`.
  /// Preserves `selection` if its grant is no longer present rather than rebinding to another host.
  public static func resolve(
    selection: BotChannelProject?,
    in choices: [BotGrantedProjectChoice],
    homeHostId: String? = nil
  ) -> BotChannelProject? {
    guard let selection else { return nil }
    if let match = choices.first(where: { matches($0.project, selection, homeHostId: homeHostId) }) {
      return match.project
    }
    return selection
  }

  /// Project names that appear more than once across `choices` and need computer disambiguation.
  public static func duplicateNames(in choices: [BotGrantedProjectChoice]) -> Set<String> {
    var counts: [String: Int] = [:]
    for choice in choices {
      counts[choice.project.name, default: 0] += 1
    }
    return Set(counts.filter { $0.value > 1 }.keys)
  }

  /// Closed-picker value text: appends `" · <hostName>"` whenever the project name collides with
  /// another offered choice.
  public static func displayValue(
    for selection: BotChannelProject?,
    in choices: [BotGrantedProjectChoice],
    homeHostId: String? = nil,
    homeHostName: String,
    resolveHostName: (String) -> String? = { _ in nil },
    defaultLabel: String
  ) -> String {
    guard let selection else { return defaultLabel }
    let duplicates = duplicateNames(in: choices)
    if let match = choices.first(where: { matches($0.project, selection, homeHostId: homeHostId) }) {
      if duplicates.contains(match.project.name), let hostName = match.hostName, !hostName.isEmpty {
        return "\(match.project.name) · \(hostName)"
      }
      return match.project.name
    }
    let hostName: String? =
      if let hostId = selection.hostId, !hostId.isEmpty, hostId != homeHostId {
        resolveHostName(hostId) ?? hostId
      } else {
        homeHostName.isEmpty ? nil : homeHostName
      }
    let collides = duplicates.contains(selection.name) || choices.contains { $0.project.name == selection.name }
    if collides, let hostName, !hostName.isEmpty {
      return "\(selection.name) · \(hostName)"
    }
    return selection.name
  }
}
