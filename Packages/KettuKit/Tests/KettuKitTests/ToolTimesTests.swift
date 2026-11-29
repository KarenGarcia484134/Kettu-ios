import Foundation
import Testing

@testable import KettuKit

private let session: JSONObject = [
  "id": "s1", "agentId": "fake-agent", "projectPath": "/tmp/project", "acpSessionId": nil, "status": "running",
  "title": nil, "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": nil, "turnStartUsed": nil,
  "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user", "subagent": nil, "routine": nil, "queue": [],
  "queuePaused": false,
]

/// A call by its status; `asks` is one waiting for the user's permission, which has not started.
private func tool(_ id: String, _ status: String) -> JSONObject {
  let asks = status == "asks"
  return [
    "kind": "tool", "id": .string(id), "title": "Read file", "toolKind": "read",
    "status": .string(asks ? "pending" : status), "content": [], "locations": [],
    "permission": asks ? ["requestId": "p1", "options": []] : nil, "permissionResult": nil,
  ]
}

private func thread(_ tools: [(String, String)]) throws -> ThreadState {
  try ThreadState(
    snapshot: SessionSnapshot(session: session, entries: tools.map(tool), seq: 0, older: nil, plan: nil))
}

private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

@Suite struct ToolTimesCompaction {
  @Test func keepsTheTimesSeenAndGoesOnTimingTheCallsStillRunning() throws {
    var times = ToolTimes()
    times.observe(try thread([("t1", "completed")]), at: at(0))
    times.observe(try thread([("t1", "completed"), ("t2", "in_progress")]), at: at(5))
    times.observe(try thread([("t1", "completed"), ("t2", "completed"), ("t3", "in_progress")]), at: at(9))

    times.compact()

    #expect(times.duration(of: "t1") == nil)
    #expect(times.duration(of: "t2") == 4)
    #expect(times.start(of: "t3") == at(9))
    times.observe(try thread([("t1", "completed"), ("t2", "completed"), ("t3", "completed")]), at: at(12))
    #expect(times.duration(of: "t3") == 3)
    #expect(times.duration(of: "t2") == 4)
  }

  @Test func aCallLetGoIsTimedOnceItStarts() throws {
    var times = ToolTimes()
    times.observe(try thread([("t1", "completed")]), at: at(0))
    times.observe(try thread([("t1", "completed"), ("t2", "asks")]), at: at(2))

    times.compact()

    times.observe(try thread([("t1", "completed"), ("t2", "in_progress")]), at: at(4))
    times.observe(try thread([("t1", "completed"), ("t2", "completed")]), at: at(7))
    #expect(times.duration(of: "t2") == 3)
    #expect(times.duration(of: "t1") == nil)
  }
}
