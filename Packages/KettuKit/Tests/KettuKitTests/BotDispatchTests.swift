import Foundation
import Testing

@testable import KettuKit

@Suite struct BotDispatchTests {
  // MARK: - Target host & project eligibility filtering

  @Test func filtersAuthorizedTargetsAcrossLocalAndPairedRemoteHosts() {
    let localHost = BotHostTarget(
      hostId: nil,
      name: "MacBook Pro",
      platform: "darwin",
      online: true,
      isSelf: true,
      projects: [
        BotHostProject(path: "/Users/dev/kettu", name: "kettu"),
        BotHostProject(path: "/Users/dev/ios", name: "ios"),
      ]
    )
    let linuxHost = BotHostTarget(
      hostId: "host-linux",
      name: "Build Linux",
      platform: "linux",
      online: true,
      isSelf: false,
      projects: [
        BotHostProject(path: "/srv/relay", name: "relay"),
        BotHostProject(path: "/srv/cloud", name: "cloud"),
      ]
    )
    let winHost = BotHostTarget(
      hostId: "host-win",
      name: "Win Box",
      platform: "win32",
      online: true,
      isSelf: false,
      projects: [
        BotHostProject(path: #"C:\Code\Kettu"#, name: "Kettu"),
        BotHostProject(path: #"C:\Code\Other"#, name: "Other"),
      ]
    )
    let allTargets = [winHost, linuxHost, localHost]

    let bot = BotView(
      id: "bot-1",
      name: "Dev Manager",
      handle: "dev",
      authorizedHosts: [
        BotAuthorizedHost(hostId: nil, projectMode: .allProjects),
        BotAuthorizedHost(
          hostId: "host-win",
          projectMode: .selectedProjects,
          projects: [BotAuthorizedProject(path: "c:/code/kettu/", name: "Kettu")]
        ),
      ]
    )

    let authorized = BotTargetAuthorization.authorizedTargets(for: bot, from: allTargets, homeHostId: "home-mac")
    #expect(authorized.map(\.name) == ["MacBook Pro", "Win Box"])
    #expect(authorized[0].isSelf)
    #expect(authorized[0].projects.map(\.name) == ["kettu", "ios"])
    #expect(authorized[1].projects.map(\.name) == ["Kettu"])

    let unassigned = BotTargetAuthorization.unassignedRemoteHosts(for: bot, from: allTargets, homeHostId: "home-mac")
    #expect(unassigned.map(\.hostId) == ["host-linux"])

    let options = BotTargetAuthorization.dispatchOptions(for: bot, from: allTargets, homeHostId: "home-mac")
    #expect(options.count == 3)
    #expect(options[0].hostId == nil)
    #expect(options[2].hostId == "host-win")
    #expect(options[2].projectPath == #"C:\Code\Kettu"#)
  }

  @Test func preservesExplicitProjectsForOfflineRemoteHosts() {
    let localHost = BotHostTarget(
      hostId: nil, name: "MacBook Pro", platform: "darwin", online: true, isSelf: true,
      projects: [BotHostProject(path: "/Users/dev/kettu", name: "kettu")]
    )
    let offlineRemote = BotHostTarget(
      hostId: "host-linux", name: "Linux DevBox", platform: "linux", online: false, isSelf: false,
      projects: []
    )
    let bot = BotView(
      id: "bot-1",
      name: "Ops Bot",
      handle: "ops",
      authorizedHosts: [
        BotAuthorizedHost(
          hostId: "host-linux",
          hostName: "Linux DevBox",
          projectMode: .selectedProjects,
          projects: [BotAuthorizedProject(path: "/srv/relay-node", name: nil)]
        )
      ]
    )

    let authorized = BotTargetAuthorization.authorizedTargets(
      for: bot, from: [localHost, offlineRemote], homeHostId: "home-mac"
    )
    #expect(authorized.count == 1)
    #expect(authorized[0].hostId == "host-linux")
    #expect(!authorized[0].online)
    #expect(authorized[0].projects == [BotHostProject(path: "/srv/relay-node", name: "relay-node")])
  }

  @Test func respectsEmptyAllowlistAndLegacyTargetModes() {
    let localHost = BotHostTarget(
      hostId: nil, name: "Mac", platform: "darwin", online: true, isSelf: true,
      projects: [BotHostProject(path: "/repo/a", name: "a")]
    )
    let remoteHost = BotHostTarget(
      hostId: "remote-1", name: "Server", platform: "linux", online: true, isSelf: false,
      projects: [BotHostProject(path: "/srv/b", name: "b")]
    )
    let allTargets = [localHost, remoteHost]

    // Explicit empty allowlist is fail-closed.
    let emptyAuthorizedBot = BotView(id: "b1", name: "Empty", handle: "empty", authorizedHosts: [])
    #expect(BotTargetAuthorization.authorizedTargets(for: emptyAuthorizedBot, from: allTargets).isEmpty)
    #expect(BotTargetAuthorization.unassignedRemoteHosts(for: emptyAuthorizedBot, from: allTargets).count == 1)

    // Legacy local mode restricts to Home Host only.
    let legacyLocal = BotView(id: "b2", name: "Local", handle: "local", targetMode: .local, targets: [])
    let localOnly = BotTargetAuthorization.authorizedTargets(for: legacyLocal, from: allTargets)
    #expect(localOnly.map(\.name) == ["Mac"])

    // Legacy selected mode with empty targets is fail-closed.
    let legacySelectedEmpty = BotView(id: "b3", name: "Sel", handle: "sel", targetMode: .selected, targets: [])
    #expect(BotTargetAuthorization.authorizedTargets(for: legacySelectedEmpty, from: allTargets).isEmpty)

    // Older host omitting both authorizedHosts and targetMode with empty targets allows all discovered hosts.
    let legacyAny = BotView(id: "b4", name: "Any", handle: "any", targets: [])
    let anyTargets = BotTargetAuthorization.authorizedTargets(for: legacyAny, from: allTargets)
    #expect(anyTargets.count == 2)

    // Legacy targets referencing homeHostId explicitly map back to Home Host.
    let legacyHomeRef = BotView(
      id: "b5",
      name: "HomeRef",
      handle: "homeref",
      targetMode: .selected,
      targets: [BotTargetRef(hostId: "home-id", projectPath: "/repo/a/", projectName: "a")]
    )
    let homeOnly = BotTargetAuthorization.authorizedTargets(
      for: legacyHomeRef, from: allTargets, homeHostId: "home-id"
    )
    #expect(homeOnly.count == 1)
    #expect(homeOnly[0].isSelf)
    #expect(homeOnly[0].projects.map(\.path) == ["/repo/a"])
  }

  @Test func normalizesPathsAndDerivesTaskTitles() {
    #expect(
      BotTargetAuthorization.normalizeProjectPath("/Users/dev/ios/../kettu/", platform: "darwin") == "/Users/dev/kettu")
    #expect(
      BotTargetAuthorization.normalizeProjectPath(#"\\?\C:\Users\Dev\Repo\"#, platform: "win32")
        == #"c:\users\dev\repo"#
    )
    #expect(BotTargetAuthorization.projectBasename("/srv/dev/relay/", platform: "linux") == "relay")
    #expect(BotTargetAuthorization.projectBasename(#"C:\Dev\Kettu\"#, platform: "win32") == "Kettu")

    #expect(BotTargetAuthorization.derivedTaskTitle(title: "  Fix CI  ", prompt: "Long prompt") == "Fix CI")
    #expect(
      BotTargetAuthorization.derivedTaskTitle(title: "   ", prompt: "\n  Run unit tests   now \nsecond line")
        == "Run unit tests now"
    )
    let longPrompt = String(repeating: "a", count: 120)
    let derived = BotTargetAuthorization.derivedTaskTitle(title: "", prompt: longPrompt, maxDerivedChars: 40)
    #expect(derived.count <= 40)
    #expect(derived.hasSuffix("..."))
  }

