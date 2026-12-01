import Foundation

// Domain models for Kettu Bots: persistent cross-computer coordinators, origami/monogram/image
// avatars, cross-computer targets, plugin-provided external channels, dispatch ledger requests,
// and thread entries. Field names match the host JSON contract; timestamps are milliseconds since 1970.

/// Flagship origami animal presets for Bot avatars (never reusing agent vendor logos).
public enum BotAvatarPreset: Hashable, Sendable, Codable {
  case architect
  case owl
  case sentinel
  case scribe
  case courier
  case compass
  case anvil
  case spark
  case other(String)

  public static let allPresets: [BotAvatarPreset] = [
    .architect, .owl, .sentinel, .scribe, .courier, .compass, .anvil, .spark,
  ]

  public var rawValue: String {
    switch self {
    case .architect: "architect"
    case .owl: "owl"
    case .sentinel: "sentinel"
    case .scribe: "scribe"
    case .courier: "courier"
    case .compass: "compass"
    case .anvil: "anvil"
    case .spark: "spark"
    case .other(let value): value
    }
  }

  /// Asset Catalog image name for the bundled origami animal illustration.
  public var assetName: String {
    "BotAvatar-\(animalName)"
  }

  /// Bundled origami animal file basename corresponding to each preset.
  public var animalName: String {
    switch self {
    case .architect: "fox"
    case .owl: "owl"
    case .sentinel: "penguin"
    case .scribe: "bear"
    case .courier: "rabbit"
    case .compass: "shiba"
    case .anvil: "cat"
    case .spark: "koala"
    case .other: "fox"
    }
  }

  public init(rawValue: String) {
    switch rawValue {
    case "architect": self = .architect
    case "owl": self = .owl
    case "sentinel": self = .sentinel
    case "scribe": self = .scribe
    case "courier": self = .courier
    case "compass": self = .compass
    case "anvil": self = .anvil
    case "spark": self = .spark
    default: self = .other(rawValue)
    }
  }

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// Curated background palettes shared by preset and monogram Bot avatars.
public enum BotAvatarPalette: String, Codable, Hashable, Sendable, CaseIterable {
  case fox, slate, sage, indigo, amber, rose, cyan, plum

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self = BotAvatarPalette(rawValue: value) ?? .fox
  }
}

/// Bot avatar descriptor: bundled origami preset, monogram tile, or custom uploaded image.
public enum BotAvatar: Codable, Hashable, Sendable {
  public struct Crop: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var scale: Double

    public init(x: Double, y: Double, scale: Double) {
      self.x = x
      self.y = y
      self.scale = scale
    }
  }

  case preset(preset: BotAvatarPreset, palette: BotAvatarPalette)
  case monogram(text: String, palette: BotAvatarPalette)
  case image(file: String, crop: Crop?)

  enum CodingKeys: String, CodingKey {
    case kind, preset, palette, text, file, crop
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "preset"
    switch kind {
    case "monogram":
      let text = try c.decodeIfPresent(String.self, forKey: .text) ?? "B"
      let palette = try c.decodeIfPresent(BotAvatarPalette.self, forKey: .palette) ?? .fox
      self = .monogram(text: text, palette: palette)
    case "image":
      let file = try c.decodeIfPresent(String.self, forKey: .file) ?? ""
      let crop = try c.decodeIfPresent(Crop.self, forKey: .crop)
      self = .image(file: file, crop: crop)
    default:
      let preset = try c.decodeIfPresent(BotAvatarPreset.self, forKey: .preset) ?? .architect
      let palette = try c.decodeIfPresent(BotAvatarPalette.self, forKey: .palette) ?? .fox
      self = .preset(preset: preset, palette: palette)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .preset(let preset, let palette):
      try c.encode("preset", forKey: .kind)
      try c.encode(preset, forKey: .preset)
      try c.encode(palette, forKey: .palette)
    case .monogram(let text, let palette):
      try c.encode("monogram", forKey: .kind)
      try c.encode(text, forKey: .text)
      try c.encode(palette, forKey: .palette)
    case .image(let file, let crop):
      try c.encode("image", forKey: .kind)
      try c.encode(file, forKey: .file)
      try c.encodeIfPresent(crop, forKey: .crop)
    }
  }
}

/// Aggregate visual status of a Bot, prioritized as needs_you > running > paused > idle.
public enum BotStatus: String, Codable, Hashable, Sendable {
  case needsYou = "needs_you"
  case running
  case paused
  case idle

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self = BotStatus(rawValue: value) ?? .idle
  }
}

/// Live adapter connection state for a plugin-provided Bot channel.
public enum BotChannelConnectionState: String, Codable, Hashable, Sendable {
  case off
  case connecting
  case connected
  case reconnecting
  case error

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self = BotChannelConnectionState(rawValue: value) ?? .off
  }
}

/// Active 6-digit owner pairing code generated for a channel on the Home Host.
public struct BotPairingCode: Codable, Hashable, Sendable {
  public var code: String
  public var expiresAt: Double

  public init(code: String, expiresAt: Double) {
    self.code = code
    self.expiresAt = expiresAt
  }
}

/// Per-Bot lightweight binding to an installed plugin Bot channel (`plugin:<pluginId>:<channelId>`).
public struct BotChannelBinding: Codable, Hashable, Sendable {
  public var enabled: Bool
  /// Optional reply strategy override ("review_first" | "auto" | "kettu_only" | "summary" | "full").
  public var replyMode: String?
  /// Optional routing scopes matched by the channel (e.g. `owner/repo`).
  public var scope: [String]?

  public init(enabled: Bool = false, replyMode: String? = nil, scope: [String]? = nil) {
    self.enabled = enabled
    self.replyMode = replyMode
    self.scope = scope
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    replyMode = try c.decodeIfPresent(String.self, forKey: .replyMode)
    scope = try c.decodeIfPresent([String].self, forKey: .scope)
  }
}

/// Per-Bot channel bindings keyed by `plugin:<pluginId>:<channelId>` (zero plaintext secrets).
public typealias BotChannelsConfig = [String: BotChannelBinding]

/// Host-level shared configuration for one plugin Bot channel (persisted once across all Bots).
public struct BotChannelConfig: Codable, Hashable, Sendable {
  public var enabled: Bool
  /// Default Bot receiving messages that omit an explicit `@handle` or `/handle`.
  public var defaultBotId: String?
  /// Authorized owner sender IDs paired via 6-digit `/pair <code>`.
  public var ownerIds: [String]
  /// Whether group/topic mentions are accepted (always isolated from main chat).
  public var allowGroupMention: Bool
  /// Optional allowlist of group/room chat IDs.
  public var allowedChatIds: [String]

  public static let standard = BotChannelConfig(
    enabled: false, defaultBotId: nil, ownerIds: [], allowGroupMention: false, allowedChatIds: [])

  public init(
    enabled: Bool = false, defaultBotId: String? = nil, ownerIds: [String] = [],
    allowGroupMention: Bool = false, allowedChatIds: [String] = []
  ) {
    self.enabled = enabled
    self.defaultBotId = defaultBotId
    self.ownerIds = ownerIds
    self.allowGroupMention = allowGroupMention
    self.allowedChatIds = allowedChatIds
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    defaultBotId = try c.decodeIfPresent(String.self, forKey: .defaultBotId)
    ownerIds = try c.decodeIfPresent([String].self, forKey: .ownerIds) ?? []
    allowGroupMention = try c.decodeIfPresent(Bool.self, forKey: .allowGroupMention) ?? false
    allowedChatIds = try c.decodeIfPresent([String].self, forKey: .allowedChatIds) ?? []
  }
}

