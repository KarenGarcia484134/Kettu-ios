import KettuKit
import SwiftUI

/// Session info, which the tray's pie opens: how full the context is and with what, the agent's
/// own estimates of its skills and MCP servers, Compact now and when it compacts by itself, the
/// prompt cache, the output speed, the account's windows and the session's tokens and requests.
/// A host too old for a part leaves it out.
struct ContextSheet: View {
  let session: SessionModel
  @Environment(\.dismiss) private var dismiss
  @Environment(AppModel.self) private var app
  @State private var breakdown: ContextBreakdown?
  @State private var failure: String?
  @State private var reading = false
  @State private var estimates: ContextEstimates?
  @State private var autoCompact: AutoCompactSettings?
  @State private var overview: ModelRequestsOverview?
  @ScaledMetric(relativeTo: .subheadline) private var rowSize = 14.5

  private var view: SessionView? { session.session }
  private var agent: AgentStatus? { view.flatMap { view in session.host.agents.first { $0.id == view.agentId } } }
  private var account: AgentAccount? { agent?.account }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .top, spacing: 10) {
            if let view { AgentMark(view.agentId, size: 22).padding(.top, 2) }
            VStack(alignment: .leading, spacing: 1) {
              Text("Session info").font(.headline).foregroundStyle(Palette.ink)
              if let heading { Text(verbatim: heading).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            SheetCloseButton()
          }
          .padding(.bottom, 4)
          if let view, let usage = view.usage {
            ContextSection(
              icon: AnyView(ContextPie(share: usage.size > 0 ? Double(usage.used) / Double(usage.size) : 0, size: 15)),
              title: Text("Context"), detail: contextDetail(usage)
            ) {
              context(usage, idle: !view.status.isRunning)
              estimateRows
              compactRow(view)
            }
            SessionMcpSection(session: session, leave: { dismiss() })
            if let expiry = CacheExpiry(session: view, account: account) {
              PromptCacheRows(expiry: expiry, used: usage.used)
            }
            if let speed = view.speed {
              ContextSection(
                icon: AnyView(Image(icon: .speed)), title: Text("Output speed"), detail: Text("Last 12 requests")
              ) {
                OutputSpeedRows(speed: speed)
              }
            }
            accountSection(usage)
            sessionSection(usage)
          }
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 24)
      }
      .scrollBounceBehavior(.basedOnSize)
      .toolbar(.hidden, for: .navigationBar)
      .navigationDestination(for: ContextList.self) { ContextListView(list: $0) }
    }
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
    .presentationBackground(Palette.card)
    .task(id: readKey) { await read() }
    .task { await readExtras() }
  }

  /// The context the breakdown was read for; a new one reads it again once the turn is over.
  private var readKey: String {
    guard let view, let usage = view.usage else { return "" }
    return "\(usage.used)/\(usage.size)/\(view.status.isRunning)"
  }

  private func read() async {
    guard let view, view.usage != nil, !view.status.isRunning else { return }
    reading = true
    defer { reading = false }
    do {
      breakdown = try await session.host.client.context(session.id)
      failure = nil
    } catch {
      breakdown = nil
      failure = error.localizedDescription
    }
  }

  /// "Claude Code · Fable 5.2 High · 42 requests".
  private var heading: String? {
    guard let view else { return nil }
    let model = view.config.first { $0.category == .model }?.valueName
    let effort = view.config.first { $0.category == .thoughtLevel && !$0.isBoolean }?.shownEffortName
    let requests = overview?.requests.map { String(localized: "\($0) requests") }
    let parts: [String?] = [
      session.host.harnessName(view.agentId), [model, effort].compactMap(\.self).joined(separator: " "), requests,
    ]
    return parts.compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
  }

  /// The parts a host too old for them does not answer, which then stay out.
  private func readExtras() async {
    guard let view else { return }
    let client = session.host.client
    estimates = try? await client.contextEstimates(session.id)
    autoCompact = try? await client.autoCompact(view.agentId)
    overview = try? await client.modelRequestsOverview(session.id)
  }

  /// The agent's own estimates of what its skills and MCP servers take, apart from the measure.
  @ViewBuilder private var estimateRows: some View {
    let skills = estimates?.skills?.compactMap(\.tokens).reduce(0, +) ?? 0
    let servers = estimates?.mcpServers?.compactMap(\.tokens).reduce(0, +) ?? 0
    if skills + servers > 0 {
      VStack(alignment: .leading, spacing: 2) {
        if skills > 0 {
          ContextValue(label: Text("Skills, estimated")) { Text(verbatim: "~" + UsageFormat.count(skills)) }
        }
        if servers > 0 {
          ContextValue(label: Text("MCP servers, estimated")) { Text(verbatim: "~" + UsageFormat.count(servers)) }
        }
      }
      .padding(.top, 6)
    }
  }

  /// Compact now, which sends the agent's own /compact, and when it compacts by itself.
  @ViewBuilder private func compactRow(_ view: SessionView) -> some View {
    let canCompact = view.commands.contains { $0.name == "compact" }
    let at = autoCompactLine
    if canCompact || at != nil {
      HStack(spacing: 10) {
        if canCompact {
          Button {
            session.draft = "/compact"
            session.send()
            dismiss()
          } label: {
            Label {
              Text("Compact now")
            } icon: {
              Image(icon: .compact)
            }
          }
          .buttonStyle(.secondary(.small))
          .disabled(view.status.isRunning || !session.host.state.isConnected)
        }
        if let at { Text(verbatim: at).font(.footnote).foregroundStyle(.secondary) }
      }
      .padding(.top, 10)
    }
  }

  /// "Auto-compacts at 160k", in the harness's own unit.
  private var autoCompactLine: String? {
    guard let settings = autoCompact else { return nil }
    let model = view?.config.first { $0.category == .model }.flatMap { $0.stringValue }
    let value = settings.models?.first { $0.model == model }?.value ?? settings.all
    guard let value else { return nil }
    switch settings.unit {
    case "percent": return String(localized: "Auto-compacts at \(value)% full")
    case "tokens": return String(localized: "Auto-compacts at \(UsageFormat.count(value))")
    default: return String(localized: "Auto-compacts with \(UsageFormat.count(value)) left")
    }
  }

  // MARK: Context

  @ViewBuilder private func context(_ usage: SessionUsage, idle: Bool) -> some View {
    let rows = idle ? breakdown.map { Self.ordered($0.sources.filter { $0.tokens > 0 }) } : nil
    let buffer = idle ? breakdown?.buffer ?? 0 : 0
    ContextBar(rows: rows, buffer: buffer, used: usage.used, size: usage.size)
      .padding(.top, 2)
      .padding(.bottom, 11)
    if let rows, !rows.isEmpty {
      VStack(spacing: 0) {
        ForEach(Array(rows.enumerated()), id: \.offset) { _, category in
          if let list = breakdown?.list(for: category) {
            NavigationLink(value: list) {
              ContextRow(
                name: ContextRow.name(category.name), tokens: category.tokens, size: usage.size,
                color: Self.color(category), opens: true)
            }
            .buttonStyle(.plain)
          } else {
            ContextRow(
              name: ContextRow.name(category.name), tokens: category.tokens, size: usage.size,
              color: Self.color(category), opens: false)
          }
        }
        if buffer > 0 {
          ContextRow(
            name: String(localized: "Autocompact buffer"), tokens: buffer, size: usage.size, color: nil, opens: false)
        }
        ContextRow(
          name: String(localized: "Free"), tokens: max(0, usage.size - usage.used - buffer), size: usage.size,
          color: Palette.selected, opens: false, quiet: true)
      }
    } else if !idle {
      Text("What fills the context shows between turns.")
        .font(.footnote)
        .foregroundStyle(.secondary)
    } else if let failure {
      HStack(alignment: .firstTextBaseline) {
        Text("Couldn't break the context down: \(failure)")
          .font(.footnote)
          .foregroundStyle(Palette.ink2)
        Spacer()
        Button("Try again") { Task { await read() } }
          .font(.footnote.weight(.semibold))
      }
    } else if reading {
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("Reading what fills the context…").font(.footnote).foregroundStyle(.secondary)
      }
    }
  }

  /// "64.2k of 200k · 32%", the share in its level's color.
  private func contextDetail(_ usage: SessionUsage) -> Text {
    let share = usage.size > 0 ? Double(usage.used) / Double(usage.size) : 0
    return Text(
      "\(UsageFormat.count(usage.used)) of \(UsageFormat.count(usage.size)) · \(Text(UsageFormat.wholePercent(share * 100)).foregroundStyle(ContextPie.color(share)))"
    )
  }

  /// The account's windows, one ring each with when it resets, which open the host's usage.
  @ViewBuilder private func accountSection(_ usage: SessionUsage) -> some View {
    let now = Date.now.timeIntervalSince1970 * 1000
    let windows = agent.map(session.host.planLimits)?.cardWindows(now: now) ?? []
    if !windows.isEmpty {
      ContextSection(
        icon: AnyView(LimitRing(percent: windows.map(\.percent).max() ?? 0, size: 15)), title: Text("Plan limits"),
        detail: Text(verbatim: account?.label ?? agent?.name ?? "")
      ) {
        Button {
          dismiss()
          app.open(.usage(hostId: session.host.id))
        } label: {
          VStack(spacing: 0) {
            ForEach(Array(windows.enumerated()), id: \.element.limit.window) { index, window in
              if index > 0 { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 30) }
              HStack(spacing: 10) {
                LimitRing(percent: window.percent, level: window.level, size: 20)
                VStack(alignment: .leading, spacing: 1) {
                  Text(
                    verbatim: window.limit.title.model.map { "\(window.limit.title.name) · \($0)" }
                      ?? window.limit.title.name
                  )
                  .foregroundStyle(Palette.ink)
                  if let resetsAt = window.limit.resetsAt, !window.limit.isStale(now: now) {
                    Text("Resets \(UsageFormat.reset(resetsAt))").font(.footnote).foregroundStyle(.secondary)
                  }
                }
                Spacer(minLength: 6)
                Text(verbatim: "\(window.percent)%")
                  .monospacedDigit()
                  .foregroundStyle(window.level == .bad ? Palette.limitBad : Palette.ink)
              }
              .font(.system(size: rowSize))
              .padding(.vertical, 6)
              .contentShape(Rectangle())
            }
          }
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Usage on \(session.host.displayName)"))
      }
    }
  }

  /// This session's tokens, with its cost: billed on a pay-as-you-go account, at API prices otherwise.
  @ViewBuilder private func sessionSection(_ usage: SessionUsage) -> some View {
    if let tokens = usage.tokens {
      // A subscription is not billed by the token, so its estimate would mislead.
      let cost: Text? =
        if let cost = usage.cost, account?.planTier == nil {
          Text(cost.amount.formatted(.currency(code: cost.currency)))
        } else if let costUsd = overview?.costUsd {
          Text("\(costUsd.formatted(.currency(code: "USD"))) at API prices")
        } else {
          nil
        }
      ContextSection(title: Text("This session"), detail: cost) {
        Text(tokenLine(tokens)).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
      }
    }
  }

  /// "1.91M in · 1.79M cached · 41.6k out": the host counts the cache apart from `input`, and
  /// "in" is all of it, as on the desktop.
  private func tokenLine(_ tokens: TokenTotals) -> String {
    let input = tokens.input + (tokens.cacheRead ?? 0) + (tokens.cacheWrite ?? 0)
    var parts = [String(localized: "\(UsageFormat.count(input)) in")]
    if let cached = tokens.cacheRead, cached > 0 {
      parts.append(String(localized: "\(UsageFormat.count(cached)) cached"))
    }
    parts.append(String(localized: "\(UsageFormat.count(tokens.output)) out"))
    return parts.joined(separator: " · ")
  }

  /// "99% · resets Fri".
  private func windowValue(_ window: CardWindow, now: Double) -> String {
    guard let resetsAt = window.limit.resetsAt, !window.limit.isStale(now: now) else { return "\(window.percent)%" }
    return String(localized: "\(window.percent)% · resets \(UsageFormat.reset(resetsAt))")
  }

  /// The report's sources in the desktop's fixed order; others after them as reported.
  private static let order = ["messages", "memory files", "system tools", "mcp tools", "system prompt", "skills"]

  static func ordered(_ rows: [ContextBreakdown.Category]) -> [ContextBreakdown.Category] {
    rows.enumerated().sorted { a, b in
      let ra = order.firstIndex(of: a.element.name.lowercased()) ?? order.count
      let rb = order.firstIndex(of: b.element.name.lowercased()) ?? order.count
      return ra != rb ? ra < rb : a.offset < b.offset
    }
    .map(\.element)
  }

  /// Each source's fixed color from the desktop's context colors.
  static func color(_ category: ContextBreakdown.Category) -> Color {
    let index = order.firstIndex(of: category.name.lowercased()) ?? 5
    return Palette.contextSources[min(index, Palette.contextSources.count - 2)]
  }
}

