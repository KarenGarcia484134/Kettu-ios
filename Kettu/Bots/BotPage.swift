import KettuKit
import SwiftUI

/// Bot 主页（Bot v3 三端统一方案）：
/// - 点击 Home 上任一 Bot 头像固定推入此主页（无论只有主对话还是多对话均不跳变路径）。
/// - 顶部：2 枚动态工作瓷砖（Tasks / Workspace）+ 下方独立干净的「Bot 记忆」单行入口（含条数与待审提案提示）。
/// - 主体：与 `ProjectPage` 1:1 同构的完整 Chats 列表（搜索框 + Default 默认对话 + Your chats 并行对话 + Channels 渠道对话 + 末尾 Archived chats + 左滑归档与右键菜单）。
/// - 底部：悬浮液态玻璃新建栏 `New chat with <Bot>` + 默认模型胶囊。
struct BotPage: View {
  let host: HostModel
  let botId: String

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  @State private var query = ""
  @State private var spaceCount: Int?
  @State private var spaceBytes: Int64?
  @State private var creatingChat = false
  @State private var showArchived = false
  @State private var showPausedCalls = false
  @State private var renameTarget: BotChat?
  @State private var renameDraft = ""
  @State private var deleteTarget: BotChat?
  @State private var actionFailure: String?

  private var bot: BotView? { host.bot(botId) }
  private var online: Bool { host.state.isConnected }

  private var allRequests: [BotRequest] {
    BotRequest.groupedAttempts(host.requests(forBot: botId)).rows.filter { $0.archivedAt == nil }
  }

  private var waitingTasksCount: Int {
    guard let bot else { return 0 }
    let reqWait = allRequests.count {
      $0.status == .waitingUser || ($0.status == .delivered && $0.awaitsDeliveryAction)
    }
    return max(bot.needsYouCount, reqWait) + (bot.channelReplies?.count ?? 0) + (bot.grantAsks?.count ?? 0)
  }

  private var activeTasksCount: Int {
    guard let bot else { return 0 }
    let reqRun = allRequests.count { $0.status == .running || $0.status == .queued || $0.status == .received }
    return max(bot.activeCount, reqRun)
  }

  private var memoryProposalCount: Int {
    host.botMemoryProposals[botId]?.count ?? 0
  }

