import Foundation
import Testing

@testable import KettuKit

@Suite("Bot v2 domain models")
struct BotTypesV2Tests {
  @Test func decodesTwelveOrigamiPresetsAndLegacyAliases() throws {
    #expect(BotAvatarPreset.allPresets.count == 12)
    #expect(BotAvatarPreset(rawValue: "whale") == .whale)
    #expect(BotAvatarPreset(rawValue: "spark") == .whale)
    #expect(BotAvatarPreset(rawValue: "architect") == .fox)
    #expect(BotAvatarPreset(rawValue: "sentinel") == .penguin)
    #expect(BotAvatarPreset(rawValue: "scribe") == .bear)
    #expect(BotAvatarPreset(rawValue: "courier") == .rabbit)
    #expect(BotAvatarPreset(rawValue: "compass") == .lion)
    #expect(BotAvatarPreset(rawValue: "anvil") == .elephant)
    #expect(BotAvatarPreset(rawValue: "lamb") == .lamb)
    #expect(BotAvatarPreset(rawValue: "unknown_future").resolvedAnimal == .fox)
  }

  @Test func roundTripsUnifiedBotGrantsAndMerging() throws {
    let grants: [BotGrant] = [
      .project(hostId: nil, hostName: "friendMac", path: "/Users/me/app", name: "app", level: .commands),
      .folder(hostId: "h-win", hostName: "Win", path: "C:\\work\\docs", name: "docs", level: .write),
      .computer(hostId: "h-linux", hostName: "BuildBox", level: .full),
      .ssh(serverId: "srv-1", name: "prod-api", level: .read),
    ]
    let encoded = try JSONEncoder().encode(grants)
    let decoded = try JSONDecoder().decode([BotGrant].self, from: encoded)
    #expect(decoded == grants)

    let merged = BotGrant.merging(
      grants,
      with: [
        .project(hostId: nil, hostName: "friendMac", path: "/Users/me/app", name: "app", level: .full),
        .ssh(serverId: "srv-1", name: "prod-api", level: .exec),
      ]
    )
    #expect(merged.count == 4)
    #expect(merged[0].isFullAccess)
    if case .ssh(_, _, let lvl) = merged[3] {
      #expect(lvl == .exec)
    } else {
      Issue.record("Expected ssh grant")
    }
  }

  @Test func computesChatLevelsCeilingsAndIdleEligibility() throws {
    let bot = BotView(
      id: "b1", name: "Dev", handle: "dev",
      channels: [
        "plugin:feishu:chat": BotChannelBinding(enabled: false, maxLevel: .write)
      ],
      mainSessionId: "s-main",
      chats: [
        BotChat(id: "main", kind: .main, sessionId: "s-main", title: "", archived: false, createdAt: 1, updatedAt: 2),
        BotChat(
          id: "c-group", kind: .channel, sessionId: "s-grp", title: "Release Group", archived: false,
          createdAt: 1, updatedAt: 3, level: .full,
          channel: BotChatChannel(channelKey: "plugin:feishu:chat", chatId: "oc_123", chatTitle: "Release Group")),
      ],
      chatLevel: .commands,
      lastWorkAt: 1_000,
      createdAt: 1_000
    )

    let group = try #require(bot.chat(id: "c-group"))
    #expect(group.isOutsideGroup)
    #expect(bot.chatCeiling(for: group) == .write)
    #expect(bot.effectiveChatLevel(for: group) == .write)

    let main = try #require(bot.chat(id: "main"))
    #expect(bot.chatCeiling(for: main) == .full)
    #expect(bot.effectiveChatLevel(for: main) == .commands)

    // 外部渠道设为 full 时不再截断为 commands
    let fullBot = BotView(
      id: "b2", name: "Issue Bot", handle: "issue",
      channels: [
        "plugin:github-bot:github": BotChannelBinding(enabled: true, maxLevel: .full)
      ],
      chats: [
        BotChat(
          id: "c-gh", kind: .channel, sessionId: "s-gh", title: "KettuAI/Kettu", archived: false,
          createdAt: 1, updatedAt: 2,
          channel: BotChatChannel(channelKey: "plugin:github-bot:github", chatId: "KettuAI/Kettu"))
      ]
    )
    let ghChat = try #require(fullBot.chat(id: "c-gh"))
    #expect(fullBot.chatCeiling(for: ghChat) == .full)
    #expect(fullBot.effectiveChatLevel(for: ghChat) == .full)
    #expect(BotChannelBindingPatch(maxLevel: .full).json == .object(["maxLevel": .string("full")]))
    #expect(BotWebhook(id: "wh1", name: "CI", instruction: "Run", maxLevel: .full).maxLevel == .full)
    #expect(BotWebhookInput(maxLevel: .full).json == .object(["maxLevel": .string("full")]))

    // 31 天后无活跃入口符合闲置提示
    let after31Days = 1_000 + 31 * 24 * 60 * 60 * 1000.0
    #expect(bot.isIdleEligible(now: after31Days, hasRoutine: false))
    #expect(!bot.isIdleEligible(now: after31Days, hasRoutine: true))
  }

