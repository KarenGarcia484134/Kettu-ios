import KettuKit
import SwiftUI

// What a Bot can touch: projects, folders and computers, SSH servers, and its own files.

/// The projects, folders and computers a Bot may touch, and what it asks for now.
struct BotProjectsPage: View {
  let host: HostModel
  let bot: BotView

  @Environment(AppModel.self) private var app
  @State private var asks = PendingAsks()
  @State private var adding = false
  @State private var full: BotGrant?

  private var online: Bool { host.state.isConnected }
  private var places: [BotGrant] { bot.effectiveGrants.filter(\.isPlaceGrant) }
  private var tools: [BotGrant] { bot.effectiveGrants.filter(\.isMcpToolGrant) }

  /// What it waits for an answer to, read from the chats it asked in.
  private var asking: [(ask: BotGrantAsk, entry: BotTargetAccessEntry)] {
    (bot.grantAsks ?? []).compactMap { ask in
      guard case .botTargetAccess(let entry)? = asks.ask(host, ask.sessionId, entryId: ask.entryId) else { return nil }
      return (ask, entry)
    }
  }

  private var sources: [AskSource] {
    Set((bot.grantAsks ?? []).map(\.sessionId)).map {
      AskSource(host: host, sessionId: $0, changedAt: host.summary($0)?.updatedAt ?? 0)
    }
  }

