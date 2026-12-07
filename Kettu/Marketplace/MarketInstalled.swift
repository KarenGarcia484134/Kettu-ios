import KettuKit
import SwiftUI

/// Installed 空间：顶部存在待办时显示克制的 `Needs attention` 收敛条，
/// 下方按子筛选胶囊分流（Overview / Plugins / MCP / Skills / Workflows），统一采用安静单列平铺行。
struct InstalledList: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  var body: some View {
    if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
      InstalledAttentionStrip(model: model)
    }
    switch model.installedFilter {
    case .overview:
      InstalledOverviewSections(model: model, sheet: $sheet)
    case .plugins:
      InstalledPluginsSections(model: model, sheet: $sheet)
    case .mcp:
      InstalledMcpSections(model: model, sheet: $sheet)
    case .skills:
      InstalledSkillsSections(model: model, sheet: $sheet)
    case .workflows:
      InstalledWorkflowsSections(model: model, sheet: $sheet)
    }
  }

  /// A path with the home folder as `~`, for showing only.
  static func homeShort(_ path: String) -> String {
    path.replacing(/^(\/Users\/[^\/]+|\/home\/[^\/]+|\/root|[A-Za-z]:\\Users\\[^\\]+)(?=[\\\/]|$)/, with: "~")
  }
}

// MARK: 顶栏克制待办收敛条

/// 仅在 Installed 存在待办时渲染的克制收敛条，点击直接切换至对应子分类处理。
private struct InstalledAttentionStrip: View {
  let model: MarketplaceModel

  var body: some View {
    let items = model.installedAttention
    if !items.isEmpty {
      Section {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 7) {
            Circle().fill(Palette.warning).frame(width: 7, height: 7)
            Text("Needs attention")
              .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
            Spacer(minLength: 4)
            Text(verbatim: "\(model.installedAttentionCount)")
              .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
              .monospacedDigit()
              .foregroundStyle(Palette.warning)
          }
          VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
              if index > 0 {
                Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
              }
              Button {
                withAnimation(.snappy) { model.installedFilter = item.filter }
              } label: {
                HStack(spacing: 8) {
                  Text(verbatim: item.label)
                    .font(Typography.scaled(13.5, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
                  Spacer(minLength: 6)
                  Text(item.filter.name)
                    .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
                    .foregroundStyle(Palette.primaryInk)
                  Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint)
                }
                .padding(.vertical, 7)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
          }
        }
        .formRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 8, trailing: 14))
      }
    }
  }
}

// MARK: Overview 总览

