import Foundation
import Testing

@testable import KettuKit

@Suite("Bot task dock helpers and grouping")
struct BotTaskHelpersTests {
  private static func utcCalendar() -> Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
    return cal
  }

  private static func makeRequest(
    id: String,
    status: BotRequestStatus = .failed,
    error: String? = nil,
    createdAt: Double = 1_700_000_000_000,
    updatedAt: Double? = nil,
    endedAt: Double? = nil,
    archivedAt: Double? = nil,
    taskId: String? = nil,
    attempt: Int? = nil,
    supersededBy: String? = nil,
    delivery: BotDelivery? = nil,
    sessionId: String? = nil
  ) -> BotRequest {
    BotRequest(
      id: id,
      botId: "bot-dev",
      title: "Task \(id)",
      source: BotRequestSource(kind: .main, sessionId: sessionId),
      status: status,
      error: error,
      createdAt: createdAt,
      updatedAt: updatedAt ?? createdAt,
      endedAt: endedAt,
      archivedAt: archivedAt,
      taskId: taskId,
      attempt: attempt,
      supersededBy: supersededBy,
      delivery: delivery
    )
  }

  @Test func classifiesNotDoneCategoriesAndRanksBuckets() {
    let r1 = Self.makeRequest(id: "f1", error: "You've hit your usage limit. Upgrade to Pro.")
    let r2 = Self.makeRequest(id: "f2", error: "Codex: The usage limit has been reached.")
    let r3 = Self.makeRequest(id: "f3", error: "git worktree add: Preparing worktree (new branch)")
    let r4 = Self.makeRequest(id: "f4", error: "git worktree add: already checked out")
    let r5 = Self.makeRequest(id: "f5", status: .approvalTimeout)
    let r6 = Self.makeRequest(id: "f6", error: "litellm.BadRequestError: OpenAIException")
    let r7 = Self.makeRequest(id: "f7", status: .expired)
    let r8 = Self.makeRequest(id: "f8", error: "401 Unauthorized: invalid API key")

    #expect(r1.notDoneCategory == .usageLimit)
    #expect(r3.notDoneCategory == .worktree)
    #expect(r5.notDoneCategory == .timeout)
    #expect(r6.notDoneCategory == .api)
    #expect(r7.notDoneCategory == .expired)
    #expect(r8.notDoneCategory == .auth)

    let buckets = BotRequest.notDoneBuckets([r1, r2, r3, r4, r5], maxBuckets: 3)
    #expect(buckets == [
      BotNotDoneBucket(category: .usageLimit, count: 2),
      BotNotDoneBucket(category: .worktree, count: 2),
      BotNotDoneBucket(category: .timeout, count: 1),
    ])

    let multiline = Self.makeRequest(id: "m1", error: "  line one\n\tline   two  ")
    #expect(multiline.oneLineError == "line one line two")
    #expect(Self.makeRequest(id: "m2", error: "   \n ").oneLineError == nil)
  }

  @Test func canArchiveProtectsRunningAndAwaitingDeliveryRequests() {
    let waitingDelivery = BotDelivery(
      summary: "Ready",
      rule: nil,
      steps: [],
      reportedAt: 100
    )
    #expect(Self.makeRequest(id: "a", status: .failed).canArchive)
    #expect(Self.makeRequest(id: "b", status: .approvalTimeout).canArchive)
    #expect(Self.makeRequest(id: "c", status: .expired).canArchive)
    #expect(Self.makeRequest(id: "d", status: .delivered).canArchive)
    #expect(!Self.makeRequest(id: "e", status: .delivered, archivedAt: 200).canArchive)
    #expect(!Self.makeRequest(id: "f", status: .delivered, delivery: waitingDelivery).canArchive)
    #expect(!Self.makeRequest(id: "g", status: .running).canArchive)
    #expect(!Self.makeRequest(id: "h", status: .waitingUser).canArchive)
  }

  @Test func buildsTaskSectionsFoldingSupersededAttemptsAndMovingTimeoutToNotDone() {
    let cal = Self.utcCalendar()
    let now = Date(timeIntervalSince1970: 1_765_022_400) // 2025-12-06 12:00:00 UTC
    let nowMs = now.timeIntervalSince1970 * 1000
    let dayMs: Double = 24 * 60 * 60 * 1000

    let oldFailed = Self.makeRequest(
      id: "t1-old", status: .failed, error: "429", createdAt: nowMs - 120_000,
      endedAt: nowMs - 110_000, taskId: "t1", attempt: 1, supersededBy: "t1-new"
    )
    let retriedDone = Self.makeRequest(
      id: "t1-new", status: .delivered, createdAt: nowMs - 60_000,
      endedAt: nowMs - 10_000, taskId: "t1", attempt: 2
    )
    let timedOut = Self.makeRequest(
      id: "timeout-1", status: .approvalTimeout, createdAt: nowMs - 2 * dayMs,
      updatedAt: nowMs - 30_000
    )
    let failedToday = Self.makeRequest(
      id: "fail-today", status: .failed, error: "worktree locked",
      createdAt: nowMs - 50_000, endedAt: nowMs - 20_000
    )
    let failedYesterday = Self.makeRequest(
      id: "fail-old", status: .failed, error: "old",
      createdAt: nowMs - dayMs - 50_000, endedAt: nowMs - dayMs - 10_000
    )
    let dismissedToday = Self.makeRequest(
      id: "dismissed", status: .failed, error: "gone",
      createdAt: nowMs - 40_000, endedAt: nowMs - 15_000, archivedAt: nowMs - 5_000
    )
    let waiting = Self.makeRequest(id: "wait-1", status: .waitingUser, createdAt: nowMs - 10_000)

    let sections = BotTaskSections.build(
      from: [oldFailed, retriedDone, timedOut, failedToday, failedYesterday, dismissedToday, waiting],
      now: now,
      calendar: cal
    )

    // Superseded failure is folded; approval_timeout sits in notDone, not needsYou.
    #expect(sections.needsYou.map(\.id) == ["wait-1"])
    #expect(sections.notDone.map(\.id) == ["fail-today", "timeout-1"])
    #expect(sections.todayDone.map(\.id) == ["t1-new"])
    // Week count includes retriedDone, timedOut, failedToday, failedYesterday, dismissedToday (5 tasks).
    #expect(sections.weekCount == 5)
  }

  @Test func groupsLast7DaysByDayAndByChat() {
    let cal = Self.utcCalendar()
    let day1 = Date(timeIntervalSince1970: 1_765_022_400).timeIntervalSince1970 * 1000 // Dec 6 12:00 UTC
    let day0 = day1 - 24 * 60 * 60 * 1000 // Dec 5 12:00 UTC

    let r1 = Self.makeRequest(id: "r1", status: .delivered, endedAt: day1 + 60_000, sessionId: "s-main")
    let r2 = Self.makeRequest(id: "r2", status: .delivered, endedAt: day1, sessionId: "s-opt")
    let r3 = Self.makeRequest(id: "r3", status: .delivered, endedAt: day0, sessionId: "s-main")

    let byDay = BotRequest.groupDoneByDay([r3, r2, r1], calendar: cal)
    #expect(byDay.count == 2)
    #expect(byDay[0].requests.map(\.id) == ["r1", "r2"])
    #expect(byDay[1].requests.map(\.id) == ["r3"])

    let byChat = BotRequest.groupDoneByChat([r3, r2, r1]) { req in
      req.source.sessionId == "s-opt" ? ("c-opt", "Bot polish") : ("c-main", "Main chat")
    }
    #expect(byChat.map(\.id) == ["c-main", "c-opt"])
    #expect(byChat[0].requests.map(\.id) == ["r1", "r3"])
    #expect(byChat[1].requests.map(\.id) == ["r2"])
  }

  @Test func archiveAndUnarchiveRpcsEncodeContractAndDecodeRequests() async throws {
    let archived = Self.makeRequest(id: "r-1", status: .failed, updatedAt: 100, archivedAt: 200)
    let restored = Self.makeRequest(id: "r-1", status: .failed, updatedAt: 250, archivedAt: nil)
    let channel = ArchiveTestChannel { method, params in
      switch method {
      case "bots.archiveRequests":
        let ids: [String]? = try params["requestIds"]?.decode()
        #expect(ids == ["r-1", "r-2"])
        return ["requests": try JSONValue(encoding: [archived])]
      case "bots.unarchiveRequests":
        let ids: [String]? = try params["requestIds"]?.decode()
        #expect(ids == ["r-1"])
        return ["requests": try JSONValue(encoding: [restored])]
      default:
        Issue.record("Unexpected RPC method \(method)")
        return .null
      }
    }

    let client = HostClient(channel: channel)
    let emptyArchive = try await client.archiveBotRequests([])
    #expect(emptyArchive.isEmpty)
    let emptyRestore = try await client.unarchiveBotRequests([])
    #expect(emptyRestore.isEmpty)

    let archiveResult = try await client.archiveBotRequests(["r-1", "r-2"])
    #expect(archiveResult.count == 1)
    #expect(archiveResult.first?.id == "r-1")
    #expect(archiveResult.first?.archivedAt == 200)

    let restoreResult = try await client.unarchiveBotRequests(["r-1"])
    #expect(restoreResult.count == 1)
    #expect(restoreResult.first?.id == "r-1")
    #expect(restoreResult.first?.archivedAt == nil)
  }
}

private struct ArchiveTestChannel: HostChannel {
  let handler: @Sendable (String, JSONValue) async throws -> JSONValue

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    try await handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}
