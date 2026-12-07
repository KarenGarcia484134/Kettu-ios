import KettuKit
import Observation
import SwiftUI

/// The requests waiting for the user on every paired computer, whatever the computer scope: what
/// the bar over the tab bar and its sheet show, and what Home counts. Kept once for the whole app,
/// so every tab root reads the same ones.
@Observable
final class RequestStore {
  /// What each waiting session asks, read from its host.
  let asks = PendingAsks()
  /// What the tasks that wait for the user wait for.
  let views = TaskViews()
  /// Every computer's routines, for their runs that wait: a run's session is listed nowhere else.
  let routines = RoutinesStore()
  /// The sheet that answers them is open.
  var sheet = false
  /// How much room the bar takes at the bottom of a tab root, for what sits above it there.
  var barHeight: CGFloat = 0

  /// Every request, newest first: below Home's parents that need the user, the Bots' work sessions
  /// and the routines' runs that wait, on `hosts` or every computer. One just answered here is left
  /// out until its session is read again.
  func items(in app: AppModel, on hosts: [HostModel]? = nil) -> [NeedItem] {
    all(in: app, on: hosts ?? app.hosts).filter { item in
      guard case .task = item.kind else { return !asks.answeredHere(item.host, item.sessionId ?? "") }
      return true
    }
  }

  private func all(in app: AppModel, on hosts: [HostModel]) -> [NeedItem] {
    let needsYou = hosts.flatMap(\.homeGroups.needsYou)
    // Bot 工作会话只读不可直接审批，已升级请求统一通过宿主机上的 bot_main 对话承接与响应。
    let botWaiting = hosts.flatMap { host in host.waitingBotMainSessions.map { (host: host, summary: $0) } }
    let runs = RoutineNeeds.items(waitingRuns(on: hosts), asks: asks) { [weak app] ref in
      app?.open(.routineRun(ref))
    }
    return (NeedItem.items(needsYou, botWaiting: botWaiting, asks: asks) + runs).sorted { $0.askedAt > $1.askedAt }
  }

  private func waitingRuns(on hosts: [HostModel]) -> [RoutineNeeds.Waiting] {
    RoutineNeeds.waiting(
      hosts.flatMap { host in (routines.lists[host.id]?.routines ?? []).map { (host, $0) } })
  }

  /// The view of the task a request waits on.
  func view(_ item: NeedItem) -> TaskView? {
    if case .task(let task) = item.kind { return views.view(item.host, task.id) }
    return nil
  }

  /// The sessions whose requests are read, answered ones too, so they come back once the host says
  /// they still wait.
  func sources(in app: AppModel) -> [AskSource] {
    let hosts = app.hosts
    let sessions = all(in: app, on: hosts).compactMap { item -> AskSource? in
      guard case .session(let summary) = item.kind else { return nil }
      return AskSource(host: item.host, sessionId: summary.id, changedAt: summary.updatedAt)
    }
    return sessions + RoutineNeeds.sources(waitingRuns(on: hosts))
  }

  /// Takes the bar's measured room, ignoring the fractions a redraw jitters by.
  func room(_ height: CGFloat) {
    let height = GeometrySafety.nonNegativeFinite(height)
    if abs(height - barHeight) > 0.5 { barHeight = height }
  }

  /// The tasks that wait for the user, whose views say what for.
  func tasks(on hosts: [HostModel]) -> [HomeNode] {
    hosts.flatMap(\.homeGroups.needsYou).filter { $0.isTask && $0.ownWaits }
  }
}

extension AppModel {
  /// A tab's root is in front, with no page pushed over it, where the request bar shows.
  var tabRootInFront: Bool {
    if regular { return selection == nil && (paths[.sessions]?.isEmpty ?? true) }
    return paths[section]?.isEmpty ?? true
  }
}

/// Reads the waiting requests while the bar or its sheet is on screen, and lets them be while a
/// session or another page is in front, so they do not hold up what was opened. The routines are
/// followed while Kettu is in front, since their runs start waiting on their own.
struct RequestReads: ViewModifier {
  @Environment(AppModel.self) private var app
  @Environment(\.scenePhase) private var phase

  func body(content: Content) -> some View {
    let store = app.requests
    let active = phase == .active
    let reading = active && (app.tabRootInFront || store.sheet)
    let sources = reading ? store.sources(in: app) : []
    let tasks = reading ? store.tasks(on: app.hosts) : []
    let connected = active ? app.hosts.filter { $0.state.isConnected } : []
    content
      .task(id: reading ? store.asks.key(sources) : nil) {
        if reading { await store.asks.refresh(sources) }
      }
      .task(id: reading ? store.views.key(tasks) : nil) {
        if reading { await store.views.refresh(tasks) }
      }
      .task(id: connected.map(\.id).joined(separator: ",")) {
        await withTaskGroup(of: Void.self) { group in
          for host in connected {
            group.addTask { await store.routines.load(host) }
            group.addTask { await store.routines.follow(host) }
          }
        }
      }
  }
}
