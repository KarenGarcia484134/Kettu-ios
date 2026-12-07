import KettuKit
import SwiftUI

/// The sheets the Marketplace's rows and pages open.
enum MarketSheet: Identifiable {
  case connect(CatalogServer?, MarketServer?)
  case install(CatalogServer)
  case installSkill(CatalogSkill)
  /// A Kettu plugin's package, inspected from `source`, with the consent to install it.
  case pluginInstall(PluginSource, title: String)
  /// An update of an installed plugin that asks for more, which waits for the user.
  case pluginUpdate(String)
  case serverAgents(MarketServer)
  case skillAgents(MarketSkill)
  case keys(MarketServer)
  case addSkill
  case addPlugin
  case addWorkflow
  case addServer
  case added(AddedServer)
  case skillFolder
  case communitySkill(CommunityPick)
  case report(listingId: String, name: String)
  case bundle(BundlePlan, kept: MarketServer?)
  case publishFolder
  case publishCheck(path: String, draftId: String?)
  case profile(String)
  case editListing(MineListing)
  case files(MineListing, String)
  /// Importing what discovery found: every row, or the one given.
  case importMcp(String?)
  case terminalOn(String)
  case terminalOff(McpTerminalRow)
  case terminalDrift(McpTerminalRow)
  case terminalRestore(McpTerminalRow)
  /// A library server's tools that changed since the user accepted them.
  case toolReview(serverId: String, title: String)

  var id: String {
    switch self {
    case .connect(let s, let k): "connect:\(s?.id ?? k?.id ?? "")"
    case .install(let s): "install:\(s.id)"
    case .installSkill(let s): "skill:\(s.id)"
    case .pluginInstall(let source, _): "pluginInstall:\(source)"
    case .pluginUpdate(let id): "pluginUpdate:\(id)"
    case .serverAgents(let s): "agents:\(s.id)"
    case .skillAgents(let s): "skillAgents:\(s.id)"
    case .keys(let s): "keys:\(s.id)"
    case .addSkill: "addSkill"
    case .addPlugin: "addPlugin"
    case .addWorkflow: "addWorkflow"
    case .addServer: "addServer"
    case .added(let a): "added:\(a.id)"
    case .skillFolder: "skillFolder"
    case .communitySkill(let p): "communitySkill:\(p.id)"
    case .report(let id, _): "report:\(id)"
    case .bundle(let plan, _): "bundle:\(plan.token ?? plan.name)"
    case .publishFolder: "publishFolder"
    case .publishCheck(let path, let draft): "publishCheck:\(path):\(draft ?? "")"
    case .profile: "profile"
    case .editListing(let l): "editListing:\(l.id)"
    case .files(let l, let v): "files:\(l.id)@\(v)"
    case .importMcp(let row): "importMcp:\(row ?? "")"
    case .terminalOn(let target): "terminalOn:\(target)"
    case .terminalOff(let row): "terminalOff:\(row.target)"
    case .terminalDrift(let row): "terminalDrift:\(row.target)"
    case .terminalRestore(let row): "terminalRestore:\(row.target)"
    case .toolReview(let id, _): "toolReview:\(id)"
    }
  }

  /// One of the MCP library's own sheets.
  var mcp: Bool {
    switch self {
    case .addServer, .importMcp, .terminalOn, .terminalOff, .terminalDrift, .terminalRestore, .toolReview: true
    default: false
    }
  }

  /// A sheet that takes the whole height: a form, a folder browser or a page of its own.
  var tall: Bool {
    switch self {
    case .addServer, .skillFolder, .bundle, .pluginInstall, .pluginUpdate, .publishFolder, .publishCheck, .editListing,
      .files, .importMcp, .terminalOn, .terminalOff, .terminalDrift, .terminalRestore, .toolReview:
      true
    default: false
    }
  }
}

/// A computer's Marketplace, reached from its page: the line under the title is that computer,
/// since everything installs there.
struct MarketplaceView: View {
  @Environment(AppModel.self) private var app
  @State private var hostId: String
  private let tab: MarketTab

  init(hostId: String, tab: MarketTab = .all) {
    _hostId = State(initialValue: hostId)
    self.tab = tab
  }

  var body: some View {
    if let host = app.host(hostId) {
      MarketplacePage(host: host, hostId: $hostId, tab: tab).id(host.id)
    }
  }
}

