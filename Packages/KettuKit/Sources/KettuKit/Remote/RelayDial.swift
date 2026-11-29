import Foundation

/// How asking a host's relays to join it ended.
public enum RelayDialResult: Sendable {
  case joined(any RelaySocket, relay: String)
  /// Every relay that answered said the host is not signed in to it.
  case offline
  /// A relay refused this device's account: it is not the host's, or the sign-in is not valid.
  case forbidden
  /// A relay refused for another reason, such as too many connections.
  case refused(RelayRefusal)
  /// No relay answered.
  case unreachable
}

/// How one relay's try ended, for the day's report.
public enum RelayAttempt: Sendable {
  case joined
  /// The relay could not be reached.
  case unreachable
  /// It answered without joining, as when the host is not signed in to it.
  case answered
}

extension Relay {
  /// Asks each of a host's relays in turn to join this device to the host, the next one starting
  /// when the one before has not joined within `stagger` or has failed, and keeps the first that
  /// joins; the others are closed. It throws only `CancellationError`.
  /// - Parameters:
  ///   - relays: the relays, in the order to try them.
  ///   - id: the host's relay id.
  ///   - token: this device's relay token, or its access token where the relays take no other;
  ///     nil for a relay the host's owner runs, which takes none.
  ///   - timeout: how long the whole try has.
  ///   - attempted: a relay's try ended, unless the dial ended first.
  public static func dial(
    relays: [RelayEndpoint], id: String, token: String?, timeout: Duration, stagger: Duration = Relay.stagger,
    open: @escaping @Sendable (URL, _ pin: String?) throws -> any RelaySocket,
    attempted: @escaping @Sendable (String, RelayAttempt) -> Void = { _, _ in }
  ) async throws -> RelayDialResult {
    enum Event: Sendable {
      case joined(any RelaySocket, String)
      /// A relay that did not join, with its refusal when it answered.
      case settled(RelayRefusal?)
      /// The wait after the `started`th relay ran out.
      case stagger(Int)
      case timeout
    }

    @Sendable func attempt(_ endpoint: RelayEndpoint) async -> Event {
      let relay = endpoint.origin
      guard let url = socketURL(relay, path: connectPath(id)), let socket = try? open(url, endpoint.pin) else {
        attempted(relay, .unreachable)
        return .settled(nil)
      }
      do {
        try await socket.open()
      } catch {
        socket.close()
        if !Task.isCancelled { attempted(relay, .unreachable) }
        return .settled(nil)
      }
      socket.send(.text(connectMessage(token: endpoint.sendsToken ? token : nil)))
      do {
        while true {
          if case .text(let text) = try await socket.receive(), isJoined(text) {
            attempted(relay, .joined)
            return .joined(socket, relay)
          }
        }
      } catch let closed as RelaySocketClosed {
        if !Task.isCancelled { attempted(relay, .answered) }
        // A relay that closed without a reason answered, but said nothing of the host.
        let refusal = closed.code.flatMap(RelayRefusal.init(closeCode:)) ?? .offline
        // Owner-run relays must never trigger Kettu account errors in mixed dials.
        return .settled(!endpoint.sendsToken && refusal == .forbidden ? .unauthorized : refusal)
      } catch {
        socket.close()
        return .settled(nil)
      }
    }

    guard !relays.isEmpty else { return .unreachable }
    let result = await withTaskGroup(of: Event.self) { group -> RelayDialResult in
      var next = 0
      var unsettled = relays.count
      var refusals: [RelayRefusal] = []

      func startNext() {
        guard next < relays.count else { return }
        let relay = relays[next]
        next += 1
        let started = next
        group.addTask { await attempt(relay) }
        if next < relays.count {
          group.addTask {
            try? await Task.sleep(for: stagger)
            return .stagger(started)
          }
        }
      }
      func verdict() -> RelayDialResult {
        if refusals.contains(.forbidden) { return .forbidden }
        if refusals.isEmpty { return .unreachable }
        if let other = refusals.first(where: { $0 != .offline }) { return .refused(other) }
        return .offline
      }
      /// Ends the try with `result`: the rest are given up, and a relay that joined meanwhile closed.
      func finish(_ result: RelayDialResult) async -> RelayDialResult {
        group.cancelAll()
        while let late = await group.next() {
          if case .joined(let socket, _) = late { socket.close() }
        }
        return result
      }

      group.addTask {
        try? await Task.sleep(for: timeout)
        return .timeout
      }
      startNext()
      while let event = await group.next() {
        switch event {
        case .joined(let socket, let relay):
          return await finish(.joined(socket, relay: relay))
        case .settled(let refusal):
          unsettled -= 1
          if let refusal { refusals.append(refusal) }
          if unsettled == 0 { return await finish(verdict()) }
          // One that failed makes way for the next at once.
          startNext()
        case .stagger(let started):
          // Only the wait after the latest start counts.
          if started == next { startNext() }
        case .timeout:
          return await finish(verdict())
        }
      }
      return verdict()
    }
    if Task.isCancelled {
      if case .joined(let socket, _) = result { socket.close() }
      throw CancellationError()
    }
    return result
  }
}

/// A transport over a socket the relay joined to the host: each binary message is one Noise
/// message, and the relay's own text, as its `pong`, is passed over but for `drain`, which says
/// the region is being emptied.
public final class RelayTransport: Transport {
  private let socket: any RelaySocket
  private let drained: @Sendable () -> Void

  public init(_ socket: any RelaySocket, drained: @escaping @Sendable () -> Void = {}) {
    self.socket = socket
    self.drained = drained
  }

  public func send(_ message: Data) throws {
    guard message.count <= maxNoiseMessage else { throw TransportError.tooLong }
    socket.send(.data(message))
  }

  public func receive() async throws -> Data {
    while true {
      let message: RelaySocketMessage
      do {
        message = try await socket.receive()
      } catch {
        throw TransportError.closed
      }
      guard case .data(let data) = message else {
        if case .text(let text) = message, Relay.isDrain(text) { drained() }
        continue
      }
      // The channel carries binary messages only, none longer than a Noise message.
      guard data.count <= maxNoiseMessage else {
        socket.close()
        throw TransportError.tooLong
      }
      return data
    }
  }

  public func close() {
    socket.close()
  }

  public func drained(below limit: Int) async {
    await socket.drained(below: limit)
  }
}
