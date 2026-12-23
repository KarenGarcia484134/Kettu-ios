import KettuKit
import SwiftUI

/// Every computer's projects in one drawer, so one tap picks both. The headings say how busy each
/// computer is; one that is away keeps its heading with since when.
struct ProjectDrawer: View {
  /// The paired computers in the user's order.
  let hosts: [HostModel]
  let selectedHost: String?
  /// The project chosen on it, nil for No project.
  let selectedPath: String?
  /// The message has pictures or files, which stay on the computer they were added on.
  var hasAttachments = false
  let pick: (HostModel, String?) -> Void
  let openFolder: (HostModel) -> Void
  /// Imports sessions other apps started in the chosen project; nil without one.
  var importSessions: (() -> Void)?
  @State private var searching = false
  @State private var query = ""
  @State private var up = false
  @FocusState private var typing: Bool
  @Environment(\.putAway) private var putAway

  private var shown: [HostModel] {
    hosts.filter(\.state.isConnected) + hosts.filter { !$0.state.isConnected }
  }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Project")) {
        GlassGroup {
          Button {
            withAnimation(.snappy(duration: 0.25)) {
              searching.toggle()
              if searching { up = true } else { query = "" }
            }
            typing = searching
          } label: {
            GlassGroupIcon(searching ? .close : .search)
          }
          .accessibilityLabel(searching ? Text("Close search") : Text("Search projects"))
          PopButton(items: { folderItems }) { GlassGroupIcon(.folderAdd) }
            .accessibilityLabel("Open a folder")
        }
      }
      if searching {
        SearchField(prompt: Text("Search projects"), text: $query, raised: true)
          .focused($typing)
          .padding(.horizontal, 16)
          .padding(.bottom, 6)
          .transition(.opacity)
      }
      ProjectRows(
        hosts: shown, selectedHost: selectedHost, selectedPath: selectedPath, hasAttachments: hasAttachments,
        query: query.trimmingCharacters(in: .whitespaces), pick: pick)
    }
    .drawerHeight(.half(470, tall: 808), pulledUp: $up)
  }

  private var folderItems: [PopItem] {
    let online = shown.filter(\.state.isConnected)
    var items: [PopItem] = []
    if !online.isEmpty {
      items.append(.head(String(localized: "Open a folder on")))
      items += online.map { host in
        .row("\(host.displayName)…", art: HostIcon(host.info, size: 17)) {
          openFolder(host)
          putAway()
        }
      }
    }
    if let importSessions {
      if !items.isEmpty { items.append(.line) }
      items.append(
        .row(String(localized: "Import sessions…"), icon: .download) {
          importSessions()
          putAway()
        })
    }
    return items
  }
}

private struct ProjectRows: View {
  let hosts: [HostModel]
  let selectedHost: String?
  let selectedPath: String?
  let hasAttachments: Bool
  let query: String
  let pick: (HostModel, String?) -> Void
  /// The computers whose every project shows, by id.
  @State private var expanded: Set<String> = []
  @Environment(\.drawerPulledUp) private var pulledUp
  @Environment(\.putAway) private var putAway