  var body: some View {
    let asking = asking
    Form {
      Section { BotLead(text: Text("\(bot.name) can only touch what is here. For anything else it asks you first.")) }
      if !asking.isEmpty {
        Section {
          ForEach(asking, id: \.ask.id) { item in
            BotPlaceAsk(
              entry: item.entry, failure: asks.failure(host, item.ask.sessionId, entryId: item.ask.entryId),
              disabled: !online, answer: { answer(item.ask, item.entry, $0) })
          }
        } header: {
          Text("Asking now").foregroundStyle(Palette.att)
        }
      }
      Section {
        if places.isEmpty {
          Text("Nothing yet").foregroundStyle(Palette.ink3)
        } else {
          ForEach(places) { grant in place(grant) }
        }
      } header: {
        CountedHeader(title: Text("Granted"), count: places.count)
      } footer: {
        FormFootnoteMark {
          Text("Write means changing files and running commands, in a worktree of its own. Swipe a row to remove it.")
        }
      }
      if !tools.isEmpty {
        Section {
          ForEach(tools) { grant in tool(grant) }
        } header: {
          CountedHeader(title: Text("MCP tools"), count: tools.count)
        } footer: {
          FormFootnoteMark {
            Text("These run without asking again. Revoke one to be asked.")
          }
        }
      }
    }
    .botPage(Text("Projects and computers"), bot: bot, on: host)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          adding = true
        } label: {
          Image(icon: .plus)
        }
        .disabled(!online)
        .accessibilityLabel("Add a project, folder or computer")
      }
    }
    .drawer(isPresented: $adding) {
      BotAddPlacesDrawer(host: host, name: bot.name, existing: bot.effectiveGrants) { added in
        host.saveBot(bot.id, BotChanges(grants: BotGrant.merging(bot.effectiveGrants, with: added)))
      }
    }
    .alert(
      "Give full access?", isPresented: Binding(get: { full != nil }, set: { if !$0 { full = nil } }), presenting: full
    ) { grant in
      Button("Give full access", role: .destructive) { change(grant.withLevel(.full)) }
      Button("Cancel", role: .cancel) {}
    } message: { grant in
      Text("\(bot.name) then edits files and runs commands in \(grant.displayName) without asking.")
    }
    .task(id: asks.key(sources)) { await asks.refresh(sources) }
    .task(id: online) { if online { await host.refreshBotTargets() } }
  }

  private func place(_ grant: BotGrant) -> some View {
    HStack(spacing: 12) {
      BotPlaceMark(grant: grant, host: host)
      BotRowText(Text(verbatim: grant.displayName), note: Text(verbatim: BotPlaces.note(grant, on: host)))
        .frame(maxWidth: .infinity, alignment: .leading)
      if let level = grant.placeLevel {
        BotAccessSwitch(level: level) { change(grant.withLevel($0)) }.disabled(!online)
      }
    }
    .swipeActions(edge: .trailing) {
      Button("Remove", role: .destructive) { remove(grant) }.disabled(!online)
    }
    .contextMenu {
      Section("What it may do") {
        ForEach(BotGrantLevel.allCases, id: \.self) { level in
          Button {
            if level == .full { full = grant } else { change(grant.withLevel(level)) }
          } label: {
            if level == grant.placeLevel {
              Label(BotV2Labels.grantLevelTitle(level), image: .check)
            } else {
              Text(verbatim: BotV2Labels.grantLevelTitle(level))
            }
          }
        }
      }
      .disabled(!online)
      Button(role: .destructive) {
        remove(grant)
      } label: {
        Label("Remove", image: .trash)
      }
      .disabled(!online)
    }
  }

  private func tool(_ grant: BotGrant) -> some View {
    HStack(spacing: 12) {
      Image(icon: .mcp).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 22)
      BotRowText(Text(verbatim: grant.displayName), note: Text(verbatim: BotPlaces.note(grant, on: host)))
        .frame(maxWidth: .infinity, alignment: .leading)
      Button("Revoke") { remove(grant) }.buttonStyle(.secondary(.small)).disabled(!online)
    }
    .swipeActions(edge: .trailing) {
      Button("Revoke", role: .destructive) { remove(grant) }.disabled(!online)
    }
  }

  private func answer(_ ask: BotGrantAsk, _ entry: BotTargetAccessEntry, _ level: BotGrantLevel?) {
    let answerer = asks.answerer(host, ask.sessionId, entryId: ask.entryId)
    guard let level else {
      answerer.botTargetAccess(entry.id, decision: .decline)
      return
    }
    answerer.botTargetAccess(
      entry.id, decision: .allowPermanent,
      projectMode: entry.requestedProjectPath == nil ? .allProjects : .selectedProjects,
      projectPaths: entry.requestedProjectPath.map { [$0] },
      level: BotGrantLevel.minLevel(level, entry.requestedLevel),
      registerProject: entry.registerProjectOnly ? true : nil)
  }

  private func change(_ grant: BotGrant) {
    host.saveBot(bot.id, BotChanges(grants: BotGrant.merging(bot.effectiveGrants, with: [grant])))
  }

  private func remove(_ grant: BotGrant) {
    host.saveBot(bot.id, BotChanges(grants: bot.effectiveGrants.filter { $0.id != grant.id }))
  }
}

/// A place a Bot asks for, with Decline, Read and Write under it; Write only when it asked for it.
private struct BotPlaceAsk: View {
  let entry: BotTargetAccessEntry
  let failure: String?
  let disabled: Bool
  /// Nil declines.
  let answer: (BotGrantLevel?) -> Void

  private var name: String {
    entry.requestedProjectName ?? entry.requestedProjectPath.map(SessionLocationInfo.lastPathComponent)
      ?? entry.hostName
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 12) {
        BotProjectTile { ProjectFolderMark(size: 16) }
        BotRowText(
          Text(verbatim: name),
          note: Text(BotDisplay.inline(entry.reason.isEmpty ? entry.hostName : "\(entry.hostName) · \(entry.reason)")))
      }
      if let failure { Text(verbatim: failure).font(Typography.facts).foregroundStyle(Palette.danger) }
      HStack(spacing: 8) {
        Button {
          answer(nil)
        } label: {
          Label("Decline", image: .close)
        }
        .buttonStyle(.secondary(.regular, fill: true))
        Button("Read") { answer(.read) }
          .buttonStyle(
            entry.requestedLevel == .read ? .primary(.regular, fill: true) : .secondary(.regular, fill: true))
        if entry.requestedLevel != .read {
          Button("Write") { answer(.commands) }.buttonStyle(.primary(.regular, fill: true))
        }
      }
      .disabled(disabled)
    }
    .padding(.vertical, 3)
  }
}

