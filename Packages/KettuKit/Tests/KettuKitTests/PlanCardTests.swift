import Foundation
import Testing

@testable import KettuKit

/// What an account's plan card shows: its windows by the models they count, the money on its last
/// line, its reset credits and the window the Usage page's greeting names.
@Suite struct PlanCardTests {
  private let now = 1_000_000_000.0
  private let hour = 3_600_000.0

  private func limit(
    _ window: String, label: String? = nil, used: Double?, resetsIn: Double?, state: String = "ok"
  ) throws -> PlanLimit {
    let resets = resetsIn.map { "\(now + $0)" } ?? "null"
    let json =
      #"{"window":"\#(window)","label":"\#(label ?? window)","usedPercent":\#(used.map { "\($0)" } ?? "null"),"resetsAt":\#(resets),"state":"\#(state)","observedAt":\#(now)}"#
    return try JSONDecoder().decode(PlanLimit.self, from: Data(json.utf8))
  }

  private func agent(_ id: String, resets: String? = nil, error: String? = nil) throws -> AgentStatus {
    let json =
      #"{"id":"\#(id)","name":"\#(id)","state":"ready","limits":[],"resets":\#(resets ?? "null"),"resetsError":\#(error.map { "\"\($0)\"" } ?? "null")}"#
    return try JSONDecoder().decode(AgentStatus.self, from: Data(json.utf8))
  }

  @Test func theGreetingTakesTheFullestWeekAUsedUpOneFirst() throws {
    let limits = [
      try limit("five_hour", used: 93, resetsIn: hour),
      try limit("seven_day", used: 46, resetsIn: 40 * hour),
      try limit("seven_day_fable", used: 100, resetsIn: 40 * hour, state: "reached"),
    ]
    let week = 7 * 24 * hour
    #expect(limits.tightest(now: now, length: week)?.limit.window == "seven_day_fable")
    #expect(Array(limits.prefix(2)).tightest(now: now, length: week)?.limit.window == "seven_day")
    #expect([try limit("five_hour", used: 93, resetsIn: hour)].tightest(now: now, length: week) == nil)
  }

  @Test func antigravityGroupWindowsCountTheirModelsAtTheirLength() throws {
    let five = try limit("five_hour_gemini_models", label: "5-hour · Gemini Models", used: 1, resetsIn: 3 * hour)
    let week = try limit(
      "seven_day_claude_and_gpt_models", label: "Weekly · Claude and GPT models", used: 10, resetsIn: 90 * hour)
    #expect(five.length == 5 * hour)
    #expect(five.model == "gemini_models")
    #expect(five.scope == "Gemini")
    #expect(week.scope == "Claude and GPT")
    #expect(try limit("seven_day_fable", label: "Weekly · Fable", used: 14, resetsIn: hour).scope == "Fable")
    #expect(try limit("seven_day_fable_5_2", label: "Weekly · Fable 5.2", used: 14, resetsIn: hour).scope == "Fable")
    #expect(try limit("seven_day_opus", used: 3, resetsIn: hour).scope == "Opus")
    #expect(try limit("five_hour", label: "5-hour", used: 30, resetsIn: hour).scope == nil)
  }

  @Test func holdingMatchesPerModelWindowsAndKeepsUnscopedGroupWindows() throws {
    let gemini = try limit("five_hour_gemini", label: "5-hour · Gemini", used: 15, resetsIn: 3 * hour)
    let claude = try limit("seven_day_fable", label: "Weekly · Fable", used: 80, resetsIn: 3 * hour)
    let group = try limit(
      "five_hour_claude_and_gpt_models", label: "5-hour · Claude and GPT models", used: 40, resetsIn: 3 * hour)
    let choices: [ConfigOption.Choice] = [
      .init(value: "gemini-4-neon", name: "Gemini 4 Neon"),
      .init(value: "fable", name: "Fable 5.2"),
    ]
    let geminiOption = ConfigOption(
      id: "model", name: "Model", description: nil, category: .model, type: "select", value: .string("gemini-4-neon"),
      choices: choices, idleOnly: nil)
    let matchedGemini = [gemini, claude, group].holding(geminiOption)
    #expect(matchedGemini.map(\.window) == ["five_hour_gemini", "five_hour_claude_and_gpt_models"])
    #expect(matchedGemini.tightest(now: now)?.limit.window == "five_hour_claude_and_gpt_models")

    let fableOption = ConfigOption(
      id: "model", name: "Model", description: nil, category: .model, type: "select", value: .string("fable"),
      choices: choices, idleOnly: nil)
    let matchedFable = [gemini, claude, group].holding(fableOption)
    #expect(matchedFable.map(\.window) == ["seven_day_fable", "five_hour_claude_and_gpt_models"])
    #expect(matchedFable.tightest(now: now)?.limit.window == "seven_day_fable")
  }

