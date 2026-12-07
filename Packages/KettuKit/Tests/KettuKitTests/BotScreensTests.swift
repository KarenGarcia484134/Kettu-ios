import Foundation
import Synchronization
import Testing

@testable import KettuKit

@Suite struct BotScreenClaimsTests {
  @Test func pushChatBeforePageDisappearsKeepsChatActive() {
    var claims = BotScreenClaims()
    let page = UUID()
    let chat = UUID()

    #expect(claims.appear(page, botId: "b-1") == BotScreenTarget(botId: "b-1", chatSessionId: nil))
    #expect(
      claims.appear(chat, botId: "b-1", chatSessionId: "s-1")
        == BotScreenTarget(botId: "b-1", chatSessionId: "s-1"))
    // 模拟 NavigationStack 推入时旧页面 BotPage.onDisappear 晚于 BotChatView.onAppear 触发
    #expect(claims.disappear(page) == BotScreenTarget(botId: "b-1", chatSessionId: "s-1"))
    #expect(claims.isShowing("b-1"))
    #expect(claims.disappear(chat) == nil)
    #expect(!claims.isShowing("b-1"))
  }

  @Test func popChatBackToPageKeepsPageActiveRegardlessOfOrder() {
    var claims = BotScreenClaims()
    let page = UUID()
    let chat = UUID()

    _ = claims.appear(chat, botId: "b-1", chatSessionId: "s-1")
    // 模拟返回时 BotPage.onAppear 先于 BotChatView.onDisappear 触发
    #expect(claims.appear(page, botId: "b-1") == BotScreenTarget(botId: "b-1", chatSessionId: nil))
    #expect(claims.disappear(chat) == BotScreenTarget(botId: "b-1", chatSessionId: nil))
    #expect(claims.isShowing("b-1"))
  }

  @Test func updatingSameScreenMovesTargetWithoutNilGap() {
    var claims = BotScreenClaims()
    let chat = UUID()

    #expect(claims.appear(chat, botId: "b-1", chatSessionId: nil) == BotScreenTarget(botId: "b-1"))
    // 空对话发出首条消息后获得 sessionId，原地更新不产生 nil 间隙
    #expect(
      claims.appear(chat, botId: "b-1", chatSessionId: "s-2")
        == BotScreenTarget(botId: "b-1", chatSessionId: "s-2"))
    #expect(claims.shownBotIds == ["b-1"])
  }
}

/// 供 `BotScreens` 测试使用的桩通道，按发送顺序记录 `bots.show` 请求并支持注入错误。
private final class BotScreensTestChannel: HostChannel, Sendable {
  struct State {
    var requests: [(method: String, params: JSONValue)] = []
    var failNext = false
    var holdFirst = false
    var entered: CheckedContinuation<Void, Never>?
    var gate: CheckedContinuation<Void, Never>?
  }

  private let state = Mutex(State())

  var showCalls: [(botId: String?, chatSessionId: String?)] {
    state.withLock { state in
      state.requests
        .filter { $0.method == "bots.show" }
        .map { req in
          let botId = req.params["botId"]?.stringValue
          let chatSessionId = req.params["chatSessionId"]?.stringValue
          return (botId, chatSessionId)
        }
    }
  }

  func setFailNext(_ fail: Bool) {
    state.withLock { $0.failNext = fail }
  }

  func holdNextRequest() {
    state.withLock { $0.holdFirst = true }
  }

  func waitUntilHeld() async {
    await withCheckedContinuation { continuation in
      let alreadyHeld = state.withLock { state -> Bool in
        if state.gate != nil { return true }
        state.entered = continuation
        return false
      }
      if alreadyHeld { continuation.resume() }
    }
  }

