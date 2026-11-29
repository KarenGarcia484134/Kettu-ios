import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// 可控挂起与失败注入的测试通道，用于验证 `sessions.sendNow` 的并发防重入、失败保留与重试逻辑。
private final class ControlledSendNowChannel: HostChannel, Sendable {
  struct State {
    var requests: [(method: String, params: JSONValue)] = []
    var pending: [CheckedContinuation<JSONValue, any Error>] = []
    var holdRequests = false
    var nextError: (any Error)?
  }

  private let state = Mutex(State())

  init(holdRequests: Bool = false, nextError: (any Error)? = nil) {
    state.withLock {
      $0.holdRequests = holdRequests
      $0.nextError = nextError
    }
  }

  var requests: [(method: String, params: JSONValue)] {
    state.withLock { $0.requests }
  }

  var pendingCount: Int {
    state.withLock { $0.pending.count }
  }

  func setHoldRequests(_ hold: Bool) {
    state.withLock { $0.holdRequests = hold }
  }

  func setNextError(_ error: (any Error)?) {
    state.withLock { $0.nextError = error }
  }

  /// 放行所有已挂起的请求并返回指定结果。
  func resumeAll(with result: Result<JSONValue, any Error> = .success(.null)) {
    let waiters = state.withLock { current -> [CheckedContinuation<JSONValue, any Error>] in
      let all = current.pending
      current.pending.removeAll()
      return all
    }
    for waiter in waiters {
      waiter.resume(with: result)
    }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    let action = state.withLock { current -> (hold: Bool, error: (any Error)?) in
      current.requests.append((method, params))
      if current.holdRequests {
        return (true, nil)
      }
      let err = current.nextError
      current.nextError = nil
      return (false, err)
    }

    if action.hold {
      return try await withCheckedThrowingContinuation { continuation in
        state.withLock { $0.pending.append(continuation) }
      }
    }
    if let error = action.error {
      throw error
    }
    return .null
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}

private func userPrompt(_ id: String, text: String = "Follow up") -> QueuedPrompt {
  QueuedPrompt(id: id, content: [.text(text)], at: 1)
}

@Suite struct QueuedPromptSendabilityTests {
  @Test func identifiesSendableUserEntriesAndExcludesInternalOrReportEntries() {
    let plain = userPrompt("u1", text: "Run tests")
    let withAttachmentOnly = QueuedPrompt(
      id: "u2",
      content: [.ref(.image(mimeType: "image/png", data: nil, blob: "hash-1"))],
      at: 2
    )
    let withComments = QueuedPrompt(
      id: "u3",
      content: [.text("> quoted\n\nPlease fix")],
      at: 3,
      comments: QueuedComments(count: 1, text: "Please fix")
    )
    let fromDevice = QueuedPrompt(
      id: "u4",
      content: [.text("From iPad")],
      at: 4,
      device: FromDevice(id: "d1", name: "iPad")
    )
    let fromSessionPrompt = QueuedPrompt(
      id: "u5",
      content: [.text("Cross-session prompt")],
      at: 5,
      from: FromSession(sessionId: "s-other", title: "Worker", report: false, ended: nil)
    )
    let completionReport = QueuedPrompt(
      id: "r1",
      content: [.text("Sub-session finished")],
      at: 6,
      from: FromSession(
        sessionId: "s-child",
        title: "Child",
        ended: FromSession.Ended(agent: "codex", stopReason: .endTurn)
      )
    )
    let kettuReminder = QueuedPrompt(id: "k1", content: [.text("Step reminder")], at: 7, kettu: true)
    let approvalAnswer = QueuedPrompt(id: "a1", content: [.text("Approved")], at: 8, approval: true)
    let emptyItem = QueuedPrompt(id: "e1", content: [], at: 9)

    #expect(plain.isSendable)
    #expect(withAttachmentOnly.isSendable)
    #expect(withComments.isSendable)
    #expect(fromDevice.isSendable)
    #expect(fromSessionPrompt.isSendable)

    #expect(!completionReport.isSendable)
    #expect(!kettuReminder.isSendable)
    #expect(!approvalAnswer.isSendable)
    #expect(!emptyItem.isSendable)

    // 混合队列应跳过队首不可发送条目，选中第一条可发送消息。
    let mixed = [completionReport, kettuReminder, approvalAnswer, emptyItem, plain, withComments]
    #expect(mixed.firstSendable?.id == "u1")

    // 全为不可发送条目时应返回 nil。
    let nonSendableOnly = [completionReport, kettuReminder, approvalAnswer, emptyItem]
    #expect(nonSendableOnly.firstSendable == nil)
  }
}

@Suite struct ComposerControlsStateTests {
  @Test func runningWithEmptyQueueShowsStopOnly() {
    let state = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [], hasDraftContent: false, canSendDraft: false)
    )
    #expect(state.primary == .stop)
    #expect(state.primaryEnabled)
    #expect(!state.showsSeparateStop)
    #expect(state.stopEnabled)
  }

  @Test func runningWithEmptyComposerAndQueuedMessagesShowsSendHeadAndSeparateStop() {
    let q1 = userPrompt("q1", text: "First queued")
    let q2 = userPrompt("q2", text: "Second queued")

    // 单条队列消息：主按钮显示发送队首，同时提供独立停止按钮。
    let single = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [q1], hasDraftContent: false, canSendDraft: false)
    )
    #expect(single.primary == .sendQueuedHead(itemId: "q1"))
    #expect(single.primaryEnabled)
    #expect(single.showsSeparateStop)
    #expect(single.stopEnabled)

    // 多条队列消息：主按钮指向第一条可发送消息；队首出队后切到下一条，清空后恢复停止按钮。
    let multiple = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [q1, q2], hasDraftContent: false, canSendDraft: false)
    )
    #expect(multiple.primary == .sendQueuedHead(itemId: "q1"))
    #expect(multiple.showsSeparateStop)

    let afterFirstSent = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [q2], hasDraftContent: false, canSendDraft: false)
    )
    #expect(afterFirstSent.primary == .sendQueuedHead(itemId: "q2"))
    #expect(afterFirstSent.showsSeparateStop)

    let afterAllSent = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [], hasDraftContent: false, canSendDraft: false)
    )
    #expect(afterAllSent.primary == .stop)
    #expect(!afterAllSent.showsSeparateStop)
  }

  @Test func skipsNonSendableQueuedEntriesAndFallsBackToStopWhenNoneSendable() {
    let report = QueuedPrompt(
      id: "rep-1",
      content: [.text("Done")],
      from: FromSession(sessionId: "s2", title: "Child", ended: .init(agent: "claude-code", stopReason: .endTurn))
    )
    let reminder = QueuedPrompt(id: "ket-1", content: [.text("Reminder")], kettu: true)
    let user = userPrompt("q-user", text: "Next task")

    let mixed = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [report, reminder, user])
    )
    #expect(mixed.primary == .sendQueuedHead(itemId: "q-user"))
    #expect(mixed.showsSeparateStop)

    let onlyInternal = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [report, reminder])
    )
    #expect(onlyInternal.primary == .stop)
    #expect(!onlyInternal.showsSeparateStop)
  }

  @Test func pausedQueueDoesNotPromoteHeadToPrimarySend() {
    let q1 = userPrompt("q1", text: "Paused item")

    // 停止/失败后队列暂停且会话空闲：主按钮保持禁用发送态，避免误调用需要运行中轮次的 sendNow。
    for idleStatus in [SessionStatus.ready, .failed, .closed] {
      let idlePaused = ComposerControlsState.resolve(
        ComposerControlsInput(status: idleStatus, queue: [q1], queuePaused: true)
      )
      #expect(idlePaused.primary == .sendDraft(enabled: false))
      #expect(!idlePaused.primaryEnabled)
      #expect(!idlePaused.showsSeparateStop)
    }

    // 运行中但队列仍处于暂停态：主按钮保持停止，不绕过暂停标志把旧队首变成主发送动作。
    let runningPaused = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [q1], queuePaused: true)
    )
    #expect(runningPaused.primary == .stop)
    #expect(runningPaused.primaryEnabled)
    #expect(!runningPaused.showsSeparateStop)

    // 队列恢复（queuePaused = false）后自动切回发送队首 + 独立停止按钮。
    let resumed = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [q1], queuePaused: false)
    )
    #expect(resumed.primary == .sendQueuedHead(itemId: "q1"))
    #expect(resumed.showsSeparateStop)
  }

  @Test func typingDraftWhileQueueNonEmptySendsDraftNotQueuedHeadAndKeepsSeparateStop() {
    let q1 = userPrompt("q1", text: "Queued head")

    // 输入草稿后，主按钮必须发送/排队草稿而非队首，且独立停止入口持续可见。
    let withDraft = ComposerControlsState.resolve(
      ComposerControlsInput(
        status: .running,
        queue: [q1],
        hasDraftContent: true,
        canSendDraft: true
      )
    )
    #expect(withDraft.primary == .queueDraft)
    #expect(withDraft.primaryEnabled)
    #expect(withDraft.showsSeparateStop)
    #expect(withDraft.stopEnabled)

    // 附件正在上传（hasDraftContent = true 但 canSendDraft = false）：不能误切回发送队首。
    let uploadingAttachment = ComposerControlsState.resolve(
      ComposerControlsInput(
        status: .running,
        queue: [q1],
        hasDraftContent: true,
        canSendDraft: false
      )
    )
    #expect(uploadingAttachment.primary == .stop)
    #expect(!uploadingAttachment.showsSeparateStop)

    // 清空草稿后重新回到发送队首，独立停止按钮保持存在。
    let cleared = ComposerControlsState.resolve(
      ComposerControlsInput(
        status: .running,
        queue: [q1],
        hasDraftContent: false,
        canSendDraft: false
      )
    )
    #expect(cleared.primary == .sendQueuedHead(itemId: "q1"))
    #expect(cleared.showsSeparateStop)
  }

  @Test func awaitingPermissionAndGuardsPreventQueuedHeadSend() {
    let q1 = userPrompt("q1", text: "Queued head")

    // 等待权限审批且输入框为空：主按钮保持停止。
    let awaitingEmpty = ComposerControlsState.resolve(
      ComposerControlsInput(status: .awaitingPermission, queue: [q1])
    )
    #expect(awaitingEmpty.primary == .stop)
    #expect(!awaitingEmpty.showsSeparateStop)

    // 等待权限审批且输入文字回复：主按钮为拒绝并发送，同时保留独立停止按钮。
    let awaitingWithReply = ComposerControlsState.resolve(
      ComposerControlsInput(
        status: .awaitingPermission,
        queue: [q1],
        hasDraftContent: true,
        canSendDraft: true,
        hasWaitingPermission: true
      )
    )
    #expect(awaitingWithReply.primary == .denyAndSend)
    #expect(awaitingWithReply.primaryEnabled)
    #expect(awaitingWithReply.showsSeparateStop)
    #expect(awaitingWithReply.stopEnabled)

    // 切换智能体、离线/重连或非实时缓存线程时均不启用队首立即发送。
    let switching = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [q1], isSwitchingAgent: true)
    )
    #expect(switching.primary == .stop)

    let disconnectedEmpty = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [q1], isConnected: false)
    )
    #expect(disconnectedEmpty.primary == .stop)
    #expect(!disconnectedEmpty.primaryEnabled)

    let reconnectingWithDraft = ComposerControlsState.resolve(
      ComposerControlsInput(
        status: .running,
        queue: [q1],
        hasDraftContent: true,
        canSendDraft: true,
        isConnected: false
      )
    )
    #expect(reconnectingWithDraft.primary == .queueDraft)
    #expect(reconnectingWithDraft.primaryEnabled)
    #expect(reconnectingWithDraft.showsSeparateStop)
    #expect(!reconnectingWithDraft.stopEnabled)

    let cached = ComposerControlsState.resolve(
      ComposerControlsInput(status: .running, queue: [q1], isLiveThread: false)
    )
    #expect(cached.primary == .stop)
  }

  @Test func inFlightQueuedSendDisablesPrimaryWithoutFlashingBackToStop() {
    let q1 = userPrompt("q1", text: "Queued head")
    let state = ComposerControlsState.resolve(
      ComposerControlsInput(
        status: .running,
        queue: [q1],
        isSendingQueuedNow: true
      )
    )
    // 在途期间主按钮维持发送队首形态并禁用，避免按钮瞬间闪回停止导致双击误停。
    #expect(state.primary == .sendQueuedHead(itemId: "q1"))
    #expect(!state.primaryEnabled)
    #expect(state.showsSeparateStop)
    #expect(state.stopEnabled)
  }
}

