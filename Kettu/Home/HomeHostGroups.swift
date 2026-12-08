import KettuKit
import SwiftUI

/// 首页按电脑分组时，单台电脑下整理完毕的展示数据。
struct HomeHostProjectGroup: Identifiable, Equatable {
  let host: HostModel
  /// 当前展示的项目行（已按排序偏好与空项目开关整理）。
  let items: [HomeProject]
  /// 因关闭「显示无会话项目」而被隐藏的空项目数。
  let hiddenEmptyCount: Int
  /// 该电脑下可见非 `No project` 的项目数量（供组头展示计数）。
  let visibleProjectCount: Int
  /// 该电脑下所有项目累计待审批数量（供折叠态摘要使用）。
  let waitingCount: Int
  /// 该电脑下所有项目累计运行中数量（供折叠态摘要使用）。
  let runningCount: Int
  /// 该电脑下最新活跃时间戳（供按最近活跃排序主机组使用）。
  let latestActivity: Double

  var id: String { host.id }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.host === rhs.host && lhs.items == rhs.items && lhs.hiddenEmptyCount == rhs.hiddenEmptyCount
      && lhs.visibleProjectCount == rhs.visibleProjectCount && lhs.waitingCount == rhs.waitingCount
      && lhs.runningCount == rhs.runningCount && lhs.latestActivity == rhs.latestActivity
  }
}

/// 首页项目区的完整计算快照，统一支撑按电脑分组、平铺列表、编辑排序与覆盖缓存。
struct HomeProjectsSnapshot: Equatable {
  /// 按电脑分组后的列表（多机 + 按电脑分组时渲染）。
  let groups: [HomeHostProjectGroup]
  /// 平铺或单机视图展示的项目列表（已应用排序与空项目过滤）。
  let flatItems: [HomeProject]
  /// 平铺编辑排序时使用的全量跨机项目列表（包含空项目与 No project，均支持跨机自由拖拽）。
  let allFlatEditableItems: [HomeProject]
  /// 标题行展示的可见项目数（不含 No project）。
  let visibleProjectCount: Int
  /// 因关闭「显示无会话项目」而被隐藏的空项目总数。
  let hiddenEmptyCount: Int
  /// 当前视图内用于跟随运行中计划步进的所有项目。
  let allDisplayedItems: [HomeProject]

  /// 根据当前可见主机与用户展示偏好构建首页项目快照。
  static func build(
    hosts: [HostModel],
    several: Bool,
    layout: HomeProjectLayout,
    sort: HomeProjectSort,
    showEmpty: Bool,
    flatOrder: [String]
  ) -> HomeProjectsSnapshot {
    let grouped = several && layout == .computer

    // 1. 组装每台主机的分组模型（各主机内先按桌面 project.order，再按当前排序策略整理）
    var rawGroups: [HomeHostProjectGroup] = []
    var allRawItems: [HomeProject] = []
    for host in hosts {
      let hostRows = HomeProject.rows(for: host)
      allRawItems.append(contentsOf: hostRows)
      let sortedHostRows = HomeProjectSorter.sortProjects(
        hostRows, by: sort, keepNoProjectFirstInCustom: true, descriptor: \.sortable
      )
      let filtered = showEmpty ? sortedHostRows : sortedHostRows.filter { !$0.isEmptyProject }
      let hiddenCount = sortedHostRows.count - filtered.count
      let waiting = hostRows.reduce(0) { $0 + $1.waitingCount }
      let running = hostRows.reduce(0) { $0 + $1.runningCount }
      let latest = hostRows.map(\.updatedAt).max() ?? 0
      rawGroups.append(
        HomeHostProjectGroup(
          host: host,
          items: filtered,
          hiddenEmptyCount: hiddenCount,
          visibleProjectCount: filtered.count { $0.project != nil },
          waitingCount: waiting,
          runningCount: running,
          latestActivity: latest
        ))
    }

    let orderedGroups = HomeProjectSorter.sortHosts(
      rawGroups, by: sort, name: { $0.host.displayName }, latestActivity: \.latestActivity
    )

    // 2. 组装平铺 / 单机列表
    // 多机平铺：先应用本机跨机自定义序列 `flatOrder`（无记录时自然沿用主机顺序 + 各机桌面序），再按 `sort` 排序；
    // 单机视角：保留该机桌面顺序，`No project` 在自定义序下保持首位。
    let baseFlatAll: [HomeProject] =
      if several {
        HomeSequenceOrder.ordered(allRawItems, savedOrder: flatOrder, id: \.id)
      } else {
        allRawItems
      }
    let sortedFlatAll = HomeProjectSorter.sortProjects(
      baseFlatAll, by: sort, keepNoProjectFirstInCustom: !several, descriptor: \.sortable
    )
    let flatVisible = showEmpty ? sortedFlatAll : sortedFlatAll.filter { !$0.isEmptyProject }
    let hiddenEmpty = sortedFlatAll.count - flatVisible.count

    let displayed = grouped ? orderedGroups.flatMap(\.items) : flatVisible
    let visibleCount =
      grouped
      ? orderedGroups.reduce(0) { $0 + $1.visibleProjectCount }
      : flatVisible.count { $0.project != nil }

    return HomeProjectsSnapshot(
      groups: orderedGroups,
      flatItems: flatVisible,
      allFlatEditableItems: baseFlatAll,
      visibleProjectCount: visibleCount,
      hiddenEmptyCount: hiddenEmpty,
      allDisplayedItems: displayed
    )
  }
}

