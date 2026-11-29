import Foundation

// Kettu's plugins as the agent host speaks them (`src/shared/plugins.ts`): packages in the Agent
// Plugins format, installed once on the host, whose items every agent can use. A shape keeps what
// a later host adds out of the way by reading only the fields it knows, and a list a host leaves
// out reads as empty.

/// Where a plugin comes from.
public enum PluginSource: Hashable, Sendable, Codable {
  /// A folder on the host with a plugin.json, added in development; never added from a phone.
  case local(path: String)
  /// A repository or one folder in it, on github.com.
  case github(url: String)
  /// A listing of the Kettu Marketplace, at its current version.
  case kettu(id: String)

  private enum Keys: String, CodingKey { case kind, path, url, id }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .kind) {
    case "github": self = .github(url: try c.decode(String.self, forKey: .url))
    case "kettu": self = .kettu(id: try c.decode(String.self, forKey: .id))
    default: self = .local(path: try c.decodeIfPresent(String.self, forKey: .path) ?? "")
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    switch self {
    case .local(let path):
      try c.encode("local", forKey: .kind)
      try c.encode(path, forKey: .path)
    case .github(let url):
      try c.encode("github", forKey: .kind)
      try c.encode(url, forKey: .url)
    case .kettu(let id):
      try c.encode("kettu", forKey: .kind)
      try c.encode(id, forKey: .id)
    }
  }
}

/// One item of a `sh.kettu/` subfolder: a command, role, theme, template or Workflow.
public struct PluginItem: Hashable, Sendable, Codable {
  public var name: String
  public var title: String?
  public var description: String
  public var path: String

  public init(name: String, title: String? = nil, description: String = "", path: String = "") {
    self.name = name
    self.title = title
    self.description = description
    self.path = path
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decode(String.self, forKey: .name)
    title = try c.decodeIfPresent(String.self, forKey: .title)
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
  }
}

public struct PluginSkill: Hashable, Sendable, Codable {
  public var name: String
  public var description: String
  public var path: String

  public init(name: String, description: String = "", path: String = "") {
    self.name = name
    self.description = description
    self.path = path
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decode(String.self, forKey: .name)
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
  }
}

/// An MCP server of the package's `mcp.json`.
public struct PluginServer: Hashable, Sendable, Codable {
  public var name: String
  /// `stdio`, `streamable-http` or `sse`.
  public var type: String
  /// The command line or URL it runs, as the package writes it.
  public var runs: String

  public init(name: String, type: String, runs: String) {
    self.name = name
    self.type = type
    self.runs = runs
  }

  public var isRemote: Bool { type != "stdio" }

  /// A remote server's host name, which is where it connects; the whole line for a command.
  public var place: String {
    guard isRemote, let host = URL(string: runs)?.host else { return runs }
    return host
  }
}

/// A setting a plugin declares, drawn on its page and listed with the host's settings.
public struct PluginSetting: Hashable, Sendable, Codable, Identifiable {
  public struct Option: Hashable, Sendable, Codable {
    public var value: String
    public var title: String
  }

  public var key: String
  /// `boolean`, `string`, `select` or `secret`.
  public var type: String
  public var title: String
  public var description: String?
  public var `default`: JSONValue?
  public var options: [Option]?

  public var id: String { key }
  public var isSecret: Bool { type == "secret" }
  /// What it holds before the user sets it, when the plugin names one.
  public var defaultValue: PluginSettingValue? { PluginSettingValue(json: `default`) }
}

/// What a plugin's setting holds, as the host reports and takes it.
public enum PluginSettingValue: Hashable, Sendable {
  case bool(Bool)
  case text(String)

  public var json: JSONValue {
    switch self {
    case .bool(let value): .bool(value)
    case .text(let value): .string(value)
    }
  }

  init?(json: JSONValue?) {
    switch json {
    case .bool(let value)?: self = .bool(value)
    case .string(let value)?: self = .text(value)
    default: return nil
    }
  }
}

/// A tool the plugin's script gives agents.
public struct PluginTool: Hashable, Sendable, Codable {
  public var name: String
  public var description: String
}

/// A view a plugin declares; the phone draws none of them yet, the side panel's panes included.
public struct PluginViewDecl: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  /// `list`, `detail`, `form` or `actions`.
  public var kind: String
  public var title: [String: String]
  public var pane: Bool?
}

