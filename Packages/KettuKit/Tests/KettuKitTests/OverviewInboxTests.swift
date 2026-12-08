import Foundation
import Testing

@testable import KettuKit

private let testHostId = Relay.hostId(publicKey: Data("overview-inbox-tests".utf8))

private func decodeTool(_ json: JSONObject) -> ToolEntry {
  guard case .tool(let tool) = ThreadEntry(json: json) else {
    fatalError("Expected tool entry")
  }
  return tool
}

private let standardOptions: JSONValue = [
  ["id": "allow-once", "name": "Allow once", "kind": "allow_once"],
  ["id": "allow-always", "name": "Always allow", "kind": "allow_always"],
  ["id": "deny", "name": "Deny", "kind": "reject_once"],
]

@Suite struct OverviewInboxCoreTests {
  @Test func decodesPermissionRiskWithHostPrecedenceOverLegacyAndLocalChecks() {
    let safeOverride = decodeTool([
      "kind": "tool", "id": "t1", "title": "Run rm -rf build", "toolKind": "execute", "status": "pending",
      "content": [], "locations": [], "rawInput": "rm -rf build",
      "permission": ["requestId": "r1", "options": standardOptions, "risk": "safe", "risky": true],
    ])
    #expect(safeOverride.permission?.risk == .safe)
    #expect(safeOverride.permission?.risky == true)
    #expect(safeOverride.effectivePermissionRisk == .safe)
    #expect(safeOverride.isBatchSafePermission)

    let riskyHost = decodeTool([
      "kind": "tool", "id": "t2", "title": "Run pnpm test", "toolKind": "execute", "status": "pending",
      "content": [], "locations": [], "rawInput": "pnpm test",
      "permission": ["requestId": "r2", "options": standardOptions, "risk": "risky"],
    ])
    #expect(riskyHost.permission?.risk == .risky)
    #expect(riskyHost.effectivePermissionRisk == .risky)
    #expect(!riskyHost.isBatchSafePermission)

    let destructiveHost = decodeTool([
      "kind": "tool", "id": "t3", "title": "Run git worktree remove --force", "toolKind": "execute",
      "status": "pending", "content": [], "locations": [], "rawInput": "git worktree remove --force ../wt",
      "permission": ["requestId": "r3", "options": standardOptions, "risk": "destructive"],
    ])
    #expect(destructiveHost.permission?.risk == .destructive)
    #expect(destructiveHost.effectivePermissionRisk == .destructive)
    #expect(!destructiveHost.isBatchSafePermission)

    // Unknown future risk labels fall back conservatively to risky (never batch-safe, never destructive).
    let unknownRisk = decodeTool([
      "kind": "tool", "id": "t4", "title": "Run echo hi", "toolKind": "execute", "status": "pending",
      "content": [], "locations": [], "rawInput": "echo hi",
      "permission": ["requestId": "r4", "options": standardOptions, "risk": "critical_future"],
    ])
    #expect(unknownRisk.permission?.risk == .risky)
    #expect(unknownRisk.effectivePermissionRisk == .risky)
    #expect(!unknownRisk.isBatchSafePermission)
  }

  @Test func olderHostWithoutRiskUsesLegacyFlagAndLocalCheckWithoutEscalatingToDestructive() {
    let legacyRisky = decodeTool([
      "kind": "tool", "id": "o1", "title": "Run echo hi", "toolKind": "execute", "status": "pending",
      "content": [], "locations": [], "rawInput": "echo hi",
      "permission": ["requestId": "ro1", "options": standardOptions, "risky": true],
    ])
    #expect(legacyRisky.permission?.risk == nil)
    #expect(legacyRisky.effectivePermissionRisk == .risky)
    #expect(!legacyRisky.isBatchSafePermission)

    let localDangerousCmd = decodeTool([
      "kind": "tool", "id": "o2", "title": "Run rm -rf dist", "toolKind": "execute", "status": "pending",
      "content": [], "locations": [], "rawInput": "rm -rf dist",
      "permission": ["requestId": "ro2", "options": standardOptions, "risky": false],
    ])
    #expect(localDangerousCmd.effectivePermissionRisk == .risky)
    #expect(localDangerousCmd.effectivePermissionRisk != .destructive)
    #expect(!localDangerousCmd.isBatchSafePermission)

    let localDelete = decodeTool([
      "kind": "tool", "id": "o3", "title": "Delete file", "toolKind": "delete", "status": "pending",
      "content": [], "locations": [["path": "/tmp/a.txt"]],
      "permission": ["requestId": "ro3", "options": standardOptions],
    ])
    #expect(localDelete.effectivePermissionRisk == .risky)
    #expect(!localDelete.isBatchSafePermission)

    let legacySafe = decodeTool([
      "kind": "tool", "id": "o4", "title": "Run pnpm test", "toolKind": "execute", "status": "pending",
      "content": [], "locations": [], "rawInput": "pnpm test",
      "permission": ["requestId": "ro4", "options": standardOptions],
    ])
    #expect(legacySafe.effectivePermissionRisk == .safe)
    #expect(legacySafe.isBatchSafePermission)
  }