/// 按电脑分组模式下进入 `Edit order` 时的顶部编辑分段。
enum HomeOrderTab: String, CaseIterable, Hashable {
  case projects
  case computers
}

/// 主机在 `HomeFolds` 中的折叠键，避免与会话/任务 ID 冲突。
func homeHostFoldKey(_ hostId: String) -> String {
  "host:\(hostId)"
}

/// 首页 `Projects` 区域标题栏：项目数、非默认状态轻量胶囊（排序/隐藏空项目）与右侧 M1 原生配置菜单。
struct HomeProjectsSectionBar: View {
  let count: Int
  let several: Bool
  let grouped: Bool
  let editing: Bool
  /// 当前首页 Bots 区块展示开关状态（结合显式偏好与当前是否有 Bot 解析）。
  let showBots: Bool
  let hiddenEmptyCount: Int
  let allCollapsed: Bool
  let canToggleCollapseAll: Bool
  let hosts: [HostModel]
  let onEnterEditOrder: () -> Void
  let onDoneEditing: () -> Void
  let onToggleCollapseAll: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    HStack(spacing: 6) {
      Text(
        "\(Text("Projects"))  \(Text(count, format: .number).foregroundStyle(Palette.faint).fontWeight(.regular))"
      )
      .accessibilityAddTraits(.isHeader)
      .padding(.vertical, 1.25)

      if !editing {
        if app.homeProjectSort != .custom {
          statusPill(
            icon: app.homeProjectSort == .recent ? .clock : .sort,
            text: app.homeProjectSort == .recent ? Text("Recent") : Text("Name")
          )
        }
        if !app.homeShowEmptyProjects && hiddenEmptyCount > 0 {
          statusPill(
            icon: nil,
            text: Text("\(hiddenEmptyCount) empty hidden")
          )
        }
      }

      Spacer(minLength: 4)

      HomeProjectsDisplayMenu(
        several: several,
        grouped: grouped,
        editing: editing,
        showBots: showBots,
        allCollapsed: allCollapsed,
        canToggleCollapseAll: canToggleCollapseAll,
        hosts: hosts,
        onEnterEditOrder: onEnterEditOrder,
        onDoneEditing: onDoneEditing,
        onToggleCollapseAll: onToggleCollapseAll
      )
    }
    .font(Typography.section)
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 20)
    .padding(.top, 22)
    .padding(.bottom, 6)
  }

  private func statusPill(icon: ImageResource?, text: Text) -> some View {
    HStack(spacing: 3) {
      if let icon {
        Image(icon: icon).font(Typography.icon(11))
      }
      text
    }
    .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 7)
    .padding(.vertical, 2)
    .background(Palette.subtle, in: Capsule())
    .lineLimit(1)
  }
}

