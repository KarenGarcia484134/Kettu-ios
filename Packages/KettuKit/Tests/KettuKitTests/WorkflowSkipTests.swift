import Foundation
import Testing

@testable import KettuKit

// Which steps the user can leave out of a workflow. The host and every app share this rule, so the
// cases are the host's own (`src/shared/workflow-skip.test.ts`), taken over as they are.

/// Steps in order, each with where its outcomes lead: steps, `end:done` or `end:dropped`.
private struct Flow: Sendable {
  typealias Step = (id: String, to: [[String]])
  /// What is left out already, the step asked about, and whether it can be left out too.
  typealias Ask = (skipped: [String], step: String, can: Bool)

  let why: String
  let steps: [Step]
  /// The steps the user does themselves.
  var yours: Set<String> = []
  let asks: [Ask]

  var workflow: Workflow {
    get throws {
      let steps: [JSONValue] = steps.map { step in
        let outcomes: [JSONValue] = step.to.enumerated().map { at, ids in
          let end: String? =
            switch ids.first {
            case "end:done": "done"
            case "end:dropped": "dropped"
            default: nil
            }
          return [
            "name": .string("Outcome \(at + 1)"), "to": .array(end == nil ? ids.map(JSONValue.string) : []),
            "end": end.map(JSONValue.string) ?? .null, "limit": .null,
          ]
        }
        return [
          "id": .string(step.id), "name": .string(step.id), "prompt": .string(step.id),
          "by": yours.contains(step.id) ? "you" : "agent", "handIn": "note", "outcomes": .array(outcomes),
          "youReview": false, "hint": .null, "reviewOf": [], "tools": ["mcp": [], "skills": []],
        ]
      }
      return try JSONValue.object([
        "format": 1, "name": "Flow", "description": "", "locales": [:], "sendBackLimit": 3, "steps": .array(steps),
      ]).decode()
    }
  }
}

private let flows: [Flow] = [
  Flow(
    why: "steps in a row, until one is left",
    steps: [("plan", [["build"]]), ("build", [["ship"]]), ("ship", [["end:done"]])],
    asks: [
      ([], "plan", true),
      ([], "build", true),
      ([], "ship", true),
      (["plan"], "build", true),
      (["plan", "build"], "ship", false),
      (["ship", "plan"], "build", false),
      (["build"], "build", true),
      ([], "nowhere", false),
    ]),
  Flow(
    why: "an arrow back and one that gives the task up are no way forward",
    steps: [
      ("build", [["check"]]),
      ("check", [["ship"], ["build"], ["check"], ["end:dropped"]]),
      ("ship", [["end:done"], ["build"]]),
      ("never", [["build"], ["end:dropped"]]),
    ],
    asks: [
      ([], "check", true),
      ([], "ship", true),
      ([], "never", false),
    ]),
  Flow(
    why: "outcomes that lead to different places leave the choice to the user",
    steps: [
      ("triage", [["fix"], ["ask"]]),
      ("fix", [["ship"], ["ship"]]),
      ("ask", [["ship"], ["end:done"]]),
      ("plan", [["ship"], ["ship", "tell"]]),
      ("ship", [["end:done"], ["end:done"]]),
      ("tell", [["end:done"]]),
    ],
    asks: [
      ([], "triage", false),
      ([], "fix", true),
      ([], "ask", false),
      ([], "plan", false),
      ([], "ship", true),
    ]),
  Flow(
    why: "a step that splits, the branches, and the one that brings them together",
    steps: [
      ("split", [["front", "back"]]),
      ("front", [["join"]]),
      ("back", [["join"]]),
      ("join", [["ship"], ["split"]]),
      ("ship", [["end:done"]]),
    ],
    asks: [
      ([], "split", true),
      (["split"], "front", true),
      (["split", "front"], "back", true),
      (["split", "front", "back"], "join", true),
      (["split", "front", "back", "join"], "ship", false),
    ]),
  Flow(
    why: "a step that brings branches together and splits again has to merge them",
    steps: [
      ("split", [["a", "b"]]),
      ("a", [["join"]]),
      ("b", [["join"]]),
      ("join", [["c", "d"]]),
      ("c", [["end:done"]]),
      ("d", [["end:done"]]),
    ],
    asks: [
      ([], "join", false),
      (["a", "b"], "join", false),
      ([], "a", true),
    ]),
  Flow(
    why: "so has one of two steps in a row that do so together, whichever is asked about last",
    steps: [
      ("split", [["a", "b"]]),
      ("a", [["join"]]),
      ("b", [["join"]]),
      ("join", [["tidy"]]),
      ("tidy", [["again"]]),
      ("again", [["c", "d"], ["join"]]),
      ("c", [["end:done"]]),
      ("d", [["end:done"]]),
    ],
    asks: [
      ([], "join", true),
      ([], "again", true),
      (["join"], "again", true),
      (["again"], "join", true),
      (["join", "tidy"], "again", false),
      (["join", "again"], "tidy", false),
      (["tidy", "again"], "join", false),
    ]),
  Flow(
    why: "the user merges nothing, so a step of theirs in between does not help",
    steps: [
      ("split", [["a", "b"]]),
      ("a", [["join"]]),
      ("b", [["join"]]),
      ("join", [["again"]]),
      ("again", [["c", "d"]]),
      ("c", [["end:done"]]),
      ("d", [["end:done"]]),
    ],
    yours: ["join"],
    asks: [
      ([], "again", false),
      ([], "join", true),
    ]),
]