@Suite struct QueueSendNowCoordinatorTests {
  @Test @MainActor func doubleTapWhileInFlightDispatchesOnlyOneSendNowRequest() async {
    let channel = ControlledSendNowChannel(holdRequests: true)
    let client = HostClient(channel: channel)
    let coordinator = QueueSendNowCoordinator()
    var errors: [any Error] = []

    // 同一主线程 tick 内快速连点两次：第一次同步抢占锁，第二次立即被忽略。
    let firstTask = coordinator.startSendNow(sessionId: "s1", itemId: "q1", using: client) { errors.append($0) }
    let secondTask = coordinator.startSendNow(sessionId: "s1", itemId: "q1", using: client) { errors.append($0) }
    let thirdTask = coordinator.startSendNow(sessionId: "s1", itemId: "q2", using: client) { errors.append($0) }

    #expect(firstTask != nil)
    #expect(secondTask == nil)
    #expect(thirdTask == nil)
    #expect(coordinator.isSending)
    #expect(coordinator.inFlightItemId == "q1")

    // 等待挂起的 RPC 进入通道后放行。
    while channel.pendingCount == 0 {
      await Task.yield()
    }
    #expect(channel.requests.count == 1)
    #expect(channel.requests[0].method == "sessions.sendNow")
    #expect(channel.requests[0].params == ["sessionId": "s1", "itemId": "q1"])

    channel.resumeAll(with: .success(.null))
    await firstTask?.value

    #expect(!coordinator.isSending)
    #expect(coordinator.inFlightItemId == nil)
    #expect(errors.isEmpty)

    // 第一条完成后，可以继续发送下一条队列消息。
    channel.setHoldRequests(false)
    let nextTask = coordinator.startSendNow(sessionId: "s1", itemId: "q2", using: client) { errors.append($0) }
    #expect(nextTask != nil)
    await nextTask?.value
    #expect(channel.requests.count == 2)
    #expect(channel.requests[1].params == ["sessionId": "s1", "itemId": "q2"])
    #expect(errors.isEmpty)
  }

