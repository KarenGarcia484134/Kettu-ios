import KettuKit
import SwiftUI

/// A row of Home's Projects: a project on a computer, or the computer's sessions started without
/// one, with its parents the latest first.
struct HomeProject: Identifiable, Equatable {
  let host: HostModel
  /// Nil for No project.
  let project: Project?
  let nodes: [HomeNode]

  var id: String { "\(host.id)/\(project?.path ?? ":none")" }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.host === rhs.host && lhs.project == rhs.project && lhs.nodes == rhs.nodes
  }

  /// 生成单台主机的项目行：若有无项目会话则将 `No project` 放在该机首位，随后按主机保存的顺序排列项目。
  static func rows(for host: HostModel) -> [HomeProject] {
    let activeProjects = host.projects.filter { $0.archivedAt == nil }
    let activePaths = Set(activeProjects.map(\.path))
    var folderToOwner: [String: String] = [:]
    for project in activeProjects {
      if folderToOwner[project.path] == nil { folderToOwner[project.path] = project.path }
      for folder in project.folders ?? [] where folderToOwner[folder] == nil {
        folderToOwner[folder] = project.path
      }
    }
    var byPath: [String: [HomeNode]] = [:]
    var scratch: [HomeNode] = []
    for node in host.homeTree {
      if node.scratch {
        scratch.append(node)
      } else {
        let owner =
          folderToOwner[node.projectPath]
          ?? (node.session?.projectOwner.flatMap { activePaths.contains($0) ? $0 : nil })
          ?? node.projectPath
        byPath[owner, default: []].append(node)
      }
    }
    var out: [HomeProject] = []
    if !scratch.isEmpty {
      out.append(HomeProject(host: host, project: nil, nodes: scratch.sorted(by: latestFirst)))
    }
    for project in activeProjects {
      let nodes = (byPath[project.path] ?? []).sorted(by: latestFirst)
      out.append(HomeProject(host: host, project: project, nodes: nodes))
    }
    return out
  }

  /// No project first, one for each computer that has such sessions, then each computer's
  /// projects in the order it keeps, the computers in this iPhone's order. Archived projects are
  /// left out; a pinned one keeps its place, as the phone pins none.
  static func rows(_ hosts: [HostModel]) -> [HomeProject] {
    var loose: [HomeProject] = []
    var placed: [HomeProject] = []
    for host in hosts {
      for item in rows(for: host) {
        if item.project == nil { loose.append(item) } else { placed.append(item) }
      }
    }
    return loose + placed
  }

  private static func latestFirst(_ a: HomeNode, _ b: HomeNode) -> Bool {
    a.updatedAt != b.updatedAt ? a.updatedAt > b.updatedAt : a.id < b.id
  }

  var name: Text { project.map { Text(verbatim: $0.name) } ?? Text("No project") }

  /// 用于排序比较的纯文本名称（无项目返回空串，由 `isNoProject` 决定归位）。
  var sortName: String { project?.name ?? "" }

  /// 是否尚无任何会话（用于「显示/隐藏无会话项目」过滤）。
  var isEmptyProject: Bool { project != nil && nodes.isEmpty }

  /// 构造供 `HomeProjectSorter` 使用的轻量排序描述符。
  var sortable: HomeSortableProject {
    HomeSortableProject(id: id, isNoProject: project == nil, name: sortName, updatedAt: updatedAt)
  }

  /// 当前项目下等待用户响应的请求数量（供折叠后的主机分组头聚合摘要）。
  var waitingCount: Int {
    guard case .waiting(let waitingNodes) = line else { return 0 }
    return waitingNodes.reduce(0) { $0 + max(1, $1.requests) }
  }

  /// 当前项目下正在运行的会话/任务数量（供折叠后的主机分组头聚合摘要）。
  var runningCount: Int {
    guard case .running(let runningNodes) = line else { return 0 }
    return runningNodes.count
  }

  /// 展开树模式下在 `HomeFolds` 中使用的项目折叠键。
  var foldKey: String {
    homeProjectFoldKey(hostId: host.id, projectPath: project?.path)
  }

  /// 当前项目下是否存在等待审批或运行中的活跃会话/任务（用于默认展开判定与保活）。
  var hasActiveAttention: Bool {
    nodes.contains { $0.needsYou || HomeGroup($0) == .running }
  }

  /// 展开树折叠态使用的独立待审批请求计数。
  var treeWaitingCount: Int {
    nodes.filter(\.needsYou).reduce(0) { $0 + max(1, $1.requests) }
  }

  /// 展开树折叠态使用的独立运行中会话/任务计数（不受待审批优先级遮蔽）。
  var treeRunningCount: Int {
    nodes.count { HomeGroup($0) == .running }
  }

  /// 供 `HomeTreeExpansion.resolve` 使用的轻量元数据。
  var treeMeta: HomeTreeProjectMeta {
    HomeTreeProjectMeta(id: foldKey, isEmpty: nodes.isEmpty, hasActiveAttention: hasActiveAttention)
  }

  /// 按项目在桌面端保存的会话排序规则（置顶优先，其余遵循 `sessionSort`/`sessionOrder`）排列后的全部根会话。
  var orderedTreeNodes: [HomeNode] {
    let sort = (project == nil ? host.noProject?.sessionSort : project?.sessionSort) ?? .activity
    let order = project == nil ? host.noProject?.sessionOrder : project?.sessionOrder
    let groups = ProjectSessionOrder.groups(
      nodes,
      sort: sort,
      order: order,
      pinnedSort: host.noProject?.pinnedSessionSort ?? .pin,
      pinnedOrder: host.noProject?.pinnedSessionOrder
    )
    return groups.flatMap(\.nodes)
  }

  /// 展开树实际展示的子会话列表：严格按 `ProjectSessionOrder` 排序后应用 5 条截断与活跃保活。
  var visibleTreeNodes: [HomeNode] {
    HomeTreeSessionLimiter.limit(orderedTreeNodes) { node in
      node.needsYou || HomeGroup(node) == .running
    }
  }

  /// 打开该项目的项目会话页（无项目会话则进入无项目页）。
  @MainActor func openProjectPage(in app: AppModel) {
    if let project {
      app.open(.project(hostId: host.id, path: project.path))
    } else {
      app.open(.noProject(hostId: host.id))
    }
  }

  /// 预选当前主机与项目进入新建会话页。
  @MainActor func startNewSession(in app: AppModel) {
    app.startNewSession(
      NewSessionTarget(hostId: host.id, projectPath: project?.path, noProject: project == nil))
  }

  /// 将该项目下全部未读会话与任务标为已读。
  @MainActor func markAllRead() {
    let host = host
    for summary in unreadSessions { host.markUnread(summary.id, false) }
    for task in unreadTasks {
      Task {
        do { _ = try await host.client.updateTask(task.id, unread: false) } catch {
          host.actionError = host.words(for: error)
        }
      }
    }
  }

  /// 从主机移除该项目（仅从列表移除，不删除磁盘目录）。
  @MainActor func removeProject() {
    guard let project else { return }
    let host = host
    Task {
      do { try await host.client.removeProject(project.path) } catch { host.actionError = host.words(for: error) }
    }
  }

  /// Its latest activity: its latest parent's, else when the project was last opened.
  var updatedAt: Double { nodes.first?.updatedAt ?? project?.lastOpenedAt ?? 0 }

  /// What its second line says, the most pressing first: what waits for the user, what runs, a
  /// turn a plan limit or an error stopped, what the user has not seen, else the latest.
  enum Line: Equatable {
    case waiting([HomeNode])
    case running([HomeNode])
    case stopped(HomeNode, SessionSummary)
    case unread(HomeNode)
    case latest(HomeNode)
    case empty
  }

  var line: Line {
    let waiting = nodes.filter(\.needsYou)
    if !waiting.isEmpty { return .waiting(waiting) }
    let running = nodes.filter { HomeGroup($0) == .running }
    if !running.isEmpty { return .running(running) }
    if let (node, summary) = stopped { return .stopped(node, summary) }
    if let unread = nodes.first(where: \.unseen) { return .unread(unread) }
    return nodes.first.map(Line.latest) ?? .empty
  }

  /// The latest parent a plan limit or an error stopped, while it is the latest here or the user
  /// has not looked at it since.
  private var stopped: (HomeNode, SessionSummary)? {
    for (index, node) in nodes.enumerated() {
      guard let summary = node.session else { continue }
      switch RowEnding(summary) {
      case .limit?, .failed?:
        if index == 0 || summary.attention != .none { return (node, summary) }
      default: continue
      }
    }
    return nil
  }

  /// The one session whose running turn the line names, for its plan.
  var runningSession: SessionSummary? {
    guard case .running(let nodes) = line, nodes.count == 1 else { return nil }
    return nodes[0].runningSession
  }

  /// Its sessions and tasks the user has not seen, sub-sessions included.
  var unreadSessions: [SessionSummary] {
    nodes.flatMap { node in
      ([node.session].compactMap { $0 } + node.children.compactMap(\.session)).filter { $0.attention == .unread }
    }
  }

  var unreadTasks: [TaskSummary] { nodes.compactMap(\.task).filter(\.unread) }

  var hasUnread: Bool { !unreadSessions.isEmpty || !unreadTasks.isEmpty }

  /// The session whose panel opens its files, changes and artifacts: the latest that works in the
  /// project's own folder, else the latest.
  var panelSession: SessionSummary? {
    let sessions = nodes.lazy.compactMap(\.session)
    return sessions.first { $0.worktree == nil } ?? sessions.first
  }
}