/// Capability flags declared by an installed plugin Bot channel.
public struct BotChannelCapabilities: Codable, Hashable, Sendable {
  public var direct: Bool?
  public var group: Bool?
  public var pairing: Bool?
  public var replyModes: [String]?
  public var scopes: Bool?

  public init(
    direct: Bool? = nil, group: Bool? = nil, pairing: Bool? = nil, replyModes: [String]? = nil,
    scopes: Bool? = nil
  ) {
    self.direct = direct
    self.group = group
    self.pairing = pairing
    self.replyModes = replyModes
    self.scopes = scopes
  }
}

/// Live snapshot of an installed Bot channel plugin broadcast to desktop and mobile clients.
public struct BotChannelView: Codable, Hashable, Sendable, Identifiable {
  /// Global channel key: `plugin:<pluginId>:<channelId>`.
  public var channelKey: String
  public var pluginId: String
  public var pluginName: String
  public var pluginTitle: String
  public var pluginIcon: String?
  public var channelId: String
  /// Localized title map keyed by language tag (`en`, `zh-CN`, etc.).
  public var title: [String: String]
  /// Optional localized description map keyed by language tag.
  public var description: [String: String]?
  /// Short badge text shown on Bot headers and dispatch cards (e.g. TG, FS, GH, API).
  public var shortLabel: String
  public var capabilities: BotChannelCapabilities
  /// Template illustrating how to address a Bot on this channel, e.g. `@{{handle}} <task>`.
  public var howToAsk: String
  /// Required plugin settings not yet configured in the plugin's settings page.
  public var missingRequiredSettings: [String]
  public var config: BotChannelConfig
  public var state: BotChannelConnectionState
  public var detail: String?
  public var connectedAt: Double?
  public var pairingCode: BotPairingCode?

  public var id: String { channelKey }

  public init(
    channelKey: String, pluginId: String, pluginName: String = "", pluginTitle: String = "",
    pluginIcon: String? = nil, channelId: String, title: [String: String] = [:],
    description: [String: String]? = nil, shortLabel: String = "",
    capabilities: BotChannelCapabilities = BotChannelCapabilities(), howToAsk: String = "@{{handle}} <task>",
    missingRequiredSettings: [String] = [], config: BotChannelConfig = .standard,
    state: BotChannelConnectionState = .off, detail: String? = nil, connectedAt: Double? = nil,
    pairingCode: BotPairingCode? = nil
  ) {
    self.channelKey = channelKey
    self.pluginId = pluginId
    self.pluginName = pluginName
    self.pluginTitle = pluginTitle
    self.pluginIcon = pluginIcon
    self.channelId = channelId
    self.title = title
    self.description = description
    self.shortLabel = shortLabel
    self.capabilities = capabilities
    self.howToAsk = howToAsk
    self.missingRequiredSettings = missingRequiredSettings
    self.config = config
    self.state = state
    self.detail = detail
    self.connectedAt = connectedAt
    self.pairingCode = pairingCode
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    channelKey = try c.decode(String.self, forKey: .channelKey)
    pluginId = try c.decodeIfPresent(String.self, forKey: .pluginId) ?? ""
    pluginName = try c.decodeIfPresent(String.self, forKey: .pluginName) ?? ""
    pluginTitle = try c.decodeIfPresent(String.self, forKey: .pluginTitle) ?? ""
    pluginIcon = try c.decodeIfPresent(String.self, forKey: .pluginIcon)
    channelId = try c.decodeIfPresent(String.self, forKey: .channelId) ?? ""
    title = try c.decodeIfPresent([String: String].self, forKey: .title) ?? [:]
    description = try c.decodeIfPresent([String: String].self, forKey: .description)
    shortLabel = try c.decodeIfPresent(String.self, forKey: .shortLabel) ?? ""
    capabilities = try c.decodeIfPresent(BotChannelCapabilities.self, forKey: .capabilities) ?? BotChannelCapabilities()
    howToAsk = try c.decodeIfPresent(String.self, forKey: .howToAsk) ?? ""
    missingRequiredSettings = try c.decodeIfPresent([String].self, forKey: .missingRequiredSettings) ?? []
    config = try c.decodeIfPresent(BotChannelConfig.self, forKey: .config) ?? .standard
    state = try c.decodeIfPresent(BotChannelConnectionState.self, forKey: .state) ?? .off
    detail = try c.decodeIfPresent(String.self, forKey: .detail)
    connectedAt = try c.decodeIfPresent(Double.self, forKey: .connectedAt)
    pairingCode = try c.decodeIfPresent(BotPairingCode.self, forKey: .pairingCode)
  }

  /// Localized display title for the channel plugin.
  public func shownTitle(locale: String) -> String {
    let fallback = pluginTitle.isEmpty ? (channelId.isEmpty ? channelKey : channelId) : pluginTitle
    return PluginText.pick(title, own: fallback, locale: locale)
  }

  /// Localized description for the channel plugin, if declared.
  public func shownDescription(locale: String) -> String? {
    guard let description, !description.isEmpty else { return nil }
    let picked = PluginText.pick(description, own: "", locale: locale)
    return picked.isEmpty ? nil : picked
  }

  /// Compact badge label for headers and dispatch cards, falling back to the localized title.
  public func badgeLabel(locale: String) -> String {
    let trimmed = shortLabel.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? shownTitle(locale: locale) : trimmed
  }

  /// Formats `howToAsk` by replacing `{{handle}}` placeholders with a concrete Bot handle.
  public func formattedHowToAsk(handle: String) -> String {
    let safeHandle = handle.isEmpty ? "bot" : handle
    return howToAsk.replacingOccurrences(
      of: #"\{\{\s*handle\s*\}\}"#, with: safeHandle, options: .regularExpression)
  }
}

/// Result returned by `bots.channelTest`.
public struct BotChannelTestResult: Codable, Hashable, Sendable {
  public var ok: Bool
  public var label: String?
  public var error: String?

  public init(ok: Bool, label: String? = nil, error: String? = nil) {
    self.ok = ok
    self.label = label
    self.error = error
  }
}

/// Partial update payload for `bots.channelConfigure`.
public struct BotChannelConfigPatch: Hashable, Sendable {
  public var enabled: Bool?
  /// Outer nil omits the field; `.some(nil)` explicitly clears `defaultBotId` to JSON null.
  public var defaultBotId: String??
  public var ownerIds: [String]?
  public var allowGroupMention: Bool?
  public var allowedChatIds: [String]?

  public init(
    enabled: Bool? = nil, defaultBotId: String?? = nil, ownerIds: [String]? = nil,
    allowGroupMention: Bool? = nil, allowedChatIds: [String]? = nil
  ) {
    self.enabled = enabled
    self.defaultBotId = defaultBotId
    self.ownerIds = ownerIds
    self.allowGroupMention = allowGroupMention
    self.allowedChatIds = allowedChatIds
  }

  public var json: JSONValue {
    var obj: JSONObject = [:]
    if let enabled { obj["enabled"] = .bool(enabled) }
    if let defaultBotId { obj["defaultBotId"] = defaultBotId.map(JSONValue.string) ?? .null }
    if let ownerIds { obj["ownerIds"] = .array(ownerIds.map(JSONValue.string)) }
    if let allowGroupMention { obj["allowGroupMention"] = .bool(allowGroupMention) }
    if let allowedChatIds { obj["allowedChatIds"] = .array(allowedChatIds.map(JSONValue.string)) }
    return .object(obj)
  }
}

/// Partial update payload for `bots.channelBind`.
public struct BotChannelBindingPatch: Hashable, Sendable {
  public var enabled: Bool?
  public var replyMode: String?
  public var scope: [String]?

