import KettuKit
import SwiftUI
import UserNotifications
import WidgetKit
import os

extension NotificationsModel {
  /// How long an answer from a notification may take, within the time iOS gives the app.
  private static let answerLimit: Duration = .seconds(20)

  /// Answers a request from its notification, Live Activity, or Home Screen widget, in the
  /// background: a connection of its own to the host, the answer, and once the host took it, the
  /// end. One that does not get through is said in a notification of its own, which opens the
  /// request.
  func answer(_ notice: PushNotice, allow: Bool) async {
    guard let sessionId = notice.sessionId, let requestId = notice.requestId,
      let optionId = allow ? notice.allow : notice.deny
    else { return }
    // A stale notification may still offer Allow; without Face ID only the app can allow.
    if allow && UserDefaults.standard.bool(forKey: AppLock.allowKey) {
      return await couldNotAnswer(notice, because: String(localized: "Open Kettu to allow this request."))
    }
    // iOS suspends an app woken for an action as soon as it can; this keeps it running meanwhile.
    let background = UIApplication.shared.beginBackgroundTask(withName: "Answer a request")
    defer { UIApplication.shared.endBackgroundTask(background) }
    let app = await attachedApp()
    guard let known = app.knownHosts.hosts.first(where: { $0.signingId == notice.host }) else { return }
    let channel = app.channel(to: known)
    let messages = channel.messages()
    let draining = Task { for await _ in messages {} }
    defer {
      draining.cancel()
      Task { await channel.stop() }
    }
    do {
      try await withTimeout(Self.answerLimit) {
        try await HostClient(channel: channel).respondToPermission(sessionId, requestId: requestId, optionId: optionId)
      }
      await finishAnswered(notice, sessionId: sessionId)
    } catch let error as HostRequestError where error.code == "not_found" {
      // Answered elsewhere, or ended, meanwhile: nothing waits for this answer any more.
      await finishAnswered(notice, sessionId: sessionId)
    } catch {
      Logger.notifications.error("Could not answer a request from its notification: \(error.localizedDescription)")
      await couldNotAnswer(
        notice, because: String(localized: "\(notice.hostName) didn't get your answer. Open the request to answer it."))
    }
  }

  /// 在后台静默提交灵动岛、锁屏实时活动或通知长按快捷选项（支持提问单选索引与权限 optionId）。
  func answerOption(_ notice: PushNotice, optionId: String, isQuestion: Bool, allows: Bool) async {
    guard let sessionId = notice.sessionId, let requestId = notice.requestId else { return }
    // 开启“允许前需面容 ID”时，禁止绕过 App 直接批准权限。
    if !isQuestion && allows && UserDefaults.standard.bool(forKey: AppLock.allowKey) {
      return await couldNotAnswer(notice, because: String(localized: "Open Kettu to allow this request."))
    }
    let choiceIndex: Int? = isQuestion ? Int(optionId) : nil
    if isQuestion && (choiceIndex == nil || choiceIndex! < 0) { return }

    let background = UIApplication.shared.beginBackgroundTask(withName: "Answer a quick option")
    defer { UIApplication.shared.endBackgroundTask(background) }
    let app = await attachedApp()
    guard let known = app.knownHosts.hosts.first(where: { $0.signingId == notice.host }) else { return }
    let channel = app.channel(to: known)
    let messages = channel.messages()
    let draining = Task { for await _ in messages {} }
    defer {
      draining.cancel()
      Task { await channel.stop() }
    }
    do {
      try await withTimeout(Self.answerLimit) {
        let client = HostClient(channel: channel)
        if let choiceIndex {
          try await client.respondToQuestions(
            sessionId, requestId: requestId, answers: [QuestionAnswer(question: 0, choices: [choiceIndex])])
        } else {
          try await client.respondToPermission(sessionId, requestId: requestId, optionId: optionId)
        }
      }
      await finishAnswered(notice, sessionId: sessionId)
    } catch let error as HostRequestError where error.code == "not_found" {
      await finishAnswered(notice, sessionId: sessionId)
    } catch {
      Logger.notifications.error("Could not answer a quick option: \(error.localizedDescription)")
      await couldNotAnswer(
        notice, because: String(localized: "\(notice.hostName) didn't get your answer. Open the request to answer it."))
    }
  }