extension HomeNode {
  var title: String { session?.shownTitle ?? task?.title ?? "" }

  /// The title of what waits for the user: the parent's own, else the child's that asks.
  var waitingTitle: String {
    if ownWaits { return title }
    return askingChild?.session?.shownTitle ?? title
  }

  /// The session whose turn runs here: its own, else the first child's.
  var runningSession: SessionSummary? {
    if let session, session.working { return session }
    return children.first(where: \.running)?.session ?? session
  }

  /// Done and not seen yet.
  var unseen: Bool { session?.attention == .unread || task?.unread == true }
}

/// A project's mark on the tile Home leads its row with: its own icon, else the app's two blue
/// folder, with a branch for a Git repository; No project's folder is dashed.
struct ProjectTile: View {
  let project: Project?

  var body: some View {
    MarkTile(size: .small, white: true) {
      if let project {
        ProjectIconMark(
          icon: project.icon, size: 17, fallback: .folder(repo: project.isRepository), dynamicType: false)
      } else {
        DashedFolder()
      }
    }
  }
}

/// A project on Home, two lines high whatever happens in it: the tile, the name and its latest
/// activity, then one line of its state, with the computer at the end when several are shown.
/// A tap opens the project, a long press shows its latest sessions with what can be done to it,
/// and a swipe marks it read.
struct HomeProjectRow: View, Equatable {
  let item: HomeProject
  /// The running turn the line names, from its session.
  let run: RunLine?
  /// Several computers are shown, so an offline one's projects say so.
  let several: Bool
  /// 是否在第二行末尾展示机器胶囊（平铺多机时开启；按电脑分组或单机时关闭以释放摘要宽度）。
  var showHostPill = true
  @Environment(AppModel.self) private var app
  @State private var removing = false
  @State private var customizing = false

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.item == rhs.item && lhs.run == rhs.run && lhs.several == rhs.several && lhs.showHostPill == rhs.showHostPill
  }

  private var host: HostModel { item.host }
  private var live: Bool { host.state.isConnected }

  var body: some View {
    let line = item.line
    let waits = if case .waiting = line { true } else { false }
    let runs = if case .running = line { true } else { false }
    let unread = if case .unread = line { true } else { false }
    Button(action: open) {
      Row(
        title: item.name,
        time: (waits || runs) && live ? nil : time(at: .now),
        clock: (waits || runs) && live ? RowClock(every: 30) { time(at: $0) } : nil,
        unread: unread
      ) {
        ProjectTile(project: item.project)
          .overlay(alignment: .topTrailing) {
            if waits { AskDot(ground: Palette.app).offset(x: 3, y: -3) }
          }
          .overlay(alignment: .bottomTrailing) {
            if runs { TypingBadge(live: live).offset(x: 7, y: 4) }
          }
      } extra: {
        HStack(spacing: 0) {
          second(line)
            .lineLimit(1)
            .truncationMode(.tail)
            .layoutPriority(0)
          if showHostPill {
            Spacer(minLength: 8)
              .layoutPriority(-2)
            HomeHostFact(host: host)
          }
        }
        .font(Typography.facts)
      }
      .opacity(host.isOffline ? 0.45 : 1)
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
    .contextMenu {
      HomeProjectContextMenu(
        item: item,
        includeOpenProject: false,
        onCustomizeIcon: { customizing = true },
        onRequestRemove: { removing = true }
      )
    } preview: {
      HomeProjectPeek(item: item)
    }
    .swipeActions(edge: .trailing) {
      if item.hasUnread {
        SwipeButton(title: Text("Mark as read"), icon: .checkDouble, color: Palette.control) {
          item.markAllRead()
        }
      }
    }
    .removeProjectConfirmation($removing, host: host, project: item.project) {
      item.removeProject()
    }
    .sheet(isPresented: $customizing) {
      if let project = item.project { ProjectIconPickerSheet(host: host, project: project) }
    }
  }

  private func time(at now: Date) -> Text {
    let at = item.updatedAt
    guard at > 0 else { return Text(verbatim: "") }
    switch item.line {
    case .waiting, .running: return Text(verbatim: RelativeTime.short(at, now: now))
    default: return Text(verbatim: RelativeTime.clock(at))
    }
  }

  @ViewBuilder private func second(_ line: HomeProject.Line) -> some View {
    if host.signal == .connecting {
      HStack(spacing: 5) {
        ConnectionMark(signal: host.signal, size: 7)
        Text("Connecting to \(host.displayName)…")
      }
      .foregroundStyle(Palette.ink3)
    } else if several && host.isOffline {
      Text("\(host.displayName) is offline").foregroundStyle(Palette.ink3)
    } else {
      switch line {
      case .waiting(let nodes):
        let count = nodes.reduce(0) { $0 + max(1, $1.requests) }
        let title = nodes[0].waitingTitle
        (count == 1 ? Text("Waiting · \(title)") : Text("\(count) waiting · \(title)"))
          .foregroundStyle(Palette.att)
      case .running(let nodes) where nodes.count == 1:
        running(nodes[0]).foregroundStyle(Palette.ink2)
      case .running(let nodes):
        let titles = nodes.map { $0.runningSession?.shownTitle ?? $0.title }.joined(separator: ", ")
        Text("\(nodes.count) running · \(titles)").foregroundStyle(Palette.ink2)
      case .stopped(let node, let summary):
        stopped(node, summary)
      case .unread(let node):
        latest(node).foregroundStyle(Palette.ink2)
      case .latest(let node):
        latest(node).foregroundStyle(Palette.ink3)
      case .empty:
        Text("No sessions yet").foregroundStyle(Palette.faint)
      }
    }
  }

  /// The agent's mark, the session and its plan's step; a task's ring, title and the step it is at.
  @ViewBuilder private func running(_ node: HomeNode) -> some View {
    HStack(spacing: 5) {
      if let task = node.task {
        TaskRing(task: task, size: 13, line: 2)
        Text(verbatim: [task.title, TaskStepWords.at(task)].compactMap { $0 }.joined(separator: " · "))
      } else if let summary = node.runningSession {
        AgentMark(summary.agentId, size: 14)
        if let plan = run?.plan {
          Text(verbatim: "\(summary.shownTitle) · \(plan.number)/\(plan.total)")
        } else {
          Text(verbatim: summary.shownTitle)
        }
      }
    }
  }

  /// "5-hour limit · resets 5:27", or "Failed · " and the session, in red.
  @ViewBuilder private func stopped(_ node: HomeNode, _ summary: SessionSummary) -> some View {
    HStack(spacing: 5) {
      switch RowEnding(summary) {
      case .limit(let limit)?:
        LimitRing(percent: 100, size: 13, width: 2)
        if let limit, let resets = RowEnding.limit(limit).time(now: .now) {
          Text("\(Text("\(limit.label) limit")) · \(resets)")
        } else {
          RowEnding.limit(limit).line
        }
      default:
        Image(icon: .alert).font(Typography.icon(13))
        Text("Failed · \(summary.shownTitle)")
      }
    }
    .foregroundStyle(Palette.danger)
  }

  private func latest(_ node: HomeNode) -> some View {
    HStack(spacing: 5) {
      switch node.kind {
      case .session(let summary): AgentMark(summary.agentId, size: 14)
      case .task(let task): TaskRing(task: task, size: 13, line: 2)
      }
      Text(verbatim: node.title)
    }
  }

  private func open() {
    item.openProjectPage(in: app)
  }
}

