import Foundation
import Testing

@testable import KettuKit

@Suite struct UsageSnapshotFile {
  @Test func readsASnapshotWrittenBeforeHostNames() throws {
    let older = Data(#"{"accounts":[]}"#.utf8)
    let snapshot = try JSONDecoder().decode(UsageSnapshot.self, from: older)
    #expect(snapshot.accounts.isEmpty)
    #expect(snapshot.hostNames == nil)
  }

  @Test func keepsHostNames() throws {
    var snapshot = UsageSnapshot.sample(now: Date(timeIntervalSince1970: 1_000))
    snapshot.hostNames = ["h1": "MacBook Pro"]
    let read = try JSONDecoder().decode(UsageSnapshot.self, from: JSONEncoder().encode(snapshot))
    #expect(read == snapshot)
    #expect(read.hostNames?["h1"] == "MacBook Pro")
  }

  @Test func leavesOutAgentsTurnedOffOrNotAdded() throws {
    func agent(_ id: String, _ more: String) throws -> AgentStatus {
      let json =
        #"{"id":"\#(id)","name":"\#(id)","state":"available","limits":[{"window":"seven_day","label":"Weekly","usedPercent":40,"resetsAt":2000,"state":"ok","observedAt":1000}]\#(more)}"#
      return try JSONDecoder().decode(AgentStatus.self, from: Data(json.utf8))
    }
    let agents = [
      try agent("codex", ""),
      try agent("claude-code~personal", #","disabled":true"#),
      try agent("gemini", #","registered":false"#),
    ]
    let snapshot = UsageSnapshot(hosts: [(id: "h1", agents: agents)], previous: nil)
    #expect(snapshot.accounts.map(\.agentId) == ["codex"])
    #expect(snapshot.accounts.first?.allLimits.count == 1)
  }

  @Test func keepsMultipleWindowsAndTierForConcentricRings() throws {
    let json =
      #"{"id":"claude-code","name":"Personal","state":"available","account":{"kind":"account","label":"Claude Max","tier":"Max"},"limits":[{"window":"seven_day","label":"Weekly","usedPercent":84,"resetsAt":5000,"state":"warning","observedAt":1000},{"window":"five_hour","label":"5-hour","usedPercent":39,"resetsAt":2000,"state":"ok","observedAt":1000}]}"#
    let agent = try JSONDecoder().decode(AgentStatus.self, from: Data(json.utf8))
    let snapshot = UsageSnapshot(hosts: [(id: "h1", agents: [agent])], previous: nil)
    let account = try #require(snapshot.accounts.first)
    #expect(account.tier == "Max")
    #expect(account.allLimits.count == 2)
    #expect(account.limit.window == "seven_day")
  }
}