  public init(enabled: Bool? = nil, replyMode: String? = nil, scope: [String]? = nil) {
    self.enabled = enabled
    self.replyMode = replyMode
    self.scope = scope
  }

  public var json: JSONValue {
    var obj: JSONObject = [:]
    if let enabled { obj["enabled"] = .bool(enabled) }
    if let replyMode { obj["replyMode"] = .string(replyMode) }
    if let scope { obj["scope"] = .array(scope.map(JSONValue.string)) }
    return .object(obj)
  }
}

/// Target authorization mode controlling which computers and projects a Bot may dispatch to.
public enum BotTargetMode: Hashable, Sendable, Codable {
  case local
  case selected
  case all
  case other(String)

  public var rawValue: String {
    switch self {
    case .local: "local"
    case .selected: "selected"
    case .all: "all"
    case .other(let value): value
    }
  }

  public init(rawValue: String) {
    switch rawValue {
    case "local": self = .local
    case "selected": self = .selected
    case "all": self = .all
    default: self = .other(rawValue)
    }
  }

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// Per-computer project authorization granularity for explicit Bot host allowlists.
public enum BotHostProjectMode: String, Codable, Hashable, Sendable {
  case allProjects = "all_projects"
  case selectedProjects = "selected_projects"

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self = BotHostProjectMode(rawValue: value) ?? .selectedProjects
  }
}

/// Policy applied when a Bot targets an unauthorized computer or project.
public enum BotUnassignedTargetPolicy: Hashable, Sendable, Codable {
  case ask
  case deny
  case other(String)

  public var rawValue: String {
    switch self {
    case .ask: "ask"
    case .deny: "deny"
    case .other(let value): value
    }
  }

  public init(rawValue: String) {
    switch rawValue {
    case "ask": self = .ask
    case "deny": self = .deny
    default: self = .other(rawValue)
    }
  }

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// Single authorized project entry under a Bot's explicit computer authorization record.
public struct BotAuthorizedProject: Codable, Hashable, Sendable {
  public var path: String
  public var name: String?

  public init(path: String, name: String? = nil) {
    self.path = path
    self.name = name
  }
}

/// Explicit authorization record for one computer (`hostId == nil` refers to the local Home Host).
public struct BotAuthorizedHost: Codable, Hashable, Sendable {
  public var hostId: String?
  public var hostName: String?
  public var projectMode: BotHostProjectMode
  public var projects: [BotAuthorizedProject]

  enum CodingKeys: String, CodingKey {
    case hostId, hostName, projectMode, projects
  }

  public init(
    hostId: String? = nil, hostName: String? = nil, projectMode: BotHostProjectMode,
    projects: [BotAuthorizedProject] = []
  ) {
    self.hostId = hostId
    self.hostName = hostName
    self.projectMode = projectMode
    self.projects = projects
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    hostId = try c.decodeIfPresent(String.self, forKey: .hostId)
    hostName = try c.decodeIfPresent(String.self, forKey: .hostName)
    projectMode = try c.decodeIfPresent(BotHostProjectMode.self, forKey: .projectMode) ?? .selectedProjects
    projects = try c.decodeIfPresent([BotAuthorizedProject].self, forKey: .projects) ?? []
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    if let hostId {
      try c.encode(hostId, forKey: .hostId)
    } else {
      try c.encodeNil(forKey: .hostId)
    }
    try c.encodeIfPresent(hostName, forKey: .hostName)
    try c.encode(projectMode, forKey: .projectMode)
    try c.encode(projects, forKey: .projects)
  }
}

/// Payload for `bots.dispatch` to start or queue a Bot work session on a local or paired computer.
public struct BotDispatchParams: Hashable, Sendable {
  public var botId: String
  /// Nil encodes as JSON `null` to target the Bot's local Home Host.
  public var targetHostId: String?
  public var projectPath: String
  public var title: String
  public var prompt: String
  public var agentId: String?
  /// Outer nil omits `model` (inherits the Bot's configured model); `.some(nil)` encodes JSON `null`.
  public var model: String??
  public var worktree: Bool?
  public var sourceSessionId: String?
  /// Outer nil omits `sourceHostId`; `.some(nil)` encodes JSON `null`.
  public var sourceHostId: String??

  public init(
    botId: String, targetHostId: String? = nil, projectPath: String, title: String, prompt: String,
    agentId: String? = nil, model: String?? = nil, worktree: Bool? = nil, sourceSessionId: String? = nil,
    sourceHostId: String?? = nil
  ) {
    self.botId = botId
    self.targetHostId = targetHostId
    self.projectPath = projectPath
    self.title = title
    self.prompt = prompt
    self.agentId = agentId
    self.model = model
    self.worktree = worktree
    self.sourceSessionId = sourceSessionId
    self.sourceHostId = sourceHostId
  }

  public var json: JSONValue {
    var obj: JSONObject = [
      "botId": .string(botId),
      "targetHostId": targetHostId.map(JSONValue.string) ?? .null,
      "projectPath": .string(projectPath),
      "title": .string(title),
      "prompt": .string(prompt),
    ]
    if let agentId { obj["agentId"] = .string(agentId) }
    if let model { obj["model"] = model.map(JSONValue.string) ?? .null }
    if let worktree { obj["worktree"] = .bool(worktree) }
    if let sourceSessionId { obj["sourceSessionId"] = .string(sourceSessionId) }
    if let sourceHostId { obj["sourceHostId"] = sourceHostId.map(JSONValue.string) ?? .null }
    return .object(obj)
  }
}

/// Single managed project target; nil `hostId` refers to the Bot's local Home Host.
public struct BotTargetRef: Codable, Hashable, Sendable {
  public var hostId: String?
  public var projectPath: String
  public var projectName: String?

  public init(hostId: String? = nil, projectPath: String, projectName: String? = nil) {
    self.hostId = hostId
    self.projectPath = projectPath
    self.projectName = projectName
  }
}

/// Per-Bot configurable runtime guardrails.
public struct BotLimits: Codable, Hashable, Sendable {
  public var maxConcurrent: Int
  public var maxDaily: Int
  public var timeLimitMinutes: Int
  public var maxUnattendedRounds: Int

  public static let standard = BotLimits(
    maxConcurrent: 3, maxDaily: 50, timeLimitMinutes: 60, maxUnattendedRounds: 10)

  public init(
    maxConcurrent: Int = 3, maxDaily: Int = 50, timeLimitMinutes: Int = 60, maxUnattendedRounds: Int = 10
  ) {
    self.maxConcurrent = maxConcurrent
    self.maxDaily = maxDaily
    self.timeLimitMinutes = timeLimitMinutes
    self.maxUnattendedRounds = maxUnattendedRounds
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    maxConcurrent = try c.decodeIfPresent(Int.self, forKey: .maxConcurrent) ?? Self.standard.maxConcurrent
    maxDaily = try c.decodeIfPresent(Int.self, forKey: .maxDaily) ?? Self.standard.maxDaily
    timeLimitMinutes = try c.decodeIfPresent(Int.self, forKey: .timeLimitMinutes) ?? Self.standard.timeLimitMinutes
    maxUnattendedRounds =
      try c.decodeIfPresent(Int.self, forKey: .maxUnattendedRounds) ?? Self.standard.maxUnattendedRounds
  }
}

/// Full Bot view sent by the Home Host, combining configuration, ROLE.md, and live counts.
public struct BotView: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var handle: String
  public var description: String
  public var avatar: BotAvatar
  public var agentId: String
  public var model: String?
  public var effort: String?
  /// Explicit computer and project allowlist sent by newer hosts (source of truth when present).
  public var authorizedHosts: [BotAuthorizedHost]?
  /// Policy when targeting an unauthorized computer or project.
  public var unassignedTargetPolicy: BotUnassignedTargetPolicy?
  /// Legacy target scope mode kept synced for backward compatibility.
  public var targetMode: BotTargetMode?
  public var targets: [BotTargetRef]
  public var scope: PermissionScope
  public var limits: BotLimits
  /// Per-Bot plugin channel bindings keyed by `plugin:<pluginId>:<channelId>`.
  public var channels: BotChannelsConfig?
  public var paused: Bool
  public var mainSessionId: String?
  public var createdAt: Double
  public var updatedAt: Double
  public var roleMarkdown: String
  public var status: BotStatus
  public var activeCount: Int
  public var needsYouCount: Int
  public var pendingHostCount: Int
  public var todayCount: Int
  public var memoryCount: Int
  public var lastActivityAt: Double?

