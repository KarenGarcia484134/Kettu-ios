import KettuKit
import SwiftUI

/// Pushed Overview detail page for a workflow task, session / Bot work item, or routine.
/// Fetches full detail (`tasks.get` / `sessions.outputs`) strictly on demand when opened.
struct OverviewDetailPage: View {
  let route: OverviewDetailRoute

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns

  @State private var loadedTaskView: TaskView?
  @State private var selectedStepId: String?
  @State private var replyText = ""
  @State private var busy = false
  @State private var inlineError: String?
  @State private var loadError: String?
  @State private var confirmingStopWorkflow = false
  @State private var awaitingSendBackReason = false
  @State private var pendingSendBackRoundId: String?
  @State private var documentExcerpts: [String: String] = [:]
  @State private var loadingDocuments: Set<String> = []
  @State private var userScrolledWorkflow = false
  @State private var workflowVisibleBottom: CGFloat = 0
  @State private var waitingPanelBottom: CGFloat = 0
  @FocusState private var replyFocused: Bool

  var body: some View {
    Group {
      switch route {
      case .workflow(let hostId, let taskId):
        if let host = app.host(hostId) {
          workflowBody(host: host, taskId: taskId)
        } else {
          missingState
        }
      case .session(let hostId, let sessionId):
        if let host = app.host(hostId) {
          sessionBody(host: host, sessionId: sessionId)
        } else {
          missingState
        }
      case .routine(let hostId, let routineId):
        if let host = app.host(hostId) {
          routineBody(host: host, routineId: routineId)
        } else {
          missingState
        }
      }
    }
    .background(Palette.app.ignoresSafeArea())
    .kettuScrollEdgeSoftTop()
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .task(id: detailLoadTrigger) {
      await loadDetailOnDemand()
    }
    .onChange(of: selectedStepId) { _, _ in
      awaitingSendBackReason = false
      pendingSendBackRoundId = nil
    }
  }

  private var detailLoadTrigger: String {
    let connected = app.host(route.hostId)?.state.isConnected == true
    return "\(route)|\(connected)"
  }

  // MARK: - On-Demand Detail Fetch

  private func loadDetailOnDemand() async {
    loadError = nil
    switch route {
    case .workflow(let hostId, let taskId):
      guard let host = app.host(hostId), host.state.isConnected else { return }
      do {
        let view = try await host.client.task(taskId)
        loadedTaskView = view
        if selectedStepId == nil {
          selectedStepId = defaultStepId(in: view)
        }
        if view.summary.unread {
          _ = try? await host.client.updateTask(taskId, unread: false)
        }
      } catch {
        if !Task.isCancelled {
          loadError = host.words(for: error)
        }
      }
    case .session(let hostId, let sessionId):
      guard let host = app.host(hostId), host.state.isConnected else { return }
      let updatedAt = host.summary(sessionId)?.updatedAt ?? 0
      await app.overview.loadSessionOutputs(host: host, sessionId: sessionId, updatedAt: updatedAt)
      if host.summary(sessionId)?.attention == .unread {
        try? await host.client.markUnread(sessionId, unread: false)
      }
    case .routine(let hostId, _):
      guard let host = app.host(hostId), host.state.isConnected else { return }
      await app.requests.routines.load(host)
    }
  }

  private func defaultStepId(in view: TaskView) -> String? {
    for target in [StepState.needsYou, .running, .error] {
      if let match = view.steps.first(where: { $0.state == target }) {
        return match.id
      }
    }
    return view.steps.last?.id ?? view.workflow.steps.first?.id
  }

  // MARK: - Workflow Detail (Vertical Flowchart + Tappable Step Panel)

