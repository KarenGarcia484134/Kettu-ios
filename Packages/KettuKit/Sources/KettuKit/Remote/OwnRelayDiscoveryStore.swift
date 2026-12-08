import Foundation

/// 本机已保存的自建中继发现配置非敏感摘要（仅用于界面展示，不含完整访问密钥）。
public struct OwnRelayDiscoverySummary: Hashable, Sendable {
  /// 规范化后的自建中继源地址（例如 `https://relay.example.com`）。
  public var url: String
  /// 可选的证书 SPKI 公钥指纹。
  public var pin: String?
  /// 访问密钥末 4 位，用于识别已保存密钥。
  public var keyEnd: String
  /// 脱敏展示文本（如 `krk_••••1234` 或 `••••1234`）。
  public var maskedKey: String

  public init(url: String, pin: String?, keyEnd: String, maskedKey: String? = nil) {
    self.url = url
    self.pin = pin
    self.keyEnd = keyEnd
    self.maskedKey = maskedKey ?? "krk_••••\(keyEnd)"
  }

  /// 是否启用了证书 SPKI 指纹锁定。
  public var isPinned: Bool { pin != nil }

  /// 页面展示名称（主机名及非默认端口）。
  public var name: String { OwnRelay.name(url) }
}

/// 本机自建中继免账号发现凭据的安全存储封装。
///
/// 完整链接（含 `accessKey`）统一保存在系统 Keychain 中，仅首次解锁后在本机可读、不进备份，
/// 严禁明文写入 `UserDefaults` 或输出至任何日志。
public final class OwnRelayDiscoveryStore: Sendable {
  private struct Stored: Codable, Hashable, Sendable {
    var url: String
    var key: String
    var pin: String?
  }

  /// 保存自建中继发现链接时的本地校验错误。
  public enum SaveError: Error, Hashable, Sendable {
    /// 中继地址格式非法、指向 Kettu 官方域名，或公网地址使用了明文 HTTP。
    case invalidAddress(OwnRelay.AddressProblem)
    /// 访问密钥为空或格式不符合规范。
    case invalidKey
    /// 证书指纹非法或搭配了非 HTTPS 地址。
    case invalidPin
  }

  private static let item = "kettu-own-relay-discovery"
  private let store: any SecretStore

  public init(store: any SecretStore = KeychainStore(service: "sh.kettu.ios")) {
    self.store = store
  }

  /// 从 Keychain 读取已保存的自建中继发现链接（仅发起发现请求时调用）。
  public func read() throws -> OwnRelay.Link? {
    guard let data = try store.read(account: Self.item) else { return nil }
    let stored = try JSONDecoder().decode(Stored.self, from: data)
    guard OwnRelay.problem(stored.url) == nil, OwnRelay.isAccessKey(stored.key) else { return nil }
    if let pin = stored.pin, (!stored.url.hasPrefix("https:") || !HostRelay.isPin(pin)) { return nil }
    return OwnRelay.Link(url: stored.url, key: stored.key, pin: stored.pin)
  }

  /// 读取非敏感摘要供界面状态使用，不暴露完整密钥。
  public func summary() throws -> OwnRelayDiscoverySummary? {
    try read().flatMap(Self.summary(for:))
  }

  /// 校验并安全保存自建中继链接到 Keychain，返回对应的非敏感摘要。
  @discardableResult
  public func save(_ link: OwnRelay.Link) throws -> OwnRelayDiscoverySummary {
    guard let origin = Relay.origin(of: link.url), origin == link.url else {
      throw SaveError.invalidAddress(.address)
    }
    if let problem = OwnRelay.problem(origin) {
      throw SaveError.invalidAddress(problem)
    }
    guard let key = link.key, OwnRelay.isAccessKey(key) else {
      throw SaveError.invalidKey
    }
    if let pin = link.pin, (!origin.hasPrefix("https:") || !HostRelay.isPin(pin)) {
      throw SaveError.invalidPin
    }
    let stored = Stored(url: origin, key: key, pin: link.pin)
    try store.write(try JSONEncoder().encode(stored), account: Self.item)
    return Self.summary(url: origin, key: key, pin: link.pin)
  }

  /// 从 Keychain 清除已保存的自建中继发现链接。
  public func clear() throws {
    try store.delete(account: Self.item)
  }

  /// 从合法链接生成非敏感展示摘要。
  public static func summary(for link: OwnRelay.Link) -> OwnRelayDiscoverySummary? {
    guard let key = link.key, OwnRelay.isAccessKey(key) else { return nil }
    let origin = Relay.origin(of: link.url) ?? link.url
    return summary(url: origin, key: key, pin: link.pin)
  }

  private static func summary(url: String, key: String, pin: String?) -> OwnRelayDiscoverySummary {
    let keyEnd = String(key.suffix(4))
    let masked = key.hasPrefix("krk_") ? "krk_••••\(keyEnd)" : "••••\(keyEnd)"
    return OwnRelayDiscoverySummary(url: url, pin: pin, keyEnd: keyEnd, maskedKey: masked)
  }
}
