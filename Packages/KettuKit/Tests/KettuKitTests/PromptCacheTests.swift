import Foundation
import Testing

@testable import KettuKit

private func makeSessionView(
  id: String = "s1",
  agentId: String = "claude-code",
  model: String? = nil,
  usage: SessionUsage? = nil,
  lastRequest: LastRequest? = nil,
  cacheDrop: PromptCacheDrop? = nil
) throws -> SessionView {
  var config: [JSONValue] = []
  if let model {
    config.append(
      .object([
        "id": "model",
        "name": "Model",
        "category": "model",
        "type": "select",
        "value": .string(model),
      ])
    )
  }
  var object: JSONObject = [
    "id": .string(id),
    "agentId": .string(agentId),
    "projectPath": "/tmp/project",
    "status": "ready",
    "config": .array(config),
    "commands": .array([]),
    "createdAt": 1_000,
    "updatedAt": 2_000,
    "origin": "user",
    "queue": .array([]),
    "queuePaused": false,
  ]
  if let usage { object["usage"] = try JSONValue(encoding: usage) }
  if let lastRequest { object["lastRequest"] = try JSONValue(encoding: lastRequest) }
  if let cacheDrop { object["cacheDrop"] = try JSONValue(encoding: cacheDrop) }
  return try JSONValue.object(object).decode(as: SessionView.self)
}

private func makeSummaryWithCache(
  id: String = "s1",
  agentId: String = "codex",
  model: String? = "gpt-5.6-sol",
  cache: PromptCache? = nil
) throws -> SessionSummary {
  var object: JSONObject = [
    "id": .string(id),
    "agentId": .string(agentId),
    "projectPath": "/tmp/project",
    "scratch": false,
    "title": "Test",
    "status": "ready",
    "attention": "none",
    "permissionCount": 0,
    "createdAt": 1_000,
    "updatedAt": 2_000,
    "origin": "user",
    "missing": false,
  ]
  if let model { object["model"] = .string(model) }
  if let cache { object["cache"] = try JSONValue(encoding: cache) }
  return try JSONValue.object(object).decode(as: SessionSummary.self)
}

@Suite struct PromptCacheTests {
  @Test func decodesNewOptionalProtocolFieldsBackwardCompatibly() throws {
    let legacySummary: SessionSummary = try JSONValue.object([
      "id": "old-s1",
      "agentId": "claude-code",
      "projectPath": "/tmp/p",
      "scratch": false,
      "status": "ready",
      "attention": "none",
      "permissionCount": 0,
      "createdAt": 1,
      "updatedAt": 2,
      "origin": "user",
      "missing": false,
    ]).decode()
    #expect(legacySummary.cache == nil)

    let summaryWithCache = try makeSummaryWithCache(
      cache: PromptCache(lastRequestAt: 1_700_000_000_000, ttl: 300_000)
    )
    #expect(summaryWithCache.cache?.lastRequestAt == 1_700_000_000_000)
    #expect(summaryWithCache.cache?.ttl == 300_000)

    let usage: SessionUsage = try JSONValue.object([
      "used": 0,
      "size": 200_000,
      "pending": true,
    ]).decode()
    #expect(usage.pending == true)

    let drop: PromptCacheDrop = try JSONValue.object([
      "at": 1_700_000_100_000,
      "baselineShare": 0.9,
      "currentShare": 0.15,
      "baselineCacheRead": 90_000,
      "currentCacheRead": 15_000,
      "currentTotalInput": 100_000,
      "missedTokens": 85_000,
      "reason": "future_host_reason",
      "extraCostUsd": 0.42,
    ]).decode()
    #expect(drop.reason == .other)
    #expect(drop.extraCostUsd == 0.42)
  }

  @Test func computesHitFromCompletedLastRequestAndSkipsIncompleteOrInvalid() {
    let completed = LastRequest(
      at: 1_700_000_000_000,
      input: 10_000,
      cacheRead: 82_000,
      cacheWrite: 8_000,
      output: 420
    )
    let hit = PromptCacheHit.from(completed)
    #expect(hit?.source == .lastRequest)
    #expect(hit?.totalInput == 100_000)
    #expect(hit?.cacheRead == 82_000)
    #expect(hit?.cacheWrite == 8_000)
    #expect(hit?.uncachedInput == 10_000)
    #expect(hit?.percent == 82)
    #expect(hit?.at == 1_700_000_000_000)

    // Still running (output == nil) must return nil.
    let running = LastRequest(at: 1_700_000_000_000, input: 10_000, cacheRead: 80_000, output: nil)
    #expect(PromptCacheHit.from(running) == nil)

    // Negative counts or zero total must return nil.
    let negative = LastRequest(at: 1_000, input: -1, cacheRead: 100, output: 10)
    #expect(PromptCacheHit.from(negative) == nil)
    let zeroTotal = LastRequest(at: 1_000, input: 0, cacheRead: 0, cacheWrite: 0, output: 10)
    #expect(PromptCacheHit.from(zeroTotal) == nil)
  }