/// Marketplace 主容器：顶栏主机切换、三空间（Discover / Installed / Published）分段切换与原生添加菜单。
private struct MarketplacePage: View {
  let host: HostModel
  @Binding var hostId: String
  @Environment(AppModel.self) private var app
  @State private var model: MarketplaceModel
  @State private var sheet: MarketSheet?
  /// The sheet that follows the one closing, such as a server's sign-in after Add.
  @State private var nextSheet: MarketSheet?
  /// A library server's page opened at launch in a Debug build.
  @State private var launchServer: String?

  init(host: HostModel, hostId: Binding<String>, tab: MarketTab) {
    self.host = host
    _hostId = hostId
    let model = MarketplaceModel(host: host)
    model.apply(tab)
    _model = State(initialValue: model)
  }

  private var library: WorkflowLibrary { WorkflowLibrary.of(host) }

  var body: some View {
    ScrollViewReader { reader in
      Form {
        Section {
          MarketTop(model: model)
        }
        MarketFinishingBanners(model: model)
        if !host.state.isConnected {
          Section {
            MarketNote(text: Text("\(host.displayName) is offline. The Marketplace shows once it is back."))
              .padding(.top, 14)
          }
        } else {
          switch model.space {
          case .discover:
            MarketDiscoverContent(model: model, library: library, sheet: $sheet)
          case .installed:
            InstalledList(model: model, sheet: $sheet)
          case .published:
            PublishedSections(model: model, sheet: $sheet)
          }
        }
      }
      #if DEBUG
        .task(id: host.state.isConnected) {
          guard host.state.isConnected, let anchor = McpLaunch.scroll else { return }
          try? await Task.sleep(for: .seconds(2))
          reader.scrollTo(anchor, anchor: .top)
        }
      #endif
    }
    .deskForm()
    .contentMargins(.top, -11, for: .scrollContent)
    .scrollDismissesKeyboard(.immediately)
    .navigationTitle(Text("Marketplace"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .principal) {
        MarketHostPicker(host: host, hosts: app.hosts, hostId: $hostId)
      }
      ToolbarItem(placement: .topBarTrailing) {
        if model.space == .published {
          PublishMenu(model: model, sheet: $sheet)
        } else {
          MarketAddToolbarMenu(host: host, sheet: $sheet)
        }
      }
    }
    .sheet(item: $sheet) {
      if let next = nextSheet {
        nextSheet = nil
        sheet = next
      }
    } content: {
      MarketSheetView(model: model, sheet: $0) { nextSheet = $0 }
    }
    .overlay(alignment: .bottom) {
      if let toast = model.toast, sheet == nil {
        MarketToastView(toast: toast) { model.toast = nil }
          .padding(.bottom, 8)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .id(toast.id)
      }
    }
    .animation(.snappy, value: model.toast)
    .animation(.snappy, value: model.finishingOnComputer)
    .refreshable { await model.refresh() }
    .task(id: host.state.isConnected) {
      guard host.state.isConnected else { return }
      host.admin.start()
      await model.open()
    }
    .task(id: "\(model.query)/\(model.space)/\(model.discoverFilter)") { await model.find() }
    .task(id: "\(model.communityScope())/\(model.space)/\(host.state.isConnected)") {
      guard host.state.isConnected, model.space == .discover else { return }
      let scope = model.communityScope()
      if scope.query != nil { try? await Task.sleep(for: .milliseconds(350)) }
      guard !Task.isCancelled else { return }
      await model.loadCommunity(scope)
    }
    .task { await library.follow() }
    .task(id: host.id) { await McpLibrary.of(host).follow() }
    .task { await model.kettuPlugins.follow() }
    #if DEBUG
      .navigationDestination(item: $launchServer) { McpServerPage(model: model, serverId: $0) }
      .task(id: host.state.isConnected) {
        guard host.state.isConnected,
          UserDefaults.standard.string(forKey: "KettuMcpServer") != nil
            || UserDefaults.standard.string(forKey: "KettuMcpSheet") != nil
        else { return }
        for _ in 0..<40 where model.kept == nil || McpLibrary.of(host).terminal == nil {
          try? await Task.sleep(for: .milliseconds(250))
        }
        try? await Task.sleep(for: .seconds(2))
        if let name = McpLaunch.server {
          launchServer = model.kept?.mcp.first { $0.name == name || $0.title == name }?.id
        } else if let next = McpLaunch.sheet(in: model) {
          sheet = next
        }
      }
    #endif
  }
}

