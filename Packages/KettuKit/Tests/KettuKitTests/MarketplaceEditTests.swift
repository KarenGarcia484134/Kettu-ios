import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class MarketplaceEditChannel: HostChannel {
  private let handler: @Sendable (String, JSONValue) throws -> JSONValue
  private let calls = Mutex<[(method: String, params: JSONValue)]>([])

  init(_ handler: @escaping @Sendable (String, JSONValue) throws -> JSONValue) {
    self.handler = handler
  }

  var recorded: [(method: String, params: JSONValue)] { calls.withLock { $0 } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    calls.withLock { $0.append((method, params)) }
    return try handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private func makeServer(id: String, name: String) -> MarketServer {
  MarketServer(
    id: id,
    name: name,
    title: name.capitalized,
    source: "registry",
    version: "1.0.0",
    spec: McpSpec(json: [
      "type": "http", "transport": "streamable-http", "url": .string("https://\(name).example.com/mcp"),
    ]),
    agents: .all,
    on: true
  )
}

private func makeSkill(id: String, name: String) -> MarketSkill {
  MarketSkill(
    id: id,
    name: name,
    description: "Skill \(name)",
    source: "catalog",
    origin: "kettu/\(name)",
    version: "1.0.0",
    agents: .all,
    on: true
  )
}

@Test func editMarketServersUsesIncrementalMcpEditWithoutFullListReplacement() async throws {
  let existing = makeServer(id: "io.example/alpha", name: "alpha")
  let added = makeServer(id: "io.example/beta", name: "beta")
  let channel = MarketplaceEditChannel { method, params in
    #expect(method == "settings.update")
    let market = params["patch"]?["marketplace"]
    #expect(market?["mcp"] == nil)
    #expect(market?["mcpEdit"]?["put"] != nil)
    return [
      "marketplace": [
        "mcp": try JSONValue(encoding: [existing, added]),
        "skills": [],
      ]
    ]
  }

  let updated = try await HostClient(channel: channel).editMarketServers(put: [added])
  #expect(updated.mcp.map(\.id) == [existing.id, added.id])
  #expect(channel.recorded.map(\.method) == ["settings.update"])
}

@Test func editMarketServersLegacyHostReadsAuthoritativeListBeforeMerging() async throws {
  let existing = makeServer(id: "io.example/existing", name: "existing")
  let added = makeServer(id: "io.example/added", name: "added")
  let channel = MarketplaceEditChannel { method, params in
    switch method {
    case "settings.update":
      if params["patch"]?["marketplace"]?["mcpEdit"] != nil {
        throw HostRequestError(code: "invalid_params", message: #"Unknown setting "marketplace.mcpEdit""#)
      }
      let sent = try (params["patch"]?["marketplace"]?["mcp"] ?? .null).decode(as: [MarketServer].self)
      return [
        "marketplace": [
          "mcp": try JSONValue(encoding: sent),
          "skills": [],
        ]
      ]
    case "settings.get":
      return [
        "marketplace": [
          "mcp": try JSONValue(encoding: [existing]),
          "skills": [],
        ]
      ]
    default:
      throw HostRequestError(code: "unknown_method", message: method)
    }
  }

  let updated = try await HostClient(channel: channel).editMarketServers(put: [added])
  #expect(updated.mcp.map(\.id) == [existing.id, added.id])
  #expect(channel.recorded.map(\.method) == ["settings.update", "settings.get", "settings.update"])
}

@Test func editMarketServersLegacyFallbackDoesNotWriteWhenFreshReadFails() async {
  let added = makeServer(id: "io.example/added", name: "added")
  let channel = MarketplaceEditChannel { method, params in
    switch method {
    case "settings.update":
      if params["patch"]?["marketplace"]?["mcpEdit"] != nil {
        throw HostRequestError(code: "invalid_params", message: #"Unknown setting "marketplace.mcpEdit""#)
      }
      Issue.record("Must not send full-list replacement when settings.get failed")
      return ["marketplace": ["mcp": [], "skills": []]]
    case "settings.get":
      throw HostRequestError(code: "offline", message: "The host is offline.")
    default:
      throw HostRequestError(code: "unknown_method", message: method)
    }
  }

  await #expect(throws: HostRequestError(code: "offline", message: "The host is offline.")) {
    try await HostClient(channel: channel).editMarketServers(put: [added])
  }
  #expect(channel.recorded.map(\.method) == ["settings.update", "settings.get"])
}

@Test func editMarketSkillsUsesIncrementalSkillsEditWithoutFullListReplacement() async throws {
  let existing = makeSkill(id: "catalog:alpha", name: "alpha")
  let added = makeSkill(id: "catalog:beta", name: "beta")
  let channel = MarketplaceEditChannel { method, params in
    #expect(method == "settings.update")
    let market = params["patch"]?["marketplace"]
    #expect(market?["skills"] == nil)
    #expect(market?["skillsEdit"]?["put"] != nil)
    return [
      "marketplace": [
        "mcp": [],
        "skills": try JSONValue(encoding: [existing, added]),
      ]
    ]
  }

  let updated = try await HostClient(channel: channel).editMarketSkills(put: [added])
  #expect(updated.skills.map(\.id) == [existing.id, added.id])
  #expect(channel.recorded.map(\.method) == ["settings.update"])
}

@Test func editMarketSkillsLegacyHostReadsAuthoritativeListBeforeMerging() async throws {
  let existing = makeSkill(id: "catalog:existing", name: "existing")
  let added = makeSkill(id: "catalog:added", name: "added")
  let channel = MarketplaceEditChannel { method, params in
    switch method {
    case "settings.update":
      if params["patch"]?["marketplace"]?["skillsEdit"] != nil {
        throw HostRequestError(code: "invalid_params", message: #"Unknown setting "marketplace.skillsEdit""#)
      }
      let sent = try (params["patch"]?["marketplace"]?["skills"] ?? .null).decode(as: [MarketSkill].self)
      return [
        "marketplace": [
          "mcp": [],
          "skills": try JSONValue(encoding: sent),
        ]
      ]
    case "settings.get":
      return [
        "marketplace": [
          "mcp": [],
          "skills": try JSONValue(encoding: [existing]),
        ]
      ]
    default:
      throw HostRequestError(code: "unknown_method", message: method)
    }
  }

  let updated = try await HostClient(channel: channel).editMarketSkills(put: [added])
  #expect(updated.skills.map(\.id) == [existing.id, added.id])
  #expect(channel.recorded.map(\.method) == ["settings.update", "settings.get", "settings.update"])
}

@Test func editMarketSkillsLegacyFallbackDoesNotWriteWhenFreshReadFails() async {
  let added = makeSkill(id: "catalog:added", name: "added")
  let channel = MarketplaceEditChannel { method, params in
    switch method {
    case "settings.update":
      if params["patch"]?["marketplace"]?["skillsEdit"] != nil {
        throw HostRequestError(code: "invalid_params", message: #"Unknown setting "marketplace.skillsEdit""#)
      }
      Issue.record("Must not send full-list replacement when settings.get failed")
      return ["marketplace": ["mcp": [], "skills": []]]
    case "settings.get":
      throw HostRequestError(code: "timeout", message: "Timed out")
    default:
      throw HostRequestError(code: "unknown_method", message: method)
    }
  }

  await #expect(throws: HostRequestError(code: "timeout", message: "Timed out")) {
    try await HostClient(channel: channel).editMarketSkills(put: [added])
  }
  #expect(channel.recorded.map(\.method) == ["settings.update", "settings.get"])
}