  public init(
    id: String, name: String, handle: String, description: String = "",
    avatar: BotAvatar = .preset(preset: .architect, palette: .fox), agentId: String = "claude-code",
    model: String? = nil, effort: String? = nil, authorizedHosts: [BotAuthorizedHost]? = nil,
    unassignedTargetPolicy: BotUnassignedTargetPolicy? = nil, targetMode: BotTargetMode? = nil,
    targets: [BotTargetRef] = [],
    scope: PermissionScope = .standard, limits: BotLimits = .standard, channels: BotChannelsConfig? = nil,
    paused: Bool = false, mainSessionId: String? = nil, createdAt: Double = 0, updatedAt: Double = 0,
    roleMarkdown: String = "", status: BotStatus = .idle, activeCount: Int = 0, needsYouCount: Int = 0,
    pendingHostCount: Int = 0, todayCount: Int = 0, memoryCount: Int = 0, lastActivityAt: Double? = nil
  ) {
    self.id = id
    self.name = name
    self.handle = handle
    self.description = description
    self.avatar = avatar
    self.agentId = agentId
    self.model = model
    self.effort = effort
    self.authorizedHosts = authorizedHosts
    self.unassignedTargetPolicy = unassignedTargetPolicy
    self.targetMode = targetMode
    self.targets = targets
    self.scope = scope
    self.limits = limits
    self.channels = channels
    self.paused = paused
    self.mainSessionId = mainSessionId
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.roleMarkdown = roleMarkdown
    self.status = status
    self.activeCount = activeCount
    self.needsYouCount = needsYouCount
    self.pendingHostCount = pendingHostCount
    self.todayCount = todayCount
    self.memoryCount = memoryCount
    self.lastActivityAt = lastActivityAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decode(String.self, forKey: .name)
    handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    avatar = try c.decodeIfPresent(BotAvatar.self, forKey: .avatar) ?? .preset(preset: .architect, palette: .fox)
    agentId = try c.decodeIfPresent(String.self, forKey: .agentId) ?? "claude-code"
    model = try c.decodeIfPresent(String.self, forKey: .model)
    effort = try c.decodeIfPresent(String.self, forKey: .effort)
    authorizedHosts = try c.decodeIfPresent([BotAuthorizedHost].self, forKey: .authorizedHosts)
    unassignedTargetPolicy = try c.decodeIfPresent(BotUnassignedTargetPolicy.self, forKey: .unassignedTargetPolicy)
    targetMode = try c.decodeIfPresent(BotTargetMode.self, forKey: .targetMode)
    targets = try c.decodeIfPresent([BotTargetRef].self, forKey: .targets) ?? []
    scope = try c.decodeIfPresent(PermissionScope.self, forKey: .scope) ?? .standard
    limits = try c.decodeIfPresent(BotLimits.self, forKey: .limits) ?? .standard
    // Tolerate legacy host channel maps by decoding per-entry bindings leniently.
    if let rawChannels = try? c.decodeIfPresent([String: JSONValue].self, forKey: .channels) {
      var parsed: BotChannelsConfig = [:]
      for (key, value) in rawChannels where key.hasPrefix("plugin:") {
        if let binding = try? value.decode(as: BotChannelBinding.self) {
          parsed[key] = binding
        }
      }
      channels = parsed
    } else {
      channels = nil
    }
    paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
    mainSessionId = try c.decodeIfPresent(String.self, forKey: .mainSessionId)
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    roleMarkdown = try c.decodeIfPresent(String.self, forKey: .roleMarkdown) ?? ""
    status = try c.decodeIfPresent(BotStatus.self, forKey: .status) ?? (paused ? .paused : .idle)
    activeCount = try c.decodeIfPresent(Int.self, forKey: .activeCount) ?? 0
    needsYouCount = try c.decodeIfPresent(Int.self, forKey: .needsYouCount) ?? 0
    pendingHostCount = try c.decodeIfPresent(Int.self, forKey: .pendingHostCount) ?? 0
    todayCount = try c.decodeIfPresent(Int.self, forKey: .todayCount) ?? 0
    memoryCount = try c.decodeIfPresent(Int.self, forKey: .memoryCount) ?? 0
    lastActivityAt = try c.decodeIfPresent(Double.self, forKey: .lastActivityAt)
  }

  /// Returns this Bot's binding for `channelKey`, if present.
  public func binding(for channelKey: String) -> BotChannelBinding? {
    channels?[channelKey]
  }

  /// Most recent activity timestamp, falling back to `updatedAt`.
  public var sortTimestamp: Double { lastActivityAt ?? updatedAt }

  /// Priority rank for Home ordering: needs-you first, then active/running, then idle, paused last.
  public var homePriority: Int {
    if needsYouCount > 0 || status == .needsYou { return 0 }
    if activeCount > 0 || status == .running { return 1 }
    if !paused { return 2 }
    return 3
  }

  /// Sorts Bots for Home's pinned contacts section: waiting for approval, active, then recent activity.
  public static func homeOrdered(_ bots: [BotView]) -> [BotView] {
    bots.sorted { a, b in
      if a.homePriority != b.homePriority { return a.homePriority < b.homePriority }
      if a.needsYouCount != b.needsYouCount { return a.needsYouCount > b.needsYouCount }
      if a.sortTimestamp != b.sortTimestamp { return a.sortTimestamp > b.sortTimestamp }
      return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
  }
}

/// Payload for creating a new Bot via `bots.create`.
public struct BotDraft: Codable, Hashable, Sendable {
  public var name: String
  public var handle: String?
  public var description: String?
  public var avatar: BotAvatar?
  public var agentId: String
  public var model: String?
  public var effort: String?
  public var authorizedHosts: [BotAuthorizedHost]?
  public var unassignedTargetPolicy: BotUnassignedTargetPolicy?
  public var targetMode: BotTargetMode?
  public var targets: [BotTargetRef]?
  public var scope: PermissionScope?
  public var limits: BotLimits?
  public var channels: BotChannelsConfig?
  public var roleMarkdown: String?