// MARK: 顶栏控件

/// 顶栏主机切换器：多主机时展示显性下拉菜单，单主机也保持清晰的目标电脑标示。
private struct MarketHostPicker: View {
  let host: HostModel
  let hosts: [HostModel]
  @Binding var hostId: String

  var body: some View {
    if hosts.count > 1 {
      Menu {
        ForEach(hosts) { item in
          Button {
            hostId = item.id
          } label: {
            Text(item.displayName)
            Text(item.state.isConnected ? String(localized: "Online") : String(localized: "Offline"))
            Image(host: item.info)
          }
        }
      } label: {
        titleLabel(showChevron: true)
      }
      .accessibilityLabel(Text("Marketplace on \(host.displayName)"))
    } else {
      titleLabel(showChevron: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Marketplace on \(host.displayName)"))
    }
  }

  private func titleLabel(showChevron: Bool) -> some View {
    VStack(spacing: 1) {
      Text("Marketplace").font(Typography.navTitle).foregroundStyle(Palette.ink)
      HStack(spacing: 4) {
        HostIcon(host.info, size: 11, relativeTo: .caption)
        Text(verbatim: host.displayName).lineLimit(1)
        if showChevron {
          Image(icon: .chevronDown).font(Typography.icon(11))
        }
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
    }
    .frame(maxWidth: 220)
  }
}

/// 顶栏 `+` 添加按钮：采用 iOS 系统原生 Menu，替代手画浮层卡片。
private struct MarketAddToolbarMenu: View {
  let host: HostModel
  @Binding var sheet: MarketSheet?

  var body: some View {
    Menu {
      Button {
        sheet = .addServer
      } label: {
        Label {
          Text("An MCP server…")
          Text("A URL, or a command on \(host.displayName)")
        } icon: {
          Image(icon: MarketTileArt.server)
        }
      }
      Button {
        sheet = .skillFolder
      } label: {
        Label {
          Text("A skill from a folder…")
          Text("A SKILL.md folder on \(host.displayName)")
        } icon: {
          Image(icon: .folder)
        }
      }
      Button {
        sheet = .addSkill
      } label: {
        Label {
          Text("A skill from GitHub…")
          Text("A repository, or a folder in one")
        } icon: {
          Image(icon: .github)
        }
      }
      Button {
        sheet = .addPlugin
      } label: {
        Label {
          Text("A plugin from GitHub…")
          Text("A repository, or a folder in one")
        } icon: {
          Image(icon: MarketTileArt.plugin)
        }
      }
      Divider()
      Button {
        sheet = .addWorkflow
      } label: {
        Label {
          Text("A workflow someone shared…")
          Text("A GitHub file URL, or a .yaml file")
        } icon: {
          Image(icon: MarketTileArt.workflow)
        }
      }
    } label: {
      Image(icon: .plus)
    }
    .menuOrder(.fixed)
    .disabled(!host.state.isConnected)
    .accessibilityLabel("Add your own")
  }
}

/// 待在电脑端浏览器完成 OAuth 登录的提醒条。
private struct MarketFinishingBanners: View {
  let model: MarketplaceModel

  var body: some View {
    ForEach(model.finishingOnComputer, id: \.self) { id in
      Section {
        Banner(tone: .warn, icon: .alert) {
          Text(
            "\(Text(verbatim: model.keptServer(id)?.title ?? id).fontWeight(.medium)) finishes in a browser on \(model.host.displayName). Not connected yet."
          )
        }
        .padding(.top, -8)
        .formBareRow()
      }
    }
  }
}

// MARK: 顶部分段与筛选

/// 顶层三空间切换（Discover / Installed / Published）、搜索栏与空间内二级胶囊筛选栏。
private struct MarketTop: View {
  @Bindable var model: MarketplaceModel

  var body: some View {
    VStack(spacing: 10) {
      Segmented(selection: $model.space, options: model.spaces) { space in
        spaceLabel(space)
      }
      .padding(.horizontal, 16)
      .accessibilityLabel(Text("Marketplace spaces"))

      SearchField(prompt: Text(prompt), text: $model.query, desk: true)
        .submitLabel(.search)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .padding(.horizontal, 16)

      if model.space == .discover {
        MarketDiscoverFilterBar(model: model)
      } else if model.space == .installed {
        MarketInstalledFilterBar(model: model)
      }
    }
    .marketEdgeRow()
  }

  private func spaceLabel(_ space: MarketSpace) -> Text {
    if space == .installed, model.installedAttentionCount > 0 {
      return Text(space.name) + Text(verbatim: " ")
        + Text(verbatim: "\(model.installedAttentionCount)").foregroundStyle(Palette.warning)
    }
    return Text(space.name)
  }

  private var prompt: String {
    switch model.space {
    case .discover: String(localized: "Search the Marketplace")
    case .installed: String(localized: "Search what’s installed")
    case .published: String(localized: "Search what you published")
    }
  }
}

/// Discover 空间二级筛选胶囊行：All / Plugins / Skills / MCP / Workflows + 原生排序菜单 + 已选过滤标签清除。
private struct MarketDiscoverFilterBar: View {
  @Bindable var model: MarketplaceModel

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(DiscoverFilter.allCases, id: \.self) { filter in
          FilterChip(title: Text(filter.name), on: model.discoverFilter == filter, desk: true) {
            model.discoverFilter = filter
          }
        }
        MarketSortMenu(sort: $model.discoverSort)
        if let publisher = model.discoverPublisher {
          FilterChip(title: Text(verbatim: "@\(publisher)"), icon: .close, on: true, desk: true) {
            model.discoverPublisher = nil
          }
        }
        if let category = model.discoverCategory {
          FilterChip(title: Text(verbatim: MarketText.title(category)), icon: .close, on: true, desk: true) {
            model.discoverCategory = nil
          }
        }
      }
      .padding(.horizontal, 16)
    }
    .sensoryFeedback(.selection, trigger: model.discoverFilter)
  }
}