/// Installed › Overview：按顺序概览 Plugins、MCP（Kettu 内置置顶）、Skills、Workflows。
private struct InstalledOverviewSections: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  private var needle: String { model.query.trimmingCharacters(in: .whitespaces).lowercased() }

  var body: some View {
    let plugins = filteredPlugins
    let servers = filteredServers
    let skills = filteredSkills
    let workflows = filteredWorkflows
    let kettu = model.status?.servers.first(where: \.builtIn)

    if !plugins.isEmpty {
      Section {
        ForEach(plugins) { InstalledPluginRow(model: model, plugin: $0) }
      } header: {
        sectionHeader(title: Text("Plugins"), count: plugins.count, target: .plugins)
      }
    }

    if kettu != nil || !servers.isEmpty {
      Section {
        if let kettu, needle.isEmpty || kettu.title.lowercased().contains(needle) {
          KettuBuiltInMcpRow(model: model, kettu: kettu)
        }
        ForEach(servers) { server in
          McpLibraryRow(model: model, server: server, sheet: $sheet)
        }
      } header: {
        sectionHeader(title: Text("MCP"), count: servers.count + (kettu == nil ? 0 : 1), target: .mcp)
      }
    }

    if !skills.isEmpty || !(model.skills?.builtIn ?? []).isEmpty {
      Section {
        if needle.isEmpty, let builtIn = model.skills?.builtIn, !builtIn.isEmpty {
          Button {
            withAnimation(.snappy) { model.installedFilter = .skills }
          } label: {
            KettuBuiltInSkillsSummaryRow(model: model, skills: builtIn, trailingIcon: .chevronRight)
          }
          .buttonStyle(.plain)
          .marketRowInsets(tight: true)
        }
        ForEach(skills) { InstalledSkillRow(model: model, skill: $0) }
      } header: {
        sectionHeader(title: Text("Skills"), count: skills.count, target: .skills)
      }
    }

    if !workflows.isEmpty {
      Section {
        ForEach(workflows) { entry in
          NavigationLink(value: AppRoute.workflow(hostId: model.host.id, workflowId: entry.id)) {
            WorkflowRow(entry: entry, host: model.host)
          }
          .marketRowInsets()
        }
      } header: {
        sectionHeader(title: Text("Workflows"), count: workflows.count, target: .workflows)
      }
    }

    if plugins.isEmpty && servers.isEmpty && skills.isEmpty && workflows.isEmpty && model.kept != nil {
      Section {
        MarketNote(
          text: needle.isEmpty
            ? Text("Nothing is installed yet. Find plugins, Skills, MCP servers and Workflows under Discover.")
            : Text("Nothing installed matches “\(model.query)”."))
      }
    }
  }

  private func sectionHeader(title: Text, count: Int, target: InstalledFilter) -> some View {
    MarketCountHeader(
      title: title, count: count,
      trailing: AnyView(
        Button {
          withAnimation(.snappy) { model.installedFilter = target }
        } label: {
          HStack(spacing: 2) {
            Text("Manage")
            Image(icon: .chevronRight).font(Typography.icon(13))
          }
          .font(Typography.scaled(13, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
      ))
  }

  private var filteredPlugins: [InstalledKettuPlugin] {
    model.kettuPlugins.installed.filter {
      needle.isEmpty
        || [model.pluginName($0), $0.contents.name, $0.contents.description].joined(separator: " ")
          .lowercased().contains(needle)
    }
  }

  private var filteredServers: [MarketServer] {
    (model.kept?.mcp ?? []).filter {
      needle.isEmpty || [$0.title, $0.name, $0.spec.runs].joined(separator: " ").lowercased().contains(needle)
    }
  }

  private var filteredSkills: [MarketSkill] {
    (model.kept?.skills ?? []).filter {
      needle.isEmpty || [$0.name, $0.description, $0.origin].joined(separator: " ").lowercased().contains(needle)
    }
  }

  private var filteredWorkflows: [WorkflowEntry] {
    WorkflowLibrary.of(model.host).entries.filter {
      needle.isEmpty
        || [$0.shownName, $0.name, $0.shownDescription ?? ""].joined(separator: " ").lowercased().contains(needle)
    }
  }
}

// MARK: Installed › Plugins

/// Installed › Plugins：状态点 + 单列平铺行，点进 PluginPage 单一家园；底部附只读的 Agent 自带插件。
private struct InstalledPluginsSections: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  private var needle: String { model.query.trimmingCharacters(in: .whitespaces).lowercased() }

  var body: some View {
    let all = model.kettuPlugins.installed.filter {
      needle.isEmpty
        || [model.pluginName($0), $0.contents.name, $0.contents.description].joined(separator: " ")
          .lowercased().contains(needle)
    }
    let native = all.filter { isNativeTier($0) }
    let standard = all.filter { !isNativeTier($0) }
    let ownPlugins = (model.kettuPlugins.own?.plugins ?? []).filter {
      needle.isEmpty || $0.name.lowercased().contains(needle)
    }

    if !standard.isEmpty {
      Section {
        ForEach(standard) { InstalledPluginRow(model: model, plugin: $0) }
      } header: {
        MarketCountHeader(title: Text("Plugins"), count: standard.count)
      }
    }

    if !native.isEmpty {
      Section {
        ForEach(native) { InstalledPluginRow(model: model, plugin: $0) }
      } header: {
        MarketCountHeader(title: Text("Native plugins"), count: native.count)
      } footer: {
        FormFootnoteMark {
          Text("Native plugins run full local services or channel bridges on \(model.host.displayName).")
        }
      }
    }

    if all.isEmpty && model.kettuPlugins.loaded {
      Section {
        MarketNote(
          text: needle.isEmpty
            ? Text("No Kettu plugins installed yet. Find plugins under Discover or add one from GitHub with +.")
            : Text("No installed plugin matches “\(model.query)”."))
      }
    }

    if !ownPlugins.isEmpty {
      Section {
        ForEach(ownPlugins, id: \.self) { plugin in
          MarketRow(
            tile: MarketTile(art: .glyph(.puzzle), size: .list), title: MarketText.title(plugin.name), tight: true
          ) {
            InstalledFacts {
              Text(verbatim: model.host.agentName(plugin.agentId))
              InstalledSep()
              Text(verbatim: plugin.version ?? String(localized: "Plugin"))
              InstalledSep()
              Text("managed by the agent")
            }
          } trailing: {
            EmptyView()
          }
          .opacity(plugin.enabled ? 1 : 0.5)
          .marketRowInsets(tight: true)
        }
      } header: {
        MarketCountHeader(title: Text("Managed by agents"), count: ownPlugins.count)
      } footer: {
        FormFootnoteMark {
          Text("Kettu only lists these. Change them where the agent keeps them.")
        }
      }
    }
  }

  private func isNativeTier(_ plugin: InstalledKettuPlugin) -> Bool {
    guard let tier = plugin.resolvedRuntimeTier?.lowercased() else { return false }
    return tier == "native" || tier == "tier3"
  }
}

/// 单个已安装插件行：对齐高保真单列平铺规范（状态点、需配置时展示 `Set up`、启停开关、点进 PluginPage 单一家园）。
private struct InstalledPluginRow: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin

  var body: some View {
    let contents = plugin.contents
    let title = model.pluginName(plugin)
    let update = pluginUpdate
    return NavigationLink {
      PluginDestination(model: model, plugin: plugin)
    } label: {
      MarketRow(
        tile: MarketTile(art: .kettuPlugin(name: contents.name, title: title, icon: contents.icon), size: .list),
        title: title, tight: true,
        tags: plugin.development ? [MarketKind(text: String(localized: "Dev"))] : []
      ) {
        InstalledFacts {
          pluginDot
          if let held = plugin.held {
            (held.version.map { Text("\($0) asks for more") } ?? Text("Update asks for more"))
              .foregroundStyle(Palette.warning)
          } else if plugin.state == .needsSetup {
            Text("Needs setup").foregroundStyle(Palette.warning)
          } else if plugin.state == .error {
            Text("Stopped").foregroundStyle(Palette.danger)
          } else if !plugin.enabled {
            Text("Off")
          } else if let update {
            Text("\(update) available").foregroundStyle(Palette.primaryInk)
          } else if let status = plugin.status, !status.isEmpty {
            Text(verbatim: status)
          } else {
            Text(verbatim: plugin.publisher(model: model))
            if contents.itemCount > 0 {
              InstalledSep()
              Text("^[\(contents.itemCount) item](inflect: true)")
            }
          }
        }
        .opacity(plugin.enabled ? 1 : 0.65)
      } trailing: {
        HStack(spacing: 10) {
          if plugin.state == .needsSetup {
            Text("Set up")
              .font(Typography.buttonSmall)
              .foregroundStyle(Palette.primaryInk)
              .padding(.horizontal, 10)
              .frame(minHeight: 28)
              .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          } else if plugin.held == nil, update != nil {
            if model.busy.contains(MarketplaceModel.pluginBusy(plugin.id)) {
              DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
            } else {
              Button("Update") { Task { await model.checkPluginUpdate(plugin) } }.marketAction()
            }
          }
          Toggle(
            "\(title) on",
            isOn: Binding(get: { plugin.enabled }, set: { on in Task { await model.setPluginOn(plugin, on) } })
          )
          .labelsHidden()
        }
      }
    }
    .navigationLinkIndicatorVisibility(.hidden)
    .marketRowInsets(tight: true)
  }

  @ViewBuilder private var pluginDot: some View {
    switch plugin.state {
    case .ready: Circle().fill(Palette.success).frame(width: 7, height: 7)
    case .needsSetup: Circle().fill(Palette.warning).frame(width: 7, height: 7)
    case .error: Circle().fill(Palette.danger).frame(width: 7, height: 7)
    case .off: Circle().strokeBorder(Palette.faint, lineWidth: 1.4).frame(width: 7, height: 7)
    }
  }

  private var pluginUpdate: String? {
    guard case .kettu(let id) = plugin.source else { return nil }
    return model.communityInstalled?.standings[id]?.update(from: plugin.contents.version)
  }
}

