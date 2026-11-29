import Foundation
import Testing

@testable import KettuKit

private func makeSummary(
  _ id: String, title: String = "Title", origin: String = "user", task: String? = nil,
  turnStartedAt: Double? = nil
) throws -> SessionSummary {
  var json: JSONObject = [
    "id": .string(id), "agentId": "codex", "projectPath": "/tmp/project", "scratch": false, "title": .string(title),
    "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 2,
    "parentId": nil, "origin": .string(origin), "description": nil, "missing": false, "branch": nil, "pr": nil,
    "model": nil, "pinnedAt": nil, "archivedAt": nil,
  ]
  if let turnStartedAt { json["turnStartedAt"] = .double(turnStartedAt) }
  if let task { json["task"] = ["taskId": .string(task), "stepId": "build", "roundId": "r1"] }
  return try JSONValue.object(json).decode()
}

/// 内存测试通道：记录客户端发出的 `sessions.list` 请求参数并回放预设响应。
private actor DeltaChannel: HostChannel {
  var requestsLog: [(method: String, params: JSONValue)] = []
  var handler: (@Sendable (String, JSONValue) -> JSONValue)?

  func setHandler(_ handler: @escaping @Sendable (String, JSONValue) -> JSONValue) {
    self.handler = handler
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    requestsLog.append((method, params))
    return handler?(method, params) ?? []
  }

  nonisolated func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}

@Suite struct SessionListDeltaSync {
  @Test func decodesBothDeltaObjectAndLegacyArrayResponses() async throws {
    let channel = DeltaChannel()
    let client = HostClient(channel: channel)

    // 1. 新主机返回 SessionListDelta 对象格式
    await channel.setHandler { _, _ in
      [
        "revision": 7,
        "full": true,
        "changed": [
          [
            "id": "s1", "agentId": "claude-code", "projectPath": "/repo", "scratch": false, "title": "Alpha",
            "status": "running", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 2,
            "parentId": nil, "origin": "user", "description": nil, "missing": false, "branch": nil, "pr": nil,
            "model": nil, "pinnedAt": nil, "archivedAt": nil, "turnStartedAt": 1_700_000_000_000,
          ]
        ],
        "removed": [],
      ]
    }
    let deltaResult = try await client.sessionsSync(since: 0)
    let callsAfterFirst = await channel.requestsLog
    #expect(callsAfterFirst.last?.method == "sessions.list")
    #expect(callsAfterFirst.last?.params == ["since": 0])
    #expect(deltaResult.delta?.revision == 7)
    #expect(deltaResult.delta?.full == true)
    #expect(deltaResult.delta?.changed.map(\.id) == ["s1"])
    #expect(deltaResult.delta?.removed == [])
    #expect(deltaResult.runState == true)

    // 2. 旧主机返回裸数组格式（向后兼容）
    await channel.setHandler { _, _ in
      [
        [
          "id": "legacy-1", "agentId": "codex", "projectPath": "/repo", "scratch": false, "title": "Old Host",
          "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 2,
          "parentId": nil, "origin": "user", "description": nil, "missing": false, "branch": nil, "pr": nil,
          "model": nil, "pinnedAt": nil, "archivedAt": nil,
        ]
      ]
    }
    let legacyResult = try await client.sessionsSync(since: nil)
    let callsAfterSecond = await channel.requestsLog
    #expect(callsAfterSecond.last?.params == [:])
    #expect(legacyResult.delta == nil)
    #expect(legacyResult.sessions.map(\.id) == ["legacy-1"])
    #expect(legacyResult.runState == false)
  }

  @Test func appliesFullAndIncrementalDeltasAndPreservesTaskSteps() throws {
    var cache = HostCache()
    cache.add(sessions: [try makeSummary("step-1", origin: "task", task: "task-1")])

    // 首次全量同步（full = true）
    let initial = SessionListDelta(
      revision: 3, full: true, changed: [try makeSummary("a", title: "A"), try makeSummary("b", title: "B")],
      removed: [])
    cache.load(sessions: initial, projects: [], agents: [], agentOptions: [])
    #expect(cache.loaded == true)
    #expect(cache.sessionsRevision == 3)
    #expect(Set(cache.summaries.keys) == ["a", "b", "step-1"])

    // 增量同步（full = false）：更新 a、新增 c、删除 b，仅标记受影响的 session
    let revBefore = cache.summaryRevision
    let incremental = SessionListDelta(
      revision: 6, full: false,
      changed: [try makeSummary("a", title: "A2"), try makeSummary("c", title: "C")],
      removed: ["b"])
    cache.apply(delta: incremental)
    #expect(cache.sessionsRevision == 6)
    #expect(cache.summaries["a"]?.title == "A2")
    #expect(cache.summaries["b"] == nil)
    #expect(cache.summaries["c"]?.title == "C")
    #expect(cache.summaries["step-1"] != nil)
    #expect(cache.changedSessions(since: revBefore) == ["a", "b", "c"])

    // 乱序较小 revision 增量不倒退本地 sessionsRevision
    cache.apply(delta: SessionListDelta(revision: 4, full: false, changed: [], removed: []))
    #expect(cache.sessionsRevision == 6)

    // 主机重启后返回 full = true 且 revision 回到 1：全量替换并采纳新基线修订号 1
    let restarted = SessionListDelta(revision: 1, full: true, changed: [try makeSummary("fresh")], removed: [])
    cache.apply(delta: restarted)
    #expect(cache.sessionsRevision == 1)
    #expect(Set(cache.summaries.keys) == ["fresh", "step-1"])
  }

  @Test func advancesRevisionFromRealtimeEventsAndClearsOnReset() throws {
    var cache = HostCache()
    cache.apply(delta: SessionListDelta(revision: 2, full: true, changed: [try makeSummary("a")], removed: []))
    #expect(cache.sessionsRevision == 2)

    // 实时 session.summary 携带更高的 rev 推进修订号
    let summaryJSON: JSONValue = [
      "type": "session.summary",
      "rev": 5,
      "summary": [
        "id": "a", "agentId": "codex", "projectPath": "/tmp/project", "scratch": false, "title": "Renamed",
        "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 3,
        "parentId": nil, "origin": "user", "description": nil, "missing": false, "branch": nil, "pr": nil,
        "model": nil, "pinnedAt": nil, "archivedAt": nil,
      ],
    ]
    cache.apply(try HostEvent(json: summaryJSON))
    #expect(cache.sessionsRevision == 5)
    #expect(cache.summaries["a"]?.title == "Renamed")

    // 较旧的 rev 不回退
    let staleRemoved: JSONValue = ["type": "session.removed", "sessionId": "missing", "rev": 3]
    cache.apply(try HostEvent(json: staleRemoved))
    #expect(cache.sessionsRevision == 5)

    // 实时 session.removed 携带更高 rev 推进修订号并删除条目
    let removedEvent: JSONValue = ["type": "session.removed", "sessionId": "a", "rev": 8]
    cache.apply(try HostEvent(json: removedEvent))
    #expect(cache.sessionsRevision == 8)
    #expect(cache.summaries["a"] == nil)

    // 磁盘缓存加载或主动重置清空 sessionsRevision
    cache.resetSessionsRevision()
    #expect(cache.sessionsRevision == nil)

    cache.apply(delta: SessionListDelta(revision: 9, full: true, changed: [try makeSummary("x")], removed: []))
    cache.closed(.removed)
    #expect(cache.sessionsRevision == nil)
  }
}
