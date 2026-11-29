import Foundation

// A host's load (`src/shared/host-load.ts`): totals of the whole computer, CPU, memory, disk,
// network and battery. A device watches it with a lease it renews while a page shows it; the host
// reads it only then, keeps nothing and sends it only to its owner's devices.

/// The host's constants for its load, as `src/shared/host-load.ts` names them.
public enum HostLoadProtocol {
  /// The welcome's feature of a host that reads its load; an older host has none of its methods.
  public static let feature = "load"
  /// How long a `host.load.watch` lasts unless the device asks again.
  public static let lease: TimeInterval = 30
  /// A watch is renewed this long before its lease would run out.
  public static let renew: TimeInterval = lease - 10
  /// How often a watched host sends `host.load`.
  public static let read: TimeInterval = 2
  /// The disk turns yellow under 10 GB free and red under 2 GB, in decimal bytes.
  public static let diskWarnBytes: Double = 10e9
  public static let diskCriticalBytes: Double = 2e9
  /// On battery, the battery turns yellow at 20% or less and red at 10% or less.
  public static let batteryWarnPercent: Double = 20
  public static let batteryCriticalPercent: Double = 10
}

/// How a figure stands against its limits, for its color.
public enum LoadLevel: Hashable, Sendable {
  case ok, warn, critical
}

public struct HostBattery: Decodable, Hashable, Sendable {
  /// Unknown on Windows.
  public var percent: Double?
  public var charging: Bool
  public var onBattery: Bool
  /// Until empty on battery, until full while charging; nil when the system has no estimate.
  public var minutesLeft: Double?

  public init(percent: Double?, charging: Bool, onBattery: Bool, minutesLeft: Double? = nil) {
    self.percent = percent
    self.charging = charging
    self.onBattery = onBattery
    self.minutesLeft = minutesLeft
  }

  /// Yellow at 20% or less and red at 10% or less, only while it runs on battery.
  public var level: LoadLevel {
    guard onBattery, let percent else { return .ok }
    if percent <= HostLoadProtocol.batteryCriticalPercent { return .critical }
    return percent <= HostLoadProtocol.batteryWarnPercent ? .warn : .ok
  }
}

public struct HostLoad: Decodable, Hashable, Sendable {
  public struct CPU: Decodable, Hashable, Sendable {
    /// The whole computer's, or a container's share of its CPU limit: 0 to 100.
    public var percent: Double
    /// Cores, or a container's CPU limit in cores.
    public var cores: Double

    public init(percent: Double, cores: Double) {
      self.percent = percent
      self.cores = cores
    }
  }

  public enum MemoryState: String, Hashable, Sendable {
    case plenty, tight, critical, unknown
  }

  public struct Memory: Decodable, Hashable, Sendable {
    /// Bytes.
    public var used: Double
    public var total: Double
    /// The system's own judgment, or by the share available where it has none.
    public var state: MemoryState

    public init(used: Double, total: Double, state: MemoryState) {
      self.used = used
      self.total = total
      self.state = state
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      used = try container.decode(Double.self, forKey: .used)
      total = try container.decode(Double.self, forKey: .total)
      let raw = try container.decodeIfPresent(String.self, forKey: .state)
      state = raw.flatMap(MemoryState.init(rawValue:)) ?? .unknown
    }

    private enum CodingKeys: String, CodingKey { case used, total, state }

    /// The share in use, in percent.
    public var percent: Double { total > 0 ? min(100, max(0, used / total * 100)) : 0 }

    /// Yellow when the system finds it tight and red when critical.
    public var level: LoadLevel {
      switch state {
      case .critical: .critical
      case .tight: .warn
      case .plenty, .unknown: .ok
      }
    }
  }

  /// Of the volumes holding a project or Kettu's data, the one with the least free space.
  public struct Disk: Decodable, Hashable, Sendable {
    public var name: String
    /// Bytes free for the user, with the purgeable space macOS counts as available.
    public var free: Double
    public var total: Double

    public init(name: String, free: Double, total: Double) {
      self.name = name
      self.free = free
      self.total = total
    }

    /// The share in use, 0 to 1.
    public var usedShare: Double { total > 0 ? min(1, max(0, (total - free) / total)) : 0 }

    /// Yellow under 10 GB free and red under 2 GB.
    public var level: LoadLevel {
      if free < HostLoadProtocol.diskCriticalBytes { return .critical }
      return free < HostLoadProtocol.diskWarnBytes ? .warn : .ok
    }
  }

