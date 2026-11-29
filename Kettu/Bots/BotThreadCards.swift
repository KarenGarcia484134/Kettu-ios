import KettuKit
import SwiftUI

/// Compact two-line dispatch card inside a Bot's main conversation tracking a local or
/// cross-computer work session. Merges live updates from `host.botRequests` so status changes
/// stream in immediately.
struct BotDispatchCard: View {
  let entry: BotDispatchEntry
  let model: SessionModel
  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var busy = false

  private var liveRequest: BotRequest? {
    model.host.botRequests.first { $0.id == entry.requestId }
  }

  private var status: BotRequestStatus { liveRequest?.status ?? entry.status }
  private var sessionId: String? { liveRequest?.sessionId ?? entry.sessionId }
  private var summaryText: String? { liveRequest?.summary ?? entry.summary }
  private var errorText: String? { liveRequest?.error ?? entry.error }
  private var sourceKind: BotRequestSourceKind? { liveRequest?.source.kind ?? entry.sourceKind }
  private var sourceBadgeLabel: String? { liveRequest?.source.badgeLabel ?? entry.sourceLabel }
  private var repliedAt: Double? { liveRequest?.source.repliedAt ?? entry.repliedAt }
  private var targetHostName: String {
    let live = liveRequest?.targetHostName ?? ""
    return !live.isEmpty ? live : (entry.targetHostName.isEmpty ? model.host.displayName : entry.targetHostName)
  }
  private var projectName: String {
    let live = liveRequest?.projectName ?? ""
    if !live.isEmpty { return live }
    if !entry.projectName.isEmpty { return entry.projectName }
    return (entry.projectPath as NSString).lastPathComponent
  }
  private var targetHostId: String {
    liveRequest?.targetHostId ?? entry.targetHostId ?? model.host.id
  }
  private var resolvedTargetHost: HostModel? {
    app.host(targetHostId) ?? (entry.targetHostId == nil ? model.host : nil)
  }
  private var canOpenSession: Bool {
    sessionId != nil && resolvedTargetHost != nil
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
    let needsApproval = status == .waitingUser
    Button(action: openWorkSession) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .center, spacing: 6) {
          if let sourceKind, sourceKind.isExternal {
            BotSourceBadge(kind: sourceKind, label: sourceBadgeLabel, compact: true)
          }
          Text(verbatim: entry.title.isEmpty ? projectName : entry.title)
            .threadFont(14.5, .semibold, relativeTo: .subheadline)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
          BotRequestStatusPill(status: status)
        }

        HStack(alignment: .center, spacing: 5) {
          Text(verbatim: metaLine)
            .threadFont(12.5, relativeTo: .footnote)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
          if canOpenSession {
            HStack(spacing: 2) {
              Text("View")
              Image(icon: .chevronRight).font(Typography.icon(11, .semibold))
            }
            .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
            .fixedSize()
          }
        }