/// A section of the sheet: a gray title, then its rows.
/// A part of the sheet under a hairline that runs across it: its icon, title and a detail or an
/// action at the end, then its rows.
struct ContextSection<Content: View>: View {
  var icon: AnyView?
  let title: Text
  var detail: Text?
  /// A link at the end of the title's line, in place of a detail.
  var trail: AnyView?
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.horizontal, -20)
      HStack(alignment: .firstTextBaseline, spacing: 7) {
        if let icon {
          icon.font(.system(size: 15)).foregroundStyle(Palette.ink2).frame(width: 16)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        }
        title.font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        if let detail { detail.font(.footnote).foregroundStyle(.secondary).lineLimit(1).monospacedDigit() }
        if let trail { trail }
      }
      .padding(.top, 14)
      .padding(.bottom, 8)
      content
    }
    .padding(.bottom, 12)
  }
}

/// A label and its value on one line.
private struct ContextValue<Value: View>: View {
  let label: Text
  @ViewBuilder var value: Value
  @ScaledMetric(relativeTo: .subheadline) private var size = 14.5

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      label.foregroundStyle(.secondary)
      Spacer(minLength: 8)
      value.fontWeight(.medium).foregroundStyle(Palette.ink).multilineTextAlignment(.trailing).monospacedDigit()
    }
    .font(.system(size: size))
    .padding(.vertical, 3)
    .accessibilityElement(children: .combine)
  }
}

