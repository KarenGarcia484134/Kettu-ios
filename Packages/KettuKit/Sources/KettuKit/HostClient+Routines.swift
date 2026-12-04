import Foundation

extension HostClient {
  public func routines() async throws -> RoutineList { try await call("routines.list") }

  public func createRoutine(_ draft: RoutineDraft) async throws -> Routine {
    try await call("routines.create", try draft.json)
  }

  /// Changes are merged into one update, as the host applies them together.
  public func updateRoutine(_ routineId: String, _ changes: [RoutineChange]) async throws -> Routine {
    var merged: JSONObject = [:]
    for change in changes { merged.merge(try change.json) { _, new in new } }
    return try await call("routines.update", ["routineId": .string(routineId), "changes": .object(merged)])
  }

  public func deleteRoutine(_ routineId: String) async throws {
    try await send("routines.delete", ["routineId": .string(routineId)])
  }

  /// Fails with `busy` while the routine already has an active run.
  public func runNow(_ routineId: String) async throws -> RoutineRun {
    try await call("routines.runNow", ["routineId": .string(routineId)])
  }

  public func runs(_ routineId: String, before: Double? = nil) async throws -> RunPage {
    var params: JSONObject = ["routineId": .string(routineId)]
    if let before { params["before"] = .double(before) }
    return try await call("routines.runs", .object(params))
  }

  /// The routine's page is shown: its ended runs count as seen.
  public func markSeen(_ routineId: String) async throws {
    try await send("routines.markSeen", ["routineId": .string(routineId)])
  }

  /// Drops a queued run, or stops a working one as Stop does.
  public func cancelRun(_ runId: String) async throws {
    try await send("routines.cancelRun", ["runId": .string(runId)])
  }

  /// Confirms or declines a routine creation, update, deletion, or run confirmation card.
  public func answerRoutineChange(
    _ sessionId: String, entryId: String, decision: RoutineChangeEntry.Decision
  ) async throws {
    try await send(
      "routines.answerChange",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(decision.rawValue)])
  }
}
