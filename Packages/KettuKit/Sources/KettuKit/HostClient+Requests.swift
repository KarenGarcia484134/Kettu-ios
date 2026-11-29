import Foundation

/// Answers to the thread's requests besides permissions: each goes to the host by its entry, and
/// the first answer from any window or device counts. One answered already throws `not_found`.
extension HostClient {
  /// Accepts or declines an agent's proposed write to global memory.
  public func answerMemory(_ sessionId: String, entryId: String, remember: Bool) async throws {
    try await send(
      "sessions.answerMemory",
      [
        "sessionId": .string(sessionId), "entryId": .string(entryId),
        "decision": .string(remember ? "remember" : "skip"),
      ])
  }

  /// Takes an agent's project memory write back, while the entry is as that write left it.
  public func undoMemory(_ sessionId: String, entryId: String) async throws {
    try await send("sessions.undoMemory", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }

  /// Done or Skip on a step the agent asked the user to do.
  public func answerControlAsk(_ sessionId: String, entryId: String, outcome: ControlAskEntry.Answer) async throws {
    try await send(
      "control.answerAsk",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "outcome": .string(outcome.rawValue)])
  }

  /// Answers the card holding the hooks a session's folder declares.
  public func answerProjectHooks(_ sessionId: String, entryId: String, choice: ProjectHooksEntry.Choice)
    async throws
  {
    try await send(
      "sessions.answerProjectHooks",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(choice.rawValue)])
  }

  /// What became of a problem report the agent drafted, once it was sent, saved or dropped.
  public func answerReport(_ sessionId: String, entryId: String, outcome: ProblemReportEntry.Outcome) async throws {
    try await send(
      "sessions.answerReport", ["sessionId": .string(sessionId), "entryId": .string(entryId), "outcome": outcome.json])
  }

  /// Publish (or Unlist) or Not now on a Marketplace card. A new listing takes who sees it, a new
  /// version its notes and a first publish the publisher name; the host refuses a name the
  /// service does not take, with the reason.
  public func answerPublish(
    _ sessionId: String, entryId: String, decision: MarketPublishEntry.Decision,
    visibility: MarketPublishEntry.Visibility? = nil, notes: String? = nil, handle: String? = nil
  ) async throws {
    var params: JSONObject = [
      "sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(decision.rawValue),
    ]
    if decision == .confirm {
      if let visibility { params["visibility"] = .string(visibility.rawValue) }
      if let notes { params["notes"] = .string(notes) }
      if let handle { params["handle"] = .string(handle) }
    }
    try await send("market.answerPublish", .object(params))
  }

  /// Submits an MCP server's form; fields left empty are not sent.
  public func respondWithValues(_ sessionId: String, requestId: String, values: [String: FormValue]) async throws {
    try await send(
      "permissions.respond",
      [
        "sessionId": .string(sessionId), "requestId": .string(requestId),
        "values": .object(values.mapValues(\.json)),
      ])
  }

  /// Answers a session's first use of a desktop app on the host.
  public func answerComputerApp(_ sessionId: String, entryId: String, choice: HostRequestEntry.AppChoice)
    async throws
  {
    try await send(
      "computer.answerApp",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(choice.rawValue)])
  }

  /// Not now on a computer use setup card: the call that waits on it fails.
  public func declineComputerSetup(_ sessionId: String, entryId: String) async throws {
    try await send("computer.declineSetup", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }

  /// Answers a new site the session's browser on the host wants to open.
  public func answerBrowserOrigin(_ sessionId: String, entryId: String, choice: HostRequestEntry.SiteChoice)
    async throws
  {
    try await send(
      "browser.answerOrigin",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(choice.rawValue)])
  }

  /// Takes back the allow a session's agent has for a device, so its next use asks again.
  public func revokeDeviceAccess(_ sessionId: String, deviceId: String) async throws {
    try await send("devices.revokeAccess", ["sessionId": .string(sessionId), "deviceId": .string(deviceId)])
  }

  /// Change or Don't change on a settings change card. Hosts before 0.1.14 throw `unknown_method`.
  public func answerSettingsChange(_ sessionId: String, entryId: String, decision: SettingsChangeEntry.Decision)
    async throws
  {
    try await send(
      "settings.answerChange",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(decision.rawValue)])
  }

  /// Undo on a settings line: the rows go back to what they were. Refused with `conflict` once one
  /// of them changed again since. Hosts before 0.1.14 throw `unknown_method`.
  public func undoSettingsChange(_ sessionId: String, entryId: String) async throws {
    try await send("settings.undoChange", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }

  /// Answers an agent's request to use a terminal or tab the user opened. Hosts before 0.1.14 throw
  /// `unknown_method`.
  public func answerSurfaceAccess(_ sessionId: String, entryId: String, choice: SurfaceAccessEntry.Choice)
    async throws
  {
    try await send(
      "surfaces.answerAccess",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(choice.rawValue)])
  }

  /// Takes back the use of a terminal the user opened from the session's agent, which asks again.
  /// Hosts before 0.1.14 throw `unknown_method`.
  public func revokeTerminalAccess(_ sessionId: String, terminalId: String) async throws {
    try await send("terminals.revokeAccess", ["sessionId": .string(sessionId), "terminalId": .string(terminalId)])
  }

  /// Whether the host may reach Kettu's cloud; off, its problem reports are only saved.
  public func cloudEnabled() async throws -> Bool {
    let settings = try await channel.request("settings.get", .null)
    return settings["cloud"]?["enabled"] != .bool(false)
  }
}