// MARK: Installed › MCP

/// Installed › MCP：严格将 Kettu 内置 MCP 置顶第一行，随后为全宽单列服务器库、Found elsewhere 与 Terminal and apps。
private struct InstalledMcpSections: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  var body: some View {
    McpTabSections(model: model, sheet: $sheet)
  }
}

/// Kettu 内置 MCP 服务器行（始终置于 Installed › MCP 第一行），行尾提供 Agent 分配下拉菜单。
struct KettuBuiltInMcpRow: View {
  let model: MarketplaceModel
  let kettu: McpStatus.Server

  var body: some View {
    MarketRow(
      tile: MarketTile(art: .kettu, size: .list), title: kettu.title, tight: true,
      tags: [MarketKind(text: String(localized: "MCP"), icon: .mcp), MarketKind(text: String(localized: "Built in"))]
    ) {
      InstalledFacts {
        if kettu.running {
          Circle().fill(Palette.success).frame(width: 7, height: 7)
          Text("Running · \(kettu.tools.count) tools")
        } else {
          Circle().fill(Palette.danger).frame(width: 7, height: 7)
          Text(verbatim: kettu.error ?? String(localized: "Not running")).foregroundStyle(Palette.danger)
        }
      }
    } trailing: {
      KettuAgentsMenu(model: model)
    }
    .marketRowInsets(tight: true)
  }
}

