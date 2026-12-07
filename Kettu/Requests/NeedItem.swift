import KettuKit
import SwiftUI

/// A request that waits for the user: a session that asks, wherever it hangs, a workflow task that
/// waits for the user, or a workflow suggestion that waits for Start. The request bar holds them;
/// the Routines pages show a routine's run that waits the same way.
struct NeedItem: Identifiable {
  enum Kind {
    case session(SessionSummary)
    case task(TaskSummary)
    case run(RoutineNeed)
  }

  let host: HostModel
  /// The top-level row it belongs to; nil for a routine's run or a Bot's work session.
  let node: HomeNode?
  let kind: Kind
  /// The row it hangs under, when it is not that row itself.
  let parentTitle: String?
  /// When it began to wait, as the host says, else when its session last changed.
  let askedAt: Double

  var id: String {
    switch kind {
    case .session(let summary): "\(host.id)/\(summary.id)"
    case .task(let task): "\(host.id)/task/\(task.id)"
    case .run(let need): "\(host.id)/run/\(need.run.id)"
    }
  }

  var title: String {
    switch kind {
    case .session(let summary): summary.shownTitle
    case .task(let task): task.title
    case .run(let need): need.routine.name
    }
  }

  /// Every request below Needs you's parents plus waiting active Bot work sessions, newest first.
  static func items(
    _ needsYou: [HomeNode], botWaiting: [(host: HostModel, summary: SessionSummary)] = [], asks: PendingAsks
  ) -> [NeedItem] {
    var out: [NeedItem] = []
    for node in needsYou {
      let host = node.host
      let title = node.session?.shownTitle ?? node.task?.title
      func add(_ summary: SessionSummary, under parent: String?) {
        guard !out.contains(where: { $0.id == "\(host.id)/\(summary.id)" }) else { return }
        let at = asks.askedAt(host, summary.id) ?? summary.updatedAt
        out.append(NeedItem(host: host, node: node, kind: .session(summary), parentTitle: parent, askedAt: at))
      }
      switch node.kind {
      case .session(let summary): if summary.waits { add(summary, under: nil) }
      case .task(let task):
        if node.ownWaits {
          out.append(NeedItem(host: host, node: node, kind: .task(task), parentTitle: nil, askedAt: task.updatedAt))
        }
      }
      for agent in node.subagents where agent.waits { add(agent, under: title) }
      for child in node.children {
        if let asking = child.asking {
          add(asking, under: child.session?.id == asking.id ? title : child.session?.shownTitle)
        }
      }
    }
    for (host, summary) in botWaiting {
      guard !out.contains(where: { $0.id == "\(host.id)/\(summary.id)" }) else { continue }
      let at = asks.askedAt(host, summary.id) ?? summary.updatedAt
      out.append(NeedItem(host: host, node: nil, kind: .session(summary), parentTitle: nil, askedAt: at))
    }
    return out.sorted { $0.askedAt > $1.askedAt }
  }
}

/// A routine's run that waits for the user, on the Routines pages: its session holds the request,
/// and the card's head opens it.
struct RoutineNeed {
  let routine: Routine
  let run: RoutineRun
  let sessionId: String
  let open: () -> Void
}

/// The Bot whose chat or work session asks, found on the computer it lives on.
struct NeedBot {
  let ref: BotRef
  let bot: BotView?
  let name: String
  /// 当请求位于特定 Bot 对话（`bot_main`）中时，记录对应的对话 ID 以便精准跳转。
  var chatId: String? = nil
}

extension NeedItem {
  /// The session that holds the request; none for a task.
  var sessionId: String? {
    switch kind {
    case .session(let summary): summary.id
    case .run(let need): need.sessionId
    case .task: nil
    }
  }

  /// The session's folder, which the files it asks about are named within.
  var folder: String? {
    switch kind {
    case .session(let summary): summary.projectPath
    case .run(let need): need.routine.projectPath
    case .task: nil
    }
  }

  func ask(_ asks: PendingAsks) -> OpenRequest? { sessionId.flatMap { asks.ask(host, $0) } }

  func suggestion(_ asks: PendingAsks) -> KettuKit.WorkflowSuggestion? {
    sessionId.flatMap { asks.suggestion(host, $0) }
  }

  /// What a task waits for that a person does: a review, a step of theirs, or a stuck step.
  func taskNeed(_ view: TaskView?) -> TaskNeed? {
    view?.needs.last { need in
      if case .asking = need { return false }
      if case .unknown = need { return false }
      return true
    }
  }

  /// The mark of what it asks, in front of `line`.
  func icon(_ asks: PendingAsks) -> ImageResource {
    if case .task = kind { return .review }
    if suggestion(asks) != nil { return .workflow }
    return ask(asks)?.icon ?? .clock
  }

  /// What it asks, short enough for one line.
  func line(_ asks: PendingAsks, view: TaskView?, mono: CGFloat = 13) -> Text {
    if case .task(let task) = kind { return TaskNeedWords.line(taskNeed(view), view: view, task: task, host: host) }
    if let suggestion = suggestion(asks) {
      return Text("Suggests a workflow: \(suggestion.title ?? suggestion.task)")
    }
    if let ask = ask(asks) { return ask.headline(computer: host.displayName, folder: folder, mono: mono) }
    return host.state.isConnected ? Text("Reading the request…") : Text("Waiting for you")
  }

  /// The Bot a chat or work session belongs to, which its request is answered for and opens.
  func bot(in app: AppModel) -> NeedBot? {
    guard case .session(let summary) = kind,
      summary.origin == .botMain || summary.origin == .botWork,
      let ref = summary.bot
    else { return nil }
    let homeId = ref.homeHostId ?? host.id
    let bot = app.host(homeId)?.bot(ref.botId) ?? host.bot(ref.botId)
    let name = bot?.name ?? ref.botName ?? String(localized: "Bot")
    let chatId = summary.origin == .botMain ? bot?.chat(forSessionId: summary.id)?.id : nil
    return NeedBot(ref: BotRef(hostId: homeId, botId: ref.botId), bot: bot, name: name, chatId: chatId)
  }

  /// The agents that ask, for the marks before a count of requests.
  var agentIds: [String] {
    switch kind {
    case .session(let summary): [summary.agentId]
    case .task(let task): task.steps.filter { $0.state == .needsYou }.compactMap(\.agentId)
    case .run(let need): [need.routine.agentId]
    }
  }

  /// Its name where several are listed: a Bot's request goes by the Bot's name.
  func name(in app: AppModel) -> String { bot(in: app)?.name ?? title }

  /// Opens where it is answered in full: its session, its Bot's chat for a Bot's work, its task.
  func open(in app: AppModel, regular: Bool) {
    switch kind {
    case .session(let summary):
      if let bot = bot(in: app), app.host(bot.ref.hostId) != nil {
        if let chatId = bot.chatId {
          app.open(.botChat(BotChatRoute(hostId: bot.ref.hostId, botId: bot.ref.botId, chatId: chatId)))
        } else {
          app.open(bot.ref)
        }
      } else {
        app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: regular)
      }
    case .task(let task):
      app.open(TaskRef(hostId: host.id, taskId: task.id))
    case .run(let need):
      need.open()
    }
  }
}
