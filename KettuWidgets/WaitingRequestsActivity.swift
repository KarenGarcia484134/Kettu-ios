import ActivityKit
import AppIntents
import KettuKit
import SwiftUI
import WidgetKit

/// 主机通过推送启动的实时活动（锁屏卡片 + 灵动岛）：
/// 优先级顺序为：等你处理请求 > 运行出错 > 跟随运行中会话 > 回合结束 > 套餐限额用完。
/// 展开态统一采用四区对称结构（.leading / .trailing 分布于摄像头两侧，.bottom 承载主体内容），
/// 紧凑态严控字符宽度以绝不挤压系统时间与状态栏。
struct WaitingRequestsActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: WaitingRequestsAttributes.self) { context in
      let shown = LiveShown(context.state)
      ActivityCard(shown: shown)
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 15, trailing: 16))
        .environment(\.colorScheme, .dark)
        .activityBackgroundTint(LiveInk.ground)
        .activitySystemActionForegroundColor(.white)
        .widgetURL(shown.url)
    } dynamicIsland: { context in
      let shown = LiveShown(context.state)
      return DynamicIsland {
        // 摄像头左侧区域：统一放置图标与短状态标签，所有状态结构对称
        DynamicIslandExpandedRegion(.leading) {
          IslandExpandedLeading(shown: shown)
            .environment(\.colorScheme, .dark)
            .padding(.leading, 4)
        }
        // 摄像头右侧区域：统一放置对应语义胶囊（计数、实时计时、耗时、退出码或重置时刻）
        DynamicIslandExpandedRegion(.trailing) {
          IslandExpandedTrailing(shown: shown)
            .environment(\.colorScheme, .dark)
            .padding(.trailing, 4)
        }
        // 摄像头下方全宽区域：承载主体详情、归属事实行与操作按钮
        DynamicIslandExpandedRegion(.bottom) {
          IslandExpandedBottom(shown: shown)
            .environment(\.colorScheme, .dark)
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        }
      } compactLeading: {
        IslandLeading(shown: shown).environment(\.colorScheme, .dark)
      } compactTrailing: {
        IslandTrailing(shown: shown).environment(\.colorScheme, .dark)
      } minimal: {
        IslandMinimal(shown: shown).environment(\.colorScheme, .dark)
      }
      .widgetURL(shown.url)
      .keylineTint(shown.keylineTint)
    }
  }
}

/// 灵动岛与锁屏暗玻璃表面的统一色板，确保在系统浅色/深色主题下都具备稳定对比度。
enum LiveInk {
  static let ground = Color(red: 14 / 255, green: 16 / 255, blue: 22 / 255).opacity(0.80)
  static let primary = Color.white
  static let secondary = Color.white.opacity(0.76)
  static let tertiary = Color.white.opacity(0.56)
  static let faint = Color.white.opacity(0.38)
  static let surface = Color.white.opacity(0.14)
  static let well = Color.white.opacity(0.10)
  static let wellBorder = Color.white.opacity(0.08)
  static let primaryFill = Color(red: 91 / 255, green: 154 / 255, blue: 1).opacity(0.30)
  static let primaryText = Color(hex: 0xC2DCFF)
  static let danger = Color(hex: 0xFF6E66)
  static let dangerFill = Color(hex: 0xFF5F57).opacity(0.20)
  static let dangerText = Color(hex: 0xFF9C97)
  static let dangerWell = Color(hex: 0xFF5F57).opacity(0.14)
  static let dangerWellText = Color(hex: 0xFFB4AE)
  static let success = Color(hex: 0x43CB8C)
  static let successFill = Color(hex: 0x43CB8C).opacity(0.20)
  static let successText = Color(hex: 0x7CE6B4)
  static let attention = Color(hex: 0xFA6E28)
  static let attentionFill = Color(hex: 0xFA6E28).opacity(0.22)
  static let attentionText = Color(hex: 0xFF9F6D)
  static let fox = Color(hex: 0xFF6A2B)
  static let control = Color(hex: 0x69A7FF)
  static let runFill = Color(hex: 0x69A7FF).opacity(0.18)
  static let runText = Color(hex: 0xA7CCFF)
  static let bad = Color(hex: 0xFF5F57)
  static let add = Color(hex: 0x5CC08E)
  static let del = Color(hex: 0xFF7E78)
  static let track = Color.white.opacity(0.20)
}

/// 实时活动的视图展示模型：封装解封内容、跳转链接与多形态精简文案。
struct LiveShown {
  var shown: LiveActivityShown
  var url: URL?
  var host: PushHosts.Host?
  var localPlatform: String?

  init(_ state: WaitingRequestsAttributes.ContentState) {
    if let marker = LocalActivitySnapshot.parseStateMarker(state.sealed) {
      let matched = AppGroup.container.flatMap {
        AppGroupFile.liveActivity(in: $0).read()?.entry(hostId: marker.hostId, token: marker.token)
      }
      let content = matched.flatMap { PushContent(localJSON: $0.payload) }
      shown = LiveActivityShown(content)
      host = nil
      localPlatform = matched?.platform
      url = matched.flatMap { Self.link(shown, appId: $0.appHostId) }
      return
    }
    let content = Self.open(state.sealed)
    shown = LiveActivityShown(content)
    host = content.flatMap { content in
      AppGroup.container.flatMap { AppGroupFile.pushHosts(in: $0).read()?.host(content.host) }
    }
    localPlatform = nil
    url = Self.link(shown, appId: host?.appId)
  }

  init(shown: LiveActivityShown, host: PushHosts.Host? = nil) {
    self.shown = shown
    self.host = host
    self.localPlatform = nil
    url = Self.link(shown, appId: host?.appId)
  }

  private static func open(_ sealed: String) -> PushContent? {
    #if DEBUG
      // 调试画廊模式允许直接读取未加密的样例状态，便于模拟器全状态校验。
      if sealed.hasPrefix("gallery:"), let data = Data(base64Encoded: String(sealed.dropFirst(8))),
        let json = try? JSONDecoder().decode(JSONValue.self, from: data)
      {
        return PushContent.unsealed(json)
      }
    #endif
    return PushOpener.shared()?.open(sealed)
  }

  /// 点击跳转目标：限额态进主机用量页，其余状态直达对应会话。
  private static func link(_ shown: LiveActivityShown, appId: String?) -> URL? {
    guard let appId else { return nil }
    var link = URLComponents()
    link.scheme = "kettu"
    if shown.kind == .limit {
      link.host = "usage"
      link.queryItems = [URLQueryItem(name: "host", value: appId)]
    } else {
      guard let sessionId = shown.sessionId else { return nil }
      link.host = "session"
      link.queryItems = [URLQueryItem(name: "host", value: appId), URLQueryItem(name: "id", value: sessionId)]
    }
    return link.url
  }

