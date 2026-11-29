import Foundation

// When a session's prompt cache expires: from the lifetime the agent's own transcript gives,
// else estimated from the shortest retention the agent's provider documents for its model.

/// A session's prompt cache and, when its lifetime is known or estimated, when it expires.
public struct CacheExpiry: Hashable, Sendable {
  public var lastRequestAt: Double
  /// How long the cache lasts after a request, or nil when nothing says.
  public var ttl: Double?
  public var expiresAt: Double?
  /// The lifetime is the provider's documented minimum, not the agent's own.
  public var estimate: Bool

  public enum Phase: Hashable, Sendable { case warm, ending, expired }

  private static let minute = 60_000.0
  private static let hour = 60 * minute

  /// `model` is the session's model option and `account` the one its agent last reported.
  public init?(agentId: String, cache: PromptCache?, model: String?, account: AgentAccount?) {
    guard let cache else { return nil }
    lastRequestAt = cache.lastRequestAt
    if let ttl = cache.ttl {
      self.ttl = ttl
      expiresAt = cache.lastRequestAt + ttl
      estimate = false
    } else if let documented = Self.documentedTtl(Self.provider(agentId, model, account), model) {
      ttl = documented
      expiresAt = cache.lastRequestAt + documented
      estimate = true
    } else {
      ttl = nil
      expiresAt = nil
      estimate = false
    }
  }

  /// From the session's own usage and model option.
  public init?(session: SessionView, account: AgentAccount?) {
    let model = session.config.first { $0.category == .model }.flatMap {
      if case .string(let value) = $0.value { value } else { nil }
    }
    self.init(agentId: session.agentId, cache: session.usage?.cache, model: model, account: account)
  }

  /// The cache's last minutes, when the session warns: five of an hour, one of less.
  public static func endingWindow(_ ttl: Double) -> Double {
    ttl >= hour ? 5 * minute : minute
  }

  /// The phase at `now`; nil while the lifetime is unknown.
  public func phase(now: Double) -> Phase? {
    guard let ttl, let expiresAt else { return nil }
    if now >= expiresAt { return .expired }
    return expiresAt - now <= Self.endingWindow(ttl) ? .ending : .warm
  }

  /// How long until the phase changes, or nil once the cache has expired or without a lifetime.
  public func nextPhaseIn(now: Double) -> Double? {
    guard let ttl, let expiresAt else { return nil }
    let left = expiresAt - now
    if left <= 0 { return nil }
    let ending = Self.endingWindow(ttl)
    return left > ending ? left - ending : left
  }

  /// The shortest time a provider documents keeping a prompt cache after its last use, or nil.
  /// Checked on 2026-10-24: OpenAI keeps it at least 30 minutes for GPT-5.5 and later, and 5 to
  /// 10 minutes of inactivity for earlier models; Anthropic 5 minutes unless a request asks for
  /// an hour.
  static func documentedTtl(_ provider: String?, _ model: String?) -> Double? {
    if provider == "anthropic" { return 5 * minute }
    guard provider == "openai" else { return nil }
    return model.map(isGpt55OrLater) == true ? 30 * minute : 5 * minute
  }

  /// From the version in the model's name, after OpenCode's provider if any: "gpt-5.6-sol/high",
  /// "openai/gpt-6".
  static func isGpt55OrLater(_ model: String) -> Bool {
    var name = Substring(model)
    if let slash = name.firstIndex(of: "/"), name[..<slash].isEmpty == false,
      name[name.index(after: slash)...].lowercased().hasPrefix("gpt-")
    {
      name = name[name.index(after: slash)...]
    }
    guard name.lowercased().hasPrefix("gpt-") else { return false }
    let version = name.dropFirst(4)
    let majorText = version.prefix(while: \.isNumber)
    guard let major = Int(majorText) else { return false }
    var minor = 0
    let rest = version.dropFirst(majorText.count)
    if rest.first == "." { minor = Int(rest.dropFirst().prefix(while: \.isNumber)) ?? 0 }
    return major > 5 || (major == 5 && minor >= 5)
  }

  /// The provider whose retention applies. codex-acp reports a model provider other than OpenAI
  /// as a gateway account, and Bedrock as an external one, so Codex is OpenAI only on a ChatGPT
  /// account or an OpenAI API key. OpenCode names the provider in the model.
  static func provider(_ agentId: String, _ model: String?, _ account: AgentAccount?) -> String? {
    if agentId == "codex" { return account?.kind == "account" || account?.kind == "api_key" ? "openai" : nil }
    guard agentId == "opencode", let model, let slash = model.firstIndex(of: "/"), slash > model.startIndex else {
      return nil
    }
    return model[..<slash].lowercased()
  }
}
