import Foundation
import os

/// This device's side of the relay regions, as the hosts' `region-source.ts` and the desktop's
/// remote host keep them: the main relay's signed list for here, read again every 10 minutes with
/// its ETag and at once when a region fails; this device's round trip to each region, timed in the
/// foreground on a new list and every 4 hours; each host's regions with the host's leg, ranked by
/// the whole path; the relay token the relays take in place of the access token; and the day's
/// numbers, reported to the main relay once the day is over.
///
/// A region at an IP address is used only with a relay token, which is all such a region ever
/// gets. Without one, the access token goes to the main relay alone once it takes relay tokens.
public actor RelayRegionService {
  /// One request: its data and status, or a throw when nothing answered.
  public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
  /// This device's round trip to a region in milliseconds: the second `GET /v1/ping` on a warm
  /// connection, through the region's pin when it has one; nil when either failed.
  public typealias Ping = @Sendable (RelayEndpoint) async -> Int?

  public struct Timing: Sendable {
    /// How often the list and what the main relay offers are read again.
    public var check: TimeInterval = 10 * 60
    /// How soon after the last read a failed region may have the list read again.
    public var retryGap: TimeInterval = 30
    /// How long after the last time a region is timed again.
    public var measureEvery: TimeInterval = 4 * 60 * 60
    /// 测速失败后的最短重试间隔，避免一次短暂抖动让节点被冷落数小时。
    public var retryMeasure: TimeInterval = 5 * 60
    /// How long a region that said it drains is tried last.
    public var drained: TimeInterval = 2 * 60
    /// A relay token is renewed once less than this is left of it.
    public var renew: TimeInterval = 10 * 60
    /// The first look for a report after the service starts.
    public var firstReport: TimeInterval = 60

    public init() {}
  }

  /// What the screens show: the regions of this device's list, own relays, and its round trip to each.
  public struct Snapshot: Hashable, Sendable {
    /// The active regions of this device's list, in its order.
    public var regions: [ListedRegion] = []
    /// This device's round trip to each region timed, by origin, in milliseconds.
    public var roundTrips: [String: Int] = [:]
    /// This device's round trip to each owner-hosted relay timed, by origin, in milliseconds.
    public var ownRoundTrips: [String: Int] = [:]
    /// The name of every region this device knows of, by origin, from the lists.
    public var names: [String: String] = [:]
    /// Localized region display names keyed by origin for immediate language switching.
    public var localizedNames: [String: [String: String]] = [:]
    /// The serial of this device's list, nil before it has one.
    public var serial: Int?
    /// Current user-selected relay node preference.
    public var preference: RelayPreference = .automatic

    public init() {}
  }

  /// What is kept between launches.
  private struct Saved: Codable {
    var version = 1
    var signed: SignedRegionList?
    var etag: String?
    /// The newest serial seen, of any list.
    var serial = -1
    var stats = RelayStats()
  }

  public let main: String
  private let keys: [String: String]
  private let accessToken: @Sendable (_ refused: String?) async -> String?
  private let exchange: @Sendable () async throws -> RelayToken
  private let fetch: Fetch
  private let ping: Ping
  private let file: URL?
  private let timing: Timing
  private let now: @Sendable () -> Date

  private var saved = Saved()
  private var list: RegionList?
  /// The main relay's features, nil until read.
  private var features: Set<String>?
  private var featuresAt: Date?
  private var readingFeatures: Task<Void, Never>?
  private var relay: RelayToken?
  private var exchanging: Task<RelayToken?, Never>?
  private var reading: Task<Void, Never>?
  private var lastRead: Date?
  private var times: [String: (rtt: Int?, at: Date)] = [:]
  private var measuring: Set<String> = []
  /// Known owner-hosted relay endpoints registered from paired hosts or pushes, keyed by origin.
  private var ownRelays: [String: OwnRelayEndpoint] = [:]
  /// Measured device RTT to owner-hosted relays, kept separate from official daily stats.
  private var ownTimes: [String: (rtt: Int?, at: Date)] = [:]
  private var measuringOwn: Set<String> = []
  /// Each host's regions with its leg, by the host's id.
  private var hosts: [String: [HostLegRegion]] = [:]
  /// Each host's active own relay and its host-to-relay RTT reported over `relay.own`.
  private var hostOwn: [String: (endpoint: OwnRelayEndpoint, hostRtt: Int?)] = [:]
  private var drainedUntil: [String: Date] = [:]
  /// Every region's id and name by its origin, from every list this device verified.
  private var known: [String: ListedRegion] = [:]
  private var preference: RelayPreference = .automatic
  private var active = false
  private var foreground = false
  private var ticker: Task<Void, Never>?
  private var watchers: [UUID: AsyncStream<Void>.Continuation] = [:]

  /// - Parameters:
  ///   - keys: the keys a list may be signed with, `RelayRegions.keys(main:extra:)`.
  ///   - accessToken: the account's access token, refreshed when `refused`; nil while signed out.
  ///   - exchange: a relay token for the account; throws when none can be had now.
  ///   - file: where the list and the day's numbers are kept; nil keeps them in memory.
  ///   - preference: initial user relay selection.
  public init(
    main: String, keys: [String: String] = RelayRegions.keys, file: URL?,
    accessToken: @escaping @Sendable (_ refused: String?) async -> String?,
    exchange: @escaping @Sendable () async throws -> RelayToken, fetch: Fetch? = nil, ping: Ping? = nil,
    timing: Timing = Timing(), now: @escaping @Sendable () -> Date = Date.init,
    preference: RelayPreference = .automatic
  ) {
    self.main = main
    self.keys = keys
    self.file = file
    self.accessToken = accessToken
    self.exchange = exchange
    self.fetch = fetch ?? Self.urlSession
    self.ping = ping ?? Self.timePing
    self.timing = timing
    self.now = now
    self.preference = preference
    if let file, let data = try? Data(contentsOf: file) {
      do {
        let kept = try JSONDecoder().decode(Saved.self, from: data)
        saved = kept
        if let signed = kept.signed, let list = RelayRegions.verify(signed, main: main, keys: keys),
          list.serial >= kept.serial
        {
          self.list = list
          for region in list.regions { known[region.origin] = region }
        } else {
          saved.signed = nil
          saved.etag = nil
        }
      } catch {
        Logger.remote.error("The relay regions file is invalid: \(error.localizedDescription)")
      }
    }
  }

  /// Every change of the list, the round trips, a host's regions or the relay token, for the
  /// channels to tell their hosts and the screens to show.
  public nonisolated func changes() -> AsyncStream<Void> {
    let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let id = UUID()
    Task { await self.watch(id, continuation) }
    continuation.onTermination = { _ in Task { await self.unwatch(id) } }
    return stream
  }

  private func watch(_ id: UUID, _ continuation: AsyncStream<Void>.Continuation) { watchers[id] = continuation }
  private func unwatch(_ id: UUID) { watchers[id] = nil }

  private func changed() {
    for watcher in watchers.values { watcher.yield() }
  }

  // MARK: Running

  /// Whether the device may use the relay: signed in, not in Local mode. Off, nothing is read,
  /// timed or reported, and the relay token goes.
  public func setActive(_ active: Bool) {
    guard self.active != active else { return }
    self.active = active
    if !active {
      relay = nil
      exchanging?.cancel()
      exchanging = nil
    }
    reschedule()
    changed()
  }

  /// In the background nothing is read or timed; back in front, what is due is.
  public func setForeground(_ foreground: Bool) {
    guard self.foreground != foreground else { return }
    self.foreground = foreground
    reschedule()
    if foreground && !ownRelays.isEmpty {
      let own = Array(ownRelays.values)
      Task { await self.measureOwn(own) }
    }
  }

  /// Updates the user's preferred relay selection across official regions and own relays.
  public func setPreference(_ preference: RelayPreference) {
    guard self.preference != preference else { return }
    self.preference = preference
    changed()
  }

  /// Returns the current user relay preference.
  public func currentPreference() -> RelayPreference { preference }

  /// Registers owner-hosted relays declared by paired hosts and probes any due endpoints.
  public func registerOwnRelays(_ endpoints: [OwnRelayEndpoint]) async {
    var next: [String: OwnRelayEndpoint] = [:]
    for endpoint in endpoints {
      let origin = Relay.origin(of: endpoint.url) ?? endpoint.url
      next[origin] = OwnRelayEndpoint(url: origin, pin: endpoint.pin)
    }
    for (hostId, entry) in hostOwn where next[entry.endpoint.url] == nil {
      let _ = hostId
      next[entry.endpoint.url] = entry.endpoint
    }
    ownRelays = next
    await measureOwn(Array(next.values))
  }

  /// Forces an immediate round-trip measurement of all official regions (when active) and known
  /// owner-hosted relays in the foreground.
  public func measureAll() async {
    guard foreground else { return }
    if active {
      await readFeatures()
      if features?.contains(Relay.regionsFeature) == true { await read() }
      await measure(ownRegions, all: true)
    }
    let own = Array(ownRelays.values)
    if !own.isEmpty {
      await measureOwn(own, all: true)
    }
  }

  private func reschedule() {
    ticker?.cancel()
    ticker = nil
    guard active && foreground else { return }
    let (check, first) = (timing.check, timing.firstReport)
    ticker = Task { [weak self] in
      await self?.tick(reporting: false)
      guard (try? await Task.sleep(for: .seconds(first))) != nil else { return }
      await self?.report()
      while (try? await Task.sleep(for: .seconds(check))) != nil {
        await self?.tick(reporting: true)
      }
    }
  }

  /// What is due: the main relay's features, the list, the regions to time and the report.
  private func tick(reporting: Bool) async {
    await readFeatures()
    // Held while in front, so hosts reached directly hear of this device's regions too.
    _ = await relayTokenNow()
    if features?.contains(Relay.regionsFeature) == true { await read() }
    await measure(ownRegions)
    if reporting { await report() }
  }

  // MARK: Tokens

  /// What the relays get now: the relay token where the main relay takes them, else the access
  /// token; nil while signed out. `refused` is the token a relay just refused, which is renewed
  /// rather than given again.
  public func token(refused: String?) async -> String? {
    guard let access = await accessToken(relay?.token == refused ? nil : refused) else { return nil }
    await readFeatures()
    if let refused, refused == relay?.token { relay = nil }
    return await relayTokenNow() ?? access
  }

  /// The relay token, renewed once under `renew` is left of it; nil where the main relay takes
  /// none, or when none can be had.
  private func relayTokenNow() async -> String? {
    guard active, features?.contains(Relay.relayTokensFeature) == true else { return nil }
    if let relay, relay.expiresAt.timeIntervalSince(now()) > timing.renew { return relay.token }
    return await renewRelayToken()?.token
  }

  /// A new relay token; without one, the one held while it lasts.
  private func renewRelayToken() async -> RelayToken? {
    if let exchanging { return await exchanging.value }
    let exchange = exchange
    let task = Task { () -> RelayToken? in
      do {
        return try await exchange()
      } catch {
        Logger.remote.warning("Could not get a relay token: \(error.localizedDescription)")
        return nil
      }
    }
    exchanging = task
    let fresh = await task.value
    exchanging = nil
    if fresh != nil { Logger.remote.info("Got a relay token") }
    let had = relay != nil
    if let fresh {
      relay = fresh
    } else if let held = relay, held.expiresAt.timeIntervalSince(now()) <= timing.retryGap {
      relay = nil
    }
    if had != (relay != nil) { changed() }
    return relay
  }

  private var hasRelayToken: Bool {
    guard let relay else { return false }
    return relay.expiresAt > now()
  }

  /// Of the relays a welcome or a pairing code named, those the token in hand may go to: all with
  /// a relay token or while the main relay takes none, else the main relay alone.
  public func allowed(_ origins: [String]) -> [String] {
    if hasRelayToken { return origins }
    if let features, !features.contains(Relay.relayTokensFeature) { return origins }
    return origins.filter { $0 == main }
  }

  /// Reads what the main relay offers, at most every `check`; after a read that failed, not again
  /// within `retryGap`, so a main relay out of reach holds no connection up for long.
  private func readFeatures() async {
    let at = now()
    if let featuresAt, at.timeIntervalSince(featuresAt) < (features == nil ? timing.retryGap : timing.check) {
      return
    }
    if let readingFeatures { return await readingFeatures.value }
    let (main, fetch) = (main, fetch)
    let task = Task {
      guard let url = URL(string: main + Relay.infoPath) else { return }
      var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
      request.setValue("application/json", forHTTPHeaderField: "Accept")
      let read: Set<String>?
      if let (data, response) = try? await fetch(request), response.statusCode == 200 {
        read = RelayInfo(json: data)?.features
      } else {
        read = nil
      }
      if let read { features = read }
      featuresAt = now()
      readingFeatures = nil
    }
    readingFeatures = task
    await task.value
  }

  // MARK: The list

  /// A region could not be reached, or said it drains: the list is read now, unless it just was.
  public func failed() {
    guard active, reading == nil else { return }
    if let lastRead, now().timeIntervalSince(lastRead) < timing.retryGap { return }
    Task { await self.tick(reporting: false) }
  }

  private func read() async {
    if let reading { return await reading.value }
    lastRead = now()
    let task = Task { await self.fetchList() }
    reading = task
    await task.value
    reading = nil
  }

  private func fetchList() async {
    guard let url = URL(string: main + Relay.regionsPath) else { return }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let etag = saved.etag, list != nil { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
    do {
      let (data, response) = try await fetch(request)
      if response.statusCode == 304 { return }
      guard response.statusCode == 200 else { throw RegionsError("it answered \(response.statusCode)") }
      guard let json = try? JSONDecoder().decode(JSONValue.self, from: data), let signed = SignedRegionList(json: json),
        let verified = RelayRegions.verify(signed, main: main, keys: keys)
      else { throw RegionsError("the list does not verify") }
      guard take(verified.serial) else {
        throw RegionsError("its serial \(verified.serial) is below \(saved.serial)")
      }
      let same = saved.signed == signed
      list = verified
      saved.signed = signed
      saved.etag = response.value(forHTTPHeaderField: "ETag")
      for region in verified.regions { known[region.origin] = region }
      save()
      guard !same else { return }
      Logger.remote.info(
        "Relay regions \(verified.regions.map(\.id).joined(separator: ", "), privacy: .public), serial \(verified.serial)"
      )
      changed()
      Task { await measure(ownRegions, all: true) }
    } catch {
      // The list kept stays.
      Logger.remote.warning("Cannot read the relay regions: \(String(describing: error))")
    }
  }

  /// Whether a list of `serial` may be taken, kept as the newest when it is.
  private func take(_ serial: Int) -> Bool {
    guard serial >= saved.serial else { return false }
    saved.serial = serial
    return true
  }

  /// A list a host forwarded, verified, and refused below the newest serial. A newer serial than
  /// this device's own list means the main relay has a newer one for here too, which is read now.
  private func verify(_ signed: SignedRegionList) -> RegionList? {
    guard let forwarded = RelayRegions.verify(signed, main: main, keys: keys), take(forwarded.serial) else {
      return nil
    }
    if let list, forwarded.serial > list.serial { failed() }
    save()
    return forwarded
  }

  // MARK: Hosts

  /// A host's `relay.regions`: its list verified, each region resolved through that list or this
  /// device's own, those it cannot use left out, and the new ones timed.
  public func hostRegions(_ hostId: String, message json: JSONValue) async {
    guard active, let message = RelayRegionsMessage(json: json) else { return }
    let forwarded = verify(message.list)
    let lists = [forwarded, list].compactMap(\.self)
    var resolved: [HostLegRegion] = []
    for (id, rtt) in message.regions {
      guard let region = lists.lazy.compactMap({ $0.region(id: id) }).first, region.state == .active else { continue }
      resolved.append(HostLegRegion(region: region, hostRtt: rtt))
      known[region.origin] = region
    }
    // A list that did not verify leaves what the host said before, unless this one resolved.
    guard !resolved.isEmpty || forwarded != nil else { return }
    let before = hosts[hostId]
    hosts[hostId] = resolved
    if before != resolved { changed() }
    await measure(resolved.map(\.region))
  }

  /// A host's regions in the order to try them: by the whole path, a region that said it drains
  /// last for a while; nil before the host said, or without a relay token.
  public func ranked(_ hostId: String) -> [ListedRegion]? {
    guard hasRelayToken, let regions = hosts[hostId] else { return nil }
    let ranked = RelayRegions.rank(regions) { times[$0.origin]?.rtt }
    let at = now()
    let isDrained = { (region: ListedRegion) in (self.drainedUntil[region.origin] ?? .distantPast) > at }
    return ranked.filter { !isDrained($0) } + ranked.filter(isDrained)
  }

  /// Updates a host's own relay metadata and host-side leg RTT pushed via `relay.own`.
  public func hostOwnRelay(_ hostId: String, message: RelayOwnMessage) async {
    if let own = message.own {
      let current = hostOwn[hostId]
      hostOwn[hostId] = (own, message.hostRtt)
      ownRelays[own.url] = own
      if current?.endpoint != own || current?.hostRtt != message.hostRtt { changed() }
      await measureOwn([own])
    } else if hostOwn.removeValue(forKey: hostId) != nil {
      changed()
    }
  }

  /// Combined relay endpoints to try for `hostId` in priority order, factoring in `preference`,
  /// total path RTT, draining regions, and own-relay availability.
  public func rankedEndpoints(
    for hostId: String, hostRelay: HostRelay, includeOfficial: Bool, excluding: String? = nil
  ) -> [RelayEndpoint] {
    let at = now()
    let isDrained = { (origin: String) in (self.drainedUntil[origin] ?? .distantPast) > at }

    var official: [RelayEndpoint] = []
    if includeOfficial && !hostRelay.isOwn(main: main) {
      let rankedOfficial = (self.ranked(hostId) ?? []).filter { $0.origin != excluding }
      official = rankedOfficial.map(\.endpoint)
      let named = Relay.relays(for: hostRelay, main: main, last: nil).filter { $0 != excluding }
      for origin in allowed(named) where !official.contains(where: { $0.origin == origin }) {
        official.append(RelayEndpoint(origin: origin))
      }
    }

    let ownInfo = hostRelay.ownEndpoint(main: main)
    let ownEndpoint =
      ownInfo.flatMap { info -> RelayEndpoint? in
        guard info.url != excluding else { return nil }
        return RelayEndpoint(origin: info.url, pin: info.pin, sendsToken: false)
      }

    var candidates: [RelayEndpoint] = official
    if let ownEndpoint, !candidates.contains(where: { $0.origin == ownEndpoint.origin }) {
      candidates.append(ownEndpoint)
    }
    guard candidates.count > 1 else { return candidates }

    // Order by full path RTT when available, then device-only RTT, with draining relays pushed last.
    let orderedAuto: [RelayEndpoint] = {
      func rtts(for endpoint: RelayEndpoint) -> (full: Int?, device: Int?) {
        if !endpoint.sendsToken {
          let device = ownTimes[endpoint.origin]?.rtt
          let pushed = hostOwn[hostId]?.endpoint.url == endpoint.origin ? hostOwn[hostId]?.hostRtt : nil
          let full = device.flatMap { d in pushed.map { d + $0 } }
          return (full, device)
        }
        let device = times[endpoint.origin]?.rtt
        let hostLeg = hosts[hostId]?.first(where: { $0.region.origin == endpoint.origin })?.hostRtt
        let full = device.flatMap { d in hostLeg.map { d + $0 } }
        return (full, device)
      }
      return candidates.enumerated().sorted { lhs, rhs in
        let leftDrained = isDrained(lhs.element.origin)
        let rightDrained = isDrained(rhs.element.origin)
        if leftDrained != rightDrained { return !leftDrained }
        let a = rtts(for: lhs.element)
        let b = rtts(for: rhs.element)
        switch (a.full, b.full) {
        case (let x?, let y?) where x != y: return x < y
        case (nil, _?): return false
        case (_?, nil): return true
        default: break
        }
        switch (a.device, b.device) {
        case (let x?, let y?) where x != y: return x < y
        case (nil, _?): return false
        case (_?, nil): return true
        default: return lhs.offset < rhs.offset
        }
      }.map(\.element)
    }()

    switch preference {
    case .automatic:
      return orderedAuto
    case .own(let targetOrigin):
      if let idx = orderedAuto.firstIndex(where: { !$0.sendsToken && $0.origin == targetOrigin }) {
        var prioritized = orderedAuto
        let chosen = prioritized.remove(at: idx)
        prioritized.insert(chosen, at: 0)
        return prioritized
      }
      return orderedAuto
    case .official(let targetId):
      let targetOrigin = officialOrigin(forId: targetId)
      if let targetOrigin,
        let idx = orderedAuto.firstIndex(where: { $0.sendsToken && $0.origin == targetOrigin })
      {
        var prioritized = orderedAuto
        let chosen = prioritized.remove(at: idx)
        prioritized.insert(chosen, at: 0)
        return prioritized
      }
      if let idx = orderedAuto.firstIndex(where: {
        $0.sendsToken && Relay.region(of: $0.origin, main: main) == targetId
      }) {
        var prioritized = orderedAuto
        let chosen = prioritized.remove(at: idx)
        prioritized.insert(chosen, at: 0)
        return prioritized
      }
      return orderedAuto
    }
  }

  /// Resolves a region id (`"main"` or region id) to its official relay origin when known.
  public func officialOrigin(forId id: String) -> String? {
    if id == "main" { return main }
    if let origin = list?.region(id: id)?.origin { return origin }
    return known.values.first(where: { $0.id == id })?.origin
  }

  /// Whether `reach` satisfies the user's explicit node selection (`false` under automatic mode).
  public func matchesPreference(_ reach: HostReach, hostRelay: HostRelay?) -> Bool {
    guard case .relay(let origin, let region) = reach else { return false }
    let isOwn = RelayUse.isOwnReach(origin: origin, region: region, main: main)
    switch preference {
    case .automatic:
      return false
    case .own(let targetOrigin):
      return isOwn && origin == targetOrigin && hostRelay?.ownEndpoint(main: main)?.url == targetOrigin
    case .official(let targetId):
      guard !isOwn else { return false }
      if targetId == "main" { return origin == main }
      if known[origin]?.id == targetId || list?.region(id: targetId)?.origin == origin { return true }
      return Relay.region(of: origin, main: main) == targetId
    }
  }

  /// What this device tells a host, `relay.prefer`: its fastest regions (putting an explicitly
  /// chosen official region first) and the list they are from; only with a relay token.
  public func preferMessage() -> JSONValue? {
    guard hasRelayToken, let list, let signed = saved.signed else { return nil }
    var selected = RelayRegions.fastest(list) { times[$0.origin]?.rtt }
    if case .official(let preferredId) = preference {
      let targetId =
        preferredId == "main" ? list.region(origin: main)?.id : list.region(id: preferredId)?.id
      if let targetId, list.region(id: targetId)?.state == .active {
        selected = [targetId] + selected.filter { $0 != targetId }
        if selected.count > RelayRegions.preferred {
          selected = Array(selected.prefix(RelayRegions.preferred))
        }
      }
    }
    return selected.isEmpty ? nil : RelayRegions.preferMessage(selected, list: signed)
  }

  /// A relay's try ended: counted for the day, and one not reached is reason to read the list.
  public func dialed(_ origin: String, _ attempt: RelayAttempt) {
    switch attempt {
    case .answered: return
    case .joined: count(origin) { $0.connected($1, ok: true, at: $2) }
    case .unreachable:
      count(origin) { $0.connected($1, ok: false, at: $2) }
      failed()
    }
  }

  /// The relay a connection went through says its region drains: it is tried last for a while.
  public func drained(_ origin: String) {
    drainedUntil[origin] = now().addingTimeInterval(timing.drained)
    failed()
  }

  /// The name of a region by its origin, from the lists; nil for the main relay or one unlisted.
  public func name(_ origin: String) -> String? {
    origin == main ? nil : known[origin]?.name
  }

  public var snapshot: Snapshot {
    var snapshot = Snapshot()
    snapshot.regions = (list?.regions ?? []).filter { $0.state == .active }
    snapshot.serial = list?.serial
    snapshot.preference = preference
    for (origin, time) in times { if let rtt = time.rtt { snapshot.roundTrips[origin] = rtt } }
    for (origin, time) in ownTimes { if let rtt = time.rtt { snapshot.ownRoundTrips[origin] = rtt } }
    for (origin, region) in known where origin != main {
      snapshot.names[origin] = region.name
      if !region.names.isEmpty { snapshot.localizedNames[origin] = region.names }
    }
    return snapshot
  }

  /// Probes due owner-hosted relay endpoints in the foreground without touching official stats.
  private func measureOwn(_ endpoints: [OwnRelayEndpoint], all: Bool = false) async {
    guard foreground else { return }
    let at = now()
    let due = endpoints.filter { endpoint in
      let origin = Relay.origin(of: endpoint.url) ?? endpoint.url
      guard !measuringOwn.contains(origin) else { return false }
      guard let last = ownTimes[origin], !all else { return true }
      let cooldown = last.rtt == nil ? timing.retryMeasure : timing.measureEvery
      return at.timeIntervalSince(last.at) >= cooldown
    }
    guard !due.isEmpty else { return }
    for endpoint in due {
      measuringOwn.insert(Relay.origin(of: endpoint.url) ?? endpoint.url)
    }
    let ping = ping
    let results = await withTaskGroup(of: (String, Int?).self) { group in
      for endpoint in due {
        let origin = Relay.origin(of: endpoint.url) ?? endpoint.url
        let target = RelayEndpoint(origin: origin, pin: endpoint.pin, sendsToken: false)
        group.addTask { (origin, await ping(target)) }
      }
      var pairs: [(String, Int?)] = []
      for await result in group { pairs.append(result) }
      return pairs
    }
    var differs = false
    for (origin, rtt) in results {
      measuringOwn.remove(origin)
      if ownTimes[origin]?.rtt != rtt { differs = true }
      ownTimes[origin] = (rtt, now())
    }
    if differs { changed() }
  }

  // MARK: Timing

  /// The regions of this device's list worth timing: active and probe.
  private var ownRegions: [ListedRegion] { list?.regions ?? [] }

  /// Times the regions not timed within the last few hours, or all of them with `all`, as for a
  /// new list, four at a time; only in the foreground.
  private func measure(_ regions: [ListedRegion], all: Bool = false) async {
    guard active, foreground else { return }
    let at = now()
    let due = regions.filter { region in
      guard !measuring.contains(region.origin) else { return false }
      guard let last = times[region.origin], !all else { return true }
      let cooldown = last.rtt == nil ? timing.retryMeasure : timing.measureEvery
      return at.timeIntervalSince(last.at) >= cooldown
    }
    guard !due.isEmpty else { return }
    for region in due { measuring.insert(region.origin) }
    let ping = ping
    let results = await withTaskGroup(of: (ListedRegion, Int?).self) { group in
      var results: [(ListedRegion, Int?)] = []
      var next = 0
      for _ in 0..<min(4, due.count) {
        let region = due[next]
        next += 1
        group.addTask { (region, await ping(region.endpoint)) }
      }
      while let result = await group.next() {
        results.append(result)
        if next < due.count {
          let region = due[next]
          next += 1
          group.addTask { (region, await ping(region.endpoint)) }
        }
      }
      return results
    }
    var differs = false
    for (region, rtt) in results {
      measuring.remove(region.origin)
      if times[region.origin]?.rtt != rtt { differs = true }
      times[region.origin] = (rtt, now())
      if let rtt {
        count(region.origin) { $0.sample($1, rtt: rtt, at: $2) }
      } else {
        count(region.origin) { $0.connected($1, ok: false, at: $2) }
      }
    }
    if differs { changed() }
  }

  // MARK: The report

  /// Sends the day before's report, once a day, to a main relay that takes it, with the relay token.
  private func report() async {
    guard active, features?.contains(Relay.reportsFeature) == true, let token = await relayTokenNow(),
      let body = saved.stats.due(at: now()), let day = body["day"]?.stringValue,
      let url = URL(string: main + Relay.reportsPath)
    else { return }
    save()
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.httpMethod = "POST"
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try? JSONEncoder().encode(body)
    do {
      let (_, response) = try await fetch(request)
      let status = response.statusCode
      // A report the relay will never take is not sent again; it tries again tomorrow.
      if status < 500 && status != 401 && status != 429 {
        saved.stats.sent(day, at: now())
        save()
      }
      if status >= 300 { Logger.remote.warning("The relay took no round trip report: it answered \(status)") }
    } catch {
      Logger.remote.warning("Cannot send the round trip report: \(error.localizedDescription)")
    }
  }

  /// Counts for the day under the region's id; a region this device knows nothing of is not.
  private func count(_ origin: String, _ change: (inout RelayStats, String, Date) -> Void) {
    guard let id = origin == main ? (known[origin]?.id ?? "main") : known[origin]?.id else { return }
    change(&saved.stats, id, now())
    save()
  }

  private func save() {
    guard let file else { return }
    do {
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(saved).write(
        to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch {
      Logger.remote.error("Could not keep the relay regions: \(error.localizedDescription)")
    }
  }

  private struct RegionsError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
  }

  // MARK: The network

  private static let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.waitsForConnectivity = false
    return URLSession(configuration: configuration)
  }()

  private static let urlSession: Fetch = { request in
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, http)
  }

  /// One connection to the region, through its pin when it has one: the first request opens it,
  /// the second's round trip is the time.
  private static let timePing: Ping = { endpoint in
    // 带 SPKI 指纹的裸 IP 节点通过 Network.framework 直连测速，绕过 iOS ATS 对公网 IP 自签证书的拦截。
    if let pin = endpoint.pin {
      return await RelayPin.ping(origin: endpoint.origin, pin: pin)
    }
    guard let url = URL(string: endpoint.origin + Relay.pingPath) else { return nil }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.waitsForConnectivity = false
    configuration.httpMaximumConnectionsPerHost = 1
    let session = URLSession(configuration: configuration)
    defer { session.finishTasksAndInvalidate() }
    let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
    func once() async -> Bool {
      guard let (_, response) = try? await session.data(for: request) else { return false }
      return (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    guard await once() else { return nil }
    let clock = ContinuousClock()
    let start = clock.now
    guard await once() else { return nil }
    return Int(((clock.now - start) / .milliseconds(1)).rounded())
  }
}
