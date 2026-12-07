import KettuKit
import SwiftUI

/// 推入式整页新建 Bot（替代旧 Sheet）：
/// - 顶栏「From example」菜单可一键填入 3 个内置示例模板（Dev Manager / PR Reviewer / CI On-Call）；
/// - 支持从会话内 `bot_change` 提议卡片点击「Edit first」预填并创建后回写卡片状态；
/// - 选折纸头像、填名称与 handle、选主电脑与 Agent/模型、添加初始资源授权、编写 ROLE.md。
struct NewBotPage: View {
  let initialHostId: String?
  let prefill: NewBotRoute.Prefill?

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  @State private var selectedHostId: String
  @State private var name: String
  @State private var handle: String
  @State private var description: String
  @State private var avatar: BotAvatar
  @State private var agentId: String
  @State private var model: String?
  @State private var grants: [BotGrant]
  @State private var roleMarkdown: String
  @State private var limits: BotLimits
  @State private var handleEdited = false
  @State private var avatarPickerOpen = false
  @State private var addResourceOpen = false
  @State private var creating = false
  @State private var failure: String?

  init(hostId: String?, prefill: NewBotRoute.Prefill? = nil) {
    self.initialHostId = hostId
    self.prefill = prefill
    _selectedHostId = State(initialValue: hostId ?? "")
    _name = State(initialValue: prefill?.name ?? "")
    _handle = State(initialValue: prefill?.handle ?? "")
    _description = State(initialValue: prefill?.description ?? "")
    _avatar = State(initialValue: prefill?.avatar ?? .preset(preset: .fox, palette: .fox))
    _agentId = State(initialValue: prefill?.agentId ?? "claude-code")
    _model = State(initialValue: prefill?.model)
    _grants = State(initialValue: prefill?.grants ?? [])
    _roleMarkdown = State(initialValue: prefill?.roleMarkdown ?? "")
    _limits = State(initialValue: prefill?.limits ?? .standard)
    _handleEdited = State(initialValue: prefill != nil)
  }

  private var targetHost: HostModel? {
    app.host(selectedHostId)
      ?? app.hosts.first(where: { $0.state.isConnected })
      ?? app.hosts.first
  }

