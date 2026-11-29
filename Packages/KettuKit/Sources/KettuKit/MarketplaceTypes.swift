import Foundation

// The Marketplace of a host, as its agent host and settings speak it (`src/shared/marketplace.ts`):
// the MCP servers its catalog lists and the ones Kettu keeps on the host, and the skills. Keys
// never travel in these shapes.

/// The agents a server or skill goes to: every one, agents added later too, or the ones named.
public enum MarketAgents: Hashable, Sendable, Codable {
  case all
  case some([String])

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let ids = try? container.decode([String].self) {
      self = .some(ids)
    } else {
      self = .all
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .all: try container.encode("all")
    case .some(let ids): try container.encode(ids)
    }
  }

  public func includes(_ agentId: String) -> Bool {
    switch self {
    case .all: true
    case .some(let ids): ids.contains(agentId)
    }
  }
}

/// A header or environment variable a server asks the user for when it is installed.
public struct McpInput: Hashable, Sendable {
  public var name: String
  /// Shown as a password and never sent back.
  public var secret: Bool
  public var required: Bool
  public var description: String?
  /// Sent before the value, such as `Bearer `.
  public var prefix: String?
}

/// How an agent reaches a server: a URL, or a program it starts. Kept as the host sent it, so a
/// server written back keeps every field this version does not read.
public struct McpSpec: Hashable, Sendable, Codable {
  public let json: JSONValue

  public init(json: JSONValue) { self.json = json }

  public init(from decoder: any Decoder) throws {
    json = try JSONValue(from: decoder)
  }

  public func encode(to encoder: any Encoder) throws { try json.encode(to: encoder) }

  public var isRemote: Bool { json["type"]?.stringValue == "http" }
  public var url: String? { isRemote ? json["url"]?.stringValue : nil }
  /// `streamable-http` or `sse`.
  public var transport: String? { json["transport"]?.stringValue }
  /// `browser` or `device`, for a server that signs in with OAuth.
  public var oauthFlow: String? { isRemote ? json["oauth"]?["flow"]?.stringValue : nil }

  /// The command line or URL it runs, without any value the user fills in.
  public var runs: String {
    if let url { return url }
    let args = json["args"].flatMap { value -> [String]? in
      if case .array(let items) = value { return items.compactMap(\.stringValue) }
      return nil
    }
    return ([json["command"]?.stringValue ?? ""] + (args ?? [])).joined(separator: " ")
  }

  /// The inputs it asks for, in order.
  public var inputs: [McpInput] {
    guard case .array(let values)? = isRemote ? json["headers"] : json["env"] else { return [] }
    return values.compactMap { value in
      guard value["input"] == .bool(true), let name = value["name"]?.stringValue else { return nil }
      return McpInput(
        name: name, secret: value["secret"] == .bool(true), required: value["required"] == .bool(true),
        description: value["description"]?.stringValue, prefix: value["prefix"]?.stringValue)
    }
  }
}

/// Where a server Kettu keeps stands with its sign-in.
public enum MarketConnection: Hashable, Sendable, Codable {
  case connected(account: String?)
  /// Never connected, or disconnected by the user.
  case disconnected
  /// The token expired and could not be renewed.
  case needsReconnect(reason: String)
  case error(message: String)

  private enum Keys: String, CodingKey { case state, account, reason, message }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .state) {
    case "connected": self = .connected(account: try c.decodeIfPresent(String.self, forKey: .account))
    case "needs-reconnect": self = .needsReconnect(reason: try c.decodeIfPresent(String.self, forKey: .reason) ?? "")
    case "error": self = .error(message: try c.decodeIfPresent(String.self, forKey: .message) ?? "")
    default: self = .disconnected
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    switch self {
    case .connected(let account):
      try c.encode("connected", forKey: .state)
      try c.encode(account, forKey: .account)
    case .disconnected: try c.encode("disconnected", forKey: .state)
    case .needsReconnect(let reason):
      try c.encode("needs-reconnect", forKey: .state)
      try c.encode(reason, forKey: .reason)
    case .error(let message):
      try c.encode("error", forKey: .state)
      try c.encode(message, forKey: .message)
    }
  }
}

/// What Connect starts: a page to open in a browser on the host, or a code to enter at the service.
public enum ConnectStart: Hashable, Sendable, Decodable {
  case browser(loginId: String, url: String)
  /// `expiresAt` in Unix milliseconds.
  case device(loginId: String, userCode: String, verificationUri: String, expiresAt: Double)
  /// The server answered without a sign-in: it is connected already.
  case open(loginId: String)