/// 首页项目行共享的原生右键/长按菜单（两层列表与展开树复用，展开树模式首项增加「Open project」）。
struct HomeProjectContextMenu: View {
  let item: HomeProject
  /// 是否在首项展示「Open project」直达项目会话页（展开树模式开启）。
  let includeOpenProject: Bool
  let onCustomizeIcon: () -> Void
  let onRequestRemove: () -> Void
  @Environment(AppModel.self) private var app

  private var host: HostModel { item.host }
  private var live: Bool { host.state.isConnected }

  var body: some View {
    Section {
      if includeOpenProject {
        Button {
          item.openProjectPage(in: app)
        } label: {
          Label("Open project", image: .folderOpen)
        }
      }
      Button {
        item.startNewSession(in: app)
      } label: {
        Label("New session", image: .newSession)
      }
      .disabled(!live || item.project?.missing == true)
      Button {
        item.markAllRead()
      } label: {
        Label("Mark all as read", image: .checkDouble)
      }
      .disabled(!item.hasUnread)
    }
    if item.project != nil, let session = item.panelSession {
      Section {
        ForEach([SessionPanel.files, .changes, .artifacts]) { panel in
          Button {
            app.open(.sessionPanel(SessionRef(hostId: host.id, sessionId: session.id), panel))
          } label: {
            Label(panel.title, image: panel.icon)
          }
        }
      }
    }
    if item.project != nil {
      Section {
        Button(action: onCustomizeIcon) {
          Label("Customize icon…", image: .paint)
        }
        .disabled(!live)
        Button("Remove project…", image: .folderRemove, role: .destructive, action: onRequestRemove)
          .destructiveMenuIcon()
          .disabled(!live)
      }
    }
  }
}

