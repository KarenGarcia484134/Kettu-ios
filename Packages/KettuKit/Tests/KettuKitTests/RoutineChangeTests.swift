import Foundation
import Testing

@testable import KettuKit

private let sampleRoutineFields: JSONValue = [
  "name": "Morning triage",
  "prompt": "Summarize new issues and PRs.",
  "schedule": ["kind": "weekly", "days": [1, 2, 3, 4, 5], "time": "09:00"],
  "projectPath": "/Users/me/repo",
  "agentId": "claude-code",
  "model": "Claude Sonnet 4.6",
  "effort": "Medium",
  "scope": ["level": "read", "web": true],
  "permissionMode": "accept-edits",
  "allowSubsessions": true,
  "timeLimitMinutes": 30,
  "enabled": true,
]

@Suite struct RoutineChangeTests {
  @Test func decodesCreateRoutineChangeWaitingForUser() {
    let entry = ThreadEntry(json: [
      "kind": "routine_change",
      "id": "e:rc1",
      "action": "create",
      "routineId": nil,
      "routine": sampleRoutineFields,
      "before": nil,
      "sessions": nil,
      "expiresAt": 1_700_000_600_000,
      "outcome": nil,
      "after": "a:1",
    ])
    guard case .routineChange(let change) = entry else {
      Issue.record("Expected routineChange thread entry, got \(entry)")
      return
    }
    #expect(entry.id == "e:rc1")
    #expect(change.action == .create)
    #expect(change.routineId == nil)
    #expect(change.routine.name == "Morning triage")
    #expect(change.routine.prompt == "Summarize new issues and PRs.")
    #expect(change.routine.schedule == .weekly(days: [1, 2, 3, 4, 5], time: "09:00"))
    #expect(change.routine.projectPath == "/Users/me/repo")
    #expect(change.routine.agentId == "claude-code")
    #expect(change.routine.model == "Claude Sonnet 4.6")
    #expect(change.routine.effort == "Medium")
    #expect(change.routine.scope == PermissionScope(level: .read, web: true))
    #expect(change.routine.permissionMode == .acceptEdits)
    #expect(change.routine.allowSubsessions == true)
    #expect(change.routine.timeLimitMinutes == 30)
    #expect(change.routine.enabled == true)
    #expect(change.before == nil)
    #expect(change.sessions == nil)
    #expect(change.expiresAt == 1_700_000_600_000)
    #expect(change.outcome == nil)
    #expect(change.device == nil)
    #expect(change.after == "a:1")
  }

  @Test func decodesUpdateDeleteAndRunActionsWithOptionalFields() {
    let beforeFields: JSONValue = [
      "name": "Nightly sweep",
      "prompt": "Run tests.",
      "schedule": ["kind": "cron", "expression": "0 2 * * *"],
      "projectPath": nil,
      "agentId": "codex",
      "model": nil,
      "effort": nil,
      "scope": ["level": "edit", "web": false],
      "timeLimitMinutes": 60,
      "enabled": true,
    ]
    let afterFields: JSONValue = [
      "name": "Nightly sweep",
      "prompt": "Run tests and lint.",
      "schedule": ["kind": "every", "minutes": 120, "from": 1_700_000_000_000],
      "projectPath": "/Users/me/repo",
      "agentId": "codex",
      "model": "o3",
      "effort": "High",
      "scope": ["level": "commands", "web": true],
      "permissionMode": "full-access",
      "allowSubsessions": false,
      "timeLimitMinutes": 120,
      "enabled": false,
    ]

    let updateEntry = ThreadEntry(json: [
      "kind": "routine_change",
      "id": "e:rc2",
      "action": "update",
      "routineId": "r-abcdef012345",
      "routine": afterFields,
      "before": beforeFields,
      "sessions": nil,
      "expiresAt": 1_700_000_700_000,
      "outcome": nil,
      "after": nil,
    ])
    guard case .routineChange(let update) = updateEntry else {
      Issue.record("Expected update routineChange entry")
      return
    }
    #expect(update.action == .update)
    #expect(update.routineId == "r-abcdef012345")
    #expect(update.before?.schedule == .cron(expression: "0 2 * * *"))
    #expect(update.before?.permissionMode == nil)
    #expect(update.before?.allowSubsessions == nil)
    #expect(update.routine.schedule == .every(minutes: 120, from: 1_700_000_000_000))
    #expect(update.routine.permissionMode == .fullAccess)
    #expect(update.routine.allowSubsessions == false)
    #expect(update.routine.enabled == false)

    let deleteEntry = ThreadEntry(json: [
      "kind": "routine_change",
      "id": "e:rc3",
      "action": "delete",
      "routineId": "r-abcdef012345",
      "routine": beforeFields,
      "before": nil,
      "sessions": 4,
      "expiresAt": 1_700_000_800_000,
      "outcome": nil,
      "after": nil,
    ])
    guard case .routineChange(let deletion) = deleteEntry else {
      Issue.record("Expected delete routineChange entry")
      return
    }
    #expect(deletion.action == .delete)
    #expect(deletion.sessions == 4)

    let runEntry = ThreadEntry(json: [
      "kind": "routine_change",
      "id": "e:rc4",
      "action": "run",
      "routineId": "r-abcdef012345",
      "routine": [
        "name": "One-shot check",
        "prompt": "Check deploy.",
        "schedule": ["kind": "once", "at": "2026-12-05T10:00"],
        "projectPath": nil,
        "agentId": "claude-code",
        "model": nil,
        "effort": nil,
        "scope": ["level": "read", "web": false],
        "permissionMode": "future-tier",
        "timeLimitMinutes": 15,
        "enabled": true,
      ],
      "before": nil,
      "sessions": nil,
      "expiresAt": 1_700_000_900_000,
      "outcome": nil,
      "after": nil,
    ])
    guard case .routineChange(let run) = runEntry else {
      Issue.record("Expected run routineChange entry")
      return
    }
    #expect(run.action == .run)
    #expect(run.routine.schedule == .once(at: "2026-12-05T10:00"))
    #expect(run.routine.permissionMode == .other("future-tier"))
  }