  public init(
    name: String, handle: String? = nil, description: String? = nil, avatar: BotAvatar? = nil,
    agentId: String = "claude-code", model: String? = nil, effort: String? = nil,
    authorizedHosts: [BotAuthorizedHost]? = nil, unassignedTargetPolicy: BotUnassignedTargetPolicy? = nil,
    targetMode: BotTargetMode? = nil, targets: [BotTargetRef]? = nil, scope: PermissionScope? = nil,
    limits: BotLimits? = nil, channels: BotChannelsConfig? = nil, roleMarkdown: String? = nil
  ) {
    self.name = name
    self.handle = handle
    self.description = description
    self.avatar = avatar
    self.agentId = agentId
    self.model = model
    self.effort = effort
    self.authorizedHosts = authorizedHosts
    self.unassignedTargetPolicy = unassignedTargetPolicy
    self.targetMode = targetMode
    self.targets = targets
    self.scope = scope
    self.limits = limits
    self.channels = channels
    self.roleMarkdown = roleMarkdown
  }
}

/// Partial update payload for `bots.update` supporting explicit null clearing for model and effort.
public struct BotChanges: Codable, Hashable, Sendable {
  public var name: String?
  public var handle: String?
  public var description: String?
  public var avatar: BotAvatar?
  public var agentId: String?
  public var model: String?
  public var effort: String?
  /// When true, explicitly encodes `"model": null` to reset to the agent default.
  public var clearModel: Bool
  /// When true, explicitly encodes `"effort": null` to reset to the default effort level.
  public var clearEffort: Bool
  public var authorizedHosts: [BotAuthorizedHost]?
  public var unassignedTargetPolicy: BotUnassignedTargetPolicy?
  public var targetMode: BotTargetMode?
  public var targets: [BotTargetRef]?
  public var scope: PermissionScope?
  public var limits: BotLimits?
  public var channels: BotChannelsConfig?
  public var roleMarkdown: String?
  public var paused: Bool?

  enum CodingKeys: String, CodingKey {
    case name, handle, description, avatar, agentId, model, effort, authorizedHosts, unassignedTargetPolicy,
      targetMode, targets, scope, limits, channels, roleMarkdown, paused
  }

  public init(
    name: String? = nil, handle: String? = nil, description: String? = nil, avatar: BotAvatar? = nil,
    agentId: String? = nil, model: String? = nil, effort: String? = nil, clearModel: Bool = false,
    clearEffort: Bool = false, authorizedHosts: [BotAuthorizedHost]? = nil,
    unassignedTargetPolicy: BotUnassignedTargetPolicy? = nil, targetMode: BotTargetMode? = nil,
    targets: [BotTargetRef]? = nil, scope: PermissionScope? = nil,
    limits: BotLimits? = nil, channels: BotChannelsConfig? = nil, roleMarkdown: String? = nil, paused: Bool? = nil
  ) {
    self.name = name
    self.handle = handle
    self.description = description
    self.avatar = avatar
    self.agentId = agentId
    self.model = model
    self.effort = effort
    self.clearModel = clearModel
    self.clearEffort = clearEffort
    self.authorizedHosts = authorizedHosts
    self.unassignedTargetPolicy = unassignedTargetPolicy
    self.targetMode = targetMode
    self.targets = targets
    self.scope = scope
    self.limits = limits
    self.channels = channels
    self.roleMarkdown = roleMarkdown
    self.paused = paused
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decodeIfPresent(String.self, forKey: .name)
    handle = try c.decodeIfPresent(String.self, forKey: .handle)
    description = try c.decodeIfPresent(String.self, forKey: .description)
    avatar = try c.decodeIfPresent(BotAvatar.self, forKey: .avatar)
    agentId = try c.decodeIfPresent(String.self, forKey: .agentId)
    model = try c.decodeIfPresent(String.self, forKey: .model)
    effort = try c.decodeIfPresent(String.self, forKey: .effort)
    clearModel = (try? c.decodeNil(forKey: .model)) == true && model == nil
    clearEffort = (try? c.decodeNil(forKey: .effort)) == true && effort == nil
    authorizedHosts = try c.decodeIfPresent([BotAuthorizedHost].self, forKey: .authorizedHosts)
    unassignedTargetPolicy = try c.decodeIfPresent(BotUnassignedTargetPolicy.self, forKey: .unassignedTargetPolicy)
    targetMode = try c.decodeIfPresent(BotTargetMode.self, forKey: .targetMode)
    targets = try c.decodeIfPresent([BotTargetRef].self, forKey: .targets)
    scope = try c.decodeIfPresent(PermissionScope.self, forKey: .scope)
    limits = try c.decodeIfPresent(BotLimits.self, forKey: .limits)
    channels = try c.decodeIfPresent(BotChannelsConfig.self, forKey: .channels)
    roleMarkdown = try c.decodeIfPresent(String.self, forKey: .roleMarkdown)
    paused = try c.decodeIfPresent(Bool.self, forKey: .paused)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encodeIfPresent(name, forKey: .name)
    try c.encodeIfPresent(handle, forKey: .handle)
    try c.encodeIfPresent(description, forKey: .description)
    try c.encodeIfPresent(avatar, forKey: .avatar)
    try c.encodeIfPresent(agentId, forKey: .agentId)
    if clearModel {
      try c.encodeNil(forKey: .model)
    } else {
      try c.encodeIfPresent(model, forKey: .model)
    }
    if clearEffort {
      try c.encodeNil(forKey: .effort)
    } else {
      try c.encodeIfPresent(effort, forKey: .effort)
    }
    try c.encodeIfPresent(authorizedHosts, forKey: .authorizedHosts)
    try c.encodeIfPresent(unassignedTargetPolicy, forKey: .unassignedTargetPolicy)
    try c.encodeIfPresent(targetMode, forKey: .targetMode)
    try c.encodeIfPresent(targets, forKey: .targets)
    try c.encodeIfPresent(scope, forKey: .scope)
    try c.encodeIfPresent(limits, forKey: .limits)
    try c.encodeIfPresent(channels, forKey: .channels)
    try c.encodeIfPresent(roleMarkdown, forKey: .roleMarkdown)
    try c.encodeIfPresent(paused, forKey: .paused)
  }
}

/// 跨机目标电脑上的单个托管项目条目。
public struct BotHostProject: Codable, Hashable, Sendable, Identifiable {
  public var path: String
  public var name: String

  public var id: String { path }

  public init(path: String, name: String) {
    self.path = path
    self.name = name
  }
}

/// 跨机目标电脑上可用的 Agent 摘要。
public struct BotHostAgent: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var ready: Bool
  public var mcp: Bool

  public init(id: String, name: String, ready: Bool = true, mcp: Bool = true) {
    self.id = id
    self.name = name
    self.ready = ready
    self.mcp = mcp
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
    ready = try c.decodeIfPresent(Bool.self, forKey: .ready) ?? false
    mcp = try c.decodeIfPresent(Bool.self, forKey: .mcp) ?? false
  }
}

/// 跨机目标电脑的实时负载快照。
public struct BotHostLoad: Codable, Hashable, Sendable {
  public var cpuPct: Double?
  public var memPct: Double?
  public var workingSessions: Int

  public init(cpuPct: Double? = nil, memPct: Double? = nil, workingSessions: Int = 0) {
    self.cpuPct = cpuPct
    self.memPct = memPct
    self.workingSessions = workingSessions
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    cpuPct = try c.decodeIfPresent(Double.self, forKey: .cpuPct)
    memPct = try c.decodeIfPresent(Double.self, forKey: .memPct)
    workingSessions = try c.decodeIfPresent(Int.self, forKey: .workingSessions) ?? 0
  }
}

/// 跨机目标主机与托管项目快照（对应 `bots.listTargets`）。
public struct BotHostTarget: Codable, Hashable, Sendable, Identifiable {
  /// 为 nil 表示 Bot 所在的本地主宿主机（Home Host）。
  public var hostId: String?
  public var name: String
  public var platform: String
  public var online: Bool
  /// JSON 键为 `self`，标识是否为当前主宿主机本身。
  public var isSelf: Bool
  public var projects: [BotHostProject]
  public var agents: [BotHostAgent]
  public var load: BotHostLoad?

  public var id: String { hostId ?? "__self__" }

  enum CodingKeys: String, CodingKey {
    case hostId, name, platform, online
    case isSelf = "self"
    case projects, agents, load
  }

