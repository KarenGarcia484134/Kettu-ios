import AppIntents
import KettuKit
import SwiftUI
import WidgetKit

@main
struct KettuWidgets: WidgetBundle {
  var body: some Widget {
    PlanLimitsWidget()
    SessionsWidget()
    OverviewWidget()
    WaitingRequestsActivity()
  }
}

/// 套餐额度展示口径：已用比例（默认）或剩余比例。
nonisolated enum LimitMetricMode: String, AppEnum, Sendable {
  case used
  case remaining

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Display"
  static let caseDisplayRepresentations: [LimitMetricMode: DisplayRepresentation] = [
    .used: "Used",
    .remaining: "Remaining",
  ]
}

/// 套餐额度 Medium 尺寸布局策略：自动（≥3 账号切紧凑横条）、双环卡片或紧凑进度条。
nonisolated enum LimitMediumStyle: String, AppEnum, Sendable {
  case auto
  case rings
  case bars

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Medium layout"
  static let caseDisplayRepresentations: [LimitMediumStyle: DisplayRepresentation] = [
    .auto: "Automatic",
    .rings: "Concentric rings (2 accounts)",
    .bars: "Compact bars (3 accounts)",
  ]
}

/// 供会话与总控小组件按单台电脑筛选的主机实体；未选时显示全部电脑。
struct SessionHostFilter: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Computer"
  static let defaultQuery = SessionHostQuery()

  let id: String
  let name: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct SessionHostQuery: EntityQuery {
  func entities(for identifiers: [SessionHostFilter.ID]) async throws -> [SessionHostFilter] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func suggestedEntities() async throws -> [SessionHostFilter] {
    let snapshot = AppGroup.container.flatMap { AppGroupFile.sessions(in: $0).read() } ?? SessionsSnapshot()
    return snapshot.availableHosts.map { SessionHostFilter(id: $0.id, name: $0.name) }
  }
}

/// Each agent account's tightest plan limit and when it resets, on the Home Screen and the Lock
/// Screen, or the account the user picks for it. The numbers are what the app last read; the
/// widget never reaches a host.
struct PlanLimitsWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: "plan-limits", intent: PlanLimitsIntent.self, provider: UsageProvider()) { entry in
      PlanLimitsView(entry: entry)
    }
    .configurationDisplayName("Plan limits")
    .description("How much of each agent's plan limit is used, and when it resets.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline,
    ])
  }
}

/// Which account the widget shows; the tightest while none is picked.
struct PlanLimitsIntent: WidgetConfigurationIntent {
  static let title: LocalizedStringResource = "Plan limits"
  static let description = IntentDescription("Pick the account, display mode, and layout style.")

  @Parameter(title: "Account") var account: LimitAccount?
  @Parameter(title: "Display", default: .used) var metric: LimitMetricMode
  @Parameter(title: "Medium layout", default: .auto) var mediumStyle: LimitMediumStyle

  init() {}
}

/// An account as the widget's settings list it, from the app's snapshot.
struct LimitAccount: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Account"
  static let defaultQuery = LimitAccountQuery()

  let id: String
  let name: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

  init(_ account: UsageSnapshot.Account, hostName: String?) {
    id = account.key
    let label = account.plan ?? account.account ?? account.agentName
    name = [label, hostName].compactMap(\.self).joined(separator: " · ")
  }
}

struct LimitAccountQuery: EntityQuery {
  func entities(for identifiers: [LimitAccount.ID]) async throws -> [LimitAccount] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func suggestedEntities() async throws -> [LimitAccount] {
    let snapshot = AppGroup.container.flatMap { AppGroupFile.usage(in: $0).read() } ?? UsageSnapshot()
    return snapshot.accounts.map { LimitAccount($0, hostName: snapshot.hostNames?[$0.hostId]) }
  }
}

nonisolated struct UsageEntry: TimelineEntry {
  let date: Date
  let snapshot: UsageSnapshot
  /// The picked account's key, nil for the tightest.
  var account: String?
  /// 展示已用百分比或剩余百分比。
  var metric: LimitMetricMode = .used
  /// Medium 布局策略（自动 / 双环 / 三账号横条）。
  var mediumStyle: LimitMediumStyle = .auto
}

/// The app's snapshot, again at each time a limit shown resets, so a reset limit stops showing
/// the old number. The app asks for a new timeline whenever it writes one.
nonisolated struct UsageProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> UsageEntry {
    UsageEntry(date: .now, snapshot: .sample(now: .now))
  }

  func snapshot(for configuration: PlanLimitsIntent, in context: Context) async -> UsageEntry {
    let snapshot = context.isPreview ? .sample(now: .now) : read()
    return UsageEntry(
      date: .now, snapshot: snapshot, account: configuration.account?.id,
      metric: configuration.metric, mediumStyle: configuration.mediumStyle)
  }

  func timeline(for configuration: PlanLimitsIntent, in context: Context) async -> Timeline<UsageEntry> {
    let now = Date.now
    let snapshot = read()
    let account = configuration.account?.id
    let metric = configuration.metric
    let mediumStyle = configuration.mediumStyle
    let resets = snapshot.leading(account).prefix(PlanLimitsView.mostShown)
      .flatMap(\.allLimits)
      .compactMap(\.resetsAt)
      .map { Date(timeIntervalSince1970: $0 / 1000) }
      .filter { $0 > now }
    let entries = ([now] + Set(resets).sorted()).map {
      UsageEntry(date: $0, snapshot: snapshot, account: account, metric: metric, mediumStyle: mediumStyle)
    }
    return Timeline(entries: entries, policy: .never)
  }

  private func read() -> UsageSnapshot {
    AppGroup.container.flatMap { AppGroupFile.usage(in: $0).read() } ?? UsageSnapshot()
  }
}