/// A source of items for the composer's `@` menu.
public struct PluginMentionDecl: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  /// By language tag, such as `en` and `zh-CN`.
  public var title: [String: String]
  public var icon: String?
}

/// A kind of link in replies a plugin draws as a reference.
public struct PluginLinkDecl: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  /// Patterns of the form `https://host/path`.
  public var patterns: [String]
  public var icon: String?
}

/// A plugin's texts by language tag, in the language shown, else English, else the package's own.
public enum PluginText {
  public static func pick(_ texts: [String: String], own: String, locale: String) -> String {
    let short = locale.split(separator: "-").first.map(String.init) ?? locale
    return texts[locale] ?? texts[short] ?? texts["en"] ?? own
  }
}

/// What a package holds and would run, read without installing or running any of it.
public struct PluginContents: Hashable, Sendable, Codable {
  public var name: String
  public var title: String
  public var description: String
  public var version: String?
  public var author: String?
  public var homepage: String?
  public var repository: String?
  public var license: String?
  public var titles: [String: String]
  public var descriptions: [String: String]
  /// The Kettu versions the package says it supports, as a semver range.
  public var kettu: String?
  /// The icon as a data URL.
  public var icon: String?
  public var skills: [PluginSkill]
  public var servers: [PluginServer]
  public var commands: [PluginItem]
  public var roles: [PluginItem]
  public var workflows: [PluginItem]
  public var themes: [PluginItem]
  public var templates: [PluginItem]
  /// The script's file and the plugin API version it asks for; nil without a script.
  public var script: Script?
  /// What the script asks for, as declared.
  public var permissions: [String]
  public var settings: [PluginSetting]
  public var tools: [PluginTool]
  public var views: [PluginViewDecl]
  public var mentions: [PluginMentionDecl]
  public var links: [PluginLinkDecl]
  /// Portable hooks in the package, which never run in Kettu.
  public var hooks: Bool
  /// What was reported and left out.
  public var warnings: [String]

  public struct Script: Hashable, Sendable, Codable {
    public var entry: String
    public var api: Int
  }

  public init(
    name: String, title: String, description: String = "", version: String? = nil, author: String? = nil,
    homepage: String? = nil, repository: String? = nil, license: String? = nil, titles: [String: String] = [:],
    descriptions: [String: String] = [:], kettu: String? = nil, icon: String? = nil, skills: [PluginSkill] = [],
    servers: [PluginServer] = [], commands: [PluginItem] = [], roles: [PluginItem] = [],
    workflows: [PluginItem] = [], themes: [PluginItem] = [], templates: [PluginItem] = [], script: Script? = nil,
    permissions: [String] = [], settings: [PluginSetting] = [], tools: [PluginTool] = [],
    views: [PluginViewDecl] = [], mentions: [PluginMentionDecl] = [], links: [PluginLinkDecl] = [],
    hooks: Bool = false, warnings: [String] = []
  ) {
    self.name = name
    self.title = title
    self.description = description
    self.version = version
    self.author = author
    self.homepage = homepage
    self.repository = repository
    self.license = license
    self.titles = titles
    self.descriptions = descriptions
    self.kettu = kettu
    self.icon = icon
    self.skills = skills
    self.servers = servers
    self.commands = commands
    self.roles = roles
    self.workflows = workflows
    self.themes = themes
    self.templates = templates
    self.script = script
    self.permissions = permissions
    self.settings = settings
    self.tools = tools
    self.views = views
    self.mentions = mentions
    self.links = links
    self.hooks = hooks
    self.warnings = warnings
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decode(String.self, forKey: .name)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? name
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    version = try c.decodeIfPresent(String.self, forKey: .version)
    author = try c.decodeIfPresent(String.self, forKey: .author)
    homepage = try c.decodeIfPresent(String.self, forKey: .homepage)
    repository = try c.decodeIfPresent(String.self, forKey: .repository)
    license = try c.decodeIfPresent(String.self, forKey: .license)
    titles = try c.decodeIfPresent([String: String].self, forKey: .titles) ?? [:]
    descriptions = try c.decodeIfPresent([String: String].self, forKey: .descriptions) ?? [:]
    kettu = try c.decodeIfPresent(String.self, forKey: .kettu)
    icon = try c.decodeIfPresent(String.self, forKey: .icon)
    skills = try c.decodeIfPresent([PluginSkill].self, forKey: .skills) ?? []
    servers = try c.decodeIfPresent([PluginServer].self, forKey: .servers) ?? []
    commands = try c.decodeIfPresent([PluginItem].self, forKey: .commands) ?? []
    roles = try c.decodeIfPresent([PluginItem].self, forKey: .roles) ?? []
    workflows = try c.decodeIfPresent([PluginItem].self, forKey: .workflows) ?? []
    themes = try c.decodeIfPresent([PluginItem].self, forKey: .themes) ?? []
    templates = try c.decodeIfPresent([PluginItem].self, forKey: .templates) ?? []
    script = try c.decodeIfPresent(Script.self, forKey: .script)
    permissions = try c.decodeIfPresent([String].self, forKey: .permissions) ?? []
    settings = try c.decodeIfPresent([PluginSetting].self, forKey: .settings) ?? []
    tools = try c.decodeIfPresent([PluginTool].self, forKey: .tools) ?? []
    views = try c.decodeIfPresent([PluginViewDecl].self, forKey: .views) ?? []
    mentions = try c.decodeIfPresent([PluginMentionDecl].self, forKey: .mentions) ?? []
    links = try c.decodeIfPresent([PluginLinkDecl].self, forKey: .links) ?? []
    hooks = try c.decodeIfPresent(Bool.self, forKey: .hooks) ?? false
    warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
  }

