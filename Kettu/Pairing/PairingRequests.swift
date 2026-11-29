import KettuKit
import Observation
import SwiftUI

/// The requests of the owner's account to join a computer this iPhone may use, which it answers as
/// the computer's own window does, and the notices of devices that joined one. Every computer
/// sends them to each device it welcomed; the first answer counts, and the others close.
@Observable
final class PairingRequests {
  /// One request waiting on one computer.
  struct Waiting: Hashable {
    let hostId: String
    let requestId: Int
    var confirm: DiscoveryConfirm
  }

  /// What one sheet asks: a single request, or every request of a device connecting several of
  /// these computers at once, in its group's order, answered as one.
  struct Card: Identifiable, Hashable {
    let requests: [Waiting]
    let group: PairGroup?
    /// The code of a group, worked out from each computer's exchange; a single request's own.
    let code: String

    var id: String { group?.id ?? "\(requests[0].hostId):\(requests[0].requestId)" }
    var device: PairingRequest { requests[0].confirm.device }
    var startedAt: Double { requests.map(\.confirm.startedAt).min() ?? 0 }
    var expiresAt: Double { requests.map(\.confirm.expiresAt).min() ?? 0 }
    /// The asking device's user confirmed the code on every computer.
    var confirmed: Bool { requests.allSatisfy(\.confirm.deviceConfirmed) }
  }

  private(set) var waiting: [Waiting] = []
  @ObservationIgnored weak var app: AppModel?
  /// The requests this iPhone added, by computer and device name, so their joined notice is not
  /// shown again.
  @ObservationIgnored private var added: [(hostId: String, name: String, at: Date)] = []
  /// What this iPhone answered itself, by request: whether it added.
  @ObservationIgnored private var answered: [String: Bool] = [:]
  /// Devices that just joined, so one notice can offer to remove a device from every computer it
  /// joined at once; a device's id is the same on each.
  @ObservationIgnored private var joins: [(host: HostModel, device: JoinedDevice, at: Date)] = []
  /// A request added on another device a moment ago, by its computers, whose joined notice keeps
  /// its words. The two are matched by computer, as a request names the device as it asked and the
  /// notice as it was added.
  @ObservationIgnored private var addedElsewhere: (hostIds: Set<String>, message: String, at: Date)?

  /// The first card, which the sheet shows: the one asked for, else the oldest.
  var front: Card? {
    let cards = cards
    return cards.first { $0.requests.contains { $0.hostId == forward } } ?? cards.first
  }
  /// The computer whose request was asked for, from its row in the account's computers.
  private var forward: String?

  /// Shows the request that waits on the computer first.
  func bringForward(_ hostId: String) { forward = hostId }

  /// Dismisses a read-only discovery notice on this device without affecting the host.
  func dismiss(_ card: Card) {
    let keys = Set(card.requests.map(Self.key))
    waiting.removeAll { keys.contains(Self.key($0)) }
    if let forward, card.requests.contains(where: { $0.hostId == forward }) {
      self.forward = nil
    }
  }

  /// Each request once: those of one group together when this iPhone may use every computer in
  /// it and holds a request from each, else each on its own card.
  var cards: [Card] {
    var cards: [Card] = []
    var done = Set<String>()
    for request in waiting where !done.contains(Self.key(request)) {
      if let group = request.confirm.group, let card = groupCard(group) {
        card.requests.forEach { done.insert(Self.key($0)) }
        cards.append(card)
        continue
      }
      done.insert(Self.key(request))
      cards.append(Card(requests: [request], group: nil, code: request.confirm.code))
    }
    return cards
  }

  /// Whether a request waits on the computer.
  func waits(on hostId: String) -> Bool { waiting.contains { $0.hostId == hostId } }

  private func groupCard(_ group: PairGroup) -> Card? {
    guard let app else { return nil }
    var requests: [Waiting] = []
    var parts: [(relayId: String, transcript: DiscoveryTranscript)] = []
    for relayId in group.hosts {
      guard let host = app.hosts.first(where: { $0.relayId == relayId && $0.info.sharedBy == nil }),
        let request = waiting.first(where: { $0.hostId == host.id && $0.confirm.group?.id == group.id }),
        let transcript = request.confirm.transcript
      else { return nil }
      requests.append(request)
      parts.append((relayId, transcript))
    }
    guard let code = Discovery.groupCode(parts) else { return nil }
    return Card(requests: requests, group: group, code: code)
  }

  private static func key(_ request: Waiting) -> String { "\(request.hostId):\(request.requestId)" }

