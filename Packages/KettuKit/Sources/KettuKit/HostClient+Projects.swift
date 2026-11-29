import Foundation

extension HostClient {
  // MARK: Projects

  /// Makes a folder on the host a project; the host checks that it is one.
  public func addProject(_ path: String) async throws -> Project {
    try await call("projects.add", ["path": .string(path)])
  }

  /// Takes the project out of Kettu: its sessions leave the list and the running ones stop. The
  /// folder stays.
  public func removeProject(_ path: String) async throws {
    try await send("projects.remove", ["path": .string(path)])
  }

  public func worktreeSettings(_ path: String) async throws -> ProjectWorktreeSettings {
    try await call("projects.worktreeSettings", ["path": .string(path)])
  }

  /// A device may change these only while the host lets it use the terminal, since the setup
  /// command runs there.
  public func setWorktreeSettings(_ path: String, _ settings: ProjectWorktreeSettings) async throws {
    try await send(
      "projects.setWorktreeSettings", ["path": .string(path), "settings": try JSONValue(encoding: settings)])
  }

  /// The project's local and remote-tracking branches, for a worktree's base.
  public func gitBranches(_ projectPath: String) async throws -> BranchList {
    try await call("git.branches", ["projectPath": .string(projectPath)])
  }

  // MARK: Importing sessions

  /// A page of the sessions an agent has for the folder, such as ones started in a terminal.
  public func importableSessions(agentId: String, projectPath: String, cursor: String? = nil) async throws
    -> ImportableSessions
  {
    var params: JSONObject = ["agentId": .string(agentId), "projectPath": .string(projectPath)]
    if let cursor { params["cursor"] = .string(cursor) }
    return try await call("agents.listSessions", .object(params))
  }

  /// Brings one of them into Kettu's list, where it can go on; with `fork`, a copy of it, as for one
  /// a terminal still holds. Hosts before 0.1.6 drop `fork` and import the session itself.
  public func importSession(agentId: String, projectPath: String, acpSessionId: String, fork: Bool = false)
    async throws -> SessionSummary
  {
    var params: JSONObject = [
      "agentId": .string(agentId), "projectPath": .string(projectPath), "acpSessionId": .string(acpSessionId),
    ]
    if fork { params["fork"] = .bool(true) }
    return try await call("sessions.import", .object(params))
  }

  // MARK: Agents

  /// Detects again, then names the harnesses whose program the host found, in the order to add
  /// their agents.
  public func detectedPrograms() async throws -> [String] { try await call("agents.detectedPrograms") }
}