  @Test func decodesEveryOutcomeAndDeviceAttribution() {
    let cases: [(JSONValue, RoutineChangeEntry.Outcome)] = [
      (["kind": "done", "routineId": "r-111111111111"], .done(routineId: "r-111111111111")),
      (["kind": "done"], .done(routineId: "r-fallback")),
      (["kind": "declined"], .declined),
      (["kind": "expired"], .expired),
      (["kind": "ended"], .ended),
      (["kind": "failed", "message": "Routine is already running."], .failed(message: "Routine is already running.")),
    ]
    for (index, (rawOutcome, expected)) in cases.enumerated() {
      let entry = ThreadEntry(json: [
        "kind": "routine_change",
        "id": .string("e:out-\(index)"),
        "action": "update",
        "routineId": "r-fallback",
        "routine": sampleRoutineFields,
        "before": nil,
        "sessions": nil,
        "expiresAt": 1_700_000_900_000,
        "outcome": rawOutcome,
        "device": ["id": "dev-1", "name": "Sam's iPhone"],
        "after": nil,
      ])
      guard case .routineChange(let change) = entry else {
        Issue.record("Failed to decode outcome case \(index)")
        return
      }
      #expect(change.outcome == expected)
      #expect(change.device == FromDevice(id: "dev-1", name: "Sam's iPhone"))
    }
  }

  @Test func threadStateAppliesRoutineChangeSettlePatches() throws {
    let session: JSONObject = [
      "id": "s-1", "agentId": "claude-code", "projectPath": "/Users/me/repo", "status": "awaiting_permission",
      "title": "Routine test", "config": [], "commands": [], "usage": nil, "error": nil,
      "turnStartedAt": nil, "turnStartUsed": nil, "createdAt": 1, "updatedAt": 1, "parentId": nil,
      "origin": "user", "subagent": nil, "queue": [], "queuePaused": false,
    ]
    var state = try ThreadState(snapshot: SessionSnapshot(session: session, entries: [], seq: 0))

    try state.apply([
      .entryAdd([
        "kind": "routine_change",
        "id": "e:rc-live",
        "action": "create",
        "routineId": nil,
        "routine": sampleRoutineFields,
        "before": nil,
        "sessions": nil,
        "expiresAt": 1_700_000_600_000,
        "outcome": nil,
        "after": nil,
      ])
    ])
    guard case .routineChange(let pending)? = state.byId["e:rc-live"] else {
      Issue.record("Expected pending routineChange after entry.add")
      return
    }
    #expect(pending.outcome == nil)

    try state.apply([
      .entryUpdate(id: "e:rc-live", changes: ["device": ["id": "dev-2", "name": "iPad"]]),
      .entryUpdate(
        id: "e:rc-live",
        changes: ["outcome": ["kind": "done", "routineId": "r-222222222222"]]),
    ])
    guard case .routineChange(let settled)? = state.byId["e:rc-live"] else {
      Issue.record("Expected settled routineChange after entry.update")
      return
    }
    #expect(settled.outcome == .done(routineId: "r-222222222222"))
    #expect(settled.device == FromDevice(id: "dev-2", name: "iPad"))
  }

  @Test func sendsRoutinesAnswerChangeRpcForConfirmAndDecline() async throws {
    let channel = CallRecorder(["routines.answerChange": .null])
    let client = HostClient(channel: channel)

    try await client.answerRoutineChange("s-42", entryId: "e:rc-1", decision: .confirm)
    try await client.answerRoutineChange("s-42", entryId: "e:rc-2", decision: .decline)

    #expect(channel.requests.count == 2)
    #expect(channel.requests[0].method == "routines.answerChange")
    #expect(channel.requests[0].params == ["sessionId": "s-42", "entryId": "e:rc-1", "decision": "confirm"])
    #expect(channel.requests[1].method == "routines.answerChange")
    #expect(channel.requests[1].params == ["sessionId": "s-42", "entryId": "e:rc-2", "decision": "decline"])
  }
}