  /// 锁屏通知长按「静音此会话」的后台静默处理：直接更新主机 muted 列表并清除该会话通知。
  func muteFromNotification(_ notice: PushNotice) async {
    guard let sessionId = notice.sessionId else { return }
    let background = UIApplication.shared.beginBackgroundTask(withName: "Mute session")
    defer { UIApplication.shared.endBackgroundTask(background) }
    let app = await attachedApp()
    if let liveHost = host(signedAs: notice.host), liveHost.state == .connected, states[liveHost.id] != nil {
      do {
        try await setMuted(true, session: sessionId, on: liveHost)
        await removeDelivered(host: notice.host, sessionId: sessionId)
        syncLiveActivitiesNow()
        return
      } catch {
        Logger.notifications.error("Could not mute session on live host: \(error.localizedDescription)")
      }
    }
    guard let known = app.knownHosts.hosts.first(where: { $0.signingId == notice.host }) else { return }
    let channel = app.channel(to: known)
    let messages = channel.messages()
    let draining = Task { for await _ in messages {} }
    defer {
      draining.cancel()
      Task { await channel.stop() }
    }
    do {
      try await withTimeout(Self.answerLimit) {
        let current = try await channel.notifications()
        var list = current.choices.muted.filter { $0 != sessionId }
        list.append(sessionId)
        _ = try await channel.setNotifications(NotificationsUpdate(muted: list))
      }
      await removeDelivered(host: notice.host, sessionId: sessionId)
      syncLiveActivitiesNow()
    } catch {
      Logger.notifications.error("Could not mute session from notification: \(error.localizedDescription)")
    }
  }

  /// 审批或提问提交后同步清理当前通知、同会话待办推送，并刷新实时活动与桌面小组件。
  private func finishAnswered(_ notice: PushNotice, sessionId: String) async {
    await removeDelivered(tag: notice.tag)
    await removeDelivered(host: notice.host, sessionId: sessionId, kind: .permission)
    syncLiveActivitiesNow()
    WidgetCenter.shared.reloadTimelines(ofKind: "sessions")
    WidgetCenter.shared.reloadTimelines(ofKind: "overview")
  }

  private func couldNotAnswer(_ notice: PushNotice, because text: String) async {
    let content = UNMutableNotificationContent()
    content.title = String(localized: "Your answer wasn't sent")
    content.body = text
    content.sound = .default
    content.threadIdentifier = "\(notice.host):\(notice.sessionId ?? "")"
    // Tapping it opens the request; it offers no answers itself.
    var opened = notice
    opened.allow = nil
    opened.deny = nil
    content.userInfo = opened.userInfo
    let request = UNNotificationRequest(identifier: notice.tag, content: content, trigger: nil)
    try? await UNUserNotificationCenter.current().add(request)
  }

  /// Opens what a notification is about: its session, or for routines that paused, the host's.
  func open(_ notice: PushNotice) async {
    let app = await attachedApp()
    guard let host = host(signedAs: notice.host) else { return }
    switch notice.kind {
    case .deviceRequest:
      // Its sheet shows by itself while it still waits.
      return app.pairingRequests.bringForward(host.id)
    case .deviceJoined:
      app.popToRoot()
      return app.open(.host(host.id))
    case .planLimit:
      var link = URLComponents()
      link.scheme = "kettu"
      link.host = "usage"
      link.queryItems = [URLQueryItem(name: "host", value: host.id)]
      if let url = link.url { app.handle(url, regular: app.regular) }
      return
    default: break
    }
    guard let sessionId = notice.sessionId else {
      app.popToRoot()
      app.open(.routines(hostId: host.id))
      return
    }
    var link = URLComponents()
    link.scheme = "kettu"
    link.host = "session"
    link.queryItems = [URLQueryItem(name: "host", value: host.id), URLQueryItem(name: "id", value: sessionId)]
    if let url = link.url { app.handle(url, regular: app.regular) }
  }
}