  @Test func decodesAllEightNewBotV2ThreadEntries() throws {
    let entriesJSON: [String] = [
      #"{"kind":"bot_target_access","id":"e1","botId":"b1","botName":"Dev","botHandle":"dev","hostId":null,"hostName":"Mac","platform":"darwin","online":true,"alreadyAuthorizedHost":false,"requestedProjectPath":"/repo","requestedProjectName":"repo","availableProjects":[],"existingProjects":[],"reason":"Run tests","level":"commands","expiresAt":999,"outcome":null,"after":null}"#,
      #"{"kind":"bot_ssh_access","id":"e2","botId":"b1","botName":"Dev","serverId":"s1","alias":"prod-1","endpoint":"root@10.0.0.1:22","production":true,"current":"read","level":"exec","reason":"Check logs","expiresAt":999,"outcome":null,"after":null}"#,
      #"{"kind":"bot_work_request","id":"e3","workSessionId":"ws1","workSessionTitle":"Fix auth","workAgentId":"claude-code","workHostId":null,"workHostName":"Mac","toolTitle":"Bash","toolKind":"execute","locations":[],"permission":null,"permissionResult":null,"after":null}"#,
      #"{"kind":"bot_channel_reply","id":"e4","botId":"b1","replyId":"r1","channelKey":"plugin:feishu:chat","channelTitle":"Feishu","chatTitle":"Dev Group","sendAs":"Dev Bot","body":"Fixed it.","state":"waiting","after":null}"#,
      #"{"kind":"bot_receipt","id":"e5","botId":"b1","jobs":[{"requestId":"req1","title":"Fix bug","agentId":"claude-code","targetHostId":null,"targetHostName":"Mac","projectPath":"/repo","projectName":"repo","branch":"fix/a","level":"commands","sessionId":"s1","status":"running"}],"after":null}"#,
      #"{"kind":"bot_notice","id":"e6","botId":"b1","requestId":"req2","sourceKind":"webhook","sourceLabel":"Sentry","senderLabel":"sentry-bot","asked":"Crash spike","job":{"requestId":"req2","title":"Investigate crash","agentId":"claude-code","targetHostId":null,"targetHostName":"Mac","projectPath":"/repo","projectName":"repo","branch":null,"sessionId":"s2","status":"queued"},"after":null}"#,
      #"{"kind":"bot_event","id":"e7","botId":"b1","botName":"Dev","event":"paused","at":12345,"after":null}"#,
      #"{"kind":"bot_delivery","id":"e8","botId":"b1","requestId":"req1","title":"Fix bug","projectName":"repo","projectPath":"/repo","targetHostId":null,"branch":"fix/a","sessionId":"s1","delivery":{"summary":"Added guard","checks":[{"name":"test","ok":true,"count":42}],"checksMs":1200,"rule":"push & PR","steps":[{"kind":"push","state":"done"},{"kind":"pr","state":"running","pr":12}],"base":"dev","added":18,"removed":4,"files":2,"reportedAt":5000},"after":null}"#,
    ]

    for raw in entriesJSON {
      let jsonVal = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
      guard case .object(let obj) = jsonVal else {
        Issue.record("Expected JSON object")
        continue
      }
      let entry = ThreadEntry(json: obj)
      if case .unsupported(let id, let kind) = entry {
        Issue.record("Unexpected unsupported entry \(id) of kind \(kind)")
      }
    }
  }

  @Test func encodesBotMemoryScopeAndDecodesBotDeliveryStates() throws {
    let scope = MemoryScope.bot("bot-42")
    #expect(scope.botId == "bot-42")
    #expect(scope.project == nil)
    #expect(scope.json == .object(["layer": .string("bot"), "botId": .string("bot-42")]))

    let unfinished = BotDelivery(
      summary: "Halfway",
      rule: "Push and open PR",
      steps: [BotDeliveryStep(kind: .push, state: .todo)],
      stoppedAt: 1000,
      reportedAt: 900
    )
    #expect(unfinished.isUnfinished)
    #expect(!unfinished.awaitsChoice)

    let needsPick = BotDelivery(summary: "Ready", rule: nil, reportedAt: 900)
    #expect(needsPick.awaitsChoice)
    #expect(!needsPick.isUnfinished)
  }