  @Test @MainActor func failurePreservesQueuedItemSurfacesErrorAndAllowsRetry() async {
    let failure = HostRequestError(code: "busy", message: "No active turn")
    let channel = ControlledSendNowChannel(holdRequests: false, nextError: failure)
    let client = HostClient(channel: channel)
    let coordinator = QueueSendNowCoordinator()

    let queue = [userPrompt("q1", text: "Keep me on failure"), userPrompt("q2", text: "Second")]
    var surfaced: [HostRequestError] = []

    let failedTask = coordinator.startSendNow(
      sessionId: "s1",
      itemId: queue.firstSendable!.id,
      using: client
    ) { error in
      if let hostError = error as? HostRequestError { surfaced.append(hostError) }
    }
    await failedTask?.value

    // 失败后必须向调用方上报错误原因、释放锁定，且原始队列消息完好保留。
    #expect(surfaced == [failure])
    #expect(!coordinator.isSending)
    #expect(coordinator.inFlightItemId == nil)
    #expect(queue.map(\.id) == ["q1", "q2"])

    // 锁定释放后重试同一队首消息可正常再次发送并成功。
    let retryTask = coordinator.startSendNow(
      sessionId: "s1",
      itemId: queue.firstSendable!.id,
      using: client
    ) { error in
      if let hostError = error as? HostRequestError { surfaced.append(hostError) }
    }
    await retryTask?.value

    #expect(channel.requests.count == 2)
    #expect(
      channel.requests.allSatisfy {
        $0.method == "sessions.sendNow" && $0.params == ["sessionId": "s1", "itemId": "q1"]
      })
    #expect(surfaced.count == 1)
    #expect(!coordinator.isSending)
  }

  @Test @MainActor func sendFirstSendableSkipsNonSendableItemsAndGuardsConcurrentCalls() async throws {
    let channel = ControlledSendNowChannel(holdRequests: true)
    let client = HostClient(channel: channel)
    let coordinator = QueueSendNowCoordinator()

    let report = QueuedPrompt(
      id: "rep-1",
      content: [.text("Child ended")],
      from: FromSession(sessionId: "s-child", title: "Child", ended: .init(agent: "codex", stopReason: .endTurn))
    )
    let user = userPrompt("q-first", text: "Actual message")

    // 无可发送条目时直接返回 nil 且不发 RPC。
    let emptySent = try await coordinator.sendFirstSendable(sessionId: "s1", in: [report], using: client)
    #expect(emptySent == nil)
    #expect(channel.requests.isEmpty)

    // 有可发送条目时，并发调用只派发一次 RPC 且命中第一条可发送条目。
    let firstTask = Task { @MainActor in
      try await coordinator.sendFirstSendable(sessionId: "s1", in: [report, user], using: client)
    }
    while channel.pendingCount == 0 {
      await Task.yield()
    }
    let duplicateSent = try await coordinator.sendNow(sessionId: "s1", itemId: "q-first", using: client)
    #expect(!duplicateSent)
    #expect(channel.requests.count == 1)
    #expect(channel.requests[0].params == ["sessionId": "s1", "itemId": "q-first"])

    channel.resumeAll(with: .success(.null))
    let sentId = try await firstTask.value
    #expect(sentId == "q-first")
    #expect(!coordinator.isSending)
  }
}