  public init(
    hostId: String? = nil, name: String, platform: String = "darwin", online: Bool = true, isSelf: Bool = false,
    projects: [BotHostProject] = [], agents: [BotHostAgent] = [], load: BotHostLoad? = nil
  ) {
    self.hostId = hostId
    self.name = name
    self.platform = platform
    self.online = online
    self.isSelf = isSelf
    self.projects = projects
    self.agents = agents
    self.load = load
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    hostId = try c.decodeIfPresent(String.self, forKey: .hostId)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? "darwin"
    online = try c.decodeIfPresent(Bool.self, forKey: .online) ?? false
    isSelf = try c.decodeIfPresent(Bool.self, forKey: .isSelf) ?? (hostId == nil)
    projects = try c.decodeIfPresent([BotHostProject].self, forKey: .projects) ?? []
    agents = try c.decodeIfPresent([BotHostAgent].self, forKey: .agents) ?? []
    load = try c.decodeIfPresent(BotHostLoad.self, forKey: .load)
  }
}

/// Bot 专属隔离工作域（`bots/<handle>/workspace`）中的单个文件或子目录条目。
public struct BotWorkspaceEntry: Codable, Hashable, Sendable, Identifiable {
  public enum Kind: String, Codable, Hashable, Sendable {
    case file
    case folder

    public init(from decoder: any Decoder) throws {
      let value = try decoder.singleValueContainer().decode(String.self)
      self = Kind(rawValue: value) ?? .file
    }
  }

  public var name: String
  public var path: String
  public var kind: Kind
  public var size: Int64
  public var itemCount: Int?
  public var updatedAt: Double

  public var id: String { path }

  public init(
    name: String, path: String, kind: Kind, size: Int64 = 0, itemCount: Int? = nil, updatedAt: Double = 0
  ) {
    self.name = name
    self.path = path
    self.kind = kind
    self.size = size
    self.itemCount = itemCount
    self.updatedAt = updatedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decode(String.self, forKey: .name)
    path = try c.decode(String.self, forKey: .path)
    kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .file
    size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
    itemCount = try c.decodeIfPresent(Int.self, forKey: .itemCount)
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
  }
}

/// `bots.workspaceList` 返回的 Bot 工作域目录列表快照。
public struct BotWorkspaceList: Codable, Hashable, Sendable {
  public var botId: String
  public var displayPath: String
  public var currentPath: String
  public var totalBytes: Int64
  public var entries: [BotWorkspaceEntry]

  public static func empty(botId: String, displayPath: String = "", currentPath: String = "") -> BotWorkspaceList {
    BotWorkspaceList(botId: botId, displayPath: displayPath, currentPath: currentPath, totalBytes: 0, entries: [])
  }

  public init(
    botId: String, displayPath: String, currentPath: String, totalBytes: Int64 = 0,
    entries: [BotWorkspaceEntry] = []
  ) {
    self.botId = botId
    self.displayPath = displayPath
    self.currentPath = currentPath
    self.totalBytes = totalBytes
    self.entries = entries
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    botId = try c.decodeIfPresent(String.self, forKey: .botId) ?? ""
    displayPath = try c.decodeIfPresent(String.self, forKey: .displayPath) ?? ""
    currentPath = try c.decodeIfPresent(String.self, forKey: .currentPath) ?? ""
    totalBytes = try c.decodeIfPresent(Int64.self, forKey: .totalBytes) ?? 0
    entries = try c.decodeIfPresent([BotWorkspaceEntry].self, forKey: .entries) ?? []
  }
}

/// `bots.workspaceRead` 返回的工作域文件预览内容。
public struct BotWorkspaceFileContent: Codable, Hashable, Sendable {
  public var path: String
  public var content: String
  public var truncated: Bool
  public var size: Int64
  public var binary: Bool

  public init(path: String, content: String = "", truncated: Bool = false, size: Int64 = 0, binary: Bool = false) {
    self.path = path
    self.content = content
    self.truncated = truncated
    self.size = size
    self.binary = binary
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    path = try c.decode(String.self, forKey: .path)
    content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
    truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
    size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
    binary = try c.decodeIfPresent(Bool.self, forKey: .binary) ?? false
  }
}

/// Lifecycle status of a Bot dispatch or offline pending work request.
public enum BotRequestStatus: Hashable, Sendable, Codable {
  case received
  case queued
  case waitingHost
  case running
  case waitingUser
  case delivered
  case failed
  case cancelled
  case expired
  case other(String)

  public var rawValue: String {
    switch self {
    case .received: "received"
    case .queued: "queued"
    case .waitingHost: "waiting_host"
    case .running: "running"
    case .waitingUser: "waiting_user"
    case .delivered: "delivered"
    case .failed: "failed"
    case .cancelled: "cancelled"
    case .expired: "expired"
    case .other(let value): value
    }
  }

  public init(rawValue: String) {
    switch rawValue {
    case "received": self = .received
    case "queued": self = .queued
    case "waiting_host": self = .waitingHost
    case "running": self = .running
    case "waiting_user": self = .waitingUser
    case "delivered": self = .delivered
    case "failed": self = .failed
    case "cancelled": self = .cancelled
    case "expired": self = .expired
    default: self = .other(rawValue)
    }
  }

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }

  /// True while the request is actively executing or waiting for user approval.
  public var isWorking: Bool {
    switch self {
    case .received, .queued, .running, .waitingUser: true
    default: false
    }
  }

  /// True once the request has reached an end state.
  public var isTerminal: Bool {
    switch self {
    case .delivered, .failed, .cancelled, .expired: true
    default: false
    }
  }
}

/// Trigger origin for a Bot request or external work thread.
public enum BotRequestSourceKind: Hashable, Sendable, Codable {
  case main
  case mention
  case handoff
  case channel
  case routine
  case other(String)

  public var rawValue: String {
    switch self {
    case .main: "main"
    case .mention: "mention"
    case .handoff: "handoff"
    case .channel: "channel"
    case .routine: "routine"
    case .other(let value): value
    }
  }

  public init(rawValue: String) {
    switch rawValue {
    case "main": self = .main
    case "mention": self = .mention
    case "handoff": self = .handoff
    case "channel": self = .channel
    case "routine": self = .routine
    default: self = .other(rawValue)
    }
  }

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }

  /// True when triggered by an external channel plugin or scheduled routine rather than in-app chat.
  public var isExternal: Bool {
    switch self {
    case .channel, .routine: true
    case .other(let value): !value.isEmpty
    default: false
    }
  }
}

/// Provenance metadata attached to a Bot request for UI badges and external reply routing.
public struct BotRequestSource: Codable, Hashable, Sendable {
  public var kind: BotRequestSourceKind
  public var sessionId: String?
  public var hostId: String?
  /// Global plugin channel key (`plugin:<pluginId>:<channelId>`) when `kind == .channel`.
  public var channelKey: String?
  /// Display title of the originating channel plugin.
  public var channelTitle: String?
  /// Short badge text (e.g. TG, FS, GH, API) supplied by the channel plugin.
  public var channelShortLabel: String?
  /// Platform delivery or callback identifier echoed back on reply.
  public var deliveryId: String?
  public var chatId: String?
  public var threadId: String?
  public var messageId: String?
  public var senderLabel: String?
  public var routineId: String?
  public var runId: String?
  public var externalUrl: String?
  public var repliedAt: Double?

  public init(
    kind: BotRequestSourceKind, sessionId: String? = nil, hostId: String? = nil,
    channelKey: String? = nil, channelTitle: String? = nil, channelShortLabel: String? = nil,
    deliveryId: String? = nil, chatId: String? = nil, threadId: String? = nil, messageId: String? = nil,
    senderLabel: String? = nil, routineId: String? = nil, runId: String? = nil, externalUrl: String? = nil,
    repliedAt: Double? = nil
  ) {
    self.kind = kind
    self.sessionId = sessionId
    self.hostId = hostId
    self.channelKey = channelKey
    self.channelTitle = channelTitle
    self.channelShortLabel = channelShortLabel
    self.deliveryId = deliveryId
    self.chatId = chatId
    self.threadId = threadId
    self.messageId = messageId
    self.senderLabel = senderLabel
    self.routineId = routineId
    self.runId = runId
    self.externalUrl = externalUrl
    self.repliedAt = repliedAt
  }

