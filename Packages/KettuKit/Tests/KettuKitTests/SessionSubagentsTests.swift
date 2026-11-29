import Foundation
import Testing

@testable import KettuKit

private func makeSummary(
  id: String,
  parentId: String? = nil,
  origin: SessionOrigin = .user,
  status: SessionStatus = .ready,
  attention: SessionAttention = .none,
  permissionCount: Int = 0,
  createdAt: Double = 1,
  archivedAt: Double? = nil
) throws -> SessionSummary {
  var object: JSONObject = [
    "id": .string(id),
    "agentId": "claude-code",
    "projectPath": "/tmp/project",
    "scratch": false,
    "title": .string(id),
    "status": .string(status.rawValue),
    "attention": .string(attention.rawValue),
    "permissionCount": .int(permissionCount),
    "createdAt": .double(createdAt),
    "updatedAt": .double(createdAt),
    "origin": .string(origin.rawValue),
    "missing": false,
  ]
  if let parentId { object["parentId"] = .string(parentId) }
  if let archivedAt { object["archivedAt"] = .double(archivedAt) }
  return try JSONValue.object(object).decode(as: SessionSummary.self)
}

@Suite struct SessionSubagentsTests {
  @Test func resolvesDirectUnarchivedSubagentsOrderedOldestFirst() throws {
    let parent = try makeSummary(id: "p1", createdAt: 1)
    let agentLater = try makeSummary(id: "sa-b", parentId: "p1", origin: .subagent, status: .running, createdAt: 20)
    let agentEarlier = try makeSummary(id: "sa-a", parentId: "p1", origin: .subagent, status: .ready, createdAt: 10)
    let agentTie = try makeSummary(id: "sa-0", parentId: "p1", origin: .subagent, status: .ready, createdAt: 10)
    let archivedAgent = try makeSummary(
      id: "sa-archived", parentId: "p1", origin: .subagent, createdAt: 5, archivedAt: 99)
    let childSession = try makeSummary(id: "c1", parentId: "p1", origin: .user, createdAt: 15)
    let grandchildAgent = try makeSummary(id: "sa-grand", parentId: "c1", origin: .subagent, createdAt: 25)
    let otherParentAgent = try makeSummary(id: "sa-other", parentId: "p2", origin: .subagent, createdAt: 2)
    let selfCycle = try makeSummary(id: "p1-self", parentId: "p1-self", origin: .subagent, createdAt: 3)

    let summaries = Dictionary(
      uniqueKeysWithValues: [
        parent, agentLater, agentEarlier, agentTie, archivedAgent, childSession, grandchildAgent, otherParentAgent,
        selfCycle,
      ].map { ($0.id, $0) }
    )

    let found = SessionSubagents.directSubagents(of: "p1", in: summaries)
    #expect(found.map(\.id) == ["sa-0", "sa-a", "sa-b"])
    #expect(SessionSubagents.directSubagents(of: "p1-self", in: summaries).isEmpty)
  }

  @Test func resolvesChildSessionsDepthFirstIncludingOnesUnderSubagents() throws {
    let root = try makeSummary(id: "root", createdAt: 1)
    let child1 = try makeSummary(id: "c1", parentId: "root", origin: .user, createdAt: 10)
    let child2 = try makeSummary(id: "c2", parentId: "root", origin: .user, createdAt: 20)
    let grandChild = try makeSummary(id: "gc1", parentId: "c1", origin: .user, createdAt: 15)
    let subagent = try makeSummary(id: "sa1", parentId: "root", origin: .subagent, createdAt: 12)
    let sessionFromSubagent = try makeSummary(id: "from-sa", parentId: "sa1", origin: .user, createdAt: 18)
    let archivedChild = try makeSummary(
      id: "c-arch", parentId: "root", origin: .user, createdAt: 5, archivedAt: 50)

    let summaries = Dictionary(
      uniqueKeysWithValues: [
        root, child2, child1, grandChild, subagent, sessionFromSubagent, archivedChild,
      ].map { ($0.id, $0) }
    )

    let children = SessionSubagents.childSessions(of: "root", in: summaries)
    #expect(children.map(\.id) == ["c1", "gc1", "c2", "from-sa"])
  }

  @Test func terminatesSafelyOnParentCycles() throws {
    let a = try makeSummary(id: "a", parentId: "b", origin: .user, createdAt: 1)
    let b = try makeSummary(id: "b", parentId: "a", origin: .user, createdAt: 2)
    let summaries = ["a": a, "b": b]

    #expect(SessionSubagents.childSessions(of: "a", in: summaries).map(\.id) == ["b"])
  }

  @Test func detectsRunningAndWaitingSubagentsAcrossDirectAndChildDescendants() throws {
    let idleParent = try makeSummary(id: "p1", status: .ready, createdAt: 1)
    let runningSubagent = try makeSummary(id: "sa1", parentId: "p1", origin: .subagent, status: .running, createdAt: 2)
    let runningMap = ["p1": idleParent, "sa1": runningSubagent]
    #expect(SessionSubagents.hasRunningDescendant(of: "p1", in: runningMap))
    #expect(!SessionSubagents.hasWaitingDescendant(of: "p1", in: runningMap))

    let idleChild = try makeSummary(id: "c1", parentId: "p1", origin: .user, status: .ready, createdAt: 3)
    let waitingGrandSubagent = try makeSummary(
      id: "sa-wait", parentId: "c1", origin: .subagent, status: .awaitingPermission, attention: .permission,
      permissionCount: 1, createdAt: 4)
    let waitingMap = ["p1": idleParent, "c1": idleChild, "sa-wait": waitingGrandSubagent]
    #expect(SessionSubagents.hasWaitingDescendant(of: "p1", in: waitingMap))
    #expect(SessionSubagents.hasRunningDescendant(of: "p1", in: waitingMap))

    let finishedSubagent = try makeSummary(id: "sa-done", parentId: "p1", origin: .subagent, status: .ready, createdAt: 5)
    let archivedWaiting = try makeSummary(
      id: "sa-arch", parentId: "p1", origin: .subagent, status: .running, attention: .permission, permissionCount: 1,
      createdAt: 6, archivedAt: 10)
    let quietMap = ["p1": idleParent, "sa-done": finishedSubagent, "sa-arch": archivedWaiting]
    #expect(!SessionSubagents.hasRunningDescendant(of: "p1", in: quietMap))
    #expect(!SessionSubagents.hasWaitingDescendant(of: "p1", in: quietMap))
  }
}