// MARK: Installed › Skills

/// Installed › Skills：严格对齐 `Your skills`（含 Kettu 内置 `kettu-*` 展开开关 + 托管 Skills）与 `Found elsewhere`（外部发现 + 导入）。
private struct InstalledSkillsSections: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?
  @State private var builtInExpanded = false

  private var needle: String { model.query.trimmingCharacters(in: .whitespaces).lowercased() }

  var body: some View {
    let builtIn = (model.skills?.builtIn ?? []).filter {
      needle.isEmpty || [$0.name, $0.description].joined(separator: " ").lowercased().contains(needle)
    }
    let keptSkills = (model.kept?.skills ?? []).filter {
      needle.isEmpty || [$0.name, $0.description, $0.origin].joined(separator: " ").lowercased().contains(needle)
    }
    let own = (model.skills?.own ?? []).filter { skill in
      guard skill.plugin == nil else { return false }
      return needle.isEmpty
        || [skill.name, skill.description, skill.path].joined(separator: " ").lowercased().contains(needle)
    }

    // Your skills：Kettu 内置 Skills（支持展开与单条启停开关）+ Kettu 托管 Skills
    Section {
      if !builtIn.isEmpty {
        Button {
          withAnimation(.snappy) { builtInExpanded.toggle() }
        } label: {
          KettuBuiltInSkillsSummaryRow(
            model: model, skills: builtIn, trailingIcon: builtInExpanded ? .chevronUp : .chevronDown)
        }
        .buttonStyle(.plain)
        .marketRowInsets(tight: true)

        if builtInExpanded || !needle.isEmpty {
          ForEach(builtIn) { skill in
            BuiltInSkillRow(model: model, skill: skill)
          }
        }
      }
      ForEach(keptSkills) { skill in
        InstalledSkillRow(model: model, skill: skill)
      }
      if builtIn.isEmpty && keptSkills.isEmpty && model.kept != nil {
        MarketNote(
          text: needle.isEmpty
            ? Text("No Skills installed yet. Browse Discover or add a SKILL.md folder with +.")
            : Text("No installed Skill matches “\(model.query)”."))
      }
    } header: {
      MarketCountHeader(title: Text("Your skills"), count: keptSkills.count + builtIn.count)
    }

    // Found elsewhere：外部 Agent 目录中发现的 Skills（按文件夹分组、按路径去重，支持一键导入 Kettu 统一库）
    if !own.isEmpty {
      InstalledFoundSkillsSection(model: model, own: own)
    }
  }
}

/// Kettu 内置 `kettu-*` Skills 摘要行。
private struct KettuBuiltInSkillsSummaryRow: View {
  let model: MarketplaceModel
  let skills: [BuiltInSkill]
  var trailingIcon: ImageResource?

