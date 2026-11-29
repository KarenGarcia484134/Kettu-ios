import Foundation

/// Which of Apple's push services a token belongs to.
public enum ApnsEnvironment: String, Codable, Hashable, Sendable {
  case sandbox, production
}

/// Where a host sends this device's notifications: its APNs token, and the Live Activity's tokens,
/// each its bytes in lowercase hex.
public struct PushTarget: Hashable, Sendable {
  /// 当前客户端支持的最高多态实时活动协议版本（2 = 支持 waiting/error/running/limit/turn-ended）。
  public static let liveActivityVersion = 2

  public var token: String
  public var environment: ApnsEnvironment
  /// Starts a Live Activity by push.
  public var activityStart: String?
  /// Reaches the Live Activity this host started, once it runs.
  public var activityUpdate: String?
  /// 向主机声明本设备支持的最高实时活动负载版本（空或 1 仅支持 waiting，2 支持多态实时活动）。
  public var activityVersion: Int?

  public init(
    token: String, environment: ApnsEnvironment, activityStart: String? = nil, activityUpdate: String? = nil,
    activityVersion: Int? = nil
  ) {
    self.token = token
    self.environment = environment
    self.activityStart = activityStart
    self.activityUpdate = activityUpdate
    self.activityVersion = activityVersion
  }

  /// A token's bytes in lowercase hex, as the hosts take it.
  public static func hex(_ token: Data) -> String { token.map { String(format: "%02x", $0) }.joined() }

  var json: JSONValue {
    var target: JSONObject = ["apns": ["token": .string(token), "environment": .string(environment.rawValue)]]
    var activity: JSONObject = [:]
    if let activityStart { activity["start"] = .string(activityStart) }
    if let activityUpdate { activity["update"] = .string(activityUpdate) }
    if let activityVersion { activity["version"] = .int(activityVersion) }
    if !activity.isEmpty { target["activity"] = .object(activity) }
    return .object(target)
  }
}

/// What this device wants to hear of one host. The host keeps them with the device.
public struct NotificationChoices: Codable, Hashable, Sendable {
  /// A request waits for an answer.
  public var permission = true
  /// A turn ended in a session nobody had in front.
  public var turnEnded = true
  /// A turn failed, a session could not start, or a routine's run failed.
  public var errors = true
  /// A routine's run ended, or the routines paused near a plan limit.
  public var routines = false
  /// Only while the user is not at the host, where the host can tell.
  public var onlyAway = true
  /// Titles and text; without them a notification says only which host needs the user.
  public var details = true
  /// Sessions this device hears nothing of.
  public var muted: [String] = []
  /// A Kettu update is ready on the host. Nil from a host that does not send it.
  public var updates: Bool?
  /// A plan limit window reached 90%, was used up, or reset after it was. Nil from a host that
  /// does not send it.
  public var planLimits: Bool?
  /// A workflow task waits for the user's step, or ended. Nil from a host that does not send it.
  public var tasks: Bool?
  /// A device of the account asks to join the host, or a device joined it. Nil from a host that
  /// does not send it.
  public var device: Bool?

  public init() {}
}

/// `notifications.set`: a new target, none, or the same, and the choices to change.
public struct NotificationsUpdate: Hashable, Sendable {
  public enum Target: Hashable, Sendable {
    case keep, clear
    case set(PushTarget)
  }

  public var target: Target
  public var permission: Bool?
  public var turnEnded: Bool?
  public var errors: Bool?
  public var routines: Bool?
  public var onlyAway: Bool?
  public var details: Bool?
  public var muted: [String]?
  public var updates: Bool?
  public var planLimits: Bool?
  public var tasks: Bool?
  public var device: Bool?

  public init(
    target: Target = .keep, permission: Bool? = nil, turnEnded: Bool? = nil, errors: Bool? = nil,
    routines: Bool? = nil, onlyAway: Bool? = nil, details: Bool? = nil, muted: [String]? = nil,
    updates: Bool? = nil, planLimits: Bool? = nil, tasks: Bool? = nil, device: Bool? = nil
  ) {
    self.target = target
    self.permission = permission
    self.turnEnded = turnEnded
    self.errors = errors
    self.routines = routines
    self.onlyAway = onlyAway
    self.details = details
    self.muted = muted
    self.updates = updates
    self.planLimits = planLimits
    self.tasks = tasks
    self.device = device
  }

  var json: JSONValue {
    var params: JSONObject = [:]
    switch target {
    case .keep: break
    case .clear: params["target"] = .null
    case .set(let target): params["target"] = target.json
    }
    var choices: JSONObject = [:]
    let switches: [(String, Bool?)] = [
      ("permission", permission), ("turnEnded", turnEnded), ("errors", errors), ("routines", routines),
      ("onlyAway", onlyAway), ("details", details), ("updates", updates), ("planLimits", planLimits),
      ("tasks", tasks), ("device", device),
    ]
    for (key, value) in switches { if let value { choices[key] = .bool(value) } }
    if let muted { choices["muted"] = .array(muted.map(JSONValue.string)) }
    if !choices.isEmpty { params["choices"] = .object(choices) }
    return .object(params)
  }
}

/// What a host answers `notifications.get` and `notifications.set` with.
public struct NotificationsState: Hashable, Sendable {
  public var choices: NotificationChoices
  /// Whether the host has a target for this device, and which Live Activity tokens.
  public var hasTarget: Bool
  public var hasActivityStart: Bool
  public var hasActivityUpdate: Bool
  /// 主机当前为本设备记录的实时活动协议版本；旧主机或未声明时为空。
  public var activityVersion: Int?
  /// Whether the host is signed in to a Kettu account, without which it sends no notifications.
  public var signedIn: Bool
  /// The host's id and its Ed25519 public key, which signs what it sends; the id is checked to be
  /// the key's.
  public var hostId: String
  public var hostKey: Data

  /// The state a host sent, or nil when it is not one or its key does not hash to its id.
  public init?(json: JSONValue) {
    guard let choices = try? (json["choices"] ?? .null).decode(as: NotificationChoices.self),
      case .bool(let apns)? = json["target"]?["apns"], case .bool(let start)? = json["target"]?["activityStart"],
      case .bool(let update)? = json["target"]?["activityUpdate"], case .bool(let signedIn)? = json["signedIn"],
      let id = json["host"]?["id"]?.stringValue, let text = json["host"]?["key"]?.stringValue,
      let key = Data(base64URL: text), key.count == Push.keyBytes, Relay.hostId(publicKey: key) == id
    else { return nil }
    self.choices = choices
    hasTarget = apns
    hasActivityStart = start
    hasActivityUpdate = update
    activityVersion = json["target"]?["activityVersion"]?.intValue
    self.signedIn = signedIn
    hostId = id
    hostKey = key
  }

  /// 判断主机记录的推送目标（含实时活动令牌与版本能力）是否已与本地期望目标一致。
  public func matches(_ target: NotificationsUpdate.Target) -> Bool {
    switch target {
    case .keep: true
    case .clear: !hasTarget
    case .set(let target):
      hasTarget && hasActivityStart == (target.activityStart != nil)
        && hasActivityUpdate == (target.activityUpdate != nil)
        && activityVersion == target.activityVersion
    }
  }
}

/// Why a host's notifications could not be read or set.
public enum PushError: Error, Hashable, Sendable {
  /// The host speaks no notifications: it is older than protocol 4, or has no signing key.
  case unsupported
  /// What the host answered is not a state, or names a key that is not its own.
  case invalidState
}
