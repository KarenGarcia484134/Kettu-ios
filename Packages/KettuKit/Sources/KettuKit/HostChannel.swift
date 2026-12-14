import Foundation

/// Where the device stands with one host.
public enum ConnectionState: Hashable, Sendable {
  case connecting
  case connected
  /// The connection dropped; the device keeps showing what it has while it reconnects.
  case reconnecting
  /// The relay answered, but the host is not signed in to it.
  case hostOffline(since: Date?)
  /// No relay answered, and no direct address worked.
  case unreachable
}

/// How a channel reaches its host, or why it did not.
public enum HostReach: Hashable, Sendable {
  /// Connected at one of the host's direct addresses.
  case direct(DirectAddress)
  /// Connected through a relay at `origin`. `own` distinguishes an owner-hosted relay (`true`)
  /// from an official Kettu relay (`false`). For official relays, `region` and `regionNames`
  /// carry the fallback and localized display names from verified region lists (`nil` / empty for
  /// the main relay or before region metadata is available).
  case relay(origin: String, region: String?, regionNames: [String: String] = [:], own: Bool = false)
  /// The last round reached the host by no route; `relay` says why the relay did not, nil for a
  /// host not on the relay.
  case missed(relay: RelayProblem?)
}

/// A message from the host on a channel: a change of connection state, a host event, what the
/// host calls this device and offers it, or why the host ended the connection.
public enum ChannelMessage: Sendable {
  case state(ConnectionState)
  case event(JSONValue)
  /// This device's name on the host, said on each connection and again whenever it changes.
  case deviceName(String)
  /// The host as the channel now knows it, its name, system and version, said on each connection
  /// and again whenever the host is renamed.
  case host(KnownHost)
  /// What the host offers beyond the base protocol, as `bytes`, said on each connection before it
  /// counts as connected.
  case features(Set<String>)
  /// Whether the host lets this device use its terminal, said on each connection and again
  /// whenever the owner changes it.
  case terminal(allowed: Bool)
  /// The device's port to the terminal host ended under it, as when the terminal host restarted:
  /// the terminals it had created or attached there stream no more. The next terminal request
  /// opens a new port.
  case terminalsRestarted([String])
  /// How the channel reaches the host: said before each connected state with the route the
  /// connection took, and after a round that reached it by no route, once what it says changes.
  case reach(HostReach)
  /// A round reached the host by no route: `attempt` is the round that starts at `until`.
  case waiting(attempt: Int, until: Date)
  /// Comes before the state the connection goes to; a reason that `reconnects` is followed by
  /// connecting again.
  case closing(ClosingReason)
  /// The host kept this device's session through a drop, its watches and terminals included, and
  /// sends what the device missed: comes just before the connected state, and nothing needs to be
  /// read again.
  case resumed
  /// The host dropped session patches for this device, which fell behind: the sessions it shows
  /// read their snapshots again. Summaries and the other lists were kept.
  case resync
}

public struct HostRequestError: Error, Hashable, Sendable, LocalizedError {
  public var code: String
  public var message: String
  /// The host's `data.reason`, where it gives one.
  public var reason: String?
  /// What a check found, with the file it is in, where the host passes the Marketplace's on.
  public var problems: [MarketPublishEntry.Problem]

  public init(code: String, message: String, reason: String? = nil, problems: [MarketPublishEntry.Problem] = []) {
    self.code = code
    self.message = message
    self.reason = reason
    self.problems = problems
  }

  public var errorDescription: String? { message }

  /// A request answered first, here or on another device; its entry's update shows the answer.
  public var answeredAlready: Bool { code == "not_found" && reason == "already_answered" }

  /// The host is older than the method, which it does not know.
  public var unknownMethod: Bool { code == "unknown_method" }

  /// 旧版宿主（< v0.1.57）在 `settings.update` 中尚不支持单个 MCP 服务器的 `terminal` 字段。
  public var rejectsMarketServerTerminal: Bool {
    code == "invalid_params" && message.contains("Unknown setting") && message.contains(".terminal\"")
  }
}

/// The device's line to one host, carrying the same host protocol a window speaks: requests by
/// method name with JSON params, and the host's events. The remote channel (the encrypted
/// session over the relay or a direct connection) implements it.
public protocol HostChannel: Sendable {
  /// Sends one request and waits for its result; a host error is thrown as `HostRequestError`.
  /// Binary values go and come back as `JSONValue.bytes`, where a window's port has an
  /// ArrayBuffer. Cancelling the task gives up the byte streams: an upload not yet read, or a
  /// result's, which then throws `CancellationError`.
  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue
  /// Sends requests in the order given, none waiting for the answer to the one before, so the
  /// host takes them in that order; the results come back in the same order.
  func requests(_ calls: [(method: String, params: JSONValue)]) async -> [Result<JSONValue, any Error>]
  /// The connection states and host events, in the order they happen; one consumer.
  func messages() -> AsyncStream<ChannelMessage>
}

extension HostChannel {
  public func requests(_ calls: [(method: String, params: JSONValue)]) async -> [Result<JSONValue, any Error>] {
    var results: [Result<JSONValue, any Error>] = []
    for call in calls {
      do { results.append(.success(try await request(call.method, call.params))) } catch {
        results.append(.failure(error))
      }
    }
    return results
  }
}

/// The byte streams a channel carries binary values on, as the hosts limit them.
public enum ByteStreams {
  /// The welcome's feature for byte streams.
  public static let feature = "bytes"
  /// The largest upload a host takes, 20 MiB.
  public static let maxUpload = 20 * 1024 * 1024
}