@Suite struct WorkflowSkipRule {
  @Test(arguments: flows.indices) func agreesWithTheHost(_ index: Int) throws {
    let flow = flows[index]
    let workflow = try flow.workflow
    for ask in flow.asks {
      #expect(
        workflow.canSkip(ask.step, with: ask.skipped) == ask.can,
        "\(flow.why): with \(ask.skipped) skipped, \(ask.step)")
    }
  }

  @Test func followsTheOneWayOn() throws {
    let row = try flows[0].workflow
    #expect(row.wayForward(from: "plan")?.to == ["build"])
    #expect(row.wayForward(from: "ship")?.end == .done)
    #expect(try flows[2].workflow.wayForward(from: "triage") == nil)
  }
}

@Suite struct TaskSkipsTests {
  private static let row = [("plan", "build"), ("build", "review"), ("review", "ship"), ("ship", nil)]

  /// Plan, build, review and ship in a row, where the review can also send back to the build.
  private func task(_ states: [String], skipped: Set<String> = [], at: Int? = nil, status: String = "running") throws
    -> TaskSummary
  {
    let steps: [JSONValue] = zip(Self.row, states).map { step, state in
      let fields: JSONObject = [
        "id": .string(step.0), "name": .string(step.0), "state": .string(state), "rounds": 1,
        "skipped": .bool(skipped.contains(step.0)),
      ]
      return .object(fields)
    }
    var edges: [JSONValue] = Self.row.map { from, to in
      let fields: JSONObject = [
        "from": .string(from), "outcome": "Done", "to": .array(to.map { [JSONValue.string($0)] } ?? []),
        "end": to == nil ? "done" : nil,
      ]
      return .object(fields)
    }
    let back: JSONObject = ["from": "review", "outcome": "Fix", "to": ["build"], "end": nil, "back": true]
    edges.append(.object(back))
    var fields: JSONObject = [
      "id": "t-1", "projectPath": "/p", "title": "Rounding", "workflowId": "w", "workflowName": "Fix", "end": nil,
      "needsYou": false, "error": false, "running": true, "agents": [], "unread": false, "createdAt": 1,
      "updatedAt": 2,
    ]
    fields["status"] = .string(status)
    fields["steps"] = .array(steps)
    fields["edges"] = .array(edges)
    if let at { fields["at"] = JSONValue.int(at) }
    return try JSONValue.object(fields).decode()
  }

  @Test func readsTheArrowsOfASummary() throws {
    let skips = try #require(TaskSkips(try task(["done", "done", "running", "not_reached"], at: 3)))
    #expect(!skips.canSkip("build"), "a step that is done is not left out")
    #expect(skips.canSkip("review"))
    #expect(skips.canSkip("ship"))
    #expect(skips.after("review") == ["ship"])
    #expect(skips.after("ship").isEmpty)
    var older = try task(["running", "not_reached", "not_reached", "not_reached"])
    older.edges = nil
    #expect(TaskSkips(older) == nil)
    let ended = try task(["done", "done", "not_reached", "not_reached"], status: "cancelled")
    #expect(TaskSkips(ended)?.canSkip("review") == false)
  }

  @Test func passesTheStepsLeftOutBefore() throws {
    let skips = try #require(
      TaskSkips(try task(["done", "running", "not_reached", "not_reached"], skipped: ["review"], at: 2)))
    #expect(!skips.canSkip("review"), "it is left out already")
    #expect(skips.after("build") == ["ship"])
    #expect(skips.stoppedByBringingBack("review").isEmpty, "the task has yet to reach it")
  }

  @Test func saysWhatBringingAStepBackStops() throws {
    let skips = try #require(
      TaskSkips(try task(["done", "done", "not_reached", "running"], skipped: ["review"], at: 4)))
    #expect(skips.since("review") == ["ship"])
    #expect(skips.stoppedByBringingBack("review") == ["ship"])
  }

  @Test func countsAndNamesTheStepAtHand() throws {
    let passed = try task(["done", "done", "not_reached", "running"], skipped: ["review"], at: 4)
    #expect(passed.place?.at == 3)
    #expect(passed.place?.total == 3)
    #expect(passed.stepAtHand?.id == "ship")
    #expect(passed.canFinishEarly)
    let first = try task(["running", "not_reached", "not_reached", "not_reached"], at: 1)
    #expect(first.stepAtHand?.id == "plan")
    #expect(!first.canFinishEarly, "without a step done it is a stop")
    var review = try task(["needs_you", "not_reached", "not_reached", "not_reached"], at: 1)
    #expect(!review.canFinishEarly, "an older host refuses it")
    review.steps[0].handedIn = true
    #expect(review.canFinishEarly)
    review.steps[0].skipped = true
    #expect(!review.canFinishEarly)
    let between = try task(["done", "waiting", "not_reached", "not_reached"], at: 1)
    #expect(between.stepAtHand?.id == "build")
    #expect(try task(["not_reached", "not_reached", "not_reached", "not_reached"]).place == nil)
  }

  @Test func drawsAStepLeftOutWithOnlyItsWayForward() throws {
    let flow = Flow(
      why: "a review that can send the work back",
      steps: [("build", [["review"]]), ("review", [["ship"], ["build"]]), ("ship", [["end:done"], ["review"]])],
      asks: [])
    let workflow = try flow.workflow
    let arrows = { (drawn: Workflow) in drawn.steps.map { $0.outcomes.map(\.name) } }
    #expect(workflow.drawn(without: []) { _, _ in false } == workflow)
    let drawn = workflow.drawn(without: ["review"]) { _, _ in false }
    #expect(arrows(drawn) == [["Outcome 1"], ["Outcome 1"], ["Outcome 1"]])
    let taken = workflow.drawn(without: ["review"]) { from, outcome in from == "review" && outcome == "Outcome 2" }
    #expect(arrows(taken) == [["Outcome 1"], ["Outcome 1", "Outcome 2"], ["Outcome 1"]])
  }
}
