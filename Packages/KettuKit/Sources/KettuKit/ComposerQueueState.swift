import Foundation
import Observation

extension QueuedPrompt {
  /// 判断该队列条目是否为可立即发送（Send now / steer）的消息。
  /// 子会话完成回报（`from.ended`）、Kettu 内部提醒（`kettu`）、卡片审批回复（`approval`）与空内容条目均排除在外。
  public var isSendable: Bool {
    if from?.ended != nil { return false }
    if kettu == true || approval == true { return false }
    return !content.isEmpty
  }
}

extension Sequence where Element == QueuedPrompt {
  /// 返回队列中第一条可立即发送的消息；若队列为空或全为不可发送条目则返回 nil。
  public var firstSendable: QueuedPrompt? {
    first(where: \.isSendable)
  }
}

/// Resolved single-line preview for a queued prompt: comment summary first, then
/// whitespace-collapsed plain text, then an attachment count fallback.
public enum QueuedPromptSnippet: Equatable, Sendable {
  case text(String)
  case comments(Int)
  case attachments(Int)
  case empty
}

extension QueuedPrompt {
  /// Number of non-text attachment or reference blocks in the sanitized message content.
  public var attachmentCount: Int {
    content.displayContent.reduce(into: 0) { count, part in
      if case .ref = part { count += 1 }
    }
  }

  /// Collapses newlines and runs of whitespace into single spaces and trims both ends.
  public static func collapseSingleLine(_ raw: String) -> String {
    raw
      .components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  /// Single-line snippet used by both the collapsed queue preview bar and expanded queue rows.
  public var previewSnippet: QueuedPromptSnippet {
    if let comments {
      let summary = Self.collapseSingleLine(comments.text)
      if !summary.isEmpty { return .text(summary) }
      if comments.count > 0 { return .comments(comments.count) }
    }
    let collapsed = Self.collapseSingleLine(content.plainText)
    if !collapsed.isEmpty { return .text(collapsed) }
    let count = attachmentCount
    if count > 0 { return .attachments(count) }
    return .empty
  }
}

/// Responsive vertical bounds for the expanded composer queue list so long queues remain
/// scrollable without crowding the composer or colliding with the navigation bar when the
/// keyboard is open.
public enum ComposerQueueLayout {
  public static let defaultUnfocusedMaxHeight: Double = 240
  public static let defaultFocusedMaxHeight: Double = 156
  public static let unfocusedCap: Double = 280
  public static let focusedCap: Double = 180
  public static let minListHeight: Double = 96
  public static let compactFloorHeight: Double = 64
  public static let topChromeReserve: Double = 120
  public static let headerChromeReserve: Double = 56

  /// Computes the maximum height of the expanded queue scroll area from the stable global top Y
  /// coordinate of `ComposerTray` (which does not shift when the queue above it expands or
  /// collapses) and whether the composer text field currently holds keyboard focus.
  public static func expandedListMaxHeight(composerTopY: Double, keyboardFocused: Bool) -> Double {
    guard composerTopY.isFinite, composerTopY > 0 else {
      return keyboardFocused ? defaultFocusedMaxHeight : defaultUnfocusedMaxHeight
    }
    let available = max(0, composerTopY - topChromeReserve - headerChromeReserve)
    if available <= minListHeight {
      return max(compactFloorHeight, available).rounded()
    }
    let ratio = keyboardFocused ? 0.58 : 0.48
    let cap = keyboardFocused ? focusedCap : unfocusedCap
    return min(cap, max(minListHeight, available * ratio)).rounded()
  }
}

/// 决定会话输入框右侧主按钮与独立停止按钮状态的输入上下文。
public struct ComposerControlsInput: Equatable, Sendable {
  /// 当前会话运行状态。
  public var status: SessionStatus
  /// 当前会话消息队列（队首在前）。
  public var queue: [QueuedPrompt]
  /// 消息队列是否处于暂停状态（如停止、失败或重启后等待恢复）。
  public var queuePaused: Bool
  /// 输入框是否包含草稿内容（非空白文本、附件或批注评论，包含仍在上传中的附件）。
  public var hasDraftContent: Bool
  /// 当前草稿是否满足发送条件（包含附件上传完成与连接/暂存条件）。
  public var canSendDraft: Bool
  /// 当前是否存在等待权限审批且可用文字拒绝的请求。
  public var hasWaitingPermission: Bool
  /// 是否已选择待随下一条消息生效的智能体切换。
  public var isSwitchingAgent: Bool
  /// 主机当前是否已连接。
  public var isConnected: Bool
  /// 当前展示的会话线程是否为实时在线状态（非缓存快照）。
  public var isLiveThread: Bool
  /// 当前是否已有“立即发送队列消息”请求在途，用于防止重复点击。
  public var isSendingQueuedNow: Bool