  private func workflowBody(host: HostModel, taskId: String) -> some View {
    let summary = host.tasks[taskId] ?? loadedTaskView?.summary
    let title = summary?.title ?? String(localized: "Workflow")
    let subtitle = workflowSubtitle(host: host, summary: summary)
    let activeStepId = selectedStepId ?? loadedTaskView.flatMap(defaultStepId)
    let activeStepWaits =
      loadedTaskView?.needs.contains(where: { $0.stepId == activeStepId }) == true
    let activeDocKey: String = {
      guard let view = loadedTaskView, let stepId = activeStepId,
        let need = view.needs.first(where: { $0.stepId == stepId }),
        case .review(_, let roundId) = need,
        let doc = view.rounds.first(where: { $0.id == roundId })?.document
      else { return "" }
      let k = "\(host.id)/\(doc.artifactId)@\(doc.version)"
      return "\(k)|\(documentExcerpts[k] != nil)"
    }()

    return ScrollViewReader { scrollProxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if let view = loadedTaskView {
            if !view.text.isEmpty {
              Text(verbatim: view.text)
                .font(Typography.scaled(16, relativeTo: .body))
                .foregroundStyle(Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            }

            OverviewVerticalFlowchart(
              view: view,
              host: host,
              selectedStepId: Binding(
                get: { activeStepId },
                set: { selectedStepId = $0 }
              )
            )

            if let stepId = activeStepId {
              VStack(spacing: 0) {
                workflowStepPanel(host: host, view: view, stepId: stepId)
                Color.clear
                  .frame(height: 12)
                  .id("overview-active-step-panel-bottom")
              }
              .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .scrollView).maxY
              } action: { _, maxY in
                waitingPanelBottom = maxY
              }
            }

            workflowPropertiesCard(host: host, summary: view.summary)

            if let deliverables = view.deliverables, !deliverables.isEmpty {
              workflowDeliverablesSection(host: host, taskId: taskId, deliverables: deliverables)
            }
          } else if let summary {
            if !summary.steps.isEmpty {
              OverviewMiniFlowchart(task: summary, host: host, mode: .expanded)
            }
            if !host.state.isConnected {
              Banner(tone: .warn, icon: .wifiOff) {
                Text("Reconnecting to \(host.displayName)")
              }
            } else if let loadError, !loadError.isEmpty {
              Banner(tone: .bad, icon: .alert) {
                HStack(spacing: 10) {
                  Text(verbatim: loadError).fixedSize(horizontal: false, vertical: true)
                  Spacer(minLength: 4)
                  Button("Retry") {
                    Task { await loadDetailOnDemand() }
                  }
                  .buttonStyle(.secondary)
                }
              }
            } else {
              ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            }
            workflowPropertiesCard(host: host, summary: summary)
          } else {
            if !host.state.isConnected {
              Banner(tone: .warn, icon: .wifiOff) {
                Text("Reconnecting to \(host.displayName)")
              }
            } else if let loadError, !loadError.isEmpty {
              Banner(tone: .bad, icon: .alert) {
                HStack(spacing: 10) {
                  Text(verbatim: loadError).fixedSize(horizontal: false, vertical: true)
                  Spacer(minLength: 4)
                  Button("Retry") {
                    Task { await loadDetailOnDemand() }
                  }
                  .buttonStyle(.secondary)
                }
              }
            } else {
              ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            }
          }

          if let inlineError, !inlineError.isEmpty {
            Banner(tone: .bad, icon: .alert) {
              Text(verbatim: inlineError).fixedSize(horizontal: false, vertical: true)
            }
          }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 32)
        .frame(maxWidth: 640, alignment: .leading)
        .frame(maxWidth: .infinity)
      }
      .onScrollGeometryChange(for: CGFloat.self) { geo in
        geo.containerSize.height - geo.contentInsets.bottom
      } action: { _, bottom in
        workflowVisibleBottom = bottom
      }
      .onScrollPhaseChange { _, newPhase in
        if newPhase == .interacting {
          userScrolledWorkflow = true
        }
      }
      .task(id: "\(activeStepId ?? "")|\(activeStepWaits)|\(activeDocKey)") {
        guard activeStepWaits, !userScrolledWorkflow else { return }
        // Let the flowchart and optional document excerpt finish laying out before measuring overlap.
        try? await Task.sleep(for: .milliseconds(160))
        guard !Task.isCancelled, !userScrolledWorkflow else { return }
        if workflowVisibleBottom <= 0 || waitingPanelBottom > workflowVisibleBottom - 2 {
          withAnimation(.snappy(duration: 0.28)) {
            scrollProxy.scrollTo("overview-active-step-panel-bottom", anchor: .bottom)
          }
        }
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let view = loadedTaskView {
        workflowFooter(host: host, view: view, selectedStepId: activeStepId)
      }
    }
    .kettuNavigationTitle(
      Text(verbatim: title),
      subtitle: subtitle.isEmpty ? nil : Text(verbatim: subtitle),
      ground: Palette.app,
      subtitleTruncation: .tail
    )
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          app.open(TaskRef(hostId: host.id, taskId: taskId))
        } label: {
          Image(icon: .openLink)
            .frame(minWidth: 32, minHeight: 32)
        }
        .accessibilityLabel("Open task")
      }
    }
    .alert(
      String(localized: "Stop \u{201C}\(title)\u{201D}?"),
      isPresented: $confirmingStopWorkflow
    ) {
      Button("Keep going", role: .cancel) {}
      Button("Stop", role: .destructive) {
        stopWorkflow(host: host, taskId: taskId)
      }
    } message: {
      Text("Running steps will stop and cannot be resumed. Step sessions, worktrees, and branches are kept.")
    }
  }

  @ViewBuilder
  private func workflowStepPanel(host: HostModel, view: TaskView, stepId: String) -> some View {
    if let facts = TaskStepFacts(view, stepId) {
      let need = view.needs.first { $0.stepId == stepId }
      if facts.state == .needsYou, let need {
        workflowNeedCard(host: host, view: view, facts: facts, need: need)
      } else {
        workflowStepInfoCard(host: host, view: view, facts: facts, stepId: stepId)
      }
    }
  }

  private func workflowNeedCard(
    host: HostModel,
    view: TaskView,
    facts: TaskStepFacts,
    need: TaskNeed
  ) -> some View {
    let stepName = TaskWords.step(view, facts.step.id)
    let connected = host.state.isConnected

    return VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 8) {
        Text("Needs you")
          .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
          .foregroundStyle(Palette.att)
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          .background(Palette.attTint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        Text(stepName)
          .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
        if let ended = facts.round?.endedAt {
          let waitMs = max(60_000, host.clock.hostMs() - ended)
          Text("Waiting \(InboxTimeFormat.duration(waitMs))")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
        Spacer(minLength: 0)
      }

      switch need {
      case .review(_, let roundId):
        let pendingKey = app.overviewStore.pendingWorkflowAnswerKey(
          hostId: host.id, taskId: view.summary.id, roundId: roundId)
        if let pending = app.overviewStore.pendingWorkflowAnswers[pendingKey] {
          pendingAnswerStatusRow(pending)
        } else {
          let round = view.rounds.first(where: { $0.id == roundId })
          let reviewTitle = round?.document?.title ?? String(localized: "Review \(stepName)")
          Text(verbatim: reviewTitle)
            .font(Typography.scaled(17.5, .semibold, relativeTo: .headline))
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)

          if let note = round?.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            Text(verbatim: note)
              .font(Typography.scaled(14, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
              .lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
          }

          if let round, let doc = round.document {
            let docKey = "\(host.id)/\(doc.artifactId)@\(doc.version)"
            let excerpt = documentExcerpts[docKey]
            let isLoading = loadingDocuments.contains(docKey)

            Button {
              app.open(
                .taskDocument(TaskRef(hostId: host.id, taskId: view.summary.id), roundId: roundId, toReview: true))
            } label: {
              VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                  Image(icon: .note).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
                  Text(verbatim: "\(doc.title), \(String(localized: "v\(doc.version)"))")
                    .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
                  Spacer(minLength: 0)
                  Image(icon: .external).font(Typography.icon(12)).foregroundStyle(Palette.faint)
                }

                if let excerpt, !excerpt.isEmpty {
                  Text(verbatim: excerpt)
                    .font(Typography.scaled(13.5, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink)
                    .lineSpacing(2)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                } else if isLoading {
                  HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Loading document preview…")
                      .font(Typography.scaled(13, relativeTo: .footnote))
                      .foregroundStyle(Palette.ink3)
                  }
                }
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 10)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(RowPressStyle())
            .task(id: docKey) {
              await loadDocumentExcerpt(host: host, document: doc, key: docKey)
            }
          }

          let openFullDoc: (() -> Void)? =
            round?.document != nil
            ? {
              app.open(
                .taskDocument(TaskRef(hostId: host.id, taskId: view.summary.id), roundId: roundId, toReview: true))
            }
            : nil

          ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
              if let openFullDoc {
                Button(action: openFullDoc) {
                  HStack(spacing: 5) {
                    Image(icon: .note).font(Typography.icon(15))
                    Text("Read full document")
                      .font(Typography.scaled(14.5, .medium, relativeTo: .footnote))
                      .lineLimit(1)
                  }
                  .foregroundStyle(Palette.ink2)
                  .frame(minHeight: 44)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 4)
              }

              Button {
                handleSendBackTap(host: host, taskId: view.summary.id, roundId: roundId)
              } label: {
                Text("Send back…")
                  .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                  .padding(.horizontal, openFullDoc != nil ? 16 : 0)
                  .frame(maxWidth: openFullDoc == nil ? .infinity : nil, minHeight: 44)
                  .background(Palette.subtle, in: Capsule())
              }
              .buttonStyle(.plain)
              .disabled(!connected || busy)

              Button {
                submitReview(host: host, taskId: view.summary.id, roundId: roundId, approve: true)
              } label: {
                Text("Approve")
                  .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
                  .foregroundStyle(Palette.primaryInk)
                  .lineLimit(1)
                  .padding(.horizontal, openFullDoc != nil ? 20 : 0)
                  .frame(maxWidth: openFullDoc == nil ? .infinity : nil, minHeight: 44)
                  .background(Palette.primaryBg, in: Capsule())
              }
              .buttonStyle(.plain)
              .disabled(!connected || busy)
            }

            VStack(alignment: .leading, spacing: 10) {
              if let openFullDoc {
                Button(action: openFullDoc) {
                  HStack(spacing: 6) {
                    Image(icon: .note).font(Typography.icon(15))
                    Text("Read full document")
                      .font(Typography.scaled(14.5, .medium, relativeTo: .footnote))
                  }
                  .foregroundStyle(Palette.ink2)
                  .frame(minHeight: 44)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
              }

              HStack(spacing: 10) {
                Button {
                  handleSendBackTap(host: host, taskId: view.summary.id, roundId: roundId)
                } label: {
                  Text("Send back…")
                    .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Palette.subtle, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!connected || busy)

                Button {
                  submitReview(host: host, taskId: view.summary.id, roundId: roundId, approve: true)
                } label: {
                  Text("Approve")
                    .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
                    .foregroundStyle(Palette.primaryInk)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Palette.primaryBg, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!connected || busy)
              }
            }
          }
        }

      case .person(_, let roundId):
        let pendingKey = app.overviewStore.pendingWorkflowAnswerKey(
          hostId: host.id, taskId: view.summary.id, roundId: roundId)
        if let pending = app.overviewStore.pendingWorkflowAnswers[pendingKey] {
          pendingAnswerStatusRow(pending)
        } else {
          Text("Choose the outcome for \(stepName)")
            .font(Typography.scaled(17, .semibold, relativeTo: .headline))
            .foregroundStyle(Palette.ink)

          VStack(spacing: 8) {
            ForEach(facts.step.outcomes, id: \.name) { outcome in
              Button {
                submitOutcome(host: host, taskId: view.summary.id, roundId: roundId, outcome: outcome.name)
              } label: {
                HStack {
                  Text(verbatim: outcome.name)
                    .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
                    .foregroundStyle(Palette.ink)
                  Spacer(minLength: 0)
                  Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
              }
              .buttonStyle(RowPressStyle())
              .disabled(!connected || busy)
            }
          }
        }

      case .asking(_, _, let sessionId, _):
        Text("This step is waiting for your answer in its session.")
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
        Button("Open step session") {
          app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: splitCanDockColumns)
        }
        .buttonStyle(.primary)

      default:
        Text("Open the task to handle this step.")
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
        Button("Open task") {
          app.open(TaskRef(hostId: host.id, taskId: view.summary.id))
        }
        .buttonStyle(.primary)
      }
    }
    .padding(16)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .strokeBorder(Palette.attDot.opacity(0.55), lineWidth: 1.2)
    )
  }

  private func workflowStepInfoCard(
    host: HostModel,
    view: TaskView,
    facts: TaskStepFacts,
    stepId: String
  ) -> some View {
    let stepName = TaskWords.step(view, stepId)
    let isTodo = facts.state == .notReached || facts.state == .waiting

    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 7) {
        Text(stepName)
          .font(Typography.scaled(16, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
        if let round = facts.round, round.n > 1 {
          Text("Round \(round.n)")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        }
        Spacer(minLength: 4)
        if !isTodo, let pick = facts.pick {
          AgentMark(pick.agentId, size: 15)
          Text(verbatim: host.agentName(pick.agentId))
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
        }
        if let round = facts.round, let dur = TaskWords.short(round, now: host.clock.hostTime(.now)) {
          Text(verbatim: dur)
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
      }

      if let sentBack = facts.round?.sentBack {
        let senderName = sentBack.by == "person" ? String(localized: "You") : TaskWords.step(view, sentBack.stepId)
        let reasonText = sentBack.note ?? sentBack.outcome ?? String(localized: "Changes requested")
        HStack(alignment: .top, spacing: 7) {
          Image(icon: .undo).font(Typography.icon(14)).foregroundStyle(Palette.warning).padding(.top, 2)
          Text("\(senderName) sent back: \(reasonText)")
            .font(Typography.scaled(14, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.warningTint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      }

      Text(stepDescription(view: view, facts: facts))
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(isTodo ? Palette.ink2 : Palette.ink)
        .fixedSize(horizontal: false, vertical: true)

      if !isTodo {
        HStack(spacing: 8) {
          if let round = facts.round, let doc = round.document {
            Button {
              app.open(
                .taskDocument(TaskRef(hostId: host.id, taskId: view.summary.id), roundId: round.id, toReview: false))
            } label: {
              HStack(spacing: 5) {
                Image(icon: .note).font(Typography.icon(14)).foregroundStyle(Palette.ink2)
                Text(verbatim: doc.title)
                  .font(Typography.scaled(14, .medium, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
              }
              .padding(.horizontal, 12)
              .frame(minHeight: 44)
              .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
          }

          if let sessionId = facts.round?.sessionId {
            Button {
              app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: splitCanDockColumns)
            } label: {
              HStack(spacing: 5) {
                Image(icon: .chat).font(Typography.icon(14)).foregroundStyle(Palette.ink2)
                Text("Open step session")
                  .font(Typography.scaled(14, .medium, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink)
              }
              .padding(.horizontal, 12)
              .frame(minHeight: 44)
              .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
    .padding(14)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
  }

  private func stepDescription(view: TaskView, facts: TaskStepFacts) -> String {
    if let note = facts.round?.note, !note.isEmpty { return note }
    switch facts.state {
    case .done: return String(localized: "Completed.")
    case .running: return String(localized: "Currently running.")
    case .needsYou: return String(localized: "Waiting for you.")
    case .error: return String(localized: "Stopped with an error.")
    case .waiting, .notReached, .unknown:
      if view.summary.status == .cancelled {
        return String(localized: "Not reached before this workflow was stopped.")
      }
      return facts.step.youReview
        ? String(localized: "Starts once earlier steps finish, then waits for your review.")
        : String(localized: "Starts once earlier steps finish.")
    }
  }

  private func workflowPropertiesCard(host: HostModel, summary: TaskSummary) -> some View {
    let whereText = [
      summary.projectPath.isEmpty ? String(localized: "No project") : host.projectName(summary.projectPath),
      host.displayName,
    ].joined(separator: ", ")

    return VStack(spacing: 8) {
      propRow(label: String(localized: "Workflow"), icon: .workflow, value: summary.shownWorkflowName)
      propRow(label: String(localized: "Where"), icon: .folder, value: whereText)
      propRow(
        label: String(localized: "Started"),
        icon: .clock,
        value: InboxTimeFormat.messageTime(host.clock.local(summary.createdAt))
      )
    }
    .padding(14)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }

  private func workflowDeliverablesSection(
    host: HostModel,
    taskId: String,
    deliverables: [TaskDeliveryEntry.Deliverable]
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Deliverables")
        .font(Typography.scaled(16, .semibold, relativeTo: .headline))
        .foregroundStyle(Palette.ink)
      VStack(spacing: 0) {
        ForEach(Array(deliverables.enumerated()), id: \.offset) { idx, item in
          if idx > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 44) }
          deliverableRow(host: host, item: item)
        }
      }
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
    }
  }

  @ViewBuilder
  private func deliverableRow(host: HostModel, item: TaskDeliveryEntry.Deliverable) -> some View {
    switch item {
    case .pullRequest(let url):
      Button {
        if let parsed = URL(string: url) { openURL(parsed) }
      } label: {
        deliverableRowContent(icon: .pr, title: String(localized: "Pull request"), subtitle: url)
      }
      .buttonStyle(RowPressStyle())
    case .document(let artifactId, let version, let title):
      Button {
        app.open(.artifact(hostId: host.id, id: artifactId, sheet: nil))
      } label: {
        deliverableRowContent(icon: .note, title: title, subtitle: String(localized: "Artifact, v\(version)"))
      }
      .buttonStyle(RowPressStyle())
    case .file(let title, let detail, let path):
      deliverableRowContent(icon: .file, title: title, subtitle: detail ?? path)
    case .link(let title, let detail, let url):
      Button {
        if let parsed = URL(string: url) { openURL(parsed) }
      } label: {
        deliverableRowContent(icon: .globe, title: title, subtitle: detail ?? url)
      }
      .buttonStyle(RowPressStyle())
    }
  }

  private func deliverableRowContent(icon: ImageResource, title: String, subtitle: String) -> some View {
    HStack(spacing: 12) {
      Image(icon: icon)
        .font(Typography.icon(18))
        .foregroundStyle(Palette.ink2)
        .frame(width: 20)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: title)
          .font(Typography.scaled(15.5, .medium, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        if !subtitle.isEmpty {
          Text(verbatim: subtitle)
            .font(Typography.scaled(13, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 14)
    .frame(minHeight: 52)
    .contentShape(Rectangle())
  }

  @ViewBuilder
  private func workflowFooter(host: HostModel, view: TaskView, selectedStepId: String?) -> some View {
    if view.summary.status == .running {
      let stepLabel = selectedStepId.map { TaskWords.step(view, $0) }
      let placeholder: String =
        if awaitingSendBackReason {
          String(localized: "Say why you’re sending it back…")
        } else {
          stepLabel.map { String(localized: "Add a note for \u{201C}\($0)\u{201D}…") }
            ?? String(localized: "Add a note…")
        }
      detailFooterBar(
        placeholder: placeholder,
        connected: host.state.isConnected,
        showStop: true,
        onSend: { note in
          if awaitingSendBackReason, let roundId = pendingSendBackRoundId {
            submitReview(host: host, taskId: view.summary.id, roundId: roundId, approve: false)
          } else {
            sendTaskNote(host: host, taskId: view.summary.id, text: note)
          }
        },
        onStop: {
          confirmingStopWorkflow = true
        }
      )
    }
  }

  @ViewBuilder
  private func pendingAnswerStatusRow(_ pending: DeferredWorkflowAnswerCoordinator.PendingEntry) -> some View {
    HStack(spacing: 10) {
      if pending.phase == .sending {
        ProgressView().controlSize(.small)
        Text("Sending…")
          .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
      } else {
        Image(icon: .clock)
          .font(Typography.icon(16, .medium))
          .foregroundStyle(Palette.ink2)
        Text(verbatim: pending.waitingMessage)
          .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 4)
      if pending.phase == .waiting {
        Button {
          app.overviewStore.undoPendingWorkflowAnswer(key: pending.key)
        } label: {
          Text("Undo")
            .font(Typography.scaled(14, .semibold, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(Palette.primaryBg, in: Capsule())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.vertical, 4)
  }

  private func loadDocumentExcerpt(host: HostModel, document: HandedDocument, key: String) async {
    guard documentExcerpts[key] == nil, !loadingDocuments.contains(key), host.state.isConnected else { return }
    loadingDocuments.insert(key)
    defer { loadingDocuments.remove(key) }
    do {
      let content = try await host.client.readArtifact(document.artifactId, version: document.version)
      guard content.type?.name == ArtifactTypeName.document.rawValue else { return }
      let bytes = try await host.client.artifactFile(
        document.artifactId, version: document.version, path: ArtifactTypeName.document.entry)
      let markdown = String(decoding: bytes, as: UTF8.self)
      if let excerpt = OverviewDocumentExcerpt.extract(markdown: markdown, title: document.title) {
        documentExcerpts[key] = excerpt
      }
    } catch {
      // Leave preview absent and keep the card tappable to open the full document.
    }
  }

  private func handleSendBackTap(host: HostModel, taskId: String, roundId: String) {
    let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      awaitingSendBackReason = true
      pendingSendBackRoundId = roundId
      replyFocused = true
      return
    }
    submitReview(host: host, taskId: taskId, roundId: roundId, approve: false)
  }

  private func submitReview(host: HostModel, taskId: String, roundId: String, approve: Bool) {
    guard !busy else { return }
    let note = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
    if !approve && note.isEmpty {
      awaitingSendBackReason = true
      pendingSendBackRoundId = roundId
      replyFocused = true
      return
    }
    inlineError = nil
    let savedDraft = replyText
    let taskTitle = loadedTaskView?.summary.title ?? host.tasks[taskId]?.title ?? String(localized: "Workflow")
    replyText = ""
    awaitingSendBackReason = false
    pendingSendBackRoundId = nil
    replyFocused = false
    app.overviewStore.scheduleWorkflowReview(
      host: host,
      taskId: taskId,
      roundId: roundId,
      taskTitle: taskTitle,
      approve: approve,
      note: note.isEmpty ? nil : note,
      in: app,
      onComplete: { updated in
        loadedTaskView = updated
      },
      onError: { err in
        inlineError = err
      },
      onUndo: {
        if !savedDraft.isEmpty { replyText = savedDraft }
      }
    )
  }

  private func submitOutcome(host: HostModel, taskId: String, roundId: String, outcome: String) {
    guard !busy else { return }
    let note = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
    inlineError = nil
    let savedDraft = replyText
    let taskTitle = loadedTaskView?.summary.title ?? host.tasks[taskId]?.title ?? String(localized: "Workflow")
    replyText = ""
    replyFocused = false
    app.overviewStore.scheduleWorkflowOutcome(
      host: host,
      taskId: taskId,
      roundId: roundId,
      taskTitle: taskTitle,
      outcome: outcome,
      note: note.isEmpty ? nil : note,
      in: app,
      onComplete: { updated in
        loadedTaskView = updated
      },
      onError: { err in
        inlineError = err
      },
      onUndo: {
        if !savedDraft.isEmpty { replyText = savedDraft }
      }
    )
  }

  private func sendTaskNote(host: HostModel, taskId: String, text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !busy else { return }
    busy = true
    inlineError = nil
    replyText = ""
    Task { @MainActor in
      defer { busy = false }
      do {
        let updated = try await host.client.addTaskNote(taskId, text: trimmed)
        loadedTaskView = updated
        host.applyTaskSummary(updated.summary)
      } catch {
        replyText = trimmed
        inlineError = host.words(for: error)
      }
    }
  }

  private func stopWorkflow(host: HostModel, taskId: String) {
    guard !busy else { return }
    busy = true
    inlineError = nil
    Task { @MainActor in
      defer { busy = false }
      do {
        let updated = try await host.client.cancelTask(taskId)
        loadedTaskView = updated
        host.applyTaskSummary(updated.summary)
      } catch {
        inlineError = host.words(for: error)
      }
    }
  }

  private func workflowSubtitle(host: HostModel, summary: TaskSummary?) -> String {
    let project = summary.flatMap { $0.projectPath.isEmpty ? nil : host.projectName($0.projectPath) }
    return [project, host.displayName].compactMap { $0 }.joined(separator: ", ")
  }

  // MARK: - Session / Bot Work Detail (Approval, Disconnected Resume, Steps, Deliverables)

  private func sessionBody(host: HostModel, sessionId: String) -> some View {
    let summary = host.summary(sessionId)
    let title = summary?.shownTitle ?? String(localized: "Session")
    let project = summary.flatMap { $0.scratch || $0.projectPath.isEmpty ? nil : host.projectName($0.projectPath) }
    let subtitle = [project, host.displayName].compactMap { $0 }.joined(separator: ", ")
    let waitingNeed = app.requests.items(in: app, on: [host]).first { $0.sessionId == sessionId }
    let outputs = app.overview.outputs(hostId: host.id, sessionId: sessionId)
    let isDisconnected = summary?.interrupted != nil
    let isRunning = summary?.working == true || summary?.status == .starting

    return ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if let desc = summary?.description, !desc.isEmpty {
          Text(verbatim: desc)
            .font(Typography.scaled(16, relativeTo: .body))
            .foregroundStyle(Palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
        }

        // Waiting request card (reuses NeedBody directly to preserve all security & Face ID rules).
        if let need = waitingNeed {
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
              Text("Needs you")
                .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
                .foregroundStyle(Palette.att)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Palette.attTint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
              Spacer(minLength: 0)
            }
            NeedBody(item: need, asks: app.requests.asks, view: app.requests.view(need), openBelow: true) {
              app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: splitCanDockColumns)
            }
            .disabled(!host.state.isConnected)
            .holdsAnswers(ofCards: [need.answersId(app.requests.view(need))], asks: app.requests.asks)
          }
          .padding(16)
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
              .strokeBorder(Palette.attDot.opacity(0.55), lineWidth: 1.2)
          )
        } else if isDisconnected, let summary {
          // Disconnected resume card.
          VStack(alignment: .leading, spacing: 8) {
            Text("Overview status: Interrupted")
              .font(Typography.scaled(17, .semibold, relativeTo: .headline))
              .foregroundStyle(Palette.ink)
            Text("Everything done so far is saved. Resume to pick up where it left off.")
              .font(Typography.scaled(14.5, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink2)
              .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
              Spacer(minLength: 0)
              Button {
                app.archive(host, summary)
                dismiss()
              } label: {
                Text("Archive")
                  .font(Typography.scaled(15, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                  .padding(.horizontal, 16)
                  .frame(height: 44)
                  .background(Palette.subtle, in: Capsule())
              }
              .buttonStyle(.plain)

              Button {
                resumeSession(host: host, sessionId: sessionId)
              } label: {
                HStack(spacing: 6) {
                  Image(icon: .play).font(Typography.icon(15))
                  Text("Resume")
                    .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
                }
                .foregroundStyle(Palette.primaryInk)
                .padding(.horizontal, 18)
                .frame(height: 44)
                .background(Palette.primaryBg, in: Capsule())
              }
              .buttonStyle(.plain)
              .disabled(!host.state.isConnected || busy)
            }
            .padding(.top, 4)
          }
          .padding(16)
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
        } else if let reply = outputs?.reply?.trimmingCharacters(in: .whitespacesAndNewlines), !reply.isEmpty {
          Text(verbatim: reply)
            .font(Typography.scaled(16, relativeTo: .body))
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
        }

        if let summary {
          sessionPropertiesCard(host: host, summary: summary, waiting: waitingNeed != nil)
        }

        if let plan = summary?.plan, plan.total > 0 {
          sessionPlanSection(plan: plan, waiting: waitingNeed != nil)
        }

        if let summary {
          sessionLinksCard(host: host, summary: summary)
        }

        if let inlineError, !inlineError.isEmpty {
          Banner(tone: .bad, icon: .alert) {
            Text(verbatim: inlineError).fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      .padding(.horizontal, 20)
      .padding(.top, 14)
      .padding(.bottom, 32)
      .frame(maxWidth: 640, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      let placeholder: String =
        if waitingNeed != nil {
          String(localized: "Or tell it to do something else…")
        } else if isDisconnected {
          String(localized: "Say something to continue…")
        } else if isRunning {
          String(localized: "Add a note without interrupting…")
        } else {
          String(localized: "Reply to continue…")
        }
      detailFooterBar(
        placeholder: placeholder,
        connected: host.state.isConnected,
        showStop: isRunning,
        onSend: { text in
          sendSessionReply(host: host, sessionId: sessionId, text: text, archived: summary?.archivedAt != nil)
        },
        onStop: {
          Task { try? await host.client.cancel(sessionId) }
        }
      )
    }
    .kettuNavigationTitle(
      Text(verbatim: title),
      subtitle: subtitle.isEmpty ? nil : Text(verbatim: subtitle),
      ground: Palette.app,
      subtitleTruncation: .tail
    )
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: splitCanDockColumns)
        } label: {
          Image(icon: .chat)
            .frame(minWidth: 32, minHeight: 32)
        }
        .accessibilityLabel("Open session")
      }
    }
  }

  private func sessionPropertiesCard(host: HostModel, summary: SessionSummary, waiting: Bool) -> some View {
    let statusText: String =
      if waiting {
        if let plan = summary.plan, plan.total > 0 {
          String(localized: "Stopped at step \(min(plan.total, plan.done + 1)) of \(plan.total)")
        } else {
          String(localized: "Waiting for you")
        }
      } else if summary.interrupted != nil {
        String(localized: "Overview status: Interrupted", defaultValue: "Interrupted")
      } else if summary.working {
        String(localized: "Running")
      } else {
        String(localized: "Done")
      }

    let whereText = [
      summary.scratch || summary.projectPath.isEmpty
        ? String(localized: "No project") : host.projectName(summary.projectPath),
      host.displayName,
    ].joined(separator: ", ")

    return VStack(spacing: 8) {
      propRow(
        label: String(localized: "Status"), icon: waiting ? .userCheck : (summary.interrupted != nil ? .pause : .clock),
        value: statusText)
      HStack(spacing: 10) {
        Text("Agent")
          .font(Typography.scaled(14, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .frame(width: 66, alignment: .leading)
        AgentMark(summary.agentId, size: 16)
        Text(verbatim: summary.bot?.botName ?? host.agentName(summary.agentId))
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 0)
      }
      propRow(label: String(localized: "Where"), icon: .folder, value: whereText)
      propRow(
        label: String(localized: "Started"),
        icon: .clock,
        value: InboxTimeFormat.messageTime(host.clock.local(summary.createdAt))
      )
    }
    .padding(14)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }

  private func sessionPlanSection(plan: PlanProgress, waiting: Bool) -> some View {
    let stepNum = min(
      plan.total, max(plan.done + (plan.done < plan.total ? 1 : 0), (plan.current?.index ?? plan.done) + 1))
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("Steps")
          .font(Typography.scaled(16, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
        Text("Step \(stepNum) of \(plan.total)")
          .font(Typography.scaled(14, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .monospacedDigit()
      }

      VStack(alignment: .leading, spacing: 10) {
        if let last = plan.lastCompleted?.text, !last.isEmpty {
          HStack(spacing: 10) {
            Image(icon: .check).font(Typography.icon(15, .semibold)).foregroundStyle(Palette.success)
            Text(verbatim: last)
              .font(Typography.scaled(15, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink2)
          }
        }
        if let current = plan.current?.text, !current.isEmpty {
          HStack(spacing: 10) {
            if waiting {
              Circle().strokeBorder(Palette.attDot, lineWidth: 2).background(Circle().fill(Palette.attTint))
                .frame(width: 14, height: 14)
            } else {
              DotMatrix(size: 13, tint: Palette.ink2, live: true)
            }
            Text(verbatim: current)
              .font(Typography.scaled(15.5, .semibold, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
          }
        }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
  }

  private func sessionLinksCard(host: HostModel, summary: SessionSummary) -> some View {
    VStack(spacing: 0) {
      if let pr = summary.pr {
        Button {
          if let url = URL(string: pr.url) { openURL(url) }
        } label: {
          HStack(spacing: 12) {
            Image(icon: .pr).font(Typography.icon(19)).foregroundStyle(Palette.ghOpen)
            VStack(alignment: .leading, spacing: 1) {
              Text("Pull request #\(pr.number)")
                .font(Typography.scaled(15.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
              Text(verbatim: pr.state.capitalized)
                .font(Typography.scaled(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(icon: .external).font(Typography.icon(15)).foregroundStyle(Palette.faint)
          }
          .padding(.horizontal, 14)
          .frame(minHeight: 56)
          .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
      }

      Button {
        app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: splitCanDockColumns)
      } label: {
        HStack(spacing: 12) {
          Image(icon: .chat).font(Typography.icon(19)).foregroundStyle(Palette.ink2)
          VStack(alignment: .leading, spacing: 1) {
            Text("Full session")
              .font(Typography.scaled(15.5, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
            Text(verbatim: summary.branch ?? host.displayName)
              .font(Typography.scaled(13.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          Image(icon: .external).font(Typography.icon(15)).foregroundStyle(Palette.faint)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
      }
      .buttonStyle(RowPressStyle())
    }
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
  }

  private func resumeSession(host: HostModel, sessionId: String) {
    guard !busy else { return }
    busy = true
    inlineError = nil
    let text = String(localized: "Continue", comment: "The message Resume sends")
    let isInterrupted = host.summary(sessionId)?.interrupted != nil
    Task { @MainActor in
      defer { busy = false }
      do {
        if isInterrupted {
          do {
            _ = try await host.client.resumeInterrupted(sessionId)
          } catch let error as HostRequestError where error.code == "unknown_method" || error.code == "method_not_found"
          {
            _ = try await host.client.queue(sessionId, content: [.text(text)], requestId: UUID().uuidString)
          }
        } else {
          _ = try await host.client.queue(sessionId, content: [.text(text)], requestId: UUID().uuidString)
        }
        app.toast = Toast(message: String(localized: "Resumed"), action: String(localized: "OK")) {}
      } catch {
        inlineError = host.words(for: error)
      }
    }
  }

  private func sendSessionReply(host: HostModel, sessionId: String, text: String, archived: Bool) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !busy else { return }
    busy = true
    inlineError = nil
    replyText = ""
    Task { @MainActor in
      defer { busy = false }
      do {
        if archived {
          try await host.client.unarchive(sessionId)
        }
        _ = try await host.client.queue(
          sessionId,
          content: [.text(trimmed)],
          requestId: UUID().uuidString,
          unarchive: archived
        )
      } catch {
        replyText = trimmed
        inlineError = host.words(for: error)
      }
    }
  }

  // MARK: - Routine Detail

  private func routineBody(host: HostModel, routineId: String) -> some View {
    let routine = app.requests.routines.routine(host.id, routineId)
    let title = routine?.name ?? String(localized: "Routine")

    return ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if let routine {
          if let err = routine.lastRun?.error?.message, !err.isEmpty {
            Banner(tone: .bad, icon: .alert) {
              Text(verbatim: err).fixedSize(horizontal: false, vertical: true)
            }
          }
          propRow(label: String(localized: "Computer"), icon: .laptop, value: host.displayName)
            .padding(14)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

          Button("Open routine") {
            app.open(.routine(hostId: host.id, routineId: routine.id))
          }
          .buttonStyle(.primary)
        } else {
          missingState
        }
      }
      .padding(20)
      .frame(maxWidth: 640, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
    .kettuNavigationTitle(
      Text(verbatim: title),
      subtitle: Text(verbatim: "\(String(localized: "Routine")), \(host.displayName)"),
      ground: Palette.app,
      subtitleTruncation: .tail
    )
  }

  // MARK: - Shared Helpers

  private func propRow(label: String, icon: ImageResource, value: String) -> some View {
    HStack(spacing: 10) {
      Text(verbatim: label)
        .font(Typography.scaled(14, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .frame(width: 66, alignment: .leading)
      Image(icon: icon).font(Typography.icon(15)).foregroundStyle(Palette.ink2)
      Text(verbatim: value)
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      Spacer(minLength: 0)
    }
  }

  private func detailFooterBar(
    placeholder: String,
    connected: Bool,
    showStop: Bool,
    onSend: @escaping (String) -> Void,
    onStop: @escaping () -> Void
  ) -> some View {
    let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
    let canSend = !trimmed.isEmpty && connected && !busy

    return HStack(spacing: 8) {
      HStack(spacing: 8) {
        TextField(placeholder, text: $replyText)
          .font(Typography.scaled(16.5, relativeTo: .body, maximumPointSize: 22))
          .foregroundStyle(Palette.ink)
          .focused($replyFocused)
          .submitLabel(.send)
          .onSubmit {
            if canSend { onSend(trimmed) }
          }

        Button {
          if canSend { onSend(trimmed) }
        } label: {
          Image(icon: .send)
            .font(Typography.icon(17, .medium))
            .foregroundStyle(canSend ? Palette.primaryInk : Palette.faint)
            .frame(width: 36, height: 36)
            .background(canSend ? Palette.primaryBg : Palette.hover, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .accessibilityLabel("Send")
      }
      .padding(.leading, 18)
      .padding(.trailing, 6)
      .frame(height: 48)
      .kettuGlass(in: Capsule(), interactive: true, fallback: .surface)

      if showStop {
        Button(action: onStop) {
          Text("Stop")
            .font(Typography.scaled(16, .medium, relativeTo: .callout, maximumPointSize: 20))
            .foregroundStyle(Palette.danger)
            .lineLimit(1)
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .background(Palette.dangerTint, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!connected || busy)
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, 14)
    .padding(.bottom, 10)
    .background {
      LinearGradient(
        stops: [
          .init(color: Palette.app.opacity(0), location: 0),
          .init(color: Palette.app.opacity(0.92), location: 0.34),
          .init(color: Palette.app, location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      .ignoresSafeArea(edges: .bottom)
      .allowsHitTesting(false)
    }
    .frame(maxWidth: 640)
    .frame(maxWidth: .infinity)
  }

  private var missingState: some View {
    ContentUnavailableView("Not found", image: .eyeOff)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
