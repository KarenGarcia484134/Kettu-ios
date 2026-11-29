import Foundation
import Testing

@testable import KettuKit

@Suite struct ShareChoicesFile {
  private let project = Project(path: "/Users/a/habits", name: "habits", missing: false, lastOpenedAt: 1)

  private func session(_ id: String, on host: String) throws -> ShareChoices.Session {
    let json: JSONValue = [
      "id": .string(id), "agentId": "claude-code", "projectPath": "/Users/a/habits", "scratch": false,
      "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 2,
      "origin": "user", "missing": false,
    ]
    return ShareChoices.Session(hostId: host, summary: try json.decode(as: SessionSummary.self), projectName: "habits")
  }

  @Test func leavesOutOfflineComputersAndTheirSessions() throws {
    let studio = HostInfo(id: "studio", name: "Studio PC", kind: .desktop)
    let mac = HostInfo(id: "mac", name: "MacBook Pro", kind: .laptop)
    let agents = [ShareChoices.Agent(id: "claude-code", name: "Claude Code")]
    let choices = ShareChoices(
      hosts: [
        (mac, ([project], [try session("a", on: "mac")], agents), false),
        (studio, ([project], [try session("b", on: "studio")], agents), true),
      ], previous: nil)
    #expect(choices.online.hosts.map(\.id) == ["mac"])
    #expect(choices.online.sessions.map(\.id) == ["a"])
    #expect(choices.offlineHosts.map(\.info.name) == ["Studio PC"])
    #expect(choices.online.host("mac")?.agents == agents)
  }

  @Test func keepsTheAgentsOfAComputerNotReadSinceLaunch() throws {
    let mac = HostInfo(id: "mac", name: "MacBook Pro", kind: .laptop)
    let agents = [ShareChoices.Agent(id: "codex", name: "Codex")]
    let earlier = ShareChoices(hosts: [(mac, ([project], [], agents), false)], previous: nil)
    let now = ShareChoices(hosts: [(mac, nil, false)], previous: earlier)
    #expect(now.host("mac")?.agents == agents)
    #expect(now.host("mac")?.projects == [project])
  }

  @Test func readsAFileWrittenBeforeAgentsAndOfflineHosts() throws {
    let older = Data(
      #"{"hosts":[{"info":{"id":"mac","name":"MacBook Pro","kind":"laptop"},"projects":[]}],"sessions":[]}"#.utf8)
    let choices = try JSONDecoder().decode(ShareChoices.self, from: older)
    #expect(choices.host("mac")?.agents == nil)
    #expect(choices.online.hosts.count == 1)
  }

  @Test func readsANewSessionShareWrittenBeforeItsAgent() throws {
    let share = PendingShare(
      destination: .newSession(hostId: "mac", projectPath: "/p", agentId: "codex"), text: "", files: [])
    let read = try JSONDecoder().decode(PendingShare.self, from: JSONEncoder().encode(share))
    #expect(read.destination == .newSession(hostId: "mac", projectPath: "/p", agentId: "codex"))

    let older = Data(
      #"{"id":"6B3F2B1C-8A7E-4C4B-9F1A-2B1D3C4E5F60","sharedAt":0,"destination":{"newSession":{"hostId":"mac","projectPath":"/p"}},"text":"","files":[]}"#
        .utf8)
    #expect(
      try JSONDecoder().decode(PendingShare.self, from: older).destination
        == .newSession(hostId: "mac", projectPath: "/p"))
  }
}