/// A source of the context: its swatch, its name, its tokens and its share of the window; nil
/// color draws the buffer's stripes.
private struct ContextRow: View {
  let name: String
  let tokens: Int
  let size: Int
  let color: Color?
  let opens: Bool
  var quiet = false
  @ScaledMetric(relativeTo: .subheadline) private var font = 14.5

  var body: some View {
    HStack(spacing: 8) {
      Group {
        if let color {
          RoundedRectangle(cornerRadius: 2.5).fill(color)
        } else {
          Stripes(color: Palette.contextSources[6], width: 2).clipShape(RoundedRectangle(cornerRadius: 2.5))
        }
      }
      .frame(width: 9, height: 9)
      Text(name).foregroundStyle(quiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(Palette.ink)).lineLimit(1)
      if opens {
        Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(.tertiary)
      }
      Spacer(minLength: 2)
      Text(UsageFormat.count(tokens))
        .monospacedDigit()
        .foregroundStyle(quiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(Palette.ink))
      Text(UsageFormat.wholePercent(size > 0 ? Double(tokens) / Double(size) * 100 : 0))
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .frame(minWidth: 34, alignment: .trailing)
    }
    .font(.system(size: font))
    .frame(minHeight: 26)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  /// The names Claude Code's report gives, in the app's words; others as reported.
  static func name(_ reported: String) -> String {
    switch reported.lowercased() {
    case "system prompt": String(localized: "System prompt")
    case "system tools": String(localized: "System tools")
    case "mcp tools": String(localized: "MCP tools")
    case "custom agents": String(localized: "Custom agents")
    case "memory files": String(localized: "Memory files")
    case "skills": String(localized: "Skills")
    case "messages": String(localized: "Messages")
    default: reported
    }
  }
}

/// Diagonal stripes, as the autocompact buffer is drawn.
private struct Stripes: View {
  let color: Color
  let width: CGFloat

