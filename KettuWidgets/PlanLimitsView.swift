import KettuKit
import SwiftUI
import WidgetKit

/// 套餐限额全尺寸小组件（对齐 Usage V2 同心多窗口环语言）：
/// - Small：单账号黄金平衡构图（同心双环 + 紧迫大百分比 + 7d/5h 双行重置明细）
/// - Medium（方案 A）：双卡同心环，同时看清最紧两个账号的 7d 与 5h 窗口
/// - Large：今日用量头 + 2×2 四账号同心环看板 + 可用重置提示
/// - Lock Screen：圆形仪表 / 横向进度条矩形 / 单行文本
struct PlanLimitsView: View {
  nonisolated static let mostShown = 4

  let entry: UsageEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var renderingMode

  private var accounts: [LimitCardModel] {
    let ordered = entry.snapshot.leading(entry.account)
    let cap: Int =
      switch family {
      case .systemLarge: 4
      case .systemMedium: useMediumBars(count: ordered.count) ? 3 : 2
      default: 1
      }
    return ordered.prefix(cap).map { LimitCardModel(account: $0, now: entry.date) }
  }

  /// 判断 Medium 尺寸是否采用 3 账号紧凑进度条布局（自动模式下 ≥3 账号启用）。
  private func useMediumBars(count: Int) -> Bool {
    switch entry.mediumStyle {
    case .bars: return true
    case .rings: return false
    case .auto: return count >= 3
    }
  }

  private var accented: Bool { renderingMode == .accented }

  var body: some View {
    content
      .widgetURL(accounts.first.flatMap { LimitCardModel.usageURL($0.account.hostId) })
      .containerBackground(for: .widget) { background }
  }

  @ViewBuilder private var content: some View {
    switch family {
    case .systemLarge:
      LargeLimits(
        cards: accounts,
        todayTokens: entry.snapshot.todayTokens,
        readAt: accounts.first?.readAt,
        metric: entry.metric,
        accented: accented)
    case .systemMedium:
      let totalCount = entry.snapshot.accounts.count
      if useMediumBars(count: totalCount) {
        MediumBarLimits(
          cards: accounts,
          totalAccounts: totalCount,
          readAt: accounts.first?.readAt,
          metric: entry.metric,
          accented: accented)
      } else {
        MediumLimits(
          cards: accounts,
          readAt: accounts.first?.readAt,
          metric: entry.metric,
          accented: accented)
      }
    case .accessoryRectangular:
      RectangularLimit(card: accounts.first, metric: entry.metric)
    case .accessoryCircular:
      CircularLimit(card: accounts.first, metric: entry.metric)
    case .accessoryInline:
      InlineLimit(card: accounts.first, metric: entry.metric)
    default:
      SmallLimit(card: accounts.first, metric: entry.metric, accented: accented)
    }
  }

  @ViewBuilder private var background: some View {
    switch family {
    case .systemSmall, .systemMedium, .systemLarge: Palette.card
    case .accessoryInline: Color.clear
    default: AccessoryWidgetBackground()
    }
  }
}

/// 单个订阅账号在小组件中的多窗口展示模型，复用 KettuKit 的 `cardWindows(now:)` 排序规则。
struct LimitCardModel: Identifiable {
  let account: UsageSnapshot.Account
  let now: Date
  let windows: [CardWindow]
  let tightest: CardWindow?

  var id: String { account.key }

  init(account: UsageSnapshot.Account, now: Date) {
    self.account = account
    self.now = now
    let nowMs = now.timeIntervalSince1970 * 1000
    let sorted = account.allLimits.cardWindows(now: nowMs)
    self.windows = sorted
    self.tightest = sorted.max { a, b in
      a.reached != b.reached ? !a.reached : a.percent < b.percent
    }
  }

  /// 同心环最多绘制 3 层（外环长周期，内环短周期）。
  var ringWindows: [CardWindow] { Array(windows.prefix(3)) }

  /// 小组件明细行最多展示 2 行（优先 7d 与 5h，或按紧迫程度排前两个窗口）。
  var detailWindows: [CardWindow] { Array(windows.prefix(2)) }

