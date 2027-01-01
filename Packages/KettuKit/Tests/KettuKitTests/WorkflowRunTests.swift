import Foundation
import Synchronization
import Testing

@testable import KettuKit

// A started workflow as its card in the conversation reads it, and the calls that leave steps out.

private func step(_ id: String, _ state: String, _ more: JSONObject = [:]) -> JSONValue {
  var fields: JSONObject = [
    "id": .string(id), "name": .string(id.capitalized), "state": .string(state), "rounds": 1, "agentId": "codex",
    "sessionId": .string("s-" + id), "startedAt": nil, "endedAt": nil,
  ]
  fields.merge(more) { $1 }
  return .object(fields)
}

private func task(_ steps: [JSONValue], status: String = "running", _ more: JSONObject = [:]) throws -> TaskSummary {
  var fields: JSONObject = [
    "id": "t-1", "projectPath": "/work/shop", "title": "Totals", "workflowId": "w", "workflowName": "Build",
    "status": .string(status), "end": nil, "steps": .array(steps), "at": 1, "needsYou": false, "error": false,
    "running": true, "branch": nil, "worktreePath": nil, "agents": [], "pinnedAt": nil, "archivedAt": nil,
    "unread": false, "createdAt": 0, "updatedAt": 0,
  ]
  fields.merge(more) { $1 }
  return try JSONValue.object(fields).decode()
}

@Suite struct WorkflowRunDecoding {
  @Test func readsWhatWasLeftOutAndWhatCameOfIt() throws {
    let read = try task(
      [step("plan", "done", ["did": "Two screens change"]), step("test", "not_reached", ["skipped": true])],
      status: "done", ["endedEarly": true, "result": "Totals now include tax."])
    #expect(read.steps[0].did == "Two screens change" && read.steps[1].isSkipped)
    #expect(read.endedEarly == true && read.result == "Totals now include tax.")
    // The list keeps its tasks on the device, so what it read has to come back as it was.
    #expect(try JSONValue(encoding: read).decode(as: TaskSummary.self) == read)
  }

  @Test func readsATaskOfAHostWithoutThem() throws {
    let read = try task([step("plan", "done")])
    #expect(read.steps[0].did == nil && !read.steps[0].isSkipped && read.steps[0].question == nil)
    #expect(read.endedEarly == nil && read.result == nil)
  }

  @Test(arguments: [JSONValue.null, 3, "", ["en": "Text"]] as [JSONValue])
  func neverFailsATaskOverThem(_ odd: JSONValue) throws {
    let read = try task(
      [step("plan", "done", ["did": odd, "skipped": odd, "stoppedHalfway": odd, "handedIn": odd, "question": odd])],
      ["endedEarly": odd, "result": odd])
    #expect(read.steps[0].did == nil && !read.steps[0].isSkipped && read.steps[0].question == nil)
    #expect(read.steps[0].stoppedHalfway == nil && read.steps[0].handedIn == nil)
    #expect(read.endedEarly == nil && read.result == nil)

    let end: TaskDeliveryEntry = try JSONValue.object([
      "id": "e", "taskId": "t-1", "title": "Totals", "status": "done", "steps": 1, "durationMs": 1,
      "deliverables": [], "result": odd,
    ]).decode()
    #expect(end.result == nil && end.taskId == "t-1")
  }
}