  public init(
    status: SessionStatus,
    queue: [QueuedPrompt] = [],
    queuePaused: Bool = false,
    hasDraftContent: Bool = false,
    canSendDraft: Bool = false,
    hasWaitingPermission: Bool = false,
    isSwitchingAgent: Bool = false,
    isConnected: Bool = true,
    isLiveThread: Bool = true,
    isSendingQueuedNow: Bool = false
  ) {
    self.status = status
    self.queue = queue
    self.queuePaused = queuePaused
    self.hasDraftContent = hasDraftContent
    self.canSendDraft = canSendDraft
    self.hasWaitingPermission = hasWaitingPermission
    self.isSwitchingAgent = isSwitchingAgent
    self.isConnected = isConnected
    self.isLiveThread = isLiveThread
    self.isSendingQueuedNow = isSendingQueuedNow
  }
}

/// 会话输入框右侧操作区（主按钮 + 独立停止按钮）的解析结果。
public struct ComposerControlsState: Equatable, Sendable {
  /// 主按钮对应的交互形态。
  public enum PrimaryAction: Equatable, Sendable {
    /// 拒绝当前等待中的权限请求并发送草稿（长按可改为排队）。
    case denyAndSend
    /// 运行中发送草稿：默认加入队列，长按可选择“排队”或“立即发送”。
    case queueDraft
    /// 运行中且输入框为空、队列存在可发送消息：主按钮显示发送，点击复用“立即发送”逻辑发送该队首消息。
    case sendQueuedHead(itemId: String)
    /// 运行中且无可发送草稿或可发送队首消息：主按钮显示停止。
    case stop
    /// 非运行态发送草稿（`enabled` 为 false 时呈现禁用态）。
    case sendDraft(enabled: Bool)
  }

  /// 右下角主按钮的动作形态。
  public var primary: PrimaryAction
  /// 主按钮当前是否允许交互（例如在途发送队首或无内容时为 false）。
  public var primaryEnabled: Bool
  /// 是否在主按钮旁显示独立的停止按钮（确保运行中主按钮切为发送时仍有一键停止入口）。
  public var showsSeparateStop: Bool
  /// 独立停止按钮是否允许交互（仅主机在线连接时可点）。
  public var stopEnabled: Bool

  public init(
    primary: PrimaryAction,
    primaryEnabled: Bool,
    showsSeparateStop: Bool,
    stopEnabled: Bool
  ) {
    self.primary = primary
    self.primaryEnabled = primaryEnabled
    self.showsSeparateStop = showsSeparateStop
    self.stopEnabled = stopEnabled
  }

