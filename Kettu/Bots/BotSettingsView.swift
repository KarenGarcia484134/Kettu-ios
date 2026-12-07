import KettuKit
import SwiftUI

/// Bot 4 栏配置中心（与桌面端 Bot v3 1:1 同源：大脑 / 授权 / 入口 / 系统），
/// 顶部采用 iOS 原生分段控制器，四个分区各自拆分为独立非泛型子视图以规避 Release 模式深层 modifier 链栈溢出。
struct BotSettingsView: View {
  let host: HostModel
  let botId: String

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  @State private var tab: BotSettingsRoute.Tab
  @State private var avatarPickerOpen = false
  @State private var addResourceOpen = false
  @State private var addingMemory = false
  @State private var newWebhookOpen = false
  @State private var deleteSheetOpen = false
  @State private var newWebhookSecret: BotWebhookSecretResult?
  @State private var fullAccessConfirm: (grant: BotGrant, apply: () -> Void)?
  @State private var moveHomeTarget: BotHostTarget?
  @State private var movingHome = false
  @State private var exporting = false
  @State private var exportedURL: URL?
  @State private var spaceSummary: BotSpaceList?
  @State private var routines: [Routine] = []
  @State private var failure: String?

  init(host: HostModel, botId: String, initialTab: BotSettingsRoute.Tab = .brain) {
    self.host = host
    self.botId = botId
    _tab = State(initialValue: initialTab)
  }

  private var bot: BotView? { host.bot(botId) }
  private var online: Bool { host.state.isConnected }

