import Foundation
import Testing

@testable import KettuKit

private func makeSummary(
  id: String,
  title: String? = nil,
  description: String? = nil,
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
    "status": .string(status.rawValue),
    "attention": .string(attention.rawValue),
    "permissionCount": .int(permissionCount),
    "createdAt": .double(createdAt),
    "updatedAt": .double(createdAt),
    "origin": .string(origin.rawValue),
    "missing": false,
  ]
  if let title { object["title"] = .string(title) } else if description == nil { object["title"] = .string(id) }
  if let description { object["description"] = .string(description) }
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

  @Test func buildsExpandableChildrenIncludingSubagentsWithCappedDepthAndOrder() throws {
    let root = try makeSummary(id: "root", createdAt: 1)
    let subagent1 = try makeSummary(id: "sa1", parentId: "root", origin: .subagent, createdAt: 10)
    let nestedSubagent = try makeSummary(id: "sa1-nested", parentId: "sa1", origin: .subagent, createdAt: 12)
    let deepSession = try makeSummary(id: "deep", parentId: "sa1-nested", origin: .user, createdAt: 13)
    let childSession = try makeSummary(id: "c1", parentId: "root", origin: .user, createdAt: 20)
    let childSubagent = try makeSummary(id: "c1-sa", parentId: "c1", origin: .subagent, createdAt: 25)
    let archivedSubagent = try makeSummary(
      id: "sa-arch", parentId: "root", origin: .subagent, createdAt: 5, archivedAt: 100)
    let routineChild = try makeSummary(id: "routine", parentId: "root", origin: .routine, createdAt: 6)

    let summaries = Dictionary(
      uniqueKeysWithValues: [
        root, childSession, subagent1, nestedSubagent, deepSession, childSubagent, archivedSubagent, routineChild,
      ].map { ($0.id, $0) }
    )

    let tree = SessionSubagents.TreeIndex(summaries: summaries)
    let expanded = tree.expandableChildren(of: "root")
    #expect(expanded.map(\.id) == ["sa1", "sa1-nested", "deep", "c1", "c1-sa"])
    #expect(expanded.map(\.depth) == [1, 2, 2, 1, 2])
    #expect(expanded.map(\.isSubagent) == [true, true, false, false, true])
  }

  @Test func resolvesRootParentIdAcrossNestedSubagentsAndCycles() throws {
    let root = try makeSummary(id: "root", createdAt: 1)
    let subagent = try makeSummary(id: "sa1", parentId: "root", origin: .subagent, createdAt: 10)
    let nested = try makeSummary(id: "sa2", parentId: "sa1", origin: .subagent, createdAt: 20)
    let cycleA = try makeSummary(id: "ca", parentId: "cb", origin: .user, createdAt: 30)
    let cycleB = try makeSummary(id: "cb", parentId: "ca", origin: .user, createdAt: 31)

    let summaries = Dictionary(
      uniqueKeysWithValues: [root, subagent, nested, cycleA, cycleB].map { ($0.id, $0) }
    )
    let tree = SessionSubagents.TreeIndex(summaries: summaries)

    #expect(tree.rootParentId(of: "root") == nil)
    #expect(tree.rootParentId(of: "sa1") == "root")
    #expect(tree.rootParentId(of: "sa2") == "root")
    #expect(tree.rootParentId(of: "missing") == nil)
    // Cycle terminates safely without infinite recursion.
    #expect(tree.rootParentId(of: "ca") == "cb")
  }

  @Test func terminatesSafelyOnParentCycles() throws {
    let a = try makeSummary(id: "a", parentId: "b", origin: .user, createdAt: 1)
    let b = try makeSummary(id: "b", parentId: "a", origin: .user, createdAt: 2)
    let summaries = ["a": a, "b": b]

    #expect(SessionSubagents.childSessions(of: "a", in: summaries).map(\.id) == ["b"])
    #expect(SessionSubagents.expandableChildren(of: "a", in: summaries).map(\.id) == ["b"])
  }

  @Test func detectsRunningAndWaitingSubagentsAcrossDirectNestedAndChildDescendants() throws {
    let idleParent = try makeSummary(id: "p1", status: .ready, createdAt: 1)
    let runningSubagent = try makeSummary(id: "sa1", parentId: "p1", origin: .subagent, status: .running, createdAt: 2)
    let runningMap = ["p1": idleParent, "sa1": runningSubagent]
    #expect(SessionSubagents.hasRunningDescendant(of: "p1", in: runningMap))
    #expect(!SessionSubagents.hasWaitingDescendant(of: "p1", in: runningMap))
    #expect(SessionSubagents.TreeIndex(summaries: runningMap).shouldDefaultOpen(parentId: "p1"))

    let idleSubagent = try makeSummary(id: "sa-mid", parentId: "p1", origin: .subagent, status: .ready, createdAt: 3)
    let waitingNestedSubagent = try makeSummary(
      id: "sa-wait", parentId: "sa-mid", origin: .subagent, status: .awaitingPermission, attention: .permission,
      permissionCount: 1, createdAt: 4)
    let waitingMap = ["p1": idleParent, "sa-mid": idleSubagent, "sa-wait": waitingNestedSubagent]
    #expect(SessionSubagents.hasWaitingDescendant(of: "p1", in: waitingMap))
    #expect(SessionSubagents.hasRunningDescendant(of: "p1", in: waitingMap))
    #expect(SessionSubagents.TreeIndex(summaries: waitingMap).shouldDefaultOpen(parentId: "p1"))

    let finishedSubagent = try makeSummary(
      id: "sa-done", parentId: "p1", origin: .subagent, status: .ready, createdAt: 5)
    let archivedWaiting = try makeSummary(
      id: "sa-arch", parentId: "p1", origin: .subagent, status: .running, attention: .permission, permissionCount: 1,
      createdAt: 6, archivedAt: 10)
    let quietMap = ["p1": idleParent, "sa-done": finishedSubagent, "sa-arch": archivedWaiting]
    #expect(!SessionSubagents.hasRunningDescendant(of: "p1", in: quietMap))
    #expect(!SessionSubagents.hasWaitingDescendant(of: "p1", in: quietMap))
    #expect(!SessionSubagents.TreeIndex(summaries: quietMap).shouldDefaultOpen(parentId: "p1"))
  }

  @Test func resolvesSubagentDisplayTitleFromTitleThenDescriptionThenFallback() throws {
    let titled = try makeSummary(
      id: "sa-1", title: "Audit cache math", description: "Fallback desc", origin: .subagent
    )
    #expect(SessionSubagents.displayTitle(for: titled) == "Audit cache math")

    let descOnly = try makeSummary(
      id: "sa-2", title: "   ", description: "Inspect sidebar tree", origin: .subagent
    )
    #expect(SessionSubagents.displayTitle(for: descOnly) == "Inspect sidebar tree")

    let blankSubagent = try makeSummary(id: "sa-3", title: "", description: " ", origin: .subagent)
    #expect(SessionSubagents.displayTitle(for: blankSubagent, subagentFallback: "Sub-agent") == "Sub-agent")

    let blankUser = try makeSummary(id: "u-1", title: "", description: "Ignored", origin: .user)
    #expect(SessionSubagents.displayTitle(for: blankUser, sessionFallback: "New session") == "New session")
  }
}
