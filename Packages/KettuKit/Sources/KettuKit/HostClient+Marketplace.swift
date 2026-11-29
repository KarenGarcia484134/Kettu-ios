import Foundation

// The Marketplace's calls: the agent host's `mcp.*` and `market.*` requests, the servers and
// skills Kettu keeps in the host settings' `marketplace`, and their keys through the host's parent.

extension HostClient {
  // MARK: Reads

  /// Kettu's own server and where each agent keeps its own; starts no agent.
  public func mcpStatus() async throws -> McpStatus { try await call("mcp.status") }

  /// The registry's catalog, cached on the host for a day; `refresh` skips the cache.
  public func marketCatalog(refresh: Bool = false) async throws -> MarketCatalog {
    try await call("market.catalog", refresh ? ["refresh": true] : [:])
  }

  /// The registry's servers whose name has `query` in it, 3 to 100 characters.
  public func marketSearch(_ query: String) async throws -> MarketSearch {
    try await call("market.search", ["query": .string(query)])
  }

  /// Which inputs of the kept servers have a value, by server id; never the values.
  public func marketKeys() async throws -> [String: [String]] { try await call("market.keys") }

  public func marketConnections() async throws -> [String: MarketConnection] {
    try await call("market.connections")
  }

  public func marketSkills(refresh: Bool = false) async throws -> MarketSkills {
    try await call("market.skills", refresh ? ["refresh": true] : [:])
  }

  /// One repository of the skills catalog, `<owner>/<repo>`, read as `marketSkills` reads each.
  /// Hosts before 0.1.1 throw `unknown_method`.
  public func skillRepository(_ id: String, refresh: Bool = false) async throws -> MarketSkillRepository {
    var params: JSONObject = ["id": .string(id)]
    if refresh { params["refresh"] = .bool(true) }
    return try await call("market.skillRepository", .object(params))
  }

  /// The servers and skills Kettu keeps, from the host's settings.
  public func marketplace() async throws -> MarketSettings {
    try await (channel.request("settings.get", .null)["marketplace"] ?? .null).decode()
  }

  // MARK: Changes

  /// Writes the whole list of servers Kettu keeps; answers with what the host then keeps.
  public func setMarketServers(_ servers: [MarketServer]) async throws -> MarketSettings {
    try await updateMarketplace(["mcp": try JSONValue(encoding: servers)])
  }

  /// Writes the whole list of skills Kettu keeps.
  public func setMarketSkills(_ skills: [MarketSkill]) async throws -> MarketSettings {
    try await updateMarketplace(["skills": try JSONValue(encoding: skills)])
  }

  private func updateMarketplace(_ section: JSONObject) async throws -> MarketSettings {
    let answer = try await channel.request("settings.update", ["patch": ["marketplace": .object(section)]])
    return try (answer["marketplace"] ?? .null).decode()
  }

  /// Fills a kept server's inputs, or clears them with nil; the values stay on the host.
  public func setMarketKeys(serverId: String, values: [String: String?]) async throws -> [String: [String]] {
    let values = JSONObject(uniqueKeysWithValues: values.map { ($0.key, $0.value.map(JSONValue.string) ?? .null) })
    return try await call(
      "marketplace.setKeys", ["patch": ["serverId": .string(serverId), "values": .object(values)]])
  }

  /// Signs in to a kept server that uses OAuth; `market.connectionChanged` tells how it ended.
  public func connectServer(_ serverId: String) async throws -> ConnectStart {
    try await call("market.connect", ["serverId": .string(serverId)])
  }

  public func cancelConnect(_ loginId: String) async throws {
    try await send("market.cancelConnect", ["loginId": .string(loginId)])
  }

  /// Clears a server's tokens and keeps the server.
  public func disconnectServer(_ serverId: String) async throws {
    try await send("market.disconnect", ["serverId": .string(serverId)])
  }

  /// Copies a skill's files onto the host; it is kept once `setMarketSkills` lists it.
  public func addSkill(_ source: SkillSource) async throws -> MarketSkill {
    try await call("market.addSkill", ["source": source.json])
  }

  // MARK: Adding by hand

  /// How a URL being added by hand signs in, asked with the headers typed: `browser` or `device`,
  /// or nil when it needs no sign-in Kettu can do.
  public func detectSignIn(url: String, headers: [(name: String, value: String)]) async throws -> String? {
    let answer = try await channel.request(
      "market.detectSignIn",
      [
        "url": .string(url),
        "headers": .array(headers.map { ["name": .string($0.name), "value": .string($0.value)] }),
      ])
    return answer["oauth"]?["flow"]?.stringValue
  }

  // MARK: The Kettu Marketplace