@Suite struct WorkflowRunState {
  @Test func tellsHowEachStepStands() throws {
    let steps = [
      step("a", "done"), step("b", "done", ["skipped": true]), step("c", "running"),
      step("d", "running", ["heldByUser": "stopped"]), step("e", "needs_you"), step("f", "error"),
      step("g", "waiting"), step("h", "not_reached"),
    ]
    let read = try task(steps)
    #expect(
      read.steps.map { $0.look(ended: false) }
        == [.done, .cut, .running, .held, .asking, .stuck, .waiting, .waiting])
    #expect(read.steps.map { $0.look(ended: true) } == [.done] + Array(repeating: .cut, count: 7))
    #expect(read.doneCount == 1 && read.keptSteps.count == 7)
  }

  @Test func anEarlyEndTellsWhichStepWasStoppedHalfway() throws {
    let steps = [
      step("cause", "done", ["startedAt": 1]),
      step("change", "not_reached", ["startedAt": 2, "stoppedHalfway": true]),
      // It began too, and only the host knows whether anyone was at work.
      step("test", "not_reached", ["startedAt": 3]),
      step("review", "not_reached", ["startedAt": 4, "stoppedHalfway": true, "skipped": true]),
    ]
    #expect(try task(steps, status: "done", ["endedEarly": true]).cutShortSteps.map(\.id) == ["change"])
    #expect(try task(steps, status: "done").cutShortSteps.isEmpty)
    #expect(try task(steps, status: "cancelled").cutShortSteps.isEmpty)
  }

  @Test func anEarlyEndCountsItsFinishedStepsAlone() throws {
    let steps = [
      step("cause", "done"), step("tidy", "not_reached", ["skipped": true]), step("change", "done"),
      step("test", "not_reached", ["stoppedHalfway": true]), step("review", "not_reached"),
    ]
    let early = try task(steps, status: "done", ["endedEarly": true, "at": 4])
    #expect(early.doneCount == 2 && early.keptSteps.map(\.id) == ["cause", "change"])
    #expect(early.place?.at == 2 && early.place?.total == 2)
    let stopped = try task(steps, status: "cancelled", ["at": 4])
    #expect(stopped.doneCount == 2 && stopped.place?.at == 3 && stopped.place?.total == 4)
  }

  @Test func tellsAQuestionFromTheNextOneAndFromTheSameInALaterRound() throws {
    let first = try task([step("review", "needs_you")]).steps[0]
    let later = try task([step("review", "needs_you", ["rounds": 2])]).steps[0]
    #expect(first.asked("Tax too?") == first.asked("Tax too?"))
    #expect(first.asked("Tax too?") != first.asked("Coupons too?"))
    #expect(first.asked("Tax too?") != later.asked("Tax too?"))
  }

  @Test func theHeadingTellsOfWhatWaitsForTheUserFirst() throws {
    let asking = try task([
      step("plan", "done"), step("tidy", "not_reached", ["skipped": true]), step("front", "running"),
      step("back", "needs_you"),
    ]).focus
    #expect(asking.look == .asking && asking.steps.map(\.id) == ["back"] && asking.at == 3 && asking.total == 3)
    let both = try task([step("front", "running"), step("back", "running"), step("ship", "not_reached")]).focus
    #expect(both.look == .running && both.steps.map(\.id) == ["front", "back"] && both.at == 1 && both.total == 3)
    // Between two steps none works, and the next one's place counts.
    let between = try task([step("plan", "done"), step("build", "waiting"), step("ship", "not_reached")]).focus
    #expect(between.steps.isEmpty && between.at == 2 && between.total == 3)
  }

  @Test func foldsTheEndsOfALongWorkflow() {
    let six: [StepLook] = [.done, .done, .done, .running, .waiting, .waiting]
    #expect(FoldedSteps(six) == FoldedSteps([]))
    let folded = FoldedSteps([.done, .done, .cut, .done, .running, .waiting, .waiting, .waiting])
    #expect(folded.before == 3 && folded.after == 2)
    // One row alone is never folded.
    let short = FoldedSteps([.done, .done, .running, .running, .running, .waiting, .waiting])
    #expect(short.before == 0 && short.after == 0)
    let over = FoldedSteps([.done, .done, .done, .cut, .cut, .cut, .cut])
    #expect(over.before == 2 && over.after == 0)
  }

  @Test func countsTheLatestRoundOfAStep() throws {
    let read = try task([
      step("plan", "done", ["startedAt": 100, "endedAt": 400]),
      step("build", "done", ["startedAt": 500, "roundStartedAt": 900, "endedAt": 1_000]), step("ship", "running"),
    ])
    #expect(read.steps.map(\.took) == [300, 100, nil])
    #expect(TaskSummary.took(read.steps) == 900 && TaskSummary.took([]) == nil)
  }
}