  public func shownTitle(locale: String) -> String { PluginText.pick(titles, own: title, locale: locale) }
  public func shownDescription(locale: String) -> String {
    PluginText.pick(descriptions, own: description, locale: locale)
  }

  /// How many items the package holds.
  public var itemCount: Int {
    skills.count + servers.count + commands.count + roles.count + workflows.count + themes.count + templates.count
  }

  /// The tags of what the package holds, in the order its page lists them.
  public var tags: [PluginTag] {
    var tags: [PluginTag] = []
    func add(_ kind: PluginTag.Kind, _ count: Int, name: String? = nil) {
      if count > 0 { tags.append(PluginTag(kind: kind, count: count, name: name)) }
    }
    add(.skill, skills.count)
    add(.server, servers.count, name: servers.count == 1 ? servers[0].name : nil)
    add(.command, commands.count)
    add(.role, roles.count)
    add(.workflow, workflows.count)
    add(.theme, themes.count)
    add(.template, templates.count)
    if script != nil { tags.append(PluginTag(kind: .script, count: 1, name: nil)) }
    return tags
  }
}

/// A small tag under a plugin's line: how many it holds of a kind, or that it runs a script.
public struct PluginTag: Hashable, Sendable, Identifiable {
  public enum Kind: String, Sendable, CaseIterable {
    case skill, server, command, role, workflow, theme, template, script
  }

  public var kind: Kind
  public var count: Int
  /// The one MCP server's name.
  public var name: String?

  public var id: Kind { kind }

  /// The tags of what a listing's publisher check says its version holds, before anything is
  /// downloaded: groups named `skills`, `servers`, `commands`, `roles`, `workflows`, `themes` and
  /// `templates`, and `script` when it runs one.
  public static func of(adds: [MarketPublishEntry.Adds]?) -> [PluginTag] {
    let groups: [(String, Kind)] = [
      ("skills", .skill), ("servers", .server), ("commands", .command), ("roles", .role),
      ("workflows", .workflow), ("themes", .theme), ("templates", .template),
    ]
    var tags: [PluginTag] = []
    for (label, kind) in groups {
      let items = (adds ?? []).filter { $0.label == label }.flatMap(\.items)
      if !items.isEmpty {
        tags.append(
          PluginTag(kind: kind, count: items.count, name: kind == .server && items.count == 1 ? items[0] : nil))
      }
    }
    if (adds ?? []).contains(where: { $0.label == "script" }) {
      tags.append(PluginTag(kind: .script, count: 1, name: nil))
    }
    return tags
  }
}