  // MARK: From the computers

  /// A computer's event of a request or a joined device.
  func receive(_ event: HostAdminEvent, from host: HostModel) {
    guard host.info.sharedBy == nil else { return }
    switch event {
    case .discovery(let request): receive(request, from: host)
    case .deviceJoined(let device): joined(device, host: host)
    default: break
    }
  }

  private func receive(_ request: DiscoveryRequest, from host: HostModel) {
    let key = "\(host.id):\(request.requestId)"
    switch request.state {
    case .confirm(let confirm):
      let next = Waiting(hostId: host.id, requestId: request.requestId, confirm: confirm)
      if let index = waiting.firstIndex(where: { Self.key($0) == key }) {
        waiting[index] = next
      } else {
        waiting.append(next)
      }
    case .closed(let reason, let answeredOn):
      guard let index = waiting.firstIndex(where: { Self.key($0) == key }) else { return }
      let closed = waiting.remove(at: index)
      let mine = answered.removeValue(forKey: key)
      // A group's other requests close with it, with one note.
      if let group = closed.confirm.group,
        waiting.contains(where: { $0.confirm.group?.id == group.id })
      {
        return
      }
      let name = closed.confirm.device.name
      if let mine {
        if mine && reason == "added" {
          note(String(localized: "“\(name)” is added"))
        } else if let said = Self.endedNote(reason: reason, name: name) {
          // Ended while the answer was on its way.
          note(said)
        }
        return
      }
      guard let said = Self.closedNote(reason: reason, name: name, place: answeredOn ?? host.displayName) else {
        return
      }
      guard reason == "added" else { return note(said) }
      // Its joined notice may have come first; one toast says where and offers Remove.
      let hostIds =
        closed.confirm.group.map { group in
          Set(app?.hosts.filter { group.hosts.contains($0.relayId ?? "") }.map(\.id) ?? [host.id])
        } ?? [host.id]
      addedElsewhere = (hostIds, said, .now)
      let joined = recentJoins(on: hostIds)
      if joined.isEmpty { note(said) } else { offerRemove(said, joined) }
    }
  }

  /// A computer that just connected says which request waits on it now, since its events while
  /// away were not heard; a host before such requests cannot say.
  func connected(_ host: HostModel) {
    guard host.info.sharedBy == nil else { return }
    Task {
      guard let request = try? await host.client.pendingDiscovery() else { return }
      receive(request, from: host)
    }
  }

  /// A computer this iPhone stopped hearing from takes its requests with it; they come again once
  /// it connects, if they still wait.
  func dropped(_ hostId: String) {
    waiting.removeAll { $0.hostId == hostId }
  }

  /// Requests past their time end on the computer too, which the first of them says.
  func expire(now: Date = .now) {
    let ended = waiting.filter { $0.confirm.expiresAt / 1000 <= now.timeIntervalSince1970 }
    guard let first = ended.first else { return }
    waiting.removeAll { $0.confirm.expiresAt / 1000 <= now.timeIntervalSince1970 }
    ended.forEach { answered.removeValue(forKey: Self.key($0)) }
    if let said = Self.endedNote(reason: "expired", name: first.confirm.device.name) { note(said) }
  }

  private func joined(_ device: JoinedDevice, host: HostModel) {
    let now = Date.now
    added.removeAll { now.timeIntervalSince($0.at) > 30 }
    if let index = added.firstIndex(where: { $0.hostId == host.id && $0.name == device.name }) {
      added.remove(at: index)
      return
    }
    joins.append((host, device, now))
    // The closing of the request it came by follows at once and says it, with Remove: one toast,
    // as two in a row while the request's sheet goes away show neither.
    if waiting.contains(where: { $0.hostId == host.id }) { return }
    if let elsewhere = addedElsewhere, elsewhere.hostIds.contains(host.id), now.timeIntervalSince(elsewhere.at) <= 30 {
      return offerRemove(elsewhere.message, recentJoins(on: elsewhere.hostIds))
    }
    let joined = recentJoins(where: { $0.id == device.id })
    let message =
      joined.count == 1
      ? String(localized: "\(device.name) joined \(host.displayName)")
      : String(localized: "\(device.name) joined ^[\(joined.count) computer](inflect: true)")
    offerRemove(message, joined)
  }

  /// The devices that joined these computers within the last half minute.
  private func recentJoins(on hostIds: Set<String>) -> [(host: HostModel, device: JoinedDevice)] {
    recentJoins(where: { _ in true }, on: hostIds)
  }