/// 原生排序下拉菜单（Popular / Recent / Official）。
private struct MarketSortMenu: View {
  @Binding var sort: MarketDirectorySort

  var body: some View {
    Menu {
      Picker(String(localized: "Sort"), selection: $sort) {
        Text("Popular").tag(MarketDirectorySort.popular)
        Text("Recent").tag(MarketDirectorySort.recent)
        Text("Official").tag(MarketDirectorySort.official)
      }
    } label: {
      HStack(spacing: 4) {
        Image(icon: .sort).font(Typography.icon(13))
        Text(sortTitle).lineLimit(1)
        Image(icon: .chevronDown).font(Typography.icon(11))
      }
      .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
      .foregroundStyle(sort == .popular ? Palette.ink2 : Palette.primaryInk)
      .padding(.horizontal, 11)
      .frame(minHeight: 32)
      .background(sort == .popular ? Palette.selected : Palette.primaryBg, in: Capsule())
    }
    .menuOrder(.fixed)
    .accessibilityLabel(Text("Sort directory"))
  }

  private var sortTitle: LocalizedStringKey {
    switch sort {
    case .popular: "Popular"
    case .recent: "Recent"
    case .official: "Official"
    }
  }
}

/// Installed 空间二级筛选胶囊行：Overview / Plugins / MCP / Skills / Workflows。
private struct MarketInstalledFilterBar: View {
  @Bindable var model: MarketplaceModel

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(InstalledFilter.allCases, id: \.self) { filter in
          FilterChip(title: Text(filter.name), on: model.installedFilter == filter, desk: true) {
            model.installedFilter = filter
          }
        }
      }
      .padding(.horizontal, 16)
    }
    .sensoryFeedback(.selection, trigger: model.installedFilter)
  }
}

extension View {
  /// A row across the page's whole width, such as a row of chips or cards that scrolls sideways.
  func marketEdgeRow() -> some View {
    frame(maxWidth: .infinity)
      .listRowBackground(Color.clear)
      .listRowInsets(EdgeInsets())
      .listRowSeparator(.hidden)
      .containerValue(\.formBare, true)
  }
}

// MARK: Discover 安静单列平铺内容

/// Discover 空间主体内容：统一为安静单列平铺列表，移除大卡片与跨 Tab 越界发现横幅。
private struct MarketDiscoverContent: View {
  let model: MarketplaceModel
  let library: WorkflowLibrary
  @Binding var sheet: MarketSheet?
  @State private var expanded: Set<String> = []

