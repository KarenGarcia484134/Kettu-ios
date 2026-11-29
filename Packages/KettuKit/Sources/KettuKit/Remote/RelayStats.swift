import Foundation

/// The daily round trip report, as the hosts' `relay-report.ts` counts it: what this device timed
/// to each region on a local day, how often it connected through each and how often that failed,
/// sent to the main relay once the day is over, with no host or device id.
public struct RelayStats: Codable, Hashable, Sendable {
  struct Region: Codable, Hashable, Sendable {
    var rtts: [Int] = []
    var connects = 0
    var failures = 0
  }

  struct Day: Codable, Hashable, Sendable {
    /// `YYYY-MM-DD`.
    var day: String
    var regions: [String: Region] = [:]
  }

  /// The day being counted.
  var current: Day?
  /// The day before it, not sent yet.
  var pending: Day?
  /// The local day a report was last sent on.
  var sentOn: String?

  /// Round trips kept per region and day; later ones replace the oldest.
  static let maxSamples = 500
  /// Regions counted per day.
  static let maxRegions = 16

  public init() {}

  /// A round trip to a region, in milliseconds.
  mutating func sample(_ id: String, rtt: Int, at now: Date) {
    update(id, at: now) { region in
      region.rtts.append(rtt)
      if region.rtts.count > Self.maxSamples { region.rtts.removeFirst() }
    }
  }

  /// A connection through a region, made or failed.
  mutating func connected(_ id: String, ok: Bool, at now: Date) {
    update(id, at: now) { region in
      if ok { region.connects += 1 } else { region.failures += 1 }
    }
  }

  /// The report due now: the day before today's, once a local day; nil when none is.
  mutating func due(at now: Date) -> JSONValue? {
    roll(at: now)
    guard let pending, sentOn != Self.localDay(now) else { return nil }
    var regions: [JSONValue] = []
    for (id, region) in pending.regions.sorted(by: { $0.key < $1.key }) {
      let rtt = RelayRegions.percentiles(region.rtts)
      regions.append([
        "id": .string(id), "rttMedian": rtt.map { .int($0.median) } ?? .null,
        "rttP90": rtt.map { .int($0.p90) } ?? .null, "connects": .int(region.connects),
        "failures": .int(region.failures),
      ])
    }
    guard !regions.isEmpty else { return nil }
    return [
      "v": 1, "day": .string(pending.day), "app": "ios", "regions": .array(regions),
      "p2p": ["attempts": 0, "opened": 0],
    ]
  }

  /// The report of `day` reached the relay, or will never be taken: none more today.
  mutating func sent(_ day: String, at now: Date) {
    if pending?.day == day { pending = nil }
    sentOn = Self.localDay(now)
  }

  private mutating func update(_ id: String, at now: Date, _ change: (inout Region) -> Void) {
    guard RelayRegions.isRegionId(id) else { return }
    roll(at: now)
    var day = current ?? Day(day: Self.localDay(now))
    guard day.regions[id] != nil || day.regions.count < Self.maxRegions else { return }
    change(&day.regions[id, default: Region()])
    current = day
  }

  /// A new day: the one before becomes due, and anything older than it goes unsent.
  private mutating func roll(at now: Date) {
    let today = Self.localDay(now)
    let yesterday = Self.dayBefore(now)
    if let pending, pending.day != yesterday { self.pending = nil }
    guard let current, current.day != today else { return }
    pending = current.day == yesterday ? current : nil
    self.current = nil
  }

  /// The local day of a time, `YYYY-MM-DD`.
  static func localDay(_ date: Date, calendar: Calendar = .current) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }

  static func dayBefore(_ date: Date, calendar: Calendar = .current) -> String {
    localDay(calendar.date(byAdding: .day, value: -1, to: date) ?? date, calendar: calendar)
  }
}