  /// 账号精简标题：优先自定义非邮箱标签，其次智能体名。
  var title: String {
    if let label = account.account, !label.isEmpty, !label.contains("@") {
      return label
    }
    if account.agentName == "Google Antigravity" { return "Antigravity" }
    if account.agentName == "Claude Code" { return "Claude" }
    return account.agentName
  }

  /// 套餐档位胶囊（如 "Plus"、"Max"、"Pro"）。
  var tier: String? {
    if let tier = account.tier, !tier.isEmpty { return tier }
    if let plan = account.plan {
      let words = plan.split(separator: " ")
      if words.count >= 2 { return String(words.last!) }
    }
    return nil
  }

  /// 紧迫窗口使用率（0.0...1.0）。
  var tightestShare: Double {
    guard let tightest else { return 0 }
    return tightest.reached ? 1 : min(1, max(0, Double(tightest.percent) / 100))
  }

  /// 按当前口径（已用 / 剩余）计算某窗口展示百分比整数（0...100）。
  static func displayPercent(for window: CardWindow, metric: LimitMetricMode) -> Int {
    let used = window.reached ? 100 : min(100, max(0, window.percent))
    return metric == .used ? used : max(0, 100 - used)
  }

  /// 按当前口径计算窗口进度条比例（0.0...1.0）。
  static func barShare(for window: CardWindow, metric: LimitMetricMode) -> Double {
    Double(displayPercent(for: window, metric: metric)) / 100
  }

  /// 紧迫窗口百分比文字："84%"、"16%" 或 "—"。
  func tightestPercentText(metric: LimitMetricMode = .used) -> String {
    guard let tightest else { return "—" }
    return "\(Self.displayPercent(for: tightest, metric: metric))%"
  }

  /// 紧迫窗口百分比文字（向后兼容默认已用口径）。
  var tightestPercentText: String {
    tightestPercentText(metric: .used)
  }

  /// 圆形仪表底部的纯数字："84" 或 "—"。
  func tightestNumber(metric: LimitMetricMode = .used) -> String {
    guard let tightest else { return "—" }
    return String(Self.displayPercent(for: tightest, metric: metric))
  }

  /// 紧迫窗口的语义色（文本色：70%+ 琥珀文字，90%+ 红色）。
  var tightestTextColor: Color {
    guard let tightest else { return Palette.ink }
    return Self.textColor(for: tightest)
  }

  /// 当前账号紧迫等级：高危（已满/≥90%）、预警（70–89%）或正常。
  enum Severity { case normal, warn, bad }

  var severity: Severity {
    guard let tightest else { return .normal }
    if tightest.reached || tightest.level == .bad { return .bad }
    if tightest.level == .warn { return .warn }
    return .normal
  }

  /// 是否已完全用尽最紧窗口。
  var isReached: Bool {
    tightest?.reached == true
  }

  /// Small 大字下方的副标题："5h reached"、"7-day used" 或 "7-day left"。
  func tightestCaption(metric: LimitMetricMode = .used) -> String {
    guard let tightest else { return String(localized: "Plan limits") }
    let short = Self.briefWindow(tightest.limit)
    if tightest.reached { return String(localized: "\(short) reached") }
    if metric == .remaining {
      return String(localized: "\(Self.shortWindow(tightest.limit)) left")
    }
    return String(localized: "\(Self.shortWindow(tightest.limit)) tightest")
  }

  /// "Read 9:38"（跨天显示月日）。
  var readAt: String {
    let observed = account.allLimits.map(\.observedAt).max() ?? account.limit.observedAt
    let date = Date(timeIntervalSince1970: observed / 1000)
    let when =
      Calendar.current.isDate(date, inSameDayAs: now)
      ? date.formatted(date: .omitted, time: .shortened)
      : date.formatted(.dateTime.month(.abbreviated).day())
    return String(localized: "Read \(when)")
  }

  static func textColor(for window: CardWindow) -> Color {
    if window.reached || window.level == .bad { return Palette.limitBad }
    if window.level == .warn { return Palette.planWarnText }
    return Palette.ink
  }