  var body: some View {
    Canvas { context, size in
      var path = Path()
      var x = -size.height
      while x < size.width {
        path.move(to: CGPoint(x: x, y: size.height))
        path.addLine(to: CGPoint(x: x + size.height, y: 0))
        x += width * 2
      }
      context.stroke(path, with: .color(color), lineWidth: width * 0.75)
    }
  }
}

/// The context stacked by source, then the autocompact buffer in stripes, with free space as the
/// track.
struct ContextBar: View {
  let rows: [ContextBreakdown.Category]?
  let buffer: Int
  let used: Int
  let size: Int

  var body: some View {
    GeometryReader { proxy in
      HStack(spacing: 1.5) {
        if let rows {
          ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            Rectangle().fill(ContextSheet.color(row)).frame(width: width(row.tokens, proxy.size.width))
          }
          if buffer > 0 {
            Stripes(color: Palette.contextSources[6], width: 3).frame(width: width(buffer, proxy.size.width))
          }
        } else {
          Rectangle().fill(ContextPie.color(size > 0 ? Double(used) / Double(size) : 0))
            .frame(width: width(used, proxy.size.width))
        }
        Spacer(minLength: 0)
      }
    }
    .frame(height: 9)
    .background(Palette.selected)
    .clipShape(Capsule())
    .accessibilityElement()
    .accessibilityLabel(Text("Context used"))
    .accessibilityValue(Text(UsageFormat.percent(size > 0 ? Double(used) / Double(size) : 0)))
  }