  /// Dynamic badge text for external channel requests: `channelShortLabel ?? channelTitle`.
  public var badgeLabel: String? {
    if let short = channelShortLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !short.isEmpty {
      return short
    }
    if let title = channelTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
      return title
    }
    return nil
  }
}

/// Single dispatched work session or offline pending item tracked in the Home Host ledger.
public struct BotRequest: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var botId: String
  public var title: String
  public var prompt: String
  public var source: BotRequestSource
  public var targetHostId: String?
  public var targetHostName: String
  public var targetPlatform: String
  public var projectPath: String
  public var projectName: String
  public var agentId: String
  public var model: String?
  public var scope: PermissionScope
  public var worktree: Bool
  public var branch: String?
  public var sessionId: String?
  public var status: BotRequestStatus
  public var summary: String?
  public var error: String?
  public var dedupKey: String?
  public var createdAt: Double
  public var updatedAt: Double
  public var startedAt: Double?
  public var endedAt: Double?
  public var archivedAt: Double?

  public init(
    id: String, botId: String, title: String, prompt: String = "",
    source: BotRequestSource = BotRequestSource(kind: .main), targetHostId: String? = nil,
    targetHostName: String = "", targetPlatform: String = "darwin", projectPath: String = "",
    projectName: String = "", agentId: String = "claude-code", model: String? = nil,
    scope: PermissionScope = .standard, worktree: Bool = false, branch: String? = nil, sessionId: String? = nil,
    status: BotRequestStatus = .queued, summary: String? = nil, error: String? = nil, dedupKey: String? = nil,
    createdAt: Double = 0, updatedAt: Double = 0, startedAt: Double? = nil, endedAt: Double? = nil,
    archivedAt: Double? = nil
  ) {
    self.id = id
    self.botId = botId
    self.title = title
    self.prompt = prompt
    self.source = source
    self.targetHostId = targetHostId
    self.targetHostName = targetHostName
    self.targetPlatform = targetPlatform
    self.projectPath = projectPath
    self.projectName = projectName
    self.agentId = agentId
    self.model = model
    self.scope = scope
    self.worktree = worktree
    self.branch = branch
    self.sessionId = sessionId
    self.status = status
    self.summary = summary
    self.error = error
    self.dedupKey = dedupKey
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.archivedAt = archivedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decode(String.self, forKey: .botId)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
    source = try c.decodeIfPresent(BotRequestSource.self, forKey: .source) ?? BotRequestSource(kind: .main)
    targetHostId = try c.decodeIfPresent(String.self, forKey: .targetHostId)
    targetHostName = try c.decodeIfPresent(String.self, forKey: .targetHostName) ?? ""
    targetPlatform = try c.decodeIfPresent(String.self, forKey: .targetPlatform) ?? "darwin"
    projectPath = try c.decodeIfPresent(String.self, forKey: .projectPath) ?? ""
    projectName = try c.decodeIfPresent(String.self, forKey: .projectName) ?? ""
    agentId = try c.decodeIfPresent(String.self, forKey: .agentId) ?? "claude-code"
    model = try c.decodeIfPresent(String.self, forKey: .model)
    scope = try c.decodeIfPresent(PermissionScope.self, forKey: .scope) ?? .standard
    worktree = try c.decodeIfPresent(Bool.self, forKey: .worktree) ?? false
    branch = try c.decodeIfPresent(String.self, forKey: .branch)
    sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId)
    status = try c.decodeIfPresent(BotRequestStatus.self, forKey: .status) ?? .queued
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
    error = try c.decodeIfPresent(String.self, forKey: .error)
    dedupKey = try c.decodeIfPresent(String.self, forKey: .dedupKey)
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    startedAt = try c.decodeIfPresent(Double.self, forKey: .startedAt)
    endedAt = try c.decodeIfPresent(Double.self, forKey: .endedAt)
    archivedAt = try c.decodeIfPresent(Double.self, forKey: .archivedAt)
  }
}

/// Bot ownership metadata carried on `SessionSummary` and `SessionView`.
public struct BotSessionRef: Codable, Hashable, Sendable {
  public enum Role: String, Codable, Hashable, Sendable {
    case main
    case work

    public init(from decoder: any Decoder) throws {
      let value = try decoder.singleValueContainer().decode(String.self)
      self = Role(rawValue: value) ?? .work
    }
  }

  public var botId: String
  public var role: Role
  public var requestId: String?
  public var homeHostId: String?
  public var botName: String?
  public var botHandle: String?
  public var sourceKind: BotRequestSourceKind?

  public init(
    botId: String, role: Role, requestId: String? = nil, homeHostId: String? = nil, botName: String? = nil,
    botHandle: String? = nil, sourceKind: BotRequestSourceKind? = nil
  ) {
    self.botId = botId
    self.role = role
    self.requestId = requestId
    self.homeHostId = homeHostId
    self.botName = botName
    self.botHandle = botHandle
    self.sourceKind = sourceKind
  }
}

/// Response payload for `bots.list`.
public struct BotList: Codable, Hashable, Sendable {
  public var bots: [BotView]
  public var requests: [BotRequest]
  public var channels: [BotChannelView]

  public static let empty = BotList(bots: [], requests: [], channels: [])

  public init(bots: [BotView], requests: [BotRequest], channels: [BotChannelView] = []) {
    self.bots = bots
    self.requests = requests
    self.channels = channels
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    bots = try c.decodeIfPresent([BotView].self, forKey: .bots) ?? []
    requests = try c.decodeIfPresent([BotRequest].self, forKey: .requests) ?? []
    channels = try c.decodeIfPresent([BotChannelView].self, forKey: .channels) ?? []
  }
}

/// Result returned by `bots.sendMain`.
public struct BotSendMainResult: Codable, Hashable, Sendable {
  public var sessionId: String
  public var bot: BotView

  public init(sessionId: String, bot: BotView) {
    self.sessionId = sessionId
    self.bot = bot
  }
}

// MARK: Thread entries

/// Dispatch card inside a Bot's main conversation tracking a local or cross-computer work session.
public struct BotDispatchEntry: Codable, Hashable, Sendable {
  public var id: String
  public var requestId: String
  public var botId: String
  public var title: String
  public var targetHostId: String?
  public var targetHostName: String
  public var targetPlatform: String
  public var projectPath: String
  public var projectName: String
  public var agentId: String
  public var model: String?
  public var branch: String?
  public var scope: PermissionScope
  public var sessionId: String?
  public var status: BotRequestStatus
  public var sourceKind: BotRequestSourceKind?
  public var sourceLabel: String?
  public var repliedAt: Double?
  public var summary: String?
  public var error: String?
  public var after: String?