  private static let shown = 4

  var body: some View {
    if model.discoverFilter == .plugins, !model.kettuPlugins.supported {
      Section {
        MarketNote(text: Text(verbatim: PluginsUnavailable.message)).padding(.top, 4)
      }
    } else {
      directorySections
    }
  }

  @ViewBuilder private var directorySections: some View {
    let scope = model.communityScope()
    let sections = MarketSections.of(model, filter: model.discoverFilter)
    let community = model.communityPages[scope]

    if let note = sourceNote {
      Section {
        MarketNote(text: Text(note)).padding(.top, 4)
      }
    }

    if model.discoverFilter == .workflows {
      DiscoverWorkflowSections(model: model, library: library, scope: scope, sheet: $sheet)
    } else {
      let emptyLocal = sections.allSatisfy { $0.items.isEmpty }
      let emptyCommunity = (community?.items.isEmpty ?? true) && (community?.yours.isEmpty ?? true)
      if emptyLocal && emptyCommunity {
        Section {
          if isLoading || community?.read != true {
            FormLoadingRow().padding(.vertical, 40).formBareRow()
          } else {
            ContentUnavailableView(
              "Nothing found", image: .search,
              description: Text(emptyDescription)
            )
            .formBareRow()
          }
        }
      }

      // 云端社区条目（支持官方、插件、Skills、MCP、Workflows 与未登录只读浏览）
      CommunitySections(model: model, scope: scope, sheet: $sheet)

      // 目录分组统一单列平铺，不再使用横向大卡片
      ForEach(sections) { section in
        if !section.items.isEmpty {
          let open = expanded.contains(section.id)
          Section {
            ForEach(open ? section.items : Array(section.items.prefix(Self.shown))) { item in
              MarketItemRow(model: model, item: item, sheet: $sheet)
            }
            if !open && section.items.count > Self.shown {
              more(section)
            }
          } header: {
            MarketCountHeader(title: Text(verbatim: section.title), count: section.items.count)
          }
        }
      }
    }
  }

  private var emptyDescription: String {
    if !model.query.isEmpty {
      return String(localized: "Nothing matches “\(model.query)”.")
    }
    if model.discoverFilter == .plugins {
      return String(localized: "A Kettu plugin works on every agent you run. Add one from GitHub with +.")
    }
    return String(localized: "Nothing is listed here yet.")
  }

  private var isLoading: Bool {
    (model.catalog == nil && model.catalogError == nil) || (model.skills == nil && model.skillsError == nil)
      || model.searching
  }

  private var sourceNote: String? {
    let notes = [
      model.catalogError.map { String(localized: "Couldn't reach the MCP Registry: \($0)") },
      model.catalog?.error.map { _ in
        String(localized: "The MCP Registry couldn't be reached, so the catalog may be out of date.")
      },
      model.skillsError.map { String(localized: "Couldn't read the skills catalog: \($0)") },
    ]
    let found = notes.compactMap(\.self)
    return found.isEmpty ? nil : found.joined(separator: " ")
  }

  private func more(_ section: MarketSection) -> some View {
    let rest = Array(section.items.dropFirst(Self.shown))
    return MarketFold(
      tiles: rest.prefix(3).map { model.art($0) },
      texts: MarketFold.words(rest.prefix(2).map(\.title), total: rest.count)
    ) {
      withAnimation(.snappy) { _ = expanded.insert(section.id) }
    }
  }
}

/// Discover › Workflows 视图：展示官方精选与公开社区 Workflow，本机库归属 Installed › Workflows。
private struct DiscoverWorkflowSections: View {
  let model: MarketplaceModel
  let library: WorkflowLibrary
  let scope: CommunityScope
  @Binding var sheet: MarketSheet?