/// A newer version that waits for the user, since it adds a script or asks for more.
public struct PluginHeldUpdate: Hashable, Sendable, Codable {
  public var version: String?
  public var revision: String
  public var script: Bool
  /// What it asks for that the installed version does not have.
  public var permissions: [String]
  /// Every permission it declares; absent from older hosts.
  public var declared: [String]?
  public var foundAt: Double

  /// What the installed version asks for too, which the update keeps.
  public var unchanged: [String] { (declared ?? []).filter { !permissions.contains($0) } }
}

/// A plugin installed on the host.
public struct InstalledKettuPlugin: Hashable, Sendable, Codable, Identifiable {
  public struct Kept: Hashable, Sendable, Codable {
    public var skills: [String]
    public var servers: [String]
    public var workflows: [String]
  }

  public struct Previous: Hashable, Sendable, Codable {
    public var version: String?
    public var revision: String?
  }

  public var id: String
  public var source: PluginSource
  /// Added from a folder: only on that host.
  public var development: Bool
  public var enabled: Bool
  public var installedAt: Double
  public var updatedAt: Double
  public var revision: String?
  /// For a listing: `@<publisher>/<slug>`.
  public var origin: String?
  public var contents: PluginContents
  public var kept: Kept
  public var previous: Previous?
  public var held: PluginHeldUpdate?
  public var updateError: String?
  /// What each declared setting but a secret holds now; absent from older hosts.
  public var values: [String: JSONValue]?
  /// The secrets that are set, by key, never their values; absent from older hosts.
  public var secretsSet: [String]?
  /// `active` while its script is loaded, `idle` until something wakes it, `disabled` after
  /// crashing too often; nil without a script or while the plugin is off.
  public var scriptState: String?

  public func setting(_ key: String) -> PluginSettingValue? { PluginSettingValue(json: values?[key]) }
  public func secretIsSet(_ key: String) -> Bool { secretsSet?.contains(key) ?? false }
}

/// An inspected package waiting for the user's answer; nothing of it is installed or has run.
public struct PluginPlan: Hashable, Sendable, Codable {
  /// Names the held package for install or discard.
  public var token: String
  public var source: PluginSource
  public var contents: PluginContents
  /// The installed plugin this would replace, when the source is installed already.
  public var replaces: String?
  /// Why it cannot be installed as it is; Install stays off.
  public var blocked: String?
}

/// How much a permission lets a script do; the high ones show in red.
public enum PluginRisk: Int, Hashable, Sendable, Comparable {
  case normal, caution, high

  public static func < (a: PluginRisk, b: PluginRisk) -> Bool { a.rawValue < b.rawValue }
}

/// One thing a script may ask for, read from the manifest's word for it.
public struct PluginPermission: Hashable, Sendable, Identifiable {
  public enum Kind: String, Sendable {
    case sessionsSummary = "sessions.summary"
    case tools
    case promptAttach = "prompt.attach"
    case requestsCheck = "requests.check"
    case sessionsContent = "sessions.content"
    case requestsAnswer = "requests.answer"
    case sessionsStart = "sessions.start"
    case network
    /// A word this version does not know, which a later host may add.
    case other
  }

  public var raw: String
  public var kind: Kind
  /// For a network permission, the domain without a leading `*.`.
  public var domain: String?
  /// For a network permission, every subdomain of the domain.
  public var subdomains: Bool

  public var id: String { raw }

  public init(_ raw: String) {
    self.raw = raw
    if raw.hasPrefix("network:") {
      var domain = String(raw.dropFirst("network:".count))
      subdomains = domain.hasPrefix("*.")
      if subdomains { domain.removeFirst(2) }
      self.domain = domain
      kind = .network
    } else {
      kind = Kind(rawValue: raw) ?? .other
      domain = nil
      subdomains = false
    }
  }

  public var risk: PluginRisk {
    switch kind {
    case .promptAttach, .requestsCheck: .caution
    case .sessionsContent, .requestsAnswer, .sessionsStart: .high
    default: .normal
    }
  }

  /// The permissions as the consent lists them, the ones that ask for most last.
  public static func listed(_ raws: [String]) -> [PluginPermission] {
    raws.map(PluginPermission.init).enumerated().sorted {
      $0.element.risk == $1.element.risk ? $0.offset < $1.offset : $0.element.risk < $1.element.risk
    }.map(\.element)
  }
}