  /// 进度条填充语义色（对齐桌面 Usage V2 三段色彩）。
  static func barColor(for window: CardWindow) -> Color {
    if window.reached || window.level == .bad { return Palette.limitBad }
    if window.level == .warn { return Palette.limitWarn }
    return Palette.limitOk
  }

  /// 极短窗口标签："7d"、"5h"、"1m"、"1y" 或模型简名。
  static func briefWindow(_ limit: PlanLimit) -> String {
    switch limit.window {
    case "five_hour": return "5h"
    case "seven_day": return "7d"
    case "seven_day_opus": return "Opus"
    case "seven_day_sonnet": return "Sonnet"
    case "monthly": return "30d"
    case "annual": return "1y"
    default: return limit.label
    }
  }

  static func shortWindow(_ limit: PlanLimit) -> String {
    switch limit.window {
    case "five_hour": return String(localized: "5-hour")
    case "seven_day", "seven_day_opus", "seven_day_sonnet": return String(localized: "7-day")
    case "monthly": return String(localized: "Monthly")
    case "annual": return String(localized: "Annual")
    default: return limit.label
    }
  }

  /// 极短重置时间："1h 59m"、"11:20"、"Thu"、"Nov 8"（用于空间充裕的 Small 与锁屏）。
  func shortReset(_ limit: PlanLimit) -> String? {
    guard let ms = limit.resetsAt else { return nil }
    let date = Date(timeIntervalSince1970: ms / 1000)
    let apart = date.timeIntervalSince(now)
    if apart <= 0 { return String(localized: "Reset") }
    if apart < 3 * 3600 {
      let hours = Int(apart / 3600)
      let mins = Int((apart.truncatingRemainder(dividingBy: 3600)) / 60)
      if hours > 0 { return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h" }
      return "\(max(1, mins))m"
    }
    if apart < 86_400 {
      return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())
    }
    if apart < 7 * 86_400 {
      return date.formatted(.dateTime.weekday(.abbreviated))
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// 双列子卡专用超紧凑重置时间（≤ 3 字符，如 "45m"、"2h"、"Sun"，杜绝挤压 100% 百分比）。
  func compactReset(_ limit: PlanLimit) -> String? {
    guard let ms = limit.resetsAt else { return nil }
    let date = Date(timeIntervalSince1970: ms / 1000)
    let apart = date.timeIntervalSince(now)
    if apart <= 0 { return String(localized: "Reset") }
    if apart < 3600 {
      return "\(max(1, Int(apart / 60)))m"
    }
    if apart < 86_400 {
      return "\(max(1, Int((apart / 3600).rounded())))h"
    }
    if apart < 7 * 86_400 {
      return date.formatted(.dateTime.weekday(.abbreviated))
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// "resets 11:20" / "resets Thu"，用于锁屏矩形和单行微件。
  func resetsPhrase(_ limit: PlanLimit) -> String? {
    guard let short = shortReset(limit) else { return nil }
    if let ms = limit.resetsAt, Date(timeIntervalSince1970: ms / 1000) <= now {
      return String(localized: "reset \(short)")
    }
    return String(localized: "resets \(short)")
  }

  /// 今日 Token 紧凑格式："398.2M"、"4.2M"、"840K"。
  static func formatTokens(_ count: Int) -> String {
    let value = Double(count)
    if value >= 1_000_000_000 { return String(format: "%.1fB", value / 1_000_000_000) }
    if value >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000) }
    if value >= 1_000 { return String(format: "%.0fK", value / 1_000) }
    return "\(count)"
  }

  static func usageURL(_ hostId: String) -> URL? {
    var parts = URLComponents()
    parts.scheme = "kettu"
    parts.host = "usage"
    parts.queryItems = [URLQueryItem(name: "host", value: hostId)]
    return parts.url
  }
}

// MARK: 桌面小组件：Small / Medium / Large

/// Small（2×2）：顶行智能体 + 账号 + 档位/临界胶囊；中行同心双环 + 紧迫大数字；底行 7d / 5h 明细。
private struct SmallLimit: View {
  let card: LimitCardModel?
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    if let card {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 5) {
          AgentMark(card.account.agentId, size: 15, mono: accented)
          Text(verbatim: card.title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Spacer(minLength: 4)
          if card.severity == .bad && !accented {
            LimitAlertPill(reached: card.isReached)
          } else if let tier = card.tier {
            TierPill(text: tier, accented: accented)
          }
        }

        HStack(spacing: 10) {
          PlanRings(windows: card.ringWindows, size: 50, stroke: 4.8, gap: 2.4)
            .widgetAccentable()
          VStack(alignment: .leading, spacing: 1) {
            Text(card.tightestPercentText(metric: metric))
              .font(.system(size: 24, weight: .semibold).monospacedDigit())
              .tracking(-0.6)
              .foregroundStyle(accented ? Palette.ink : card.tightestTextColor)
              .lineLimit(1)
              .minimumScaleFactor(0.78)
            Text(verbatim: card.tightestCaption(metric: metric))
              .font(.system(size: 10.5))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
              .minimumScaleFactor(0.85)
          }
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 9)

        Spacer(minLength: 6)

        VStack(spacing: 3) {
          ForEach(card.detailWindows, id: \.limit.window) { window in
            WindowMetricRow(
              name: LimitCardModel.briefWindow(window.limit),
              percent: "\(LimitCardModel.displayPercent(for: window, metric: metric))%",
              color: accented ? Palette.ink : LimitCardModel.textColor(for: window),
              reset: card.shortReset(window.limit),
              fontSize: 11.5)
          }
        }
        .padding(.top, 7)
        .overlay(alignment: .top) {
          Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    } else {
      NoLimits()
    }
  }
}

/// Medium（4×2，经典双环）：双卡同心多窗口环，带临界红/琥珀语义描边与已用/剩余口径胶囊。
private struct MediumLimits: View {
  let cards: [LimitCardModel]
  let readAt: String?
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    if cards.isEmpty {
      NoLimits()
    } else {
      VStack(alignment: .leading, spacing: 9) {
        HStack(spacing: 6) {
          Text("Plan limits")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.ink)
          MetricModePill(metric: metric, accented: accented)
          Spacer(minLength: 6)
          if let readAt {
            Text(verbatim: readAt)
              .font(.system(size: 11).monospacedDigit())
              .foregroundStyle(Palette.faint)
          }
        }
        .lineLimit(1)

        HStack(spacing: 8) {
          ForEach(cards) { card in
            if let url = LimitCardModel.usageURL(card.account.hostId) {
              Link(destination: url) {
                AccountLimitCard(card: card, ringSize: 38, metric: metric, accented: accented)
              }
              .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
              AccountLimitCard(card: card, ringSize: 38, metric: metric, accented: accented)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

/// Medium（4×2，3 账号紧凑进度条模式）：多订阅用户一屏看全 3 个最紧账号的进度条与重置倒计时。
private struct MediumBarLimits: View {
  let cards: [LimitCardModel]
  let totalAccounts: Int
  let readAt: String?
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    if cards.isEmpty {
      NoLimits()
    } else {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 6) {
          Text("Plan limits")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.ink)
          MetricModePill(metric: metric, accented: accented)
          Spacer(minLength: 6)
          if let readAt {
            Text(verbatim: readAt)
              .font(.system(size: 11).monospacedDigit())
              .foregroundStyle(Palette.faint)
          }
        }
        .lineLimit(1)

        Spacer(minLength: 8)

        VStack(spacing: 9) {
          ForEach(cards) { card in
            if let url = LimitCardModel.usageURL(card.account.hostId) {
              Link(destination: url) {
                CompactAccountBarRow(card: card, metric: metric, accented: accented)
              }
            } else {
              CompactAccountBarRow(card: card, metric: metric, accented: accented)
            }
          }
        }

        Spacer(minLength: 6)

        if totalAccounts > cards.count {
          HStack {
            Text("+\(totalAccounts - cards.count) more accounts")
              .foregroundStyle(Palette.ink3)
            Spacer(minLength: 6)
            Text("Usage")
              .fontWeight(.semibold)
              .foregroundStyle(accented ? Palette.ink : Palette.primaryInk)
          }
          .font(.system(size: 10.5))
          .padding(.top, 5)
          .overlay(alignment: .top) {
            Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

/// 紧凑单行账号额度进度条（Medium 3 账号模式与 Overview Large 看板共用）。
struct CompactAccountBarRow: View {
  let card: LimitCardModel
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    let tightest = card.tightest
    let barColor: Color =
      if accented {
        .primary
      } else if let tightest {
        LimitCardModel.barColor(for: tightest)
      } else {
        Palette.limitOk
      }
    let fillShare: Double = tightest.map { LimitCardModel.barShare(for: $0, metric: metric) } ?? 0
    let resetText: String = {
      guard let tightest else { return "" }
      let win = LimitCardModel.briefWindow(tightest.limit)
      if let reset = card.compactReset(tightest.limit) {
        return "\(win) · \(reset)"
      }
      return win
    }()

    HStack(spacing: 7) {
      AgentMark(card.account.agentId, size: 14, mono: accented)
      Text(verbatim: card.tier.map { "\(card.title) \($0)" } ?? card.title)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .frame(width: 82, alignment: .leading)

      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(accented ? Color.primary.opacity(0.18) : Palette.ringTrack)
          if fillShare > 0 {
            Capsule()
              .fill(barColor)
              .frame(width: max(4, geo.size.width * fillShare))
          }
        }
      }
      .frame(height: 5)
      .widgetAccentable()

      Text(verbatim: card.tightestPercentText(metric: metric))
        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(accented ? Palette.ink : card.tightestTextColor)
        .frame(width: 34, alignment: .trailing)

      Text(verbatim: resetText)
        .font(.system(size: 10).monospacedDigit())
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
        .frame(width: 48, alignment: .trailing)
    }
    .accessibilityElement(children: .combine)
  }
}

/// Large（4×4）：今日 Token 概览（若有）+ 2×2 四账号 Usage V2 同心环网格 + 底部可用重置提示。
private struct LargeLimits: View {
  let cards: [LimitCardModel]
  let todayTokens: Int?
  let readAt: String?
  let metric: LimitMetricMode
  let accented: Bool

  private var resetHint: String? {
    guard let card = cards.first(where: { ($0.account.resetsCount ?? 0) > 0 }),
      let count = card.account.resetsCount
    else { return nil }
    return String(localized: "\(count) reset available on \(card.title)")
  }

  var body: some View {
    if cards.isEmpty {
      NoLimits()
    } else {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          if let tokens = todayTokens, tokens > 0 {
            Text(verbatim: LimitCardModel.formatTokens(tokens))
              .font(.system(size: 21, weight: .bold).monospacedDigit())
              .tracking(-0.5)
              .foregroundStyle(Palette.ink)
            Text("tokens today")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(Palette.ink3)
          } else {
            Text("Plan limits")
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(Palette.ink)
          }
          MetricModePill(metric: metric, accented: accented)
          Spacer(minLength: 6)
          if let readAt {
            Text(verbatim: readAt)
              .font(.system(size: 11).monospacedDigit())
              .foregroundStyle(Palette.faint)
          }
        }
        .lineLimit(1)

        let topRow = Array(cards.prefix(2))
        let bottomRow = Array(cards.dropFirst(2).prefix(2))
        VStack(spacing: 9) {
          HStack(spacing: 9) {
            ForEach(topRow) { card in
              linkedCard(card)
            }
          }
          if !bottomRow.isEmpty {
            HStack(spacing: 9) {
              ForEach(bottomRow) { card in
                linkedCard(card)
              }
              if bottomRow.count == 1 {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
              }
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)

        HStack(spacing: 5) {
          if let hint = resetHint {
            Image(icon: .repeat).font(.system(size: 12)).foregroundStyle(Palette.ink3)
            Text(verbatim: hint)
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          } else {
            Text("\(cards.count) accounts tracked")
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
          Spacer(minLength: 6)
          Text("Usage")
            .fontWeight(.semibold)
            .foregroundStyle(accented ? Palette.ink : Palette.primaryInk)
        }
        .font(.system(size: 11))
        .padding(.top, 7)
        .overlay(alignment: .top) {
          Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  @ViewBuilder private func linkedCard(_ card: LimitCardModel) -> some View {
    if let url = LimitCardModel.usageURL(card.account.hostId) {
      Link(destination: url) {
        AccountLimitCard(card: card, ringSize: 38, metric: metric, accented: accented)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      AccountLimitCard(card: card, ringSize: 38, metric: metric, accented: accented)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

/// 单个订阅账号的同心环内卡（Medium 双卡与 Large 2×2 复用），高危/预警状态自动高亮底色与描边。
private struct AccountLimitCard: View {
  let card: LimitCardModel
  let ringSize: CGFloat
  let metric: LimitMetricMode
  let accented: Bool

  private var cardFill: Color {
    if accented { return Color.primary.opacity(card.severity == .bad ? 0.14 : 0.08) }
    switch card.severity {
    case .bad: return Palette.dangerTint
    case .warn: return Palette.warningTint
    case .normal: return Palette.subtle
    }
  }

  private var cardStroke: Color {
    if accented { return .clear }
    switch card.severity {
    case .bad: return Palette.dangerBorder
    case .warn: return Palette.limitWarn.opacity(0.32)
    case .normal: return .clear
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 5) {
        AgentMark(card.account.agentId, size: 15, mono: accented)
        Text(verbatim: card.title)
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 3)
        if card.severity == .bad && !accented {
          LimitAlertPill(reached: card.isReached)
        } else if let tier = card.tier {
          TierPill(text: tier, accented: accented, onSubtle: true)
        }
      }

      Spacer(minLength: 0)

      HStack(spacing: 6) {
        PlanRings(windows: card.ringWindows, size: ringSize, stroke: 4.0, gap: 1.9)
          .widgetAccentable()
        VStack(alignment: .leading, spacing: 4) {
          ForEach(card.detailWindows, id: \.limit.window) { window in
            WindowMetricRow(
              name: LimitCardModel.briefWindow(window.limit),
              percent: "\(LimitCardModel.displayPercent(for: window, metric: metric))%",
              color: accented ? Palette.ink : LimitCardModel.textColor(for: window),
              reset: card.compactReset(window.limit),
              fontSize: 11,
              compact: true)
          }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 9)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(
      cardFill,
      in: RoundedRectangle(cornerRadius: 15, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 15, style: .continuous)
        .strokeBorder(cardStroke, lineWidth: 0.6)
    )
    .accessibilityElement(children: .combine)
  }
}

/// 顶栏口径指示胶囊（Used / Left），帮助一眼区分当前百分比口径。
struct MetricModePill: View {
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    Text(metric == .used ? "Used" : "Left")
      .font(.system(size: 9.5, weight: .semibold))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 5.5)
      .padding(.vertical, 1.5)
      .background(
        accented ? Color.primary.opacity(0.10) : Palette.subtle,
        in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.5)
      )
  }
}

/// 临界/触顶告警胶囊（替代常规档位胶囊，立刻聚焦将满账号）。
private struct LimitAlertPill: View {
  let reached: Bool

  var body: some View {
    Text(reached ? "Full" : "High")
      .font(.system(size: 10, weight: .bold))
      .foregroundStyle(Palette.limitBad)
      .lineLimit(1)
      .padding(.horizontal, 5.5)
      .padding(.vertical, 1.5)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 5, style: .continuous)
          .strokeBorder(Palette.dangerBorder, lineWidth: 0.6)
      )
  }
}

/// 对齐的三列窗口明细行：窗口短名 + 右对齐百分比 + 右对齐重置时刻。
private struct WindowMetricRow: View {
  let name: String
  let percent: String
  let color: Color
  let reset: String?
  let fontSize: CGFloat
  var compact = false

  var body: some View {
    HStack(spacing: compact ? 3 : 4) {
      Text(verbatim: name)
        .font(.system(size: compact ? fontSize - 0.5 : fontSize).monospacedDigit())
        .foregroundStyle(Palette.ink3)
        .frame(minWidth: compact ? 15 : 18, alignment: .leading)
      Text(verbatim: percent)
        .fontWeight(.semibold)
        .foregroundStyle(color)
        .fixedSize(horizontal: true, vertical: false)
        .frame(minWidth: compact ? 31 : 34, alignment: .trailing)
      Spacer(minLength: 2)
      if let reset {
        Text(verbatim: reset)
          .font(.system(size: fontSize - 0.5).monospacedDigit())
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
    }
    .font(.system(size: fontSize).monospacedDigit())
    .lineLimit(1)
  }
}

/// 精简套餐档位胶囊（如 Plus / Max / Pro）。
private struct TierPill: View {
  let text: String
  let accented: Bool
  var onSubtle = false

  var body: some View {
    Text(verbatim: text)
      .font(.system(size: 10.5, weight: .semibold))
      .foregroundStyle(Palette.ink2)
      .lineLimit(1)
      .padding(.horizontal, 6)
      .padding(.vertical, 1.5)
      .background(
        accented ? Color.primary.opacity(0.10) : (onSubtle ? Palette.card : Palette.subtle),
        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 5, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.5)
      )
  }
}

private struct NoLimits: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text("Plan limits").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
        Spacer()
        Text(verbatim: "Kettu").font(.system(size: 11)).foregroundStyle(Palette.faint)
      }
      Spacer(minLength: 0)
      Circle()
        .stroke(Palette.ringTrack, lineWidth: 3)
        .frame(width: 24, height: 24)
        .padding(.bottom, 2)
      Text("No plan limits yet").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Palette.ink)
      Text("Open Kettu once an agent on your computer reports its limits.")
        .font(.system(size: 11.5))
        .foregroundStyle(Palette.ink3)
        .lineLimit(3)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

// MARK: 锁屏小组件（Accessory Rectangular / Circular / Inline）

/// 锁屏矩形微件（L2）：单账号具备 ≥2 窗口时展示 7d + 5h 紧凑双进度条，单窗口回退经典单条。
private struct RectangularLimit: View {
  let card: LimitCardModel?
  let metric: LimitMetricMode

  var body: some View {
    VStack(alignment: .leading, spacing: 3.5) {
      if let card, let tightest = card.tightest {
        if card.detailWindows.count >= 2 {
          let first = card.detailWindows[0]
          let second = card.detailWindows[1]
          let resets = [card.compactReset(first.limit), card.compactReset(second.limit)]
            .compactMap(\.self)
            .joined(separator: "/")
          HStack(spacing: 4) {
            AgentMark(card.account.agentId, size: 12, mono: true)
            Text(verbatim: card.tier.map { "\(card.title) \($0)" } ?? card.title)
              .font(.system(size: 11.5, weight: .semibold))
              .lineLimit(1)
            Spacer(minLength: 4)
            if !resets.isEmpty {
              Text(verbatim: resets)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
          }
          .widgetAccentable()

          LockWindowBarRow(
            label: LimitCardModel.briefWindow(first.limit),
            share: LimitCardModel.barShare(for: first, metric: metric),
            percentText: "\(LimitCardModel.displayPercent(for: first, metric: metric))%",
            height: 4.0,
            opacity: 1.0)
          LockWindowBarRow(
            label: LimitCardModel.briefWindow(second.limit),
            share: LimitCardModel.barShare(for: second, metric: metric),
            percentText: "\(LimitCardModel.displayPercent(for: second, metric: metric))%",
            height: 3.5,
            opacity: 0.85)
        } else {
          HStack(spacing: 5) {
            AgentMark(card.account.agentId, size: 13, mono: true)
            Text(verbatim: card.tier.map { "\(card.title) \($0)" } ?? card.title)
              .font(.system(size: 12.5, weight: .semibold))
              .lineLimit(1)
            Spacer(minLength: 4)
            Text(card.tightestPercentText(metric: metric))
              .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
          }
          .widgetAccentable()

          GeometryReader { geo in
            let share = LimitCardModel.barShare(for: tightest, metric: metric)
            ZStack(alignment: .leading) {
              Capsule().fill(.primary.opacity(0.24))
              if share > 0 {
                Capsule()
                  .fill(.primary)
                  .frame(width: max(4, geo.size.width * share))
              }
            }
          }
          .frame(height: 4.5)
          .widgetAccentable()

          let reset = card.resetsPhrase(tightest.limit)
          let sub = [LimitCardModel.briefWindow(tightest.limit), reset].compactMap(\.self).joined(separator: " · ")
          Text(verbatim: sub)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      } else {
        Text("Plan limits").font(.headline).widgetAccentable()
        Text("None yet").foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// 锁屏矩形双窗模式的单条紧凑进度行：窗口短名 + 高对比细进度条 + 右对齐百分比。
private struct LockWindowBarRow: View {
  let label: String
  let share: Double
  let percentText: String
  let height: CGFloat
  let opacity: Double

  var body: some View {
    HStack(spacing: 5) {
      Text(verbatim: label)
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(width: 18, alignment: .leading)
        .lineLimit(1)
      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(.primary.opacity(0.22))
          if share > 0 {
            Capsule()
              .fill(.primary.opacity(opacity))
              .frame(width: max(3.5, geo.size.width * min(1, max(0, share))))
          }
        }
      }
      .frame(height: height)
      .widgetAccentable()
      Text(verbatim: percentText)
        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(.primary.opacity(opacity))
        .frame(width: 28, alignment: .trailing)
        .lineLimit(1)
    }
  }
}

/// 锁屏圆形额度进度条（方案 A）：270° 开口实心填充进度弧 + 居中单色 Agent 标志 + 底部开口精确数字。
/// 使用自定义 `Circle().trim` 替代系统 `.accessoryCircular` 的单点游标样式，在 Vibrant 锁屏下直观看清消耗比例。
private struct CircularLimit: View {
  let card: LimitCardModel?
  let metric: LimitMetricMode

  private static let arcSpan: CGFloat = 0.75
  private static let strokeWidth: CGFloat = 4.8

  private var share: CGFloat {
    guard let tightest = card?.tightest else { return 0 }
    return CGFloat(min(1, max(0, LimitCardModel.barShare(for: tightest, metric: metric))))
  }

  var body: some View {
    let inset = Self.strokeWidth / 2 + 1
    ZStack {
      // 270° 暗色底轨（从左下 135° 顺时针绕顶至右下 405°，底部留 90° 开口嵌数字）
      Circle()
        .trim(from: 0, to: Self.arcSpan)
        .stroke(.primary.opacity(0.24), style: StrokeStyle(lineWidth: Self.strokeWidth, lineCap: .round))
        .rotationEffect(.degrees(135))
        .padding(inset)

      // 实心高亮进度弧（极小非零值保留最小可见起跑弧段，避免低占比不可见）
      if share > 0 {
        Circle()
          .trim(from: 0, to: Self.arcSpan * max(0.02, share))
          .stroke(.primary, style: StrokeStyle(lineWidth: Self.strokeWidth, lineCap: .round))
          .rotationEffect(.degrees(135))
          .padding(inset)
      }

      if let card {
        AgentMark(card.account.agentId, size: 19, mono: true)
          .offset(y: -1)
      } else {
        Text(verbatim: "—")
          .font(.system(size: 16, weight: .bold))
          .offset(y: -1)
      }
    }
    .overlay(alignment: .bottom) {
      Text(card?.tightestNumber(metric: metric) ?? "—")
        .font(.system(size: 10.5, weight: .bold).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.bottom, 0.5)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .widgetAccentable()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(card?.title ?? String(localized: "Plan limits")))
    .accessibilityValue(Text(card?.tightestPercentText(metric: metric) ?? "—"))
  }
}

/// 锁屏时钟上方单行微件："Codex 93% · resets 11:20"。
private struct InlineLimit: View {
  let card: LimitCardModel?
  let metric: LimitMetricMode

  var body: some View {
    if let card, let tightest = card.tightest {
      if let resets = card.resetsPhrase(tightest.limit) {
        Text(verbatim: "\(card.title) \(card.tightestPercentText(metric: metric)) · \(resets)")
      } else {
        Text(verbatim: "\(card.title) \(card.tightestPercentText(metric: metric))")
      }
    } else {
      Text("No plan limits yet")
    }
  }
}

#Preview(as: .systemMedium) {
  PlanLimitsWidget()
} timeline: {
  UsageEntry(date: .now, snapshot: .sample(now: .now))
  UsageEntry(date: .now, snapshot: UsageSnapshot())
}