  var body: some View {
    let needle = model.query.trimmingCharacters(in: .whitespaces).lowercased()
    let official = library.entries.filter { entry in
      guard entry.group == .official else { return false }
      if needle.isEmpty { return true }
      return [entry.shownName, entry.name, entry.shownDescription ?? "", entry.workflow?.stepChain ?? ""]
        .joined(separator: " ").lowercased().contains(needle)
    }
    if !official.isEmpty {
      Section {
        ForEach(official) { entry in
          NavigationLink(value: AppRoute.workflow(hostId: library.host.id, workflowId: entry.id)) {
            WorkflowRow(entry: entry, host: library.host)
          }
          .marketRowInsets()
        }
      } header: {
        MarketCountHeader(title: Text("Official workflows"), count: official.count)
      }
    }
    CommunitySections(model: model, scope: scope, sheet: $sheet)
  }
}

/// A directory row: its tile, name, facts and description, opening its page, with what installs
/// it at its end.
struct MarketItemRow: View {
  let model: MarketplaceModel
  let item: MarketItem
  @Binding var sheet: MarketSheet?

  var body: some View {
    NavigationLink {
      MarketItemPage(model: model, item: item)
    } label: {
      MarketRow(tile: MarketTile(art: model.art(item), size: .list), title: item.title, description: item.line) {
        MarketFacts(kind: MarketKind.of(item), parts: model.facts(item))
      } trailing: {
        MarketRowAction(model: model, item: item, sheet: $sheet)
      }
    }
    .navigationLinkIndicatorVisibility(.hidden)
    .marketRowInsets()
    .task {
      if let url = model.siteURL(item) { await SiteIcons.shared.load([url]) }
    }
  }
}

/// What ends a directory row: Install, Connect, Set up or Reconnect, the installed mark once it
/// is here (matching by id or MCP fingerprint), or Kettu's 3x3 DotMatrix while changing.
struct MarketRowAction: View {
  let model: MarketplaceModel
  let item: MarketItem
  @Binding var sheet: MarketSheet?

  var body: some View {
    if model.busy.contains(busyKey) {
      DotMatrix(phase: .chase, size: 16, tint: Palette.ink3).frame(width: 30, height: 30)
    } else {
      switch item {
      case .server(let server):
        if let kept = model.keptServer(matching: server) {
          keptAction(kept)
        } else if server.spec.oauthFlow != nil {
          Button("Connect") { sheet = model.connect(server) }.marketAction()
        } else if !server.spec.inputs.isEmpty {
          Button("Set up") { sheet = .install(server) }.marketAction()
        } else {
          Button("Install") { sheet = .install(server) }.marketAction()
        }
      case .kept(let kept): keptAction(kept)
      case .skill(let skill):
        if model.keptSkill(skill.id) != nil {
          MarketDone()
        } else {
          Button("Install") { sheet = .installSkill(skill) }.marketAction()
        }
      case .keptSkill: MarketDone()
      }
    }
  }

  @ViewBuilder private func keptAction(_ kept: MarketServer) -> some View {
    if kept.spec.oauthFlow != nil, case .needsReconnect? = model.connections[kept.id] {
      Button("Reconnect") { sheet = .connect(nil, kept) }.marketAction()
    } else {
      MarketDone()
    }
  }

  private var busyKey: String {
    switch item {
    case .server(let s): s.id
    case .kept(let s): s.id
    case .skill(let s): "skill:\(s.id)"
    case .keptSkill(let s): "skill:\(s.id)"
    }
  }
}

// MARK: Sections

struct MarketSection: Identifiable {
  let id: String
  let title: String
  var note: String?
  let items: [MarketItem]
}

/// Discover 目录的分组构造器：全部使用单列平铺行，移除横向大卡片和特定厂商硬编码专区。
enum MarketSections {
  @MainActor static func of(_ model: MarketplaceModel, filter: DiscoverFilter) -> [MarketSection] {
    let query = model.query.trimmingCharacters(in: .whitespaces)
    if !query.isEmpty { return found(model, filter: filter, query: query) }
    switch filter {
    case .all: return all(model)
    case .plugins, .workflows: return []
    case .skills: return skills(model)
    case .mcp: return mcp(model, skip: nil)
    }
  }

  @MainActor private static func matchesMeta(category: String?, publisher: String?, model: MarketplaceModel) -> Bool {
    if let wantCategory = model.discoverCategory,
      category?.caseInsensitiveCompare(wantCategory) != .orderedSame
    {
      return false
    }
    if let wantPublisher = model.discoverPublisher,
      publisher?.localizedCaseInsensitiveContains(wantPublisher) != true
    {
      return false
    }
    return true
  }

