import Foundation

// Installing from the Kettu Marketplace, as the host speaks it (`src/shared/market-community.ts`):
// its directory, a listing's page, where what came from it stands, and an MCP bundle's two steps.
// Skills and servers from it are kept like any other, by the id `kettu:<listing>`.

/// Who sees a listing: everyone, only its publisher's computers, or nobody new.
public typealias ListingVisibility = MarketPublishEntry.Visibility

/// The ids of what came from the Kettu Marketplace.
public enum CommunityIds {
  private static let prefix = "kettu:"

  /// The id a skill or server from the listing is kept by.
  public static func kept(_ listingId: String) -> String { prefix + listingId }

  /// The listing a kept skill's or server's id names; nil for any other source.
  public static func listing(of id: String) -> String? {
    guard id.hasPrefix(prefix) else { return nil }
    let rest = String(id.dropFirst(prefix.count))
    return rest.wholeMatch(of: /[a-z2-7]{10}/) != nil ? rest : nil
  }
}

/// One row of the directory's Community or Yours section.
public struct CommunityItem: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var handle: String
  public var slug: String
  public var name: String
  /// `skill`, `workflow`, `agent-plugin` or `mcp-server`; a host before plugins also lists a
  /// harness's own `plugin`, which Kettu no longer installs.
  public var kind: String
  public var harness: String?
  public var description: String
  public var visibility: ListingVisibility
  public var version: String?
  /// Nil for an Only me listing, whose installs nobody else sees.
  public var installs: Int?
  public var updatedAt: String
  /// Published by Kettu's own publisher; nil from a host older than the field.
  public var official: Bool?
  /// A workflow's step names in order, and those that wait for the user, as its publisher's check
  /// listed them.
  public var steps: [String]?
  public var waits: [String]?
  /// What a plugin's version holds, as its publisher's check listed it; only for a plugin.
  public var adds: [MarketPublishEntry.Adds]?
}

/// One page of the directory, with the account's own Only me listings on the first.
public struct CommunityDirectory: Hashable, Sendable, Codable {
  /// False while the host is not signed in to a Kettu account with Kettu's services on.
  public var signedIn: Bool
  /// Public listings, most installed first.
  public var items: [CommunityItem]
  /// The cursor of the next page; nil on the last.
  public var next: String?
  public var yours: [CommunityItem]
  public var error: String?
}

/// A listing as anyone who may see it reads it.
public struct MarketListing: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var handle: String
  public var slug: String
  public var name: String
  public var kind: String
  public var harness: String?
  public var description: String
  public var about: String?
  public var visibility: ListingVisibility
  public var version: String
  public var versions: [String]
  public var adds: [MarketPublishEntry.Adds]?
  public var installs: Int
  public var updatedAt: String
  /// The account's own.
  public var mine: Bool
  /// Published by Kettu's own publisher; nil from a host older than the field.
  public var official: Bool?
}

/// An MCP bundle (`.mcpb`) a server listing installs from: its own uploaded file, or an https
/// package its `server.json` names.
public enum BundleRef: Hashable, Sendable, Decodable {
  case upload(size: Int)
  case url(String)

  private enum Keys: String, CodingKey { case from, size, url }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .from) {
    case "url": self = .url(try c.decode(String.self, forKey: .url))
    default: self = .upload(size: try c.decodeIfPresent(Int.self, forKey: .size) ?? 0)
    }
  }
}

/// A listing's page: what the service says of it, or that it is gone.
public enum CommunityListing: Hashable, Sendable, Decodable {
  /// `server` is an MCP server's spec as it would be installed, nil when Kettu cannot run it;
  /// `bundle` is its MCP bundle, installed in two steps.
  case listed(MarketListing, server: CatalogServer?, bundle: BundleRef?)
  case takenDown
  /// Deleted, never there, or another account's Only me listing.
  case gone

  private enum Keys: String, CodingKey { case state, listing, server, bundle }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .state) {
    case "listed":
      self = .listed(
        try c.decode(MarketListing.self, forKey: .listing),
        server: try c.decodeIfPresent(CatalogServer.self, forKey: .server),
        bundle: try c.decodeIfPresent(BundleRef.self, forKey: .bundle))
    case "taken-down": self = .takenDown
    default: self = .gone
    }
  }
}

/// Where an installed item stands with its listing.
public enum CommunityStanding: Hashable, Sendable, Decodable {
  case listed(current: String, versions: [String], unlisted: Bool)
  case takenDown
  case gone
  case unknown(String)

