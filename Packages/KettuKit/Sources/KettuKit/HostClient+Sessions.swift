import Foundation

// Session calls beyond the thread itself: searching conversations, what ending sessions stops,
// idle sessions and the context estimates, as `src/shared/agent-host.ts` shapes them.

/// The latest message of a session that holds every word of a search.
public struct ConversationHit: Codable, Hashable, Sendable {
  public enum Role: String, Codable, Hashable, Sendable { case user, agent }

  public var sessionId: String
  /// Its position in the thread, which `page(_:before:from:)` reaches back to.
  public var pos: Int
  public var entryId: String
  public var role: Role
  /// The message's text around the first match, on one line and cut at both ends.
  public var snippet: String
  /// How many of the session's messages hold every word; nil from hosts before it was sent.
  public var matches: Int?
}

/// A message of one session that holds every word of a search.
public struct SessionFindMatch: Codable, Hashable, Sendable {
  public var pos: Int
  public var entryId: String
  public var role: ConversationHit.Role
}

/// The search index is still being built: sessions done of those it started with.
public struct SearchIndexing: Codable, Hashable, Sendable {
  public var done: Int
  public var total: Int
}

/// What a search across conversations found: at most 100 sessions, the most recently updated
/// first. While `indexing` is set the hits may be fewer than there are.
public struct ConversationSearch: Codable, Hashable, Sendable {
  public var hits: [ConversationHit]
  public var indexing: SearchIndexing?
}

/// The messages of one session that hold every word of a search, oldest first: at most 500, the
/// newest when there are more (`capped`).
public struct SessionFind: Codable, Hashable, Sendable {
  public var matches: [SessionFindMatch]
  public var capped: Bool
  public var indexing: SearchIndexing?
}

/// A title a model wrote for an outline's message that had none.
public struct OutlineTitle: Codable, Hashable, Sendable {
  public var pos: Int
  public var title: String
}

/// What waits for the user's answer in one session, in thread order: what its summary's
/// `permissionCount` counts.
public struct OpenRequests: Decodable, Sendable {
  /// The thread entries that wait, as `ThreadEntry(json:)` reads them.
  public var entries: [JSONObject]
  /// When each entry began to wait, in ms, by entry id; nil from older hosts.
  public var askedAt: [String: Double]?
  /// The workflow suggestions that wait for Start or Do it here; nil from older hosts.
  public var suggestions: [WorkflowSuggestion]?
  /// The session's last agent message when reported by the host; nil from older hosts.
  public var lastAgentMessage: String?
}

/// What ending a session's agent stops: its turn, what waits for the user's answer and what it
/// runs in the background, its sub-agents counted with it. Its terminals are not here.
public struct RunningWork: Codable, Hashable, Sendable, Identifiable {
  public var sessionId: String
  public var agentId: String
  public var title: String?
  public var turn: Bool
  /// Requests waiting for the user: approvals, questions, plan approvals and MCP requests.
  public var waiting: Int
  /// Background commands, by what the agent said they do or their command.
  public var commands: [String]
  /// Other background tasks, such as monitors.
  public var tasks: [String]
  /// Its sub-agents that run or wait for the user, by what they were started for.
  public var subagents: [String]
  /// Jobs that wake the session later, such as cron and loop wakeups.
  public var scheduled: Int
  /// The agent said work runs on in the background without naming it.
  public var unnamed: Bool

  public var id: String { sessionId }
}

/// What idle Claude Code sessions follow on the host now.
public struct IdleReleaseState: Codable, Hashable, Sendable {
  /// `plenty`, `tight`, `critical` or `unknown`, as the host last read the system's memory.
  public var memory: String
  /// Nil under Never.
  public var rule: Rule?
  /// Claude Code versions whose resumes lost the prompt cache twice in a row: their sessions keep
  /// their agent until the cache expires, unless memory is critical.
  public var fallback: [String]

  /// In minutes.
  public struct Rule: Codable, Hashable, Sendable {
    public var outOfView: Double
    public var inView: Double
    /// The most idle processes kept, the least recently used going first; nil for no limit.
    public var limit: Int?
    /// Memory is critical: every idle session lets its agent go at once.
    public var now: Bool
  }
}

/// Estimates of what the session's skills and MCP servers' definitions take of its context; nil
/// lists where the agent gives none.
public struct ContextEstimates: Codable, Hashable, Sendable {
  public struct Item: Codable, Hashable, Sendable {
    public var name: String
    public var tokens: Int?
  }

  public var skills: [Item]?
  public var mcpServers: [Item]?
}

extension HostClient {
  /// The sessions whose messages hold every word of `query`, each with its latest such message;
  /// empty for fewer than 2 characters. Hosts before 0.1.8 throw `unknown_method`.
  public func searchConversations(_ query: String) async throws -> ConversationSearch {
    try await call("sessions.search", ["query": .string(query)])
  }

  /// The messages of one session that hold every word of `query`, for finding in it; empty for
  /// fewer than 2 characters. Hosts before 0.1.9 throw `unknown_method`.
  public func find(_ sessionId: String, query: String) async throws -> SessionFind {
    try await call("sessions.find", ["sessionId": .string(sessionId), "query": .string(query)])
  }

  /// Titles the model wrote for the outline's messages that had none; empty while a summary of the
  /// session runs.
  public func outlineTitles(_ sessionId: String) async throws -> [OutlineTitle] {
    let result = try await channel.request("sessions.outlineTitles", ["sessionId": .string(sessionId)])
    return try (result["titles"] ?? []).decode()
  }

  /// What ending these sessions and their sub-sessions would stop, for the ones with any. Hosts
  /// before 0.1.3 throw `unknown_method`.
  public func runningWork(_ sessionIds: [String]) async throws -> [RunningWork] {
    let result = try await channel.request(
      "sessions.runningWork", ["sessionIds": .array(sessionIds.map(JSONValue.string))])
    return try (result["sessions"] ?? []).decode()
  }

  /// The memory state, the rule idle Claude Code sessions follow and any version in fallback.
  /// Hosts before 0.1.4 throw `unknown_method`.
  public func idleRelease() async throws -> IdleReleaseState { try await call("sessions.idleRelease") }

  /// Nil for an agent that gives no estimates. Hosts before 0.1.12 throw `unknown_method`.
  public func contextEstimates(_ sessionId: String) async throws -> ContextEstimates? {
    try await call("sessions.contextEstimates", ["sessionId": .string(sessionId)])
  }
}