/// The step a running task is at, as its row says it: "Build 2/4", or "Frontend +1" while several
/// steps are.
enum TaskStepWords {
  static func at(_ task: TaskSummary) -> String? {
    let current = task.steps.filter { $0.state == .running || $0.state == .needsYou || $0.state == .error }
    guard let first = current.first else { return nil }
    if current.count > 1 { return "\(first.name) +\(current.count - 1)" }
    guard let at = task.at else { return first.name }
    return "\(first.name) \(at)/\(task.steps.count)"
  }
}

/// What a long press on a project shows above its menu: the project, its computer and how many
/// sessions it has, then its latest few.
private struct HomeProjectPeek: View {
  let item: HomeProject

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        ProjectTile(project: item.project)
        VStack(alignment: .leading, spacing: 1) {
          item.name.font(Typography.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
          HStack(spacing: 4) {
            HostIcon(item.host.info, size: 11, relativeTo: .footnote)
            Text("\(Text(verbatim: item.host.displayName)) · \(Text("^[\(item.nodes.count) session](inflect: true)"))")
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
      }
      .padding(.bottom, 8)
      if item.nodes.isEmpty {
        Text("No sessions yet").font(Typography.facts).foregroundStyle(Palette.faint).padding(.vertical, 6)
      }
      ForEach(item.nodes.prefix(4)) { node in row(node) }
    }
    .padding(16)
    .frame(width: 340, alignment: .leading)
    .background(Palette.card)
  }

