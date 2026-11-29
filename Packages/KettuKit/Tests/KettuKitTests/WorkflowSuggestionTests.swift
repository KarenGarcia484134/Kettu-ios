import Foundation
import Testing

@testable import KettuKit

// The workflow cards a session's agent leaves, as `src/shared/workflow.ts` shapes them and
// `src/agent-host/validate.ts` takes their answers.

private let flow: JSONValue = [
  "format": 1, "name": "Feature development", "description": "Plan, build and review.", "locales": [:],
  "sendBackLimit": 3,
  "steps": [
    [
      "id": "plan", "name": "Plan", "prompt": "Write the plan.", "by": "agent", "handIn": "document",
      "outcomes": [["name": "Planned", "to": ["build"], "end": nil, "limit": nil]], "youReview": true,
      "hint": nil, "reviewOf": [], "tools": ["mcp": [], "skills": []],
    ],
    [
      "id": "build", "name": "Build", "prompt": "Build it.", "by": "agent", "handIn": "note",
      "outcomes": [["name": "Built", "to": [], "end": "done", "limit": nil]], "youReview": false,
      "hint": nil, "reviewOf": [], "tools": ["mcp": ["github"], "skills": []],
    ],
  ],
]

private func card(answer: JSONValue, source: JSONValue = ["kind": "library", "workflowId": "feature-development"])
  -> JSONValue
{
  [
    "id": "sug_1", "sessionId": "s1", "purpose": "start", "source": source, "workflow": flow, "hash": "ab12",
    "approves": false, "task": "Add an export shortcut", "title": "Export shortcut", "pace": "balanced",
    "paceReason": "A small change with a review", "agentId": "claude-code",
    "tools": [
      [
        "kind": "mcp", "ref": "github", "title": "GitHub", "description": nil, "server": nil, "skill": nil,
        "setup": "sign-in",
      ],
      [
        "kind": "skill", "ref": "anthropics/skills:pdf", "title": "PDF", "description": "Read PDFs",
        "server": ["something": "newer"], "skill": ["kind": "catalog", "id": "anthropics/skills:pdf"],
        "setup": "none",
      ],
    ],
    "facts": ["pastMs": 1_800_000, "runs": 4, "worktree": true], "answer": answer, "createdAt": 1_700_000_000_000,
  ]
}

@Suite struct WorkflowSuggestions {
  @Test func readsAWaitingCard() throws {
    let suggestion = try card(answer: ["kind": "waiting"]).decode(as: WorkflowSuggestion.self)
    #expect(suggestion.purpose == .start && suggestion.answer == .waiting)
    #expect(suggestion.source == .library(workflowId: "feature-development"))
    #expect(suggestion.workflow.steps.map(\.id) == ["plan", "build"])
    #expect(suggestion.tools.map(\.setup) == ["sign-in", "none"])
    #expect(suggestion.tools[1].server == nil)
    #expect(suggestion.facts.worktree == true && suggestion.facts.pastMs == 1_800_000)
  }

  @Test func readsStartsProgressFromAMarketplaceListing() throws {
    let answer: JSONValue = [
      "kind": "started", "taskId": "t-1",
      "items": [
        ["item": ["kind": "connected", "ref": "github", "title": "GitHub"], "state": "done", "error": nil],
        ["item": ["kind": "add", "name": "Feature development", "version": "1.2.0"], "state": "done", "error": nil],
        [
          "item": ["kind": "install", "ref": "anthropics/skills:pdf", "tool": "skill", "title": "PDF"],
          "state": "failed", "error": "Offline",
        ],
        ["item": ["kind": "start", "step": "plan"], "state": "waiting", "error": nil],
      ],
    ]
    let source: JSONValue = [
      "kind": "marketplace", "listingId": "lst_1", "version": "1.2.0", "handle": "kettu-labs",
      "slug": "feature-development", "official": true, "installs": nil,
    ]
    let suggestion = try card(answer: answer, source: source).decode(as: WorkflowSuggestion.self)
    guard case .started(let taskId, let items) = suggestion.answer else { Issue.record("not started"); return }
    #expect(taskId == "t-1")
    #expect(items.map(\.state) == [.done, .done, .failed, .waiting])
    #expect(items[2].item == .install(ref: "anthropics/skills:pdf", tool: "skill", title: "PDF"))
    #expect(
      suggestion.source
        == .marketplace(
          listingId: "lst_1", version: "1.2.0", handle: "kettu-labs", slug: "feature-development", official: true,
          installs: nil))
  }

  @Test func readsTheEventOfAnAnswer() throws {
    let event: JSONValue = ["type": "workflows.suggestion", "suggestion": card(answer: ["kind": "declined"])]
    #expect(WorkflowSuggestion(event: event)?.answer == .declined)
    #expect(WorkflowSuggestion(event: ["type": "workflows.changed"]) == nil)
  }

  @Test func startsWithTheFirstStepsAgent() async throws {
    let channel = CallRecorder([
      "workflows.answerSuggestion": card(answer: ["kind": "starting", "items": []]),
      "workflows.suggestions": [card(answer: ["kind": "waiting"]), ["id": "broken"]],
      "workflows.suggestionFile": ["text": "format: 1"],
    ])
    let client = HostClient(channel: channel)
    let started = try await client.answerWorkflowSuggestion(
      "sug_1", reply: .start, agentId: "codex", options: ["model": .string("gpt-5.5"), "fast": .bool(true)])
    #expect(started.answer == .starting([]))
    #expect(
      channel.last?.params
        == ["id": "sug_1", "answer": "start", "agentId": "codex", "options": ["model": "gpt-5.5", "fast": true]])
    _ = try await client.answerWorkflowSuggestion("sug_1", reply: .notSave)
    #expect(channel.last?.params == ["id": "sug_1", "answer": "not_save"])
    #expect(try await client.workflowSuggestions("s1").count == 1)
    #expect(try await client.workflowSuggestionFile("sug_1") == "format: 1")
  }

  @Test func savesAndPublishesATasksWorkflow() async throws {
    let channel = CallRecorder()
    try await HostClient(channel: channel).publishTaskWorkflow("t-1")
    #expect(channel.last?.method == "tasks.publishWorkflow")
    #expect(channel.last?.params == ["taskId": "t-1"])
  }
}

@Suite struct SessionRequests {
  @Test func readsRequestsWithSuggestionsAndWithout() async throws {
    let suggestion = card(answer: ["kind": "waiting"])
    let newer = CallRecorder([
      "sessions.requests": ["entries": [], "askedAt": ["e1": 10], "suggestions": [suggestion]]
    ])
    let read = try await HostClient(channel: newer).requests("s1")
    #expect(read.askedAt?["e1"] == 10)
    #expect(read.suggestions?.count == 1)
    #expect(newer.last?.params == ["sessionId": "s1"])
    let older = CallRecorder(["sessions.requests": ["entries": []]])
    let old = try await HostClient(channel: older).requests("s1")
    #expect(old.entries.isEmpty && old.askedAt == nil && old.suggestions == nil)
  }
}
