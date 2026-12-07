import Foundation

/// An agent's write to Kettu's memory, at its tool call. A project write is done when it appears
/// and `undo` names the record that takes it back, nil once undone; a global write is only
/// proposed, `draft` holding what would be written until the user answers.
public struct MemoryWriteEntry: Codable, Hashable, Sendable {
  public enum Layer: String, Codable, Sendable {
    case global, project, bot

    public init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(String.self)
      self = Layer(rawValue: raw) ?? .project
    }
  }
  public enum Action: String, Codable, Sendable { case remember, update, forget }

  /// A project write is `written`, then `undone` if the user takes it back; a global one is
  /// `proposed` while its card waits, then `accepted` or `declined`.
  public enum Status: String, Codable, Sendable { case written, undone, proposed, accepted, declined }

  public struct Draft: Codable, Hashable, Sendable {
    public var title: String
    public var description: String
    public var body: String
  }

  public var id: String
  public var layer: Layer
  public var action: Action
  /// The entry written; nil for a proposed new global entry until it is accepted.
  public var memoryId: String?
  public var title: String
  public var status: Status
  public var undo: String?
  public var draft: Draft?
  /// The paired device that answered; nil when one of the host's own windows did.
  public var device: FromDevice?
}

/// What a control card's surface is: the session's browser, a device, a terminal or the computer.
public enum ControlSurface: String, Codable, Hashable, Sendable {
  case browser, device, terminal, computer
}

/// An agent asked the user to do a step on a surface that only a person can do: sign in, enter a
/// code, pass a check. Done lets its call go on; Skip tells it the step was not done.
public struct ControlAskEntry: Codable, Hashable, Sendable {
  public enum Step: String, Codable, Sendable {
    case signIn = "sign_in"
    case code, check, other
  }

  /// How it ended: Done or Skip, or `ended` when the turn ended first.
  public enum Outcome: String, Codable, Sendable { case done, skipped, ended }

  /// What a client may answer.
  public enum Answer: String, Codable, Sendable { case done, skipped }

  public var id: String
  public var surface: ControlSurface
  public var step: Step
  /// Where: the page's site, a device's name; nil when the host did not know it.
  public var target: String?
  /// The agent's words for why.
  public var reason: String
  public var outcome: Outcome?
  public var device: FromDevice?
}

/// Where the user took a surface over during the turn: handed back after a while, or paused by
/// their own click in the app the agent used.
public struct ControlNoteEntry: Decodable, Hashable, Sendable {
  public enum Event: Hashable, Sendable {
    case handedBack(durationMs: Double)
    case paused(app: String)
  }

  public var id: String
  public var surface: ControlSurface
  public var event: Event

  enum CodingKeys: String, CodingKey { case id, surface, event, durationMs, app }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    surface = try c.decode(ControlSurface.self, forKey: .surface)
    switch try c.decode(String.self, forKey: .event) {
    case "handed_back": event = .handedBack(durationMs: try c.decode(Double.self, forKey: .durationMs))
    case "paused": event = .paused(app: try c.decode(String.self, forKey: .app))
    default:
      throw DecodingError.dataCorruptedError(forKey: .event, in: c, debugDescription: "An event this app can't draw")
    }
  }
}

/// The hooks a session's folder declares in its own Claude Code settings, which the agent runs
/// only once the user allows them; any client that shows the session can answer.
public struct ProjectHooksEntry: Codable, Hashable, Sendable {
  public struct Hook: Codable, Hashable, Sendable {
    public var event: String
    /// The command or URL it runs.
    public var target: String
  }

  /// What a client may answer: these hooks, every one of the folder's, or none.
  public enum Choice: String, Codable, Hashable, Sendable, CaseIterable {
    case use, all, skip
  }

  /// How the request ended: a client's choice, or `timeout` when none came.
  public enum Answer: String, Codable, Hashable, Sendable {
    case use, all, skip, timeout
  }

  public var id: String
  public var hooks: [Hook]
  public var decision: Answer?
  public var device: FromDevice?
}

/// A problem report the agent drafted for Kettu, which waits for the user to send it: nothing
/// leaves the computer before they do. It does not hold the turn.
public struct ProblemReportEntry: Decodable, Hashable, Sendable {
  /// What became of it: sent with its id, saved as a file, or not sent.
  public enum Outcome: Hashable, Sendable {
    case sent(reportId: String)
    case saved
    case skipped