  private func row(_ node: HomeNode) -> some View {
    let summary = node.session
    let unread = node.unseen
    let runs = node.running && !node.needsYou
    return HStack(spacing: 12) {
      Group {
        if let task = node.task {
          TaskMark(task: task, size: 30)
        } else if let summary {
          Bubble { summary.mark }
        }
      }
      .overlay(alignment: .topTrailing) {
        if node.needsYou { AskDot(ground: Palette.card).offset(x: 3, y: -3) }
      }
      .overlay(alignment: .bottomTrailing) {
        if runs { TypingBadge(live: item.host.state.isConnected).offset(x: 7, y: 4) }
      }
      Text(verbatim: node.title)
        .font(Typography.body)
        .fontWeight(unread ? .semibold : .medium)
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      Spacer(minLength: 8)
      HStack(spacing: 5) {
        if let summary, runs, node.host.reportsRunState, let plan = RunLine(summary: summary).plan {
          PlanProgressRing(done: plan.done, total: plan.total, currentStep: plan.number)
          Text(verbatim: "\(plan.number)/\(plan.total) ·")
        }
        if unread { UnreadDot() }
        Text(verbatim: runs || node.needsYou ? RelativeTime.short(node.updatedAt) : RelativeTime.clock(node.updatedAt))
      }
      .font(Typography.facts)
      .foregroundStyle(Palette.ink3)
      .monospacedDigit()
      .fixedSize()
    }
    .padding(.vertical, 6)
  }
}