  func releaseHeld() {
    let gate = state.withLock { state -> CheckedContinuation<Void, Never>? in
      defer { state.gate = nil }
      return state.gate
    }
    gate?.resume()
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    let (shouldFail, shouldHold) = state.withLock { state -> (Bool, Bool) in
      state.requests.append((method, params))
      let fail = state.failNext
      if fail { state.failNext = false }
      let hold = state.holdFirst
      if hold { state.holdFirst = false }
      return (fail, hold)
    }
    if shouldHold {
      await withCheckedContinuation { continuation in
        let entered = state.withLock { state -> CheckedContinuation<Void, Never>? in
          state.gate = continuation
          defer { state.entered = nil }
          return state.entered
        }
        entered?.resume()
      }
    }
    if shouldFail {
      throw HostRequestError(code: "disconnected", message: "connection lost")
    }
    return .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@MainActor
@Suite struct BotScreensTests {
  @Test func navigationPushRaceDoesNotOverwriteWithNil() async {
    let channel = BotScreensTestChannel()
    let botScreens = BotScreens(client: HostClient(channel: channel))
    botScreens.reconnected()

    let page = UUID()
    let chat = UUID()

    botScreens.appear(page, botId: "b-1")
    botScreens.appear(chat, botId: "b-1", chatSessionId: "s-1")
    // 旧页面 BotPage 随后 disappear，不应向主机发 bots.show(nil)
    botScreens.disappear(page)
    await botScreens.flush()

    let calls = channel.showCalls
    #expect(calls.count == 2)
    #expect(calls[0].botId == "b-1" && calls[0].chatSessionId == nil)
    #expect(calls[1].botId == "b-1" && calls[1].chatSessionId == "s-1")

    // 彻底退出所有 Bot 页面后才上报 nil
    botScreens.disappear(chat)
    await botScreens.flush()
    let afterLeave = channel.showCalls
    #expect(afterLeave.count == 3)
    #expect(afterLeave[2].botId == nil && afterLeave[2].chatSessionId == nil)
  }

  @Test func offlineOpenThenReconnectResendsActiveBot() async {
    let channel = BotScreensTestChannel()
    let botScreens = BotScreens(client: HostClient(channel: channel))
    let page = UUID()

    // 尚未连接时进入 Bot 页面，先不发送 RPC
    botScreens.appear(page, botId: "b-1")
    await botScreens.flush()
    #expect(channel.showCalls.isEmpty)

    // 建立连接后自动补发当前前台 Bot
    botScreens.reconnected()
    await botScreens.flush()
    let calls = channel.showCalls
    #expect(calls.count == 1)
    #expect(calls[0].botId == "b-1" && calls[0].chatSessionId == nil)
  }

  @Test func reconnectWhileIdleDoesNotSendRedundantNil() async {
    let channel = BotScreensTestChannel()
    let botScreens = BotScreens(client: HostClient(channel: channel))

    botScreens.reconnected()
    botScreens.disconnected()
    botScreens.reconnected()
    await botScreens.flush()
    #expect(channel.showCalls.isEmpty)
  }

  @Test func disconnectAndReconnectResendsVisibleBotChat() async {
    let channel = BotScreensTestChannel()
    let botScreens = BotScreens(client: HostClient(channel: channel))
    let chat = UUID()

    botScreens.reconnected()
    botScreens.appear(chat, botId: "b-1", chatSessionId: "s-9")
    await botScreens.flush()
    #expect(channel.showCalls.count == 1)

    // 断线再全量重连后主机已忘记旧端口，必须补发 bots.show
    botScreens.disconnected()
    botScreens.reconnected()
    await botScreens.flush()

    let calls = channel.showCalls
    #expect(calls.count == 2)
    #expect(calls[1].botId == "b-1" && calls[1].chatSessionId == "s-9")
  }

  @Test func resumedSyncsChangesMadeOfflineAndRetriesFailedSend() async {
    let channel = BotScreensTestChannel()
    let botScreens = BotScreens(client: HostClient(channel: channel))
    let page = UUID()

    botScreens.reconnected()
    // 首次发送失败（模拟网络抖动）
    channel.setFailNext(true)
    botScreens.appear(page, botId: "b-1")
    await botScreens.flush()
    #expect(channel.showCalls.count == 1)

    // 连接恢复时自动补发
    botScreens.disconnected()
    botScreens.resumed()
    await botScreens.flush()
    #expect(channel.showCalls.count == 2)
    #expect(channel.showCalls[1].botId == "b-1")

    // 断线期间离开 Bot 页面，恢复后应同步发送 nil
    botScreens.disconnected()
    botScreens.disappear(page)
    botScreens.resumed()
    await botScreens.flush()
    #expect(channel.showCalls.count == 3)
    #expect(channel.showCalls[2].botId == nil)

    // 已同步为 nil 后再次断开并恢复（仍无 Bot 在屏）不发多余 RPC
    botScreens.disconnected()
    botScreens.resumed()
    await botScreens.flush()
    #expect(channel.showCalls.count == 3)
  }

  @Test func serializedQueuePreservesExactOrderUnderSlowNetwork() async {
    let channel = BotScreensTestChannel()
    let botScreens = BotScreens(client: HostClient(channel: channel))
    botScreens.reconnected()

    let page = UUID()
    let chat = UUID()

    channel.holdNextRequest()
    botScreens.appear(page, botId: "b-1")
    await channel.waitUntilHeld()

    // 第一条请求仍在途时连续切换，队列必须严格保序
    botScreens.appear(chat, botId: "b-1", chatSessionId: "s-1")
    botScreens.disappear(page)
    botScreens.disappear(chat)
    botScreens.appear(page, botId: "b-2")

    channel.releaseHeld()
    await botScreens.flush()

    let calls = channel.showCalls
    #expect(calls.count == 4)
    #expect(calls[0].botId == "b-1" && calls[0].chatSessionId == nil)
    #expect(calls[1].botId == "b-1" && calls[1].chatSessionId == "s-1")
    #expect(calls[2].botId == nil && calls[2].chatSessionId == nil)
    #expect(calls[3].botId == "b-2" && calls[3].chatSessionId == nil)
  }
}

@Suite struct HostCacheBotUnreadTests {
  @Test func clearBotUnreadUpdatesOnlyWhenUnread() {
    var cache = HostCache()
    cache.load(
      bots: BotList(
        bots: [
          BotView(id: "b-unread", name: "Dev", handle: "dev", unread: true),
          BotView(id: "b-read", name: "QA", handle: "qa", unread: false),
        ],
        requests: [],
        channels: []
      )
    )

    #expect(cache.clearBotUnread("b-unread") == true)
    #expect(cache.bots["b-unread"]?.unread == false)
    // 二次清除返回 false（幂等）
    #expect(cache.clearBotUnread("b-unread") == false)
    // 已读或不存在的 Bot 均返回 false
    #expect(cache.clearBotUnread("b-read") == false)
    #expect(cache.clearBotUnread("b-missing") == false)
  }
}