  var body: some View {
    let enabledCount = skills.count { model.isBuiltInSkillOn($0) }
    MarketRow(
      tile: MarketTile(art: .kettu, size: .list), title: String(localized: "Kettu built-in skills"), tight: true,
      tags: [MarketKind(text: String(localized: "Built in"))]
    ) {
      InstalledFacts {
        Text(verbatim: "kettu-*").font(Typography.mono(12, relativeTo: .caption))
        InstalledSep()
        Text("\(enabledCount) of \(skills.count) on")
      }
    } trailing: {
      if let trailingIcon {
        Image(icon: trailingIcon).font(Typography.icon(14)).foregroundStyle(Palette.faint)
      }
    }
  }
}

/// 单个 Kettu 内置 `kettu-*` Skill 行：支持单独开关控制。
private struct BuiltInSkillRow: View {
  let model: MarketplaceModel
  let skill: BuiltInSkill

  var body: some View {
    let on = model.isBuiltInSkillOn(skill)
    MarketRow(
      tile: MarketTile(art: .tinted(.sparkles, .fox), size: .row),
      title: skill.name, tight: true
    ) {
      InstalledFacts {
        Text(verbatim: skill.description.isEmpty ? String(localized: "Built-in Kettu skill") : skill.description)
      }
      .opacity(on ? 1 : 0.6)
    } trailing: {
      Toggle(
        "\(skill.name) on",
        isOn: Binding(get: { on }, set: { next in Task { await model.setBuiltInSkill(skill, on: next) } })
      )
      .labelsHidden()
    }
    .marketRowInsets(tight: true)
  }
}

/// 单个 Kettu 托管 Skill 行。
private struct InstalledSkillRow: View {
  let model: MarketplaceModel
  let skill: MarketSkill

  var body: some View {
    let update = model.update(forKept: skill.id, version: skill.version)
    let title = MarketText.title(skill.name)
    NavigationLink {
      if let listing = CommunityIds.listing(of: skill.id) {
        CommunityItemPage(model: model, listingId: listing, name: title)
      } else {
        MarketItemPage(model: model, item: MarketItem.keptSkill(skill))
      }
    } label: {
      MarketRow(tile: MarketTile(art: .of(.keptSkill(skill)), size: .list), title: title, tight: true) {
        InstalledFacts {
          if let plugin = model.kettuPlugins.plugin(ofItem: skill.id) {
            InstalledFrom(name: model.pluginName(plugin))
          } else {
            Text(verbatim: publisherName)
          }
          InstalledSep()
          if let update {
            Text("\(update) available").foregroundStyle(Palette.primaryInk)
          } else {
            Text(verbatim: agentsWords)
          }
        }
        .opacity(skill.on ? 1 : 0.6)
      } trailing: {
        HStack(spacing: 10) {
          if update != nil {
            InstalledUpdateButton(model: model, id: skill.id) { await model.updateCommunitySkill(skill) }
          }
          Toggle(
            "\(title) on",
            isOn: Binding(get: { skill.on }, set: { on in Task { await model.changeSkill(skill.id) { $0.on = on } } })
          )
          .labelsHidden()
        }
      }
    }
    .navigationLinkIndicatorVisibility(.hidden)
    .marketRowInsets(tight: true)
  }

  private var publisherName: String {
    if let listed = model.skills?.catalog.first(where: { $0.id == skill.id }) { return listed.publisher }
    if skill.source == "local" { return String(localized: "Your folder") }
    return skill.origin
  }

  private var agentsWords: String {
    switch skill.agents {
    case .all:
      let left = model.agents.filter { !MarketplaceModel.takesSkills($0.id) }
      return left.isEmpty
        ? String(localized: "Every agent")
        : String(localized: "Every agent but \(left.map(\.name).formatted(.list(type: .and)))")
    case .some(let ids):
      return ids.isEmpty ? String(localized: "No agent") : ids.map(model.host.agentName).formatted(.list(type: .and))
    }
  }
}

/// 外部 Agent 目录中发现的 Skills（`Found elsewhere`）：按文件夹展示并支持一键导入到 Kettu 统一库。
private struct InstalledFoundSkillsSection: View {
  let model: MarketplaceModel
  let own: [AgentOwnSkill]