        if let detail = detailLine {
          Text(verbatim: detail)
            .threadFont(12.5, relativeTo: .footnote)
            .foregroundStyle(status == .failed ? Palette.danger : Palette.ink2)
            .lineLimit(2)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.card, in: shape)
      .overlay {
        shape.strokeBorder(needsApproval ? Palette.attRing : Palette.line, lineWidth: needsApproval ? 1 : 0.5)
      }
      .shadow(color: needsApproval ? Palette.attDot.opacity(0.08) : .black.opacity(0.03), radius: 6, y: 2)
    }
    .buttonStyle(.plain)
    .disabled(!canOpenSession && !busy)
    .contextMenu { contextMenuItems }
    .padding(.vertical, 2)
  }

  private var metaLine: String {
    var parts: [String] = []
    if !targetHostName.isEmpty { parts.append(targetHostName) }
    if !projectName.isEmpty { parts.append(projectName) }
    let agent = resolvedTargetHost?.agentName(entry.agentId) ?? model.host.agentName(entry.agentId)
    if !agent.isEmpty { parts.append(agent) }
    if repliedAt != nil { parts.append(String(localized: "Replied")) }
    return parts.joined(separator: " · ")
  }

  private var detailLine: String? {
    if status == .failed, let errorText, !errorText.isEmpty { return errorText }
    if let summaryText, !summaryText.isEmpty { return summaryText }
    return nil
  }

  @ViewBuilder private var contextMenuItems: some View {
    if canOpenSession {
      Button(action: openWorkSession) {
        Label("Open session", image: .external)
      }
    }
    if let sid = sessionId, let host = resolvedTargetHost {
      Button {
        detach(sessionId: sid, on: host)
      } label: {
        Label("Detach to normal session", image: .unlink)
      }
      .disabled(!host.state.isConnected || busy)
    }
    if status == .waitingHost || status == .failed {
      Button {
        retryRequest()
      } label: {
        Label("Retry now", image: .refresh)
      }
      .disabled(!model.host.state.isConnected || busy)
    }
    if status.isWorking || status == .waitingHost {
      Button(role: .destructive) {
        cancelRequest()
      } label: {
        Label("Cancel request", image: .stopCircle)
      }
      .destructiveMenuIcon()
      .disabled(!model.host.state.isConnected || busy)
    }
  }

  private func openWorkSession() {
    guard let sessionId, let targetHost = resolvedTargetHost else { return }
    app.open(SessionRef(hostId: targetHost.id, sessionId: sessionId), regular: sizeClass == .regular)
  }

  private func detach(sessionId: String, on host: HostModel) {
    busy = true
    Task {
      let ok = await host.detachBotSession(sessionId)
      busy = false
      if ok {
        app.toast = Toast(message: String(localized: "Moved to normal sessions")) {}
      }
    }
  }

  private func retryRequest() {
    busy = true
    Task {
      await model.host.retryPendingBotRequest(entry.requestId)
      busy = false
    }
  }

  private func cancelRequest() {
    busy = true
    Task {
      await model.host.cancelBotRequest(entry.requestId)
      busy = false
    }
  }
}

/// Lightweight inline row inside a normal session showing an @Bot handoff and its summary.
struct BotHandoffRow: View {
  let entry: BotHandoffEntry
  let model: SessionModel
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      app.open(BotRef(hostId: model.host.id, botId: entry.botId))
    } label: {
      HStack(spacing: 8) {
        if let bot = model.host.bot(entry.botId) {
          BotAvatarView(avatar: bot.avatar, size: 22, host: model.host, botId: bot.id, fallbackName: bot.name)
        } else {
          Image(icon: .bot)
            .font(Typography.icon(14))
            .foregroundStyle(Palette.ink2)
            .frame(width: 22, height: 22)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 5) {
            Text(verbatim: entry.botName.isEmpty ? "@\(entry.botHandle)" : entry.botName)
              .fontWeight(.semibold)
              .foregroundStyle(Palette.threadInk)
            if !entry.botHandle.isEmpty {
              Text(verbatim: "@\(entry.botHandle)")
                .foregroundStyle(Palette.threadFaint)
            }
            Text(statusWord)
              .foregroundStyle(statusColor)
          }
          .lineLimit(1)
          if let text = preview, !text.isEmpty {
            Text(verbatim: text)
              .foregroundStyle(Palette.threadMuted)
              .lineLimit(2)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Image(icon: .chevronRight)
          .font(Typography.icon(12))
          .foregroundStyle(Palette.threadFaint)
      }
      .threadFont(13.5, relativeTo: .footnote)
      .padding(.horizontal, 11)
      .padding(.vertical, 8)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.vertical, 2)
  }

  private var preview: String? {
    if let summary = entry.summary, !summary.isEmpty { return summary }
    return entry.prompt.isEmpty ? nil : entry.prompt
  }

  private var statusWord: LocalizedStringKey {
    switch entry.status {
    case .sent: "Sent"
    case .completed: "Completed"
    case .failed: "Failed"
    }
  }

  private var statusColor: Color {
    switch entry.status {
    case .sent: Palette.primaryInk
    case .completed: Palette.success
    case .failed: Palette.danger
    }
  }
}