  var body: some View {
    Group {
      if let bot {
        VStack(spacing: 0) {
          segmentedTabBar
          Form {
            switch tab {
            case .brain:
              BotBrainSettingsContent(
                host: host,
                bot: bot,
                online: online,
                onPickAvatar: { avatarPickerOpen = true },
                onAddMemory: { addingMemory = true },
                onOpenAllMemories: {
                  app.open(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .memory)))
                },
                onSave: saveChanges,
                onFailure: { failure = $0 }
              )
            case .access:
              BotAccessSettingsContent(
                host: host,
                bot: bot,
                online: online,
                spaceSummary: spaceSummary,
                onAddResource: { addResourceOpen = true },
                onOpenWorkspace: {
                  app.open(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .space)))
                },
                onRequestFullAccess: { grant, apply in
                  fullAccessConfirm = (grant: grant, apply: apply)
                },
                onSave: saveChanges
              )
            case .triggers:
              BotTriggersSettingsContent(
                host: host,
                bot: bot,
                online: online,
                routines: routines,
                onNewWebhook: { newWebhookOpen = true },
                onSave: saveChanges
              )
            case .system:
              BotSystemSettingsContent(
                host: host,
                bot: bot,
                online: online,
                movingHome: movingHome,
                exporting: exporting,
                exportedURL: exportedURL,
                onPickMoveHome: { moveHomeTarget = $0 },
                onExport: { exportBot(bot) },
                onRequestDelete: { deleteSheetOpen = true },
                onSave: saveChanges
              )
            }
          }
          .scrollContentBackground(.hidden)
          .background(Palette.app)
        }
        .background(Palette.app)
        .kettuNavigationTitle(Text(verbatim: bot.name), subtitle: String(localized: "Bot settings"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(host.id)/\(botId)/\(online)") {
          guard online else { return }
          async let targetsTask: Void = host.refreshBotTargets()
          async let sshTask: Void = host.refreshSshServers()
          async let proposalsTask: Void = host.refreshBotMemoryProposals(botId)
          async let spaceTask = try? host.botSpaceList(botId)
          async let routinesTask = try? host.client.routines()
          _ = await (targetsTask, sshTask, proposalsTask)
          if let list = await spaceTask {
            spaceSummary = list
          }
          if let list = await routinesTask {
            routines = list.routines.filter { $0.botId == botId }
          }
        }
        .sheet(isPresented: $avatarPickerOpen) {
          BotAvatarPickerSheet(
            initialAvatar: bot.avatar,
            botName: bot.name,
            host: host,
            botId: bot.id
          ) { picked in
            saveChanges(BotChanges(avatar: picked))
          }
        }
        .sheet(isPresented: $addResourceOpen) {
          BotAddResourceSheet(host: host, existing: bot.effectiveGrants) { added in
            let merged = BotGrant.merging(bot.effectiveGrants, with: added)
            saveChanges(BotChanges(grants: merged))
          }
        }
        .sheet(isPresented: $addingMemory) {
          NavigationStack {
            MemoryEntryPage(host: host, scope: .bot(bot.id), id: nil)
          }
        }
        .sheet(isPresented: $newWebhookOpen) {
          BotNewWebhookSheet(host: host, bot: bot) { secret in
            newWebhookSecret = secret
          }
        }
        .sheet(item: $newWebhookSecret) { result in
          BotWebhookSecretSheet(result: result)
        }
        .sheet(isPresented: $deleteSheetOpen) {
          BotDeleteSheet(host: host, bot: bot) {
            dismiss()
          }
        }
        .alert(
          "Grant Full access?",
          isPresented: Binding(get: { fullAccessConfirm != nil }, set: { if !$0 { fullAccessConfirm = nil } })
        ) {
          Button("Allow Full access", role: .destructive) {
            let fn = fullAccessConfirm?.apply
            fullAccessConfirm = nil
            fn?()
          }
          Button("Cancel", role: .cancel) { fullAccessConfirm = nil }
        } message: {
          Text(
            "Full access lets \(bot.name) edit files and run commands on \(fullAccessConfirm?.grant.displayName ?? "this resource") without routine confirmation prompts."
          )
        }
        .alert(
          "Move \(bot.name) to \(moveHomeTarget?.name ?? "")?",
          isPresented: Binding(get: { moveHomeTarget != nil }, set: { if !$0 { moveHomeTarget = nil } })
        ) {
          Button("Move computer") {
            if let target = moveHomeTarget, let targetId = target.hostId {
              performMoveHome(to: targetId)
            }
            moveHomeTarget = nil
          }
          Button("Cancel", role: .cancel) { moveHomeTarget = nil }
        } message: {
          Text(
            "All chats, memory, workspace files, and configuration will move to \(moveHomeTarget?.name ?? "the other computer"). Make sure no active tasks are running."
          )
        }
        .failureAlert($failure)
      } else {
        ContentUnavailableView("Bot not found", image: .bot)
      }
    }
  }

  /// 顶部原生 4 分段控件（严格采用系统控件，4 栏短标题一屏完整展示）。
  private var segmentedTabBar: some View {
    Picker("Settings section", selection: $tab) {
      ForEach(BotSettingsRoute.Tab.allCases) { item in
        Text(item.title).tag(item)
      }
    }
    .pickerStyle(.segmented)
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .background(Palette.app)
    .overlay(alignment: .bottom) {
      Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
    }
  }

  // MARK: - 操作方法

  private func saveChanges(_ changes: BotChanges) {
    Task {
      do {
        _ = try await host.updateBot(botId, changes: changes)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func exportBot(_ bot: BotView) {
    exporting = true
    Task {
      defer { exporting = false }
      do {
        let res = try await host.exportBot(bot.id)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(res.fileName)
        try res.data.write(to: url, options: .atomic)
        exportedURL = url
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func performMoveHome(to hostId: String) {
    movingHome = true
    Task {
      defer { movingHome = false }
      do {
        try await host.moveBotHome(botId, toHostId: hostId)
        dismiss()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

// MARK: - 1. 角色与大脑 (Brain)：身份头 + 默认对话引擎 + ROLE.md 全屏文档 + Bot 记忆

private struct BotBrainSettingsContent: View {
  let host: HostModel
  let bot: BotView
  let online: Bool
  let onPickAvatar: () -> Void
  let onAddMemory: () -> Void
  let onOpenAllMemories: () -> Void
  let onSave: (BotChanges) -> Void
  let onFailure: (String?) -> Void

  @State private var nameDraft = ""
  @State private var handleDraft = ""
  @State private var descDraft = ""
  @State private var loadedBotId: String?
  @State private var busyProposalId: String?

  private var memory: HostMemory { HostMemory.of(host) }
  private var scope: MemoryScope { .bot(bot.id) }
  private var proposals: [BotMemoryProposal] { host.botMemoryProposals[bot.id] ?? [] }
  private var entries: [MemoryEntry] { memory.entries(scope) ?? [] }

  var body: some View {
    Group {
      identitySection
      defaultEngineSection
      roleSection
      memorySection
    }
    .onAppear { syncIdentityIfNeeded() }
    .onChange(of: bot.id) { _, _ in syncIdentityIfNeeded(force: true) }
    .task {
      await memory.follow()
    }
    .task(id: "\(host.id)/\(bot.id)/\(online)") {
      guard online else { return }
      await memory.want(scope)
    }
  }

  private var identitySection: some View {
    let dirty = nameDraft != bot.name || handleDraft != bot.handle || descDraft != bot.description
    return Section("Identity") {
      HStack(spacing: 14) {
        Button(action: onPickAvatar) {
          BotAvatarView(
            avatar: bot.avatar,
            size: 56,
            status: bot.status,
            isPrivate: bot.isPrivate,
            host: host,
            botId: bot.id,
            fallbackName: bot.name,
            ground: Palette.card
          )
          .overlay(alignment: .bottomTrailing) {
            Image(icon: .edit)
              .font(Typography.icon(10, .bold))
              .foregroundStyle(.white)
              .padding(4)
              .background(Palette.ink, in: Circle())
              .offset(x: 3, y: 3)
          }
        }
        .buttonStyle(.plain)
        .disabled(!online)

        VStack(alignment: .leading, spacing: 6) {
          TextField("Bot name", text: $nameDraft)
            .font(Typography.scaled(16, .semibold, relativeTo: .headline))
          HStack(spacing: 2) {
            Text(verbatim: "@").foregroundStyle(Palette.ink3)
            TextField("handle", text: $handleDraft)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .font(Typography.mono(13.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
          }
        }
      }
      .padding(.vertical, 2)

      TextField("One-line summary", text: $descDraft, axis: .vertical)
        .lineLimit(1...3)

      if dirty {
        Button("Save identity") {
          onSave(
            BotChanges(
              name: nameDraft.trimmingCharacters(in: .whitespacesAndNewlines),
              handle: handleDraft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              description: descDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        .disabled(!online || nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
  }

  /// 默认对话引擎：前置至首屏，支持 Agent / Model / Effort，彻底移除残留 chatLevel。
  private var defaultEngineSection: some View {
    let agents = host.botAgentChoices
    let agentEntry = host.agentOptions.first(where: { $0.agentId == bot.agentId })
    let modelOpt = agentEntry?.config.first(where: { $0.category == .model && !$0.isBoolean })
    let selectedModel = (bot.model?.isEmpty == false ? bot.model : nil) ?? modelOpt?.stringValue
    let effortOpt = agentEntry?.effortOption(for: selectedModel)

    return Section {
      Picker(
        "Agent",
        selection: Binding(
          get: { bot.agentId },
          set: { onSave(BotChanges(agentId: $0, clearModel: true, clearEffort: true)) }
        )
      ) {
        ForEach(agents) { ag in
          Text(verbatim: ag.name).tag(ag.id)
        }
        if !agents.contains(where: { $0.id == bot.agentId }) {
          Text(verbatim: host.agentName(bot.agentId)).tag(bot.agentId)
        }
      }
      .disabled(!online)

      if let choices = modelOpt?.choices, !choices.isEmpty {
        Picker(
          "Model",
          selection: Binding(
            get: { bot.model ?? "" },
            set: { val in
              if val.isEmpty {
                onSave(BotChanges(clearModel: true, clearEffort: true))
              } else {
                onSave(BotChanges(model: val, clearEffort: true))
              }
            }
          )
        ) {
          Text("Agent default").tag("")
          ForEach(choices, id: \.value) { opt in
            Text(verbatim: opt.name).tag(opt.value)
          }
        }
        .disabled(!online)
      }

      if let effortOpt, !effortOpt.effortStops.isEmpty {
        Picker(
          "Reasoning effort",
          selection: Binding(
            get: { bot.effort ?? "" },
            set: { val in
              if val.isEmpty {
                onSave(BotChanges(clearEffort: true))
              } else {
                onSave(BotChanges(effort: val))
              }
            }
          )
        ) {
          Text("Model default").tag("")
          ForEach(effortOpt.effortStops) { stop in
            Text(verbatim: stop.name).tag(stop.value)
          }
        }
        .disabled(!online)
      }
    } header: {
      Text("Default engine")
    } footer: {
      Text("Direct chats follow the composer’s native permission mode; dispatched project work stays within Access.")
    }
  }

  /// ROLE.md 摘要行：点击推入全屏纯净文档阅读与编辑页。
  private var roleSection: some View {
    let trimmedRole = bot.roleMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
    let lines = trimmedRole.isEmpty ? 0 : trimmedRole.components(separatedBy: .newlines).count
    let hasDelivery = trimmedRole.range(of: #"(?im)^#{1,3}\s+.*(交付|deliver)"#, options: .regularExpression) != nil
    let headline = firstRoleLine(from: trimmedRole)

    return Section {
      NavigationLink {
        BotRoleEditorPage(host: host, bot: bot, onSave: onSave)
      } label: {
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            Text(verbatim: headline ?? String(localized: "No role written yet"))
              .font(Typography.scaled(15, .medium, relativeTo: .body))
              .foregroundStyle(headline == nil ? Palette.ink3 : Palette.ink)
              .lineLimit(1)
            if hasDelivery {
              Text("Delivery rules")
                .font(Typography.scaled(10.5, .semibold, relativeTo: .caption2))
                .foregroundStyle(Palette.primaryInk)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(Palette.primaryBg, in: Capsule())
                .fixedSize()
            }
          }
          Text(
            lines > 0
              ? String(localized: "^[\(lines) line](inflect: true) · Tap to read or edit")
              : String(localized: "Describe responsibilities and code delivery rules")
          )
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
        .padding(.vertical, 2)
      }
    } header: {
      HStack {
        Text("ROLE.md")
        Spacer()
        if let changedAt = bot.roleChangedAt {
          Text("Updated \(BotV2Labels.relativeTime(changedAt))")
            .font(.caption2)
            .textCase(nil)
            .foregroundStyle(Palette.ink3)
        }
      }
    } footer: {
      Text("Include a Delivery section if you want \(bot.name) to push, open PRs, or merge automatically.")
    }
  }

  /// Bot 记忆中心：内置待审提案审批 + 记忆条目直达文档阅读/编辑。
  private var memorySection: some View {
    let previewLimit = 5
    let shownEntries = Array(entries.prefix(previewLimit))
    let totalCount = max(bot.memoryCount, entries.count)

    return Section {
      ForEach(proposals) { proposal in
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 6) {
            Circle().fill(Palette.attDot).frame(width: 6.5, height: 6.5)
            Text(verbatim: proposal.title)
              .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(2)
          }
          if !proposal.description.isEmpty {
            Text(verbatim: proposal.description)
              .font(Typography.scaled(12.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
              .lineLimit(2)
          }
          HStack(spacing: 8) {
            Button("Remember") {
              answerProposal(proposal, remember: true)
            }
            .buttonStyle(.primary(.small, fill: true))
            .disabled(!online || busyProposalId == proposal.id)

            Button("Skip") {
              answerProposal(proposal, remember: false)
            }
            .buttonStyle(.quiet(.small, fill: true))
            .disabled(!online || busyProposalId == proposal.id)
          }
          .padding(.top, 2)
        }
        .padding(.vertical, 3)
      }

      if shownEntries.isEmpty && proposals.isEmpty {
        Text("No shared memories yet. Tap + Add to write one for \(bot.name).")
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
      } else {
        ForEach(shownEntries) { entry in
          NavigationLink {
            MemoryEntryPage(host: host, scope: scope, id: entry.id)
          } label: {
            VStack(alignment: .leading, spacing: 3) {
              Text(verbatim: entry.title)
                .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              if !entry.description.isEmpty {
                Text(verbatim: entry.description)
                  .font(Typography.scaled(12.5, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink2)
                  .lineLimit(1)
              }
              HStack(spacing: 5) {
                MemoryWriterMark(agentId: entry.source.agentId, size: 11)
                Text(verbatim: MemoryText.writer(entry, on: host))
                Text(verbatim: "·")
                Text(verbatim: BotV2Labels.relativeTime(entry.updatedAt))
              }
              .font(Typography.scaled(11.5, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
            }
            .padding(.vertical, 2)
          }
        }

        if entries.count > previewLimit {
          Button(action: onOpenAllMemories) {
            HStack {
              Text("View all \(totalCount) memories")
                .foregroundStyle(Palette.primaryInk)
              Spacer()
              Image(icon: .chevronRight)
                .font(Typography.icon(12))
                .foregroundStyle(.tertiary)
            }
          }
        }
      }

      NavigationLink {
        HostMemoryPage(host: host)
      } label: {
        Label("Manage all in Settings › Memory", image: .layers)
      }
    } header: {
      HStack {
        Text("Bot memory (\(totalCount))")
        Spacer()
        Button(action: onAddMemory) {
          Label("Add", image: .plus)
            .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
            .textCase(nil)
            .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
        .disabled(!online)
      }
    } footer: {
      Text("Priority: Project › \(bot.name) › Global. Shared across every chat with \(bot.name).")
    }
  }

  private func syncIdentityIfNeeded(force: Bool = false) {
    guard force || loadedBotId != bot.id else { return }
    nameDraft = bot.name
    handleDraft = bot.handle
    descDraft = bot.description
    loadedBotId = bot.id
  }

  private func answerProposal(_ proposal: BotMemoryProposal, remember: Bool) {
    busyProposalId = proposal.id
    Task {
      defer { busyProposalId = nil }
      do {
        try await host.answerBotMemoryProposal(botId: bot.id, proposal: proposal, remember: remember)
        if remember { await memory.readLayer(scope) }
      } catch {
        onFailure(host.words(for: error))
      }
    }
  }

  private func firstRoleLine(from markdown: String) -> String? {
    for raw in markdown.components(separatedBy: .newlines) {
      let cleaned =
        raw
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"^[-*+]\s+"#, with: "", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !cleaned.isEmpty { return cleaned }
    }
    return nil
  }
}

/// 全屏纯净 ROLE.md 文档阅读与编辑页（默认富文本阅读，点击 Edit 切换纯净文档编辑并即时保存）。
private struct BotRoleEditorPage: View {
  let host: HostModel
  let bot: BotView
  let onSave: (BotChanges) -> Void

  @State private var editing: Bool
  @State private var draft: String

  private var online: Bool { host.state.isConnected }

  init(host: HostModel, bot: BotView, onSave: @escaping (BotChanges) -> Void) {
    self.host = host
    self.bot = bot
    self.onSave = onSave
    let empty = bot.roleMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    _editing = State(initialValue: empty)
    _draft = State(initialValue: bot.roleMarkdown)
  }

  var body: some View {
    Group {
      if editing {
        TextEditor(text: $draft)
          .font(Typography.scaled(15, relativeTo: .body))
          .scrollContentBackground(.hidden)
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          .background(Palette.app)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            let trimmed = bot.roleMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
              ContentUnavailableView(
                "No role yet",
                image: .doc,
                description: Text("Write what \(bot.name) handles and how it delivers code changes.")
              )
              .padding(.top, 48)
            } else {
              MarkdownText(markdown: trimmed)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.vertical, 16)
        }
        .background(Palette.app)
      }
    }
    .kettuNavigationTitle(Text("ROLE.md"), subtitle: bot.name)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if editing {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            draft = bot.roleMarkdown
            editing = false
          }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            if draft != bot.roleMarkdown {
              onSave(BotChanges(roleMarkdown: draft))
            }
            editing = false
          }
          .disabled(!online)
        }
      } else {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Edit") {
            draft = bot.roleMarkdown
            editing = true
          }
          .disabled(!online)
        }
      }
    }
  }
}

// MARK: - 2. 授权与边界 (Access)：两层权限说明 + 项目/电脑 + SSH + 工作区直达

private struct BotAccessSettingsContent: View {
  let host: HostModel
  let bot: BotView
  let online: Bool
  let spaceSummary: BotSpaceList?
  let onAddResource: () -> Void
  let onOpenWorkspace: () -> Void
  let onRequestFullAccess: (BotGrant, @escaping () -> Void) -> Void
  let onSave: (BotChanges) -> Void

  var body: some View {
    let grants = bot.effectiveGrants
    let hostGrants = grants.filter {
      if case .ssh = $0 { return false }
      return true
    }
    let sshGrants = grants.filter {
      if case .ssh = $0 { return true }
      return false
    }

    return Group {
      // 两层权限边界轻说明条
      Section {
        HStack(alignment: .top, spacing: 11) {
          Image(icon: .shieldCheck)
            .font(Typography.icon(17, .medium))
            .foregroundStyle(Palette.primaryInk)
            .padding(.top, 1)
          VStack(alignment: .leading, spacing: 3) {
            Text("Two-layer permission boundary")
              .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
            Text(
              "Direct chats follow the composer’s native permission mode. Work sessions dispatched to projects are always bounded by the grants below and any outside entry cap."
            )
            .font(Typography.scaled(12.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
          }
        }
        .padding(.vertical, 3)

        Button(action: onAddResource) {
          Label("Add project, folder, computer, or SSH…", image: .plusCircle)
            .foregroundStyle(Palette.primaryInk)
        }
        .disabled(!online)
      }

      Section("Projects, folders & computers (\(hostGrants.count))") {
        if hostGrants.isEmpty {
          Text("No projects or computers granted yet. \(bot.name) will ask you in chat before touching anything.")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        } else {
          ForEach(hostGrants) { grant in
            grantRow(grant)
          }
        }
      }

      Section("Managed SSH servers (\(sshGrants.count))") {
        if sshGrants.isEmpty {
          Text("No SSH servers granted.")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        } else {
          ForEach(sshGrants) { grant in
            grantRow(grant)
          }
        }
      }

      Section {
        Button(action: onOpenWorkspace) {
          HStack(spacing: 11) {
            Image(icon: .folderOpen)
              .font(Typography.icon(17))
              .foregroundStyle(Palette.folder)
            VStack(alignment: .leading, spacing: 2) {
              Text("\(bot.name)’s workspace")
                .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              if let spaceSummary {
                Text("\(spaceSummary.totalFileCount) items · \(BotV2Labels.byteSizeText(spaceSummary.totalBytes))")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .monospacedDigit()
              } else {
                Text("Notes, files you send, and temporary files")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
              }
            }
            Spacer()
            Image(icon: .chevronRight)
              .font(Typography.icon(12))
              .foregroundStyle(.tertiary)
          }
          .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
      } header: {
        Text("Workspace")
      } footer: {
        Text("Chats run inside this folder without extra project grants.")
      }
    }
  }

  private func grantRow(_ grant: BotGrant) -> some View {
    HStack(spacing: 10) {
      Image(icon: grantIcon(grant))
        .font(Typography.icon(16))
        .foregroundStyle(Palette.iconInk)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: grant.displayName)
          .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: grantSubtitle(grant))
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      Spacer(minLength: 6)

      switch grant {
      case .ssh(_, _, let lvl):
        Menu {
          ForEach(BotSshGrantLevel.allCases, id: \.self) { option in
            Button {
              updateGrant(grant.withSshLevel(option))
            } label: {
              if option == lvl {
                Label(BotV2Labels.sshLevelTitle(option), image: .check)
              } else {
                Text(verbatim: BotV2Labels.sshLevelTitle(option))
              }
            }
          }
          Divider()
          Button("Remove", role: .destructive) { removeGrant(grant) }
        } label: {
          BotSshLevelPill(level: lvl)
        }
        .disabled(!online)

      case .project(_, _, _, _, let lvl), .folder(_, _, _, _, let lvl), .computer(_, _, let lvl):
        Menu {
          ForEach(BotGrantLevel.allCases, id: \.self) { option in
            Button {
              if option == .full && lvl != .full {
                onRequestFullAccess(grant) { updateGrant(grant.withLevel(.full)) }
              } else {
                updateGrant(grant.withLevel(option))
              }
            } label: {
              if option == lvl {
                Label(BotV2Labels.grantLevelTitle(option), image: .check)
              } else {
                Text(verbatim: BotV2Labels.grantLevelTitle(option))
              }
            }
          }
          Divider()
          Button("Remove", role: .destructive) { removeGrant(grant) }
        } label: {
          BotGrantLevelPill(level: lvl, compact: true)
        }
        .disabled(!online)
      }
    }
    .swipeActions(edge: .trailing) {
      Button("Remove", role: .destructive) {
        removeGrant(grant)
      }
      .disabled(!online)
    }
  }

  private func grantIcon(_ grant: BotGrant) -> ImageResource {
    switch grant {
    case .project: .folder
    case .folder: .folderOpen
    case .computer: .computer
    case .ssh: .server
    }
  }

  private func grantSubtitle(_ grant: BotGrant) -> String {
    switch grant {
    case .project(let hId, let hName, let path, _, _):
      "\(hName ?? (hId == nil ? host.displayName : hId ?? "")) · \(path)"
    case .folder(let hId, let hName, let path, _, _):
      "Folder · \(hName ?? (hId == nil ? host.displayName : hId ?? "")) · \(path)"
    case .computer:
      String(localized: "Whole computer · all projects")
    case .ssh(let serverId, _, _):
      host.sshServers.first { $0.id == serverId }?.endpoint ?? serverId
    }
  }

  private func updateGrant(_ next: BotGrant) {
    let merged = BotGrant.merging(bot.effectiveGrants, with: [next])
    onSave(BotChanges(grants: merged))
  }

  private func removeGrant(_ target: BotGrant) {
    let remaining = bot.effectiveGrants.filter { $0.id != target.id }
    onSave(BotChanges(grants: remaining))
  }
}

// MARK: - 3. 入口与触发 (Triggers)：直达入口 + 外部渠道 + Webhooks + Routines + 同页联动的私密与协作

private struct BotTriggersSettingsContent: View {
  let host: HostModel
  let bot: BotView
  let online: Bool
  let routines: [Routine]
  let onNewWebhook: () -> Void
  let onSave: (BotChanges) -> Void

  var body: some View {
    let locale = WorkflowLocale.code
    let webhooks = bot.webhooks ?? []
    let collab = bot.collab ?? .standard
    let isPrivate = collab.isPrivate
    let otherBots = host.bots.filter { $0.id != bot.id }

    return Group {
      // 私密模式激活时顶部实时提示，与下方开关同页闭环
      if isPrivate {
        Section {
          HStack(alignment: .top, spacing: 10) {
            Image(icon: .lock)
              .font(Typography.icon(16, .medium))
              .foregroundStyle(Palette.warning)
              .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
              Text("Private mode is on")
                .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
              Text(
                "Outside group channels, webhooks, and handoffs from other Bots are paused. Only your own chats and exceptions below remain active."
              )
              .font(Typography.scaled(12.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
            }
          }
          .padding(.vertical, 2)
        }
      }

      // 1. 你的直达入口
      Section("You") {
        HStack(spacing: 10) {
          Image(icon: .chat)
            .font(Typography.icon(16))
            .foregroundStyle(Palette.iconInk)
          VStack(alignment: .leading, spacing: 2) {
            Text("Bot page & mobile")
              .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text("Default chat and any extra chats you open")
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          Spacer()
          Text("Always on")
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
        .padding(.vertical, 2)
      }

      // 2. 外部渠道（私密模式下实时灰显提示）
      Section {
        if host.botChannels.isEmpty {
          Text(
            "No chat channel plugins installed on \(host.displayName). Install Telegram, Feishu, or GitHub plugins from Marketplace."
          )
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
        } else {
          ForEach(host.botChannels) { channel in
            let isOneToOne = channel.effectiveMode == .connections
            let conn = channel.connection(for: bot.id)
            let enabled = bot.binding(for: channel.channelKey)?.enabled == true
            NavigationLink {
              BotChannelEntryPage(host: host, botId: bot.id, channelKey: channel.channelKey)
            } label: {
              HStack(spacing: 10) {
                BotPluginIconTile(channel: channel, size: 34, cornerRadius: 9)
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: channel.shownTitle(locale: locale))
                    .font(Typography.scaled(15, .medium, relativeTo: .body))
                  if isOneToOne {
                    Text(
                      verbatim: conn?.identity?.label
                        ?? (conn?.set.isEmpty == false
                          ? String(localized: "Configured") : String(localized: "Not connected"))
                    )
                    .font(Typography.scaled(12, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3)
                  } else {
                    Text(enabled ? String(localized: "Shared app · Active") : String(localized: "Shared app · Off"))
                      .font(Typography.scaled(12, relativeTo: .caption))
                      .foregroundStyle(Palette.ink3)
                  }
                }
                Spacer()
                if enabled && !isPrivate {
                  Circle().fill(Palette.online).frame(width: 7, height: 7)
                }
              }
            }
            .opacity(isPrivate ? 0.52 : 1)
          }
        }
      } header: {
        HStack {
          Text("Chat channels")
          if isPrivate {
            Spacer()
            Text("Paused by Private")
              .font(.caption2)
              .textCase(nil)
              .foregroundStyle(Palette.warning)
          }
        }
      }

      // 3. Webhooks（私密模式下同页实时灰显禁用）
      Section {
        ForEach(webhooks) { hook in
          NavigationLink {
            BotWebhookDetailPage(host: host, botId: bot.id, webhookId: hook.id)
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: hook.name)
                  .font(Typography.scaled(15, .medium, relativeTo: .body))
                Text(verbatim: hook.project?.name ?? String(localized: "Bot workspace"))
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
              }
              Spacer()
              BotGrantLevelPill(level: hook.maxLevel, compact: true)
              if !hook.enabled {
                BotMiniTag("Off")
              }
            }
          }
          .opacity(isPrivate ? 0.52 : 1)
        }

        Button(action: onNewWebhook) {
          Label("New webhook…", image: .plusCircle)
            .foregroundStyle(Palette.primaryInk)
        }
        .disabled(!online || isPrivate)
      } header: {
        HStack {
          Text("Webhooks (\(webhooks.count))")
          if isPrivate {
            Spacer()
            Text("Paused by Private")
              .font(.caption2)
              .textCase(nil)
              .foregroundStyle(Palette.warning)
          }
        }
      } footer: {
        if isPrivate {
          Text("Turn off Private Bot below to accept webhooks again.")
        } else if bot.webhookBaseUrl == nil {
          Text("Sign in to a Kettu account on \(host.displayName) to receive external webhook calls.")
        }
      }

      // 4. 定时任务 Routines
      Section("Routines (\(routines.count))") {
        ForEach(routines) { routine in
          HStack(spacing: 10) {
            Image(icon: .routines)
              .font(Typography.icon(16))
              .foregroundStyle(Palette.iconInk)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: routine.name)
                .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Text(verbatim: RoutineFormat.words(routine.trigger.schedule, short: true))
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
            Spacer()
            if !routine.enabled {
              BotMiniTag("Paused")
            }
          }
        }

        NavigationLink(value: AppRoute.routines(hostId: host.id)) {
          Label("Manage Routines", image: .routines)
            .foregroundStyle(Palette.primaryInk)
        }
      }

      // 5. 私密模式与 Bot 间协作（并入同页，拨动私密开关立即在上方实时联动）
      Section {
        Toggle(
          "Private Bot",
          isOn: Binding(
            get: { collab.isPrivate },
            set: { val in
              var next = collab
              next.isPrivate = val
              onSave(BotChanges(collab: next))
            }
          )
        )
        .disabled(!online)

        if !collab.isPrivate {
          Toggle(
            "Accept handoffs from other Bots",
            isOn: Binding(
              get: { collab.acceptHandoffs },
              set: { val in
                var next = collab
                next.acceptHandoffs = val
                onSave(BotChanges(collab: next))
              }
            )
          )
          .disabled(!online)
        }
      } header: {
        Text("Privacy & Bot collaboration")
      } footer: {
        Text("Private Bots stay hidden from other Bots and only accept private owner chats (no groups or webhooks).")
      }

      if collab.isPrivate && !otherBots.isEmpty {
        Section {
          ForEach(otherBots) { peer in
            let allowed = collab.exceptions.contains(peer.id)
            Button {
              var next = collab
              if allowed {
                next.exceptions.removeAll { $0 == peer.id }
              } else {
                next.exceptions.append(peer.id)
              }
              onSave(BotChanges(collab: next))
            } label: {
              HStack(spacing: 10) {
                BotAvatarView(avatar: peer.avatar, size: 28, host: host, botId: peer.id, fallbackName: peer.name)
                Text(verbatim: peer.name).foregroundStyle(Palette.ink)
                Spacer()
                if allowed {
                  Image(icon: .check).foregroundStyle(Palette.primaryInk)
                }
              }
            }
            .disabled(!online)
          }
        } header: {
          Text("Handoff exceptions")
        } footer: {
          Text("Bots selected here may still hand work to \(bot.name) when you ask them directly.")
        }
      }

      if let handoffs = bot.handoffs, !handoffs.isEmpty {
        Section("Recent handoffs") {
          ForEach(handoffs) { h in
            VStack(alignment: .leading, spacing: 3) {
              HStack {
                Text(verbatim: h.title.isEmpty ? String(localized: "Handed-off task") : h.title)
                  .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                Spacer()
                BotMiniTag(verbatim: h.status.rawValue.capitalized)
              }
              Text(verbatim: BotV2Labels.relativeTime(h.createdAt))
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
            }
          }
        }
      }
    }
  }
}

// MARK: - 4. 运行与系统 (System)：主电脑搬迁 + 限额 + 通知 + 暂停/导出/删除

private struct BotSystemSettingsContent: View {
  let host: HostModel
  let bot: BotView
  let online: Bool
  let movingHome: Bool
  let exporting: Bool
  let exportedURL: URL?
  let onPickMoveHome: (BotHostTarget) -> Void
  let onExport: () -> Void
  let onRequestDelete: () -> Void
  let onSave: (BotChanges) -> Void

  var body: some View {
    let notify = bot.notify ?? .standard
    let otherOnlineTargets = host.botTargets.filter { !$0.isSelf && $0.online && $0.hostId != nil }

    return Group {
      Section("Home computer") {
        LabeledContent("Lives on", value: host.displayName)
        if !otherOnlineTargets.isEmpty {
          Menu {
            ForEach(otherOnlineTargets) { target in
              Button(target.name) {
                onPickMoveHome(target)
              }
            }
          } label: {
            HStack {
              if movingHome { DotMatrix(phase: .chase, size: 14, tint: Palette.primaryInk) } else { Image(icon: .swap) }
              Text("Move to another computer…")
            }
          }
          .disabled(!online || movingHome || bot.activeCount > 0)
        }
      }

      BotLimitsSettingsSection(
        limits: bot.limits,
        online: online,
        onSave: onSave
      )

      Section("Notifications") {
        Toggle(
          "Waiting for approval",
          isOn: Binding(
            get: { notify.waiting },
            set: {
              var n = notify; n.waiting = $0; onSave(BotChanges(notify: n))
            }
          )
        )
        Toggle(
          "Task finished",
          isOn: Binding(
            get: { notify.done },
            set: {
              var n = notify; n.done = $0; onSave(BotChanges(notify: n))
            }
          )
        )
        Toggle(
          "Task failed",
          isOn: Binding(
            get: { notify.failed },
            set: {
              var n = notify; n.failed = $0; onSave(BotChanges(notify: n))
            }
          )
        )
      }
      .disabled(!online)

      Section("Lifecycle") {
        Button {
          host.setBotPaused(bot.id, paused: !bot.paused)
        } label: {
          Label(bot.paused ? "Resume \(bot.name)" : "Pause \(bot.name)", image: bot.paused ? .play : .pause)
        }
        .disabled(!online)

        if let exportedURL {
          ShareLink(item: exportedURL) {
            Label("Share .zip archive", image: .share)
          }
        } else {
          Button(action: onExport) {
            HStack {
              if exporting {
                DotMatrix(phase: .chase, size: 14, tint: Palette.primaryInk)
              } else {
                Image(icon: .download)
              }
              Text(exporting ? "Exporting .zip…" : "Export Bot (.zip)")
            }
          }
          .disabled(!online || exporting)
        }

        Button("Delete \(bot.name)…", role: .destructive, action: onRequestDelete)
          .disabled(!online)
      }
    }
  }
}

/// 系统 Tab 下的可选防跑飞限额区块（独立子视图以避免重型表单中的泛型修饰器链过深）。
private struct BotLimitsSettingsSection: View {
  /// 预设可选档位（与桌面端保持一致）。
  private static let concurrentChoices = [1, 2, 3, 4, 5, 6, 8, 10]
  private static let dailyChoices = [10, 20, 50, 100, 200, 500]
  private static let unattendedRoundChoices = [5, 10, 20, 50]

  let limits: BotLimits
  let online: Bool
  let onSave: (BotChanges) -> Void

  var body: some View {
    Section {
      Picker(
        "At the same time",
        selection: Binding<Int?>(
          get: { limits.maxConcurrent },
          set: { value in
            var next = limits
            next.maxConcurrent = value
            onSave(BotChanges(limits: next))
          }
        )
      ) {
        Text("Unlimited").tag(Int?.none)
        ForEach(Self.choices(Self.concurrentChoices, current: limits.maxConcurrent), id: \.self) { count in
          Text("^[\(count) session](inflect: true)").tag(Optional(count))
        }
      }

      Picker(
        "A day at most",
        selection: Binding<Int?>(
          get: { limits.maxDaily },
          set: { value in
            var next = limits
            next.maxDaily = value
            onSave(BotChanges(limits: next))
          }
        )
      ) {
        Text("Unlimited").tag(Int?.none)
        ForEach(Self.choices(Self.dailyChoices, current: limits.maxDaily), id: \.self) { count in
          Text("^[\(count) session](inflect: true)").tag(Optional(count))
        }
      }

      Picker(
        "Time limit for triggered sessions",
        selection: Binding<Int?>(
          get: { limits.timeLimitMinutes },
          set: { value in
            var next = limits
            next.timeLimitMinutes = value
            onSave(BotChanges(limits: next))
          }
        )
      ) {
        Text("Unlimited").tag(Int?.none)
        ForEach(Self.choices(Routine.timeLimits, current: limits.timeLimitMinutes), id: \.self) { minutes in
          Text(verbatim: RoutineFormat.minutes(minutes)).tag(Optional(minutes))
        }
      }

      Picker(
        "Unattended back-and-forth",
        selection: Binding<Int?>(
          get: { limits.maxUnattendedRounds },
          set: { value in
            var next = limits
            next.maxUnattendedRounds = value
            onSave(BotChanges(limits: next))
          }
        )
      ) {
        Text("Unlimited").tag(Int?.none)
        ForEach(Self.choices(Self.unattendedRoundChoices, current: limits.maxUnattendedRounds), id: \.self) { count in
          Text("^[\(count) round](inflect: true)").tag(Optional(count))
        }
      }
    } header: {
      Text("Optional limits")
    } footer: {
      Text(
        "All limits are off by default. Daily limits only cap unattended triggers (channels, Routines, and webhooks); your direct chats are never blocked."
      )
    }
    .disabled(!online)
  }

  /// 若当前已设值不在预设档位中，将其有序并入，防止已有自定义值无法选中显示。
  private static func choices(_ preset: [Int], current: Int?) -> [Int] {
    guard let current, !preset.contains(current) else { return preset }
    return (preset + [current]).sorted()
  }
}

// MARK: - 双分段添加资源 Sheet（Projects & Computers / SSH Servers）

struct BotAddResourceSheet: View {
  enum Kind: String, CaseIterable {
    case computers
    case ssh
  }

  let host: HostModel
  let existing: [BotGrant]
  let onAdd: ([BotGrant]) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var kind: Kind = .computers
  @State private var level: BotGrantLevel = .commands
  @State private var sshLevel: BotSshGrantLevel = .read
  @State private var selectedGrants: [BotGrant] = []
  @State private var folderHostId: String? = nil
  @State private var folderPath = ""
  @State private var checkingFolder = false
  @State private var folderError: String?

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        Picker("Resource type", selection: $kind) {
          Text("Projects & Computers").tag(Kind.computers)
          Text("SSH Servers").tag(Kind.ssh)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)

        List {
          if kind == .computers {
            Section("Grant level for added items") {
              Picker("Level", selection: $level) {
                ForEach(BotGrantLevel.allCases, id: \.self) { lvl in
                  Text(verbatim: BotV2Labels.grantLevelTitle(lvl)).tag(lvl)
                }
              }
            }

            ForEach(host.botTargets) { target in
              Section(target.isSelf ? "\(target.name) (Home)" : target.name) {
                let compGrant = BotGrant.computer(hostId: target.hostId, hostName: target.name, level: level)
                selectRow(title: String(localized: "Whole computer (all projects)"), icon: .computer, grant: compGrant)

                ForEach(target.projects) { proj in
                  let pGrant = BotGrant.project(
                    hostId: target.hostId, hostName: target.name, path: proj.path, name: proj.name, level: level)
                  selectRow(title: proj.name, subtitle: proj.path, icon: .folder, grant: pGrant)
                }
              }
            }

            Section {
              if host.botTargets.count > 1 {
                Picker("Computer", selection: $folderHostId) {
                  ForEach(host.botTargets) { t in
                    Text(verbatim: t.name).tag(t.hostId)
                  }
                }
              }
              TextField("/absolute/path/to/folder", text: $folderPath)
                .font(Typography.mono(13.5, relativeTo: .footnote))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
              if let folderError {
                Text(verbatim: folderError)
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.danger)
              }
              Button {
                addCheckedFolder()
              } label: {
                HStack {
                  if checkingFolder {
                    DotMatrix(phase: .chase, size: 13, tint: Palette.primaryInk)
                  } else {
                    Image(icon: .folderAdd)
                  }
                  Text("Verify & add folder")
                }
              }
              .disabled(checkingFolder || folderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
              Text("Extra folder (outside sidebar projects)")
            }
          } else {
            Section("SSH access level") {
              Picker("SSH level", selection: $sshLevel) {
                Text("Read-only").tag(BotSshGrantLevel.read)
                Text("Run commands").tag(BotSshGrantLevel.exec)
              }
              .pickerStyle(.segmented)
            }

            Section("Managed SSH servers") {
              if host.sshServers.isEmpty {
                Text("No Kettu-managed SSH servers configured on \(host.displayName).")
                  .font(Typography.scaled(13, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink3)
              } else {
                ForEach(host.sshServers) { srv in
                  let grant = BotGrant.ssh(
                    serverId: srv.id,
                    name: srv.alias.isEmpty ? srv.endpoint : srv.alias,
                    level: sshLevel)
                  selectRow(
                    title: srv.alias.isEmpty ? srv.host : srv.alias,
                    subtitle: srv.endpoint + (srv.tier == .production ? " · Production" : ""),
                    icon: .server,
                    grant: grant
                  )
                }
              }
            }
          }
        }
        .listStyle(.insetGrouped)
      }
      .navigationTitle("Add resources")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Add (\(selectedGrants.count))") {
            onAdd(selectedGrants)
            dismiss()
          }
          .disabled(selectedGrants.isEmpty)
        }
      }
      .task {
        async let t: Void = host.refreshBotTargets()
        async let s: Void = host.refreshSshServers()
        _ = await (t, s)
      }
    }
    .presentationDetents([.large])
  }

  private func selectRow(title: String, subtitle: String? = nil, icon: ImageResource, grant: BotGrant) -> some View {
    let picked = selectedGrants.contains { $0.id == grant.id }
    let already = existing.contains { $0.id == grant.id }
    return Button {
      if picked {
        selectedGrants.removeAll { $0.id == grant.id }
      } else {
        selectedGrants.append(grant)
      }
    } label: {
      HStack(spacing: 10) {
        Image(icon: icon).font(Typography.icon(16)).foregroundStyle(Palette.iconInk)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: title).foregroundStyle(Palette.ink).lineLimit(1)
          if let subtitle {
            Text(verbatim: subtitle)
              .font(Typography.scaled(11.5, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
        Spacer()
        if picked {
          Image(icon: .checkCircle).foregroundStyle(Palette.primaryInk)
        } else if already {
          BotMiniTag("Granted")
        }
      }
    }
    .buttonStyle(.plain)
  }

  private func addCheckedFolder() {
    let trimmed = folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    checkingFolder = true
    folderError = nil
    Task {
      defer { checkingFolder = false }
      do {
        let res = try await host.checkBotFolder(hostId: folderHostId, path: trimmed)
        switch res {
        case .ok(let normalizedPath, let name):
          let hostName = host.botTargets.first { $0.hostId == folderHostId }?.name ?? host.displayName
          let grant = BotGrant.folder(
            hostId: folderHostId, hostName: hostName, path: normalizedPath, name: name, level: level)
          if !selectedGrants.contains(where: { $0.id == grant.id }) {
            selectedGrants.append(grant)
          }
          folderPath = ""
        case .denied(_, let reason):
          folderError = reason.isEmpty ? String(localized: "This folder cannot be granted.") : reason
        }
      } catch {
        folderError = host.words(for: error)
      }
    }
  }
}