    var json: JSONValue {
      switch self {
      case .sent(let id): ["kind": "sent", "reportId": .string(id)]
      case .saved: ["kind": "saved"]
      case .skipped: ["kind": "skipped"]
      }
    }

    init(json: JSONValue) throws {
      switch json["kind"]?.stringValue {
      case "sent":
        guard let id = json["reportId"]?.stringValue else { throw ReportOutcomeError() }
        self = .sent(reportId: id)
      case "saved": self = .saved
      case "skipped": self = .skipped
      default: throw ReportOutcomeError()
      }
    }
  }

  public var id: String
  public var title: String
  public var details: String
  public var error: String?
  public var outcome: Outcome?
  public var device: FromDevice?

  enum CodingKeys: String, CodingKey { case id, title, details, error, outcome, device }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    title = try c.decode(String.self, forKey: .title)
    details = try c.decode(String.self, forKey: .details)
    error = try c.decodeIfPresent(String.self, forKey: .error)
    if let raw = try c.decodeIfPresent(JSONValue.self, forKey: .outcome), raw != .null {
      outcome = try Outcome(json: raw)
    }
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
  }
}

private struct ReportOutcomeError: Error {}

/// An agent asked to publish a folder to the Kettu Marketplace, as a new listing or a new version
/// of one, or to unlist one; nothing goes to the service before the user answers.
public struct MarketPublishEntry: Decodable, Hashable, Sendable {
  public enum Action: String, Codable, Sendable { case publish, unlist }

  public enum Visibility: String, Codable, Sendable {
    case everyone = "public"
    case onlyMe = "private"
    case unlisted
  }

  public struct Item: Codable, Hashable, Sendable {
    public var name: String
    public var slug: String
    /// `skill`, `workflow`, `plugin` or `mcp-server`.
    public var kind: String
    public var harness: String?
    public var description: String
  }

  public struct Adds: Codable, Hashable, Sendable {
    public var label: String
    public var items: [String]
  }

  public struct File: Codable, Hashable, Sendable {
    public var path: String
    public var size: Int
  }

  /// A file of a new version against the current one; lines are nil where they were not counted.
  public struct Change: Codable, Hashable, Sendable {
    /// `added`, `changed` or `removed`.
    public var status: String
    public var path: String
    public var added: Int?
    public var removed: Int?
  }

  public struct Problem: Codable, Hashable, Sendable {
    public var path: String?
    public var message: String
  }

  /// What became of it: on its way, done, refused by the service, or not done; a publish not done
  /// is kept as a draft. `held` is a version the service stored and lists only after a review.
  public enum Outcome: Hashable, Sendable {
    case publishing, unlisting
    case published(handle: String, version: String)
    case held(handle: String, version: String)
    case unlisted
    case failed(message: String, problems: [Problem])
    case later, expired, ended, interrupted
  }

  /// What the user answers.
  public enum Decision: String, Sendable { case confirm, later }

  public var id: String
  public var action: Action
  public var item: Item
  /// The listing it is a new version of, or the one to unlist; nil for a new listing.
  public var listingId: String?
  public var version: String?
  public var previous: String?
  /// How many people have the listing.
  public var installs: Int
  public var visibility: Visibility
  /// The agent's notes for the version; once answered, the ones the user sent.
  public var notes: String?
  public var adds: [Adds]
  /// What the install runs: commands and servers' command lines or URLs.
  public var runs: [String]
  /// The file Kettu read what it is from, such as `SKILL.md`.
  public var manifest: String?
  public var folder: String
  public var files: [File]
  public var bytes: Int
  public var changes: [Change]?
  /// The publisher name a first publish suggests; nil once the account has one.
  public var suggestedPublisher: String?
  public var outcome: Outcome?
  public var device: FromDevice?

  /// A new listing, rather than a new version or an unlisting.
  public var isNewListing: Bool { action == .publish && listingId == nil }
  public var isNewVersion: Bool { action == .publish && listingId != nil }