  public init(
    id: String, requestId: String, botId: String, title: String, targetHostId: String? = nil,
    targetHostName: String = "", targetPlatform: String = "darwin", projectPath: String = "",
    projectName: String = "", agentId: String = "claude-code", model: String? = nil, branch: String? = nil,
    scope: PermissionScope = .standard, sessionId: String? = nil, status: BotRequestStatus = .queued,
    sourceKind: BotRequestSourceKind? = nil, sourceLabel: String? = nil, repliedAt: Double? = nil,
    summary: String? = nil, error: String? = nil, after: String? = nil
  ) {
    self.id = id
    self.requestId = requestId
    self.botId = botId
    self.title = title
    self.targetHostId = targetHostId
    self.targetHostName = targetHostName
    self.targetPlatform = targetPlatform
    self.projectPath = projectPath
    self.projectName = projectName
    self.agentId = agentId
    self.model = model
    self.branch = branch
    self.scope = scope
    self.sessionId = sessionId
    self.status = status
    self.sourceKind = sourceKind
    self.sourceLabel = sourceLabel
    self.repliedAt = repliedAt
    self.summary = summary
    self.error = error
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    requestId = try c.decode(String.self, forKey: .requestId)
    botId = try c.decode(String.self, forKey: .botId)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    targetHostId = try c.decodeIfPresent(String.self, forKey: .targetHostId)
    targetHostName = try c.decodeIfPresent(String.self, forKey: .targetHostName) ?? ""
    targetPlatform = try c.decodeIfPresent(String.self, forKey: .targetPlatform) ?? "darwin"
    projectPath = try c.decodeIfPresent(String.self, forKey: .projectPath) ?? ""
    projectName = try c.decodeIfPresent(String.self, forKey: .projectName) ?? ""
    agentId = try c.decodeIfPresent(String.self, forKey: .agentId) ?? "claude-code"
    model = try c.decodeIfPresent(String.self, forKey: .model)
    branch = try c.decodeIfPresent(String.self, forKey: .branch)
    scope = try c.decodeIfPresent(PermissionScope.self, forKey: .scope) ?? .standard
    sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId)
    status = try c.decodeIfPresent(BotRequestStatus.self, forKey: .status) ?? .queued
    sourceKind = try c.decodeIfPresent(BotRequestSourceKind.self, forKey: .sourceKind)
    sourceLabel = try c.decodeIfPresent(String.self, forKey: .sourceLabel)
    repliedAt = try c.decodeIfPresent(Double.self, forKey: .repliedAt)
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
    error = try c.decodeIfPresent(String.self, forKey: .error)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}

/// Inline row inside a normal session showing an @Bot handoff and its outcome summary.
public struct BotHandoffEntry: Codable, Hashable, Sendable {
  public enum Status: String, Codable, Hashable, Sendable {
    case sent
    case completed
    case failed

    public init(from decoder: any Decoder) throws {
      let value = try decoder.singleValueContainer().decode(String.self)
      self = Status(rawValue: value) ?? .sent
    }
  }

  public var id: String
  public var botId: String
  public var botName: String
  public var botHandle: String
  public var botSessionId: String?
  public var prompt: String
  public var status: Status
  public var summary: String?
  public var after: String?

  public init(
    id: String, botId: String, botName: String, botHandle: String, botSessionId: String? = nil,
    prompt: String = "", status: Status = .sent, summary: String? = nil, after: String? = nil
  ) {
    self.id = id
    self.botId = botId
    self.botName = botName
    self.botHandle = botHandle
    self.botSessionId = botSessionId
    self.prompt = prompt
    self.status = status
    self.summary = summary
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decode(String.self, forKey: .botId)
    botName = try c.decodeIfPresent(String.self, forKey: .botName) ?? ""
    botHandle = try c.decodeIfPresent(String.self, forKey: .botHandle) ?? ""
    botSessionId = try c.decodeIfPresent(String.self, forKey: .botSessionId)
    prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
    status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .sent
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}

/// Confirmation card proposed by an agent to create, update, or delete a Bot or edit ROLE.md.
public struct BotChangeEntry: Decodable, Hashable, Sendable {
  public enum Action: String, Codable, Hashable, Sendable {
    case create
    case update
    case delete
    case roleEdit = "role_edit"
  }

  public enum Decision: String, Hashable, Sendable {
    case confirm
    case decline
  }

  public struct CardFields: Codable, Hashable, Sendable {
    public var name: String
    public var handle: String
    public var description: String
    public var avatar: BotAvatar
    public var agentId: String
    public var model: String?
    public var effort: String?
    public var targets: [BotTargetRef]
    public var scope: PermissionScope
    public var limits: BotLimits
    public var roleMarkdown: String?
    public var keepSessions: Bool?

    public init(
      name: String, handle: String, description: String = "",
      avatar: BotAvatar = .preset(preset: .architect, palette: .fox), agentId: String = "claude-code",
      model: String? = nil, effort: String? = nil, targets: [BotTargetRef] = [],
      scope: PermissionScope = .standard, limits: BotLimits = .standard, roleMarkdown: String? = nil,
      keepSessions: Bool? = nil
    ) {
      self.name = name
      self.handle = handle
      self.description = description
      self.avatar = avatar
      self.agentId = agentId
      self.model = model
      self.effort = effort
      self.targets = targets
      self.scope = scope
      self.limits = limits
      self.roleMarkdown = roleMarkdown
      self.keepSessions = keepSessions
    }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
      handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
      description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
      avatar = try c.decodeIfPresent(BotAvatar.self, forKey: .avatar) ?? .preset(preset: .architect, palette: .fox)
      agentId = try c.decodeIfPresent(String.self, forKey: .agentId) ?? "claude-code"
      model = try c.decodeIfPresent(String.self, forKey: .model)
      effort = try c.decodeIfPresent(String.self, forKey: .effort)
      targets = try c.decodeIfPresent([BotTargetRef].self, forKey: .targets) ?? []
      scope = try c.decodeIfPresent(PermissionScope.self, forKey: .scope) ?? .standard
      limits = try c.decodeIfPresent(BotLimits.self, forKey: .limits) ?? .standard
      roleMarkdown = try c.decodeIfPresent(String.self, forKey: .roleMarkdown)
      keepSessions = try c.decodeIfPresent(Bool.self, forKey: .keepSessions)
    }
  }

  public enum Outcome: Hashable, Sendable {
    case done(botId: String)
    case declined
    case expired
    case ended
    case failed(message: String)
  }

  public var id: String
  public var action: Action
  public var botId: String?
  public var bot: CardFields
  public var before: CardFields?
  public var sessions: Int?
  public var expiresAt: Double
  public var outcome: Outcome?
  public var device: FromDevice?
  public var after: String?

  enum CodingKeys: String, CodingKey {
    case id, action, botId, bot, before, sessions, expiresAt, outcome, device, after
  }

  public init(
    id: String, action: Action, botId: String? = nil, bot: CardFields, before: CardFields? = nil,
    sessions: Int? = nil, expiresAt: Double = 0, outcome: Outcome? = nil, device: FromDevice? = nil,
    after: String? = nil
  ) {
    self.id = id
    self.action = action
    self.botId = botId
    self.bot = bot
    self.before = before
    self.sessions = sessions
    self.expiresAt = expiresAt
    self.outcome = outcome
    self.device = device
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    action = try c.decode(Action.self, forKey: .action)
    botId = try c.decodeIfPresent(String.self, forKey: .botId)
    bot = try c.decode(CardFields.self, forKey: .bot)
    before = try c.decodeIfPresent(CardFields.self, forKey: .before)
    sessions = try c.decodeIfPresent(Int.self, forKey: .sessions)
    expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt) ?? 0
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
    after = try c.decodeIfPresent(String.self, forKey: .after)
    if let raw = try c.decodeIfPresent(JSONValue.self, forKey: .outcome), raw != .null {
      switch raw["kind"]?.stringValue {
      case "done":
        outcome = .done(botId: raw["botId"]?.stringValue ?? botId ?? "")
      case "declined":
        outcome = .declined
      case "expired":
        outcome = .expired
      case "ended":
        outcome = .ended
      case "failed":
        outcome = .failed(message: raw["message"]?.stringValue ?? "")
      default:
        outcome = nil
      }
    }
  }
}