  private enum Keys: String, CodingKey { case loginId, kind, url, userCode, verificationUri, expiresAt }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let loginId = try c.decode(String.self, forKey: .loginId)
    switch try c.decode(String.self, forKey: .kind) {
    case "browser": self = .browser(loginId: loginId, url: try c.decode(String.self, forKey: .url))
    case "device":
      self = .device(
        loginId: loginId, userCode: try c.decode(String.self, forKey: .userCode),
        verificationUri: try c.decode(String.self, forKey: .verificationUri),
        expiresAt: try c.decode(Double.self, forKey: .expiresAt))
    default: self = .open(loginId: loginId)
    }
  }

  public var loginId: String {
    switch self {
    case .browser(let id, _), .device(let id, _, _, _), .open(let id): id
    }
  }
}

/// A server Kettu keeps, in the host settings' `marketplace.mcp`.
public struct MarketServer: Hashable, Sendable, Codable, Identifiable {
  /// The registry's name, or `manual:<uuid>`.
  public var id: String
  /// What agents call it.
  public var name: String
  public var title: String
  /// `registry` or `manual`.
  public var source: String
  public var version: String?
  public var spec: McpSpec
  public var agents: MarketAgents
  public var on: Bool
  /// The fields this version does not model (how it runs, its tools turned off, its projects,
  /// where it was imported from), kept as the host sent them so a server written back keeps them.
  public var rest: JSONObject

  public init(
    id: String, name: String, title: String, source: String, version: String?, spec: McpSpec, agents: MarketAgents,
    on: Bool, rest: JSONObject = [:]
  ) {
    self.id = id
    self.name = name
    self.title = title
    self.source = source
    self.version = version
    self.spec = spec
    self.agents = agents
    self.on = on
    self.rest = rest
  }

  private static let modeled: Set<String> = ["id", "name", "title", "source", "version", "spec", "agents", "on"]

  public init(from decoder: any Decoder) throws {
    let all = try JSONValue(from: decoder)
    guard let object = all.objectValue else {
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a server"))
    }
    func field<T: Decodable>(_ key: String) throws -> T { try (object[key] ?? .null).decode() }
    id = try field("id")
    name = try field("name")
    title = try field("title")
    source = try field("source")
    version = try field("version")
    spec = try field("spec")
    agents = try field("agents")
    on = try field("on")
    rest = object.filter { !Self.modeled.contains($0.key) }
  }

  // The host's shape has `version: null`, which the synthesized encoder would leave out.
  public func encode(to encoder: any Encoder) throws {
    var object = rest
    object["id"] = .string(id)
    object["name"] = .string(name)
    object["title"] = .string(title)
    object["source"] = .string(source)
    object["version"] = version.map(JSONValue.string) ?? .null
    object["spec"] = spec.json
    object["agents"] = try JSONValue(encoding: agents)
    object["on"] = .bool(on)
    try JSONValue.object(object).encode(to: encoder)
  }

  /// The name agents call a registry server by, as the desktop gives it: the last part of its
  /// registry name without the words every server has, unique among `kept` and never `kettu`.
  public static func name(for id: String, kept: [MarketServer]) -> String {
    let last = id.split(separator: "/").last.map(String.init) ?? id
    func plain(_ text: String) -> String {
      var out = text.lowercased().replacing(/[^a-z0-9_-]+/, with: "-")
      out = out.replacing(/-{2,}/, with: "-")
      return out.replacing(/^[^a-z0-9]+|[-_]+$/, with: "")
    }
    let trimmed = last.replacing(/(?i)^mcp[-_]?(server)?[-_]?|[-_]?mcp([-_]?server)?$/, with: "")
    let short = plain(trimmed)
    let base = String((short.isEmpty ? plain(last) : short).prefix(40))
    let valid = base.wholeMatch(of: /[a-z0-9][a-z0-9_-]{0,47}/) != nil
    let taken = Set(kept.map(\.name) + ["kettu"])
    let start = valid ? base : "server"
    guard taken.contains(start) else { return start }
    var n = 2
    while taken.contains("\(start)-\(n)") { n += 1 }
    return "\(start)-\(n)"
  }
}

/// One server of the catalog, with the spec Kettu would install.
public struct CatalogServer: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var title: String
  public var publisher: String
  /// Published by the maker of the service.
  public var official: Bool
  public var description: String
  public var version: String
  public var updated: String?
  public var repository: String?
  public var website: String?
  /// A mark the app ships for this server.
  public var brand: String?
  public var spec: McpSpec
}

public struct CatalogSection: Hashable, Sendable, Codable, Identifiable {
  /// featured, development, data, productivity or design.
  public var id: String
  public var items: [CatalogServer]
}

public struct MarketCatalog: Hashable, Sendable, Codable {
  public var sections: [CatalogSection]
  /// When the registry last answered, in Unix milliseconds.
  public var fetchedAt: Double?
  /// Why the last read failed; the sections then come from the cache.
  public var error: String?
}