@Suite struct QueuedPromptPreviewTests {
  @Test func collapsesMultiLineAndWhitespaceTextIntoSingleLineSnippet() {
    let item = QueuedPrompt(
      id: "q1",
      content: [.text("  First line\n\n\tSecond   line  \nThird ")],
      at: 1
    )
    #expect(item.previewSnippet == .text("First line Second line Third"))
  }

  @Test func prefersCommentPreviewAndFallsBackToCommentCountWhenBlank() {
    let withSummary = QueuedPrompt(
      id: "q2",
      content: [.text("> quoted passage\n\nLong raw prompt")],
      at: 2,
      comments: QueuedComments(count: 2, text: "  Fix typo\nin header ")
    )
    #expect(withSummary.previewSnippet == .text("Fix typo in header"))

    let blankSummary = QueuedPrompt(
      id: "q3",
      content: [.text("> quoted passage")],
      at: 3,
      comments: QueuedComments(count: 3, text: "   \n\t ")
    )
    #expect(blankSummary.previewSnippet == .comments(3))
  }

  @Test func fallsBackToAttachmentCountWhenNoTextIsPresent() {
    let singleImage = QueuedPrompt(
      id: "q4",
      content: [.ref(.image(mimeType: "image/png", data: nil, blob: "b1"))],
      at: 4
    )
    #expect(singleImage.attachmentCount == 1)
    #expect(singleImage.previewSnippet == .attachments(1))

    let blankTextAndTwoRefs = QueuedPrompt(
      id: "q5",
      content: [
        .text("  \n  "),
        .ref(.image(mimeType: "image/png", data: nil, blob: "b1")),
        .ref(.link(uri: "file:///tmp/spec.md", name: "spec.md")),
      ],
      at: 5
    )
    #expect(blankTextAndTwoRefs.attachmentCount == 2)
    #expect(blankTextAndTwoRefs.previewSnippet == .attachments(2))

    let textWithImage = QueuedPrompt(
      id: "q6",
      content: [
        .text("Inspect screenshot"),
        .ref(.image(mimeType: "image/png", data: nil, blob: "b2")),
      ],
      at: 6
    )
    #expect(textWithImage.previewSnippet == .text("Inspect screenshot"))
  }