  @Test func resolvesDynamicDefaultChatAndExcludesChannelChats() throws {
    let channelChat = BotChat(
      id: "c-tg", kind: .channel, sessionId: "s-tg", title: "Telegram DM", archived: false,
      createdAt: 1, updatedAt: 99,
      channel: BotChatChannel(channelKey: "plugin:telegram:bot", chatId: "123", direct: true)
    )
    let userA = BotChat(
      id: "c-a", kind: .user, sessionId: "s-a", title: "Release", archived: false,
      createdAt: 1, updatedAt: 10
    )
    let userB = BotChat(
      id: "c-b", kind: .user, sessionId: "s-b", title: "CI", archived: false,
      createdAt: 2, updatedAt: 20
    )
    let archivedOld = BotChat(
      id: "main", kind: .user, sessionId: "s-old", title: "Old", archived: true,
      createdAt: 0, updatedAt: 5
    )

    // 显式 defaultChatId 优先并排到 allChats 首位。
    let bot = BotView(
      id: "b1", name: "Dev", handle: "dev",
      mainSessionId: "s-a",
      defaultChatId: "c-a",
      chats: [channelChat, userB, userA, archivedOld]
    )
    #expect(bot.defaultChat?.id == "c-a")
    #expect(bot.isDefaultChat(userA))
    #expect(!bot.isDefaultChat(userB))
    #expect(!channelChat.isDefaultCandidate)
    #expect(bot.allChats.first?.id == "c-a")

    // 无 defaultChatId 且 mainSessionId 为空时，由最近活跃个人对话接任，渠道对话永不抢占。
    let fallbackBot = BotView(
      id: "b1", name: "Dev", handle: "dev",
      mainSessionId: nil,
      defaultChatId: nil,
      chats: [channelChat, userA, userB]
    )
    #expect(fallbackBot.defaultChat?.id == "c-b")

    // 所有对话都已归档时，allChats 自动补齐未使用的空白默认槽位。
    let allArchivedBot = BotView(
      id: "b1", name: "Dev", handle: "dev",
      mainSessionId: nil,
      chats: [archivedOld]
    )
    #expect(allArchivedBot.allChats.count == 2)
    #expect(allArchivedBot.allChats.first?.archived == false)
    #expect(allArchivedBot.allChats.first?.sessionId == nil)
    #expect(allArchivedBot.allChats.first?.id != "main")
  }

  @Test func validatesNativePermissionModesAgainstEntryCeilingsAndEncodesStartMode() throws {
    #expect(BotPermissionMode.isAllowed(agentId: "antigravity", mode: "full-access", ceiling: .full))
    #expect(!BotPermissionMode.isAllowed(agentId: "antigravity", mode: "full-access", ceiling: .commands))
    #expect(BotPermissionMode.isAllowed(agentId: "antigravity", mode: "auto", ceiling: .commands))
    #expect(!BotPermissionMode.isAllowed(agentId: "antigravity", mode: "auto", ceiling: .write))
    #expect(BotPermissionMode.isAllowed(agentId: "antigravity", mode: "accept-edits", ceiling: .write))
    #expect(!BotPermissionMode.isAllowed(agentId: "antigravity", mode: "accept-edits", ceiling: .read))
    #expect(BotPermissionMode.isAllowed(agentId: "antigravity", mode: "default", ceiling: .read))
    #expect(BotPermissionMode.isAllowed(agentId: "claude-code~work", mode: "acceptEdits", ceiling: .write))
    #expect(!BotPermissionMode.isAllowed(agentId: "claude-code~work", mode: "bypassPermissions", ceiling: .commands))
    #expect(BotPermissionMode.isAllowed(agentId: "codex", mode: "agent", ceiling: .commands))
    #expect(!BotPermissionMode.isAllowed(agentId: "codex", mode: "agent-full-access", ceiling: .commands))

    let choices: [ConfigOption.Choice] = [
      .init(value: "default", name: "Default", description: nil),
      .init(value: "accept-edits", name: "Accept edits", description: nil),
      .init(value: "auto", name: "Auto", description: nil),
      .init(value: "full-access", name: "Full access", description: nil),
    ]
    #expect(BotPermissionMode.defaultMode(choices: choices, level: .commands) == "auto")
    #expect(BotPermissionMode.defaultMode(choices: choices, level: .write) == "accept-edits")
    #expect(BotPermissionMode.defaultMode(choices: choices, level: .read) == "default")
    #expect(BotPermissionMode.defaultMode(choices: choices, level: .full) == "full-access")

    let start = BotChatStart(agentId: "antigravity", model: "gemini-4-neon", effort: "high", mode: "full-access")
    let data = try JSONEncoder().encode(start)
    let decoded = try JSONDecoder().decode(BotChatStart.self, from: data)
    #expect(decoded == start)
  }