@Suite struct WorkflowPlacesInAThread {
  private let card = ThreadEntry.tool(
    try! JSONValue.object([
      "kind": "tool", "id": "card", "title": "mcp__kettu__suggest_workflow", "toolKind": "other",
      "status": "completed", "content": [], "locations": [],
    ]).decode())

  private func said(_ id: String, kettu: Bool? = nil, approval: Bool? = nil) -> ThreadEntry {
    .user(UserEntry(id: id, content: [], approval: approval, kettu: kettu))
  }

  private func end(_ id: String = "end") -> ThreadEntry {
    let fields: JSONValue = [
      "id": .string(id), "taskId": "t-1", "title": "Totals", "status": "done", "steps": 1, "durationMs": 1,
      "deliverables": [],
    ]
    return .taskDelivery(try! fields.decode())
  }

  private func places(_ entries: [ThreadEntry], _ started: WorkflowPlaces.Started = .task("t-1")) -> WorkflowPlaces {
    WorkflowPlaces(entries) { _ in started }
  }

  @Test func theCardShowsTheResultWhileTheUserSaidNothing() {
    let read = places([card, said("k", kettu: true), said("a", approval: true), end()])
    #expect(read.byTask["t-1"] == WorkflowPlace(end: "end") && read.hidden == ["end"])
  }

  @Test func theResultShowsWhereTheConversationHasGoneOnTo() {
    let read = places([card, said("u"), end()])
    #expect(read.byTask["t-1"] == WorkflowPlace(end: "end", below: true) && read.hidden.isEmpty)
  }

  @Test func aMessageAfterTheEndLeavesTheResultInTheCard() {
    let read = places([card, end(), said("u")])
    #expect(read.byTask["t-1"] == WorkflowPlace(end: "end", past: true) && read.hidden == ["end"])
  }

  @Test func anEndWithoutItsCardIsAnEntryOfItsOwn() {
    #expect(places([end()]).byTask["t-1"]?.below == true)
    #expect(places([card, end()], .nothing).hidden.isEmpty)
    // Not for a moment while the card above it is still being read.
    #expect(places([card, end()], .unread).hidden == ["end"])
    #expect(places([card, said("u"), end()], .unread).hidden.isEmpty)
  }
}

private final class AnsweringChannel: HostChannel {
  private let answer: @Sendable (String) throws -> JSONValue
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ answer: @escaping @Sendable (String) throws -> JSONValue) { self.answer = answer }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return try answer(method)
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@Suite struct WorkflowStepRequests {
  @Test func namesTheStepAndWhetherToLeaveItOut() async throws {
    let channel = AnsweringChannel { _ in .null }
    let client = HostClient(channel: channel)
    _ = try? await client.skipStep(taskId: "t-1", stepId: "review", skip: true)
    _ = try? await client.skipStep(taskId: "t-1", stepId: "review", skip: false)
    _ = try? await client.finishTaskEarly("t-1")
    _ = try? await client.answerWorkflowSuggestion("wfs-1", reply: .start, skip: ["test"])
    _ = try? await client.answerWorkflowSuggestion("wfs-1", reply: .start)
    #expect(
      channel.requests.map(\.method) == [
        "tasks.skipStep", "tasks.skipStep", "tasks.finishEarly", "workflows.answerSuggestion",
        "workflows.answerSuggestion",
      ])
    #expect(
      channel.requests.map(\.params) == [
        ["taskId": "t-1", "stepId": "review", "skip": true], ["taskId": "t-1", "stepId": "review", "skip": false],
        ["taskId": "t-1"], ["id": "wfs-1", "answer": "start", "skip": ["test"]], ["id": "wfs-1", "answer": "start"],
      ])
  }

  @Test func asksTheHostWhetherItCan() async throws {
    let can = { (code: String?) in
      try await HostClient(
        channel: AnsweringChannel { method in
          if let code { throw HostRequestError(code: code, message: method) }
          return .null
        }
      ).canLeaveStepsOut()
    }
    #expect(try await can("unknown_method") == false)
    #expect(try await can("invalid_params") == true)
    // What says nothing about the method leaves it open.
    await #expect(throws: HostRequestError.self) { try await can("timeout") }
  }
}