  private func width(_ tokens: Int, _ total: CGFloat) -> CGFloat {
    guard size > 0 else { return 0 }
    return max(1, total * CGFloat(tokens) / CGFloat(size))
  }
}

/// One of the report's lists, such as its MCP tools, with each item's tokens as reported.
private struct ContextListView: View {
  let list: ContextList

  /// A skill's detail is Claude Code's own source key, such as `syncedSkills`; a plugin's skill
  /// already names its plugin.
  private var showsDetail: Bool { list.name.caseInsensitiveCompare("skills") != .orderedSame }

  var body: some View {
    List {
      ForEach(Array(list.items.enumerated()), id: \.offset) { _, item in
        HStack(alignment: .firstTextBaseline) {
          VStack(alignment: .leading, spacing: 2) {
            Text(item.name).font(Typography.mono(14)).lineLimit(2)
            if showsDetail, let detail = item.detail {
              Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
          }
          Spacer()
          Text(item.tokens).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
      }
    }
    .formPage(Text(ContextRow.name(list.name)))
  }
}

/// The prompt cache's time left, counted down live over a bar of its lifetime, and what its expiry
/// costs.
private struct PromptCacheRows: View {
  let expiry: CacheExpiry
  let used: Int

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let now = context.date.timeIntervalSince1970 * 1000
      let ending = expiry.phase(now: now) == .ending
      let expired = expiry.phase(now: now) == .expired
      ContextSection(
        icon: AnyView(Image(icon: .timer)), title: Text("Prompt cache"),
        detail: expiry.expiresAt == nil
          ? Text(timeLeft(now)) : Text("\(timeLeft(now)) · \(UsageFormat.count(used)) tokens cached")
      ) {
        VStack(alignment: .leading, spacing: 8) {
          bar(now, color: ending ? Palette.limitWarn : Palette.control)
          Group {
            if expired {
              Text("The next message reads all \(UsageFormat.count(used)) again at full price.")
            } else {
              Text("Reply before it runs out and the cached part costs about a tenth as much.")
            }
          }
          .font(.footnote)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        }
      }
      .accessibilityElement(children: .combine)
    }
  }

