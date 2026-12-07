import KettuKit
import SwiftUI

/// Bots 主列表页与按主机推入的 Bots 页（对齐高保真设计稿帧 02 / 03 / 04）：
/// - 顶栏右侧增加 `+` 按钮，直接拉起 `BotEditorSheet` 新建 Bot；
/// - 彻底移除旧胖卡片与抢眼开关，改为白纸平铺 66pt 紧凑行（复用 `BotCompactRow`），支持左滑 Pause / Resume；
/// - 存在待审批子会话时，顶部原生浮起 `BotNeedsApprovalCard`，并自动将列表分为 `Active now` 与 `Quiet`；
/// - 0 个 Bot 时展示三枚折纸头像合体的首次引导空态与 3 个一键预设模板行；
/// - 底部收拢为紧凑 18pt 圆角 `Channel plugins` 分组卡，点击任一行弹出 `BotChannelConfigSheet`。
struct BotsListView: View {
  /// 单机推入时的电脑筛选；`root == true` 时跟随全局 `app.hostFilter`。
  var hostId: String? = nil
  /// 为 true 时作为 iPhone/iPad 顶层 Bots 标签页根视图渲染。
  var root = false

  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout

  @State private var asks = PendingAsks()
  @State private var selectedWaitingId: String?
  @State private var channelTarget: ChannelTarget?

  private struct ChannelTarget: Identifiable {
    let host: HostModel
    let channel: BotChannelView
    var id: String { "\(host.id)/\(channel.channelKey)" }
  }

  private var targetHosts: [HostModel] {
    let chosen = root ? app.hostFilter : hostId
    if let chosen, let host = app.host(chosen) { return [host] }
    return app.hosts
  }

  private var primaryConnectedHost: HostModel? {
    targetHosts.first(where: { $0.state.isConnected }) ?? targetHosts.first
  }

  private var orderedBots: [HostBot] {
    HostBot.ordered(from: targetHosts)
  }

  private var activeBots: [HostBot] {
    orderedBots.filter { item in
      let needs = max(item.bot.needsYouCount, item.host.waitingBotWorkCount(for: item.bot.id))
      return needs > 0 || item.bot.activeCount > 0 || item.bot.status == .running || item.bot.status == .needsYou
    }
  }

  private var quietBots: [HostBot] {
    let activeIds = Set(activeBots.map(\.id))
    return orderedBots.filter { !activeIds.contains($0.id) }
  }

  private var installedChannels: [BotChannelsGroupCard.Item] {
    targetHosts.flatMap { host in
      host.botChannels.map { BotChannelsGroupCard.Item(host: host, channel: $0) }
    }
  }

  /// 聚合当前可见主机下所有已升级等待用户审批的 Bot 工作项（经由 Home Host 的 Bot 对话转发审批）。
  private var waitingItems: [WaitingBotWork] {
    var seen: Set<String> = []
    var out: [WaitingBotWork] = []

    for item in orderedBots {
      let bot = item.bot
      let homeHost = item.host
      let requests = homeHost.requests(forBot: bot.id).filter { $0.archivedAt == nil }

      for req in requests where req.status == .waitingUser {
        let targetHost = req.targetHostId.flatMap { app.host($0) } ?? (req.targetHostId == nil ? homeHost : nil)
        let target = BotWorkApprovalTarget.resolve(bot: bot, request: req)
        let key = target.entryId ?? req.sessionId ?? "req/\(req.id)"
        guard seen.insert(key).inserted else { continue }
        let summary = req.sessionId.flatMap { targetHost?.summary($0) }
        let chatSummary = target.chatSessionId.flatMap { homeHost.summary($0) }
        out.append(
          WaitingBotWork(
            id: key,
            botId: bot.id,
            botName: bot.name,
            request: req,
            homeHost: homeHost,
            approvalSessionId: target.chatSessionId,
            approvalEntryId: target.entryId,
            approvalChatId: target.chatId,
            targetHost: targetHost,
            sessionId: req.sessionId,
            summary: summary,
            title: req.title.isEmpty ? (summary?.shownTitle ?? bot.name) : req.title,
            projectName: req.projectName.isEmpty
              ? (summary.map { targetHost?.projectName($0.projectPath) ?? "" } ?? "")
              : req.projectName,
            hostName: req.targetHostName.isEmpty
              ? (targetHost?.displayName ?? homeHost.displayName) : req.targetHostName,
            sourceKind: req.source.kind,
            sourceLabel: req.source.badgeLabel,
            updatedAt: max(req.updatedAt, max(summary?.updatedAt ?? 0, chatSummary?.updatedAt ?? 0))
          )
        )
      }
    }

    return out.sorted { $0.updatedAt > $1.updatedAt }
  }

