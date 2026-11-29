import KettuKit
import SwiftUI

/// Home by project, as the desktop sidebar has it: each computer with how it is connected and
/// folding, its projects with New session, and under each its sessions and tasks on one line,
/// ending in their state. Sessions without a project are under No project.
struct HomeByProject: View {
  let hosts: [HostModel]
  /// The one project shown, by path; nil for all.
  let project: String?
  let runs: RunLines
  @AppStorage("homeFoldedHosts") private var foldedHosts = ""

  var body: some View {
    ForEach(hosts) { host in
      let folded = isFolded(host)
      HostHeading(host: host, folded: folded) { toggle(host) }
      if !folded {
        ForEach(groups(host), id: \.path) { group in
          ProjectHeading(host: host, path: group.scratch ? nil : group.path, count: group.nodes.count)
          ForEach(group.nodes) { node in ProjectItemRow(node: node, line: node.session.flatMap { runs.line(host, $0) })
          }
        }
      }
    }
  }

  private var folded: Set<String> { Set(foldedHosts.split(separator: "\n").map(String.init)) }

  private func isFolded(_ host: HostModel) -> Bool { folded.contains(host.id) }

  private func toggle(_ host: HostModel) {
    var set = folded
    if set.contains(host.id) { set.remove(host.id) } else { set.insert(host.id) }
    withAnimation(.smooth(duration: 0.3)) { foldedHosts = set.sorted().joined(separator: "\n") }
  }

  /// No project first, then the computer's projects in its own order, each with its sessions and
  /// tasks, the latest first.
  private func groups(_ host: HostModel) -> [(path: String, scratch: Bool, nodes: [HomeNode])] {
    let nodes = host.homeTree.sorted { $0.updatedAt > $1.updatedAt }
    var out: [(path: String, scratch: Bool, nodes: [HomeNode])] = []
    let scratch = nodes.filter(\.scratch)
    if !scratch.isEmpty && project == nil { out.append(("", true, scratch)) }
    for item in host.projects where project == nil || item.path == project {
      out.append((item.path, false, nodes.filter { !$0.scratch && $0.projectPath == item.path }))
    }
    return out
  }
}

/// A computer's heading: its system, its name in bold, how it is connected; folded, what runs and
/// how many sessions it has.
private struct HostHeading: View {
  let host: HostModel
  let folded: Bool
  let toggle: () -> Void

  var body: some View {
    let offline = !host.state.isConnected
    Button(action: toggle) {
      HStack(spacing: 7) {
        HostIcon(host.info, size: 14, relativeTo: .footnote).foregroundStyle(Palette.ink2)
          .opacity(offline ? 0.5 : 1)
        Text(verbatim: host.displayName)
          .font(Typography.scaled(14.5, .semibold, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .opacity(offline ? 0.5 : 1)
          .lineLimit(1)
        ConnectionMark(signal: host.signal, size: 7).padding(.leading, 3)
        Text(verbatim: host.homeConnection).foregroundStyle(Palette.ink3).lineLimit(1)
        Spacer(minLength: 4)
        if folded {
          let nodes = host.homeTree
          if nodes.contains(where: \.running) { DotMatrix(size: 13) }
          Text(nodes.count, format: .number).foregroundStyle(Palette.faint).monospacedDigit()
        }
        Image(icon: folded ? .chevronRight : .chevronDown).font(Typography.icon(13)).foregroundStyle(Palette.faint)
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .padding(.horizontal, 20)
      .frame(height: 30)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.top, 12)
    .padding(.bottom, 2)
    .accessibilityValue(folded ? Text("Collapsed") : Text("Expanded"))
  }
}

/// A project's heading with its count and New session in it; No project's folder is dashed.
private struct ProjectHeading: View {
  let host: HostModel
  /// Nil for No project.
  let path: String?
  let count: Int
  @Environment(AppModel.self) private var app

  var body: some View {
    HStack(spacing: 10) {
      Image(icon: path == nil ? .dashed : .folder)
        .font(Typography.icon(17))
        .foregroundStyle(path == nil ? Palette.ink3 : Palette.control)
      (path.map { Text(verbatim: host.projectName($0)) } ?? Text("No project"))
        .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      if count > 0 {
        Text(count, format: .number).font(Typography.facts).foregroundStyle(Palette.faint).monospacedDigit()
      }
      Spacer(minLength: 0)
      Button {
        app.startNewSession(NewSessionTarget(hostId: host.id, projectPath: path))
      } label: {
        Image(icon: .plus).font(Typography.icon(16)).foregroundStyle(Palette.ink3)
          .frame(width: 30, height: 30).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!host.state.isConnected)
      .accessibilityLabel("New session")
    }
    .padding(.leading, 21)
    .padding(.trailing, 13)
    .frame(height: 36)
  }
}

/// A session or a task under its project: the mark, the title, and its state at the end.
private struct ProjectItemRow: View {
  let node: HomeNode
  let line: RunLine?

  var body: some View {
    switch node.kind {
    case .session(let summary):
      HomeSessionRow(host: node.host, summary: summary, hasKids: !node.children.isEmpty) {
        content(title: summary.shownTitle, unread: summary.attention == .unread, stopped: Self.stopped(summary)) {
          Bubble(size: 20) { AgentMark(summary.agentId, size: 11.5) }
        }
      }
    case .task(let task):
      HomeTaskRow(host: node.host, task: task) {
        content(title: task.title, unread: task.unread) { TaskMark(task: task, size: 20) }
      }
    }
  }

  /// A turn that ended on a plan limit or an error, which the row marks like a failure.
  private static func stopped(_ summary: SessionSummary) -> Bool {
    switch RowEnding(summary) {
    case .limit?, .failed?: true
    default: false
    }
  }

  private func content<Mark: View>(
    title: String, unread: Bool, stopped: Bool = false, @ViewBuilder mark: () -> Mark
  ) -> some View {
    HStack(spacing: 9) {
      mark()
      Text(verbatim: title)
        .font(Typography.scaled(14.5, unread ? .semibold : .regular, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      Spacer(minLength: 4)
      state(unread: unread, stopped: stopped)
    }
    .padding(.leading, 49)
    .padding(.trailing, 20)
    .padding(.vertical, 6)
    .frame(minHeight: 32)
    .contentShape(Rectangle())
    .opacity(node.host.isOffline ? 0.45 : 1)
  }

  /// What waits (the count and the orange dot), what runs, a failure, or unread.
  @ViewBuilder private func state(unread: Bool, stopped: Bool) -> some View {
    HStack(spacing: 4) {
      if node.needsYou {
        Text(node.requests, format: .number).monospacedDigit()
        WaitDot(size: 8, still: true).frame(width: 16, height: 16)
      } else if node.running {
        DotMatrix(size: 14).frame(width: 16, height: 16)
      } else if node.failed || stopped {
        Image(icon: .alert).font(Typography.icon(15)).foregroundStyle(Palette.dangerStrong).frame(width: Typography.iconSpace(16), height: Typography.iconSpace(16))
      } else if unread {
        UnreadDot().frame(width: 16, height: 16)
      }
    }
    .font(Typography.scaled(12.5, relativeTo: .caption))
    .foregroundStyle(Palette.ink3)
  }
}