  var body: some View {
    let folders = Dictionary(grouping: own) { ($0.path as NSString).deletingLastPathComponent }
    let keys = folders.keys.sorted()
    let uniqueCount = Set(own.map { "\(($0.path as NSString).deletingLastPathComponent)/\($0.name)" }).count
    Section {
      ForEach(keys, id: \.self) { folder in
        let skills = folders[folder] ?? []
        let unique = Dictionary(grouping: skills, by: \.name).values.compactMap(\.first).sorted { $0.name < $1.name }
        InstalledFolderHead(
          icon: .folder, path: InstalledList.homeShort(folder), agents: Array(Set(skills.map(\.agentId))).sorted())
        ForEach(Array(unique.enumerated()), id: \.element.path) { index, skill in
          let busyKey = "own-skill:\(skill.path)"
          let alreadyKept = (model.kept?.skills ?? []).contains {
            $0.name.caseInsensitiveCompare(skill.name) == .orderedSame
          }
          MarketRow(tile: MarketTile(art: .glyph(.sparkles), size: .list), title: skill.name, tight: true) {
            InstalledFacts {
              Text(verbatim: skill.description.isEmpty ? String(localized: "No description") : skill.description)
            }
          } trailing: {
            if model.busy.contains(busyKey) {
              DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
            } else if alreadyKept {
              MarketDone()
            } else {
              Button("Import") { Task { await model.importOwnSkill(skill) } }.marketAction()
            }
          }
          .opacity(skill.enabled ? 1 : 0.6)
          .alignmentGuide(.listRowSeparatorLeading) { folder != keys.last && index == unique.count - 1 ? $0[.leading] : 52 }
          .marketRowInsets(tight: true)
          .listRowSeparator(index == 0 ? .hidden : .automatic, edges: .top)
        }
      }
    } header: {
      MarketCountHeader(title: Text("Found elsewhere"), count: uniqueCount)
    } footer: {
      FormFootnoteMark {
        Text("Discovered in agents’ own skill folders. Importing copies the skill into Kettu without removing the original.")
      }
    }
  }
}

// MARK: Installed › Workflows

/// Installed › Workflows：管理本机 Workflow 库与待审批条目，与 Discover › Workflows 彻底分流。
private struct InstalledWorkflowsSections: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  var body: some View {
    let library = WorkflowLibrary.of(model.host)
    let needle = model.query.trimmingCharacters(in: .whitespaces).lowercased()
    let shown = library.entries.filter { entry in
      needle.isEmpty
        || [entry.shownName, entry.name, entry.shownDescription ?? "", entry.workflow?.stepChain ?? ""]
          .joined(separator: " ").lowercased().contains(needle)
    }
    if !library.loaded {
      Section {
        FormLoadingRow()
      }
    } else if let error = library.error, library.entries.isEmpty {
      Section {
        MarketNote(text: Text("Couldn't read the workflows: \(error)"))
      }
    } else {
      ForEach([WorkflowGroup.added, .yours, .official], id: \.self) { kind in
        let rows = shown.filter { $0.group == kind }
        if !rows.isEmpty {
          Section {
            ForEach(rows) { entry in
              NavigationLink(value: AppRoute.workflow(hostId: library.host.id, workflowId: entry.id)) {
                WorkflowRow(entry: entry, host: library.host)
              }
              .marketRowInsets()
            }
          } header: {
            MarketCountHeader(title: Text(groupTitle(kind, rows: rows)), count: rows.count)
          }
        }
      }
      if shown.isEmpty {
        Section {
          MarketNote(
            text: needle.isEmpty
              ? Text("No Workflows installed yet. Browse Discover or add a shared workflow.")
              : Text("No installed Workflow matches “\(model.query)”."))
        }
      }
    }
    if needle.isEmpty {
      Section {
        Button {
          sheet = .addWorkflow
        } label: {
          MarketRow(
            tile: MarketTile(art: .glyph(.link), size: .list), title: String(localized: "Add a workflow someone shared"),
            tight: true
          ) {
            Text("Paste a GitHub file URL or choose a .yaml file")
              .font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
              .fixedSize(horizontal: false, vertical: true)
          } trailing: {
            EmptyView()
          }
        }
        .buttonStyle(.plain)
        .marketRowInsets(tight: true)
      }
    }
  }

  private func groupTitle(_ kind: WorkflowGroup, rows: [WorkflowEntry]) -> LocalizedStringKey {
    if kind == .added {
      return rows.contains(where: { $0.source == .file }) ? "Added from GitHub or a file" : "Added from GitHub"
    }
    return kind.title
  }
}

