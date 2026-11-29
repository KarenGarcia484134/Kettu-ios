import Foundation
import Testing

@testable import KettuKit

private func summary(_ id: String, parentId: String? = nil, origin: String = "user", archivedAt: Double? = nil)
  throws -> SessionSummary
{
  let json: JSONValue = [
    "id": .string(id), "agentId": "codex", "projectPath": "/tmp/project", "scratch": false, "title": "Title",
    "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 2,
    "parentId": parentId.map(JSONValue.string) ?? nil, "origin": .string(origin), "description": nil,
    "missing": false, "branch": nil, "pr": nil, "model": nil, "pinnedAt": nil,
    "archivedAt": archivedAt.map(JSONValue.double) ?? nil,
  ]
  return try json.decode()
}

private func listed(_ sessions: [SessionSummary]) -> HostCache {
  var cache = HostCache()
  cache.load(sessions: sessions, projects: [], agents: [], agentOptions: [])
  return cache
}

@Suite struct ArchiveNow {
  @Test func archivesAtOnceAndKeepsItThroughSummariesTheHostSentBefore() throws {
    var cache = listed([try summary("s1")])
    cache.archiveNow("s1", subSessions: true, at: 100)
    #expect(cache.summaries["s1"]?.archivedAt == 100)

    // A summary the host sent before it archived does not bring the row back.
    cache.apply(.sessionSummary(try summary("s1")))
    #expect(cache.summaries["s1"]?.archivedAt == 100)
    cache.load(sessions: [try summary("s1")], projects: [], agents: [], agentOptions: [])
    #expect(cache.summaries["s1"]?.archivedAt == 100)

    cache.archiveSettled("s1", at: 100, archived: true)
    cache.apply(.sessionSummary(try summary("s1", archivedAt: 120)))
    #expect(cache.summaries["s1"]?.archivedAt == 120)
  }

  @Test func bringsItBackWhenTheHostFails() throws {
    var cache = listed([try summary("s1")])
    cache.archiveNow("s1", subSessions: true, at: 100)
    cache.archiveSettled("s1", at: 100, archived: false)
    #expect(cache.summaries["s1"]?.archivedAt == nil)
    cache.apply(.sessionSummary(try summary("s1")))
    #expect(cache.summaries["s1"]?.archivedAt == nil)
  }

  @Test func leavesItsSubSessionsOnTheirOwnWhenArchivedAlone() throws {
    var cache = listed([
      try summary("parent"), try summary("agent", parentId: "parent", origin: "subagent"),
      try summary("kid", parentId: "parent"), try summary("deep", parentId: "agent"),
      try summary("grandkid", parentId: "kid"), try summary("gone", parentId: "parent", archivedAt: 5),
    ])
    cache.archiveNow("parent", subSessions: false, at: 100)
    // The sub-sessions right under it, through its sub-agents, leave its tree; theirs stay with them.
    #expect(cache.summaries["kid"]?.parentId == nil && cache.summaries["deep"]?.parentId == nil)
    #expect(cache.summaries["grandkid"]?.parentId == "kid" && cache.summaries["gone"]?.parentId == "parent")
    cache.apply(.sessionSummary(try summary("kid", parentId: "parent")))
    #expect(cache.summaries["kid"]?.parentId == nil)

    cache.apply(.sessionSummary(try summary("kid")))
    cache.archiveSettled("parent", at: 100, archived: true)
    #expect(cache.summaries["kid"]?.parentId == nil)
    // A host from before archiving alone archived the whole tree and kept this one under it.
    #expect(cache.summaries["deep"]?.parentId == "agent")
  }

  @Test func putsItsSubSessionsBackWhenTheHostFails() throws {
    var cache = listed([try summary("parent"), try summary("kid", parentId: "parent")])
    cache.archiveNow("parent", subSessions: false, at: 100)
    cache.archiveSettled("parent", at: 100, archived: false)
    #expect(cache.summaries["kid"]?.parentId == "parent" && cache.summaries["parent"]?.archivedAt == nil)
  }

  @Test func ignoresTheAnswerToAnEarlierArchive() throws {
    var cache = listed([try summary("s1")])
    cache.archiveNow("s1", subSessions: true, at: 100)
    cache.archiveNow("s1", subSessions: true, at: 200)
    cache.archiveSettled("s1", at: 100, archived: false)
    #expect(cache.summaries["s1"]?.archivedAt != nil)
  }
}