  private func recentJoins(
    where device: (JoinedDevice) -> Bool, on hostIds: Set<String>? = nil
  ) -> [(host: HostModel, device: JoinedDevice)] {
    joins.removeAll { Date.now.timeIntervalSince($0.at) > 30 }
    return joins.filter { device($0.device) && hostIds?.contains($0.host.id) != false }.map { ($0.host, $0.device) }
  }

  private func offerRemove(_ message: String, _ joined: [(host: HostModel, device: JoinedDevice)]) {
    // Removing other devices is restricted to the host computer itself, so show an informational notice only.
    let notice: String
    if joined.count == 1, let first = joined.first {
      notice = String(localized: "\(message). Manage devices on \(first.host.displayName).")
    } else {
      notice = message
    }
    note(notice)
  }

  /// Removes a device that just joined from each computer it joined, after Face ID or the passcode,
  /// as removing any device does.
  func remove(_ joined: [(host: HostModel, device: JoinedDevice)]) {
    guard let first = joined.first else { return }
    let name = first.device.name
    let place = joined.count == 1 ? first.host.displayName : nil
    Task {
      let reason =
        place.map { String(localized: "Remove \(name) from \($0)") }
        ?? String(localized: "Remove \(name) from ^[\(joined.count) computer](inflect: true)")
      switch await AppLock.confirm(reason: reason) {
      case .confirmed: break
      case .cancelled: return
      case .failed(let message): return note(message)
      }
      var failure: String?
      for (host, device) in joined {
        do {
          try await host.client.removeDevice(device.id)
        } catch {
          failure = error.localizedDescription
        }
      }
      joins.removeAll { entry in joined.contains { $0.host.id == entry.host.id && $0.device.id == entry.device.id } }
      if let failure { return note(failure) }
      note(
        place.map { String(localized: "Removed \(name) from \($0)") }
          ?? String(localized: "Removed \(name) from ^[\(joined.count) computer](inflect: true)"))
    }
  }

  // MARK: Answering

  /// Adds the asking device to every computer of the card as `name`, after Face ID or the
  /// passcode, or turns it away; the first answer anywhere counts.
  @discardableResult
  func answer(_ card: Card, add: Bool, name: String) async -> Bool {
    guard let app else { return false }
    if add {
      let hosts = card.requests.compactMap { app.host($0.hostId)?.displayName }
      let reason =
        hosts.count == 1
        ? String(localized: "Add \(card.device.name) to \(hosts[0])")
        : String(localized: "Add \(card.device.name) to \(hosts.count) computers")
      switch await AppLock.confirm(reason: reason) {
      case .confirmed: break
      case .cancelled: return false
      case .failed(let message):
        note(message)
        return false
      }
    }
    var gone = 0
    var failure: String?
    for request in card.requests {
      guard let host = app.host(request.hostId) else { continue }
      answered[Self.key(request)] = add
      if add { added.append((host.id, name, .now)) }
      do {
        // The hosts ignore the name of a request turned down.
        if try await !host.client.answerDiscovery(request.requestId, add: add, name: add ? name : "") { gone += 1 }
      } catch {
        failure = error.localizedDescription
      }
      waiting.removeAll { Self.key($0) == Self.key(request) }
    }
    if let failure {
      note(failure)
    } else if gone > 0 {
      note(String(localized: "The request from \(card.device.name) was already answered somewhere else, or it ended"))
    }
    return failure == nil && gone == 0
  }

  private func note(_ message: String) {
    app?.toast = Toast(message: message, action: String(localized: "OK")) {}
  }

  /// What a request that closed before this iPhone answered it says: where it was added or turned
  /// down, `place` being the computer itself when no other device answered, or why it ended.
  static func closedNote(reason: String, name: String, place: String) -> String? {
    switch reason {
    case "added": String(localized: "\(name) was added on \(place)")
    case "rejected": String(localized: "\(name) was turned down on \(place)")
    default: endedNote(reason: reason, name: name)
    }
  }

  /// Why a request ended unanswered: its device stopped asking, its time ran out, or remote access
  /// or discovery stopped on the computer.
  static func endedNote(reason: String, name: String) -> String? {
    switch reason {
    case "cancelled": String(localized: "\(name) stopped asking to connect")
    case "expired": String(localized: "The request from \(name) expired")
    case "stopped": String(localized: "The request from \(name) ended because remote access stopped")
    default: nil
    }
  }

  #if DEBUG
    /// A gallery's requests, in place of the computers'.
    func showGallery(_ requests: [Waiting]) { waiting = requests }
  #endif
}