  private func bar(_ now: Double, color: Color) -> some View {
    var fraction = 0.0
    if let expiresAt = expiry.expiresAt, let ttl = expiry.ttl, ttl > 0 {
      fraction = min(1, max(0, (expiresAt - now) / ttl))
    }
    return Capsule().fill(Palette.selected)
      .frame(height: 6)
      .overlay(alignment: .leading) {
        GeometryReader { proxy in Capsule().fill(color).frame(width: proxy.size.width * fraction) }
      }
      .accessibilityHidden(true)
  }

  private func timeLeft(_ now: Double) -> String {
    guard let expiresAt = expiry.expiresAt, let phase = expiry.phase(now: now) else {
      return String(localized: "Not reported")
    }
    if phase == .expired {
      return expiry.estimate ? String(localized: "Probably expired") : String(localized: "Expired")
    }
    let left = Self.left(expiresAt - now)
    return expiry.estimate ? String(localized: "about \(left) left") : String(localized: "\(left) left")
  }

  /// "42 min" in whole minutes, then "4:12" in the last five.
  static func left(_ ms: Double) -> String {
    if ms > 5 * 60_000 {
      return Duration.seconds((ms / 60_000).rounded(.down) * 60).formatted(
        .units(allowed: [.hours, .minutes], width: .abbreviated))
    }
    let seconds = Int((ms / 1000).rounded(.up))
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
  }
}

/// The output speed: the latest request's in tokens a second over a bar for each of the last 12,
/// then first token, this turn and this session. A reading timed from when the request was sent,
/// waiting included, is marked approximate.
private struct OutputSpeedRows: View {
  let speed: OutputSpeed

  var body: some View {
    let last = speed.last.ms > 0 ? Double(speed.last.tokens) * 1000 / speed.last.ms : 0
    let top = max(1, speed.recent.map(\.rate).max() ?? 1)
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .bottom) {
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: (speed.last.approx ? "~" : "") + String(Int(last.rounded())))
              .font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink)
            Text(verbatim: "tok/s").font(.footnote).foregroundStyle(.secondary)
          }
          Text("\(UsageFormat.count(speed.last.tokens)) tokens in \(Self.seconds(speed.last.ms))")
            .font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 10)
        HStack(alignment: .bottom, spacing: 3) {
          ForEach(Array(speed.recent.enumerated()), id: \.offset) { index, reading in
            RoundedRectangle(cornerRadius: 1.5)
              .fill(index == speed.recent.count - 1 ? Palette.ink : Palette.lineStrong)
              .frame(width: 8, height: max(3, 26 * reading.rate / top))
          }
        }
        .frame(height: 26, alignment: .bottom)
        .accessibilityHidden(true)
      }
      HStack(alignment: .top) {
        if let first = speed.last.firstTokenMs {
          stat(Text(verbatim: Self.seconds(first)), Text("First token"))
          Spacer()
        }
        stat(rate(speed.turn), Text("This turn"))
        Spacer()
        stat(rate(speed.session), Text("This session"))
      }
    }
    .accessibilityElement(children: .combine)
  }

  private func rate(_ totals: OutputSpeed.Totals) -> Text {
    Text(verbatim: (totals.approx > 0 ? "~" : "") + "\(Int(totals.rate.rounded())) tok/s")
  }

  private func stat(_ value: Text, _ label: Text) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      value.font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).monospacedDigit()
      label.font(.caption).foregroundStyle(.secondary)
    }
  }

  static func seconds(_ ms: Double) -> String {
    (ms / 1000).formatted(.number.precision(.fractionLength(1))) + " s"
  }
}