/// 方案 M1 扩展：Projects 标题行右侧的原生 iOS 26 系统 Menu，承载双模式样式、布局、排序、空项目显示、批量折叠与编辑顺序。
struct HomeProjectsDisplayMenu: View {
  let several: Bool
  let grouped: Bool
  let editing: Bool
  /// 当前首页 Bots 区块展示开关状态（结合显式偏好与当前是否有 Bot 解析）。
  let showBots: Bool
  let allCollapsed: Bool
  let canToggleCollapseAll: Bool
  let hosts: [HostModel]
  let onEnterEditOrder: () -> Void
  let onDoneEditing: () -> Void
  let onToggleCollapseAll: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    if editing {
      Button("Done", action: onDoneEditing)
        .font(Typography.button)
        .foregroundStyle(Palette.control)
        .buttonStyle(.plain)
    } else {
      Menu {
        // 首段：单机与多机均常驻显示，支持在两层项目列表与桌面展开树之间自由切换。
        Section {
          Picker(
            "Style",
            selection: Binding(
              get: { app.homeProjectStyle },
              set: { next in withAnimation(.snappy) { app.homeProjectStyle = next } }
            )
          ) {
            Label("Project list", image: .folder).tag(HomeProjectStyle.drilldown)
            Label("Expandable tree", image: .folderOpen).tag(HomeProjectStyle.tree)
          }
          .pickerStyle(.inline)
        }

        if several {
          Section {
            Picker(
              "Layout",
              selection: Binding(
                get: { app.homeProjectLayout },
                set: { next in withAnimation(.snappy) { app.homeProjectLayout = next } }
              )
            ) {
              Label("By computer", image: .computer).tag(HomeProjectLayout.computer)
              Label("Flat list", image: .list).tag(HomeProjectLayout.flat)
            }
            .pickerStyle(.inline)
          }
        }

        Section {
          Menu {
            Picker(
              "Sort by",
              selection: Binding(
                get: { app.homeProjectSort },
                set: { next in withAnimation(.snappy) { app.homeProjectSort = next } }
              )
            ) {
              Text("Custom").tag(HomeProjectSort.custom)
              Text("Recent activity").tag(HomeProjectSort.recent)
              Text("Name").tag(HomeProjectSort.name)
            }
          } label: {
            Label("Sort by", image: .sort)
            Text(sortSubtitle(app.homeProjectSort))
          }

          Toggle(
            isOn: Binding(
              get: { app.homeShowEmptyProjects },
              set: { next in withAnimation(.snappy) { app.homeShowEmptyProjects = next } }
            )
          ) {
            Label("Show empty projects", image: .eye)
          }
          // App 根节点全局应用了 `.toggleStyle(.soft)`（自定义行内开关）；
          // 系统 Menu 内必须恢复 `.automatic`，否则 SoftToggleStyle 的 HStack 会被拆成两个禁用行与空白勾。
          .toggleStyle(.automatic)

          Toggle(
            isOn: Binding(
              get: { showBots },
              set: { next in withAnimation(.snappy) { app.homeShowBots = next } }
            )
          ) {
            Label("Show Bots", image: .bot)
          }
          .toggleStyle(.automatic)

          if app.homeProjectStyle == .tree {
            Button(action: onToggleCollapseAll) {
              if allCollapsed {
                Label("Expand all projects", image: .expand)
              } else {
                Label("Collapse all projects", image: .shrink)
              }
            }
            .disabled(!canToggleCollapseAll)
          } else if grouped && hosts.count > 1 {
            Button(action: onToggleCollapseAll) {
              if allCollapsed {
                Label("Expand all", image: .expand)
              } else {
                Label("Collapse all", image: .shrink)
              }
            }
          }
        }

        Section {
          Button(action: onEnterEditOrder) {
            Label("Edit order", image: .drag)
          }

          if hosts.count == 1, let host = hosts.first {
            Button {
              app.open(.archivedSessions(host.id))
            } label: {
              Label("Archived sessions", image: .archive)
            }
          } else {
            Menu {
              ForEach(hosts) { host in
                Button {
                  app.open(.archivedSessions(host.id))
                } label: {
                  Label {
                    Text(verbatim: host.displayName)
                  } icon: {
                    Image(host: host.info)
                  }
                }
              }
            } label: {
              Label("Archived sessions", image: .archive)
            }
          }
        }
      } label: {
        Image(icon: .more)
          .font(Typography.icon(17))
          .foregroundStyle(Palette.ink3)
          .frame(width: 36, height: 22)
          .contentShape(Rectangle())
      }
      .menuOrder(.fixed)
      .buttonStyle(.plain)
      .tint(nil)
      .accessibilityLabel("Project options")
    }
  }

  private func sortSubtitle(_ sort: HomeProjectSort) -> LocalizedStringKey {
    switch sort {
    case .custom: "Custom"
    case .recent: "Recent activity"
    case .name: "Name"
    }
  }
}