// MARK: - Adding

/// Adding places a Bot may touch: every computer's projects, the whole computer, or a folder that
/// is no project, and what the new ones allow.
struct BotAddPlacesDrawer: View {
  let host: HostModel
  /// The Bot's name, as the title says who gets them.
  let name: String
  let existing: [BotGrant]
  let add: ([BotGrant]) -> Void

  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  @State private var query = ""
  @State private var level = BotGrantLevel.commands
  @State private var picked: [BotGrant] = []
  /// The computer whose folder is being named, by its target's id.
  @State private var folderFor: String?
  @State private var folder = ""
  @State private var checking = false
  @State private var folderError: String?

  private var targets: [BotHostTarget] {
    host.botTargets.isEmpty ? BotDisplay.allDiscoveredTargets(for: host, app: app) : host.botTargets
  }

  private func projects(of target: BotHostTarget) -> [BotHostProject] {
    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty else { return target.projects }
    return target.projects.filter {
      $0.name.localizedCaseInsensitiveContains(words) || $0.path.localizedCaseInsensitiveContains(words)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Add for \(name)"))
      SearchField(prompt: Text("Search projects or folders"), text: $query, raised: true)
        .padding(.horizontal, 16)
      Form {
        ForEach(targets) { target in
          let projects = projects(of: target)
          if query.isEmpty || !projects.isEmpty {
            Section {
              ForEach(projects, id: \.path) { project in
                row(
                  Text(verbatim: project.name), note: BotDisplay.compactPath(project.path),
                  grant: .project(
                    hostId: target.hostId, hostName: target.name, path: project.path, name: project.name, level: level))
              }
              ForEach(folders(of: target)) { grant in
                row(Text(verbatim: grant.displayName), note: BotPlaces.path(grant), grant: grant)
              }
              if query.isEmpty {
                row(
                  Text("Whole computer"), note: String(localized: "Including projects added later"),
                  grant: .computer(hostId: target.hostId, hostName: target.name, level: level))
                folderRow(target)
              }
            } header: {
              ComputerHeader(
                info: BotPlaces.info(target, app: app), name: target.name, offline: !target.online && !target.isSelf)
            }
          }
        }
      }
      .deskForm()
    }
    .kettuAnchoredBottomBar { bar }
    .drawerHeight(.full)
    .task { await host.refreshBotTargets() }
  }

  private var bar: some View {
    HStack(spacing: 10) {
      Text("New ones get").font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
        .lineLimit(1)
      BotAccessSwitch(level: level) { next in
        level = next
        picked = picked.map { $0.withLevel(next) }
      }
      Spacer(minLength: 0)
      Button {
        add(picked)
        putAway()
      } label: {
        Text(picked.isEmpty ? "Add" : "Add \(picked.count)").monospacedDigit()
      }
      .buttonStyle(.primary)
      .disabled(picked.isEmpty)
    }
    .padding(.leading, 16)
    .padding(.trailing, 8)
    .padding(.vertical, 8)
    .kettuGlass(in: Capsule(), fallback: .tray)
    .padding(.horizontal, 16)
    .padding(.bottom, 8)
  }

  /// The folders named by hand for this computer.
  private func folders(of target: BotHostTarget) -> [BotGrant] {
    picked.filter { if case .folder(let hostId, _, _, _, _) = $0 { hostId == target.hostId } else { false } }
  }