  @Test func stripsBotContextPreambleAndHandlesEmptyItems() {
    let withPreamble = QueuedPrompt(
      id: "q7",
      content: [.text("<kettu-bot-context>\nsystem instructions\n</kettu-bot-context>\n\nShip\nrelease")],
      at: 7
    )
    #expect(withPreamble.previewSnippet == .text("Ship release"))

    let empty = QueuedPrompt(id: "q8", content: [.text("   \n  ")], at: 8)
    #expect(empty.previewSnippet == .empty)
  }
}

@Suite struct ComposerQueueLayoutTests {
  @Test func usesStableDefaultsBeforeGeometryIsMeasured() {
    #expect(
      ComposerQueueLayout.expandedListMaxHeight(composerTopY: 0, keyboardFocused: false)
        == ComposerQueueLayout.defaultUnfocusedMaxHeight)
    #expect(
      ComposerQueueLayout.expandedListMaxHeight(composerTopY: 0, keyboardFocused: true)
        == ComposerQueueLayout.defaultFocusedMaxHeight)
    #expect(
      ComposerQueueLayout.expandedListMaxHeight(composerTopY: .nan, keyboardFocused: true)
        == ComposerQueueLayout.defaultFocusedMaxHeight)
    #expect(ComposerQueueLayout.defaultFocusedMaxHeight < ComposerQueueLayout.defaultUnfocusedMaxHeight)
  }

  @Test func boundsExpandedHeightResponsivelyAcrossHeightsAndKeyboardFocus() {
    let portraitUnfocused = ComposerQueueLayout.expandedListMaxHeight(composerTopY: 690, keyboardFocused: false)
    let portraitFocused = ComposerQueueLayout.expandedListMaxHeight(composerTopY: 370, keyboardFocused: true)
    #expect(portraitUnfocused >= ComposerQueueLayout.minListHeight)
    #expect(portraitUnfocused <= ComposerQueueLayout.unfocusedCap)
    #expect(portraitFocused >= ComposerQueueLayout.minListHeight)
    #expect(portraitFocused <= ComposerQueueLayout.focusedCap)
    #expect(portraitFocused < portraitUnfocused)

    // Large screens cap cleanly so the queue never dominates the thread.
    let tallUnfocused = ComposerQueueLayout.expandedListMaxHeight(composerTopY: 1200, keyboardFocused: false)
    let tallFocused = ComposerQueueLayout.expandedListMaxHeight(composerTopY: 900, keyboardFocused: true)
    #expect(tallUnfocused == ComposerQueueLayout.unfocusedCap)
    #expect(tallFocused == ComposerQueueLayout.focusedCap)

    // Very short landscape windows still keep a positive scrollable floor.
    let cramped = ComposerQueueLayout.expandedListMaxHeight(composerTopY: 180, keyboardFocused: true)
    #expect(cramped >= ComposerQueueLayout.compactFloorHeight)
    #expect(cramped.isFinite)
  }

  @Test func scalesMonotonicallyWithComposerTopY() {
    let samples: [Double] = [180, 260, 360, 480, 680, 960]
    let unfocused = samples.map { ComposerQueueLayout.expandedListMaxHeight(composerTopY: $0, keyboardFocused: false) }
    let focused = samples.map { ComposerQueueLayout.expandedListMaxHeight(composerTopY: $0, keyboardFocused: true) }
    for index in 1..<samples.count {
      #expect(unfocused[index] >= unfocused[index - 1])
      #expect(focused[index] >= focused[index - 1])
    }
  }
}