  @Test func batchEligibilityAllowsOnlyUnflaggedPermissionsWithAllowOnce() {
    let questionTool = decodeTool([
      "kind": "tool", "id": "q1", "title": "Ask", "toolKind": "other", "status": "pending",
      "content": [], "locations": [],
      "permission": [
        "requestId": "rq1", "options": standardOptions, "risk": "safe",
        "questions": [
          [
            "header": "Choice", "question": "Which option?", "multiSelect": false, "allowsText": false,
            "secret": false, "options": [["label": "A"]],
          ]
        ],
      ],
    ])
    #expect(!questionTool.isBatchSafePermission)

    let planTool = decodeTool([
      "kind": "tool", "id": "p1", "title": "Plan", "toolKind": "switch_mode", "status": "pending",
      "content": [], "locations": [],
      "permission": [
        "requestId": "rp1", "options": standardOptions, "risk": "safe",
        "plan": ["markdown": "# Build plan\n1. Step one"],
      ],
    ])
    #expect(!planTool.isBatchSafePermission)

    let noAllowOnce = decodeTool([
      "kind": "tool", "id": "n1", "title": "Run ls", "toolKind": "execute", "status": "pending",
      "content": [], "locations": [], "rawInput": "ls",
      "permission": [
        "requestId": "rn1", "risk": "safe",
        "options": [["id": "deny", "name": "Deny", "kind": "reject_once"]],
      ],
    ])
    #expect(!noAllowOnce.isBatchSafePermission)
  }

  @Test func mapsMultipleWaitingRequestsPerSessionToIndividualRows() {
    let entries: [ThreadEntry] = [
      ThreadEntry(json: [
        "kind": "tool", "id": "t-cmd", "title": "Run tests", "toolKind": "execute", "status": "pending",
        "content": [], "locations": [], "rawInput": "pnpm vitest run src/main/relay\necho done",
        "permission": ["requestId": "r-cmd", "options": standardOptions, "risk": "safe"],
      ]),
      ThreadEntry(json: [
        "kind": "tool", "id": "t-dest", "title": "Remove worktree", "toolKind": "execute", "status": "pending",
        "content": [], "locations": [], "rawInput": "git worktree remove --force ../wt",
        "permission": ["requestId": "r-dest", "options": standardOptions, "risk": "destructive"],
      ]),
      ThreadEntry(json: [
        "kind": "tool", "id": "t-q", "title": "Ask", "toolKind": "other", "status": "pending",
        "content": [], "locations": [],
        "permission": [
          "requestId": "r-q", "options": [],
          "questions": [
            [
              "header": "Day", "question": "Which day should the week start on?", "multiSelect": false,
              "allowsText": true, "secret": false, "options": [["label": "Monday"]],
            ]
          ],
        ],
      ]),
      ThreadEntry(json: [
        "kind": "tool", "id": "t-plan", "title": "Plan", "toolKind": "switch_mode", "status": "pending",
        "content": [], "locations": [],
        "permission": [
          "requestId": "r-plan", "options": standardOptions,
          "plan": ["markdown": "# POST /notes endpoint\n\n1. Add migration\n2. Add handler"],
        ],
      ]),
      ThreadEntry(json: [
        "kind": "project_mcp", "id": "t-calm", "servers": [["name": "linear", "target": "https://linear.app"]],
      ]),
      ThreadEntry(json: [
        "kind": "device_access", "id": "t-dev", "deviceId": "sim", "deviceName": "iPhone 18 Pro",
      ]),
    ]

    let rows = InboxRequestRow.rows(
      entries: entries,
      askedAt: ["t-cmd": 1000, "t-dest": 2000, "t-q": 3000, "t-plan": 4000, "t-dev": 5000],
      suggestions: nil,
      hiddenEntryIds: ["t-dev"],
      fallbackAskedAt: 999
    )

    #expect(rows.count == 4)
    #expect(rows[0].entryId == "t-cmd")
    #expect(rows[0].kind == .permission(.safe))
    #expect(rows[0].commandTitle == "pnpm vitest run src/main/relay")
    #expect(rows[0].askedAt == 1000)
    #expect(rows[0].isBatchEligible)

    #expect(rows[1].entryId == "t-dest")
    #expect(rows[1].kind == .permission(.destructive))
    #expect(rows[1].kind.isDestructive)
    #expect(!rows[1].isBatchEligible)

    #expect(rows[2].entryId == "t-q")
    #expect(rows[2].kind == .question)
    #expect(rows[2].questionText == "Which day should the week start on?")
    #expect(!rows[2].isBatchEligible)

    #expect(rows[3].entryId == "t-plan")
    #expect(rows[3].kind == .plan)
    #expect(rows[3].planTitle == "POST /notes endpoint")
    #expect(!rows[3].isBatchEligible)

    let counts = InboxRequestRow.filterCounts(for: rows.map(\.kind))
    #expect(counts[.all] == 4)
    #expect(counts[.permissions] == 2)
    #expect(counts[.questions] == 1)
    #expect(counts[.plans] == 1)
  }