  private func row(_ title: Text, note: String, grant: BotGrant) -> some View {
    let already = existing.contains { $0.id == grant.id }
    let on = already || picked.contains { $0.id == grant.id }
    return Button {
      if let index = picked.firstIndex(where: { $0.id == grant.id }) {
        picked.remove(at: index)
      } else {
        picked.append(grant)
      }
    } label: {
      HStack(spacing: 12) {
        BotPlaceMark(grant: grant, host: host)
        BotRowText(title, note: Text(verbatim: note)).frame(maxWidth: .infinity, alignment: .leading)
        BotPickMark(on: on)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(already)
    .opacity(already ? 0.5 : 1)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  @ViewBuilder private func folderRow(_ target: BotHostTarget) -> some View {
    if folderFor == target.id {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
          TextField("Folder path", text: $folder, prompt: Text(verbatim: "~/notes"))
            .font(Typography.mono(14, relativeTo: .callout))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit { check(target) }
          Button(checking ? "Checking…" : "Choose") { check(target) }
            .buttonStyle(.secondary(.small))
            .disabled(checking || folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        if let folderError { Text(verbatim: folderError).font(Typography.facts).foregroundStyle(Palette.danger) }
      }
    } else {
      Button {
        folder = ""
        folderError = nil
        folderFor = target.id
      } label: {
        ChevronRow {
          Label("Choose a folder that isn’t a project…", image: .folderOpen).foregroundStyle(Palette.ink)
        }
      }
      .buttonStyle(.plain)
    }
  }

  private func check(_ target: BotHostTarget) {
    let path = folder.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !path.isEmpty else { return }
    checking = true
    folderError = nil
    Task {
      defer { checking = false }
      do {
        switch try await host.checkBotFolder(hostId: target.hostId, path: path) {
        case .ok(let path, let name):
          let grant = BotGrant.folder(
            hostId: target.hostId, hostName: target.name, path: path, name: name, level: level)
          if !picked.contains(where: { $0.id == grant.id }) { picked.append(grant) }
          folderFor = nil
        case .denied(_, let reason):
          folderError = reason.isEmpty ? String(localized: "This folder can't be added.") : reason
        }
      } catch {
        folderError = host.words(for: error)
      }
    }
  }
}

/// A round pick at a row's end: a ring, or the check on the control blue.
struct BotPickMark: View {
  let on: Bool

  var body: some View {
    Circle()
      .fill(on ? Palette.control : .clear)
      .overlay {
        if on {
          Image(icon: .check).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
        } else {
          Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5)
        }
      }
      .frame(width: 22, height: 22)
      .animation(.snappy(duration: 0.18), value: on)
      .sensoryFeedback(.selection, trigger: on)
      .accessibilityHidden(true)
  }
}

// MARK: - SSH servers

/// The SSH servers a Bot may sign in to, and the record of what ran there.
struct BotServersPage: View {
  let host: HostModel
  let bot: BotView

  @State private var adding = false

  private var online: Bool { host.state.isConnected }

  private var grants: [BotGrant] {
    bot.effectiveGrants.filter { if case .ssh = $0 { true } else { false } }
  }

  var body: some View {
    let grants = grants
    Form {
      Section { BotLead(text: Text("Once added, \(bot.name) can sign in and run any command.")) }
      Section {
        if grants.isEmpty {
          Text("No servers yet").foregroundStyle(Palette.ink3)
        } else {
          ForEach(grants) { grant in row(grant) }
        }
      } footer: {
        FormFootnoteMark {
          Text("Servers Kettu holds on \(host.displayName). Swipe to stop \(bot.name) using one.")
        }
      }
      Section {
        NavigationLink {
          HostSshAuditPage(host: host)
        } label: {
          TwoLineLabel(title: Text("Record"), note: Text("Every command that ran on them"), icon: .history)
        }
      }
    }
    .botPage(Text("SSH servers"), bot: bot, on: host)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          adding = true
        } label: {
          Image(icon: .plus)
        }
        .disabled(!online)
        .accessibilityLabel("Add a server")
      }
    }
    .drawer(isPresented: $adding) {
      BotAddServersDrawer(host: host, name: bot.name, existing: bot.effectiveGrants) { added in
        host.saveBot(bot.id, BotChanges(grants: BotGrant.merging(bot.effectiveGrants, with: added)))
      }
    }
    .task(id: online) { if online { await host.refreshSshServers() } }
  }

  @ViewBuilder private func row(_ grant: BotGrant) -> some View {
    if case .ssh(let id, let name, let level) = grant {
      let server = host.sshServers.first { $0.id == id }
      BotChoiceRow(
        title: Text(verbatim: server?.alias ?? name ?? id),
        // Without the computer's list nothing is known about it, so nothing is said.
        note: server.map { Text(verbatim: $0.endpoint) }
          ?? (host.sshServers.isEmpty ? nil : Text("No longer on \(host.displayName)")),
        icon: .server,
        value: level == .exec ? String(localized: "Full access") : String(localized: "Read only")
      ) {
        [
          .row(String(localized: "Read only"), icon: .eye, on: level == .read, disabled: !online) {
            change(grant.withSshLevel(.read))
          },
          .row(String(localized: "Full access"), icon: .terminal, on: level == .exec, disabled: !online) {
            change(grant.withSshLevel(.exec))
          },
          .line,
          .row(String(localized: "Remove"), icon: .trash, danger: true, disabled: !online) { remove(grant) },
        ]
      }
      .swipeActions(edge: .trailing) {
        Button("Remove", role: .destructive) { remove(grant) }.disabled(!online)
      }
    }
  }

  private func change(_ grant: BotGrant) {
    host.saveBot(bot.id, BotChanges(grants: BotGrant.merging(bot.effectiveGrants, with: [grant])))
  }

  private func remove(_ grant: BotGrant) {
    host.saveBot(bot.id, BotChanges(grants: bot.effectiveGrants.filter { $0.id != grant.id }))
  }
}

