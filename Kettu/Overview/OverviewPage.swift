import KettuKit
import SwiftUI

/// Every task and top-level session with something to say, on every computer: what is ready to
/// take, what waits for the user, what runs and what stopped, as Inbox, Flow or Timeline.
struct OverviewPage: View {
  @Environment(AppModel.self) private var app
  @State private var layout = OverviewPrefs.layout
  @State private var grouping = OverviewPrefs.grouping
  @State private var filter: OverviewState?
  @State private var inboxFilter: InboxRequestCategory = .all
  @State private var selecting = false
  @State private var selectedIds: Set<String> = []
  @State private var batchBusy = false
  @State private var bottomInset: CGFloat = 0

  /// Aligns with the floating tab bar 26pt from screen bottom on iOS 26+, or 8pt above safe area on iOS 18.
  private var overviewBarBottomPadding: CGFloat {
    if #available(iOS 26.0, *) { 26 - bottomInset } else { 8 }
  }

  var body: some View {
    let rows = OverviewRow.rows(app.hosts)
    let waitingItems = app.requests.items(in: app)
    let asks = app.requests.asks
    let filteredWaiting = waitingItems.filter { $0.inboxKind(asks).matches(inboxFilter) }
    let selectedSafeItems = filteredWaiting.filter { selectedIds.contains($0.id) && $0.isBatchEligible(asks) }
    let isEmpty = layout == .inbox ? (rows.isEmpty && waitingItems.isEmpty) : rows.isEmpty
    let showBatchBar = layout == .inbox && selecting && !selectedSafeItems.isEmpty

    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        if !isEmpty {
          switch layout {
          case .inbox:
            OverviewInbox(
              rows: rows,
              waitingItems: waitingItems,
              filter: $inboxFilter,
              selecting: selecting,
              selectedIds: $selectedIds
            )
          case .flow, .timeline:
            OverviewCounts(rows: rows, filter: $filter)
            let shown = rows.filter { filter == nil || $0.state == filter }
            if shown.isEmpty {
              Text("Nothing in this state.").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(.top, 60)
            } else if layout == .flow {
              grouped(shown) { OverviewFlowRow(row: $0) }
            } else {
              OverviewTimeline { ticks in
                grouped(shown, timeline: true) { OverviewTimelineRow(row: $0, ticks: ticks) }
              }
            }
          }
        }
        Color.clear.frame(height: 112)
      }
    }
    .background(Palette.app)
    .overlay {
      if isEmpty { OverviewEmpty() }
    }
    .overlay(alignment: .bottom) {
      if showBatchBar {
        OverviewBatchBar(
          count: selectedSafeItems.count,
          busy: batchBusy,
          onDeny: { runBatch(selectedSafeItems, allow: false) },
          onAllow: { runBatch(selectedSafeItems, allow: true) }
        )
        .padding(.horizontal, 16)
        .padding(.bottom, max(8, overviewBarBottomPadding))
        .transition(.move(edge: .bottom).combined(with: .opacity))
      } else {
        OverviewViewBar(layout: $layout)
          .padding(.bottom, overviewBarBottomPadding)
          .transition(.opacity)
      }
    }
    .animation(.snappy(duration: 0.22), value: showBatchBar)
    .onGeometryChange(for: CGFloat.self) {
      $0.safeAreaInsets.bottom
    } action: {
      bottomInset = $0
    }
    .navigationTitle("Overview")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if layout == .inbox {
        if selecting {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Done") { exitSelection() }
              .fontWeight(.semibold)
              .disabled(batchBusy)
          }
        } else if !waitingItems.isEmpty {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Select") {
              withAnimation(.snappy(duration: 0.22)) {
                selectedIds.removeAll()
                selecting = true
              }
            }
          }
        }
      } else {
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            Picker("Group by", selection: $grouping) {
              Text("By state").tag(OverviewGrouping.state)
              Text("By project").tag(OverviewGrouping.project)
            }
          } label: {
            Label("More", image: .more)
          }
        }
      }
    }
    .onChange(of: layout) { _, now in
      OverviewPrefs.layout = now
      if now != .inbox && selecting { exitSelection() }
    }
    .onChange(of: grouping) { _, now in OverviewPrefs.grouping = now }
    .onChange(of: waitingItems.isEmpty) { _, empty in
      if empty && selecting { exitSelection() }
    }
    .task(id: OverviewRow.key(rows)) { await app.overview.refresh(rows) }
    #if DEBUG
      .task(id: waitingItems.map(\.id)) {
        guard HomeGallery.startInBatch, !waitingItems.isEmpty else { return }
        let safe = waitingItems.filter { $0.isBatchEligible(asks) }.map(\.id)
        guard !safe.isEmpty else { return }
        selecting = true
        selectedIds.formUnion(safe)
      }
    #endif
  }

  private func exitSelection() {
    withAnimation(.snappy(duration: 0.22)) {
      selecting = false
      selectedIds.removeAll()
    }
  }

  /// Sends Allow once or Deny to every checked safe permission. A single biometric confirmation
  /// covers an Allow batch when "Verify before allowing" is enabled; failures stay in the list
  /// with their reason.
  private func runBatch(_ items: [NeedItem], allow: Bool) {
    guard !batchBusy, !items.isEmpty else { return }
    let asks = app.requests.asks
    let targets:
      [(id: String, host: HostModel, sessionId: String, entryId: String, requestId: String, optionId: String)] =
        items.compactMap { item in
          guard let batch = item.batchPermission(asks), let permission = batch.tool.permission else { return nil }
          let option: PendingPermission.Option? =
            allow
            ? permission.options.first { $0.kind == .allowOnce }
            : (permission.options.first { $0.kind == .rejectOnce } ?? permission.options.first { !$0.kind.allows })
          guard let option else { return nil }
          return (item.id, item.host, batch.sessionId, batch.entryId, permission.requestId, option.id)
        }
    guard !targets.isEmpty else { return }

    batchBusy = true
    Task { @MainActor in
      defer { batchBusy = false }
      if allow, !(await AppLock.mayAllow()) { return }
      for target in targets {
        asks.answered(target.host, target.sessionId, entryId: target.entryId)
        selectedIds.remove(target.id)
      }
      await withTaskGroup(of: Void.self) { group in
        for target in targets {
          group.addTask {
            do {
              try await target.host.client.respondToPermission(
                target.sessionId, requestId: target.requestId, optionId: target.optionId, note: nil)
            } catch let error as HostRequestError where error.answeredAlready || error.code == "not_found" {
            } catch {
              await MainActor.run {
                asks.answerFailed(
                  target.host, target.sessionId, entryId: target.entryId, target.host.words(for: error))
              }
            }
          }
        }
      }
      exitSelection()
    }
  }

  /// The rows under their state's heading, or under their project's. Timeline's headings sit
  /// closer to its rows, whose tracks already part them, on the chart's margins.
  @ViewBuilder
  private func grouped<Row: View>(
    _ rows: [OverviewRow], timeline: Bool = false, @ViewBuilder row: @escaping (OverviewRow) -> Row
  ) -> some View {
    switch grouping {
    case .state:
      ForEach(OverviewState.allCases, id: \.self) { state in
        let list = rows.filter { $0.state == state }
        if !list.isEmpty {
          if timeline {
            OverviewStateHeader(
              state: state, count: list.count, top: 16, bottom: 2, inset: OverviewTimelineRow.inset)
          } else {
            OverviewStateHeader(state: state, count: list.count)
          }
          ForEach(list) { row($0) }
        }
      }
    case .project:
      ForEach(projects(rows), id: \.key) { project in
        OverviewProjectHeader(name: project.name, rows: project.rows, icon: project.icon, scratch: project.scratch)
        ForEach(project.rows) { row($0) }
      }
    }
  }

  /// The rows by computer and project, in the order their first row comes.
  private func projects(_ rows: [OverviewRow]) -> [(
    key: String, name: String, icon: ProjectIcon?, scratch: Bool, rows: [OverviewRow]
  )] {
    var out: [(key: String, name: String, icon: ProjectIcon?, scratch: Bool, rows: [OverviewRow])] = []
    for row in rows {
      let scratch = row.node.scratch
      let key = scratch ? "\(row.host.id)/" : "\(row.host.id)/\(row.node.projectPath)"
      if let index = out.firstIndex(where: { $0.key == key }) {
        out[index].rows.append(row)
      } else {
        var name = scratch ? String(localized: "No project") : row.host.projectName(row.node.projectPath)
        if app.hosts.count > 1 { name += " · \(row.host.displayName)" }
        let icon = scratch ? nil : row.host.projectIcon(row.node.projectPath)
        out.append((key, name, icon, scratch, [row]))
      }
    }
    return out
  }
}