  private enum Keys: String, CodingKey { case state, current, versions, error }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .state) {
    case let state where state == "listed" || state == "unlisted":
      self = .listed(
        current: try c.decode(String.self, forKey: .current),
        versions: try c.decodeIfPresent([String].self, forKey: .versions) ?? [], unlisted: state == "unlisted")
    case "taken-down": self = .takenDown
    case "gone": self = .gone
    default: self = .unknown(try c.decodeIfPresent(String.self, forKey: .error) ?? "")
    }
  }

  /// The version to update to from `installed`: the listing's current one when it is newer, or
  /// when the installed one was withdrawn, which moves its installs even to a lower one.
  public func update(from installed: String?) -> String? {
    guard case .listed(let current, let versions, _) = self, let installed, installed != current else { return nil }
    return MarketVersion.compare(current, installed) > 0 || !versions.contains(installed) ? current : nil
  }
}

public struct CommunityInstalled: Hashable, Sendable, Decodable {
  /// By listing id, for everything installed from the Kettu Marketplace but plugins, which the
  /// host reports in its own list.
  public var standings: [String: CommunityStanding]

  public init(standings: [String: CommunityStanding] = [:]) {
    self.standings = standings
  }

  private enum Keys: String, CodingKey { case standings }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    standings = try c.decodeIfPresent([String: CommunityStanding].self, forKey: .standings) ?? [:]
  }
}

/// A value a bundle asks for, from its manifest's `user_config`, in the manifest's order.
public struct BundleInput: Hashable, Sendable, Codable {
  public var key: String
  public var title: String
  public var description: String?
  /// `string`, `number`, `boolean`, `directory` or `file`.
  public var type: String
  public var secret: Bool
  public var required: Bool
  public var multiple: Bool
  public var `default`: String?
  public var min: Double?
  public var max: Double?
  /// The environment variable it fills, kept in the host's key store; nil when it fills none.
  public var env: String?
  /// Whether it is written into the stored arguments; never for a secret.
  public var args: Bool
}

/// A bundle unpacked on the host and checked, waiting for Install; nothing of it has run.
public struct BundlePlan: Hashable, Sendable, Codable {
  /// Names the unpacked folder for commit or cancel; nil when it cannot install.
  public var token: String?
  public var name: String
  public var version: String
  /// `node`, `python`, `uv` or `binary`.
  public var type: String
  /// What will run, without any value the user fills in.
  public var runs: String
  public var inputs: [BundleInput]
  /// Why it cannot run on this host.
  public var blocked: String?
  /// The values the arguments were given last time, by key, for an update.
  public var previous: [String: String]?

  /// The values for the host's arguments and for the key store, from the form's values by key.
  public func split(_ values: [String: String]) -> (args: [String: String], env: [String: String]) {
    var args: [String: String] = [:]
    var env: [String: String] = [:]
    for input in inputs {
      let value = values[input.key]?.trimmingCharacters(in: .whitespaces) ?? ""
      if let name = input.env, !value.isEmpty { env[name] = value }
      if input.args { args[input.key] = value }
    }
    return (args, env)
  }
}

/// Semantic versions, ordered as the host orders them.
public enum MarketVersion {
  private static func parts(_ version: String) -> (Int, Int, Int, String?)? {
    guard
      let match = version.wholeMatch(
        of: /(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?/),
      let a = Int(match.1), let b = Int(match.2), let c = Int(match.3)
    else { return nil }
    return (a, b, c, match.4.map { String($0.dropFirst()) })
  }

  /// Below zero when `a` comes first; a pre-release comes before its release.
  public static func compare(_ a: String, _ b: String) -> Int {
    guard let x = parts(a), let y = parts(b) else { return a < b ? -1 : a == b ? 0 : 1 }
    for (p, q) in [(x.0, y.0), (x.1, y.1), (x.2, y.2)] where p != q { return p - q }
    switch (x.3, y.3) {
    case (nil, nil): return 0
    case (nil, _): return 1
    case (_, nil): return -1
    case (let p?, let q?):
      switch p.compare(q, options: .numeric) {
      case .orderedAscending: return -1
      case .orderedDescending: return 1
      case .orderedSame: return 0
      }
    }
  }
}

/// A workflow listing's flow as its current version's file reads; nil with why when the file is
/// missing or the workflow format refuses it.
public struct CommunityWorkflow: Decodable, Hashable, Sendable {
  public var version: String
  public var workflow: Workflow?
  public var problem: String?
}