/// 方案 H1：桌面同款轻分组头（36pt 紧凑无分隔线、系统图标 + 电脑名 + 项目数 + 紧跟名字的折叠箭头 + 右侧状态）。
struct HomeHostSectionHeader: View {
  let group: HomeHostProjectGroup
  let isFirst: Bool
  let collapsed: Bool
  let onToggle: () -> Void
  let onEditOrder: () -> Void
  @Environment(AppModel.self) private var app

  private var host: HostModel { group.host }

  var body: some View {
    Button(action: onToggle) {
      HStack(spacing: 6) {
        HostIcon(host.info, size: 13, relativeTo: .footnote)
          .foregroundStyle(Palette.ink2)
          .opacity(host.isOffline ? 0.48 : 1)
          .fixedSize()
        Text(verbatim: host.displayName)
          .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .opacity(host.isOffline ? 0.48 : 1)
          .lineLimit(1)
          .layoutPriority(1)
        Text(group.visibleProjectCount, format: .number)
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.faint)
          .monospacedDigit()
          .fixedSize()
        Image(icon: collapsed ? .chevronRight : .chevronDown)
          .font(Typography.icon(12, .medium))
          .foregroundStyle(Palette.faint)
          .fixedSize()
        Spacer(minLength: 8)
        trailingSummary
      }
      .padding(.horizontal, 20)
      .padding(.top, isFirst ? 2 : 12)
      .padding(.bottom, 2)
      .frame(minHeight: 36)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .contextMenu {
      Button(action: onToggle) {
        Label {
          collapsed ? Text("Expand \(host.displayName)") : Text("Collapse \(host.displayName)")
        } icon: {
          Image(icon: collapsed ? .expand : .shrink)
        }
      }
      Button {
        app.pickComputer(host.id)
      } label: {
        Label("Show only \(host.displayName)", image: .filter)
      }
      Section {
        Button(action: onEditOrder) {
          Label("Edit order", image: .drag)
        }
        Button {
          app.open(.host(host.id))
        } label: {
          Label("Computer settings", image: .settings)
        }
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityHint(collapsed ? Text("Double-tap to expand") : Text("Double-tap to collapse"))
  }

  /// 折叠时优先呈现待审批或运行中摘要，避免收起电脑后遗漏活跃任务；展开或空闲时呈现简洁连接态。
  @ViewBuilder private var trailingSummary: some View {
    if collapsed && group.waitingCount > 0 {
      HStack(spacing: 5) {
        Circle()
          .fill(Palette.att)
          .frame(width: 6.5, height: 6.5)
        Text("\(group.waitingCount) waiting")
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.att)
          .monospacedDigit()
      }
      .lineLimit(1)
      .fixedSize()
    } else if collapsed && group.runningCount > 0 {
      HStack(spacing: 5) {
        RunDots(live: host.state.isConnected, dot: 2.8)
        Text("\(group.runningCount) running")
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
          .monospacedDigit()
      }
      .lineLimit(1)
      .fixedSize()
    } else {
      HStack(spacing: 5) {
        ComputerDot(host: host, size: 6.5)
        Text(verbatim: host.compactHeaderConnection())
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(host.needsKettuUpdate ? Palette.warning : Palette.ink3)
          .lineLimit(1)
          .truncationMode(.tail)
      }
    }
  }
}

/// 关闭「显示空项目」后某台电脑下无活跃项目时的轻提示行，支持一键恢复显示。
struct HomeHostEmptyProjectsNote: View {
  let hiddenCount: Int
  let onShowAll: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      Text("^[\(hiddenCount) project](inflect: true) with no sessions")
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
      Spacer(minLength: 8)
      Button("Show", action: onShowAll)
        .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.primaryInk)
        .buttonStyle(.plain)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 8)
  }
}