  /// 根据当前会话与输入框状态，解析主按钮与独立停止按钮的展示与可用状态。
  public static func resolve(_ input: ComposerControlsInput) -> ComposerControlsState {
    let running = input.status.isRunning

    // 1. 存在待审批权限请求且草稿可发送：主按钮用于“拒绝并发送”，运行中保留独立停止按钮。
    if input.hasWaitingPermission, input.canSendDraft {
      return ComposerControlsState(
        primary: .denyAndSend,
        primaryEnabled: true,
        showsSeparateStop: running,
        stopEnabled: running && input.isConnected
      )
    }

    // 2. 运行中且草稿可发送（无论队列是否非空）：主按钮发送/排队草稿，同时保留独立停止按钮。
    if running, input.canSendDraft {
      return ComposerControlsState(
        primary: .queueDraft,
        primaryEnabled: true,
        showsSeparateStop: true,
        stopEnabled: input.isConnected
      )
    }

    // 3. 活跃运行中、输入框为空、队列未暂停且存在可发送队首消息：
    // 主按钮显示发送并复用“立即发送”发送队首；在途期间禁用防连点，独立停止按钮始终可达。
    if input.status == .running,
      !input.hasWaitingPermission,
      !input.hasDraftContent,
      !input.queuePaused,
      !input.isSwitchingAgent,
      input.isConnected,
      input.isLiveThread,
      let head = input.queue.firstSendable
    {
      return ComposerControlsState(
        primary: .sendQueuedHead(itemId: head.id),
        primaryEnabled: !input.isSendingQueuedNow,
        showsSeparateStop: true,
        stopEnabled: input.isConnected
      )
    }

    // 4. 其余运行中场景（空队列、仅含不可发送条目、队列已暂停、等待审批、附件上传中、未连接等）：
    // 主按钮本身即停止按钮，不重复渲染第二个停止按钮。
    if running {
      return ComposerControlsState(
        primary: .stop,
        primaryEnabled: input.isConnected,
        showsSeparateStop: false,
        stopEnabled: input.isConnected
      )
    }

    // 5. 非运行态：常规发送按钮。
    return ComposerControlsState(
      primary: .sendDraft(enabled: input.canSendDraft),
      primaryEnabled: input.canSendDraft,
      showsSeparateStop: false,
      stopEnabled: false
    )
  }
}

/// 协调单会话内队列消息的“立即发送（`sessions.sendNow`）”请求：
/// - 保证同一会话同一时刻仅允许一个 `sessions.sendNow` 请求在途，拦截双击或并发点击；
/// - 失败时不删除或篡改队列内容，将错误交给调用方展示并释放锁定以便重试。
@Observable
@MainActor
public final class QueueSendNowCoordinator {
  /// 当前在途发送的队列条目 ID；无在途请求时为 nil。
  public private(set) var inFlightItemId: String?

  public init() {}

  /// 当前是否已有队列立即发送请求在途。
  public var isSending: Bool { inFlightItemId != nil }

  /// 同步抢占在途锁并启动异步 `sessions.sendNow` 请求；若已有请求在途则返回 nil。
  /// 供按钮点击入口调用，确保同一事件循环内的连续点击立即被拦截且按钮同步进入禁用态。
  @discardableResult
  public func startSendNow(
    sessionId: String,
    itemId: String,
    using client: HostClient,
    onError: @escaping @MainActor (any Error) -> Void
  ) -> Task<Void, Never>? {
    guard inFlightItemId == nil else { return nil }
    inFlightItemId = itemId
    return Task { @MainActor [weak self] in
      defer {
        if self?.inFlightItemId == itemId { self?.inFlightItemId = nil }
      }
      do {
        try await client.sendNow(sessionId, itemId: itemId)
      } catch {
        onError(error)
      }
    }
  }

  /// 在无在途请求时发送指定 `itemId` 的 `sessions.sendNow` 请求。
  /// - Returns: 实际发起了请求返回 `true`；已有在途请求被忽略返回 `false`。
  @discardableResult
  public func sendNow(
    sessionId: String,
    itemId: String,
    using client: HostClient
  ) async throws -> Bool {
    guard inFlightItemId == nil else { return false }
    inFlightItemId = itemId
    defer {
      if inFlightItemId == itemId { inFlightItemId = nil }
    }
    try await client.sendNow(sessionId, itemId: itemId)
    return true
  }

  /// 查找队列中第一条可发送条目，并在无在途请求时发起 `sessions.sendNow`。
  /// - Returns: 实际发送的条目 ID；若无满足条件的可发送条目或已有请求在途则返回 `nil`。
  @discardableResult
  public func sendFirstSendable(
    sessionId: String,
    in queue: [QueuedPrompt],
    using client: HostClient
  ) async throws -> String? {
    guard inFlightItemId == nil, let first = queue.firstSendable else { return nil }
    inFlightItemId = first.id
    defer {
      if inFlightItemId == first.id { inFlightItemId = nil }
    }
    try await client.sendNow(sessionId, itemId: first.id)
    return first.id
  }
}
