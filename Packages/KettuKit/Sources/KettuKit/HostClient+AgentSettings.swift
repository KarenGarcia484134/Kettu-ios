import Foundation

extension HostClient {
  // MARK: An agent's sign-in

  /// Runs one of the agent's own sign-ins on the host, which answers once the agent has the
  /// account. A `delegated` method sends its page here as `agents.signInLink` meanwhile.
  public func signIn(_ agentId: String, method methodId: String) async throws {
    try await send("agents.authenticate", ["agentId": .string(agentId), "methodId": .string(methodId)])
  }

  public func cancelSignIn(_ agentId: String) async throws {
    try await send("agents.cancelSignIn", ["agentId": .string(agentId)])
  }

  /// Starts Antigravity's sign-in and answers with its page; `finishAntigravitySignIn` takes the
  /// code that page ends on.
  public func startAntigravitySignIn(_ agentId: String) async throws -> URL? {
    let answer = try await channel.request("agents.startAgyLogin", ["agentId": .string(agentId)])
    return answer["url"]?.stringValue.flatMap(URL.init(string:))
  }

  public func finishAntigravitySignIn(_ agentId: String, code: String) async throws {
    try await send("agents.finishAgyLogin", ["agentId": .string(agentId), "code": .string(code)])
  }

  public func cancelAntigravitySignIn(_ agentId: String) async throws {
    try await send("agents.cancelAgyLogin", ["agentId": .string(agentId)])
  }

  // MARK: Which agents use a provider

  /// Has an agent use exactly these providers.
  public func setAgentProviders(_ agentId: String, _ bindings: [AgentProviderBinding]) async throws
    -> AgentProvidersConfig
  {
    try await call(
      "agentProviders.setSelected",
      ["agentId": .string(agentId), "selections": .array(try bindings.map { try JSONValue(encoding: $0) })])
  }

  /// Takes one provider away from an agent; its running sessions keep the model they have.
  public func disconnectAgentProvider(_ agentId: String, providerId: String) async throws -> AgentProvidersConfig {
    try await call(
      "agentProviders.disconnect", ["agentId": .string(agentId), "providerId": .string(providerId)])
  }

  // MARK: Memory

  /// Whether Bots keep notes of their own.
  public func setBotMemoryEnabled(_ enabled: Bool) async throws {
    try await send("memory.setBotEnabled", ["enabled": .bool(enabled)])
  }

  // MARK: Servers from the host's own SSH configuration

  /// The hosts `~/.ssh/config` names.
  public func sshConfigHosts() async throws -> [SshConfigCandidate] {
    let answer = try await channel.request("sshVault.discoverConfig", .null)
    if answer["state"]?.stringValue == "failed" {
      throw SshConfigUnread(reason: answer["reason"]?.stringValue)
    }
    guard case .array(let list)? = answer["candidates"] else { return [] }
    return list.compactMap(SshConfigCandidate.init(json:))
  }

  /// Adds the chosen hosts to the managed servers and answers with how many joined.
  @discardableResult
  public func importSshServers(_ hosts: [SshConfigCandidate]) async throws -> Int {
    let answer = try await channel.request(
      "sshVault.importServers", ["candidates": .array(hosts.map(\.json))])
    guard case .array(let imported)? = answer["imported"] else { return 0 }
    return imported.count
  }
}

/// The host could not read its SSH configuration.
public struct SshConfigUnread: Error, Hashable, Sendable {
  public var reason: String?
}