  private static func sectionTitle(_ id: String) -> String {
    switch id {
    case "featured": String(localized: "Popular MCP servers")
    case "development": String(localized: "Developer tools")
    case "data": String(localized: "Data")
    case "productivity": String(localized: "Productivity")
    case "design": String(localized: "Design")
    default: String(localized: "More servers")
    }
  }

  @MainActor private static func mcp(_ model: MarketplaceModel, skip: String?) -> [MarketSection] {
    (model.catalog?.sections ?? []).filter { $0.id != skip }.compactMap { section in
      var items = section.items.filter {
        matchesMeta(category: $0.category, publisher: $0.publisher, model: model)
      }
      if model.discoverSort == .official {
        items.sort { $0.official && !$1.official }
      }
      guard !items.isEmpty else { return nil }
      return MarketSection(id: "mcp-\(section.id)", title: sectionTitle(section.id), items: items.map(MarketItem.server))
    }
  }

  @MainActor private static func all(_ model: MarketplaceModel) -> [MarketSection] {
    var result: [MarketSection] = []
    let catalogSkills = (model.skills?.catalog ?? []).filter {
      matchesMeta(category: $0.category, publisher: $0.publisher, model: model)
    }
    if !catalogSkills.isEmpty {
      let ordered =
        model.discoverSort == .official
        ? catalogSkills.sorted { $0.isOfficial && !$1.isOfficial }
        : catalogSkills
      result.append(
        MarketSection(id: "catalog-skills", title: String(localized: "Skills"), items: ordered.map(MarketItem.skill)))
    }
    result += mcp(model, skip: nil)
    return result
  }

  @MainActor private static func skills(_ model: MarketplaceModel) -> [MarketSection] {
    var order: [String] = []
    var groups: [String: [CatalogSkill]] = [:]
    for skill in model.skills?.catalog ?? []
    where matchesMeta(category: skill.category, publisher: skill.publisher, model: model) {
      if groups[skill.publisher] == nil { order.append(skill.publisher) }
      groups[skill.publisher, default: []].append(skill)
    }
    let official = { (publisher: String) in groups[publisher]?.contains(where: \.isOfficial) == true }
    return order.enumerated().sorted { a, b in
      official(a.element) != official(b.element) ? official(a.element) : a.offset < b.offset
    }
    .map { _, publisher in
      MarketSection(
        id: "publisher-\(publisher)", title: String(localized: "From \(publisher)"),
        items: (groups[publisher] ?? []).map(MarketItem.skill))
    }
  }

  @MainActor private static func found(_ model: MarketplaceModel, filter: DiscoverFilter, query: String)
    -> [MarketSection]
  {
    let needle = query.lowercased()
    func matches(_ parts: [String?]) -> Bool {
      parts.compactMap(\.self).joined(separator: " ").lowercased().contains(needle)
    }
    var sections: [MarketSection] = []
    if filter == .all || filter == .skills {
      let items = (model.skills?.catalog ?? []).filter {
        matchesMeta(category: $0.category, publisher: $0.publisher, model: model)
          && matches([$0.name, $0.publisher, $0.description, $0.category] + ($0.tags ?? []))
      }
      if !items.isEmpty {
        sections.append(
          MarketSection(id: "found-skills", title: String(localized: "Skills"), items: items.map(MarketItem.skill)))
      }
    }
    if filter == .all || filter == .mcp {
      if let search = model.search, query.count >= 3 {
        let items = search.items.filter { matchesMeta(category: $0.category, publisher: $0.publisher, model: model) }
        if !items.isEmpty {
          sections.append(
            MarketSection(
              id: "found-registry", title: String(localized: "From the MCP Registry"),
              items: items.map(MarketItem.server)))
        }
      } else {
        var seen: Set<String> = []
        let servers = (model.catalog?.sections ?? []).flatMap(\.items).filter { seen.insert($0.id).inserted }
        let items = servers.filter {
          matchesMeta(category: $0.category, publisher: $0.publisher, model: model)
            && matches([$0.title, $0.publisher, $0.description, $0.id, $0.category] + ($0.tags ?? []))
        }
        if !items.isEmpty {
          sections.append(
            MarketSection(
              id: "found-mcp", title: String(localized: "MCP servers"), items: items.map(MarketItem.server)))
        }
      }
    }
    return sections
  }
}