/// 某台在线/离线电脑下确实没有任何项目（非空项目过滤）时的轻提示行。
struct HomeHostNoProjectsHint: View {
  let host: HostModel

  var body: some View {
    Text(host.state.isConnected ? "No projects yet" : "\(host.displayName) is offline")
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .foregroundStyle(Palette.faint)
      .padding(.horizontal, 20)
      .padding(.vertical, 8)
  }
}

/// 编辑排序态 `Computers` 分段下的单台电脑行，支持原生拖拽重排（离线电脑同样可排）。
struct HomeOrderComputerRow: View {
  let host: HostModel
  let projectCount: Int

  var body: some View {
    HStack(spacing: 12) {
      HostIcon(host.info, size: 17, relativeTo: .body)
        .foregroundStyle(Palette.ink)
        .opacity(host.isOffline ? 0.55 : 1)
        .frame(width: 32, height: 32)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(Palette.line, lineWidth: 0.5)
        }
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: host.displayName)
          .font(Typography.body)
          .fontWeight(.medium)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        HStack(spacing: 5) {
          ComputerDot(host: host, size: 6)
          Text(
            "\(Text("^[\(projectCount) project](inflect: true)")) · \(Text(verbatim: host.compactHeaderConnection()))"
          )
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
      }
      Spacer(minLength: 8)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 8)
  }
}

/// 平铺模式进入 `Edit order` 时的跨机拖拽编辑行，附带轻量所属电脑标签。
struct HomeProjectFlatEditRow: View {
  let item: HomeProject

  var body: some View {
    HStack(spacing: 12) {
      ProjectTile(project: item.project)
      item.name
        .font(Typography.body)
        .fontWeight(.medium)
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      Spacer(minLength: 8)
      HStack(spacing: 3.5) {
        HostIcon(item.host.info, size: 10.5, relativeTo: .caption2)
        Text(verbatim: item.host.displayName)
          .lineLimit(1)
          .truncationMode(.tail)
      }
      .font(Typography.scaled(12, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .frame(maxWidth: 110, alignment: .trailing)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 9)
    .opacity(item.host.isOffline ? 0.45 : 1)
  }
}

extension HostModel {
  /// 首页分组头右侧使用的超简短连接状态文案，防止挤压长电脑名。
  func compactHeaderConnection(at now: Date = .now) -> String {
    if needsKettuUpdate { return String(localized: "Update needed") }
    if state != .connected && isRestartingForUpdate { return String(localized: "Updating…") }
    switch signal {
    case .online:
      switch reach {
      case .direct?: return String(localized: "Same network")
      case .relay(_, _, _, true)?:
        return String(localized: "Your relay")
      case .relay?: return String(localized: "Relay")
      default: return HostSignal.online.name
      }
    case .connecting:
      return String(localized: "Connecting…")
    case .reconnecting:
      return String(localized: "Reconnecting…")
    case .failed:
      return String(localized: "Can't connect")
    case .offline:
      let since: Date? = if case .hostOffline(let date?) = state { date } else { cachedAt }
      guard let since else { return String(localized: "Offline") }
      let ms = since.timeIntervalSince1970 * 1000
      return String(localized: "Offline · \(RelativeTime.short(ms, now: now))")
    }
  }
}
