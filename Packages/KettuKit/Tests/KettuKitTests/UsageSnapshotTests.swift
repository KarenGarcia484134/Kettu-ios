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

  @Test func windowSelectionRoundTripsCanonicalIds() {
    let samples: [WidgetWindowSelection] = [
      .dual,
      .fiveHour,
      .weekly,
      .other("monthly"),
      .scoped("Gemini", .dual),
      .scoped("Claude and GPT", .fiveHour),
      .scoped("Claude and GPT", .weekly),
      .scoped("Custom", .other, windowId: "30_day"),
    ]
    for sample in samples {
      #expect(WidgetWindowSelection(id: sample.id) == sample)
    }
    #expect(WidgetWindowSelection(id: "bogus") == nil)
    #expect(WidgetWindowSelection(id: "scope:|dual") == nil)
  }

  @Test func claudeCascadingOptionsAndDetailWindowsKeepFiveHour() throws {
    let now = 1_700_000_000_000.0
    let hour = 3_600_000.0
    let json = """
      {"id":"claude-code","name":"Personal","state":"available",
       "account":{"kind":"account","label":"Claude Max","tier":"Max"},
       "limits":[
         {"window":"seven_day","label":"Weekly","usedPercent":57,"resetsAt":\(now + 40 * hour),"state":"ok","observedAt":\(now)},
         {"window":"seven_day_opus","label":"Weekly · Opus","usedPercent":91,"resetsAt":\(now + 40 * hour),"state":"warning","observedAt":\(now)},
         {"window":"five_hour","label":"5-hour","usedPercent":22,"resetsAt":\(now + 2 * hour),"state":"ok","observedAt":\(now)}
       ]}
      """
    let agent = try JSONDecoder().decode(AgentStatus.self, from: Data(json.utf8))
    let snapshot = UsageSnapshot(hosts: [(id: "h1", agents: [agent])], previous: nil, now: now)
    let account = try #require(snapshot.accounts.first)

    #expect(account.widgetWindowOptions(now: now) == [.dual, .fiveHour, .weekly])

    // Dual mode: outer is plan-wide 7d, inner & headline are pinned to 5h (never jumping to 7d).
    let dual = account.resolveWidgetLimits(selection: .dual, now: now)
    #expect(dual.isDual)
    #expect(dual.outerWindow?.limit.window == "seven_day")
    #expect(dual.innerWindow?.limit.window == "five_hour")
    #expect(dual.primaryWindow?.limit.window == "five_hour")
    #expect(dual.detailWindows.map(\.limit.window) == ["seven_day", "five_hour"])

    // Weekly mode picks whole-plan seven_day, not per-model seven_day_opus.
    let weekly = account.resolveWidgetLimits(selection: .weekly, now: now)
    #expect(!weekly.isDual)
    #expect(weekly.primaryWindow?.limit.window == "seven_day")
    #expect(weekly.detailWindows.map(\.limit.window) == ["seven_day"])

    // Five-hour mode stays on 5h even after reset passes (0%, never jumps to 7d).
    let afterReset = now + 3 * hour
    let resetFive = account.resolveWidgetLimits(selection: .fiveHour, now: afterReset)
    #expect(resetFive.primaryWindow?.limit.window == "five_hour")
    #expect(resetFive.primaryWindow?.percent == 0)
  }

  @Test func antigravityCascadingOptionsIsolatePoolsAndProvideMultiPoolSections() throws {
    let now = 1_700_000_000_000.0
    let hour = 3_600_000.0
    let json = """
      {"id":"antigravity","name":"Google Antigravity","state":"available",
       "account":{"kind":"account","label":"Google AI Pro","tier":"Pro"},
       "limits":[
         {"window":"seven_day_gemini_models","label":"Weekly · Gemini Models","usedPercent":6,"resetsAt":\(now + 80 * hour),"state":"ok","observedAt":\(now)},
         {"window":"five_hour_gemini_models","label":"5-hour · Gemini Models","usedPercent":12,"resetsAt":\(now + 2 * hour),"state":"ok","observedAt":\(now)},
         {"window":"seven_day_claude_and_gpt_models","label":"Weekly · Claude and GPT models","usedPercent":28,"resetsAt":\(now + 80 * hour),"state":"ok","observedAt":\(now)},
         {"window":"five_hour_claude_and_gpt_models","label":"5-hour · Claude and GPT models","usedPercent":88,"resetsAt":\(now + 2 * hour),"state":"warning","observedAt":\(now)}
       ]}
      """
    let agent = try JSONDecoder().decode(AgentStatus.self, from: Data(json.utf8))
    let snapshot = UsageSnapshot(hosts: [(id: "h1", agents: [agent])], previous: nil, now: now)
    #expect(snapshot.accounts.count == 1)
    let account = try #require(snapshot.accounts.first)

    let options = account.widgetWindowOptions(now: now)
    #expect(
      options == [
        .scoped("Gemini", .dual),
        .scoped("Gemini", .fiveHour),
        .scoped("Gemini", .weekly),
        .scoped("Claude and GPT", .dual),
        .scoped("Claude and GPT", .fiveHour),
        .scoped("Claude and GPT", .weekly),
      ])

    // Pinning Gemini dual rings never mixes in Claude & GPT's higher 88%/28% values.
    let geminiDual = account.resolveWidgetLimits(selection: .scoped("Gemini", .dual), now: now)
    #expect(geminiDual.isDual)
    #expect(geminiDual.scope == "Gemini")
    #expect(geminiDual.outerWindow?.limit.window == "seven_day_gemini_models")
    #expect(geminiDual.innerWindow?.limit.window == "five_hour_gemini_models")
    #expect(geminiDual.primaryWindow?.percent == 12)
    #expect(geminiDual.multiPoolSections.isEmpty)
    #expect(geminiDual.outerWindow?.limit.widgetBriefLabel == "7d")
    #expect(geminiDual.innerWindow?.limit.widgetBriefLabel == "5h")

    // Unpinned selection (e.g. Small home widget) surfaces both pools side by side while keeping
    // outer & inner rings from the same pool.
    let unpinned = account.resolveWidgetLimits(selection: nil, now: now)
    #expect(unpinned.multiPoolSections.map(\.displayScope) == ["Gemini", "Claude/GPT"])
    #expect(unpinned.scope == "Claude and GPT")
    #expect(unpinned.outerWindow?.limit.window == "seven_day_claude_and_gpt_models")
    #expect(unpinned.innerWindow?.limit.window == "five_hour_claude_and_gpt_models")
  }

  @Test func singleWindowAccountFallsBackFromDualAndStaleResetsDropInOrdering() throws {
    let now = 1_700_000_000_000.0
    let hour = 3_600_000.0
    let expiredJson = """
      {"id":"codex","name":"Codex","state":"available",
       "limits":[{"window":"five_hour","label":"5-hour","usedPercent":100,"resetsAt":\(now + hour),"state":"reached","observedAt":\(now)}]}
      """
    let activeJson = """
      {"id":"claude-code","name":"Claude","state":"available",
       "limits":[{"window":"seven_day","label":"Weekly","usedPercent":42,"resetsAt":\(now + 48 * hour),"state":"ok","observedAt":\(now)}]}
      """
    let codex = try JSONDecoder().decode(AgentStatus.self, from: Data(expiredJson.utf8))
    let claude = try JSONDecoder().decode(AgentStatus.self, from: Data(activeJson.utf8))
    let snapshot = UsageSnapshot(hosts: [(id: "h1", agents: [codex, claude])], previous: nil, now: now)

    // Before reset, Codex (100%) leads.
    #expect(snapshot.leading(nil, now: Date(timeIntervalSince1970: now / 1000)).first?.agentId == "codex")
    // After Codex's 5h window resets, Claude (42%) takes over automatically.
    let later = Date(timeIntervalSince1970: (now + 2 * hour) / 1000)
    #expect(snapshot.leading(nil, now: later).first?.agentId == "claude-code")

    // Single-window plan gracefully falls back from dual to single arc.
    let claudeAccount = try #require(snapshot.accounts.first(where: { $0.agentId == "claude-code" }))
    let resolved = claudeAccount.resolveWidgetLimits(selection: .dual, now: now)
    #expect(!resolved.isDual)
    #expect(resolved.primaryWindow?.limit.window == "seven_day")
    // Cross-account scope fallback keeps the cycle preference without going blank.
    let crossAccount = claudeAccount.resolveWidgetLimits(selection: .scoped("Gemini", .weekly), now: now)
    #expect(crossAccount.primaryWindow?.limit.window == "seven_day")
  }
}