  /// Effective display kind: never renders a waiting-request UI unless count is strictly positive.
  var effectiveKind: LiveActivityShown.Kind {
    if shown.kind == .requests {
      guard let count = shown.count, count > 0 else { return .unavailable }
    }
    return shown.kind
  }

  /// Dynamic Island keyline tint matching the semantic state.
  var keylineTint: Color {
    switch effectiveKind {
    case .requests: LiveInk.attention
    case .error, .limit: LiveInk.bad
    case .running: LiveInk.control
    case .ended: LiveInk.success
    case .unavailable: LiveInk.faint
    }
  }

  /// Whether Lock Screen details are hidden (privacy mode or host omitted request body/title).
  var isPrivacyHidden: Bool {
    effectiveKind == .requests && shown.text == nil && shown.title == nil
  }

  /// Waiting request count line (only rendered when `effectiveKind == .requests`, where count > 0).
  var countLine: String {
    let count = max(1, shown.count ?? 1)
    return String(localized: "\(count) need you")
  }

  /// 请求正文，若无则回退至会话标题。
  var ask: String? { shown.text ?? shown.title }

  /// 请求正下方归属行展示的会话标题（避免与正文重复）。
  var session: String? { shown.text == nil ? nil : shown.title }

  var platform: String? { localPlatform ?? host?.platform }

  /// 展开态请求头部的短动词（根据 actionKind 或正文前缀判断，严控字符长度避免在摄像头左侧截断）。
  var requestHeading: String {
    if isPrivacyHidden { return "Kettu" }
    switch shown.facts.actionKind {
    case "question": return String(localized: "Question")
    case "execute": return String(localized: "Command")
    case "edit": return String(localized: "Edit file")
    case "review": return String(localized: "Review step")
    default:
      if let text = shown.text {
        if text.hasPrefix("Run ") { return String(localized: "Command") }
        if text.hasPrefix("Edit ") { return String(localized: "Edit file") }
      }
      return String(localized: "Needs you")
    }
  }

  /// 请求动作对应的语义图标与是否为代码/路径等宽格式。
  var requestIcon: ImageResource {
    switch shown.facts.actionKind {
    case "question": return .review
    case "edit": return .fileEdit
    case "review": return .review
    case "execute": return .terminal
    default:
      if let text = shown.text, text.hasPrefix("Edit ") { return .fileEdit }
      return .terminal
    }
  }

  /// 去掉 "Run " / "Edit " 前缀后的净命令或路径，配合语义图标更干净。
  var cleanAskBody: String? {
    guard let text = shown.text else { return nil }
    if text.hasPrefix("Run "), requestIcon == .terminal {
      return String(text.dropFirst(4))
    }
    if text.hasPrefix("Edit "), requestIcon == .fileEdit {
      return String(text.dropFirst(5))
    }
    return text
  }

  /// 完整重置提示："Resets 11:20"，跨天带星期。
  var resetsLine: String? {
    guard let resetsAt = shown.facts.resetsAt else { return nil }
    let when =
      Calendar.current.isDateInToday(resetsAt)
      ? resetsAt.formatted(date: .omitted, time: .shortened)
      : resetsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    return String(localized: "Resets \(when)")
  }

  /// 紧凑态极短重置时刻：仅保留 "11:20" 或 "Thu"（去掉 "Resets "，彻底杜绝挤爆状态栏）。
  var resetsCompact: String? {
    guard let resetsAt = shown.facts.resetsAt else { return nil }
    if Calendar.current.isDateInToday(resetsAt) {
      return resetsAt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())
    }
    return resetsAt.formatted(.dateTime.weekday(.abbreviated))
  }

  /// 限额标题："5-hour limit reached" 或 "Plan limit reached"。
  var limitTitle: String {
    shown.facts.window.map { String(localized: "\($0) limit reached") } ?? String(localized: "Plan limit reached")
  }

  /// 当前运行阶段的可读文案（用于无步骤名或全部步骤完成后正在收尾的提示）。
  var phaseLabel: String? {
    switch shown.facts.phase {
    case "thinking": return String(localized: "Thinking…")
    case "writing": return String(localized: "Writing reply…")
    case "execute": return String(localized: "Running command")
    case "edit": return String(localized: "Editing files")
    case "read": return String(localized: "Reading files")
    case "search": return String(localized: "Searching codebase")
    case "fetch": return String(localized: "Fetching web")
    case "compacting": return String(localized: "Compacting context…")
    case "waiting_background": return String(localized: "Waiting for background task")
    case "working": return String(localized: "Working…")
    default: return nil
    }
  }

  /// 运行中实时动作槽的语义图标（优先工具类型，次选当前阶段）。
  var runningActivityIcon: ImageResource {
    switch shown.facts.activityKind ?? shown.facts.phase {
    case "execute": return .terminal
    case "edit", "delete", "move": return .fileEdit
    case "read": return .fileView
    case "search": return .search
    case "fetch": return .globe
    case "thinking": return .think
    case "writing": return .edit
    default: return .activity
    }
  }

  /// 工具槽文本是否使用等宽字体（终端命令、文件编辑或文件读取）。
  var isRunningMono: Bool {
    switch shown.facts.activityKind {
    case "execute", "edit", "delete", "move", "read": return true
    default: return false
    }
  }

  /// 同主机多会话并行时的底栏右侧计数胶囊（例如 "+1 running" / "另有 1 个运行中"）。
  var extraRunningText: String? {
    guard let count = shown.facts.runningCount, count > 1 else { return nil }
    return String(localized: "+\(count - 1) running")
  }
}

extension LiveShown {
  /// 耗时格式化："1m 04s"、"45s"、"1h 12m"。
  static func duration(_ seconds: TimeInterval) -> String {
    let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 3600 ? [.minutes, .seconds] : [.hours, .minutes]
    return Duration.seconds(seconds.rounded()).formatted(.units(allowed: units, width: .narrow))
  }
}

// MARK: 锁屏实时活动卡片（Lock Screen Banner）

