import Foundation

extension HostRequestError {
  /// True when the connected host predates Bots RPC support.
  var isMethodUnavailable: Bool {
    code == "unknown_method" || code == "method_not_found"
  }
}

extension HostClient {
  /// Lists all Bots, requests, and installed plugin Bot channels on this host.
  /// Returns an empty list without throwing on older hosts that do not support Bots yet.
  public func bots() async throws -> BotList {
    do {
      return try await call("bots.list")
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return .empty
    }
  }

  /// 在宿主机上创建新的 Bot（`bots.create`）。
  public func createBot(_ draft: BotDraft) async throws -> BotView {
    try await call("bots.create", try JSONValue(encoding: draft))
  }

  /// 增量更新已有 Bot 的配置、受管项目、权限上限或 ROLE.md（`bots.update`）。
  public func updateBot(_ botId: String, changes: BotChanges) async throws -> BotView {
    try await call(
      "bots.update",
      [
        "botId": .string(botId),
        "changes": try JSONValue(encoding: changes),
      ]
    )
  }

  /// 删除指定 Bot，可选是否保留其历史派发工作会话（`bots.delete`）。
  public func deleteBot(_ botId: String, keepSessions: Bool = true) async throws {
    try await send(
      "bots.delete",
      [
        "botId": .string(botId),
        "keepSessions": .bool(keepSessions),
      ]
    )
  }

  /// 重置 Bot 主对话线程，开启全新干净的主上下文（`bots.resetMain`）。
  public func resetBotMain(_ botId: String) async throws -> BotView {
    try await call("bots.resetMain", ["botId": .string(botId)])
  }

  /// Fetches available local and paired remote computer targets (`bots.listTargets`).
  /// Pass `botId` to restrict results to targets authorized for that Bot.
  /// Degrades to an empty array on older hosts without Bots target RPC support.
  public func botTargets(botId: String? = nil) async throws -> [BotHostTarget] {
    var params: JSONObject = [:]
    if let botId, !botId.isEmpty { params["botId"] = .string(botId) }
    do {
      let result = try await channel.request("bots.listTargets", .object(params))
      return try (result["targets"] ?? .array([])).decode()
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return []
    }
  }

  /// 列出 Bot 专属隔离工作域（`bots/<handle>/workspace`）下的文件与子目录（`bots.workspaceList`）。
  /// 旧版宿主机尚未提供工作域接口时安全降级为空列表。
  public func botWorkspaceList(_ botId: String, path: String? = nil) async throws -> BotWorkspaceList {
    var params: JSONObject = ["botId": .string(botId)]
    if let path, !path.isEmpty { params["path"] = .string(path) }
    do {
      return try await call("bots.workspaceList", .object(params))
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return .empty(botId: botId, currentPath: path ?? "")
    }
  }

  /// 读取 Bot 专属隔离工作域中的单个文件内容（`bots.workspaceRead`）。
  public func botWorkspaceRead(_ botId: String, path: String) async throws -> BotWorkspaceFileContent {
    try await call(
      "bots.workspaceRead",
      [
        "botId": .string(botId),
        "path": .string(path),
      ]
    )
  }

  /// 清理 Bot 工作域中的临时文件或指定子路径，返回已清理条目数（`bots.workspaceClean`）。
  public func botWorkspaceClean(_ botId: String, path: String? = nil) async throws -> Int {
    var params: JSONObject = ["botId": .string(botId)]
    if let path, !path.isEmpty { params["path"] = .string(path) }
    do {
      let result = try await channel.request("bots.workspaceClean", .object(params))
      return result["removed"]?.intValue ?? 0
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return 0
    }
  }

  /// 在宿主机桌面文件管理器（如 macOS Finder）中显示 Bot 工作域或指定文件（`bots.workspaceReveal`）。
  public func botWorkspaceReveal(_ botId: String, path: String? = nil) async throws -> Bool {
    var params: JSONObject = ["botId": .string(botId)]
    if let path, !path.isEmpty { params["path"] = .string(path) }
    do {
      let result = try await channel.request("bots.workspaceReveal", .object(params))
      return result["ok"]?.boolValue ?? false
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return false
    }
  }