  private static let first = 6

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        if hasAttachments, hosts.count > 1 {
          Text("Another computer drops what you attached here.")
            .font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
            .padding(.horizontal, 32).padding(.bottom, 4)
        }
        let parts = hosts.map { (host: $0, projects: matching($0)) }.filter { query.isEmpty || !$0.projects.isEmpty }
        if parts.isEmpty {
          Text("No projects match").font(Typography.facts).foregroundStyle(Palette.ink3)
            .frame(maxWidth: .infinity).padding(.vertical, 28)
        }
        ForEach(parts, id: \.host.id) { part in
          head(part.host)
          if part.host.state.isConnected { card(part.host, projects: part.projects) }
        }
      }
      .padding(.bottom, 16)
    }
    .scrollIndicators(.hidden)
    .scrollBounceBehavior(.basedOnSize)
    .scrollDisabled(!pulledUp)
    .scrollDismissesKeyboard(.immediately)
  }

  private func matching(_ host: HostModel) -> [Project] {
    guard host.state.isConnected else { return [] }
    let recent = host.projects.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
    guard !query.isEmpty else { return recent }
    return recent.filter {
      $0.name.localizedCaseInsensitiveContains(query) || $0.path.localizedCaseInsensitiveContains(query)
    }
  }

  private func head(_ host: HostModel) -> some View {
    let online = host.state.isConnected
    return HStack(spacing: 10) {
      HostIcon(host.info, size: 16, relativeTo: .subheadline).frame(width: 22)
      Text(verbatim: host.displayName).font(Typography.scaled(15, .semibold, relativeTo: .subheadline)).lineLimit(1)
      Spacer(minLength: 8)
      if online {
        if let live = host.load.shownLive { LoadWords(load: live.load) }
      } else {
        TimelineView(.periodic(from: .now, by: 30)) { context in
          Text(verbatim: host.pickerConnection(at: context.date))
            .foregroundStyle(host.needsKettuUpdate ? Palette.warning : Palette.ink3)
        }
        .font(Typography.scaled(13, relativeTo: .footnote))
        .lineLimit(1)
      }
    }
    .foregroundStyle(online ? Palette.ink : Palette.ink3)
    .frame(minHeight: 36)
    .padding(.horizontal, 30)
    .padding(.top, 2)
    .followsLoad(host)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }

  private func card(_ host: HostModel, projects: [Project]) -> some View {
    let all = !query.isEmpty || expanded.contains(host.id) || projects.count <= Self.first + 1
    var rows = all ? projects : Array(projects.prefix(Self.first))
    // The one chosen always shows.
    if !all, host.id == selectedHost, let chosen = projects.first(where: { $0.path == selectedPath }),
      !rows.contains(chosen)
    {
      rows.append(chosen)
    }
    let names = Dictionary(grouping: projects, by: \.name)
    return VStack(spacing: 0) {
      ForEach(rows) { project in
        row(
          Text(verbatim: project.name),
          note: (names[project.name]?.count ?? 0) > 1 ? NewSessionView.shortPath(project.path) : nil,
          on: host.id == selectedHost && project.path == selectedPath
        ) {
          ProjectIconMark(icon: project.icon, size: 22, fallback: .folder(repo: project.isRepository))
        } action: {
          pick(host, project.path)
        }
        separator
      }
      if rows.count < projects.count {
        Button {
          withAnimation(.snappy(duration: 0.25)) { _ = expanded.insert(host.id) }
        } label: {
          Text("\(projects.count - rows.count) more")
            .font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.control)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.leading, 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        separator
      }
      if query.isEmpty {
        row(Text("No project"), on: host.id == selectedHost && selectedPath == nil) {
          Image(icon: .dashed).font(Typography.icon(19)).foregroundStyle(Palette.ink2)
        } action: {
          pick(host, nil)
        }
      }
    }
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    .padding(.horizontal, 16)
    .padding(.bottom, 8)
  }

  private var separator: some View {
    Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46).padding(.trailing, 14)
  }

  private func row<Mark: View>(
    _ title: Text, note: String? = nil, on: Bool, @ViewBuilder mark: () -> Mark, action: @escaping () -> Void
  ) -> some View {
    Button {
      action()
      putAway()
    } label: {
      HStack(spacing: 10) {
        mark().frame(width: 22)
        title.font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink).lineLimit(1)
          .layoutPriority(1)
        if let note {
          Text(verbatim: note).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
            .lineLimit(1).truncationMode(.head)
        }
        Spacer(minLength: 6)
        if on { Image(icon: .check).font(Typography.icon(16, .semibold)).foregroundStyle(Palette.control) }
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// A computer's CPU and memory in words, in amber or red once one runs short.
private struct LoadWords: View {
  let load: HostLoad

  var body: some View {
    HStack(spacing: 12) {
      stat("CPU", LoadText.percent(load.cpu.percent), ink: nil)
      stat(
        LocalizedStringResource("Computer memory", defaultValue: "Memory"), LoadText.percent(load.memory.percent),
        ink: load.memory.level.ink)
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .monospacedDigit()
    .lineLimit(1)
    .fixedSize()
    .accessibilityElement(children: .combine)
  }

  private func stat(_ name: LocalizedStringResource, _ value: String, ink: Color?) -> some View {
    HStack(spacing: 4) {
      Text(name).foregroundStyle(Palette.ink3)
      Text(verbatim: value).fontWeight(.medium).foregroundStyle(ink ?? Palette.ink2)
    }
  }
}