  enum CodingKeys: String, CodingKey {
    case id, action, item, listingId, version, previous, installs, visibility, notes, adds, runs, manifest, folder
    case files, bytes, changes, publisher, outcome, device
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    action = try c.decode(Action.self, forKey: .action)
    item = try c.decode(Item.self, forKey: .item)
    listingId = try c.decodeIfPresent(String.self, forKey: .listingId)
    version = try c.decodeIfPresent(String.self, forKey: .version)
    previous = try c.decodeIfPresent(String.self, forKey: .previous)
    installs = try c.decodeIfPresent(Int.self, forKey: .installs) ?? 0
    visibility = try c.decode(Visibility.self, forKey: .visibility)
    notes = try c.decodeIfPresent(String.self, forKey: .notes)
    adds = try c.decodeIfPresent([Adds].self, forKey: .adds) ?? []
    runs = try c.decodeIfPresent([String].self, forKey: .runs) ?? []
    manifest = try c.decodeIfPresent(String.self, forKey: .manifest)
    folder = try c.decode(String.self, forKey: .folder)
    files = try c.decodeIfPresent([File].self, forKey: .files) ?? []
    bytes = try c.decodeIfPresent(Int.self, forKey: .bytes) ?? 0
    changes = try c.decodeIfPresent([Change].self, forKey: .changes)
    if let publisher = try c.decodeIfPresent(JSONValue.self, forKey: .publisher) {
      suggestedPublisher = publisher["suggested"]?.stringValue
    }
    if let raw = try c.decodeIfPresent(JSONValue.self, forKey: .outcome), raw != .null {
      outcome = try Self.outcome(raw)
    }
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
  }

  private static func outcome(_ json: JSONValue) throws -> Outcome {
    switch json["kind"]?.stringValue {
    case "publishing": return .publishing
    case "unlisting": return .unlisting
    case "published":
      guard let handle = json["handle"]?.stringValue, let version = json["version"]?.stringValue else { break }
      return json["held"]?.boolValue == true
        ? .held(handle: handle, version: version) : .published(handle: handle, version: version)
    case "unlisted": return .unlisted
    case "failed":
      return .failed(
        message: json["message"]?.stringValue ?? "", problems: (try? (json["problems"] ?? []).decode()) ?? [])
    case "later": return .later
    case "expired": return .expired
    case "ended": return .ended
    case "interrupted": return .interrupted
    default: break
    }
    throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "An outcome this app can't draw"))
  }
}

// MARK: MCP server requests

/// An MCP server's request through the agent: a form to fill in, or a page to open. `other` is a
/// kind this version does not know, which the card answers as a plain request.
public enum PendingElicitation: Codable, Hashable, Sendable {
  case form(server: String, message: String, fields: [FormField])
  case url(server: String, message: String, url: String)
  case other

  enum CodingKeys: String, CodingKey { case kind, server, message, fields, url }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decodeIfPresent(String.self, forKey: .kind) {
    case "form":
      self = .form(
        server: try c.decode(String.self, forKey: .server),
        message: try c.decodeIfPresent(String.self, forKey: .message) ?? "",
        fields: try c.decode([FormField].self, forKey: .fields))
    case "url":
      self = .url(
        server: try c.decode(String.self, forKey: .server),
        message: try c.decodeIfPresent(String.self, forKey: .message) ?? "",
        url: try c.decode(String.self, forKey: .url))
    default:
      self = .other
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .form(let server, let message, let fields):
      try c.encode("form", forKey: .kind)
      try c.encode(server, forKey: .server)
      try c.encode(message, forKey: .message)
      try c.encode(fields, forKey: .fields)
    case .url(let server, let message, let url):
      try c.encode("url", forKey: .kind)
      try c.encode(server, forKey: .server)
      try c.encode(message, forKey: .message)
      try c.encode(url, forKey: .url)
    case .other:
      try c.encode("other", forKey: .kind)
    }
  }
}

/// What an answered MCP server request keeps of what it asked, without a form's fields.
public struct AskedElicitation: Codable, Hashable, Sendable {
  public var server: String
  /// `form` or `url`.
  public var kind: String
  public var url: String?
}

/// One choice of a form's field: what is sent, and what the user reads.
public struct FormChoice: Codable, Hashable, Sendable {
  public var value: String
  public var label: String
}

/// One field of an MCP server's form, from its JSON Schema property `key`.
public struct FormField: Codable, Hashable, Sendable {
  public enum Kind: Hashable, Sendable {
    /// `format` is `email`, `uri`, `date` or `date-time` when the server gives one.
    case text(format: String?, minLength: Int?, maxLength: Int?, default: String?)
    case number(integer: Bool, minimum: Double?, maximum: Double?, default: Double?)
    case boolean(default: Bool?)
    case choice([FormChoice], default: String?)
    case choices([FormChoice], minItems: Int?, maxItems: Int?, default: [String]?)
    /// A type this version can't fill in.
    case unsupported(String)
  }