  /// Sends a message to a Bot's isolated main conversation, creating the main session lazily if needed.
  public func sendBotMain(
    botId: String, text: String, content: [UserContent]? = nil, sourceSessionId: String? = nil,
    sourceHostId: String? = nil
  ) async throws -> BotSendMainResult {
    var params: JSONObject = [
      "botId": .string(botId),
      "text": .string(text),
    ]
    if let content { params["content"] = try JSONValue(encoding: content) }
    if let sourceSessionId { params["sourceSessionId"] = .string(sourceSessionId) }
    if let sourceHostId { params["sourceHostId"] = .string(sourceHostId) }
    return try await call("bots.sendMain", .object(params))
  }

  /// Pauses or resumes a Bot's dispatch activity.
  public func setBotPaused(_ botId: String, paused: Bool) async throws -> BotView {
    try await call("bots.setPaused", ["botId": .string(botId), "paused": .bool(paused)])
  }

  /// Detaches a single Bot work session and promotes it into a regular user project session.
  public func detachBotSession(_ sessionId: String) async throws -> Bool {
    let result = try await channel.request("bots.detachSession", ["sessionId": .string(sessionId)])
    return result["ok"]?.boolValue ?? true
  }

  /// Dispatches a new Bot work session on the Home Host or an authorized paired remote computer (`bots.dispatch`).
  public func dispatchBot(_ params: BotDispatchParams) async throws -> BotRequest {
    try await call("bots.dispatch", params.json)
  }

  /// Retries an offline pending or failed Bot dispatch request immediately.
  public func retryPendingBotRequest(_ requestId: String) async throws -> BotRequest {
    try await call("bots.retryPending", ["requestId": .string(requestId)])
  }

  /// Cancels an active or pending Bot dispatch request.
  public func cancelBotRequest(_ requestId: String) async throws -> BotRequest {
    try await call("bots.cancelRequest", ["requestId": .string(requestId)])
  }

  /// Archives all completed Bot dispatch requests for a Bot and returns the archived count.
  public func archiveDoneBotRequests(_ botId: String) async throws -> Int {
    let result = try await channel.request("bots.archiveDone", ["botId": .string(botId)])
    return result["archived"]?.intValue ?? 0
  }

  /// Confirms or declines a Bot creation/update/delete/role-edit confirmation card.
  public func answerBotChange(
    _ sessionId: String, entryId: String, decision: BotChangeEntry.Decision, keepSessions: Bool? = nil
  ) async throws {
    var params: JSONObject = [
      "sessionId": .string(sessionId),
      "entryId": .string(entryId),
      "decision": .string(decision.rawValue),
    ]
    if let keepSessions { params["keepSessions"] = .bool(keepSessions) }
    try await send("bots.answerChange", .object(params))
  }

  /// Lists all installed plugin Bot channels with shared config and live connection status.
  /// Returns an empty list without throwing on older hosts.
  public func botChannels() async throws -> [BotChannelView] {
    do {
      return try await call("bots.channelsList")
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return []
    }
  }

  /// Updates host-level shared config (enabled, defaultBotId, ownerIds, group rules) for a channel plugin.
  public func configureBotChannel(_ channelKey: String, config: BotChannelConfigPatch) async throws -> BotChannelView {
    try await call(
      "bots.channelConfigure",
      [
        "channelKey": .string(channelKey),
        "config": config.json,
      ]
    )
  }

  /// Updates a single Bot's binding (enabled, replyMode, scope) for an installed channel plugin.
  public func bindBotChannel(
    botId: String, channelKey: String, binding: BotChannelBindingPatch
  ) async throws -> BotView {
    try await call(
      "bots.channelBind",
      [
        "botId": .string(botId),
        "channelKey": .string(channelKey),
        "binding": binding.json,
      ]
    )
  }

  /// Runs the channel plugin's `botChannel.test` hook to verify its configured credentials.
  public func testBotChannel(_ channelKey: String) async throws -> BotChannelTestResult {
    try await call("bots.channelTest", ["channelKey": .string(channelKey)])
  }

  /// Generates a 6-digit `/pair <code>` token shared across all Bots using this channel plugin.
  public func startBotChannelPairing(_ channelKey: String) async throws -> BotPairingCode {
    try await call("bots.channelPairStart", ["channelKey": .string(channelKey)])
  }

  /// Reads a custom uploaded Bot avatar as a data URL (`data:image/...;base64,...`).
  /// Returns nil on older hosts or when the Bot has no custom uploaded image.
  public func readBotAvatar(_ botId: String) async throws -> String? {
    do {
      let result = try await channel.request("bots.readAvatar", ["botId": .string(botId)])
      if result == .null { return nil }
      return result["dataUrl"]?.stringValue
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return nil
    }
  }
}
