import Foundation
import Synchronization
import Testing

@testable import KettuKit

// The Marketplace's requests as the agent host validates them (`src/agent-host/validate.ts`) and
// its answers as `src/shared/marketplace.ts` shapes them.

private final class RecordingChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let notionSpec: JSONValue = [
  "type": "http", "transport": "streamable-http", "url": "https://mcp.notion.com/mcp", "headers": [],
  "oauth": ["flow": "browser"],
]

private let postgresSpec: JSONValue = [
  "type": "stdio", "command": "npx", "args": ["-y", "@modelcontextprotocol/server-postgres"],
  "env": [
    ["name": "DATABASE_URL", "input": true, "secret": true, "required": true, "description": "The database"],
    ["name": "LOG", "value": "1"],
  ],
]

private let notion: JSONValue = [
  "id": "com.notion/mcp", "title": "Notion", "publisher": "Notion Labs", "official": true,
  "description": "Search your workspace", "version": "1.0.0", "updated": nil, "repository": nil,
  "website": "https://notion.so", "brand": "notion", "spec": notionSpec,
]

private let keptServer: JSONValue = [
  "id": "io.github.modelcontextprotocol/postgres", "name": "postgres", "title": "Postgres", "source": "registry",
  "version": "0.6.2", "spec": postgresSpec, "agents": ["claude-code", "codex"], "on": true,
]

private func j(_ value: JSONValue) -> JSONValue { value }

@Suite struct MarketplaceDecoding {
  @Test func readsTheCatalogAndASpecsInputs() throws {
    let catalog: MarketCatalog = try j([
      "sections": [["id": "featured", "items": [notion]]], "fetchedAt": 1_762_000_000_000, "error": nil,
    ]).decode()
    let server = try #require(catalog.sections.first?.items.first)
    #expect(server.official && server.brand == "notion")
    #expect(server.spec.isRemote && server.spec.oauthFlow == "browser")
    #expect(server.spec.runs == "https://mcp.notion.com/mcp")
    let local: McpSpec = try postgresSpec.decode()
    #expect(local.runs == "npx -y @modelcontextprotocol/server-postgres")
    #expect(local.inputs.map(\.name) == ["DATABASE_URL"])
    #expect(local.inputs.first?.secret == true && local.inputs.first?.required == true)
  }