  @Test func mapsBotWorkRequestEntryToSyntheticToolEntryAcrossApprovalKinds() throws {
    let rawJSON = #"""
      {
        "kind": "bot_work_request",
        "id": "e-work-1",
        "workSessionId": "ws-1",
        "workSessionTitle": "Refactor theme",
        "workAgentId": "gemini",
        "workHostId": "host-b",
        "workHostName": "Elliots-Mini",
        "toolTitle": "Edit LynkTheme.kt",
        "toolKind": "edit",
        "locations": [{"path": "apps/android/LynkTheme.kt", "line": 12}],
        "rawInput": "LynkTheme.kt",
        "reason": "First write outside grant",
        "permission": {
          "requestId": "perm-1",
          "options": [
            {"id": "allow_once", "name": "Allow once", "kind": "allow_once"},
            {"id": "reject_once", "name": "Deny", "kind": "reject_once"}
          ],
          "plan": {"markdown": "## Plan\n- Step 1"}
        },
        "permissionResult": null,
        "after": null
      }
      """#
    let jsonVal = try JSONDecoder().decode(JSONValue.self, from: Data(rawJSON.utf8))
    guard case .object(let obj) = jsonVal, case .botWorkRequest(let work) = ThreadEntry(json: obj) else {
      Issue.record("Expected decoded bot_work_request entry")
      return
    }

    let synthetic = work.syntheticToolEntry
    #expect(synthetic.id == "e-work-1")
    #expect(synthetic.title == "Edit LynkTheme.kt")
    #expect(synthetic.toolKind == .edit)
    #expect(synthetic.status == .pending)
    #expect(synthetic.locations.first?.path == "apps/android/LynkTheme.kt")
    #expect(synthetic.rawInput == "LynkTheme.kt")
    #expect(synthetic.description == "First write outside grant")
    #expect(synthetic.permission?.requestId == "perm-1")
    #expect(synthetic.planVersion == 1)

    var settled = work
    settled.permission = nil
    settled.permissionResult = .answered(optionId: "allow_once", kind: .allowOnce)
    #expect(!settled.waits)
    #expect(settled.syntheticToolEntry.status == .completed)
    #expect(settled.syntheticToolEntry.permission == nil)
    #expect(settled.syntheticToolEntry.permissionResult != nil)
  }

  @Test func resolvesBotWorkApprovalTargetToOwningChatNeverWorkSession() throws {
    let mainChat = BotChat(
      id: "main", kind: .user, sessionId: "s-main", title: "Main", archived: false, createdAt: 1, updatedAt: 10)
    let parallelChat = BotChat(
      id: "c-topic", kind: .user, sessionId: "s-topic", title: "Android UI", archived: false, createdAt: 2,
      updatedAt: 20)
    let archivedChat = BotChat(
      id: "c-old", kind: .user, sessionId: "s-old", title: "Old", archived: true, createdAt: 1, updatedAt: 5)
    let bot = BotView(
      id: "bot-1",
      name: "BaoBao",
      handle: "baobao",
      mainSessionId: "s-main",
      defaultChatId: "main",
      chats: [mainChat, parallelChat, archivedChat]
    )

    // 1. 优先命中服务端写入的 escalatedSessionId 与 escalatedEntryId（指向并行对话，绝非工作会话）。
    let escalatedReq = BotRequest(
      id: "req-1",
      botId: "bot-1",
      title: "Refactor theme",
      source: BotRequestSource(kind: .main, sessionId: "s-topic"),
      sessionId: "s-work-999",
      status: .waitingUser,
      escalatedEntryId: "e-42",
      escalatedSessionId: "s-topic"
    )
    let target1 = BotWorkApprovalTarget.resolve(bot: bot, request: escalatedReq)
    #expect(target1.chatSessionId == "s-topic")
    #expect(target1.entryId == "e-42")
    #expect(target1.chatId == "c-topic")
    #expect(target1.chatSessionId != escalatedReq.sessionId)

    // 2. 来源对话未归档但未带 escalatedSessionId 时，回退到来源对话。
    let sourceFallbackReq = BotRequest(
      id: "req-2",
      botId: "bot-1",
      title: "Fallback",
      source: BotRequestSource(kind: .main, sessionId: "s-topic"),
      sessionId: "s-work-888",
      status: .waitingUser
    )
    let target2 = BotWorkApprovalTarget.resolve(bot: bot, request: sourceFallbackReq)
    #expect(target2.chatSessionId == "s-topic")
    #expect(target2.chatId == "c-topic")

    // 3. 来源对话已归档时，自动回退到 Bot 主对话。
    let archivedFallbackReq = BotRequest(
      id: "req-3",
      botId: "bot-1",
      title: "Archived source",
      source: BotRequestSource(kind: .main, sessionId: "s-old"),
      sessionId: "s-work-777",
      status: .waitingUser
    )
    let target3 = BotWorkApprovalTarget.resolve(bot: bot, request: archivedFallbackReq)
    #expect(target3.chatSessionId == "s-main")
    #expect(target3.chatId == "main")
  }
}
