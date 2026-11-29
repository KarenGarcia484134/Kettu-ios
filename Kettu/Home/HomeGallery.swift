#if DEBUG
  import Foundation
  import KettuKit

  /// Two computers whose sessions each wait on a request of another kind, a workflow task waiting
  /// for a review, sessions at work, a failed one and a finished one, for the Needs you card's
  /// kinds and the Overview's states a test host cannot reach. A Debug build launched with
  /// `-KettuGallery home` opens the app on them; with `-KettuGallery overview`, on one computer with
  /// the Overview frames' six rows. Neither is in a Release build.
  enum HomeGallery {
    static var isOn: Bool { ["home", "overview"].contains(UserDefaults.standard.string(forKey: "KettuGallery")) }
    private static var overviewOnly: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "overview" }

    static func hosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      let base = ComputersGallery.answers()
      var mac = base
      var box = base
      let macList =
        overviewOnly
        ? overviewSessions : macSessions + working(grid: "Paginate GET /notes", sync: "Benchmark the batch writer")
      let boxList = overviewOnly ? [] : boxSessions
      mac["sessions.list"] = .array(macList.map { $0.summary(now) })
      box["sessions.list"] = .array(boxList.map { $0.summary(now) })
      mac["tasks.list"] = .array([.object(taskSummary(now))])
      box["tasks.list"] = []
      mac["tasks.get#\(taskId)"] = taskView(now)
      mac["git.pullRequest"] = readyPullRequest(now)
      mac["artifacts.list"] = [readyArtifact(now)]
      for session in macList {
        mac["sessions.requests#\(session.id)"] = session.requests(now)
        mac["sessions.outputs#\(session.id)"] = session.outputs(now)
      }
      for session in boxList {
        box["sessions.requests#\(session.id)"] = session.requests(now)
        box["sessions.outputs#\(session.id)"] = session.outputs(now)
      }
      let macbook = HostModel(
        info: HostInfo(id: "gallery-macbook", name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
        channel: FixtureChannel(answers: mac, offline: false))
      if overviewOnly { return [macbook] }
      return [
        macbook,
        HostModel(
          info: HostInfo(id: "gallery-box", name: "build-box", kind: .server, system: "Linux", version: "0.2.4"),
          channel: FixtureChannel(answers: box, offline: false)),
      ]
    }

    /// A session waiting on one request, asked `minutes` ago after its turn worked `turn` minutes;
    /// without one, a session whose `turn`-minute turn ended or failed `minutes` ago, unread unless
    /// it hangs under another, or one whose turn started `minutes` ago and runs. One without a
    /// project is scratch.
    private struct Session {
      enum Run { case asks, ended, failed, running }

      let id: String
      let title: String
      var agent = "claude-code"
      let project: String?
      var branch: String?
      var pr: Int?
      var parent: String?
      var pinned = false
      let minutes: Double
      var turn: Double = 1
      var running = false
      var failed = false
      var entry: JSONValue?
      var outputs: JSONValue?

      var run: Run { entry != nil ? .asks : running ? .running : failed ? .failed : .ended }

      func summary(_ now: Double) -> JSONValue {
        let at = run == .running ? now - 10_000 : now - minutes * 60_000
        let waits = run == .asks
        let status: JSONValue =
          switch run {
          case .asks: "awaiting_permission"
          case .running: "running"
          case .ended, .failed: "closed"
          }
        let attention: JSONValue =
          switch run {
          case .asks: "permission"
          case .failed: "error"
          case .running: "none"
          case .ended: parent == nil ? "unread" : "none"
          }
        let lastTurn: JSONValue =
          switch run {
          case .asks, .running: .null
          case .ended: ["reason": "end_turn", "endedAt": .double(at)]
          case .failed: ["reason": "failed", "endedAt": .double(at)]
          }
        let pullRequest: JSONValue =
          pr.map { ["number": .int($0), "state": "open", "url": .string("https://github.com/acme/app/pull/\($0)")] }
          ?? .null
        let pulls: JSONValue = .array(
          pr.map {
            [
              [
                "url": .string("https://github.com/acme/app/pull/\($0)"), "owner": "acme", "repo": "app",
                "number": .int($0), "state": "open", "failing": false,
              ]
            ]
          } ?? [])
        return [
          "id": .string(id), "agentId": .string(agent),
          "projectPath": .string(project ?? "/Users/me/.kettu/scratch/\(id)"),
          "scratch": .bool(project == nil), "title": .string(title),
          "status": status, "attention": attention, "permissionCount": waits ? 1 : 0,
          "createdAt": .double(at - 600_000), "updatedAt": .double(at),
          "parentId": parent.map(JSONValue.string) ?? .null, "origin": "user", "routine": nil, "task": nil,
          "description": nil, "missing": false, "branch": branch.map(JSONValue.string) ?? .null, "pr": pullRequest,
          "prs": pulls, "cache": nil, "model": nil, "pinnedAt": pinned ? .double(at - 86_400_000) : .null,
          "archivedAt": nil, "acpSessionId": nil, "plan": nil,
          "turnStartedAt": run == .asks || run == .running ? .double(turnStarted(now)) : .null, "activity": nil,
          "phase": nil, "lastTurn": lastTurn,
        ]
      }

      private func turnStarted(_ now: Double) -> Double {
        run == .running ? now - minutes * 60_000 : now - (minutes + turn) * 60_000
      }

      /// What its turn took or when it started, over what `outputs` gives.
      func outputs(_ now: Double) -> JSONValue {
        guard case .object(var read) = outputs ?? [:] else { return outputs ?? [:] }
        switch run {
        case .asks, .running: read["turnStartedAt"] = .double(turnStarted(now))
        case .ended, .failed: read["turnMs"] = .double(turn * 60_000)
        }
        return .object(read)
      }

      func requests(_ now: Double) -> JSONValue {
        guard let entry else { return ["entries": [], "askedAt": [:], "suggestions": []] }
        let entryId = entry["id"]?.stringValue ?? id
        return ["entries": [entry], "askedAt": [entryId: .double(now - minutes * 60_000)], "suggestions": []]
      }
    }

    private static let tracker = "/Users/me/Dev/habit-tracker"

    private static let permissionOptions: JSONValue = [
      ["id": "allow-once", "name": "Allow once", "kind": "allow_once"],
      ["id": "allow-always", "name": "Always allow", "kind": "allow_always"],
      ["id": "reject-once", "name": "Deny", "kind": "reject_once"],
    ]

    private static var macSessions: [Session] {
      [
        Session(
          id: "g-command", title: "Fix midnight streak reset", project: tracker, branch: "fix/streak-reset", minutes: 2,
          turn: 9,
          entry: [
            "kind": "tool", "id": "t-command", "title": "Run pnpm test streak --watch=false", "toolKind": "execute",
            "status": "pending", "content": [], "locations": [],
            "permission": ["requestId": "r-command", "options": permissionOptions], "permissionResult": nil,
            "rawInput": "pnpm test streak --watch=false",
            "description": "Reruns the streak tests with the midnight case.",
          ]),
        Session(
          id: "g-edit", title: "JSON flag for habits report", project: tracker, branch: "feat/report-json",
          minutes: 3,
          entry: [
            "kind": "tool", "id": "t-edit", "title": "Edit src/report/format.ts", "toolKind": "edit",
            "status": "pending",
            "content": [
              [
                "type": "diff", "path": .string("\(tracker)/src/report/format.ts"),
                "oldText": "export function format(report: Report, opts: Options) {\n  return renderText(report)\n}\n",
                "newText":
                  "export function format(report: Report, opts: Options) {\n  if (opts.json) return toJson(report)\n  return renderText(report)\n}\n",
              ]
            ],
            "locations": [["path": .string("\(tracker)/src/report/format.ts"), "line": 41]],
            "permission": ["requestId": "r-edit", "options": permissionOptions], "permissionResult": nil,
          ]),
        Session(
          id: "g-question", title: "Weekly habit grid view", agent: "codex", project: "/Users/me/Dev/habits-web",
          branch: "feat/grid", minutes: 6,
          entry: [
            "kind": "tool", "id": "t-question", "title": "Ask", "toolKind": "other", "status": "pending",
            "content": [], "locations": [],
            "permission": [
              "requestId": "r-question", "options": [],
              "questions": [
                [
                  "header": "Week start", "question": "Which day should the week start on?", "multiSelect": false,
                  "allowsText": true, "secret": false,
                  "options": [
                    ["label": "Monday", "description": "What the settings screen already uses."],
                    ["label": "Sunday"], ["label": "Follow the phone’s region"],
                  ],
                ]
              ],
            ],
          ]),
        Session(
          id: "g-settings", title: "Quiet hours for notifications", project: nil, minutes: 1,
          entry: [
            "kind": "settings_change", "id": "t-settings", "asked": true,
            "items": [
              [
                "id": "notifications.quiet", "place": "Notifications", "name": "Quiet hours",
                "section": "notifications", "row": "quiet", "from": ["value": false, "text": "Off"],
                "to": ["value": "22:00-08:00", "text": "22:00 – 08:00"],
              ],
              [
                "id": "notifications.sound", "place": "Notifications", "name": "Notification sound",
                "section": "notifications", "row": "sound", "from": ["value": true, "text": "On"],
                "to": ["value": false, "text": "Off"],
              ],
            ],
          ]),
        Session(
          id: "g-device", title: "Check onboarding on a phone", project: tracker, minutes: 14,
          entry: [
            "kind": "device_access", "id": "t-device", "deviceId": "sim", "deviceName": "iPhone 17 Pro simulator",
          ]),
        Session(
          id: "g-memory", title: "Package manager notes", project: tracker, minutes: 15,
          entry: [
            "kind": "memory", "id": "t-memory", "layer": "global", "action": "remember",
            "title": "Prefers pnpm over npm", "status": "proposed",
            "draft": [
              "title": "Prefers pnpm over npm", "description": "",
              "body": "Use pnpm for installs and scripts; the lockfile is pnpm-lock.yaml.",
            ],
          ]),
        Session(
          id: "g-mcp", title: "Wire up issue tracking", project: tracker, minutes: 16,
          entry: [
            "kind": "project_mcp", "id": "t-mcp",
            "servers": [
              ["name": "linear", "target": "https://mcp.linear.app/mcp"],
              ["name": "postgres", "target": "npx -y @modelcontextprotocol/server-postgres"],
            ],
          ]),
        Session(
          id: "g-site", title: "Deploy preview", project: tracker, minutes: 18,
          entry: ["kind": "browser_origin", "id": "t-site", "origin": "https://vercel.com"]),
        Session(
          id: "g-control", title: "Open the release PR", project: tracker, minutes: 19,
          entry: [
            "kind": "control_ask", "id": "t-control", "surface": "browser", "step": "sign_in", "target": "github.com",
            "reason": "Sign in so the pull request can be opened.",
          ]),
        ready,
        Session(
          id: "g-review", title: "Review the --json flag", agent: "codex", project: tracker, parent: "g-ready",
          minutes: 5),
        Session(
          id: "g-changelog", title: "Draft the changelog entry", project: tracker, parent: "g-ready", minutes: 4),
      ]
    }

    /// The finished session with a pull request, a document and two sub-sessions.
    private static var ready: Session {
      Session(
        id: "g-ready", title: "JSON flag for habits report", project: tracker, branch: "feat/report-json", pr: 208,
        minutes: 3, turn: 14, outputs: readyOutputs)
    }

    /// Two sessions at work, one for 4 minutes and one for 12, and a check that failed 41 minutes ago.
    private static func working(grid: String, sync: String) -> [Session] {
      [
        Session(
          id: "g-run-grid", title: grid, agent: "codex", project: "/Users/me/Dev/habits-web", branch: "feat/grid",
          minutes: 4, running: true),
        Session(id: "g-run-sync", title: sync, project: "/Users/me/Dev/notes-api", minutes: 12, running: true),
        Session(
          id: "g-failed", title: "Nightly dependency check", project: tracker, minutes: 41, turn: 8, failed: true),
      ]
    }

    /// The Overview frames' rows beside the task: ready, one request, two at work and one failed.
    private static var overviewSessions: [Session] {
      [ready] + macSessions.filter { ["g-command", "g-review", "g-changelog"].contains($0.id) }
        + working(grid: "Weekly habit grid view", sync: "Speed up the sync job")
    }

    private static var boxSessions: [Session] {
      [
        Session(
          id: "g-plan", title: "POST /notes endpoint", project: "/home/me/notes-api", branch: "feat/notes-post",
          pinned: true, minutes: 9,
          entry: [
            "kind": "tool", "id": "t-plan", "title": "Plan", "toolKind": "switch_mode", "status": "pending",
            "content": [], "locations": [], "planVersion": 1,
            "permission": [
              "requestId": "r-plan",
              "plan": [
                "markdown":
                  "# POST /notes\n\n1. Add the notes table migration\n2. Validate the request body\n3. Write the POST /notes handler\n4. Return 201 with the new note\n5. Cover it with tests\n"
              ],
              "options": [
                [
                  "id": "exit-plan-default", "name": "Ask", "kind": "allow_once",
                  "description": "Asks before every edit and command.",
                ],
                [
                  "id": "exit-plan-accept-edits", "name": "Accept edits", "kind": "allow_once", "preferred": true,
                  "description": "Edits files freely; still asks before commands.",
                ],
                ["id": "keep", "name": "Keep planning", "kind": "reject_once", "note": true],
              ],
            ],
          ]),
        Session(
          id: "g-terminal", title: "Speed up the sync job", project: "/home/me/notes-api", pr: 206, minutes: 12,
          entry: [
            "kind": "surface_access", "id": "t-terminal", "surface": "terminal", "targetId": "term-1",
            "targetName": "pnpm dev",
          ]),
      ]
    }

    /// What the finished session made: a document, its reply and its plan, all done.
    private static let readyOutputs: JSONValue = [
      "artifacts": [["id": "art_report", "title": "Report JSON format"]], "references": [],
      "reply":
        "The report command now takes `--json`. It prints the same rows the table shows, so scripts get one object per habit.",
      "plan": .array(
        [
          "Read the report command", "Add the --json flag", "Run the test suite", "Update the docs",
          "Open the pull request",
        ].map { ["content": .string($0), "priority": "medium", "status": "completed"] }),
    ]

    /// The pull request the finished session opened, as gh reads it.
    private static func readyPullRequest(_ now: Double) -> JSONValue {
      [
        "url": "https://github.com/acme/app/pull/208", "owner": "acme", "repo": "app", "number": 208,
        "title": "Add --json to the report command", "state": "open", "head": "feat/report-json", "base": "main",
        "checks": ["state": "passing", "passed": 4, "failed": 0, "pending": 0, "runs": []],
        "mergeable": "clean", "updatedAt": .double(now - 3 * 60_000), "createdAt": .double(now - 5 * 60_000),
        "author": ["login": "mira", "bot": false],
      ]
    }

    /// The document it wrote, at its second version.
    private static func readyArtifact(_ now: Double) -> JSONValue {
      [
        "id": "art_report", "title": "Report JSON format", "project": .string(tracker), "scratch": false,
        "sessionId": "g-ready", "version": 2, "pages": 1, "size": 4_200, "updatedAt": .double(now - 4 * 60_000),
        "editing": [], "type": "document",
      ]
    }

    private static let taskId = "t-export-shortcut"

    private static let stepNames = [
      ("spec", "Spec"), ("design", "Design"), ("build", "Build"), ("review", "Code review"), ("test", "Test"),
      ("ship", "Ship"),
    ]

    /// Spec ran from 22 to 16 minutes ago, Design from 16 until it handed in 8 minutes ago.
    private static func taskSummary(_ now: Double) -> JSONObject {
      let at = now - 8 * 60_000
      let times: [(Double, Double)] = [(now - 22 * 60_000, now - 16 * 60_000), (now - 16 * 60_000, at)]
      let steps: [JSONValue] = stepNames.enumerated().map { index, step in
        [
          "id": .string(step.0), "name": .string(step.1),
          "state": .string(index == 0 ? "done" : index == 1 ? "needs_you" : "not_reached"),
          "rounds": .int(index < 2 ? 1 : 0), "agentId": index < 2 ? "claude-code" : nil,
          "sessionId": index < 2 ? .string("g-step-\(step.0)") : nil,
          "startedAt": index < 2 ? .double(times[index].0) : nil, "endedAt": index < 2 ? .double(times[index].1) : nil,
        ]
      }
      return [
        "id": .string(taskId), "projectPath": .string(tracker), "title": "Export shortcut",
        "workflowId": "feature-development", "workflowName": "Feature development", "status": "running",
        "end": nil, "steps": .array(steps), "at": 2, "needsYou": true, "error": false, "running": true,
        "branch": "kettu/export-shortcut", "worktreePath": nil, "agents": ["claude-code"], "pinnedAt": nil,
        "archivedAt": nil, "unread": false, "createdAt": .double(at - 3_600_000), "updatedAt": .double(at),
      ]
    }

    private static func taskView(_ now: Double) -> JSONValue {
      let at = now - 8 * 60_000
      var view = taskSummary(now)
      view["text"] = "Add an export shortcut to the habit list."
      view["pace"] = "balanced"
      view["paceReason"] = nil
      view["workflow"] = [
        "format": 1, "name": "Feature development", "description": "Spec, design, build, review, test and ship.",
        "locales": [:], "sendBackLimit": 3,
        "steps": .array(
          stepNames.map { step in
            [
              "id": .string(step.0), "name": .string(step.1), "prompt": "Do the step.", "by": "agent",
              "handIn": step.0 == "design" ? "document" : "note",
              "outcomes": [["name": "Done", "to": [], "end": nil, "limit": nil]],
              "youReview": .bool(step.0 == "design"),
              "hint": nil, "reviewOf": [], "tools": ["mcp": [], "skills": []],
            ]
          }),
      ]
      view["workflowHash"] = "gallery"
      view["pins"] = [:]
      view["notes"] = []
      view["rounds"] = [
        [
          "id": "r-design", "stepId": "design", "n": 1, "state": "reviewing",
          "by": ["agentId": "claude-code", "model": "opus", "effort": nil], "pickedBy": ["kind": "first"],
          "reason": nil, "sessionId": "g-step-design", "branch": "kettu/export-shortcut",
          "queuedAt": .double(now - 16 * 60_000), "startedAt": .double(now - 16 * 60_000), "endedAt": .double(at),
          "outcome": "Done", "note": nil,
          "document": ["artifactId": "art_gallery", "version": 1, "title": "Export shortcut design"], "sentBack": nil,
          "stuck": nil, "asking": false, "merge": nil,
        ]
      ]
      view["waiting"] = []
      view["arrows"] = []
      view["needs"] = [["kind": "review", "stepId": "design", "roundId": "r-design"]]
      return .object(view)
    }
  }
#endif