/// Confirmation card proposed by an agent to create, update, delete, or edit ROLE.md on a Bot.
struct BotChangeCard: View {
  let entry: BotChangeEntry
  let model: SessionModel
  @Environment(\.answersInDock) private var answersInDock
  @State private var busy: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 10) {
        BotAvatarView(avatar: entry.bot.avatar, size: 32, fallbackName: entry.bot.name)
        VStack(alignment: .leading, spacing: 2) {
          title
            .threadFont(15.5, .semibold, relativeTo: .callout)
            .foregroundStyle(Palette.ink)
          Text(verbatim: "\(entry.bot.name) · @\(entry.bot.handle)")
            .threadFont(13.5, relativeTo: .footnote)
            .foregroundStyle(Palette.threadMuted)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 14)
      .padding(.top, 13)
      .padding(.bottom, answersInDock ? 14 : 10)

      if !answersInDock {
        BotChangeDock(entry: entry, host: model.host)
          .padding(.horizontal, 12)
          .padding(.bottom, 12)
        CardRule()
        AnswerButtons(answers: answers, busy: busy) { item in
          busy = item.id
          Task {
            await model.answerBotChange(
              entry.id,
              decision: item.id == "confirm" ? .confirm : .decline,
              keepSessions: entry.bot.keepSessions)
            busy = nil
          }
        }
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(true)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Bot change request"))
  }

  private var title: Text {
    switch entry.action {
    case .create: Text("Create Bot")
    case .update: Text("Update Bot")
    case .delete: Text("Delete Bot")
    case .roleEdit: Text("Update Bot role")
    }
  }

  private var answers: [AnswerButtons.Answer] {
    let confirmTitle: String =
      switch entry.action {
      case .create: String(localized: "Create")
      case .update: String(localized: "Update")
      case .delete: String(localized: "Delete")
      case .roleEdit: String(localized: "Save role")
      }
    return [
      .init(id: "decline", title: String(localized: "Don’t"), look: .deny),
      .init(id: "confirm", title: confirmTitle, look: .allow),
    ]
  }
}

/// Structured fields shown inside the approval dock or card for a `bot_change` entry.
struct BotChangeDock: View {
  let entry: BotChangeEntry
  let host: HostModel

  var body: some View {
    DockFacts {
      DockFact(label: Text("Bot")) {
        Text(verbatim: "\(entry.bot.name) (@\(entry.bot.handle))").fontWeight(.medium)
      }
      DockFact(label: Text("Agent")) {
        HStack(spacing: 5) {
          AgentMark(entry.bot.agentId, size: 14)
          Text(verbatim: host.agentName(entry.bot.agentId))
        }
      }
      if !entry.bot.description.isEmpty {
        DockFact(label: Text("About"), compact: true) {
          Text(verbatim: entry.bot.description).lineLimit(3)
        }
      }
      DockFact(label: Text("Limits")) {
        Text("Up to \(entry.bot.limits.maxConcurrent) concurrent · \(entry.bot.limits.maxDaily)/day")
      }
      if entry.action == .delete, let sessions = entry.sessions, sessions > 0 {
        DockFact(label: Text("Sessions")) {
          Text(
            entry.bot.keepSessions != false
              ? "Keeps \(sessions) historical sessions"
              : "Deletes \(sessions) historical sessions"
          )
        }
      }
    }
  }
}

/// Settled single-line summary for an answered `bot_change` card.
struct BotChangeLine: View {
  let entry: BotChangeEntry
  let model: SessionModel

  var body: some View {
    HStack(spacing: 7) {
      Image(icon: mark.icon)
        .font(Typography.icon(14))
        .foregroundStyle(mark.color)
        .frame(width: Typography.iconSpace(14))
      words.lineLimit(1)
      Spacer(minLength: 8)
      if let device = model.otherDevice(entry.device) {
        Text(verbatim: device).threadFont(13, relativeTo: .footnote).fixedSize()
      }
    }
    .threadFont(13.5, relativeTo: .footnote)
    .foregroundStyle(Palette.threadMuted)
    .frame(minHeight: 24)
  }

  private var mark: (icon: ImageResource, color: Color) {
    switch entry.outcome {
    case .done?: (.checkCircle, Palette.ok)
    case .failed?: (.xCircle, Palette.dangerStrong)
    default: (.xCircle, Palette.threadFaint)
    }
  }

  private var words: Text {
    let name = Text(verbatim: entry.bot.name).fontWeight(.medium).foregroundStyle(Palette.threadText)
    switch entry.outcome {
    case .done?:
      switch entry.action {
      case .create: return Text("Created Bot \(name)")
      case .update: return Text("Updated Bot \(name)")
      case .delete: return Text("Deleted Bot \(name)")
      case .roleEdit: return Text("Updated role for \(name)")
      }
    case .failed(let message)? where !message.isEmpty:
      return Text("Bot change failed: \(message)")
    case .expired?:
      return Text("Bot change expired")
    default:
      return Text("Declined Bot change for \(name)")
    }
  }
}
