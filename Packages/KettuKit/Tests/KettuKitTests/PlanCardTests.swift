import Foundation
import Testing

@testable import KettuKit

/// What an account's plan card shows: its windows by the models they count, the money on its last
/// line, its reset credits and the window the Usage page's greeting names.
@Suite struct PlanCardTests {
  private let now = 1_000_000_000.0
  private let hour = 3_600_000.0

  private func limit(
    _ window: String,
    label: String? = nil,
    used: Double?,
    resetsIn: Double?,
    state: String = "ok",
    models: [String]? = nil
  ) throws -> PlanLimit {
    var payload: [String: Any] = [
      "window": window,
      "label": label ?? window,
      "usedPercent": used ?? NSNull(),
      "resetsAt": resetsIn.map { now + $0 } ?? NSNull(),
      "state": state,
      "observedAt": now,
    ]
    if let models {
      payload["models"] = models
    }
    let data = try JSONSerialization.data(withJSONObject: payload)
    return try JSONDecoder().decode(PlanLimit.self, from: data)
  }

  private func modelOption(
    _ value: String,
    choices: [ConfigOption.Choice] = [
      .init(value: "gemini-4-neon", name: "Gemini 4 Neon"),
      .init(value: "gemini-4-carbon", name: "Gemini 4 Carbon"),
      .init(value: "gemini-4-hydrogen", name: "Gemini 4 Hydrogen"),
      .init(value: "gemini-3.1-pro", name: "Gemini 3.1 Pro"),
      .init(value: "gemini-3-flash", name: "Gemini 3 Flash"),
      .init(value: "gemini-pro-orchestrator-neon", name: "Orchestrator (Neon)"),
      .init(value: "claude-opus-5-5", name: "Claude Opus 5.5"),
      .init(value: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"),
      .init(value: "gpt-oss-120b", name: "GPT-OSS 120B"),
    ]
  ) -> ConfigOption {
    ConfigOption(
      id: "model",
      name: "Model",
      description: nil,
      category: .model,
      type: "select",
      value: .string(value),
      choices: choices,
      idleOnly: nil
    )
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

  @Test func planLimitAndChoiceDecodeWithAndWithoutOptionalModelFields() throws {
    let legacyLimit = try limit("five_hour", label: "5-hour", used: 25, resetsIn: hour)
    #expect(legacyLimit.models == nil)

    let groupedLimit = try limit(
      "five_hour_gemini_models",
      label: "5-hour · Gemini Models",
      used: 16,
      resetsIn: 3 * hour,
      models: ["Gemini 3 Pro", "Gemini 3 Flash"]
    )
    #expect(groupedLimit.models == ["Gemini 3 Pro", "Gemini 3 Flash"])

    let defaultInitLimit = PlanLimit(
      window: "seven_day",
      label: "Weekly",
      usedPercent: 40,
      resetsAt: now + 24 * hour,
      state: .ok,
      observedAt: now
    )
    #expect(defaultInitLimit.models == nil)

    let legacyChoice = try JSONDecoder().decode(
      ConfigOption.Choice.self,
      from: Data(#"{"value":"opus","name":"Opus 4.6"}"#.utf8)
    )
    #expect(legacyChoice.modelId == nil)

    let modernChoice = try JSONDecoder().decode(
      ConfigOption.Choice.self,
      from: Data(#"{"value":"opus","name":"Opus 4.6","modelId":"claude-opus-4-6"}"#.utf8)
    )
    #expect(modernChoice.modelId == "claude-opus-4-6")
  }

  @Test func holdingIsolatesModelFamiliesAndKeepsWholePlanWindows() throws {
    let wholePlan = try limit("five_hour", label: "5-hour", used: 25, resetsIn: 2 * hour)
    let gemini = try limit("five_hour_gemini", label: "5-hour · Gemini", used: 15, resetsIn: 3 * hour)
    let fable = try limit("seven_day_fable", label: "Weekly · Fable", used: 80, resetsIn: 3 * hour)
    let claudeGpt = try limit(
      "five_hour_claude_and_gpt_models",
      label: "5-hour · Claude and GPT models",
      used: 100,
      resetsIn: 3 * hour,
      state: "reached"
    )
    let choices: [ConfigOption.Choice] = [
      .init(value: "gemini-4-neon", name: "Gemini 4 Neon"),
      .init(value: "fable", name: "Fable 5.2"),
    ]
    let geminiOption = modelOption("gemini-4-neon", choices: choices)
    let matchedGemini = [wholePlan, gemini, fable, claudeGpt].holding(geminiOption)
    #expect(matchedGemini.map(\.window) == ["five_hour", "five_hour_gemini"])
    #expect(matchedGemini.tightest(now: now)?.limit.window == "five_hour")
    #expect(matchedGemini.tightest(now: now)?.reached == false)

    let fableOption = modelOption("fable", choices: choices)
    let matchedFable = [wholePlan, gemini, fable, claudeGpt].holding(fableOption)
    #expect(matchedFable.map(\.window) == ["five_hour", "seven_day_fable", "five_hour_claude_and_gpt_models"])
    #expect(matchedFable.tightest(now: now)?.limit.window == "five_hour_claude_and_gpt_models")
    #expect(matchedFable.tightest(now: now)?.reached == true)
  }

  @Test func holdingExcludesExhaustedClaudeAndGptPoolForAntigravityGeminiModels() throws {
    let geminiModels = [
      "Gemini 4 Neon",
      "Gemini 4 Carbon",
      "Gemini 4 Hydrogen",
      "Gemini 3.1 Pro",
      "Gemini 3 Flash",
      "Orchestrator (Neon)",
      "Orchestrator (Carbon)",
      "Orchestrator (Argon)",
    ]
    let claudeGptModels = ["Claude Opus 5.5", "Claude Sonnet 5.5", "GPT-OSS 120B"]
    let antigravityLimits = [
      try limit(
        "seven_day_gemini_models", label: "Weekly · Gemini Models", used: 12, resetsIn: 144 * hour,
        models: geminiModels),
      try limit(
        "five_hour_gemini_models", label: "5-hour · Gemini Models", used: 16, resetsIn: 3 * hour,
        models: geminiModels),
      try limit(
        "seven_day_claude_and_gpt_models", label: "Weekly · Claude and GPT models", used: 100, resetsIn: 144 * hour,
        state: "reached", models: claudeGptModels),
      try limit(
        "five_hour_claude_and_gpt_models", label: "5-hour · Claude and GPT models", used: 100, resetsIn: 2 * hour,
        state: "reached", models: claudeGptModels),
    ]

    // Effort-suffixed model IDs and parenthesized display names still match the Gemini pool.
    for value in ["gemini-4-neon-high", "gemini-4-neon-medium", "Gemini 3.1 Pro (High)", "gemini-3-flash"] {
      let option = modelOption(value)
      let filtered = antigravityLimits.holding(option)
      #expect(filtered.map(\.window) == ["seven_day_gemini_models", "five_hour_gemini_models"])
      #expect(filtered.tightest(now: now)?.limit.window == "five_hour_gemini_models")
      #expect(filtered.tightest(now: now)?.reached == false)
    }

    // Works even when choices are empty or synthesized before cached options load.
    let synthetic = try #require(ConfigOption.modelOption(nil, value: "gemini-4-neon-high"))
    #expect(
      antigravityLimits.holding(synthetic).map(\.window) == ["seven_day_gemini_models", "five_hour_gemini_models"]
    )
    #expect(ConfigOption.modelOption(nil, value: nil) == nil)
    #expect(ConfigOption.modelOption(nil, value: "   ") == nil)

    // Claude and GPT models (including aliases without the word "Claude") still lock accurately.
    for value in ["claude-opus-5-5", "claude-sonnet-5-5", "gpt-oss-120b"] {
      let filtered = antigravityLimits.holding(modelOption(value))
      #expect(filtered.map(\.window) == ["seven_day_claude_and_gpt_models", "five_hour_claude_and_gpt_models"])
      #expect(filtered.tightest(now: now)?.reached == true)
    }
    let opusAlias = modelOption("opus-5-5", choices: [.init(value: "opus-5-5", name: "Opus 5.5")])
    #expect(
      antigravityLimits.holding(opusAlias).map(\.window) == [
        "seven_day_claude_and_gpt_models", "five_hour_claude_and_gpt_models",
      ])
  }

  @Test func holdingHandlesUnlistedGeminiModelsVersionNormalizationAndEffortInGroupList() throws {
    let claudeExhausted = try limit(
      "seven_day_claude_and_gpt_models",
      label: "Weekly · Claude and GPT models",
      used: 100,
      resetsIn: 144 * hour,
      state: "reached",
      models: ["Claude Opus 5.5", "Claude Sonnet 5.5", "GPT-OSS 120B"]
    )
    let unlistedGeminiLimits = [
      try limit(
        "seven_day_gemini_models", label: "Weekly · Gemini Models", used: 20, resetsIn: 144 * hour,
        models: ["Gemini 3 Pro", "Gemini 3 Flash"]),
      try limit(
        "five_hour_gemini_models", label: "5-hour · Gemini Models", used: 15, resetsIn: 3 * hour,
        models: ["Gemini 3 Pro", "Gemini 3 Flash"]),
      claudeExhausted,
    ]
    let neon = modelOption("gemini-4-neon")
    #expect(
      unlistedGeminiLimits.holding(neon).map(\.window) == ["seven_day_gemini_models", "five_hour_gemini_models"]
    )

    let suffixedGroupLimits = [
      try limit(
        "seven_day_gemini_models", label: "Weekly · Gemini Models", used: 20, resetsIn: 144 * hour,
        models: ["Gemini 4.0 Neon (High)"]),
      claudeExhausted,
    ]
    #expect(suffixedGroupLimits.holding(neon).map(\.window) == ["seven_day_gemini_models"])
  }

  @Test func holdingFallsBackCleanlyWithoutModelsMetadataAndNeverCrossesDisjointFamilies() throws {
    let legacyAntigravity = [
      try limit("seven_day_gemini_models", label: "Weekly · Gemini Models", used: 12, resetsIn: 144 * hour),
      try limit("five_hour_gemini_models", label: "5-hour · Gemini Models", used: 16, resetsIn: 3 * hour),
      try limit(
        "seven_day_claude_and_gpt_models", label: "Weekly · Claude and GPT models", used: 100, resetsIn: 144 * hour,
        state: "reached"),
      try limit(
        "five_hour_claude_and_gpt_models", label: "5-hour · Claude and GPT models", used: 100, resetsIn: 2 * hour,
        state: "reached"),
    ]

    #expect(
      legacyAntigravity.holding(modelOption("gemini-4-neon-high")).map(\.window) == [
        "seven_day_gemini_models", "five_hour_gemini_models",
      ])
    let orchestrator = modelOption(
      "orchestrator-neon",
      choices: [
        .init(value: "orchestrator-neon", name: "Orchestrator (Neon)"),
        .init(value: "claude-opus-5-5", name: "Claude Opus 5.5"),
      ])
    #expect(
      legacyAntigravity.holding(orchestrator).map(\.window) == ["seven_day_gemini_models", "five_hour_gemini_models"]
    )
    #expect(
      legacyAntigravity.holding(modelOption("claude-opus-5-5")).map(\.window) == [
        "seven_day_claude_and_gpt_models", "five_hour_claude_and_gpt_models",
      ])
    #expect(
      legacyAntigravity.holding(modelOption("gpt-oss-120b")).map(\.window) == [
        "seven_day_claude_and_gpt_models", "five_hour_claude_and_gpt_models",
      ])

    // Even when only the Claude and GPT pool is reported, Gemini models must not inherit it.
    let claudeOnly = Array(legacyAntigravity.suffix(2))
    #expect(claudeOnly.holding(modelOption("gemini-4-neon")).isEmpty)
    #expect(
      claudeOnly.holding(
        modelOption("gemini-5-ultra", choices: [.init(value: "gemini-5-ultra", name: "Gemini 5 Ultra")])
      ).isEmpty)

    // A misleading description mentioning another family must not hijack pool matching.
    let misleading = modelOption(
      "gemini-4-neon",
      choices: [
        .init(
          value: "gemini-4-neon",
          name: "Gemini 4 Neon",
          description: "Fast alternative to Claude and GPT for coding"
        ),
        .init(value: "claude-opus-5-5", name: "Claude Opus 5.5"),
      ])
    #expect(
      legacyAntigravity.holding(misleading).map(\.window) == ["seven_day_gemini_models", "five_hour_gemini_models"]
    )
  }

  @Test func holdingSeparatesGeminiSubPoolsAndPreservesGlobalExhaustion() throws {
    let subPools = [
      try limit(
        "seven_day_gemini_pro", label: "Weekly · Gemini Pro", used: 100, resetsIn: 144 * hour,
        state: "reached", models: ["Gemini 3 Pro", "Gemini 3.1 Pro"]),
      try limit(
        "seven_day_gemini_flash", label: "Weekly · Gemini Flash", used: 10, resetsIn: 144 * hour,
        models: ["Gemini 3 Flash"]),
      try limit(
        "seven_day_claude_and_gpt_models", label: "Weekly · Claude and GPT models", used: 100, resetsIn: 144 * hour,
        state: "reached", models: ["Claude Opus 5.5"]),
    ]
    let choices: [ConfigOption.Choice] = [
      .init(value: "gemini-3-pro", name: "Gemini 3 Pro"),
      .init(value: "gemini-3-flash", name: "Gemini 3 Flash"),
      .init(value: "claude-opus-5-5", name: "Claude Opus 5.5"),
    ]
    let flash = subPools.holding(modelOption("gemini-3-flash", choices: choices))
    #expect(flash.map(\.window) == ["seven_day_gemini_flash"])
    #expect(flash.tightest(now: now)?.reached == false)

    let pro = subPools.holding(
      modelOption("gemini-4-pro", choices: [.init(value: "gemini-4-pro", name: "Gemini 4 Pro")])
    )
    #expect(pro.map(\.window) == ["seven_day_gemini_pro"])
    #expect(pro.tightest(now: now)?.reached == true)

    // True whole-plan limits still lock any selected model.
    let globalExhausted = try limit("seven_day", label: "Weekly", used: 100, resetsIn: 72 * hour, state: "reached")
    let withGlobal = [globalExhausted] + subPools
    let flashWithGlobal = withGlobal.holding(modelOption("gemini-3-flash", choices: choices))
    #expect(flashWithGlobal.map(\.window) == ["seven_day", "seven_day_gemini_flash"])
    #expect(flashWithGlobal.tightest(now: now)?.limit.window == "seven_day")
    #expect(flashWithGlobal.tightest(now: now)?.reached == true)
  }

  @Test func holdingPreservesClaudeCodeAndCodexModelScoping() throws {
    let claudeLimits = [
      try limit("five_hour", label: "5-hour", used: 20, resetsIn: 2 * hour),
      try limit("seven_day", label: "Weekly", used: 30, resetsIn: 100 * hour),
      try limit("seven_day_opus", label: "Weekly · Opus", used: 100, resetsIn: 100 * hour, state: "reached"),
      try limit("seven_day_sonnet", label: "Weekly · Sonnet", used: 40, resetsIn: 100 * hour),
      try limit("seven_day_fable", label: "Weekly · Fable", used: 100, resetsIn: 100 * hour, state: "reached"),
      try limit("seven_day_oauth_apps", label: "Weekly · OAuth apps", used: 10, resetsIn: 100 * hour),
    ]
    let claudeChoices: [ConfigOption.Choice] = [
      .init(value: "default", name: "Default", description: "Sonnet 4.6 for everyday tasks"),
      .init(value: "opus", name: "Opus 4.6", modelId: "claude-opus-4-6"),
      .init(value: "sonnet", name: "Sonnet 4.6", modelId: "claude-sonnet-4-6"),
      .init(value: "fable", name: "Fable 5.2", modelId: "claude-fable-5-2"),
    ]

    #expect(
      claudeLimits.holding(modelOption("sonnet", choices: claudeChoices)).map(\.window) == [
        "five_hour", "seven_day", "seven_day_sonnet", "seven_day_oauth_apps",
      ])
    #expect(
      claudeLimits.holding(modelOption("default", choices: claudeChoices)).map(\.window) == [
        "five_hour", "seven_day", "seven_day_sonnet", "seven_day_oauth_apps",
      ])
    let opusByModelId = claudeLimits.holding(modelOption("claude-opus-4-6", choices: claudeChoices))
    #expect(
      opusByModelId.map(\.window) == ["five_hour", "seven_day", "seven_day_opus", "seven_day_oauth_apps"]
    )
    #expect(opusByModelId.tightest(now: now)?.limit.window == "seven_day_opus")

    let codexLimits = [
      try limit("five_hour", label: "5-hour", used: 20, resetsIn: 2 * hour),
      try limit("seven_day", label: "Weekly", used: 30, resetsIn: 100 * hour),
      try limit(
        "gpt_5_3_codex_spark_five_hour", label: "5-hour · GPT-5.3-Codex-Spark", used: 100, resetsIn: 2 * hour,
        state: "reached"),
      try limit(
        "gpt_5_3_codex_spark_seven_day", label: "Weekly · GPT-5.3-Codex-Spark", used: 100, resetsIn: 100 * hour,
        state: "reached"),
    ]
    let codexChoices: [ConfigOption.Choice] = [
      .init(value: "gpt-5.4", name: "GPT-5.4"),
      .init(value: "gpt-5.3-codex-spark", name: "GPT-5.3-Codex-Spark"),
    ]

    let baseCodex = codexLimits.holding(modelOption("gpt-5.4", choices: codexChoices))
    #expect(baseCodex.map(\.window) == ["five_hour", "seven_day"])
    #expect(baseCodex.tightest(now: now)?.reached == false)

    let sparkCodex = codexLimits.holding(modelOption("gpt-5.3-codex-spark", choices: codexChoices))
    #expect(
      sparkCodex.map(\.window) == [
        "five_hour", "seven_day", "gpt_5_3_codex_spark_five_hour", "gpt_5_3_codex_spark_seven_day",
      ])
    #expect(sparkCodex.tightest(now: now)?.reached == true)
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