private struct ActivityCard: View {
  let shown: LiveShown

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      switch shown.effectiveKind {
      case .requests: requests
      case .error: errorView
      case .running: running
      case .ended: ended
      case .limit: limit
      case .unavailable: unavailable
      }
    }
    .foregroundStyle(LiveInk.primary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// Neutral fallback when a state cannot be opened or carries zero pending requests.
  @ViewBuilder private var unavailable: some View {
    HStack(spacing: 8) {
      LiveMark(agentId: nil, size: 20)
      Text(verbatim: "Kettu")
        .font(.system(size: 14.5, weight: .semibold))
        .lineLimit(1)
      Spacer(minLength: 8)
      if let host = shown.shown.hostName {
        Text(verbatim: host)
          .font(.system(size: 12.5))
          .foregroundStyle(LiveInk.tertiary)
          .lineLimit(1)
      } else {
        Text("Open Kettu")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(LiveInk.tertiary)
          .lineLimit(1)
      }
    }
  }

  /// 等你处理卡片：严格贴右的等待时长、带图标等宽命令槽、清晰双按钮与隐私兜底态。
  @ViewBuilder private var requests: some View {
    if shown.isPrivacyHidden {
      HStack(spacing: 8) {
        LiveMark(agentId: nil, size: 20)
        WaitHaloDot(size: 7, color: LiveInk.attention)
        Text(shown.countLine)
          .font(.system(size: 14.5, weight: .semibold))
          .lineLimit(1)
        Spacer(minLength: 8)
        HStack(spacing: 4) {
          Image(icon: .lock).font(.system(size: 12))
          if let host = shown.shown.hostName {
            Text(verbatim: host).lineLimit(1)
          }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(LiveInk.tertiary)
      }
    } else {
      HStack(spacing: 8) {
        LiveMark(agentId: shown.shown.facts.agentId, size: 20)
        WaitHaloDot(size: 7, color: LiveInk.attention)
        Text(shown.countLine)
          .font(.system(size: 14.5, weight: .semibold))
          .lineLimit(1)
        Spacer(minLength: 8)
        if let since = shown.shown.facts.since {
          Text(
            "Waiting \(Text(.currentDate, format: .offset(to: since, allowedFields: [.hour, .minute], maxFieldCount: 1, sign: .never)))"
          )
          .font(.system(size: 12.5, weight: .medium))
          .monospacedDigit()
          .foregroundStyle(LiveInk.tertiary)
          .lineLimit(1)
          .multilineTextAlignment(.trailing)
        }
      }
      if let body = shown.cleanAskBody ?? shown.ask {
        RequestWell(
          icon: shown.requestIcon,
          text: body,
          mono: shown.requestIcon == .terminal || shown.requestIcon == .fileEdit,
          diffAdded: shown.shown.facts.diffAdded,
          diffRemoved: shown.shown.facts.diffRemoved
        )
        .padding(.top, 9)
      }
      HostLine(session: shown.session, hostName: shown.shown.hostName, platform: shown.platform)
        .padding(.top, 6)
      if let quick = shown.shown.facts.quickOptions, let answer = shown.shown.answer {
        QuickOptionsView(answer: answer, quick: quick, compact: false).padding(.top, 10)
      } else if let answer = shown.shown.answer {
        AnswerButtons(answer: answer, height: 39).padding(.top, 11)
      }
    }
  }

  /// 运行中卡片（方案 B · 迷你步骤轨迹卡）：
  /// - 有 Plan 时以圆角步骤轨迹卡清晰展示「上一步/最后一步完成项 + 当前进行中步骤或收尾动作 + 实时工具条」；
  /// - 无 Plan 时展示全宽实时工具/阶段状态槽；
  /// - 底栏右下在多会话并行时展示「另有 N 个运行中」。
  @ViewBuilder private var running: some View {
    HStack(spacing: 8) {
      LiveMark(agentId: shown.shown.facts.agentId, size: 20)
      Text(verbatim: shown.shown.title ?? String(localized: "Running"))
        .font(.system(size: 14.5, weight: .semibold))
        .lineLimit(1)
      Spacer(minLength: 8)
      if let started = shown.shown.facts.turnStartedAt {
        HStack(spacing: 5) {
          RunningDots(size: 12)
          Text(timerInterval: started...Date.distantFuture, countsDown: false)
            .monospacedDigit()
            .multilineTextAlignment(.leading)
            .frame(width: 36, alignment: .leading)
            .minimumScaleFactor(0.8)
        }
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(LiveInk.tertiary)
      }
    }

    if let plan = shown.shown.facts.plan {
      PlanStepTrailCard(shown: shown, plan: plan, compact: false)
        .padding(.top, 9)
    } else if let text = shown.shown.text, !text.isEmpty {
      RunningActivityWell(icon: shown.runningActivityIcon, text: text, mono: shown.isRunningMono)
        .padding(.top, 9)
    } else if let phase = shown.phaseLabel {
      RunningActivityWell(icon: shown.runningActivityIcon, text: phase, mono: false)
        .padding(.top, 9)
    }

    HostLine(
      session: nil,
      hostName: shown.shown.hostName,
      platform: shown.platform,
      projectName: shown.shown.facts.projectName,
      trailingText: shown.extraRunningText
    )
    .padding(.top, 7)
  }

  /// 回合结束卡片：绿勾 + 完成摘要 + 电脑与总耗时。
  @ViewBuilder private var ended: some View {
    HStack(spacing: 8) {
      LiveMark(agentId: shown.shown.facts.agentId, size: 20)
      Text(verbatim: shown.shown.title ?? String(localized: "Session"))
        .font(.system(size: 14.5, weight: .semibold))
        .lineLimit(1)
      Spacer(minLength: 8)
      Text("Now")
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(LiveInk.tertiary)
    }
    HStack(spacing: 7) {
      Image(icon: .checkCircle).font(.system(size: 18)).foregroundStyle(LiveInk.success)
      Text("Finished").fontWeight(.semibold)
      if let text = shown.shown.text {
        Text(verbatim: "· \(text)").foregroundStyle(LiveInk.secondary).lineLimit(1)
      }
    }
    .font(.system(size: 15))
    .padding(.top, 9)
    HostLine(
      session: shown.shown.facts.worked.map { String(localized: "Worked for \(LiveShown.duration($0))") },
      hostName: shown.shown.hostName, platform: shown.platform, sessionLast: true
    )
    .padding(.top, 6)
  }

  /// 运行出错卡片（新增）：红标警示 + 失败原因单行 + 点击排查引导。
  @ViewBuilder private var errorView: some View {
    HStack(spacing: 8) {
      LiveMark(agentId: shown.shown.facts.agentId, size: 20)
      Text(verbatim: shown.shown.title ?? String(localized: "Session"))
        .font(.system(size: 14.5, weight: .semibold))
        .lineLimit(1)
      Spacer(minLength: 8)
      Text("Failed")
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundStyle(LiveInk.danger)
    }
    HStack(spacing: 7) {
      Image(icon: .alert).font(.system(size: 17)).foregroundStyle(LiveInk.danger)
      Text(verbatim: shown.shown.text ?? String(localized: "Turn failed"))
        .foregroundStyle(LiveInk.dangerWellText)
        .lineLimit(1)
    }
    .font(.system(size: 14))
    .padding(.top, 8)
    HostLine(
      session: String(localized: "Tap to inspect"),
      hostName: shown.shown.hostName, platform: shown.platform, sessionLast: true
    )
    .padding(.top, 6)
  }

  /// 套餐限额用完卡片：红环 + 重置时刻 + 账号/受阻数 + 满格红色进度条。
  @ViewBuilder private var limit: some View {
    HStack(spacing: 8) {
      LimitRing(percent: 100, size: 19, width: 2.8)
      Text(shown.limitTitle)
        .font(.system(size: 14.5, weight: .semibold))
        .lineLimit(1)
      Spacer(minLength: 8)
      if let resets = shown.resetsLine {
        Text(verbatim: resets)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(LiveInk.dangerText)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
    }
    if shown.shown.facts.planLabel != nil || shown.shown.facts.agentId != nil {
      HStack(spacing: 7) {
        if let agentId = shown.shown.facts.agentId {
          AgentMark(agentId, size: 17)
        }
        Text(verbatim: shown.shown.facts.planLabel ?? shown.shown.title ?? String(localized: "Plan limits"))
          .font(.system(size: 14, weight: .medium))
          .lineLimit(1)
        Spacer(minLength: 8)
        if let paused = shown.shown.facts.pausedSessions {
          Text("\(paused) sessions paused")
            .font(.system(size: 12.5))
            .foregroundStyle(LiveInk.secondary)
        }
      }
      .padding(.top, 8)
    }
    Capsule()
      .fill(LiveInk.bad)
      .frame(height: 5)
      .padding(.top, 8)
    HostLine(
      session: String(localized: "Tap to open Usage"),
      hostName: shown.shown.hostName, platform: shown.platform, sessionLast: true
    )
    .padding(.top, 7)
  }
}

// MARK: 灵动岛展开态四区对称结构（Dynamic Island Expanded）

/// 展开态左上区域（摄像头左侧）：所有 5 种状态统一呈现标志 + 简洁状态动词。
private struct IslandExpandedLeading: View {
  let shown: LiveShown

  var body: some View {
    HStack(spacing: 6) {
      switch shown.effectiveKind {
      case .requests:
        LiveMark(agentId: shown.isPrivacyHidden ? nil : shown.shown.facts.agentId, size: 19)
        Text(shown.requestHeading)
          .foregroundStyle(LiveInk.primary)
      case .running:
        LiveMark(agentId: shown.shown.facts.agentId, size: 19)
        Text("Running")
          .foregroundStyle(LiveInk.primary)
      case .ended:
        LiveMark(agentId: shown.shown.facts.agentId, size: 19)
        Text("Finished")
          .foregroundStyle(LiveInk.success)
      case .error:
        LiveMark(agentId: shown.shown.facts.agentId, size: 19)
        Text("Failed")
          .foregroundStyle(LiveInk.danger)
      case .limit:
        LimitRing(percent: 100, size: 18, width: 2.6)
        Text("Limit hit")
          .foregroundStyle(LiveInk.primary)
      case .unavailable:
        LiveMark(agentId: nil, size: 19)
        Text(verbatim: "Kettu")
          .foregroundStyle(LiveInk.primary)
      }
    }
    .font(.system(size: 14, weight: .semibold))
    .lineLimit(1)
    .minimumScaleFactor(0.8)
  }
}

/// 展开态右上区域（摄像头右侧）：所有 5 种状态统一呈现语义胶囊，消除黑洞。
private struct IslandExpandedTrailing: View {
  let shown: LiveShown

  var body: some View {
    switch shown.effectiveKind {
    case .requests:
      HStack(spacing: 5) {
        Circle().fill(LiveInk.attention).frame(width: 6, height: 6)
        Text(shown.countLine)
      }
      .font(.system(size: 12, weight: .semibold))
      .monospacedDigit()
      .foregroundStyle(LiveInk.attentionText)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(LiveInk.attentionFill, in: Capsule())
      .lineLimit(1)
    case .running:
      HStack(spacing: 5) {
        RunningDots(size: 11)
        if let started = shown.shown.facts.turnStartedAt {
          Text(timerInterval: started...Date.distantFuture, countsDown: false)
            .monospacedDigit()
            .multilineTextAlignment(.leading)
            .frame(width: 36, alignment: .leading)
            .minimumScaleFactor(0.8)
        } else if let plan = shown.shown.facts.plan {
          Text(verbatim: "\(min(plan.done + 1, plan.total))/\(plan.total)").monospacedDigit()
        }
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(LiveInk.runText)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(LiveInk.runFill, in: Capsule())
      .lineLimit(1)
    case .ended:
      HStack(spacing: 4) {
        Image(icon: .checkCircle).font(.system(size: 12))
        if let worked = shown.shown.facts.worked {
          Text(verbatim: LiveShown.duration(worked)).monospacedDigit()
        } else {
          Text("Now")
        }
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(LiveInk.successText)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(LiveInk.successFill, in: Capsule())
      .lineLimit(1)
    case .error:
      HStack(spacing: 4) {
        Image(icon: .alert).font(.system(size: 12))
        if let code = shown.shown.facts.exitCode {
          Text("Exit \(code)").monospacedDigit()
        } else {
          Text("Error")
        }
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(LiveInk.dangerText)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(LiveInk.dangerFill, in: Capsule())
      .lineLimit(1)
    case .limit:
      if let resets = shown.resetsLine {
        Text(verbatim: resets)
          .font(.system(size: 11.5, weight: .semibold))
          .monospacedDigit()
          .foregroundStyle(LiveInk.dangerText)
          .padding(.horizontal, 7)
          .padding(.vertical, 3.5)
          .background(LiveInk.dangerFill, in: Capsule())
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
    case .unavailable:
      if let host = shown.shown.hostName {
        Text(verbatim: host)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(LiveInk.tertiary)
          .lineLimit(1)
      } else {
        Image(icon: .external)
          .font(.system(size: 12.5))
          .foregroundStyle(LiveInk.tertiary)
      }
    }
  }
}

/// 展开态下方全宽内容区（严格控制在系统 160pt 高度预算内）。
private struct IslandExpandedBottom: View {
  let shown: LiveShown

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      switch shown.effectiveKind {
      case .requests:
        if shown.isPrivacyHidden {
          HStack(spacing: 6) {
            Image(icon: .lock).font(.system(size: 13)).foregroundStyle(LiveInk.tertiary)
            Text("Details hidden · Tap to open Kettu")
              .font(.system(size: 13))
              .foregroundStyle(LiveInk.secondary)
              .lineLimit(1)
          }
          .padding(.top, 2)
        } else {
          let quick = shown.shown.facts.quickOptions
          let compactQuestion = quick?.target == .question
          if compactQuestion, let body = shown.cleanAskBody ?? shown.ask {
            // 提问快捷选择态采用精简正文行，为 2–3 条全宽选项腾出垂直空间，严守 160pt 高度红线。
            Text(verbatim: body)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(LiveInk.primary)
              .lineLimit(quick?.items.isEmpty == true ? 2 : 1)
          } else if let body = shown.cleanAskBody ?? shown.ask {
            RequestWell(
              icon: shown.requestIcon,
              text: body,
              mono: shown.requestIcon == .terminal || shown.requestIcon == .fileEdit,
              diffAdded: shown.shown.facts.diffAdded,
              diffRemoved: shown.shown.facts.diffRemoved,
              compact: true
            )
          }
          // 超过 2 行选项时在灵动岛展开态省略次要归属行，避免总高突破系统上限被截断。
          if quick == nil || (quick?.items.count ?? 0) <= 1 {
            HostLine(session: shown.session, hostName: shown.shown.hostName, platform: shown.platform)
          }
          if let quick, let answer = shown.shown.answer {
            QuickOptionsView(answer: answer, quick: quick, compact: true)
          } else if let answer = shown.shown.answer {
            AnswerButtons(answer: answer, height: 35)
          } else {
            HStack(spacing: 6) {
              Image(icon: .external).font(.system(size: 14))
              Text("Open in Kettu")
            }
            .font(.system(size: 14.5, weight: .medium))
            .foregroundStyle(LiveInk.primaryText)
            .frame(maxWidth: .infinity, minHeight: 35)
            .background(LiveInk.primaryFill, in: Capsule())
          }
        }

      case .running:
        Text(verbatim: shown.shown.title ?? String(localized: "Running"))
          .font(.system(size: 15, weight: .semibold))
          .lineLimit(1)
        if let plan = shown.shown.facts.plan {
          PlanStepTrailCard(shown: shown, plan: plan, compact: true)
        } else if let text = shown.shown.text, !text.isEmpty {
          RunningActivityWell(icon: shown.runningActivityIcon, text: text, mono: shown.isRunningMono, compact: true)
        } else if let phase = shown.phaseLabel {
          RunningActivityWell(icon: shown.runningActivityIcon, text: phase, mono: false, compact: true)
        }
        HostLine(
          session: nil,
          hostName: shown.shown.hostName,
          platform: shown.platform,
          projectName: shown.shown.facts.projectName,
          trailingText: shown.extraRunningText)

      case .ended:
        Text(verbatim: shown.shown.title ?? String(localized: "Session"))
          .font(.system(size: 15, weight: .semibold))
          .lineLimit(1)
        HStack(spacing: 6) {
          if let text = shown.shown.text {
            Text(verbatim: text).foregroundStyle(LiveInk.secondary).lineLimit(1)
          }
          Spacer(minLength: 6)
          if let host = shown.shown.hostName {
            HStack(spacing: 4) {
              PlatformLogo(platform: shown.platform, size: 11)
              Text(verbatim: host).lineLimit(1)
            }
            .foregroundStyle(LiveInk.tertiary)
          }
        }
        .font(.system(size: 13))

      case .error:
        Text(verbatim: shown.shown.title ?? String(localized: "Session"))
          .font(.system(size: 15, weight: .semibold))
          .lineLimit(1)
        Text(verbatim: shown.shown.text ?? String(localized: "Turn failed"))
          .font(.system(size: 13))
          .foregroundStyle(LiveInk.dangerWellText)
          .lineLimit(1)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(LiveInk.dangerWell, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        HostLine(
          session: String(localized: "Tap to inspect"),
          hostName: shown.shown.hostName, platform: shown.platform, sessionLast: true)

      case .limit:
        HStack(spacing: 7) {
          if let agentId = shown.shown.facts.agentId {
            AgentMark(agentId, size: 16)
          }
          let detail = [shown.shown.facts.planLabel, shown.shown.facts.window].compactMap(\.self).joined(
            separator: " · ")
          Text(verbatim: detail.isEmpty ? shown.limitTitle : detail)
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
          Spacer(minLength: 6)
          Text(verbatim: "100%")
            .font(.system(size: 14, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(LiveInk.bad)
        }
        Capsule().fill(LiveInk.bad).frame(height: 5)
        HostLine(
          session: shown.shown.facts.pausedSessions.map { String(localized: "\($0) sessions paused") }
            ?? String(localized: "Tap to open Usage"),
          hostName: shown.shown.hostName, platform: shown.platform, sessionLast: true)

      case .unavailable:
        HStack(spacing: 6) {
          Image(icon: .external).font(.system(size: 13)).foregroundStyle(LiveInk.tertiary)
          Text("Open Kettu")
            .font(.system(size: 13))
            .foregroundStyle(LiveInk.secondary)
            .lineLimit(1)
        }
        .padding(.top, 2)
      }
    }
    .foregroundStyle(LiveInk.primary)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, 4)
  }
}

// MARK: 灵动岛紧凑态与最小态（Compact & Minimal）

/// 紧凑态左侧：展示会话智能体标志，限额态展示满格红环。
private struct IslandLeading: View {
  let shown: LiveShown

  var body: some View {
    if shown.effectiveKind == .limit {
      LimitRing(percent: 100, size: 16, width: 2.5).padding(.leading, 2)
    } else if shown.effectiveKind == .unavailable {
      LiveMark(agentId: nil, size: 19).padding(.leading, 2)
    } else {
      LiveMark(agentId: shown.isPrivacyHidden ? nil : shown.shown.facts.agentId, size: 19).padding(.leading, 2)
    }
  }
}

/// 紧凑态右侧：所有状态字符严格收敛（最多 5 字符），绝不挤占状态栏时间与电量。
private struct IslandTrailing: View {
  let shown: LiveShown

  var body: some View {
    Group {
      switch shown.effectiveKind {
      case .requests:
        if let count = shown.shown.count, count > 0 {
          WaitingCount(count: count)
        }
      case .error:
        Image(icon: .alert).font(.system(size: 15.5)).foregroundStyle(LiveInk.bad)
      case .running:
        if let plan = shown.shown.facts.plan {
          HStack(spacing: 4.5) {
            ProgressRing(share: Double(plan.done) / Double(plan.total), color: LiveInk.control, size: 14.5, width: 2.2)
            Text(verbatim: "\(min(plan.done + 1, plan.total))/\(plan.total)")
          }
        } else {
          RunningDots(size: 14)
        }
      case .ended:
        Image(icon: .checkCircle).font(.system(size: 15.5)).foregroundStyle(LiveInk.success)
      case .limit:
        if let short = shown.resetsCompact {
          Text(verbatim: short)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(LiveInk.dangerText)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
      case .unavailable:
        Circle().fill(LiveInk.faint).frame(width: 6, height: 6)
      }
    }
    .font(.system(size: 13, weight: .semibold))
    .monospacedDigit()
    .foregroundStyle(LiveInk.primary)
    .padding(.trailing, 2)
  }
}

/// 最小态（其他 App 占岛时的独立小圆）：居中展示最强语义徽标，永不留空黑圆。
private struct IslandMinimal: View {
  let shown: LiveShown

  var body: some View {
    switch shown.effectiveKind {
    case .requests:
      if let count = shown.shown.count, count > 0 {
        WaitingCount(count: count, compact: true)
      }
    case .error: Image(icon: .alert).font(.system(size: 15.5)).foregroundStyle(LiveInk.bad)
    case .running: RunningDots(size: 14)
    case .ended: Image(icon: .checkCircle).font(.system(size: 15.5)).foregroundStyle(LiveInk.success)
    case .limit: LimitRing(percent: 100, size: 16, width: 2.4)
    case .unavailable: LiveMark(agentId: nil, size: 16)
    }
  }
}

// MARK: 共享局部子组件

/// 静态狐狸橙光圈圆点（用于实时活动暗色表面）。
private struct WaitHaloDot: View {
  let size: CGFloat
  let color: Color

  var body: some View {
    Circle()
      .fill(color)
      .frame(width: size, height: size)
      .padding(2.5)
      .background(color.opacity(0.28), in: Circle())
      .accessibilityHidden(true)
  }
}

/// 请求详情槽：左侧语义图标 + 等宽命令或正文 + 可选文件 Diff 行数统计。
private struct RequestWell: View {
  let icon: ImageResource
  let text: String
  var mono = true
  var diffAdded: Int?
  var diffRemoved: Int?
  var compact = false

  var body: some View {
    HStack(spacing: 7) {
      Image(icon: icon)
        .font(.system(size: compact ? 13.5 : 14.5))
        .foregroundStyle(LiveInk.fox)
      Text(verbatim: text)
        .font(mono ? .system(size: compact ? 13 : 13.5, design: .monospaced) : .system(size: 13.5))
        .foregroundStyle(LiveInk.primary)
        .lineLimit(1)
      if diffAdded != nil || diffRemoved != nil {
        Spacer(minLength: 4)
        HStack(spacing: 4) {
          if let added = diffAdded {
            Text(verbatim: "+\(added)").foregroundStyle(LiveInk.add)
          }
          if let removed = diffRemoved {
            Text(verbatim: "-\(removed)").foregroundStyle(LiveInk.del)
          }
        }
        .font(.system(size: 12, weight: .semibold, design: .monospaced))
        .fixedSize(horizontal: true, vertical: false)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, compact ? 7 : 8)
    .frame(maxWidth: .infinity, minHeight: compact ? 32 : 36, alignment: .leading)
    .background(LiveInk.well, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .strokeBorder(LiveInk.wellBorder, lineWidth: 0.5)
    )
  }
}

/// 运行中实时工具/阶段状态槽：精致微底 + 语义图标 + 等宽命令或状态文案。
private struct RunningActivityWell: View {
  let icon: ImageResource
  let text: String
  var mono = false
  var compact = false

  var body: some View {
    HStack(spacing: 6) {
      Image(icon: icon)
        .font(.system(size: compact ? 12 : 13))
        .foregroundStyle(LiveInk.control)
      Text(verbatim: text)
        .font(mono ? .system(size: compact ? 12 : 12.5, design: .monospaced) : .system(size: compact ? 12.5 : 13))
        .foregroundStyle(LiveInk.primary)
        .lineLimit(1)
    }
    .padding(.horizontal, 9)
    .padding(.vertical, compact ? 5.5 : 7)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(LiveInk.well, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(LiveInk.wellBorder, lineWidth: 0.5)
    )
  }
}

/// 方案 B · 迷你步骤轨迹卡：
/// - 全部步骤标完仍在收尾（如 4/4）：第 1 行展示刚完成的最后一步（带绿勾与 4/4），第 2 行展示此刻正在执行的收尾动作或阶段（带「收尾中」标记）；
/// - 步骤进行中（如 2/4）：展示最近完成步骤（若有）+ 当前步骤编号与标题 + 底部可选实时命令条（compact 模式严控 2 行适配灵动岛高度）。
private struct PlanStepTrailCard: View {
  let shown: LiveShown
  let plan: ActivityFacts.Plan
  let compact: Bool

  private var allDone: Bool { plan.done >= plan.total }
  private var activeStepNumber: Int { min(plan.done + 1, plan.total) }
  private var ratioText: String { allDone ? "\(plan.total)/\(plan.total)" : "\(activeStepNumber)/\(plan.total)" }
  private var liveToolText: String? {
    guard let text = shown.shown.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
    return text
  }
  private var lastDoneText: String? {
    guard let text = plan.lastCompleted?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
      return nil
    }
    return text
  }
  private var currentStepText: String {
    if let cur = plan.current?.trimmingCharacters(in: .whitespacesAndNewlines), !cur.isEmpty {
      return cur
    }
    return shown.phaseLabel ?? String(localized: "Moving to next step")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: compact ? 5 : 6) {
      if allDone {
        // 第 1 行：最后完成的步骤（旧主机未传 lastCompleted 时优雅回退为「全部 N 步已完成」）
        HStack(spacing: 7) {
          ZStack {
            Circle().fill(LiveInk.success.opacity(0.22))
            Image(icon: .check)
              .font(.system(size: 8.5, weight: .bold))
              .foregroundStyle(LiveInk.success)
          }
          .frame(width: 15, height: 15)

          Text(verbatim: lastDoneText ?? String(localized: "All \(plan.total) steps completed"))
            .font(.system(size: compact ? 12 : 12.5))
            .foregroundStyle(LiveInk.secondary)
            .lineLimit(1)

          Spacer(minLength: 6)

          Text(verbatim: ratioText)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(LiveInk.success)
        }

        // 第 2 行：此刻正在做的收尾工具或阶段（如「正在撰写回复…」或实时命令）
        HStack(spacing: 7) {
          ZStack {
            Circle().fill(LiveInk.control.opacity(0.22))
            Image(icon: shown.runningActivityIcon)
              .font(.system(size: 8.5, weight: .semibold))
              .foregroundStyle(LiveInk.control)
          }
          .frame(width: 15, height: 15)

          Text(verbatim: liveToolText ?? shown.phaseLabel ?? String(localized: "Wrapping up…"))
            .font(
              liveToolText != nil && shown.isRunningMono
                ? .system(size: compact ? 12 : 12.5, weight: .medium, design: .monospaced)
                : .system(size: compact ? 12.5 : 13, weight: .medium)
            )
            .foregroundStyle(LiveInk.primary)
            .lineLimit(1)

          Spacer(minLength: 6)

          Text("Wrapping up")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(LiveInk.control)
            .fixedSize(horizontal: true, vertical: false)
        }
      } else {
        // 进行中态：锁屏大卡或灵动岛无工具行时，先呈现最近完成的上一步，建立清晰步骤轨迹感
        if let prev = lastDoneText, !compact || liveToolText == nil {
          HStack(spacing: 7) {
            ZStack {
              Circle().fill(LiveInk.success.opacity(0.22))
              Image(icon: .check)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(LiveInk.success)
            }
            .frame(width: 15, height: 15)

            Text(verbatim: prev)
              .font(.system(size: compact ? 11.5 : 12))
              .foregroundStyle(LiveInk.tertiary)
              .lineLimit(1)

            Spacer(minLength: 6)

            Text("Done")
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(LiveInk.tertiary)
          }
        }

        // 主高亮行：当前正在推进的步骤编号与步骤标题
        HStack(spacing: 7) {
          ZStack {
            Circle().fill(LiveInk.fox.opacity(0.26))
            Text(verbatim: "\(activeStepNumber)")
              .font(.system(size: 9.5, weight: .bold).monospacedDigit())
              .foregroundStyle(LiveInk.attentionText)
          }
          .frame(width: 15, height: 15)

          Text(verbatim: currentStepText)
            .font(.system(size: compact ? 12.5 : 13, weight: .semibold))
            .foregroundStyle(LiveInk.primary)
            .lineLimit(1)

          Spacer(minLength: 6)

          Text(verbatim: ratioText)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(LiveInk.attentionText)
        }

        // 若此刻同时正在跑具体工具/命令，底部用极细分割线附加实时动作行
        if let tool = liveToolText {
          HStack(spacing: 6) {
            Image(icon: shown.runningActivityIcon)
              .font(.system(size: 11))
              .foregroundStyle(LiveInk.control)
              .frame(width: 15)
            Text(verbatim: tool)
              .font(
                shown.isRunningMono
                  ? .system(size: 11.5, design: .monospaced)
                  : .system(size: 12)
              )
              .foregroundStyle(LiveInk.secondary)
              .lineLimit(1)
          }
          .padding(.top, 4)
          .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
          }
        }
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, compact ? 6.5 : 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(LiveInk.well, in: RoundedRectangle(cornerRadius: 11.5, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 11.5, style: .continuous)
        .strokeBorder(LiveInk.wellBorder, lineWidth: 0.5)
    )
  }
}

/// 归属事实行：支持会话标题、电脑系统图标 + 名称、可选项目文件夹名，以及右对齐多任务计数胶囊。
private struct HostLine: View {
  let session: String?
  let hostName: String?
  let platform: String?
  var projectName: String? = nil
  var sessionLast = false
  var trailingText: String? = nil

  var body: some View {
    HStack(spacing: 5) {
      if !sessionLast, let session {
        Text(verbatim: session).lineLimit(1)
        if hostName != nil { Text(verbatim: "·").foregroundStyle(LiveInk.faint) }
      }
      if let hostName {
        PlatformLogo(platform: platform, size: 11.5)
        Text(verbatim: hostName).lineLimit(1).layoutPriority(1)
      }
      if let projectName {
        if hostName != nil { Text(verbatim: "·").foregroundStyle(LiveInk.faint) }
        Image(icon: .folder).font(.system(size: 12)).foregroundStyle(LiveInk.control)
        Text(verbatim: projectName).lineLimit(1)
      }
      if sessionLast, let session {
        if hostName != nil || projectName != nil { Text(verbatim: "·").foregroundStyle(LiveInk.faint) }
        Text(verbatim: session).lineLimit(1)
      }
      if let trailingText {
        Spacer(minLength: 6)
        Text(verbatim: trailingText)
          .font(.system(size: 11, weight: .semibold).monospacedDigit())
          .foregroundStyle(LiveInk.secondary)
          .padding(.horizontal, 7)
          .padding(.vertical, 2)
          .background(LiveInk.surface, in: Capsule())
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
    }
    .font(.system(size: 12.5))
    .foregroundStyle(LiveInk.secondary)
  }
}

/// 锁屏与灵动岛展开态的一次性审批胶囊按钮（拒绝 / 允许一次）。
private struct AnswerButtons: View {
  let answer: PushNotice
  let height: CGFloat

  var body: some View {
    HStack(spacing: 8) {
      if answer.deny != nil {
        Button(intent: DenyRequestIntent(answer)) {
          HStack(spacing: 5) {
            Image(icon: .close).font(.system(size: 15)).foregroundStyle(LiveInk.danger)
            Text("Deny")
          }
          .frame(maxWidth: .infinity, minHeight: height)
          .background(LiveInk.surface, in: Capsule())
        }
        .buttonStyle(.plain)
      }
      Button(intent: AllowRequestIntent(answer)) {
        HStack(spacing: 5) {
          Image(icon: .check).font(.system(size: 15))
          Text("Allow once")
        }
        .foregroundStyle(LiveInk.primaryText)
        .frame(maxWidth: .infinity, minHeight: height)
        .background(LiveInk.primaryFill, in: Capsule())
      }
      .buttonStyle(.plain)
    }
    .font(.system(size: 14.5, weight: .medium))
  }
}

/// 灵动岛与锁屏实时活动的快捷选项视图（v2 克制可读策略 X）：
/// - 2 项短文案：左右双大胶囊；2 项长文案：上下全宽编号行；
/// - 3 项单选：上下 3 条编号全宽行（对齐 Mac 岛心智）；
/// - 权限三选一：上行拒绝/允许一次 + 下行全宽始终允许；
/// - 4+ 项单选：1 条全宽推荐首选 + 下方「查看全部 N 个选项」；
/// - 多题 / 多选：直接引导打开 Kettu 完整回答。
private struct QuickOptionsView: View {
  let answer: PushNotice
  let quick: LiveQuickOptions
  let compact: Bool

  /// 按 CJK 双宽、ASCII 单宽估算短文案阈值（≤ 8 个中文字符或 16 个英文字符可并排展示）。
  private static func isShortLabel(_ text: String) -> Bool {
    var width = 0
    for scalar in text.unicodeScalars {
      width += scalar.value > 0x2E7F ? 2 : 1
      if width > 16 { return false }
    }
    return true
  }

  private var isPermissionTriple: Bool {
    quick.target == .permission && quick.items.count == 3
  }

  private var isOverflowSinglePick: Bool {
    quick.target == .question && quick.items.count == 1 && quick.total > 1
  }

  var body: some View {
    if quick.items.isEmpty {
      openAppBar(
        text: quick.questionCount > 1
          ? String(localized: "Answer in Kettu (\(quick.questionCount))")
          : (quick.multiSelect
            ? String(localized: "Choose in Kettu")
            : String(localized: "View all \(quick.total) options")),
        height: compact ? 34 : 38
      )
    } else if isPermissionTriple {
      let allow = quick.items.first { $0.style == .allow } ?? quick.items[0]
      let deny = quick.items.first { $0.style == .deny } ?? quick.items[1]
      let always = quick.items.first { $0.style == .recommended } ?? quick.items[2]
      VStack(spacing: compact ? 5 : 6) {
        HStack(spacing: 7) {
          optionButton(deny, index: nil, centered: true, height: compact ? 32 : 36)
          optionButton(allow, index: nil, centered: true, height: compact ? 32 : 36)
        }
        optionButton(always, index: nil, centered: false, height: compact ? 28 : 32)
      }
    } else if isOverflowSinglePick {
      VStack(spacing: compact ? 5 : 6) {
        optionButton(quick.items[0], index: 1, centered: false, height: compact ? 31 : 35)
        openAppBar(
          text: String(localized: "View all \(quick.total) options"),
          height: compact ? 27 : 31
        )
      }
    } else if quick.items.count == 2 && quick.items.allSatisfy({ Self.isShortLabel($0.label) }) {
      HStack(spacing: 8) {
        optionButton(quick.items[0], index: nil, centered: true, height: compact ? 35 : 39)
        optionButton(quick.items[1], index: nil, centered: true, height: compact ? 35 : 39)
      }
    } else {
      let rowHeight: CGFloat =
        quick.items.count >= 3
        ? (compact ? 27 : 32)
        : (compact ? 31 : 35)
      VStack(spacing: compact ? 4.5 : 6) {
        ForEach(Array(quick.items.enumerated()), id: \.element.id) { idx, item in
          optionButton(item, index: idx + 1, centered: false, height: rowHeight)
        }
      }
    }
  }

  @ViewBuilder
  private func optionButton(_ item: LiveQuickOption, index: Int?, centered: Bool, height: CGFloat) -> some View {
    if quick.target == .question {
      Button(intent: AnswerQuestionOptionIntent(answer, optionId: item.id)) {
        optionLabel(item, index: index, centered: centered, height: height)
      }
      .buttonStyle(.plain)
    } else {
      Button(intent: AnswerPermissionOptionIntent(answer, optionId: item.id, allows: item.style != .deny)) {
        optionLabel(item, index: index, centered: centered, height: height)
      }
      .buttonStyle(.plain)
    }
  }

  private func optionLabel(_ item: LiveQuickOption, index: Int?, centered: Bool, height: CGFloat) -> some View {
    let fg: Color =
      switch item.style {
      case .recommended: LiveInk.primaryText
      case .allow: LiveInk.attentionText
      case .deny: LiveInk.dangerText
      case .normal: LiveInk.primary
      }
    let bg: Color =
      switch item.style {
      case .recommended: LiveInk.primaryFill
      case .allow: LiveInk.attentionFill
      case .deny: LiveInk.dangerFill
      case .normal: LiveInk.surface
      }
    return HStack(spacing: 6) {
      if let index {
        Text(verbatim: "\(index)")
          .font(.system(size: 10.5, weight: .bold, design: .monospaced))
          .frame(width: 17, height: 17)
          .background(
            Color.white.opacity(item.style == .recommended ? 0.22 : 0.14),
            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      } else if item.style == .deny {
        Image(icon: .close).font(.system(size: 13.5)).foregroundStyle(LiveInk.danger)
      } else if item.style == .allow {
        Image(icon: .check).font(.system(size: 13.5))
      }

      Text(verbatim: item.label)
        .font(.system(size: compact ? 12.5 : 13.5, weight: .semibold))
        .lineLimit(1)

      if !centered {
        Spacer(minLength: 4)
      }

      if item.style == .recommended, quick.target == .question {
        Text("Recommended")
          .font(.system(size: 10, weight: .semibold))
          .padding(.horizontal, 6)
          .padding(.vertical, 1.5)
          .background(Color.white.opacity(0.18), in: Capsule())
      }
    }
    .foregroundStyle(fg)
    .padding(.horizontal, centered ? 10 : 10)
    .frame(maxWidth: .infinity, minHeight: height)
    .background(bg, in: RoundedRectangle(cornerRadius: centered ? height / 2 : 10, style: .continuous))
  }

  private func openAppBar(text: String, height: CGFloat) -> some View {
    HStack(spacing: 5) {
      Text(verbatim: text)
        .font(.system(size: compact ? 12 : 13, weight: .medium))
        .lineLimit(1)
      Image(icon: .external)
        .font(.system(size: 12))
    }
    .foregroundStyle(LiveInk.secondary)
    .frame(maxWidth: .infinity, minHeight: height)
    .background(LiveInk.well, in: Capsule())
  }
}

/// Attention dot and positive pending request count for compact and minimal Dynamic Island views.
private struct WaitingCount: View {
  let count: Int
  var compact = false

  var body: some View {
    HStack(spacing: compact ? 3.5 : 4.5) {
      Circle()
        .fill(LiveInk.attention)
        .frame(width: 7, height: 7)
        .padding(compact ? 1.5 : 2)
        .background(LiveInk.attention.opacity(0.28), in: Circle())
      Text(count, format: .number)
        .font(.system(size: 13, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(LiveInk.primary)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("\(count) need you"))
  }
}

/// 智能体图标，未携带智能体标识时回退为 Kettu 应用图标。
private struct LiveMark: View {
  let agentId: String?
  let size: CGFloat

  var body: some View {
    if let agentId {
      AgentMark(agentId, size: size)
    } else {
      Image(.kettuIcon)
        .resizable()
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        .accessibilityHidden(true)
    }
  }
}

/// 运行中静态九点阵（Live Activity 不支持连续自定义帧动画）。
private struct RunningDots: View {
  let size: CGFloat

  var body: some View {
    DotMatrix(phase: .chase, size: size)
  }
}

/// 电脑操作系统图标映射。
struct PlatformLogo: View {
  let platform: String?
  let size: CGFloat

  var body: some View {
    let system: String? =
      switch platform {
      case "darwin", "macOS": "macOS"
      case "win32", "Windows": "Windows"
      case "linux", "Linux": "Linux"
      default: nil
      }
    if let system {
      HostIcon(HostInfo(id: "", name: "", kind: .desktop, system: system), size: size)
    }
  }
}