  /// A page of the directory, of one kind and matching `query` when given; read with the host's
  /// own Kettu account.
  public func marketCommunity(query: String? = nil, kind: String? = nil, cursor: String? = nil, refresh: Bool = false)
    async throws -> CommunityDirectory
  {
    var params: JSONObject = [:]
    if let query, !query.isEmpty { params["q"] = .string(query) }
    if let kind { params["kind"] = .string(kind) }
    if let cursor { params["cursor"] = .string(cursor) }
    if refresh { params["refresh"] = true }
    return try await call("market.community", .object(params))
  }

  public func communityListing(_ id: String) async throws -> CommunityListing {
    try await call("market.communityListing", ["id": .string(id)])
  }

  /// A workflow listing's flow for its page, before it is added: only its current version's
  /// workflow file is read and checked; nothing is kept on the host. Hosts before 0.1.13 throw
  /// `unknown_method`.
  public func communityWorkflow(_ id: String) async throws -> CommunityWorkflow {
    try await call("market.communityWorkflow", ["id": .string(id)])
  }

  /// The plugins installed from the Kettu Marketplace, and where every installed item stands.
  public func communityInstalled(refresh: Bool = false) async throws -> CommunityInstalled {
    try await call("market.communityInstalled", refresh ? ["refresh": true] : [:])
  }

  /// Writes a workflow listing's current version into the library, waiting for approval.
  public func addCommunityWorkflow(_ id: String) async throws -> WorkflowEntry {
    try await call("market.addCommunityWorkflow", ["id": .string(id)])
  }

  /// Sends the user's words on a listing, with the host's account.
  public func reportCommunity(_ id: String, message: String) async throws {
    try await send("market.reportCommunity", ["id": .string(id), "message": .string(message)])
  }

  /// Downloads, checks and stages a server listing's bundle; nothing of it runs.
  public func bundlePrepare(_ id: String) async throws -> BundlePlan {
    try await call("market.bundlePrepare", ["id": .string(id)])
  }

  /// Moves a staged bundle into place with its arguments' values; answers with the server to keep.
  public func bundleCommit(token: String, values: [String: String]) async throws -> CatalogServer {
    try await call(
      "market.bundleCommit",
      ["token": .string(token), "values": .object(values.mapValues(JSONValue.string))])
  }

  public func bundleCancel(_ token: String) async throws {
    try await send("market.bundleCancel", ["token": .string(token)])
  }

  // MARK: Published

  /// The host's Kettu account while it is signed in with Kettu's services on, which alone shows
  /// the Published tab.
  public func marketAccount() async throws -> MarketAccount? {
    try await (channel.request("market.account", .null)["account"] ?? .null).decode()
  }

  public func marketPublished() async throws -> MarketPublished { try await call("market.published") }

  public func setPublisher(_ handle: String) async throws -> MarketPublisher {
    try await call("market.setPublisher", ["handle": .string(handle)])
  }

  public func updateListing(_ id: String, change: ListingChange) async throws -> MineListing {
    try await call("market.updateListing", ["id": .string(id), "change": change.json])
  }

  public func withdrawVersion(_ id: String, version: String) async throws -> MineListing {
    try await call("market.withdrawVersion", ["id": .string(id), "version": .string(version)])
  }

  public func deleteListing(_ id: String) async throws {
    try await send("market.deleteListing", ["id": .string(id)])
  }

  public func versionFiles(_ id: String, version: String) async throws -> MarketVersionFiles {
    try await call("market.versionFiles", ["id": .string(id), "version": .string(version)])
  }

  public func discardPublishDraft(_ id: String) async throws {
    try await send("market.discardPublishDraft", ["id": .string(id)])
  }

  /// Checks a folder on the host as an agent's publish is checked; a draft's own notes, visibility
  /// and session go with it.
  public func checkFolder(_ path: String, draftId: String? = nil) async throws -> PublishPlan {
    var params: JSONObject = ["path": .string(path)]
    if let draftId { params["draftId"] = .string(draftId) }
    return try await call("market.checkFolder", .object(params))
  }

  /// Publishes a checked folder once the user confirmed it: a new listing takes who sees it, a new
  /// version its notes, a first publish the publisher name. The answer names the version the
  /// service holds for review when it is not listed yet.
  public func publishFolder(
    _ path: String, draftId: String? = nil, visibility: ListingVisibility? = nil, notes: String? = nil,
    handle: String? = nil
  ) async throws -> PublishResult {
    var params: JSONObject = ["path": .string(path)]
    if let draftId { params["draftId"] = .string(draftId) }
    if let visibility { params["visibility"] = .string(visibility.rawValue) }
    if let notes { params["notes"] = .string(notes) }
    if let handle { params["handle"] = .string(handle) }
    return try await call("market.publishFolder", .object(params))
  }
}