  /// The whole computer's disk reads and writes, in bytes per second.
  public struct IO: Decodable, Hashable, Sendable {
    public var readPerSecond: Double
    public var writePerSecond: Double

    public init(readPerSecond: Double, writePerSecond: Double) {
      self.readPerSecond = readPerSecond
      self.writePerSecond = writePerSecond
    }
  }

  /// Received and sent over the physical interfaces, in bytes per second.
  public struct Network: Decodable, Hashable, Sendable {
    public var receivePerSecond: Double
    public var sendPerSecond: Double

    public init(receivePerSecond: Double, sendPerSecond: Double) {
      self.receivePerSecond = receivePerSecond
      self.sendPerSecond = sendPerSecond
    }
  }

  /// When it was read, in milliseconds since the epoch.
  public var at: Double
  public var cpu: CPU
  public var memory: Memory
  /// Nil when it could not be read, as is `io` or `network` for a reading now and then.
  public var disk: Disk?
  public var io: IO?
  public var network: Network?
  /// Nil without a battery, and on Windows while it runs on mains.
  public var battery: HostBattery?
  /// A daemon in a container: CPU and memory are its limits, disk activity and network its own.
  public var container: Bool

  public init(
    at: Double, cpu: CPU, memory: Memory, disk: Disk? = nil, io: IO? = nil, network: Network? = nil,
    battery: HostBattery? = nil, container: Bool = false
  ) {
    self.at = at
    self.cpu = cpu
    self.memory = memory
    self.disk = disk
    self.io = io
    self.network = network
    self.battery = battery
    self.container = container
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    at = try container.decode(Double.self, forKey: .at)
    cpu = try container.decode(CPU.self, forKey: .cpu)
    memory = try container.decode(Memory.self, forKey: .memory)
    // A part that does not read is left out rather than failing the whole reading.
    disk = try? container.decodeIfPresent(Disk.self, forKey: .disk)
    io = try? container.decodeIfPresent(IO.self, forKey: .io)
    network = try? container.decodeIfPresent(Network.self, forKey: .network)
    battery = try? container.decodeIfPresent(HostBattery.self, forKey: .battery)
    self.container = (try? container.decodeIfPresent(Bool.self, forKey: .container)) == true
  }

  private enum CodingKeys: String, CodingKey { case at, cpu, memory, disk, io, network, battery, container }

  /// The reading the host's JSON carries in a `host.load` event, or nil for any other event.
  public init?(event json: JSONValue) {
    guard json["type"]?.stringValue == "host.load",
      let load = try? (json["load"] ?? .null).decode(as: HostLoad.self)
    else { return nil }
    self = load
  }
}

/// `host.load.watch`'s answer: the load now.
public struct HostLoadWatch: Decodable, Hashable, Sendable {
  public var load: HostLoad

  public init(load: HostLoad) {
    self.load = load
  }
}

/// A host's load as the pages that follow it show it: the latest reading, and the CPU and memory of
/// each one since the watch began, for the lines drawn from what a page received.
public struct LiveLoad: Hashable, Sendable {
  public struct Reading: Hashable, Sendable {
    /// When the host read it, in milliseconds since the epoch.
    public var at: Double
    /// When this device got it, by its own clock, which a page that appeared later compares with.
    public var received: Date
    public var cpu: Double
    public var memory: Double
  }

  /// How far back the readings go: an hour at one every 2 s.
  public static let kept: Double = 60 * 60 * 1000

  public var load: HostLoad
  /// Oldest first.
  public var readings: [Reading]

  public init(_ load: HostLoad, received: Date = Date()) {
    self.load = load
    readings = []
    receive(load, received: received)
  }

  /// A reading heard while watching; one no newer than the last is only shown, not drawn again.
  public mutating func receive(_ load: HostLoad, received: Date = Date()) {
    self.load = load
    guard (readings.last?.at ?? -.infinity) < load.at else { return }
    readings.append(Reading(at: load.at, received: received, cpu: load.cpu.percent, memory: load.memory.percent))
    if let first = readings.first, first.at <= load.at - Self.kept {
      readings.removeAll { $0.at <= load.at - Self.kept }
    }
  }

  /// The readings this device got since `date`, as a page that appeared then draws them.
  public func readings(since date: Date) -> [Reading] {
    readings.filter { $0.received >= date }
  }
}

extension HostClient {
  /// The host's load now, then `host.load` every 2 s until the lease runs out; asking again renews
  /// it.
  public func watchLoad() async throws -> HostLoadWatch {
    try await call("host.load.watch")
  }

  public func unwatchLoad() async throws {
    try await send("host.load.unwatch", .null)
  }
}