/// A row of Flow: the title and its time, where it comes from, its steps, what it is at when that
/// is more than the step, what it made, and its sub-sessions to unfold. A tap opens it.
struct OverviewFlowRow: View {
  let row: OverviewRow
  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var open = false

  var body: some View {
    let facts = app.overview.facts(row, hostCount: app.hosts.count)
    let subs = row.subSessions
    VStack(alignment: .leading, spacing: 0) {
      Button {
        OverviewOpen.row(row, app: app, regular: sizeClass == .regular)
      } label: {
        HStack(alignment: .top, spacing: 12) {
          OverviewMark(row: row).padding(.top, 1)
          VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
              Text(verbatim: facts.title).fontWeight(.medium).lineLimit(1)
              Spacer(minLength: 0)
              OverviewTime(row: row, since: facts.since)
            }
            Text(verbatim: facts.sub()).font(.footnote).foregroundStyle(.secondary).lineLimit(1).padding(.top, -3)
            OverviewStepStrip(steps: facts.steps)
            if row.state != .running { OverviewNow(state: row.state, text: facts.now) }
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(RowPressStyle())
      VStack(alignment: .leading, spacing: 5) {
        if !facts.outputs.isEmpty { OverviewOutputs(outputs: facts.outputs, host: row.host) }
        if !subs.isEmpty {
          Button {
            withAnimation(.snappy(duration: 0.25)) { open.toggle() }
          } label: {
            HStack(spacing: 5) {
              Image(icon: .chevronRight).font(Typography.icon(13))
                .rotationEffect(.degrees(open ? 90 : 0))
              Text("\(subs.count) sub-sessions")
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
        }
      }
      .padding(.leading, 40)
      .padding(.top, facts.outputs.isEmpty && subs.isEmpty ? 0 : 5)
      if open {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(subs) { OverviewSubRow(child: $0, host: row.host) }
        }
        .padding(.leading, 40)
        .padding(.top, 2)
      }
    }
    .padding(.horizontal, 24)
    .padding(.vertical, 10)
    .opacity(row.host.isOffline ? 0.45 : 1)
  }
}

/// Where a row leads: its session or its task.
enum OverviewOpen {
  static func row(_ row: OverviewRow, app: AppModel, regular: Bool) {
    switch row.node.kind {
    case .task(let task): app.open(TaskRef(hostId: row.host.id, taskId: task.id))
    case .session(let summary):
      app.open(SessionRef(hostId: row.host.id, sessionId: summary.id), regular: regular)
    }
  }
}

// MARK: Inbox

/// Waiting requests (one row per request, answering via the request sheet or batch Select),
/// followed by Ready to deliver (one row per session/task) and folded Running / Stopped groups.
struct OverviewInbox: View {
  let rows: [OverviewRow]
  let waitingItems: [NeedItem]
  @Binding var filter: InboxRequestCategory
  let selecting: Bool
  @Binding var selectedIds: Set<String>
  @Environment(AppModel.self) private var app
  @State private var unfolded: Set<OverviewState> = []

  var body: some View {
    let asks = app.requests.asks
    let counts = InboxRequestRow.filterCounts(for: waitingItems.map { $0.inboxKind(asks) })
    let shownWaiting = waitingItems.filter { $0.inboxKind(asks).matches(filter) }
    let safeIds = shownWaiting.filter { $0.isBatchEligible(asks) }.map(\.id)
    let readyRows = rows.filter { $0.state == .ready }
    let hasWaiting = !waitingItems.isEmpty

    VStack(alignment: .leading, spacing: 0) {
      if hasWaiting {
        OverviewInboxFilters(counts: counts, filter: $filter)
          .padding(.top, 4)
        OverviewStateHeader(
          state: .you,
          count: filter == .all ? waitingItems.count : shownWaiting.count,
          top: 14
        ) {
          if selecting {
            Button("Select all safe permissions") {
              withAnimation(.snappy(duration: 0.18)) {
                selectedIds.formUnion(safeIds)
              }
            }
            .font(Typography.scaled(13, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
            .buttonStyle(.plain)
            .disabled(safeIds.isEmpty)
          }
        }
        if shownWaiting.isEmpty {
          Text("No matching requests.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        } else {
          ForEach(shownWaiting) { item in
            OverviewRequestRow(
              item: item,
              selecting: selecting,
              selected: selectedIds.contains(item.id),
              onTap: {
                if selecting {
                  guard item.isBatchEligible(asks) else { return }
                  withAnimation(.snappy(duration: 0.16)) {
                    if selectedIds.contains(item.id) {
                      selectedIds.remove(item.id)
                    } else {
                      selectedIds.insert(item.id)
                    }
                  }
                } else {
                  app.requests.openSheet(on: item.id, filter: filter)
                }
              }
            )
          }
        }
      }

      if !readyRows.isEmpty {
        OverviewStateHeader(state: .ready, count: readyRows.count, top: hasWaiting ? 22 : 4)
        ForEach(readyRows) { row in
          OverviewInboxRow(row: row)
            .opacity(selecting ? 0.45 : 1)
            .disabled(selecting)
        }
      }

      if !hasWaiting && readyRows.isEmpty {
        Text("Nothing needs you right now.").foregroundStyle(.secondary)
          .padding(.horizontal, 24).padding(.top, 28)
      }

      let rest = rows.filter { $0.state == .running || $0.state == .stopped }
      if !rest.isEmpty {
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 24).padding(.top, 14)
      }
      ForEach([OverviewState.running, .stopped], id: \.self) { state in
        let list = rows.filter { $0.state == state }
        if !list.isEmpty {
          folded(state, list)
            .opacity(selecting ? 0.45 : 1)
            .disabled(selecting)
          if unfolded.contains(state) {
            ForEach(list) { row in
              OverviewInboxRow(row: row)
                .opacity(selecting ? 0.45 : 1)
                .disabled(selecting)
            }
          }
        }
      }
    }
  }

  private func folded(_ state: OverviewState, _ list: [OverviewRow]) -> some View {
    let open = unfolded.contains(state)
    return Button {
      withAnimation(.snappy(duration: 0.25)) {
        if open { unfolded.remove(state) } else { unfolded.insert(state) }
      }
    } label: {
      HStack(spacing: 12) {
        Bubble {
          if state == .running {
            DotMatrix(size: 14)
          } else {
            Image(icon: .alert).font(Typography.icon(16)).foregroundStyle(Palette.dangerStrong)
          }
        }
        Group {
          if state == .running { Text("\(list.count) running") } else { Text("\(list.count) stopped") }
        }
        .fontWeight(.medium)
        .fixedSize()
        Text(verbatim: names(list)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        Spacer(minLength: 0)
        Image(icon: .chevronDown).font(Typography.icon(14)).foregroundStyle(.tertiary)
          .rotationEffect(.degrees(open ? 180 : 0))
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 10)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
  }

  private func names(_ list: [OverviewRow]) -> String {
    list.map { row in
      switch row.node.kind {
      case .task(let task): task.title
      case .session(let summary): summary.shownTitle
      }
    }
    .formatted(.list(type: .and).locale(ShownLanguage.locale))
  }
}

/// Scrollable Inbox filter chips above Needs you: All, Permissions, Questions, Plans, with counts.
private struct OverviewInboxFilters: View {
  let counts: [InboxRequestCategory: Int]
  @Binding var filter: InboxRequestCategory

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        chip(.all, Text("All"), counts[.all] ?? 0)
        chip(.permissions, Text(LocalizedStringResource("Inbox filter: Permissions", defaultValue: "Permissions")), counts[.permissions] ?? 0)
        chip(.questions, Text(LocalizedStringResource("Inbox filter: Questions", defaultValue: "Questions")), counts[.questions] ?? 0)
        chip(.plans, Text("Plans"), counts[.plans] ?? 0)
      }
      .padding(.horizontal, 20)
    }
    .sensoryFeedback(.selection, trigger: filter)
  }

  private func chip(_ category: InboxRequestCategory, _ title: Text, _ count: Int) -> some View {
    let on = category == filter
    return Button {
      withAnimation(.snappy(duration: 0.2)) { filter = category }
    } label: {
      HStack(spacing: 6) {
        title.fontWeight(.medium)
        Text(count, format: .number).monospacedDigit().opacity(on ? 0.7 : 1)
          .foregroundStyle(on ? Palette.onFill : Palette.ink3)
      }
      .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
      .foregroundStyle(on ? Palette.onFill : Palette.ink2)
      .padding(.horizontal, 12)
      .frame(height: 32)
      .background(on ? Palette.inkFill : Palette.subtle, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// One waiting request row in Overview Inbox: agent mark, single-line title (mono command for shell
/// permissions, question text, plan title, or request bar line), kind and session name (with
/// "Permission / Destructive" in danger color), waiting age on the right, and computer pill when
/// multiple hosts are shown.
struct OverviewRequestRow: View {
  let item: NeedItem
  let selecting: Bool
  let selected: Bool
  let onTap: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    let asks = app.requests.asks
    let ask = item.ask(asks)
    let view = app.requests.view(item)
    let eligible = item.isBatchEligible(asks)
    let bot = item.bot(in: app)
    let failure = item.sessionId.flatMap { asks.failure(item.host, $0, entryId: item.entryId) }

    Button(action: onTap) {
      HStack(alignment: .top, spacing: 12) {
        if selecting {
          ChoiceMark(multi: true, on: eligible && selected)
            .opacity(eligible ? 1 : 0.32)
            .padding(.top, 6)
        }
        NeedMark(item: item, bot: bot, size: 28)
          .padding(.top, 1)
        VStack(alignment: .leading, spacing: 3) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            titleView(ask: ask, asks: asks, view: view)
              .lineLimit(1)
              .truncationMode(.tail)
            Spacer(minLength: 0)
            TimelineView(.periodic(from: .now, by: 30)) { context in
              let ago =
                item.host.state.isConnected
                ? RelativeTime.short(item.askedAt, now: context.date)
                : RelativeTime.clock(item.askedAt)
              Text(verbatim: ago)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
            }
          }
          HStack(spacing: 0) {
            subtitleView(ask: ask)
              .font(.footnote)
              .lineLimit(1)
              .truncationMode(.tail)
            Spacer(minLength: 0)
              .layoutPriority(-2)
            HomeHostFact(host: item.host, compact: true, leadingSpacing: 8, ignoreFilter: true)
          }
          if let failure, !failure.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
              Image(icon: .alert).font(Typography.icon(12))
              Text(verbatim: failure).lineLimit(2)
            }
            .font(.footnote)
            .foregroundStyle(Palette.danger)
            .padding(.top, 2)
          }
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 10)
      .background(selecting && eligible && selected ? Palette.controlTint : .clear)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .disabled(selecting && !eligible)
    .opacity(item.host.isOffline ? 0.45 : 1)
    .accessibilityAddTraits(selecting && eligible && selected ? .isSelected : [])
  }

  @ViewBuilder private func titleView(ask: OpenRequest?, asks: PendingAsks, view: TaskView?) -> some View {
    switch ask {
    case .permission(let tool):
      if tool.toolKind == .execute {
        Text(verbatim: InboxRequestFormatter.commandTitle(tool.rawInput ?? tool.title))
          .font(Typography.mono(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
      } else {
        OpenRequest.permission(tool).headline(computer: item.host.displayName, folder: item.folder, mono: 14)
          .font(Typography.body)
          .foregroundStyle(Palette.ink)
      }
    case .questions(let tool):
      Text(verbatim: tool.permission?.questions?.first?.question ?? tool.question ?? tool.title)
        .fontWeight(.medium)
        .foregroundStyle(Palette.ink)
    case .plan(let tool):
      Text(
        verbatim: InboxRequestFormatter.planTitle(markdown: tool.permission?.plan?.markdown)
          ?? String(localized: "Plan ready")
      )
      .fontWeight(.medium)
      .foregroundStyle(Palette.ink)
    default:
      item.line(asks, view: view, mono: 14)
        .fontWeight(.medium)
        .foregroundStyle(Palette.ink)
    }
  }

  private func subtitleView(ask: OpenRequest?) -> Text {
    let sessionName = item.name(in: app)
    if case .permission(let tool) = ask, tool.effectivePermissionRisk == .destructive {
      let destructive = (Text("Permission") + Text(verbatim: " · ") + Text("Destructive"))
        .foregroundStyle(Palette.danger)
        .fontWeight(.medium)
      return destructive + Text(verbatim: " · \(sessionName)").foregroundStyle(Palette.ink3)
    }
    return (kindLabel(ask) + Text(verbatim: " · \(sessionName)"))
      .foregroundStyle(Palette.ink3)
  }

  private func kindLabel(_ ask: OpenRequest?) -> Text {
    if case .task = item.kind { return Text("Task") }
    if item.suggestion(app.requests.asks) != nil { return Text("Workflow") }
    guard let ask else { return Text("Request") }
    switch ask {
    case .permission: return Text("Permission")
    case .questions: return Text(LocalizedStringResource("Inbox request kind: Question", defaultValue: "Question"))
    case .plan: return Text("Plan")
    case .settings: return Text("Settings")
    case .surface(let e): return e.surface == .terminal ? Text("Terminal") : Text("Browser")
    case .device: return Text("Device")
    case .projectMcp, .mcpChange, .mcpAsk: return Text(verbatim: "MCP")
    case .botChange, .botTargetAccess, .botSshAccess: return Text("Bot")
    case .sshAccess, .sshExec, .sshRollout: return Text(verbatim: "SSH")
    case .routineChange: return Text("Routine")
    case .projectHooks: return Text("Hooks")
    case .memory: return Text("Memory")
    case .control: return Text("Control")
    case .hostRequest(let e):
      switch e.subject {
      case .site: return Text("Browser")
      case .app: return Text("App")
      case .computerSetup: return Text("Computer use")
      }
    case .publish: return Text("Marketplace")
    case .report: return Text("Report")
    case .suggestion: return Text("Workflow")
    case .genui: return Text("Request")
    }
  }
}

/// Bottom action bar replacing the view switcher while safe permissions are checked in Inbox.
private struct OverviewBatchBar: View {
  let count: Int
  let busy: Bool
  let onDeny: () -> Void
  let onAllow: () -> Void

  var body: some View {
    CardAnswers {
      Button(action: onDeny) {
        Label {
          Text("Deny all (\(count))").minimumScaleFactor(0.82)
        } icon: {
          Image(icon: .close).foregroundStyle(Palette.dangerStrong)
        }
      }
      .buttonStyle(.card(.secondary))

      Button(action: onAllow) {
        Label {
          Text("Allow all once (\(count))").minimumScaleFactor(0.82)
        } icon: {
          Image(icon: .check)
        }
      }
      .buttonStyle(.card(.primary))
    }
    .disabled(busy)
    .padding(8)
    .kettuGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), fallback: .tray)
  }
}

struct OverviewInboxRow: View {
  let row: OverviewRow
  @Environment(AppModel.self) private var app

  var body: some View {
    let facts = app.overview.facts(row, hostCount: app.hosts.count)
    Button {
      app.open(.overviewDetail(hostId: row.host.id, parentId: row.node.parentId))
    } label: {
      HStack(alignment: .top, spacing: 12) {
        OverviewMark(row: row).padding(.top, 1)
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 8) {
            Text(verbatim: facts.title).fontWeight(.medium).lineLimit(1)
            Spacer(minLength: 0)
            OverviewTime(row: row, since: facts.since)
            Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
          }
          Text(verbatim: facts.sub()).font(.footnote).foregroundStyle(Palette.ink3).lineLimit(1).padding(.top, -2)
          OverviewNow(state: row.state, text: facts.now).padding(.top, 3)
          if !facts.outputs.isEmpty {
            OverviewOutputs(outputs: facts.outputs, host: row.host, opens: false).padding(.top, 4)
          }
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 9)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .opacity(row.host.isOffline ? 0.45 : 1)
  }
}

/// The view switch at the thumb, where the tab bar sits on the tabs: a glass segment.
private struct OverviewViewBar: View {
  @Binding var layout: OverviewLayout
  @Namespace private var space

  var body: some View {
    HStack(spacing: 0) {
      item(.inbox, Text("Inbox"))
      item(.flow, Text("Flow"))
      item(.timeline, Text("Timeline"))
    }
    .padding(4)
    .kettuGlass(in: Capsule(), interactive: true)
    .sensoryFeedback(.selection, trigger: layout)
  }

  private func item(_ value: OverviewLayout, _ title: Text) -> some View {
    Button {
      withAnimation(.snappy(duration: 0.25)) { layout = value }
    } label: {
      title
        .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
        .foregroundStyle(layout == value ? Palette.ink : Palette.ink2)
        .padding(.horizontal, 21)
        .frame(height: 44)
        .background {
          if layout == value {
            Capsule().fill(Palette.raised).shadow(color: .black.opacity(0.1), radius: 3, y: 1)
              .matchedGeometryEffect(id: "on", in: space)
          }
        }
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(layout == value ? .isSelected : [])
  }
}

/// Nothing to show: the Overview's mark on a tile, All quiet and what shows here, a third of the
/// way down the page.
private struct OverviewEmpty: View {
  var body: some View {
    GeometryReader { geo in
      content.padding(.top, geo.size.height * 0.34).frame(maxWidth: .infinity)
    }
  }

  private var content: some View {
    VStack(spacing: 0) {
      Tile(icon: .overview, size: .large)
      Text("All quiet")
        .font(Typography.scaled(20, .semibold, relativeTo: .title3))
        .foregroundStyle(Palette.ink)
        .padding(.top, 16)
      Text(
        "Tasks and sessions show here while they run, wait for you, stop, or finish with something you have not seen."
      )
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink2)
      .multilineTextAlignment(.center)
      .lineSpacing(3)
      .padding(.top, 6)
    }
    .padding(.horizontal, 36)
  }
}
