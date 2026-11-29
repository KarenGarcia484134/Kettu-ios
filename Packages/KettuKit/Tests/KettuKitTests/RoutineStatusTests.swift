import Foundation
import Testing

@testable import KettuKit

/// What a routine's row says about it, and which routine runs next, as the Routines tab shows them.
@Suite struct RoutineStatusTests {
  private let now = 1_000_000_000.0
  private let minute = 60_000.0

  private func run(_ status: String, startedAt: Double? = nil, workingMs: Double = 0, scheduledFor: Double? = nil)
    -> String
  {
    let started = startedAt.map { "\($0)" } ?? "null"
    let scheduled = scheduledFor.map { "\($0)" } ?? "null"
    return
      #"{"id":"run-\#(status)","routineId":"r","trigger":"schedule","scheduledFor":\#(scheduled),"status":"\#(status)","startedAt":\#(started),"workingMs":\#(workingMs)}"#
  }

  private func routine(
    _ name: String = "r", state: String = "on", enabled: Bool = true, nextRunAt: Double? = nil,
    pause: String = "null", activeRun: String = "null", lastRun: String = "null", failed: Int = 0
  ) throws -> Routine {
    let next = nextRunAt.map { "\($0)" } ?? "null"
    let json = #"""
      {"id":"\#(name)","name":"\#(name)","prompt":"p","agentId":"claude-code","projectPath":null,"options":[],
      "trigger":{"kind":"schedule","schedule":{"kind":"weekly","days":[1],"time":"09:00"}},
      "scope":{"level":"read","web":false},"timeLimitMinutes":60,"enabled":\#(enabled),"createdAt":0,"updatedAt":0,
      "checkedThrough":0,"state":"\#(state)","nextRunAt":\#(next),"pause":\#(pause),"activeRun":\#(activeRun),
      "lastRun":\#(lastRun),"unseen":{"failed":\#(failed),"ended":0},"sessions":0}
      """#
    return try JSONDecoder().decode(Routine.self, from: Data(json.utf8))
  }

  @Test func aRunWaitingForTheUserComesBeforeEverythingElse() throws {
    let waiting = run("waiting", startedAt: now - 10 * minute, workingMs: 2 * minute)
    let routine = try routine(nextRunAt: now + minute, activeRun: waiting, failed: 1)
    #expect(routine.rowStatus == .waiting(since: now - 8 * minute))
  }

  @Test func aRunAtWorkComesBeforeAFailureNobodySaw() throws {
    let routine = try routine(
      nextRunAt: now + minute, activeRun: run("running", startedAt: now - minute),
      lastRun: run("failed", scheduledFor: now - 60 * minute), failed: 1)
    #expect(routine.rowStatus == .running(since: now - minute))
    #expect(try self.routine(activeRun: run("queued")).rowStatus == .queued)
  }

  @Test func anUnseenFailureComesBeforeAPauseAndTheNextRun() throws {
    let pause = #"{"agentId":"claude-code","window":"five_hour","usedPercent":93,"resetsAt":null}"#
    let routine = try routine(
      state: "paused", pause: pause, lastRun: run("failed", scheduledFor: now - 60 * minute), failed: 1)
    #expect(routine.rowStatus == .failed(at: now - 60 * minute))
  }

  @Test func aPauseSaysWhetherTheWindowIsReached() throws {
    let near = #"{"agentId":"claude-code","window":"five_hour","usedPercent":93,"resetsAt":null}"#
    let reached = #"{"agentId":"claude-code","window":"five_hour","usedPercent":null,"resetsAt":null}"#
    #expect(try routine(state: "paused", pause: near).rowStatus == .paused(reached: false))
    #expect(try routine(state: "paused", pause: reached).rowStatus == .paused(reached: true))
  }

  @Test func otherwiseTheNextRunOrTheLastOne() throws {
    #expect(try routine(nextRunAt: now + minute).rowStatus == .next(now + minute))
    let last = run("succeeded", scheduledFor: now - 60 * minute)
    #expect(try routine(state: "off", enabled: false, lastRun: last).rowStatus == .last(now - 60 * minute))
    #expect(try routine(state: "off", enabled: false).rowStatus == .last(nil))
  }

  @Test func theNextRoutineIsTheOnOneWithTheSoonestRun() throws {
    let routines = [
      try routine("later", nextRunAt: now + 90 * minute),
      try routine("soon", nextRunAt: now + 30 * minute),
      try routine("off", state: "off", enabled: false, nextRunAt: nil),
      try routine("paused", state: "paused", nextRunAt: nil),
    ]
    #expect(Routine.next(routines)?.id == "soon")
    #expect(Routine.next([try routine("off", state: "off", enabled: false)]) == nil)
  }
}