  // MARK: - Permission cap display helpers

  @Test func summarizesPermissionCapAndDispatchBlockers() {
    let readBot = BotView(
      id: "b-read",
      name: "Reviewer",
      handle: "reviewer",
      scope: PermissionScope(level: .read, web: false),
      limits: BotLimits(maxConcurrent: 2, maxDaily: 10, timeLimitMinutes: 30, maxUnattendedRounds: 5),
      paused: false,
      activeCount: 1,
      todayCount: 3
    )
    let readCap = BotPermissionCapInfo(bot: readBot)
    #expect(!readCap.canEditFiles)
    #expect(!readCap.canRunCommands)
    #expect(!readCap.webAllowed)
    #expect(readCap.requiresApprovalOutsideCap)
    #expect(readCap.remainingDailyDispatches == 7)
    #expect(!readCap.isDailyLimitReached)
    #expect(readCap.canDispatch)
    #expect(readCap.dispatchBlocker == nil)
    #expect(readCap.canonicalLevelTitle == "Read only")

    let editCap = BotPermissionCapInfo(
      scope: PermissionScope(level: .edit, web: true),
      limits: BotLimits(maxConcurrent: 3, maxDaily: 5, timeLimitMinutes: 45, maxUnattendedRounds: 8),
      todayCount: 5,
      activeCount: 0,
      paused: false
    )
    #expect(editCap.canEditFiles)
    #expect(!editCap.canRunCommands)
    #expect(editCap.webAllowed)
    #expect(editCap.isDailyLimitReached)
    #expect(editCap.remainingDailyDispatches == 0)
    #expect(!editCap.canDispatch)
    #expect(editCap.dispatchBlocker == .dailyLimitReached(limit: 5))
    #expect(editCap.canonicalLevelTitle == "Edit project files")

    let pausedCmdCap = BotPermissionCapInfo(
      scope: PermissionScope(level: .commands, web: true),
      limits: BotLimits(maxConcurrent: 4, maxDaily: 5, timeLimitMinutes: 60, maxUnattendedRounds: 10),
      todayCount: 5,
      activeCount: 0,
      paused: true
    )
    #expect(pausedCmdCap.canEditFiles)
    #expect(pausedCmdCap.canRunCommands)
    #expect(pausedCmdCap.dispatchBlocker == .paused)
    #expect(pausedCmdCap.canonicalLevelTitle == "Edit & run commands")
    #expect(pausedCmdCap.canonicalCompactLabel == "Edit & cmds")
  }

