import Foundation
import Testing

@testable import KettuKit

private func makeSession(_ id: String, parentId: String? = nil, origin: String = "user", title: String = "Title")
  throws -> SessionSummary
{
  let json: JSONValue = [
    "id": .string(id), "agentId": "codex", "projectPath": "/tmp/project", "scratch": false, "title": .string(title),
    "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 2,
    "parentId": parentId.map(JSONValue.string) ?? nil, "origin": .string(origin), "description": nil,
    "missing": false, "branch": nil, "pr": nil, "model": nil, "pinnedAt": nil, "archivedAt": nil,
  ]
  return try json.decode()
}

private func makeCache(_ sessions: [SessionSummary]) -> HostCache {
  var cache = HostCache()
  cache.load(sessions: sessions, projects: [], agents: [], agentOptions: [])
  return cache
}

@Suite struct DeleteNowTests {
  @Test func holdsRowDuringDustSweepEvenWhenHostRemovesEarly() throws {
    var cache = makeCache([
      try makeSession("parent"),
      try makeSession("kid", parentId: "parent"),
      try makeSession("other"),
    ])

    // 开始灰飞烟灭占位，父子会话暂留以撑住行高。
    let held = cache.holdDelete("parent", at: 100)
    #expect(held == ["parent", "kid"])
    #expect(cache.summaries["parent"] != nil)
    #expect(cache.summaries["kid"] != nil)

    // 局域网主机提前推回 sessionRemoved 与 RPC 成功确认，暂留期间不提前移除列表项。
    cache.apply(.sessionRemoved(sessionId: "kid", rev: 2))
    cache.apply(.sessionRemoved(sessionId: "parent", rev: 3))
    cache.deleteSettled("parent", at: 100, deleted: true)
    #expect(cache.summaries["parent"] != nil)
    #expect(cache.summaries["kid"] != nil)

    // 清扫波扫完后提交移除，整棵树一起离开列表。
    let committed = cache.commitDelete("parent", at: 100)
    #expect(committed == ["parent", "kid"])
    #expect(cache.summaries["parent"] == nil)
    #expect(cache.summaries["kid"] == nil)
    #expect(cache.summaries["other"] != nil)
  }

  @Test func optimisticCommitIgnoresStaleSummariesAndRestoresOnFailure() throws {
    var cache = makeCache([
      try makeSession("parent"),
      try makeSession("kid", parentId: "parent"),
    ])

    cache.holdDelete("parent", at: 200)
    cache.commitDelete("parent", at: 200)
    #expect(cache.summaries["parent"] == nil)
    #expect(cache.summaries["kid"] == nil)

    // RPC 尚未返回前收到主机旧快照，不应把已乐观删除的会话闪回列表。
    cache.apply(.sessionSummary(try makeSession("parent", title: "Stale")))
    cache.load(
      sessions: [try makeSession("parent"), try makeSession("kid", parentId: "parent")], projects: [], agents: [],
      agentOptions: [])
    #expect(cache.summaries["parent"] == nil)
    #expect(cache.summaries["kid"] == nil)

    // RPC 失败后自动恢复整棵会话树。
    cache.deleteSettled("parent", at: 200, deleted: false)
    #expect(cache.summaries["parent"] != nil)
    #expect(cache.summaries["kid"] != nil)
  }

  @Test func failureDuringHoldPreventsLateCommitFromRemoving() throws {
    var cache = makeCache([try makeSession("s1")])
    cache.holdDelete("s1", at: 300)
    // 在清扫波结束前 RPC 已失败，直接取消暂留。
    cache.deleteSettled("s1", at: 300, deleted: false)
    // 迟到的 commitDelete 应被安全忽略。
    let committed = cache.commitDelete("s1", at: 300)
    #expect(committed.isEmpty)
    #expect(cache.summaries["s1"] != nil)
  }

  @Test func fullReloadDuringHoldPreservesPlaceholderUntilCommit() throws {
    var cache = makeCache([try makeSession("s1"), try makeSession("s2")])
    cache.holdDelete("s1", at: 400)

    // 暂留期间发生全量同步且主机已不再返回 s1，本地仍保留占位直到 commitDelete。
    cache.apply(
      delta: SessionListDelta(revision: 10, full: true, changed: [try makeSession("s2")], removed: [])
    )
    #expect(cache.summaries["s1"] != nil)
    #expect(cache.summaries["s2"] != nil)

    cache.commitDelete("s1", at: 400)
    #expect(cache.summaries["s1"] == nil)
    #expect(cache.summaries["s2"] != nil)
  }

  @Test func deleteNowRemovesImmediatelyAndRestoresOnFailure() throws {
    var cache = makeCache([try makeSession("s1"), try makeSession("s2")])
    let removed = cache.deleteNow("s1", at: 500)
    #expect(removed == ["s1"])
    #expect(cache.summaries["s1"] == nil)

    cache.deleteSettled("s1", at: 500, deleted: false)
    #expect(cache.summaries["s1"] != nil)
  }

  @Test func taskDeleteHoldsDuringSweepCommitsAndRestoresOnFailure() throws {
    let taskJson: JSONValue = [
      "id": "t-1", "projectPath": "/tmp/project", "title": "Ship dust",
      "workflowId": "wf", "workflowName": "Workflow", "status": "done", "end": "done",
      "steps": [
        [
          "id": "s1", "name": "Step 1", "state": "done", "rounds": 1, "agentId": "codex",
          "sessionId": "step-session-1", "startedAt": 10, "endedAt": 20,
        ]
      ],
      "at": 1, "needsYou": false, "error": false, "running": false, "branch": nil,
      "worktreePath": nil, "agents": ["codex"], "pinnedAt": nil, "archivedAt": nil,
      "unread": false, "createdAt": 1, "updatedAt": 2,
    ]
    let task: TaskSummary = try taskJson.decode()
    let stepJson: JSONValue = [
      "id": "step-session-1", "agentId": "codex", "projectPath": "/tmp/project", "scratch": false,
      "title": "Step 1", "status": "ready", "attention": "none", "permissionCount": 0,
      "createdAt": 1, "updatedAt": 2, "parentId": nil, "origin": "task",
      "task": ["taskId": "t-1", "stepId": "s1", "roundId": "r1"],
      "description": nil, "missing": false, "branch": nil, "pr": nil, "model": nil,
      "pinnedAt": nil, "archivedAt": nil,
    ]
    let step: SessionSummary = try stepJson.decode()

    var cache = HostCache()
    cache.load(tasks: [task])
    cache.add(sessions: [step])

    // 暂留期间收到主机移除事件不提前消失。
    let heldSteps = cache.holdDeleteTask("t-1", at: 600)
    #expect(heldSteps == ["step-session-1"])
    cache.apply(.taskRemoved(taskId: "t-1"))
    #expect(cache.tasks["t-1"] != nil)
    #expect(cache.summaries["step-session-1"] != nil)

    // 提交移除后任务与步骤会话一并离开列表。
    cache.commitDeleteTask("t-1", at: 600)
    #expect(cache.tasks["t-1"] == nil)
    #expect(cache.summaries["step-session-1"] == nil)

    // 再测试一次失败回滚恢复。
    cache.load(tasks: [task])
    cache.add(sessions: [step])
    cache.holdDeleteTask("t-1", at: 700)
    cache.commitDeleteTask("t-1", at: 700)
    #expect(cache.tasks["t-1"] == nil)
    cache.deleteTaskSettled("t-1", at: 700, deleted: false)
    #expect(cache.tasks["t-1"] != nil)
    #expect(cache.summaries["step-session-1"] != nil)
  }
}