  private var canCreate: Bool {
    guard let host = targetHost, host.state.isConnected, !creating else { return false }
    return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    Form {
      // 头像与身份
      Section {
        HStack(spacing: 14) {
          Button {
            avatarPickerOpen = true
          } label: {
            BotAvatarView(avatar: avatar, size: 60, fallbackName: name, ground: Palette.card)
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

          VStack(alignment: .leading, spacing: 6) {
            TextField("Bot name (e.g. Dev Manager)", text: $name)
              .font(Typography.scaled(16, .semibold, relativeTo: .headline))
              .onChange(of: name) { _, newVal in
                if !handleEdited {
                  handle = Self.deriveHandle(from: newVal)
                }
              }
            HStack(spacing: 2) {
              Text(verbatim: "@").foregroundStyle(Palette.ink3)
              TextField("handle", text: $handle)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(Typography.mono(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
                .onChange(of: handle) { _, _ in
                  if !name.isEmpty { handleEdited = true }
                }
            }
          }
        }
        .padding(.vertical, 3)

        TextField("What does this Bot help you with?", text: $description, axis: .vertical)
          .lineLimit(1...3)
      }

      // 主电脑与运行时（直接复用输入框原生权限模式，不再提供多余的 chatLevel 层级）
      Section {
        if app.hosts.count > 1 {
          Picker("Home computer", selection: $selectedHostId) {
            ForEach(app.hosts) { h in
              Text(verbatim: h.displayName).tag(h.id)
            }
          }
        } else if let host = targetHost {
          LabeledContent("Home computer", value: host.displayName)
        }

        if let host = targetHost {
          let agents = host.botAgentChoices
          Picker("Agent", selection: $agentId) {
            ForEach(agents) { ag in
              Text(verbatim: ag.name).tag(ag.id)
            }
            if !agents.contains(where: { $0.id == agentId }) {
              Text(verbatim: host.agentName(agentId)).tag(agentId)
            }
          }
        }
      } header: {
        Text("Computer & agent")
      } footer: {
        Text("Direct chats follow the composer’s native permission mode; dispatched project work stays within Access.")
      }

      // 初始资源授权
      Section {
        ForEach(grants) { grant in
          HStack(spacing: 8) {
            Text(verbatim: grant.displayName)
              .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
              .lineLimit(1)
            Spacer()
            switch grant {
            case .ssh(_, _, let lvl):
              BotSshLevelPill(level: lvl)
            case .project(_, _, _, _, let lvl), .folder(_, _, _, _, let lvl), .computer(_, _, let lvl):
              BotGrantLevelPill(level: lvl, compact: true)
            }
          }
        }
        .onDelete { offsets in
          grants.remove(atOffsets: offsets)
        }

        Button {
          addResourceOpen = true
        } label: {
          Label("Add project, computer, or SSH…", image: .plusCircle)
            .foregroundStyle(Palette.primaryInk)
        }
        .disabled(targetHost?.state.isConnected != true)
      } header: {
        Text("Resources (\(grants.count))")
      } footer: {
        Text("Optional. You can always approve new projects or SSH servers right in chat later.")
      }

      // ROLE.md
      Section("ROLE.md") {
        TextField("Instructions, coding rules, and how to deliver changes…", text: $roleMarkdown, axis: .vertical)
          .font(Typography.mono(13.5, relativeTo: .footnote))
          .lineLimit(5...12)
      }
    }
    .navigationTitle("New Bot")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Section("Start from example") {
            ForEach(BotExampleSpec.all) { example in
              Button {
                applyExample(example)
              } label: {
                Text(verbatim: BotV2Labels.exampleTitle(example.id))
              }
            }
          }
        } label: {
          Label("Examples", image: .sparkles)
        }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(creating ? "Creating…" : "Create") {
          createBot()
        }
        .disabled(!canCreate)
      }
    }
    .onAppear {
      if selectedHostId.isEmpty, let first = targetHost {
        selectedHostId = first.id
        if let firstAgent = first.botAgentChoices.first, prefill == nil {
          agentId = firstAgent.id
        }
      }
    }
    .sheet(isPresented: $avatarPickerOpen) {
      BotAvatarPickerSheet(initialAvatar: avatar, botName: name) { picked in
        avatar = picked
      }
    }
    .sheet(isPresented: $addResourceOpen) {
      if let host = targetHost {
        BotAddResourceSheet(host: host, existing: grants) { added in
          grants = BotGrant.merging(grants, with: added)
        }
      }
    }
    .failureAlert($failure)
  }

  private func applyExample(_ example: BotExampleSpec) {
    name = BotV2Labels.exampleTitle(example.id)
    handle = example.defaultHandle
    handleEdited = true
    description = BotV2Labels.exampleDescription(example.id)
    avatar = example.avatar
    limits = example.limits
    roleMarkdown = BotV2Labels.exampleRoleMarkdown(example.id)
  }

  private func createBot() {
    guard let host = targetHost else { return }
    creating = true
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanedHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let draft = BotDraft(
      name: trimmedName,
      handle: cleanedHandle.isEmpty ? nil : cleanedHandle,
      description: description.trimmingCharacters(in: .whitespacesAndNewlines),
      avatar: avatar,
      agentId: agentId,
      model: model,
      grants: grants,
      limits: limits,
      roleMarkdown: roleMarkdown
    )
    Task {
      defer { creating = false }
      do {
        let created = try await host.createBot(draft)
        if let sid = prefill?.sourceSessionId, let eid = prefill?.sourceEntryId {
          try? await host.client.answerBotChange(sid, entryId: eid, decision: .confirm, createdBotId: created.id)
        }
        dismiss()
        app.open(BotRef(hostId: host.id, botId: created.id))
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private static func deriveHandle(from name: String) -> String {
    let lowered = name.lowercased()
    let scalars = lowered.unicodeScalars.map { ch -> Character in
      if CharacterSet.alphanumerics.contains(ch) { return Character(ch) }
      return "-"
    }
    let collapsed = String(scalars)
      .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
      .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    return String(collapsed.prefix(24))
  }
}