  @Test func handlesUnlimitedLimitsWithoutBlockingDispatches() {
    // 默认无限制状态下，无论今日已派发多少次都不会触发每日限额拦截
    let unlimitedCap = BotPermissionCapInfo(
      scope: PermissionScope(level: .commands, web: true),
      limits: .standard,
      todayCount: 120,
      activeCount: 8,
      paused: false
    )
    #expect(unlimitedCap.maxConcurrent == nil)
    #expect(unlimitedCap.maxDaily == nil)
    #expect(unlimitedCap.timeLimitMinutes == nil)
    #expect(unlimitedCap.remainingDailyDispatches == nil)
    #expect(!unlimitedCap.isDailyLimitReached)
    #expect(unlimitedCap.dispatchBlocker == nil)
    #expect(unlimitedCap.canDispatch)

    // 暂停状态在无限制模式下仍正常阻止派发
    let pausedUnlimitedCap = BotPermissionCapInfo(
      scope: PermissionScope(level: .edit, web: false),
      limits: .standard,
      todayCount: 50,
      activeCount: 0,
      paused: true
    )
    #expect(pausedUnlimitedCap.remainingDailyDispatches == nil)
    #expect(!pausedUnlimitedCap.isDailyLimitReached)
    #expect(pausedUnlimitedCap.dispatchBlocker == .paused)
    #expect(!pausedUnlimitedCap.canDispatch)

    // 仅设置并发上限、未设置每日上限时，同样不触发每日上限拦截
    let concurrentOnlyCap = BotPermissionCapInfo(
      scope: PermissionScope(level: .read, web: false),
      limits: BotLimits(maxConcurrent: 2, maxDaily: nil, timeLimitMinutes: 30, maxUnattendedRounds: nil),
      todayCount: 99,
      activeCount: 2,
      paused: false
    )
    #expect(concurrentOnlyCap.maxConcurrent == 2)
    #expect(concurrentOnlyCap.maxDaily == nil)
    #expect(concurrentOnlyCap.timeLimitMinutes == 30)
    #expect(concurrentOnlyCap.remainingDailyDispatches == nil)
    #expect(!concurrentOnlyCap.isDailyLimitReached)
    #expect(concurrentOnlyCap.dispatchBlocker == nil)
    #expect(concurrentOnlyCap.canDispatch)
  }