public struct MarketSearch: Hashable, Sendable, Codable {
  public var query: String
  public var items: [CatalogServer]
  public var error: String?
}

/// A skill Kettu keeps, in the host settings' `marketplace.skills`; its files live on the host.
public struct MarketSkill: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var name: String
  public var description: String
  /// `catalog`, `github`, `local` or `kettu`.
  public var source: String
  public var origin: String
  public var version: String?
  public var agents: MarketAgents
  public var on: Bool

  private enum Keys: String, CodingKey { case id, name, description, source, origin, version, agents, on }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode(id, forKey: .id)
    try c.encode(name, forKey: .name)
    try c.encode(description, forKey: .description)
    try c.encode(source, forKey: .source)
    try c.encode(origin, forKey: .origin)
    try c.encode(version, forKey: .version)
    try c.encode(agents, forKey: .agents)
    try c.encode(on, forKey: .on)
  }
}

/// A skill the catalog lists.
public struct CatalogSkill: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var name: String
  public var description: String
  public var publisher: String
  public var official: Bool
  public var repository: String
  public var path: String
  public var version: String?
}

/// A skill an agent keeps itself, read only.
public struct AgentOwnSkill: Hashable, Sendable, Codable {
  public var agentId: String
  public var name: String
  public var description: String
  public var path: String
  public var enabled: Bool
  /// The plugin it came with.
  public var plugin: String?
}

/// A repository of the skills catalog, as the host last read it.
public struct SkillRepository: Hashable, Sendable, Codable, Identifiable {
  /// `<owner>/<repo>`.
  public var id: String
  public var publisher: String
  /// `official`, `verified` or `community`.
  public var trust: String
  public var url: String
  /// Whether the host has a copy.
  public var read: Bool
  /// Why the last read failed; the skills then come from the copy before.
  public var error: String?
  public var stale: Bool?
}

/// One repository of the catalog, read on its own.
public struct MarketSkillRepository: Hashable, Sendable, Codable {
  public var repository: SkillRepository
  public var skills: [CatalogSkill]
}

public struct MarketSkills: Hashable, Sendable, Codable {
  public var catalog: [CatalogSkill]
  public var own: [AgentOwnSkill]
  public var error: String?
  /// Kettu's own skills, handed with its server; nil from a host older than them.
  public var builtIn: [BuiltInSkill]?
}

/// One of Kettu's own skills, `kettu-*`.
public struct BuiltInSkill: Hashable, Sendable, Codable {
  public var name: String
  public var description: String
}

/// Where a skill to add comes from.
public enum SkillSource: Hashable, Sendable {
  case catalog(id: String)
  /// A repository or one folder in it, on github.com.
  case github(url: String)
  /// A folder on the host with a SKILL.md.
  case local(path: String)
  /// A listing of the Kettu Marketplace, at its current version.
  case kettu(id: String)

  var json: JSONValue {
    switch self {
    case .catalog(let id): ["kind": "catalog", "id": .string(id)]
    case .github(let url): ["kind": "github", "url": .string(url)]
    case .local(let path): ["kind": "local", "path": .string(path)]
    case .kettu(let id): ["kind": "kettu", "id": .string(id)]
    }
  }
}

/// Kettu's own server, and where each agent keeps servers of its own.
public struct McpStatus: Hashable, Sendable, Codable {
  public struct Server: Hashable, Sendable, Codable {
    public struct Tool: Hashable, Sendable, Codable {
      public var name: String
      public var description: String
    }

    public var name: String
    public var title: String
    public var builtIn: Bool
    public var running: Bool
    public var error: String?
    public var tools: [Tool]
  }

  public struct Place: Hashable, Sendable, Codable {
    public var agentId: String
    public var path: String
    public var exists: Bool
    public var project: String
    public var listCommand: String?
  }

  public var servers: [Server]
  public var places: [Place]
}

/// What Kettu keeps in the host settings' `marketplace`.
public struct MarketSettings: Hashable, Sendable, Codable {
  public var mcp: [MarketServer]
  public var skills: [MarketSkill]

  public init(mcp: [MarketServer] = [], skills: [MarketSkill] = []) {
    self.mcp = mcp
    self.skills = skills
  }
}

/// A server's sign-in changed; `loginId` and `error` close a Connect that started it.
public struct MarketConnectionChange: Hashable, Sendable, Decodable {
  public var serverId: String
  public var connection: MarketConnection
  public var loginId: String?
  public var error: String?

  /// The change in a host's event, or nil for another kind.
  public init?(event: JSONValue) {
    guard event["type"]?.stringValue == "market.connectionChanged",
      let change = try? event.decode(as: MarketConnectionChange.self)
    else { return nil }
    self = change
  }
}