/// Picking from the servers Kettu holds on the Bot's computer.
private struct BotAddServersDrawer: View {
  let host: HostModel
  let name: String
  let existing: [BotGrant]
  let add: ([BotGrant]) -> Void

  @Environment(\.putAway) private var putAway
  @State private var picked: Set<String> = []

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Add for \(name)"))
      if host.sshServers.isEmpty {
        ContentUnavailableView(
          "No servers", image: .server, description: Text("Add one under \(host.displayName) in Computers first."))
      } else {
        Form {
          Section {
            ForEach(host.sshServers) { server in row(server) }
          }
        }
        .deskForm()
      }
      if !host.sshServers.isEmpty {
        Button {
          add(
            host.sshServers.filter { picked.contains($0.id) }.map {
              .ssh(serverId: $0.id, name: $0.alias.isEmpty ? $0.endpoint : $0.alias, level: .exec)
            })
          putAway()
        } label: {
          Text(picked.isEmpty ? "Add" : "Add \(picked.count)").monospacedDigit()
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(picked.isEmpty)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
      }
    }
    .drawerHeight(.half(440, tall: 720))
  }

  private func row(_ server: ManagedSshServer) -> some View {
    let already = existing.contains {
      if case .ssh(let id, _, _) = $0 { id == server.id } else { false }
    }
    let on = already || picked.contains(server.id)
    return Button {
      if !picked.insert(server.id).inserted { picked.remove(server.id) }
    } label: {
      HStack(spacing: 12) {
        TwoLineLabel(
          title: Text(verbatim: server.alias.isEmpty ? server.host : server.alias).foregroundStyle(Palette.ink),
          note: Text(
            verbatim: server.tier == .production
              ? "\(server.endpoint) · \(String(localized: "Production"))" : server.endpoint), icon: .server
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        BotPickMark(on: on)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(already)
    .opacity(already ? 0.5 : 1)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

// MARK: - Workspace

/// The Bot's own files, and whether its work shows among the projects' sessions.
struct BotWorkspacePage: View {
  let host: HostModel
  let bot: BotView
  @State private var files: Int?

  var body: some View {
    Form {
      Section {
        NavigationLink(value: AppRoute.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .space))) {
          LabeledContent {
            if let files { Text(files, format: .number) }
          } label: {
            TwoLineLabel(
              title: Text("\(bot.name)’s own files"),
              note: Text("Its chats run in this folder; it needs no grant"), icon: .folder)
          }
        }
      }
      Section {
        Toggle(
          isOn: Binding(
            get: { bot.showsWorkInProjects }, set: { host.saveBot(bot.id, BotChanges(showWorkInProjects: $0)) })
        ) {
          BotRowText(
            Text("Show its work in projects"),
            note: Text("Sessions \(bot.name) starts also show in Sessions, under their project"))
        }
        .disabled(!host.state.isConnected)
      }
    }
    .botPage(Text("Workspace"), bot: bot, on: host)
    .task(id: host.state.isConnected) {
      if let list = try? await host.botSpaceList(bot.id) { files = list.totalFileCount }
    }
  }
}

// MARK: - Places in words and marks

/// How a granted place is written.
@MainActor enum BotPlaces {
  /// The path of a project or folder, short.
  static func path(_ grant: BotGrant) -> String {
    switch grant {
    case .project(_, _, let path, _, _), .folder(_, _, let path, _, _): BotDisplay.compactPath(path)
    default: ""
    }
  }

  static func note(_ grant: BotGrant, on host: HostModel) -> String {
    switch grant {
    case .project(let id, let name, _, _, _): name ?? (id == nil ? host.displayName : id ?? "")
    case .folder(let id, let name, let path, _, _):
      "\(name ?? (id == nil ? host.displayName : id ?? "")) · \(BotDisplay.compactPath(path))"
    case .computer: String(localized: "Whole computer")
    case .ssh(let id, _, _): host.sshServers.first { $0.id == id }?.endpoint ?? id
    case .mcpTool(let server, _, let at):
      if let at, at > 0 {
        "\(server) · \(BotV2Labels.shortRowTime(Double(at)))"
      } else {
        server
      }
    }
  }

  /// A target's computer as the app knows it, or as the target describes it.
  static func info(_ target: BotHostTarget, app: AppModel) -> HostInfo {
    if let id = target.hostId, let known = app.host(id) { return known.info }
    let system = ["darwin": "macOS", "win32": "Windows", "linux": "Linux"][target.platform] ?? target.platform
    return HostInfo(id: target.id, name: target.name, kind: .desktop, system: system, version: "")
  }
}

extension BotGrant {
  /// What a project, folder or computer allows; nil for servers and tools.
  var placeLevel: BotGrantLevel? {
    switch self {
    case .project(_, _, _, _, let level), .folder(_, _, _, _, let level), .computer(_, _, let level): level
    case .ssh, .mcpTool: nil
    }
  }
}

/// A place's mark: the project's own icon or folder on a tile, a computer's system.
struct BotPlaceMark: View {
  let grant: BotGrant
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    switch grant {
    case .project(let id, _, let path, _, _):
      let home = id.flatMap { app.host($0) } ?? host
      BotProjectTile { ProjectIconMark(icon: home.project(path)?.icon, size: 16, fallback: .folder()) }
    case .folder: BotProjectTile { Image(icon: .folderOpen).font(Typography.icon(16)).foregroundStyle(Palette.ink2) }
    case .computer(let id, let name, _):
      if let known = id.map({ app.host($0) }) ?? host {
        HostIcon(known.info, size: 20).foregroundStyle(Palette.iconInk).frame(width: 24)
      } else {
        Image(icon: .computer).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 24)
          .accessibilityLabel(Text(verbatim: name ?? ""))
      }
    case .ssh: Image(icon: .server).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 24)
    case .mcpTool: Image(icon: .mcp).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 24)
    }
  }
}

/// A project's mark on its small white tile (`.pm`).
struct BotProjectTile<Mark: View>: View {
  @ViewBuilder let mark: Mark

  var body: some View {
    mark
      .frame(width: 26, height: 26)
      .background { Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous)) }
      .padding(.leading, -2)
      .accessibilityHidden(true)
  }
}