  public var key: String
  public var title: String
  public var description: String?
  public var required: Bool
  public var kind: Kind

  enum CodingKeys: String, CodingKey {
    case key, title, description, required, type, format, minLength, maxLength, integer, minimum, maximum, choices
    case minItems, maxItems
    case defaultValue = "default"
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    key = try c.decode(String.self, forKey: .key)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? key
    description = try c.decodeIfPresent(String.self, forKey: .description)
    required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? false
    let type = try c.decode(String.self, forKey: .type)
    switch type {
    case "text":
      kind = .text(
        format: try c.decodeIfPresent(String.self, forKey: .format),
        minLength: try c.decodeIfPresent(Int.self, forKey: .minLength),
        maxLength: try c.decodeIfPresent(Int.self, forKey: .maxLength),
        default: try c.decodeIfPresent(String.self, forKey: .defaultValue))
    case "number":
      kind = .number(
        integer: try c.decodeIfPresent(Bool.self, forKey: .integer) ?? false,
        minimum: try c.decodeIfPresent(Double.self, forKey: .minimum),
        maximum: try c.decodeIfPresent(Double.self, forKey: .maximum),
        default: try c.decodeIfPresent(Double.self, forKey: .defaultValue))
    case "boolean":
      kind = .boolean(default: try c.decodeIfPresent(Bool.self, forKey: .defaultValue))
    case "choice":
      kind = .choice(
        try c.decode([FormChoice].self, forKey: .choices),
        default: try c.decodeIfPresent(String.self, forKey: .defaultValue))
    case "choices":
      kind = .choices(
        try c.decode([FormChoice].self, forKey: .choices),
        minItems: try c.decodeIfPresent(Int.self, forKey: .minItems),
        maxItems: try c.decodeIfPresent(Int.self, forKey: .maxItems),
        default: try c.decodeIfPresent([String].self, forKey: .defaultValue))
    default:
      kind = .unsupported(type)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(key, forKey: .key)
    try c.encode(title, forKey: .title)
    try c.encodeIfPresent(description, forKey: .description)
    try c.encode(required, forKey: .required)
    switch kind {
    case .text(let format, let minLength, let maxLength, let value):
      try c.encode("text", forKey: .type)
      try c.encodeIfPresent(format, forKey: .format)
      try c.encodeIfPresent(minLength, forKey: .minLength)
      try c.encodeIfPresent(maxLength, forKey: .maxLength)
      try c.encodeIfPresent(value, forKey: .defaultValue)
    case .number(let integer, let minimum, let maximum, let value):
      try c.encode("number", forKey: .type)
      try c.encode(integer, forKey: .integer)
      try c.encodeIfPresent(minimum, forKey: .minimum)
      try c.encodeIfPresent(maximum, forKey: .maximum)
      try c.encodeIfPresent(value, forKey: .defaultValue)
    case .boolean(let value):
      try c.encode("boolean", forKey: .type)
      try c.encodeIfPresent(value, forKey: .defaultValue)
    case .choice(let choices, let value):
      try c.encode("choice", forKey: .type)
      try c.encode(choices, forKey: .choices)
      try c.encodeIfPresent(value, forKey: .defaultValue)
    case .choices(let choices, let minItems, let maxItems, let value):
      try c.encode("choices", forKey: .type)
      try c.encode(choices, forKey: .choices)
      try c.encodeIfPresent(minItems, forKey: .minItems)
      try c.encodeIfPresent(maxItems, forKey: .maxItems)
      try c.encodeIfPresent(value, forKey: .defaultValue)
    case .unsupported(let type):
      try c.encode(type, forKey: .type)
    }
  }
}

/// A value a form sends for one field.
public enum FormValue: Hashable, Sendable {
  case text(String)
  case number(Double)
  case bool(Bool)
  case list([String])

  var json: JSONValue {
    switch self {
    case .text(let text): .string(text)
    // A whole number goes as one, as the host's schema checks an integer field.
    case .number(let number):
      number.rounded() == number && abs(number) < 9e15 ? .int(Int(number)) : .double(number)
    case .bool(let value): .bool(value)
    case .list(let items): .array(items.map(JSONValue.string))
    }
  }
}

/// What an answered form keeps of a field: its title and its value as it read.
public struct AnsweredField: Codable, Hashable, Sendable {
  public var title: String
  public var value: String
}

/// What a client sends to have a problem report name where it came from.
public struct ReportContext: Hashable, Sendable {
  public var sessionId: String?
  public var agentId: String?
  public var error: String?