  @Test func resolvesOverviewBadgePriorityFallbackAndNinetyNineCap() {
    #expect(OverviewBadgeState.resolve(waitingCount: 7, readyCount: 3) == .waiting(7))
    #expect(OverviewBadgeState.resolve(waitingCount: 7, readyCount: 3).displayText == "7")
    #expect(OverviewBadgeState.resolve(waitingCount: 120, readyCount: 0).displayText == "99+")
    #expect(OverviewBadgeState.resolve(waitingCount: 0, readyCount: 2) == .ready(2))
    #expect(OverviewBadgeState.resolve(waitingCount: 0, readyCount: 2).displayText == "2")
    #expect(OverviewBadgeState.resolve(waitingCount: 0, readyCount: 105).displayText == "99+")
    #expect(OverviewBadgeState.resolve(waitingCount: 0, readyCount: 0) == .hidden)
    #expect(OverviewBadgeState.resolve(waitingCount: 0, readyCount: 0).displayText == nil)
  }

  @Test func stripsAllowActionsForDestructivePushAndLiveActivity() throws {
    let pushJSON: JSONValue = [
      "v": 1, "host": .string(testHostId), "hostName": "MacBook Pro", "at": 1_762_560_000_000, "tag": "t1",
      "kind": "permission", "sessionId": "s1", "requestId": "r1", "risk": "destructive",
      "title": "Clean worktree", "body": "Run git worktree remove --force ../wt",
      "actions": [
        "allow": ["optionId": "allow-once", "label": "Allow once"],
        "deny": ["optionId": "deny", "label": "Deny"],
      ],
    ]
    let content = try #require(PushContent(localJSON: pushJSON))
    #expect(content.facts.risk == .destructive)
    let notice = try #require(PushNotice(content))
    #expect(notice.allow == nil)
    #expect(notice.deny == "deny")
    #expect(notice.category == PushNotice.denyOnlyCategory)

    let activityJSON: JSONValue = [
      "v": 1, "host": .string(testHostId), "hostName": "MacBook Pro", "at": 1_762_560_000_000, "tag": "t2",
      "kind": "waiting", "count": 1, "sessionId": "s1", "requestId": "r1", "risk": "destructive",
      "title": "Clean worktree", "body": "Run git worktree remove --force ../wt",
      "actions": [
        "allow": ["optionId": "allow-once", "label": "Allow once"],
        "deny": ["optionId": "deny", "label": "Deny"],
      ],
    ]
    let activityContent = try #require(PushContent(localJSON: activityJSON))
    let shown = LiveActivityShown(activityContent)
    #expect(shown.facts.risk == .destructive)
    #expect(shown.answer?.allow == nil)
    #expect(shown.answer?.deny == "deny")
  }
}