  @Test func aCardListsThePlansWindowsFirstThenEachModelsUnderIt() throws {
    let claude = [
      try limit("seven_day", used: 83, resetsIn: 100 * hour),
      try limit("seven_day_fable", label: "Weekly · Fable", used: 14, resetsIn: 100 * hour),
      try limit("five_hour", used: 30, resetsIn: 2 * hour),
    ]
    #expect(claude.cardGroups(now: now).map(\.scope) == [nil, "Fable"])
    #expect(
      claude.cardGroups(now: now).map { $0.windows.map(\.limit.window) } == [
        ["seven_day", "five_hour"], ["seven_day_fable"],
      ])
    let antigravity = [
      try limit("seven_day_gemini_models", label: "Weekly · Gemini Models", used: 4, resetsIn: 90 * hour),
      try limit("five_hour_gemini_models", label: "5-hour · Gemini Models", used: 88, resetsIn: 3 * hour),
      try limit(
        "seven_day_claude_and_gpt_models", label: "Weekly · Claude and GPT models", used: 10, resetsIn: 90 * hour),
      try limit(
        "five_hour_claude_and_gpt_models", label: "5-hour · Claude and GPT models", used: 10, resetsIn: 5 * hour),
    ]
    let groups = antigravity.cardGroups(now: now)
    #expect(groups.map(\.scope) == ["Gemini", "Claude and GPT"])
    #expect(groups.map { $0.windows.map { $0.limit.length } } == [[168 * hour, 5 * hour], [168 * hour, 5 * hour]])
  }

  @Test func walletsOfTheFirstCurrencyAreSummed() {
    let balances = [
      ProviderBalance(label: "Balance", amount: 42.5, currency: "CNY"),
      ProviderBalance(label: "Bonus balance", amount: 10, currency: "CNY"),
      ProviderBalance(label: "Balance", amount: 3, currency: "USD"),
    ]
    let total = balances.total
    #expect(total?.amount == 52.5)
    #expect(total?.currency == "CNY")
    #expect(total?.wallets.count == 3)
    #expect([ProviderBalance]().total == nil)
  }

  @Test func resetCreditsComeFromTheNewestReading() throws {
    let older = try #require(
      AccountResets(
        try agent(
          "codex", resets: #"{"count":3,"each":[{"id":"a","until":5},{"id":"b","until":null}],"observedAt":100}"#),
        hostId: "mac"))
    let newer = try #require(
      AccountResets(try agent("codex", resets: #"{"count":2,"each":null,"observedAt":200}"#), hostId: "box"))
    let picked = try #require(AccountResets.newer(older, newer))
    #expect(picked.hostId == "box" && picked.count == 2)
    #expect(AccountResets.newer(nil, older)?.hostId == "mac")
    #expect(older.spendable)
    // Without their expiries no credit can be named, so none is offered.
    #expect(!newer.spendable)
  }

  @Test func anAccountWithoutCreditsShowsNoneUnlessTheReadFailed() throws {
    #expect(AccountResets(try agent("codex"), hostId: "mac") == nil)
    #expect(AccountResets(try agent("codex", resets: #"{"count":0,"each":[],"observedAt":1}"#), hostId: "mac") == nil)
    let failed = try #require(AccountResets(try agent("codex", error: "sign-in-expired"), hostId: "mac"))
    #expect(failed.count == 0 && failed.error == "sign-in-expired" && !failed.spendable)
  }

  @Test func aCardIsTitledByTheWholePlan() {
    let max = AgentAccount(kind: "account", label: "Claude Max", email: nil, tier: "5x")
    let ultra = AgentAccount(kind: "account", label: "Claude Max", email: nil, tier: "20x")
    let pro = AgentAccount(kind: "account", label: "ChatGPT Pro", email: nil, tier: nil)
    let starter = AgentAccount(kind: "account", label: "Google Starter Quota", email: nil, tier: nil)
    let bare = AgentAccount(kind: "account", label: "Claude", email: nil, tier: nil)
    let key = AgentAccount(kind: "api_key", label: "API key", email: nil, tier: nil)
    #expect(max.planName == "Claude Max")
    #expect(max.planTier == "Max")
    #expect(ultra.planName == "Claude Ultra")
    #expect(ultra.planTier == "Ultra")
    #expect(pro.planName == "ChatGPT Pro")
    #expect(pro.planTier == "Pro")
    #expect(starter.planName == "Google Starter Quota")
    #expect(starter.planTier == "Starter Quota")
    #expect(bare.planName == nil)
    #expect(bare.planTier == nil)
    #expect(key.planName == nil)
    #expect(key.planTier == nil)
  }

  @Test func displayModeCalculatesAndFormatsUsedAndLeftShares() throws {
    #expect(PlanLimitDisplayMode.used.showsRemaining == false)
    #expect(PlanLimitDisplayMode.left.showsRemaining == true)

    // Standard mid-range percentages sum to 100 across used and left modes.
    #expect(PlanLimitDisplayMode.used.shownPercent(usedPercent: 72) == 72)
    #expect(PlanLimitDisplayMode.left.shownPercent(usedPercent: 72) == 28)
    #expect(PlanLimitDisplayMode.used.formattedPercent(usedPercent: 72) == "72%")
    #expect(PlanLimitDisplayMode.left.formattedPercent(usedPercent: 72) == "28%")
    #expect(PlanLimitDisplayMode.used.shownShare(usedPercent: 72) == 0.72)
    #expect(PlanLimitDisplayMode.left.shownShare(usedPercent: 72) == 0.28)

    // Boundary and out-of-range values clamp cleanly into 0...100.
    #expect(PlanLimitDisplayMode.used.shownPercent(usedPercent: 0) == 0)
    #expect(PlanLimitDisplayMode.left.shownPercent(usedPercent: 0) == 100)
    #expect(PlanLimitDisplayMode.used.shownPercent(usedPercent: 100) == 100)
    #expect(PlanLimitDisplayMode.left.shownPercent(usedPercent: 100) == 0)
    #expect(PlanLimitDisplayMode.used.shownPercent(usedPercent: -12) == 0)
    #expect(PlanLimitDisplayMode.left.shownPercent(usedPercent: -12) == 100)
    #expect(PlanLimitDisplayMode.used.shownPercent(usedPercent: 125) == 100)
    #expect(PlanLimitDisplayMode.left.shownPercent(usedPercent: 125) == 0)

    // Reached windows always report 100% used and 0% left regardless of the raw percent field.
    #expect(PlanLimitDisplayMode.used.shownPercent(usedPercent: 95, reached: true) == 100)
    #expect(PlanLimitDisplayMode.left.shownPercent(usedPercent: 95, reached: true) == 0)
    #expect(PlanLimitDisplayMode.used.shownShare(usedPercent: 95, reached: true) == 1)
    #expect(PlanLimitDisplayMode.left.shownShare(usedPercent: 95, reached: true) == 0)
    #expect(PlanLimitDisplayMode.left.formattedPercent(usedPercent: 95, reached: true) == "0%")
  }

  @Test func cardWindowReflectsDisplayModeForActiveReachedAndStaleWindows() throws {
    let active = try #require([try limit("seven_day", used: 72.4, resetsIn: 24 * hour)].cardWindows(now: now).first)
    #expect(active.shownPercent(in: .used) == 72)
    #expect(active.shownPercent(in: .left) == 28)
    #expect(active.formattedPercent(in: .used) == "72%")
    #expect(active.formattedPercent(in: .left) == "28%")
    #expect(active.shownShare(in: .used) == 0.72)
    #expect(active.shownShare(in: .left) == 0.28)
    // Severity level remains driven by used percentage in both modes.
    #expect(active.level == .warn)

    let reached = try #require(
      [try limit("five_hour", used: 98, resetsIn: hour, state: "reached")].cardWindows(now: now).first)
    #expect(reached.reached)
    #expect(reached.level == .bad)
    #expect(reached.shownPercent(in: .used) == 100)
    #expect(reached.shownPercent(in: .left) == 0)
    #expect(reached.formattedPercent(in: .used) == "100%")
    #expect(reached.formattedPercent(in: .left) == "0%")
    #expect(reached.shownShare(in: .left) == 0)

    // Past reset, the window resets to 0% used and 100% left.
    let stale = try #require([try limit("five_hour", used: 95, resetsIn: -hour)].cardWindows(now: now).first)
    #expect(!stale.reached)
    #expect(stale.level == .ok)
    #expect(stale.shownPercent(in: .used) == 0)
    #expect(stale.shownPercent(in: .left) == 100)
    #expect(stale.formattedPercent(in: .used) == "0%")
    #expect(stale.formattedPercent(in: .left) == "100%")
    #expect(stale.shownShare(in: .left) == 1)
  }

  @Test func displayModePersistsAndFallsBackToUsed() throws {
    #expect(PlanLimitDisplayMode.resolve(nil) == .used)
    #expect(PlanLimitDisplayMode.resolve("") == .used)
    #expect(PlanLimitDisplayMode.resolve("unknown") == .used)
    #expect(PlanLimitDisplayMode.resolve("used") == .used)
    #expect(PlanLimitDisplayMode.resolve("left") == .left)

    let suiteName = "PlanLimitDisplayModeTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    #expect(PlanLimitDisplayMode.current(in: defaults) == .used)
    defaults.set(PlanLimitDisplayMode.left.rawValue, forKey: PlanLimitDisplayMode.storageKey)
    #expect(PlanLimitDisplayMode.current(in: defaults) == .left)
    defaults.set("invalid", forKey: PlanLimitDisplayMode.storageKey)
    #expect(PlanLimitDisplayMode.current(in: defaults) == .used)
  }
}