// MARK: 通用小部件

/// 更新按钮，执行中使用 Kettu 原生 3×3 九点阵 DotMatrix。
private struct InstalledUpdateButton: View {
  let model: MarketplaceModel
  let id: String
  let run: () async -> Void

  var body: some View {
    let key = id.hasPrefix("community:") ? id : CommunityIds.listing(of: id).map { "community:\($0)" } ?? id
    if model.busy.contains(key) {
      DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
    } else {
      Button("Update") { Task { await run() } }.marketAction()
    }
  }
}

/// An Installed row's facts (`.mrow-facts`): its state, then who it goes to, on one line.
private struct InstalledFacts<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    HStack(spacing: 5) { content }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .tracking(-0.125)
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
  }
}

/// "From <plugin>" on an item the plugin brought.
private struct InstalledFrom: View {
  let name: String

  var body: some View {
    HStack(spacing: 3) {
      Image(icon: .puzzle).font(Typography.icon(12))
      Text("From \(name)")
    }
  }
}

private struct InstalledSep: View {
  var body: some View { Text(verbatim: "·").foregroundStyle(Palette.faint) }
}

/// A folder or file the agents keep things in (`.fhead`), with the agents that read it.
private struct InstalledFolderHead: View {
  let icon: ImageResource
  let path: String
  let agents: [String]

  var body: some View {
    HStack(spacing: 8) {
      Image(icon: icon).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
      Text(verbatim: path).font(Typography.mono(12.5, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
        .lineLimit(1).truncationMode(.middle)
      Spacer(minLength: 8)
      HStack(spacing: 3) {
        ForEach(agents, id: \.self) { AgentMark($0, size: 14) }
      }
    }
    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    .formRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 4, trailing: 14))
    .listRowSeparator(.hidden, edges: .bottom)
    .accessibilityElement(children: .combine)
  }
}

/// "4 agents" on Kettu's own row: the agents its server goes to, each ticked in the menu.
private struct KettuAgentsMenu: View {
  let model: MarketplaceModel
  @State private var failed: String?

  private var admin: HostAdminModel { model.host.admin }

  var body: some View {
    let off = admin.settings?.mcp.kettu.off
    let agents = model.agents
    let count = agents.count { !(off ?? []).contains($0.id) }
    Menu {
      ForEach(agents, id: \.id) { agent in
        Toggle(
          isOn: Binding(
            get: { !(off ?? []).contains(agent.id) },
            set: { on in set(agent.id, on: on, off: off ?? []) })
        ) {
          Text(verbatim: agent.name)
        }
      }
      .toggleStyle(.automatic)
    } label: {
      HStack(spacing: 3) {
        Text("\(count) agents")
        Image(icon: .chevronDown).font(Typography.icon(13)).foregroundStyle(Palette.faint)
      }
      .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
      .foregroundStyle(Palette.ink)
      .padding(.leading, 9)
      .padding(.trailing, 8)
      .frame(height: 30)
      .background { Color.clear.raised(.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous)) }
    }
    .menuActionDismissBehavior(.disabled)
    .tint(Palette.ink)
    .disabled(off == nil || !model.host.state.isConnected)
    .accessibilityLabel(Text("Agents that get Kettu's tools"))
    .alert(
      "Couldn't change Kettu's tools", isPresented: Binding(get: { failed != nil }, set: { _ in failed = nil })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(verbatim: failed ?? "")
    }
  }

  private func set(_ agentId: String, on: Bool, off: [String]) {
    let next = on ? off.filter { $0 != agentId } : off + [agentId]
    Task {
      do {
        try await admin.update(HostSettingsPatch().kettuServerOff(next))
      } catch {
        failed = error.localizedDescription
      }
    }
  }
}