  private var askSources: [AskSource] {
    waitingItems.compactMap { item in
      guard let approvalSessionId = item.approvalSessionId else { return nil }
      let chatUpdated = item.homeHost.summary(approvalSessionId)?.updatedAt ?? 0
      return AskSource(
        host: item.homeHost,
        sessionId: approvalSessionId,
        changedAt: max(item.updatedAt, chatUpdated)
      )
    }
  }

  private var totalWaiting: Int {
    max(
      waitingItems.count,
      orderedBots.reduce(0) { $0 + max($1.bot.needsYouCount, $1.host.waitingBotWorkCount(for: $1.bot.id)) }
    )
  }

  private var totalRunning: Int {
    orderedBots.reduce(0) { $0 + $1.bot.activeCount }
  }

  private var tabRoot: Bool { root && !inSplitLayout }
  private var regularRoot: Bool { root && inSplitLayout }

  var body: some View {
    List {
      Group {
        if regularRoot {
          HostFilterChips()
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .plainRow()
        }

        if orderedBots.isEmpty {
          emptyOnboardingContent
        } else {
          if root {
            hello
              .padding(.bottom, 6)
              .plainRow()
          }

          if !waitingItems.isEmpty {
            BotNeedsApprovalCard(
              items: waitingItems,
              selectedId: $selectedWaitingId,
              asks: asks,
              onOpenApprovalChat: { item in
                app.open(
                  .botChat(BotChatRoute(hostId: item.homeHost.id, botId: item.botId, chatId: item.approvalChatId)))
              },
              onOpenSession: { targetHost, sessionId in
                app.open(SessionRef(hostId: targetHost.id, sessionId: sessionId), regular: inSplitLayout)
              }
            )
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 4)
            .plainRow()
          }

          if !activeBots.isEmpty {
            let liveHostsCount = Set(activeBots.map(\.host.id)).count
            SectionTitle(text: Text("Active now"), count: activeBots.count) {
              Text("Live across ^[\(liveHostsCount) computer](inflect: true)")
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.faint)
            }
            .plainRow()

            botRows(activeBots)

            if !quietBots.isEmpty {
              SectionTitle("Quiet", count: quietBots.count)
                .plainRow()
              botRows(quietBots)
            }
          } else {
            SectionTitle(text: Text("Your Bots"), count: orderedBots.count) {
              Text("Swipe to pause")
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.faint)
            }
            .plainRow()

            botRows(orderedBots)
          }

          if !targetHosts.isEmpty {
            channelsSection(setupOnly: false)
          }
        }
      }
    }
    .plainList()
    .contentMargins(.bottom, 28, for: .scrollContent)
    .modifier(
      BotsBars(
        tabRoot: tabRoot,
        regularRoot: regularRoot,
        canCreate: primaryConnectedHost != nil,
        onCreate: { openNewBot(example: nil) }
      )
    )
    .refreshable {
      await refreshAll()
    }
    .task(id: asks.key(askSources)) {
      await asks.refresh(askSources)
    }
    .sheet(item: $channelTarget) { target in
      BotChannelConfigSheet(host: target.host, channel: target.channel)
    }
  }

  // MARK: - 列表顶部问候（帧 02 / 03）

  private var hello: some View {
    let waiting = totalWaiting
    let running = totalRunning
    let connectedChannels = installedChannels.count { $0.channel.state == .connected }
    let hostNames = targetHosts.map(\.displayName)
    let hostsPhrase: String = {
      if hostNames.count <= 2 { return hostNames.joined(separator: " & ") }
      return "\(hostNames.prefix(2).joined(separator: ", ")) +\(hostNames.count - 2)"
    }()

    return TabHello(title: Text("^[\(orderedBots.count) Bot](inflect: true)")) {
      if waiting > 0 && running > 0 {
        HStack(spacing: 6) {
          Text("\(waiting) waiting for approval")
            .foregroundStyle(Palette.att)
            .fontWeight(.medium)
          Text(verbatim: "·")
          Text("\(running) working")
        }
      } else if waiting > 0 {
        Text("\(waiting) waiting for approval")
          .foregroundStyle(Palette.att)
          .fontWeight(.medium)
      } else if running > 0 {
        HStack(spacing: 6) {
          Text("\(running) working").foregroundStyle(Palette.success).fontWeight(.medium)
          if !hostsPhrase.isEmpty {
            Text(verbatim: "·")
            Text(verbatim: hostsPhrase)
          }
        }
      } else if connectedChannels > 0 {
        HStack(spacing: 6) {
          Text("^[\(connectedChannels) channel](inflect: true) connected")
            .foregroundStyle(Palette.success)
            .fontWeight(.medium)
          if !hostsPhrase.isEmpty {
            Text(verbatim: "·")
            Text(verbatim: hostsPhrase)
          }
        }
      } else if !hostsPhrase.isEmpty {
        Text(verbatim: hostsPhrase)
      } else {
        Text("Ready across your computers")
      }
    }
    .padding(.top, 6)
  }

  // MARK: - 紧凑平铺 Bot 行（带左滑 Pause / Resume）

  @ViewBuilder private func botRows(_ items: [HostBot]) -> some View {
    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
      BotCompactRow(
        host: item.host,
        bot: item.bot,
        showFolderIcon: true,
        onEdit: {
          app.open(.botSettings(BotSettingsRoute(hostId: item.host.id, botId: item.bot.id, tab: .brain)))
        },
        onEditProjects: {
          app.open(.botSettings(BotSettingsRoute(hostId: item.host.id, botId: item.bot.id, tab: .access)))
        }
      )
      .overlay(alignment: .top) {
        if index > 0 {
          Rectangle()
            .fill(Palette.lineSubtle)
            .frame(height: 0.5)
            .padding(.leading, 76)
            .padding(.trailing, 20)
        }
      }
      .swipeActions(edge: .trailing, allowsFullSwipe: true) {
        if item.host.state.isConnected {
          Button {
            item.host.setBotPaused(item.bot.id, paused: !item.bot.paused)
          } label: {
            Label(item.bot.paused ? "Resume" : "Pause", image: item.bot.paused ? .play : .pause)
          }
          .tint(item.bot.paused ? Palette.online : Palette.warning)
        }
      }
      .plainRow()
    }
  }

  // MARK: - 0 个 Bot 首次引导空态（帧 04）

  @ViewBuilder private var emptyOnboardingContent: some View {
    VStack(spacing: 0) {
      // 三枚真实折纸头像叠放（owl / fox / penguin）
      HStack(spacing: -12) {
        BotAvatarView(
          avatar: .preset(preset: .owl, palette: .indigo),
          size: 46,
          ground: Palette.app
        )
        .opacity(0.92)

        BotAvatarView(
          avatar: .preset(preset: .fox, palette: .fox),
          size: 64,
          ground: Palette.app
        )
        .padding(3)
        .background(Palette.app, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .zIndex(2)

        BotAvatarView(
          avatar: .preset(preset: .penguin, palette: .amber),
          size: 46,
          ground: Palette.app
        )
        .opacity(0.92)
      }
      .padding(.bottom, 16)

      Text("Meet Kettu Bots")
        .font(Typography.scaled(21, .bold, relativeTo: .title3))
        .foregroundStyle(Palette.ink)
        .padding(.bottom, 6)

      Text("Always-on coordinators that manage projects across your computers and reply in your connected channels.")
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .multilineTextAlignment(.center)
        .lineSpacing(2)
        .frame(maxWidth: 310)
    }
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 24)
    .padding(.top, root ? 22 : 28)
    .padding(.bottom, 12)
    .plainRow()

    SectionTitle(text: Text("Start from a template"), count: nil) {
      Text("1-tap setup")
        .font(Typography.scaled(12, relativeTo: .caption))
        .foregroundStyle(Palette.faint)
    }
    .plainRow()

    VStack(spacing: 0) {
      ForEach(Array(BotExampleSpec.all.enumerated()), id: \.element.id) { index, example in
        let title = BotV2Labels.exampleTitle(example.id)
        let desc = BotV2Labels.exampleDescription(example.id)
        Button {
          openNewBot(example: example)
        } label: {
          HStack(spacing: 11) {
            BotAvatarView(avatar: example.avatar, size: 40, fallbackName: title, ground: Palette.card)
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 6) {
                Text(verbatim: title)
                  .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                BotGrantLevelPill(level: example.defaultChatLevel, compact: true)
              }
              Text(verbatim: desc)
                .font(Typography.scaled(12.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .frame(minHeight: 58)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(primaryConnectedHost == nil)
        .overlay(alignment: .top) {
          if index > 0 {
            Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 65)
          }
        }
      }
    }
    .hairlineCard(radius: 18)
    .padding(.horizontal, 16)
    .plainRow()

    Button {
      openNewBot(example: nil)
    } label: {
      Label("Create custom Bot", image: .plus)
    }
    .buttonStyle(.primary(.large, fill: true))
    .disabled(primaryConnectedHost == nil)
    .padding(.horizontal, 16)
    .padding(.top, 16)
    .plainRow()

    if !installedChannels.isEmpty {
      channelsSection(setupOnly: true)
    }
  }

  // MARK: - 紧凑 Channel plugins 分组卡（帧 02 / 04）

  @ViewBuilder private func channelsSection(setupOnly: Bool) -> some View {
    SectionTitle(text: Text("Channel plugins"), count: installedChannels.isEmpty ? nil : installedChannels.count) {
      Text(setupOnly ? "Connect anytime" : "Tap to configure")
        .font(Typography.scaled(12, relativeTo: .caption))
        .foregroundStyle(Palette.faint)
    }
    .plainRow()

    if installedChannels.isEmpty {
      VStack(alignment: .leading, spacing: 5) {
        Text("No channel plugins installed")
          .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        Text(
          "Install Bot channel plugins from the Kettu Marketplace on your computer to connect external messaging or event platforms."
        )
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(14)
      .hairlineCard(radius: 18)
      .padding(.horizontal, 16)
      .plainRow()
    } else {
      BotChannelsGroupCard(
        items: installedChannels,
        showHostName: targetHosts.count > 1,
        setupOnly: setupOnly,
        onSelect: { host, channel in
          channelTarget = ChannelTarget(host: host, channel: channel)
        }
      )
      .padding(.horizontal, 16)
      .plainRow()
    }
  }

  private func openNewBot(example: BotExampleSpec?) {
    guard let host = primaryConnectedHost else { return }
    let prefill: NewBotRoute.Prefill? = example.map { spec in
      NewBotRoute.Prefill(
        name: BotV2Labels.exampleTitle(spec.id),
        handle: spec.defaultHandle,
        description: BotV2Labels.exampleDescription(spec.id),
        avatar: spec.avatar,
        agentId: host.botAgentChoices.first?.id ?? "claude-code",
        model: nil,
        effort: nil,
        grants: [],
        roleMarkdown: BotV2Labels.exampleRoleMarkdown(spec.id),
        limits: spec.limits,
        sourceSessionId: nil,
        sourceEntryId: nil
      )
    }
    app.open(.newBot(NewBotRoute(hostId: host.id, prefill: prefill)))
  }

  private func refreshAll() async {
    await withTaskGroup(of: Void.self) { group in
      for host in targetHosts where host.state.isConnected {
        group.addTask { await host.refreshBots() }
      }
    }
  }
}

// MARK: - Bots 主列表顶部原生待审批卡片（帧 03）

private struct BotNeedsApprovalCard: View {
  let items: [WaitingBotWork]
  @Binding var selectedId: String?
  let asks: PendingAsks
  let onOpenApprovalChat: (WaitingBotWork) -> Void
  let onOpenSession: (HostModel, String) -> Void

  private var currentIndex: Int {
    guard let selectedId, let idx = items.firstIndex(where: { $0.id == selectedId }) else { return 0 }
    return idx
  }

  private var current: WaitingBotWork? {
    items.indices.contains(currentIndex) ? items[currentIndex] : items.first
  }

  var body: some View {
    if let item = current {
      let ask = item.approvalSessionId.flatMap {
        asks.ask(item.homeHost, $0, entryId: item.approvalEntryId)
      }
      let answerer = item.approvalSessionId.map {
        asks.answerer(item.homeHost, $0, entryId: item.approvalEntryId)
      }
      let failure = item.approvalSessionId.flatMap {
        asks.failure(item.homeHost, $0, entryId: item.approvalEntryId)
      }
      let answers = (ask != nil && answerer != nil) ? (ask?.answers(answerer!) ?? []) : []
      let approve = answers.first { $0.role == .main }
      let deny = answers.first { $0.role == .decline }
      let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 7) {
          WaitDot(size: 7, still: false).frame(width: 14, height: 14)
          Text(verbatim: headerLine(item))
            .font(Typography.scaled(12.5, .semibold, relativeTo: .footnote))
            .foregroundStyle(Palette.att)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
          if item.sourceKind.isExternal {
            BotSourceBadge(kind: item.sourceKind, label: item.sourceLabel, compact: true)
          }
          if items.count > 1 {
            DockPager(index: currentIndex, count: items.count) { delta in
              let next = (currentIndex + delta + items.count) % items.count
              selectedId = items[next].id
            }
          }
        }

        VStack(alignment: .leading, spacing: 3) {
          if let ask {
            ask.headline(computer: item.hostName, folder: item.summary?.projectPath, mono: 12.5)
              .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
              .lineLimit(2)
            if !item.title.isEmpty {
              Text(verbatim: item.title)
                .font(Typography.scaled(11.5, relativeTo: .caption2))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
          } else {
            Text(verbatim: item.title)
              .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
              .lineLimit(2)
          }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))

        if let failure {
          Banner(tone: .bad, icon: .alert) {
            Text(verbatim: failure).fixedSize(horizontal: false, vertical: true)
          }
          .transition(.opacity)
        }

        HStack(spacing: 8) {
          if let approve {
            Button(action: approve.action) {
              Label("Approve", image: .check)
            }
            .buttonStyle(.primary(.regular, fill: true))
            .disabled(!item.homeHost.state.isConnected)
          } else if !item.botId.isEmpty {
            Button {
              onOpenApprovalChat(item)
            } label: {
              Label("Review & approve", image: .external)
            }
            .buttonStyle(.primary(.regular, fill: true))
          }

          if let deny {
            Button(action: deny.action) {
              Label("Deny", image: .close)
            }
            .buttonStyle(.secondary(.regular))
            .disabled(!item.homeHost.state.isConnected)
          }

          if let targetHost = item.targetHost, let sessionId = item.sessionId {
            Button {
              onOpenSession(targetHost, sessionId)
            } label: {
              Image(icon: .external)
                .font(Typography.icon(15))
            }
            .buttonStyle(.quiet(.regular))
            .accessibilityLabel(Text("Open session"))
          }
        }
      }
      .padding(14)
      .background(Palette.card, in: shape)
      .shadow(color: .black.opacity(0.05), radius: 12, y: 3)
      .overlay(shape.strokeBorder(Palette.attRing, lineWidth: 1))
      .animation(.easeOut(duration: 0.2), value: failure)
    }
  }

  private func headerLine(_ item: WaitingBotWork) -> String {
    [item.botName, item.hostName, item.projectName]
      .filter { !$0.isEmpty }
      .joined(separator: " · ")
  }
}

/// 顶栏修饰器：iPhone 根标签页挂载 Liquid Glass `TabTopBar`（带 Overview + 新建 `+`），
/// iPad 根视图或单机推入页在导航栏右侧放置 `+` 按钮。
private struct BotsBars: ViewModifier {
  let tabRoot: Bool
  let regularRoot: Bool
  let canCreate: Bool
  let onCreate: () -> Void

  func body(content: Content) -> some View {
    if tabRoot {
      content.tabTopBar(
        search: canCreate ? .action(icon: .plus, label: "New Bot", onCreate) : .hidden,
        overview: true
      )
    } else {
      content
        .navigationTitle(Text("Bots"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          if regularRoot {
            AccountToolbarItem()
          }
          if canCreate {
            ToolbarItem(placement: .topBarTrailing) {
              Button(action: onCreate) {
                Image(icon: .plus)
              }
              .accessibilityLabel(Text("New Bot"))
            }
          }
        }
    }
  }
}