  @Test func readsConnectionsAndConnectStarts() throws {
    let connections: [String: MarketConnection] = try j([
      "a": ["state": "connected", "account": "amigoer"], "b": ["state": "disconnected"],
      "c": ["state": "needs-reconnect", "reason": "expired"], "d": ["state": "error", "message": "refused"],
    ]).decode()
    #expect(connections["a"] == .connected(account: "amigoer"))
    #expect(connections["b"] == .disconnected)
    #expect(connections["c"] == .needsReconnect(reason: "expired"))
    #expect(connections["d"] == .error(message: "refused"))
    let device: ConnectStart = try j([
      "loginId": "l1", "kind": "device", "userCode": "K7QF-2MXP", "verificationUri": "https://github.com/login/device",
      "expiresAt": 1_762_000_900_000,
    ]).decode()
    #expect(
      device
        == .device(
          loginId: "l1", userCode: "K7QF-2MXP", verificationUri: "https://github.com/login/device",
          expiresAt: 1_762_000_900_000))
    let browser: ConnectStart = try j(["loginId": "l2", "kind": "browser", "url": "https://x"]).decode()
    #expect(browser.loginId == "l2")
    let change = try #require(
      MarketConnectionChange(event: [
        "type": "market.connectionChanged", "serverId": "s", "connection": ["state": "connected", "account": nil],
        "loginId": "l1",
      ]))
    #expect(change.connection == .connected(account: nil) && change.loginId == "l1")
    #expect(MarketConnectionChange(event: ["type": "usage.changed"]) == nil)
  }

  @Test func readsSkillsAndKettusServer() throws {
    let skills: MarketSkills = try j([
      "catalog": [
        [
          "id": "anthropics/skills:pdf", "name": "pdf", "description": "PDF files", "publisher": "Anthropic",
          "official": true, "repository": "https://github.com/anthropics/skills", "path": "skills/pdf",
          "version": nil,
        ]
      ],
      "own": [
        [
          "agentId": "claude-code", "name": "release-notes", "description": "", "path": "/u/.claude/skills/x",
          "enabled": true, "plugin": nil,
        ]
      ],
      "error": nil,
    ]).decode()
    #expect(skills.catalog.first?.name == "pdf" && skills.own.first?.plugin == nil)
    #expect(skills.builtIn == nil)
    let handed: MarketSkills = try j([
      "catalog": [], "own": [], "error": nil,
      "builtIn": [["name": "kettu-sessions", "description": "Hand work to another session"]],
    ]).decode()
    #expect(handed.builtIn?.map(\.name) == ["kettu-sessions"])
    let status: McpStatus = try j([
      "servers": [
        [
          "name": "kettu", "title": "Kettu", "builtIn": true, "running": true, "error": nil,
          "tools": [["name": "create_artifact", "description": "Creates"]],
        ]
      ],
      "places": [
        [
          "agentId": "claude-code", "path": "/u/.claude.json", "exists": true, "env": nil, "chosen": false,
          "project": ".mcp.json", "listCommand": "/mcp",
        ]
      ],
    ]).decode()
    #expect(status.servers.first?.tools.count == 1 && status.places.first?.listCommand == "/mcp")
  }

  @Test func namesARegistryServerAsTheDesktopDoes() {
    let kept = [
      MarketServer(
        id: "x", name: "github", title: "", source: "registry", version: nil, spec: McpSpec(json: [:]), agents: .all,
        on: true)
    ]
    #expect(MarketServer.name(for: "io.github.github/github-mcp-server", kept: kept) == "github-2")
    #expect(MarketServer.name(for: "com.notion/mcp", kept: []) == "mcp")
    #expect(MarketServer.name(for: "io.github.modelcontextprotocol/server-postgres", kept: []) == "server-postgres")
    #expect(MarketServer.name(for: "a/Kettu", kept: []) == "kettu-2")
  }

  @Test func computesMatchingFingerprintsForRemoteAndStdioSpecs() throws {
    let remoteA: McpSpec = try j(["type": "http", "url": "https://MCP.Notion.com/mcp/"]).decode()
    let remoteB: McpSpec = try j(["type": "sse", "url": "  https://mcp.notion.com:443/mcp#section  "]).decode()
    #expect(remoteA.fingerprint != nil && remoteA.fingerprint == remoteB.fingerprint)

    let npxA: McpSpec = try j([
      "type": "stdio", "command": "npx", "args": ["-y", "@modelcontextprotocol/server-postgres@0.6.2", "--ro"],
    ]).decode()
    let npxB: McpSpec = try j([
      "type": "stdio", "command": "npx", "args": ["--yes", "@modelcontextprotocol/server-postgres", "--ro"],
    ]).decode()
    #expect(npxA.fingerprint == #"["npx","@modelcontextprotocol/server-postgres","--ro"]"#)
    #expect(npxA.fingerprint == npxB.fingerprint)

    let stdio: McpSpec = try j(["type": "stdio", "command": "uvx", "args": ["mcp-server-git"]]).decode()
    #expect(stdio.fingerprint == #"["stdio","uvx","mcp-server-git"]"#)
  }

  @Test func readsCatalogV2MetadataAndBuiltInSkillState() throws {
    var serverJSON = notion.objectValue ?? [:]
    serverJSON["category"] = "productivity"
    serverJSON["tags"] = ["docs", "wiki"]
    serverJSON["runtimeTier"] = "tier1"
    serverJSON["locales"] = ["zh-CN": ["name": "Notion 知识库", "description": "搜索工作区文档"]]
    let server: CatalogServer = try JSONValue.object(serverJSON).decode()
    #expect(server.category == "productivity" && server.tags == ["docs", "wiki"] && server.runtimeTier == "tier1")
    #expect(server.shownTitle(locale: "zh-CN") == "Notion 知识库")

    let skills: MarketSkills = try j([
      "catalog": [
        [
          "id": "anthropics/skills:pdf", "name": "pdf", "description": "PDF files", "publisher": "Anthropic",
          "official": false, "trust": "official", "license": "MIT", "allowedTools": ["Bash"], "category": "docs",
          "tags": ["pdf"], "repository": "https://github.com/anthropics/skills", "path": "skills/pdf", "version": "1.0",
        ]
      ],
      "own": [],
      "error": nil,
      "stale": true,
      "builtIn": [
        ["name": "kettu-sessions", "description": "Hand work", "enabled": false],
        [
          "name": "kettu-browser", "description": "Browse pages", "enabled": true, "group": "browser",
          "disabledByGroup": true,
        ],
      ],
    ]).decode()
    #expect(skills.stale == true)
    #expect(skills.catalog.first?.isOfficial == true && skills.catalog.first?.license == "MIT")
    #expect(skills.builtIn?.first?.isEnabled == false)
    #expect(skills.builtIn?.last?.group == "browser" && skills.builtIn?.last?.disabledByGroup == true)
    #expect(skills.builtIn?.last?.isEnabled == false)
  }

  @Test func readsSkillFilesUpdatesExternalImportsAndBuiltins() throws {
    let files: SkillFilesResult = try j([
      "name": "pdf", "description": "Work with PDF files", "skillMd": "# PDF\nRead and split PDFs.",
      "files": [["path": "SKILL.md", "size": 120], ["path": "scripts/split.py", "size": 540]], "truncated": false,
    ]).decode()
    #expect(files.name == "pdf" && files.files.count == 2 && files.truncated == false)

    let updates: SkillUpdatesResult = try j([
      "updates": [
        "anthropics/skills:pdf": [
          "id": "anthropics/skills:pdf", "current": "1.0.0", "latest": "1.1.0", "hasUpdate": true, "error": nil,
        ]
      ]
    ]).decode()
    #expect(updates.updates["anthropics/skills:pdf"]?.hasUpdate == true)
    #expect(updates.updates["anthropics/skills:pdf"]?.latest == "1.1.0")

    let imported: ExternalSkillImportResult = try j([
      "status": "imported",
      "skill": [
        "id": "local:release-notes", "name": "release-notes", "description": "Write notes", "source": "local",
        "origin": "/u/.claude/skills/release-notes", "version": nil, "agents": "all", "on": true,
      ],
      "replacedId": nil,
    ]).decode()
    if case .imported(let skill, let replacedId) = imported {
      #expect(skill.name == "release-notes" && replacedId == nil)
    } else {
      Issue.record("Expected imported result")
    }

    let conflict: ExternalSkillImportResult = try j([
      "status": "conflict",
      "existing": [
        "id": "local:release-notes", "name": "release-notes", "description": "Old", "origin": "/a", "skillMd": "# Old",
      ],
      "incoming": [
        "name": "release-notes", "description": "New", "path": "/b", "skillMd": "# New",
      ],
    ]).decode()
    if case .conflict(let existing, let incoming) = conflict {
      #expect(existing.id == "local:release-notes" && incoming.path == "/b")
    } else {
      Issue.record("Expected conflict result")
    }

    let builtins: BuiltinSkillsResult = try j([
      "skills": [
        [
          "name": "kettu-sessions", "description": "Hand work to another session", "enabled": true,
          "group": "sessions", "disabledByGroup": false, "skillMd": "# Sessions",
          "files": [["path": "SKILL.md", "size": 42]],
        ]
      ]
    ]).decode()
    #expect(builtins.skills.count == 1 && builtins.skills.first?.skillMd == "# Sessions")
  }
}