  public init(sessionId: String?, agentId: String?, error: String?) {
    self.sessionId = sessionId
    self.agentId = agentId
    self.error = error
  }

  var json: JSONValue {
    [
      "sessionId": sessionId.map(JSONValue.string) ?? .null, "agentId": agentId.map(JSONValue.string) ?? .null,
      "error": error.map(JSONValue.string) ?? .null,
    ]
  }
}

/// An agent's change to Kettu's settings through its settings tool: a card while it waits for the
/// user (`outcome` nil), or, where Full access made it without asking, only the line it leaves.
/// Hosts before 0.1.14 write none.
public struct SettingsChangeEntry: Decodable, Hashable, Sendable {
  /// One row the change sets, in the host's words.
  public struct Item: Decodable, Hashable, Sendable {
    /// A row's value: a string, number, boolean or null, and how it reads.
    public struct Value: Decodable, Hashable, Sendable {
      public var value: JSONValue
      public var text: String
    }

    /// The row as the settings tools name it, such as `appearance.color-mode`.
    public var id: String
    /// Its section and group, as "Appearance › Theme".
    public var place: String
    public var name: String
    public var from: Value
    public var to: Value
    /// What an always-asking row opens up, said on the card.
    public var warning: String?
    /// Where View in Settings opens: the section, an agent's or harness's page, and the row.
    public var section: String
    public var item: String?
    public var row: String
  }

  /// What became of it: made (then undone, or `stale` once a row changed again, which takes the
  /// undo away), not made for Don't change, no answer in time or the turn ending, or refused.
  public enum Outcome: Hashable, Sendable {
    case changed(undone: Bool, stale: Bool)
    case declined, expired, ended
    case failed(message: String)
  }

  /// What a client may answer.
  public enum Decision: String, Hashable, Sendable { case change, keep }

  public var id: String
  public var items: [Item]
  /// It waited in a card; false when Full access changed it without asking.
  public var asked: Bool
  /// When an unanswered card counts as declined, in the host's milliseconds; nil when not asked.
  public var expiresAt: Double?
  public var outcome: Outcome?
  /// The paired device that answered; nil when one of the host's own windows did.
  public var device: FromDevice?

  enum CodingKeys: String, CodingKey { case id, items, asked, expiresAt, outcome, device }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    items = try c.decode([Item].self, forKey: .items)
    asked = try c.decode(Bool.self, forKey: .asked)
    expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt)
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
    if let raw = try c.decodeIfPresent(JSONValue.self, forKey: .outcome), raw != .null {
      switch raw["kind"]?.stringValue {
      case "changed": outcome = .changed(undone: raw["undone"] == .bool(true), stale: raw["stale"] == .bool(true))
      case "declined": outcome = .declined
      case "expired": outcome = .expired
      case "ended": outcome = .ended
      case "failed": outcome = .failed(message: raw["message"]?.stringValue ?? "")
      default:
        // An outcome this version does not know leaves the entry to the host-only card.
        throw DecodingError.dataCorruptedError(forKey: .outcome, in: c, debugDescription: "Unknown outcome")
      }
    }
  }
}

/// An agent asked to use a terminal or browser tab the user opened in its session. `decision` is
/// nil while it waits, then the answer, `timeout` when none came. Hosts before 0.1.14 write none.
public struct SurfaceAccessEntry: Codable, Hashable, Sendable {
  public enum Surface: String, Codable, Hashable, Sendable { case terminal, browser }

  /// What a client may answer; an allow lasts for the session.
  public enum Choice: String, Codable, Hashable, Sendable, CaseIterable { case allow, deny }

  public enum Answer: String, Codable, Hashable, Sendable { case allow, deny, timeout }

  public var id: String
  public var surface: Surface
  /// The terminal's or the tab's id, and its name or page title when the agent asked.
  public var targetId: String
  public var targetName: String
  /// The session planned when it asked, so the agent would only read it.
  public var readOnly: Bool?
  /// The name it asked to give the terminal, which an allow does this once.
  public var rename: String?
  public var decision: Answer?
  /// When an unanswered request counts as denied, in the host's milliseconds.
  public var expiresAt: Double?
  /// The user took the allow back, so the agent's next use asks again.
  public var revoked: Bool?
  /// The paired device that answered; nil when one of the host's own windows did.
  public var device: FromDevice?
}