  var body: some View {
    Group {
      if let bot {
        content(bot)
      } else {
        ContentUnavailableView(
          "Bot not found",
          image: .bot,
          description: Text("This Bot was removed or its computer is not available.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.app)
      }
    }
    .failureAlert($actionFailure)
    .task(id: "\(host.id)/\(botId)/\(online)") {
      guard online else { return }
      async let space = try? host.botSpaceList(botId)
      async let proposals: Void = host.refreshBotMemoryProposals(botId)
      if let list = await space {
        spaceCount = list.totalFileCount
        spaceBytes = list.totalBytes
      }
      _ = await proposals
    }
    .trackBotVisibility(host: host, botId: botId)
  }

  private func content(_ bot: BotView) -> some View {
    let chats = bot.allChats
    let openChats = chats.filter { !$0.archived }
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

    func matches(_ chat: BotChat) -> Bool {
      guard !trimmed.isEmpty else { return true }
      let title = chatTitle(chat, bot: bot).lowercased()
      let channelName = (chat.channel?.chatTitle ?? "").lowercased()
      return title.contains(trimmed) || channelName.contains(trimmed)
    }

    let defaultChat = bot.defaultChat
    let userChats =
      chats
      .filter { $0.kind != .channel && !$0.archived && $0.id != defaultChat?.id && matches($0) }
      .sorted { $0.updatedAt > $1.updatedAt }
    let channelChats =
      chats
      .filter { $0.kind == .channel && !$0.archived && matches($0) }
      .sorted { $0.updatedAt > $1.updatedAt }
    let archivedChats =
      chats
      .filter { $0.archived && matches($0) }
      .sorted { $0.updatedAt > $1.updatedAt }

    let activeCount = openChats.count
    let canDismiss: (BotChat) -> Bool = { chat in
      chat.sessionId != nil || openChats.count > 1
    }

    return List {
      Group {
        // 状态横幅（离线或暂停）
        if !online {
          offlineBanner
            .padding(.horizontal, 16)
            .padding(.top, 8)
        } else if bot.paused {
          pausedBanner(bot)
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }

        // 顶部 2 枚动态工作瓷砖（Tasks / Workspace）+ 独立干净的 Bot 记忆入口行
        if trimmed.isEmpty {
          BotOverviewHeader(
            waitingTasksCount: waitingTasksCount,
            activeTasksCount: activeTasksCount,
            spaceCount: spaceCount,
            spaceBytes: spaceBytes,
            memoryCount: bot.memoryCount,
            memoryProposals: host.botMemoryProposals[botId] ?? [],
            onOpenTasks: {
              app.open(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .tasks)))
            },
            onOpenWorkspace: {
              app.open(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .space)))
            },
            onOpenMemory: {
              app.open(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .memory)))
            }
          )
          .padding(.horizontal, 16)
          .padding(.top, 10)
          .padding(.bottom, 6)
        }

        // Default（当前默认对话，接收 @handle 与后台任务回报，支持平权归档/重命名/删除）
        if let defaultChat, matches(defaultChat) {
          let dismissable = canDismiss(defaultChat)
          SectionTitle(text: Text("Default"), count: 1) { EmptyView() }
          chatRow(defaultChat, bot: bot, isDefault: true, canDismiss: dismissable)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
              if dismissable {
                Button {
                  archiveChat(defaultChat, bot: bot)
                } label: {
                  Label(
                    defaultChat.sessionId == nil ? "Close" : "Archive",
                    image: defaultChat.sessionId == nil ? .close : .archive)
                }
                .tint(Palette.ink3)
              }
            }
        }

        // Your chats（用户并行对话）
        if !userChats.isEmpty {
          SectionTitle(text: Text("Your chats"), count: userChats.count) { EmptyView() }
          ForEach(userChats) { chat in
            let dismissable = canDismiss(chat)
            chatRow(chat, bot: bot, isDefault: false, canDismiss: dismissable)
              .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if dismissable {
                  Button {
                    archiveChat(chat, bot: bot)
                  } label: {
                    Label(
                      chat.sessionId == nil ? "Close" : "Archive",
                      image: chat.sessionId == nil ? .close : .archive)
                  }
                  .tint(Palette.ink3)
                }
              }
          }
        }

        // Channels（外部渠道私聊/群对话）
        if !channelChats.isEmpty {
          SectionTitle(text: Text("Channels"), count: channelChats.count) { EmptyView() }
          ForEach(channelChats) { chat in
            chatRow(chat, bot: bot, isDefault: false, canDismiss: true)
              .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button {
                  archiveChat(chat, bot: bot)
                } label: {
                  Label("Archive", image: .archive)
                }
                .tint(Palette.ink3)
              }
          }
        }

        // Archived chats 末尾入口（包含前默认对话在内的一切已归档对话）
        if !archivedChats.isEmpty {
          archivedSectionRow(count: archivedChats.count)
          if showArchived || !trimmed.isEmpty {
            ForEach(archivedChats) { chat in
              chatRow(chat, bot: bot, isDefault: false, canDismiss: false, archived: true)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                  Button {
                    restoreChat(chat, bot: bot)
                  } label: {
                    Label("Restore", image: .undo)
                  }
                  .tint(Palette.control)
                }
            }
          }
        }
      }
      .plainRow()
    }
    .environment(\.defaultMinListRowHeight, 0)
    .plainList()
    .contentMargins(.bottom, 24, for: .scrollContent)
    .searchable(
      text: $query,
      placement: .navigationBarDrawer(displayMode: .always),
      prompt: Text("Search ^[\(activeCount) chat](inflect: true)")
    )
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { toolbar(bot) }
    .kettuSafeAreaBar(edge: .bottom) { newChatBar(bot) }
    .sheet(isPresented: $showPausedCalls) {
      BotPausedCallsSheet(bot: bot)
    }
    .alert(
      "Rename chat",
      isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    ) {
      TextField("Chat title", text: $renameDraft)
      Button("Cancel", role: .cancel) { renameTarget = nil }
      Button("Save") {
        if let target = renameTarget {
          let title = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
          renameTarget = nil
          if !title.isEmpty { renameChat(target, bot: bot, title: title) }
        }
      }
    }
    .alert(
      deleteTarget.map { String(localized: "Delete “\(chatTitle($0, bot: bot))”?") } ?? "",
      isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
      presenting: deleteTarget
    ) { target in
      Button("Delete permanently", role: .destructive) {
        deleteTarget = nil
        deleteChat(target, bot: bot)
      }
      if !target.archived {
        Button("Archive instead") {
          deleteTarget = nil
          archiveChat(target, bot: bot)
        }
      }
      Button("Cancel", role: .cancel) { deleteTarget = nil }
    } message: { _ in
      Text(
        "This permanently deletes all messages in this chat and cannot be undone. \(bot.name)'s memory, workspace, grants and running work sessions are not affected."
      )
    }
  }

  // MARK: - 导航栏

  @ToolbarContentBuilder
  private func toolbar(_ bot: BotView) -> some ToolbarContent {
    ToolbarItem(placement: .principal) {
      HStack(spacing: 8) {
        BotAvatarView(
          avatar: bot.avatar,
          size: 28,
          status: bot.status,
          unread: false,
          isPrivate: bot.isPrivate,
          offline: !online,
          host: host,
          botId: bot.id,
          fallbackName: bot.name,
          ground: Palette.app
        )
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: bot.name)
            .font(Typography.scaled(15, .semibold, relativeTo: .headline))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          HStack(spacing: 4) {
            HostIcon(host.info, size: 11)
            Text(verbatim: bot.handle.isEmpty ? host.displayName : "@\(bot.handle) · \(host.displayName)")
              .lineLimit(1)
          }
          .font(Typography.scaled(11.5, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
        }
      }
    }

    ToolbarItem(placement: .topBarTrailing) {
      Menu {
        Section {
          Button {
            startNewChat(bot)
          } label: {
            Label("New chat", image: .chatAdd)
          }
          .disabled(!online || creatingChat)

          Button {
            app.open(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .tasks)))
          } label: {
            Label("Tasks", image: .taskDaily)
          }
        }
        Section {
          Button {
            host.setBotPaused(bot.id, paused: !bot.paused)
          } label: {
            Label(bot.paused ? "Resume Bot" : "Pause Bot", image: bot.paused ? .play : .pause)
          }
          .disabled(!online)

          Button {
            app.open(.botSettings(BotSettingsRoute(hostId: host.id, botId: bot.id, tab: .brain)))
          } label: {
            Label("Bot settings", image: .settings)
          }
        }
      } label: {
        Image(icon: .more)
      }
      .menuOrder(.fixed)
      .accessibilityLabel("Bot options")
    }

    ToolbarItem(placement: .topBarTrailing) {
      Button {
        app.open(.botSettings(BotSettingsRoute(hostId: host.id, botId: bot.id, tab: .brain)))
      } label: {
        Image(icon: .settings)
          .overlay(alignment: .topTrailing) {
            if memoryProposalCount > 0 {
              Circle()
                .fill(Palette.attDot)
                .frame(width: 7, height: 7)
                .offset(x: 2, y: -2)
            }
          }
      }
      .accessibilityLabel("Bot settings")
    }
  }

  // MARK: - 横幅

  private var offlineBanner: some View {
    HStack(spacing: 10) {
      Image(icon: .wifiOff)
        .font(Typography.icon(16))
        .foregroundStyle(Palette.warning)
      VStack(alignment: .leading, spacing: 2) {
        Text("\(host.displayName) is offline")
          .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
        Text("Cached chats are shown read-only until it reconnects.")
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
      }
      Spacer(minLength: 0)
    }
    .padding(12)
    .background(Palette.warningTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.warning.opacity(0.25), lineWidth: 0.5)
    }
  }

  private func pausedBanner(_ bot: BotView) -> some View {
    let callsCount = bot.pausedCalls?.count ?? 0
    return HStack(spacing: 10) {
      Image(icon: .pause)
        .font(Typography.icon(15, .semibold))
        .foregroundStyle(Palette.ink2)
      VStack(alignment: .leading, spacing: 2) {
        Text("Paused")
          .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
        if callsCount > 0 {
          Button {
            showPausedCalls = true
          } label: {
            Text("^[\(callsCount) external call](inflect: true) turned away while paused ›")
              .font(Typography.scaled(12, .medium, relativeTo: .caption))
              .foregroundStyle(Palette.primaryInk)
          }
          .buttonStyle(.plain)
        } else {
          Text("New tasks and external calls wait until resumed.")
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink2)
        }
      }
      Spacer(minLength: 8)
      Button("Resume") {
        host.setBotPaused(bot.id, paused: false)
      }
      .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
      .foregroundStyle(Palette.primaryInk)
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(Palette.primaryBg, in: Capsule())
      .buttonStyle(.plain)
    }
    .padding(12)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
    }
  }

  // MARK: - 对话列表行（与 ProjectPage 行质感对齐）

  private func chatRow(
    _ chat: BotChat, bot: BotView, isDefault: Bool, canDismiss: Bool, archived: Bool = false
  ) -> some View {
    let summary = chat.sessionId.flatMap { host.summary($0) }
    let isRunning = summary?.status == .running || summary?.status == .starting
    let replyWaits = (bot.channelReplies ?? []).count { $0.chatId == chat.id }
    let askWaits = (bot.grantAsks ?? []).count { $0.sessionId == chat.sessionId }
    let needsYou = replyWaits > 0 || askWaits > 0 || (summary?.waits == true)
    let ceiling = bot.chatCeiling(for: chat)
    let channelMeta = chat.channel.flatMap { ch in host.botChannels.first { $0.channelKey == ch.channelKey } }

    return Button {
      app.open(.botChat(BotChatRoute(hostId: host.id, botId: bot.id, chatId: chat.id)))
    } label: {
      HStack(alignment: .top, spacing: 12) {
        // 左侧对话图标或状态点阵：默认对话使用低调 Home 图标，运行/待审批优先显示状态。
        ZStack {
          if isRunning {
            DotMatrix(phase: .chase, size: 15, tint: Palette.online)
          } else if needsYou {
            Circle().fill(Palette.attDot).frame(width: 9, height: 9)
          } else if chat.kind == .channel {
            Image(icon: chat.channel?.direct == true ? .chat : .users)
              .font(Typography.icon(17))
              .foregroundStyle(Palette.iconInk)
          } else if isDefault {
            Image(icon: .home)
              .font(Typography.icon(16.5))
              .foregroundStyle(Palette.primaryInk)
          } else {
            Image(icon: .chat)
              .font(Typography.icon(17))
              .foregroundStyle(Palette.iconInk)
          }
        }
        .frame(width: 28, height: 24)
        .padding(.top, 1)

        VStack(alignment: .leading, spacing: 4) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: chatTitle(chat, bot: bot))
              .font(Typography.scaled(15.5, isDefault || needsYou ? .semibold : .medium, relativeTo: .body))
              .foregroundStyle(archived ? Palette.ink2 : Palette.ink)
              .lineLimit(1)

            if let channelMeta {
              BotChannelMicroTag(channel: channelMeta)
            } else if chat.kind == .channel {
              BotMiniTag(chat.channel?.direct == true ? "DM" : "Group")
            }

            Spacer(minLength: 4)

            let ts = max(chat.updatedAt, summary?.updatedAt ?? 0)
            if ts > 0 {
              Text(verbatim: BotV2Labels.relativeTime(ts))
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
          }

          HStack(spacing: 6) {
            if needsYou {
              Text(
                replyWaits > 0
                  ? String(localized: "\(replyWaits) reply awaiting review")
                  : String(localized: "Waiting for your approval")
              )
              .font(Typography.scaled(13, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.att)
              .lineLimit(1)
            } else if let line = summary?.lastTurn?.summary, !line.isEmpty {
              Text(verbatim: line)
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
            } else if isRunning {
              Text(summary?.activity?.displayText ?? String(localized: "Working…"))
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
            } else if isDefault {
              Text(
                bot.handle.isEmpty
                  ? String(localized: "Default chat · task reports land here")
                  : String(localized: "Default chat · @\(bot.handle) and task reports land here")
              )
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
            } else {
              Text(chat.sessionId == nil ? String(localized: "No messages yet") : String(localized: "Ready"))
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if chat.isOutsideGroup {
              BotGrantLevelPill(level: ceiling, compact: true)
            }
          }
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 11)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .contextMenu {
      if archived {
        Button {
          restoreChat(chat, bot: bot)
        } label: {
          Label("Restore chat", image: .undo)
        }
        .disabled(!online)

        Button(role: .destructive) {
          deleteTarget = chat
        } label: {
          Label("Delete chat…", image: .trash)
        }
        .disabled(!online)
      } else {
        if chat.sessionId != nil {
          Button {
            renameDraft = chatTitle(chat, bot: bot)
            renameTarget = chat
          } label: {
            Label("Rename", image: .edit)
          }
          .disabled(!online)
        }

        if !isDefault && chat.isDefaultCandidate {
          Button {
            setDefaultChat(chat, bot: bot)
          } label: {
            Label("Set as default chat", image: .home)
          }
          .disabled(!online)
        }

        if canDismiss {
          Button {
            archiveChat(chat, bot: bot)
          } label: {
            Label(
              chat.sessionId == nil ? "Close empty chat" : "Archive chat",
              image: chat.sessionId == nil ? .close : .archive)
          }
          .disabled(!online)
        }

        if chat.sessionId != nil {
          Button(role: .destructive) {
            deleteTarget = chat
          } label: {
            Label("Delete chat…", image: .trash)
          }
          .disabled(!online)
        }
      }
    }
  }

  private func archivedSectionRow(count: Int) -> some View {
    Button {
      withAnimation(.snappy(duration: 0.22)) { showArchived.toggle() }
    } label: {
      HStack(spacing: 12) {
        Image(icon: .archive).font(Typography.icon(18)).foregroundStyle(Palette.iconInk).frame(width: 28)
        Text("Archived chats").font(Typography.body).foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        Text(count, format: .number).font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
        Image(icon: showArchived ? .chevronDown : .chevronRight)
          .font(Typography.icon(12))
          .foregroundStyle(.tertiary)
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 13)
      .overlay(alignment: .top) {
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.horizontal, 20)
      }
      .padding(.top, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
  }

  // MARK: - 底部悬浮液态玻璃新建栏（与 ProjectPage 1:1 同构）

  private func newChatBar(_ bot: BotView) -> some View {
    let modelName = bot.model ?? host.agentName(bot.agentId)
    return Button {
      startNewChat(bot)
    } label: {
      HStack(spacing: 10) {
        if creatingChat {
          DotMatrix(phase: .chase, size: 15, tint: Palette.primaryInk)
        } else {
          Image(icon: .chatAdd)
            .font(Typography.icon(18, .medium))
            .foregroundStyle(Palette.primaryInk)
        }
        Text("New chat with \(bot.name)")
          .font(Typography.scaled(15, .semibold, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 6)
        HStack(spacing: 5) {
          AgentMark(bot.agentId, size: 13)
          Text(verbatim: modelName)
            .font(Typography.scaled(12, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Palette.subtle, in: Capsule())
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .kettuGlass(in: Capsule(), interactive: true, fallback: .tray)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .disabled(!online || creatingChat)
    .opacity(online ? 1 : 0.45)
    .padding(.horizontal, 16)
    .padding(.bottom, 8)
  }

  // MARK: - 辅助操作

  private func chatTitle(_ chat: BotChat, bot: BotView) -> String {
    if let chTitle = chat.channel?.chatTitle, !chTitle.isEmpty {
      return chTitle
    }
    if !chat.title.isEmpty { return chat.title }
    if let sid = chat.sessionId, let summaryTitle = host.summary(sid)?.title, !summaryTitle.isEmpty {
      return summaryTitle
    }
    return String(localized: "New chat")
  }

  private func startNewChat(_ bot: BotView) {
    guard !creatingChat else { return }
    creatingChat = true
    Task {
      defer { creatingChat = false }
      do {
        let result = try await host.newBotChat(bot.id)
        app.open(.botChat(BotChatRoute(hostId: host.id, botId: bot.id, chatId: result.chatId)))
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }

  private func archiveChat(_ chat: BotChat, bot: BotView) {
    let wasDefault = bot.isDefaultChat(chat)
    let isEmpty = chat.sessionId == nil
    let title = chatTitle(chat, bot: bot)
    Task {
      do {
        let updated = try await host.archiveBotChat(botId: bot.id, chatId: chat.id)
        guard !isEmpty else { return }
        let nextDefault = wasDefault ? updated.defaultChat : nil
        let message: String =
          if wasDefault, let nextDefault, nextDefault.sessionId != nil {
            String(localized: "Archived “\(title)”; “\(chatTitle(nextDefault, bot: updated))” is now default")
          } else {
            String(localized: "Archived “\(title)”")
          }
        app.toast = Toast(message: message) {
          Task { _ = try? await host.restoreBotChat(botId: bot.id, chatId: chat.id) }
        }
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }

  private func restoreChat(_ chat: BotChat, bot: BotView) {
    Task {
      do {
        _ = try await host.restoreBotChat(botId: bot.id, chatId: chat.id)
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }

  private func renameChat(_ chat: BotChat, bot: BotView, title: String) {
    Task {
      do {
        _ = try await host.renameBotChat(botId: bot.id, chatId: chat.id, title: title)
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }

  private func setDefaultChat(_ chat: BotChat, bot: BotView) {
    let title = chatTitle(chat, bot: bot)
    Task {
      do {
        _ = try await host.setBotDefaultChat(botId: bot.id, chatId: chat.id)
        app.toast = Toast(
          message: String(localized: "“\(title)” is now the default chat"),
          action: String(localized: "OK")
        ) {}
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }

  private func deleteChat(_ chat: BotChat, bot: BotView) {
    let wasDefault = !chat.archived && bot.isDefaultChat(chat)
    let title = chatTitle(chat, bot: bot)
    Task {
      do {
        let updated = try await host.deleteBotChat(botId: bot.id, chatId: chat.id)
        let nextDefault = wasDefault ? updated.defaultChat : nil
        let message: String =
          if wasDefault, let nextDefault, nextDefault.sessionId != nil {
            String(localized: "Deleted “\(title)”; “\(chatTitle(nextDefault, bot: updated))” is now default")
          } else {
            String(localized: "Deleted “\(title)”")
          }
        app.toast = Toast(message: message, action: String(localized: "OK")) {}
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }
}

/// Bot 主页顶部工作概览（独立非泛型子视图，避免 Release 模式深层 modifier 链栈溢出）：
/// 上排为 2 张动态工作瓷砖（任务 / 工作区），下排为独立干净的「Bot 记忆」单行入口卡片。
private struct BotOverviewHeader: View {
  let waitingTasksCount: Int
  let activeTasksCount: Int
  let spaceCount: Int?
  let spaceBytes: Int64?
  let memoryCount: Int
  let memoryProposals: [BotMemoryProposal]
  let onOpenTasks: () -> Void
  let onOpenWorkspace: () -> Void
  let onOpenMemory: () -> Void

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let tasksWaiting = waitingTasksCount > 0
    let tasksRunning = !tasksWaiting && activeTasksCount > 0
    let totalActive = waitingTasksCount + activeTasksCount
    let tasksFigure = tasksWaiting ? "\(waitingTasksCount)" : (tasksRunning ? "\(activeTasksCount)" : "0")
    let tasksSubtitle: Text =
      if tasksWaiting && activeTasksCount > 0 {
        Text("\(waitingTasksCount) waiting · \(activeTasksCount) active")
      } else if tasksWaiting {
        Text("Needs your attention")
      } else if tasksRunning {
        Text("In progress")
      } else {
        Text("Idle")
      }

    let workspaceSubtitle: Text =
      if let bytes = spaceBytes, bytes > 0 {
        Text(verbatim: BotV2Labels.byteSizeText(bytes))
      } else {
        Text("notes / inbox")
      }

    return VStack(spacing: 10) {
      HStack(spacing: 10) {
        workTile(
          icon: .taskDaily,
          iconTint: tasksRunning ? Palette.online : Palette.ink2,
          title: Text("Tasks"),
          subtitle: tasksSubtitle,
          figure: totalActive > 0 ? "\(totalActive)" : tasksFigure,
          figureMuted: !tasksWaiting && !tasksRunning,
          attention: tasksWaiting,
          running: tasksRunning,
          action: onOpenTasks
        )

        workTile(
          icon: .folder,
          iconTint: Palette.folder,
          title: Text("Workspace"),
          subtitle: workspaceSubtitle,
          figure: spaceCount.map { "\($0)" } ?? "—",
          figureMuted: (spaceCount ?? 0) == 0,
          attention: false,
          running: false,
          action: onOpenWorkspace
        )
      }

      memoryEntryRow
    }
  }

  private func workTile(
    icon: ImageResource,
    iconTint: Color,
    title: Text,
    subtitle: Text,
    figure: String,
    figureMuted: Bool,
    attention: Bool,
    running: Bool,
    action: @escaping () -> Void
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    let isDark = colorScheme == .dark

    return Button(action: action) {
      VStack(alignment: .leading, spacing: 9) {
        HStack(alignment: .center, spacing: 6) {
          ZStack {
            if attention {
              Circle()
                .fill(Palette.attDot)
                .shadow(color: Palette.attDot.opacity(isDark ? 0.32 : 0.28), radius: 3, y: 1.5)
            } else if isDark {
              Circle()
                .fill(Color.white.opacity(0.09))
                .overlay {
                  Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                }
            } else {
              Circle()
                .fill(Palette.card)
                .shadow(color: Color.black.opacity(0.05), radius: 2, y: 1)
            }
            Image(icon: icon)
              .font(Typography.icon(15, .medium))
              .foregroundStyle(attention ? Color.white : iconTint)
          }
          .frame(width: 30, height: 30)

          Spacer(minLength: 4)

          Text(verbatim: figure)
            .font(Typography.scaled(22, figureMuted ? .semibold : .bold, relativeTo: .title2))
            .foregroundStyle(attention ? Palette.att : (figureMuted ? Palette.ink3 : Palette.ink))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 5) {
            title
              .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
              .foregroundStyle(attention ? Palette.att : Palette.ink)
              .lineLimit(1)
            if running {
              DotMatrix(phase: .chase, size: 9, tint: Palette.online)
            }
          }
          subtitle
            .font(Typography.scaled(11.5, attention ? .medium : .regular, relativeTo: .caption2))
            .foregroundStyle(attention ? Palette.att : Palette.ink3)
            .lineLimit(1)
        }
      }
      .padding(.horizontal, 13)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(attention ? Palette.attTint : Palette.subtle, in: shape)
      .overlay {
        shape.strokeBorder(attention ? Palette.attRing : Palette.lineSubtle, lineWidth: 0.5)
      }
      .contentShape(shape)
    }
    .buttonStyle(RowPressStyle())
  }

  private var memoryEntryRow: some View {
    let proposalCount = memoryProposals.count
    let hasProposals = proposalCount > 0
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    return Button(action: onOpenMemory) {
      HStack(spacing: 11) {
        ZStack {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(hasProposals ? Palette.attTint : Palette.primaryBg)
          Image(icon: .idea)
            .font(Typography.icon(15, .medium))
            .foregroundStyle(hasProposals ? Palette.att : Palette.primaryInk)
        }
        .frame(width: 32, height: 32)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text("Bot memory")
              .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Text("^[\(memoryCount) entry](inflect: true)")
              .font(Typography.scaled(11, .medium, relativeTo: .caption2))
              .foregroundStyle(Palette.ink2)
              .monospacedDigit()
              .padding(.horizontal, 6.5)
              .padding(.vertical, 2)
              .background(Palette.card, in: Capsule())
              .overlay {
                Capsule().strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
              }
          }

          if hasProposals {
            let firstTitle = memoryProposals.first?.title ?? ""
            Text(
              firstTitle.isEmpty
                ? String(localized: "^[\(proposalCount) proposal](inflect: true) waiting for your review")
                : String(localized: "\(proposalCount) waiting · \(firstTitle)")
            )
            .font(Typography.scaled(12, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.att)
            .lineLimit(1)
          } else {
            Text("Shared across every chat")
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }

        Spacer(minLength: 6)

        if hasProposals {
          Circle()
            .fill(Palette.attDot)
            .frame(width: 7, height: 7)
        }

        Image(icon: .chevronRight)
          .font(Typography.icon(12, .medium))
          .foregroundStyle(.tertiary)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.subtle, in: shape)
      .overlay {
        shape.strokeBorder(hasProposals ? Palette.attRing : Palette.lineSubtle, lineWidth: 0.5)
      }
      .contentShape(shape)
    }
    .buttonStyle(RowPressStyle())
  }
}

/// 暂停期间被拦下的外部来电记录清单 Sheet。
struct BotPausedCallsSheet: View {
  let bot: BotView
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        let calls = bot.pausedCalls ?? []
        if calls.isEmpty {
          ContentUnavailableView("No paused calls", image: .pause)
        } else {
          ForEach(calls) { call in
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 6) {
                Image(icon: call.source == .webhook ? .link : .plug)
                  .font(Typography.icon(13))
                  .foregroundStyle(Palette.ink2)
                Text(verbatim: call.title)
                  .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
                if let chatTitle = call.chatTitle, !chatTitle.isEmpty {
                  Text(verbatim: "· \(chatTitle)")
                    .font(Typography.scaled(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink2)
                }
                Spacer(minLength: 4)
                Text(verbatim: BotV2Labels.relativeTime(call.at))
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
              }
              if !call.text.isEmpty {
                Text(verbatim: call.text)
                  .font(Typography.scaled(13.5, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink2)
                  .lineLimit(3)
              }
            }
            .padding(.vertical, 3)
          }
        }
      }
      .navigationTitle("Turned away while paused")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}

/// 在页面生命周期内按独立 token 向 `HostModel` 登记当前正在查看的 Bot 与对话：
/// - 出现时入栈，离开时仅撤销自身 token，避免导航推入/返回时旧页面的 `onDisappear` 误清前景状态；
/// - 同一页面切换宿主机、`botId` 或 `chatSessionId`（如空白对话发出首条消息）时，自动迁移或原地更新声明。
private struct BotVisibilityModifier: ViewModifier {
  let host: HostModel
  let botId: String
  let chatSessionId: String?

  @State private var screen = UUID()
  @State private var isVisible = false
  @State private var claimedHost: HostModel?

  private struct ClaimKey: Equatable {
    let hostIdentity: ObjectIdentifier
    let botId: String
    let chatSessionId: String?
  }

  private var claimKey: ClaimKey {
    ClaimKey(hostIdentity: ObjectIdentifier(host), botId: botId, chatSessionId: chatSessionId)
  }

  func body(content: Content) -> some View {
    content
      .onAppear {
        isVisible = true
        applyClaim()
      }
      .onChange(of: claimKey) { _, _ in
        guard isVisible else { return }
        applyClaim()
      }
      .onDisappear {
        isVisible = false
        claimedHost?.botDisappear(screen)
        claimedHost = nil
      }
  }

  private func applyClaim() {
    if let previous = claimedHost, previous !== host {
      previous.botDisappear(screen)
    }
    claimedHost = host
    host.botAppear(screen, botId: botId, chatSessionId: chatSessionId)
  }
}

extension View {
  /// 按独立页面 token 上报当前前台可见的 Bot（以及可选的具体对话会话），用于同步主机已读与未读状态。
  func trackBotVisibility(host: HostModel, botId: String, chatSessionId: String? = nil) -> some View {
    modifier(BotVisibilityModifier(host: host, botId: botId, chatSessionId: chatSessionId))
  }
}