/// A project while Home's order is edited: one line of its tile and name; No project says it
/// stays first.
struct HomeProjectEditRow: View {
  let item: HomeProject

  var body: some View {
    HStack(spacing: 12) {
      ProjectTile(project: item.project)
      item.name.font(Typography.body).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1)
      Spacer(minLength: 8)
      if item.project == nil {
        Text("Always first").font(Typography.facts).foregroundStyle(Palette.ink3)
      }
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 9)
    .opacity(item.host.isOffline ? 0.45 : 1)
  }
}

/// A computer's heading over its projects while Home's order is edited, saying when they cannot
/// be moved: while it is offline, or on a version that keeps no order.
struct HomeOrderHeading: View {
  let host: HostModel
  let movable: Bool
  /// 是否在右侧展示「与桌面同步」轻提示。
  var showSyncNote = false

  var body: some View {
    HStack(spacing: 6) {
      HostIcon(host.info, size: 13, relativeTo: .footnote)
      Text(verbatim: host.displayName)
        .lineLimit(1)
        .layoutPriority(1)
      if !host.state.isConnected {
        Text(verbatim: "·")
        Text("offline, can’t reorder").lineLimit(1)
      } else if !movable {
        Text(verbatim: "·")
        Text("update Kettu there to reorder").lineLimit(1)
      }
      Spacer(minLength: 8)
      if showSyncNote && host.state.isConnected && movable {
        Text("Synced with desktop")
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.faint)
          .lineLimit(1)
      }
    }
    .font(Typography.section)
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 20)
    .padding(.top, 14)
    .padding(.bottom, 4)
  }
}