@Suite struct MarketplaceRequests {
  @Test func readsAndWritesTheKeptServersWholeWithTheirSpecUntouched() async throws {
    let settings: JSONValue = ["general": ["sessionTitles": true], "marketplace": ["mcp": [keptServer], "skills": []]]
    let channel = RecordingChannel(["settings.get": settings, "settings.update": settings])
    let client = HostClient(channel: channel)
    let kept = try await client.marketplace()
    var server = try #require(kept.mcp.first)
    #expect(server.agents == .some(["claude-code", "codex"]))
    server.on = false
    server.agents = .all
    _ = try await client.setMarketServers([server])
    var written = keptServer.objectValue ?? [:]
    written["on"] = false
    written["agents"] = "all"
    #expect(channel.requests.last?.method == "settings.update")
    #expect(channel.requests.last?.params == ["patch": ["marketplace": ["mcp": [.object(written)]]]])
  }

  @Test func sendsTheParamsTheHostValidates() async throws {
    let channel = RecordingChannel([
      "market.catalog": ["sections": [], "fetchedAt": nil, "error": nil],
      "market.search": ["query": "notion", "items": [notion], "error": nil],
      "market.connect": ["loginId": "l", "kind": "open"],
      "market.addSkill": [
        "id": "anthropics/skills:pdf", "name": "pdf", "description": "", "source": "catalog", "origin": "o",
        "version": nil, "agents": "all", "on": true,
      ],
      "marketplace.setKeys": ["s": ["DATABASE_URL"]],
    ])
    let client = HostClient(channel: channel)
    _ = try await client.marketCatalog()
    _ = try await client.marketCatalog(refresh: true)
    _ = try await client.marketSearch("notion")
    _ = try await client.connectServer("com.notion/mcp")
    try await client.cancelConnect("l")
    let skill = try await client.addSkill(.catalog(id: "anthropics/skills:pdf"))
    #expect(skill.agents == .all)
    let keys = try await client.setMarketKeys(serverId: "s", values: ["DATABASE_URL": "postgres://", "OLD": nil])
    #expect(keys == ["s": ["DATABASE_URL"]])
    let asked = channel.requests
    #expect(
      asked.map(\.method) == [
        "market.catalog", "market.catalog", "market.search", "market.connect", "market.cancelConnect",
        "market.addSkill", "marketplace.setKeys",
      ])
    #expect(asked[0].params == [:])
    #expect(asked[1].params == ["refresh": true])
    #expect(asked[2].params == ["query": "notion"])
    #expect(asked[3].params == ["serverId": "com.notion/mcp"])
    #expect(asked[5].params == ["source": ["kind": "catalog", "id": "anthropics/skills:pdf"]])
    #expect(
      asked[6].params == ["patch": ["serverId": "s", "values": ["DATABASE_URL": "postgres://", "OLD": nil]]])
  }

  @Test func writesDisabledBuiltinSkillsListThroughSettingsPatch() async throws {
    let settings: JSONValue = [
      "marketplace": ["mcp": [], "skills": [], "disabledBuiltinSkills": ["kettu-browser"]]
    ]
    let channel = RecordingChannel(["settings.update": settings])
    let client = HostClient(channel: channel)
    let updated = try await client.setDisabledBuiltinSkills(["kettu-browser"])
    #expect(updated.disabledBuiltinSkills == ["kettu-browser"])
    #expect(channel.requests.last?.method == "settings.update")
    #expect(channel.requests.last?.params == ["patch": ["marketplace": ["disabledBuiltinSkills": ["kettu-browser"]]]])
  }

  @Test func callsSkillInspectionUpdateImportBuiltinAndLocalBundleMethods() async throws {
    let skillJson: JSONValue = [
      "id": "local:pdf", "name": "pdf", "description": "PDF", "source": "local", "origin": "/tmp/pdf",
      "version": nil, "agents": "all", "on": true,
    ]
    let channel = RecordingChannel([
      "market.skillFiles": ["name": "pdf", "description": "PDF", "skillMd": "# PDF", "files": []],
      "market.reloadSkill": skillJson,
      "market.checkSkillUpdates": ["updates": [:]],
      "market.importExternalSkill": ["status": "imported", "skill": skillJson, "replacedId": nil],
      "market.builtinSkills": ["skills": []],
      "market.bundlePrepareLocal": [
        "token": "tok-1", "name": "Demo", "version": "1.0.0", "type": "node", "runs": "server/index.js",
        "inputs": [], "blocked": nil, "previous": nil,
      ],
    ])
    let client = HostClient(channel: channel)
    _ = try await client.skillFiles(id: "local:pdf", kind: "installed")
    _ = try await client.reloadSkill("local:pdf")
    _ = try await client.checkSkillUpdates(ids: ["local:pdf"])
    _ = try await client.importExternalSkill(path: "/u/.claude/skills/pdf", agents: .all, conflict: .check)
    _ = try await client.builtinSkills()
    _ = try await client.bundlePrepareLocal(path: "/tmp/demo.mcpb")

    let asked = channel.requests
    #expect(
      asked.map(\.method) == [
        "market.skillFiles", "market.reloadSkill", "market.checkSkillUpdates", "market.importExternalSkill",
        "market.builtinSkills", "market.bundlePrepareLocal",
      ])
    #expect(asked[0].params == ["id": "local:pdf", "kind": "installed"])
    #expect(asked[1].params == ["id": "local:pdf"])
    #expect(asked[2].params == ["ids": ["local:pdf"]])
    #expect(asked[3].params == ["path": "/u/.claude/skills/pdf", "agents": "all", "conflict": "check"])
    #expect(asked[4].params == .null)
    #expect(asked[5].params == ["path": "/tmp/demo.mcpb"])
  }
}