  // MARK: - Detach to regular session eligibility

  @Test func evaluatesDetachToRegularSessionEligibilityMatchingDesktop() throws {
    let homeId = "home-mac"
    let botWorkSummary = try decodeSummary(id: "sess-1", origin: "bot_work")
    let userSummary = try decodeSummary(id: "sess-1", origin: "user")

    // Created work session on Bot's Home Host (nil targetHostId) is eligible.
    #expect(
      BotSessionDetachPolicy.isEligible(
        sessionId: "sess-1", targetHostId: nil, homeHostId: homeId, sessionSummary: botWorkSummary
      )
    )
    // Created work session referencing homeHostId explicitly is eligible.
    #expect(
      BotSessionDetachPolicy.isEligible(
        sessionId: "sess-1", targetHostId: homeId, homeHostId: homeId, sessionSummary: botWorkSummary
      )
    )
    // Remote computer work session is not eligible (Desktop only supports detaching on Bot's Home Host).
    #expect(
      !BotSessionDetachPolicy.isEligible(
        sessionId: "sess-1", targetHostId: "host-linux", homeHostId: homeId, sessionSummary: botWorkSummary
      )
    )
    // Uncreated / offline-queued request without sessionId is not eligible.
    #expect(
      !BotSessionDetachPolicy.isEligible(
        sessionId: nil, targetHostId: nil, homeHostId: homeId, sessionSummary: nil
      )
    )
    #expect(
      !BotSessionDetachPolicy.isEligible(
        sessionId: "   ", targetHostId: nil, homeHostId: homeId, sessionSummary: nil
      )
    )
    // Already detached session (origin == .user) is not eligible.
    #expect(
      !BotSessionDetachPolicy.isEligible(
        sessionId: "sess-1", targetHostId: nil, homeHostId: homeId, sessionSummary: userSummary
      )
    )
    // Request archived without summary is not eligible; unarchived without summary stays eligible.
    #expect(
      !BotSessionDetachPolicy.isEligible(
        sessionId: "sess-1", targetHostId: nil, homeHostId: homeId, sessionSummary: nil, requestArchivedAt: 1700000100
      )
    )
    #expect(
      BotSessionDetachPolicy.isEligible(
        sessionId: "sess-1", targetHostId: nil, homeHostId: homeId, sessionSummary: nil, requestArchivedAt: nil
      )
    )

    // Dispatch card merges live BotRequest updates (sessionId arrival & detach archival).
    let entry = BotDispatchEntry(
      id: "e-1", requestId: "req-1", botId: "bot-1", title: "Fix tests",
      targetHostId: nil, sessionId: nil, status: .queued
    )
    let runningLive = BotRequest(
      id: "req-1", botId: "bot-1", title: "Fix tests",
      targetHostId: nil, sessionId: "sess-1", status: .running, archivedAt: nil
    )
    #expect(
      BotSessionDetachPolicy.isEligible(
        entry: entry, liveRequest: runningLive, homeHostId: homeId, sessionSummary: botWorkSummary
      )
    )
    var archivedLive = runningLive
    archivedLive.archivedAt = 1700000900
    #expect(
      !BotSessionDetachPolicy.isEligible(
        entry: entry, liveRequest: archivedLive, homeHostId: homeId, sessionSummary: nil
      )
    )
  }

  // MARK: - Protocol encoding & RPC contract

  @Test func encodesDispatchRpcAndAuthorizedHostContract() async throws {
    let localHostAuth = BotAuthorizedHost(hostId: nil, hostName: "Mac", projectMode: .allProjects)
    let encodedAuth = try JSONDecoder().decode(JSONValue.self, from: try JSONEncoder().encode(localHostAuth))
    #expect(encodedAuth["hostId"] == .null)
    #expect(encodedAuth["projectMode"]?.stringValue == "all_projects")

    let botJSON = #"""
      {
        "id": "bot-auth",
        "name": "Coordinator",
        "handle": "coord",
        "authorizedHosts": [
          { "hostId": null, "projectMode": "all_projects", "projects": [] },
          {
            "hostId": "host-linux",
            "hostName": "Linux Box",
            "projectMode": "selected_projects",
            "projects": [{ "path": "/srv/app", "name": "app" }]
          }
        ],
        "unassignedTargetPolicy": "ask",
        "targetMode": "selected",
        "targets": []
      }
      """#
    let decodedBot = try JSONDecoder().decode(BotView.self, from: Data(botJSON.utf8))
    #expect(decodedBot.authorizedHosts?.count == 2)
    #expect(decodedBot.authorizedHosts?[0].hostId == nil)
    #expect(decodedBot.authorizedHosts?[0].projectMode == .allProjects)
    #expect(decodedBot.authorizedHosts?[1].hostId == "host-linux")
    #expect(decodedBot.unassignedTargetPolicy == .ask)
    #expect(decodedBot.targetMode == .selected)

    let queuedResponse = BotRequest(
      id: "req-remote-1",
      botId: "bot-auth",
      title: "Build relay",
      prompt: "Run go test ./...",
      targetHostId: "host-linux",
      targetHostName: "Linux Box",
      targetPlatform: "linux",
      projectPath: "/srv/app",
      projectName: "app",
      agentId: "codex",
      model: nil,
      worktree: true,
      sessionId: nil,
      status: .waitingHost,
      summary: "Linux Box is offline. Saved locally on Home Host until it comes back online."
    )

    let recorder = DispatchRecordingChannel { method, params in
      switch method {
      case "bots.dispatch":
        if params["targetHostId"] == .null {
          #expect(params["botId"]?.stringValue == "bot-auth")
          #expect(params["projectPath"]?.stringValue == "/Users/dev/kettu")
          #expect(params["agentId"] == nil)
          #expect(params["model"] == nil)
          return try JSONValue(
            encoding: BotRequest(
              id: "req-local-1", botId: "bot-auth", title: "Local task",
              targetHostId: nil, projectPath: "/Users/dev/kettu", projectName: "kettu",
              sessionId: "sess-local-1", status: .running
            )
          )
        } else {
          #expect(params["targetHostId"]?.stringValue == "host-linux")
          #expect(params["agentId"]?.stringValue == "codex")
          #expect(params["model"] == .null)
          #expect(params["worktree"]?.boolValue == true)
          return try JSONValue(encoding: queuedResponse)
        }
      case "bots.listTargets":
        #expect(params["botId"]?.stringValue == "bot-auth")
        return ["targets": []]
      default:
        return .null
      }
    }

    let client = HostClient(channel: recorder)
    let localReq = try await client.dispatchBot(
      BotDispatchParams(
        botId: "bot-auth",
        targetHostId: nil,
        projectPath: "/Users/dev/kettu",
        title: "Local task",
        prompt: "Check build"
      )
    )
    #expect(localReq.status == .running)
    #expect(localReq.sessionId == "sess-local-1")

    let remoteReq = try await client.dispatchBot(
      BotDispatchParams(
        botId: "bot-auth",
        targetHostId: "host-linux",
        projectPath: "/srv/app",
        title: "Build relay",
        prompt: "Run go test ./...",
        agentId: "codex",
        model: .some(nil),
        worktree: true
      )
    )
    #expect(remoteReq.status == .waitingHost)
    #expect(remoteReq.targetHostId == "host-linux")

    let filteredTargets = try await client.botTargets(botId: "bot-auth")
    #expect(filteredTargets.isEmpty)
  }

  // MARK: - Helpers

  private func decodeSummary(id: String, origin: String) throws -> SessionSummary {
    let json = #"""
      {
        "id": "\#(id)",
        "agentId": "claude-code",
        "projectPath": "/Users/dev/kettu",
        "scratch": false,
        "title": "Work session",
        "status": "ready",
        "attention": "none",
        "permissionCount": 0,
        "createdAt": 100,
        "updatedAt": 200,
        "parentId": null,
        "origin": "\#(origin)",
        "description": null,
        "missing": false
      }
      """#
    return try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
  }
}

private struct DispatchRecordingChannel: HostChannel {
  let handler: @Sendable (String, JSONValue) async throws -> JSONValue

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    try await handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}