  @Test func prefersLastRequestAndFallsBackToSessionTokenTotals() throws {
    let tokens = TokenTotals(total: 120_000, input: 25_000, output: 20_000, cacheRead: 75_000, cacheWrite: nil)
    let usage = SessionUsage(used: 50_000, size: 200_000, tokens: tokens)

    let runningView = try makeSessionView(
      usage: usage,
      lastRequest: LastRequest(at: 5_000, input: 1_000, cacheRead: 99_000, output: nil)
    )
    let fallbackHit = PromptCacheHit.resolve(session: runningView)
    #expect(fallbackHit?.source == .sessionTotals)
    #expect(fallbackHit?.percent == 75)
    #expect(fallbackHit?.at == nil)

    let finishedView = try makeSessionView(
      usage: usage,
      lastRequest: LastRequest(at: 6_000, input: 5_000, cacheRead: 95_000, output: 200)
    )
    let preferredHit = PromptCacheHit.resolve(session: finishedView)
    #expect(preferredHit?.source == .lastRequest)
    #expect(preferredHit?.percent == 95)
    #expect(preferredHit?.at == 6_000)
  }

  @Test func resolvesExplicitAndProviderDocumentedCacheExpiries() throws {
    let base = 1_700_000_000_000.0
    let explicit = CacheExpiry(
      agentId: "claude-code",
      cache: PromptCache(lastRequestAt: base, ttl: 3_600_000),
      model: "claude-sonnet-4-5",
      account: nil
    )
    #expect(explicit?.hasKnownExpiry == true)
    #expect(explicit?.estimate == false)
    #expect(explicit?.ttl == 3_600_000)
    #expect(explicit?.phase(now: base + 1_800_000) == .warm)
    #expect(explicit?.phase(now: base + 3_300_000) == .ending)
    #expect(explicit?.phase(now: base + 3_600_000) == .expired)

    // Custom account harness prefix (`codex~work`) resolves OpenAI 30m for GPT-5.5+ and 5m for earlier.
    let openaiAccount = AgentAccount(kind: "account", label: "Work", email: nil, tier: "plus")
    let gpt56 = CacheExpiry(
      agentId: "codex~work",
      cache: PromptCache(lastRequestAt: base, ttl: nil),
      model: "gpt-5.6-sol",
      account: openaiAccount
    )
    #expect(gpt56?.ttl == 30 * 60_000.0)
    #expect(gpt56?.estimate == true)

    let gpt4o = CacheExpiry(
      agentId: "codex",
      cache: PromptCache(lastRequestAt: base, ttl: nil),
      model: "gpt-4o",
      account: openaiAccount
    )
    #expect(gpt4o?.ttl == 5 * 60_000.0)
    #expect(gpt4o?.estimate == true)

    // Gateway account on Codex does not assume OpenAI retention.
    let gatewayAccount = AgentAccount(kind: "gateway", label: "Proxy", email: nil, tier: nil)
    let codexGateway = CacheExpiry(
      agentId: "codex",
      cache: PromptCache(lastRequestAt: base, ttl: nil),
      model: "gpt-5.6",
      account: gatewayAccount
    )
    #expect(codexGateway?.hasKnownExpiry == false)

    // Antigravity: Claude uses Anthropic 5m; Gemini has dynamic server-managed lifetime.
    let agClaude = CacheExpiry(
      agentId: "antigravity",
      cache: PromptCache(lastRequestAt: base, ttl: nil),
      model: "claude-sonnet-4-6",
      account: nil
    )
    #expect(agClaude?.ttl == 5 * 60_000.0)
    #expect(agClaude?.estimate == true)

    let agGemini = CacheExpiry(
      agentId: "antigravity",
      cache: PromptCache(lastRequestAt: base, ttl: nil),
      model: "gemini-2.5-pro",
      account: nil
    )
    #expect(agGemini?.hasKnownExpiry == false)

    // OpenCode parses provider prefix from model name.
    let opencodeAnthropic = CacheExpiry(
      agentId: "opencode~alt",
      cache: PromptCache(lastRequestAt: base, ttl: nil),
      model: "anthropic/claude-opus-4",
      account: nil
    )
    #expect(opencodeAnthropic?.ttl == 5 * 60_000.0)
    #expect(opencodeAnthropic?.estimate == true)

    // Invalid TTL or non-positive timestamp returns nil.
    #expect(
      CacheExpiry(agentId: "claude-code", cache: PromptCache(lastRequestAt: 0, ttl: 60_000), model: nil, account: nil)
        == nil)
    #expect(
      CacheExpiry(agentId: "claude-code", cache: PromptCache(lastRequestAt: base, ttl: 0), model: nil, account: nil)
        == nil)
  }

  @Test func resolvesSnapshotWithSummaryFallbackAndDynamicHitOnly() throws {
    let base = 1_700_000_000_000.0
    let openaiAccount = AgentAccount(kind: "api_key", label: "OpenAI", email: nil, tier: nil)
    let summary = try makeSummaryWithCache(
      agentId: "codex",
      model: "gpt-5.6",
      cache: PromptCache(lastRequestAt: base, ttl: nil)
    )
    let snapshotFromSummary = PromptCacheSnapshot.resolve(session: nil, summary: summary, account: openaiAccount)
    #expect(snapshotFromSummary.hasAnyData)
    #expect(snapshotFromSummary.expiry?.ttl == 30 * 60_000.0)
    #expect(snapshotFromSummary.expiry?.estimate == true)
    #expect(snapshotFromSummary.hit == nil)

    // Dynamic Gemini session: no known expiry, but valid hit rate and drop notice.
    let drop = PromptCacheDrop(
      at: base + 10_000,
      baselineShare: 0.92,
      currentShare: 0.20,
      baselineCacheRead: 92_000,
      currentCacheRead: 20_000,
      currentTotalInput: 100_000,
      missedTokens: 80_000,
      reason: .compacted,
      extraCostUsd: 0.18
    )
    let dynamicView = try makeSessionView(
      agentId: "antigravity",
      model: "gemini-2.5-pro",
      usage: SessionUsage(
        used: 64_000,
        size: 1_000_000,
        cache: PromptCache(lastRequestAt: base, ttl: nil)
      ),
      lastRequest: LastRequest(at: base + 10_000, input: 18_000, cacheRead: 82_000, cacheWrite: 0, output: 500),
      cacheDrop: drop
    )
    let dynamicSnapshot = PromptCacheSnapshot.resolve(session: dynamicView)
    #expect(dynamicSnapshot.hasAnyData)
    #expect(dynamicSnapshot.expiry == nil)
    #expect(dynamicSnapshot.hit?.percent == 82)
    #expect(dynamicSnapshot.drop?.reason == .compacted)
    #expect(dynamicSnapshot.cachedContextTokens == 64_000)
    #expect(dynamicSnapshot.lastRequestAt == base + 10_000)
  }

  @Test func formatsCountdownLifetimeClockAndTickIntervals() {
    #expect(PromptCacheFormatting.countdown(0) == "0:00")
    #expect(PromptCacheFormatting.countdown(1) == "0:01")
    #expect(PromptCacheFormatting.countdown(65_001) == "1:06")
    #expect(PromptCacheFormatting.countdown(5 * 60_000) == "5:00")
    #expect(PromptCacheFormatting.countdown(5 * 60_000 + 1) == "5m")
    #expect(PromptCacheFormatting.countdown(42 * 60_000 + 30_000) == "42m")
    #expect(PromptCacheFormatting.countdown(60 * 60_000) == "1h")
    #expect(PromptCacheFormatting.countdown(90 * 60_000) == "90m")
    #expect(PromptCacheFormatting.countdown(120 * 60_000) == "2h")

    #expect(PromptCacheFormatting.infoWholeMinutes(5 * 60_000) == nil)
    #expect(PromptCacheFormatting.infoWholeMinutes(12 * 60_000 + 40_000) == 12)

    let hourExpiry = CacheExpiry(
      agentId: "claude-code",
      cache: PromptCache(lastRequestAt: 1_000_000, ttl: 3_600_000),
      model: nil,
      account: nil
    )!
    #expect(
      PromptCacheFormatting.lifetime(for: hourExpiry) == PromptCacheLifetime(count: 1, unit: .hours, estimate: false))
    #expect(hourExpiry.nextTickDelayMs(now: 1_000_000 + 3_600_000) == nil)
    #expect((hourExpiry.nextTickDelayMs(now: 1_000_000 + 3_500_000) ?? 0) <= 1_000)
    #expect((hourExpiry.nextTickDelayMs(now: 1_000_000 + 10_000) ?? 0) <= PromptCacheFormatting.maxCoarseTickMs)

    let utc = TimeZone(secondsFromGMT: 0)!
    #expect(PromptCacheFormatting.clockTime(1_700_000_000_000, timeZone: utc) == "22:13")
  }
}
