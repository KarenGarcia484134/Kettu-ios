import KettuKit
import SwiftUI

/// Computers: those online and those not, each with its system and version, how it is reached and
/// what runs there, then adding one and how many devices the account uses.
struct HostsView: View {
  @Environment(AppModel.self) private var app
  @State private var showFleetUpdates = false

  /// Reached or on its way; one that cannot be reached is listed with the offline ones.
  private var online: [HostModel] { app.hosts.filter { $0.signal != .offline && $0.signal != .failed } }
  private var others: [HostModel] { app.hosts.filter { $0.signal == .offline || $0.signal == .failed } }

  var body: some View {
    let fleetSummary = app.fleetUpdates.summary(for: app.hosts)
    Form {
      if !app.hosts.isEmpty && (fleetSummary.overallPhase != .idle || !fleetSummary.primaryHosts.isEmpty) {
        Section {
          FleetUpdateBanner(
            summary: fleetSummary,
            onOpen: { showFleetUpdates = true },
            onUpdateAll: {
              showFleetUpdates = true
              Task { await app.fleetUpdates.startUpdateAll(hosts: app.hosts) }
            }
          )
        }
      }
      if !online.isEmpty {
        Section {
          ForEach(online) { row($0) }
        } header: {
          CountedHeader(title: Text("Online"), count: online.count)
        }
      }
      if !others.isEmpty {
        Section {
          ForEach(others) { row($0) }
        } header: {
          CountedHeader(title: Text("Offline"), count: others.count)
        }
      }
      let folded = app.otherAccountHosts
      if !folded.isEmpty {
        Section {
          NavigationLink(value: AppRoute.otherAccountHosts) {
            Label {
              Text("^[\(folded.count) computer](inflect: true) of another account")
            } icon: {
              Image(icon: .users)
            }
          }
          .labelStyle(TintedLabelStyle())
        } footer: {
          FormFootnoteMark {
            Text(
              "They belong to another Kettu account than the one signed in here. Sign in with that account to bring them back."
            )
          }
        }
      }
      Section {
        NavigationLink(value: AppRoute.addComputer) {
          Label("Add a computer…", image: .plus).fontWeight(.medium)
        }
        .labelStyle(TintedLabelStyle())
      } footer: {
        FormFootnoteMark {
          if let account = app.account.account, let limits = PlanLimits(account: account) {
            Text("\(Text(limits.devicesLine)) used on your Kettu account")
          } else if app.hosts.isEmpty {
            Text("Kettu must be running on the computer, as the app or as the daemon.")
          }
        }
      }
    }
    .formPage(Text("Computers"), density: .compact)
    .toolbar {
      if !online.isEmpty {
        ToolbarItem(placement: .topBarTrailing) {
          if app.fleetUpdates.checkingAll {
            DotMatrix(phase: .think, size: 15, tint: Palette.ink3)
          } else {
            Button {
              Task { await app.fleetUpdates.checkAll(hosts: app.hosts) }
            } label: {
              Image(icon: .refresh)
            }
            .accessibilityLabel("Check all updates")
          }
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        NavigationLink(value: AppRoute.addComputer) {
          Image(icon: .plus)
        }
        .accessibilityLabel("Add a computer")
      }
    }
    .sheet(isPresented: $showFleetUpdates) {
      FleetUpdateSheet()
    }
    .task {
      app.fleetUpdates.bind(hosts: app.hosts)
    }
  }

  private func row(_ host: HostModel) -> some View {
    NavigationLink(value: AppRoute.host(host.id)) {
      ComputerRow(host: host)
    }
    .navigationLinkIndicatorVisibility(.hidden)
    .followsLoad(host)
  }
}

/// One computer in the list: its system's tile, its name with an update waiting, its system and
/// Kettu, how it is reached, what runs there, and its CPU and memory.
private struct ComputerRow: View {
  let host: HostModel

  var body: some View {
    let signal = host.signal
    let away = signal == .offline
    HStack(alignment: .top, spacing: 12) {
      MarkTile(size: .regular) { HostIcon(host.info, size: 20) }
        .opacity(away ? 0.45 : 1)
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          Text(verbatim: host.displayName)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            .font(Typography.scaled(16.5, .medium, relativeTo: .callout))
            .foregroundStyle(away ? Palette.faint : Palette.ink)
            .lineLimit(1)
          Spacer(minLength: 0)
          if let badge = host.updateBadge { Pill(badge.title, tone: badge.tone) }
        }
        if let about = host.systemLine {
          Text(verbatim: about).font(Typography.facts).foregroundStyle(away ? Palette.faint : Palette.ink3)
            .lineLimit(1)
        }
        TimelineView(.periodic(from: .now, by: 1)) { context in
          HStack(spacing: 7) {
            ConnectionMark(signal: signal, size: 8)
            Text(verbatim: host.listConnection(at: context.date)).lineLimit(1)
          }
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(away ? Palette.ink3 : Palette.ink2)
        }
        .padding(.top, 7)
        runs
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(away ? Palette.ink3 : Palette.ink2)
          .lineLimit(1)
          .padding(.top, 3)
        if let live = host.load.shownLive {
          LoadLine(load: live.load).padding(.top, 8)
        }
        if signal == .failed {
          Button("Retry") { host.retry() }.buttonStyle(.secondary(.small)).padding(.top, 8)
        }
      }
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }

  /// "2 running · 1 needs you · 6 projects", or what this device saved of an offline one.
  private var runs: Text {
    guard host.state.isConnected else {
      return Text("^[\(host.visibleSessions.count) session](inflect: true) saved on this \(UIDevice.current.model)")
    }
    let counts = host.homeCounts
    var parts: [Text] = []
    if counts.running > 0 { parts.append(Text("\(Self.figure(counts.running)) running")) }
    if counts.needs > 0 {
      parts.append(Text("\(counts.needs) needs you").fontWeight(.medium).foregroundStyle(Palette.att))
    }
    let projects = Self.figure(host.projects.count)
    parts.append(host.projects.count == 1 ? Text("\(projects) project") : Text("\(projects) projects"))
    return parts.dropFirst().reduce(parts[0]) { Text("\($0) · \($1)") }
  }

  private static func figure(_ count: Int) -> Text {
    Text(count, format: .number).fontWeight(.medium).foregroundStyle(Palette.ink)
  }
}

extension HostModel {
  /// Still trying to reach the host, which is not drawn as offline yet.
  var isConnecting: Bool {
    switch state {
    case .connecting, .reconnecting: true
    default: false
    }
  }

  /// "Online" in green, "Offline", or what the connection is doing.
  var stateText: Text {
    if state.isConnected { return Text("Online").foregroundStyle(Palette.online) }
    if isConnecting || closing != nil { return Text(verbatim: statusLabel) }
    return Text("Offline")
  }

  /// How this device reaches the host now, for a row's end.
  var route: (icon: ImageResource, name: Text)? {
    let main = CloudServices.current.relay
    switch reach {
    case .direct: return (.swap, Text("LAN"))
    case .relay(let origin, let region) where RelayUse.isOwnReach(origin: origin, region: region, main: main):
      return (.relay, Text(verbatim: OwnRelay.name(origin)))
    case .relay(_, let region?): return (.relay, Text("Relay · \(region)"))
    case .relay(_, nil): return (.relay, Text("Relay"))
    default: return nil
    }
  }

  /// "macOS 27 · Kettu 0.1.15".
  var systemLine: String? {
    let version = adminIfCreated?.details?.version ?? info.version
    let parts = [info.system, version.map { "Kettu \($0)" }].compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  /// The list's connection line: "LAN · 192.168.1.20", "Kettu relay · hk", "Offline ·
  /// yesterday, 18:20", or what the connection is doing.
  func listConnection(at now: Date) -> String {
    if !state.isConnected && isRestartingForUpdate {
      return String(localized: "Restarting to install update…")
    }
    switch signal {
    case .online:
      if case .direct(let address)? = reach { return String(localized: "LAN · \(address.host)") }
      return homeConnection
    case .offline:
      let since: Date? = if case .hostOffline(let date?) = state { date } else { cachedAt }
      guard let since else { return String(localized: "Offline") }
      return String(localized: "Offline · \(Self.seen(since))")
    default:
      return [signal.name, signalDetail(at: now)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
  }

  /// Kettu's own update waits on the computer, as its owner's Updates page shows it.
  var updateReady: Bool {
    guard let updates = adminIfCreated?.updates else { return false }
    switch updates.state {
    case .ready(let version, _): return updates.dismissed != version
    default: return false
    }
  }

  /// 电脑列表与管理入口展示的 Kettu 更新实时徽标，涵盖系统确认、等待确认、等待空闲、下载中及重启中。
  var updateBadge: (title: LocalizedStringKey, tone: Tone)? {
    guard let admin = adminIfCreated else { return nil }
    if admin.isRestartingForUpdate {
      return ("Restarting…", .blue)
    }
    guard let updates = admin.updates else { return nil }
    switch updates.effectivePhase {
    case .awaitingHostConfirmation:
      return ("Confirm on computer", .fox)
    case .awaitingConfirmation:
      return ("Confirm update", .fox)
    case .waitingForIdle:
      return ("Waiting to restart", .blue)
    case .downloading:
      return ("Downloading", .blue)
    case .accepted, .moving:
      return ("Updating…", .blue)
    case .ready:
      return updateReady ? ("Update ready", .blue) : nil
    default:
      return updateReady ? ("Update ready", .blue) : nil
    }
  }

  /// "6:12 PM" today, "yesterday, 6:12 PM", else the date.
  static func seen(_ date: Date) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDateInToday(date) { return time }
    if Calendar.current.isDateInYesterday(date) { return String(localized: "yesterday, \(time)") }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

/// Add a computer: every computer of the account with its state and next step, Connect all for
/// those that can connect at once, then scanning a code or pasting a link. The account adds no
/// device: the computer, or another device of its owner, confirms.
struct AddComputerPage: View {
  @Environment(AppModel.self) private var app
  /// The account's computers; nil until read.
  @State private var computers: [AccountComputer]?
  /// What the relay said, for why none shows.
  @State private var relay: AccountHosts?
  @State private var failed = false
  @State private var pairing: AccountHost?
  @State private var group: GroupPairingModel?
  @State private var notAdded: AccountPairingAlert?
  @State private var copied = false

  private var connectable: [AccountHost] { computers?.compactMap(\.host) ?? [] }

  var body: some View {
    Form {
      if app.account.isSignedIn {
        Section {
          if let computers {
            ForEach(computers) { computer in
              AccountComputerRow(
                computer: computer, waiting: waits(computer),
                connect: { pairing = computer.host },
                answer: { if case .added(let id) = computer.state { app.pairingRequests.bringForward(id) } })
            }
            if computers.isEmpty {
              empty.foregroundStyle(Palette.ink3)
            }
            if connectable.count >= 2 {
              Button {
                group = GroupPairingModel(hosts: connectable, app: app)
              } label: {
                Label("Connect all \(connectable.count) with one code", image: .link)
              }
              .labelStyle(TintedLabelStyle())
              .fontWeight(.medium)
            }
          } else if failed {
            HStack {
              Text("Couldn't load your computers.").foregroundStyle(Palette.ink3)
              Spacer()
              Button("Try again") { Task { await readComputers() } }.buttonStyle(.secondary(.small))
            }
          } else {
            FormLoadingRow()
          }
        } header: {
          HStack {
            CountedHeader(title: Text("On your account"), count: computers?.count ?? 0)
            Spacer()
            Button {
              Task { await readComputers() }
            } label: {
              Image(icon: .refresh).font(Typography.icon(17))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.ink3)
            .accessibilityLabel("Refresh")
          }
        } footer: {
          FormFootnoteMark {
            Text(
              "Connecting shows a code on both. Check that it matches, then add this \(UIDevice.current.model) on that computer or on another of your devices."
            )
          }
        }
      }

      Section {
        Button {
          app.pairing = PairingStart()
        } label: {
          ChevronRow { Label("Scan a pairing code", image: .scan) }
        }
        .foregroundStyle(Palette.ink)
        Button {
          // iOS may refuse this read without asking: then the scanner opens, with its own Paste.
          app.pairing = PairingStart(link: UIPasteboard.general.string)
        } label: {
          ChevronRow { Label("Paste a pairing link", image: .link) }
        }
        .foregroundStyle(Palette.ink)
        NavigationLink {
          OverSSHPage()
        } label: {
          Label("Over SSH", image: .terminal)
        }
      } header: {
        Text("Another computer")
      } footer: {
        FormFootnoteMark {
          Text("That computer shows the code and the link in Settings › Remote access › Add device…")
        }
      }

      Section {
        HStack(spacing: 12) {
          Image(icon: .globe).font(Typography.icon(19)).foregroundStyle(Palette.iconInk)
          Text(verbatim: Self.download).font(Typography.mono(16, relativeTo: .callout)).lineLimit(1)
          Spacer(minLength: 4)
          Button {
            UIPasteboard.general.string = "https://\(Self.download)"
            copied = true
          } label: {
            Label(copied ? "Copied" : "Copy", image: copied ? .check : .copy)
          }
          .buttonStyle(.secondary(.small))
        }
      } header: {
        Text("Install Kettu on another computer")
      } footer: {
        FormFootnoteMark {
          Text("Open it on that computer. Kettu has to be running there, as the app or as the daemon.")
        }
      }
    }
    .formPage(Text("Add a computer"), density: .compact)
    .refreshable { await readComputers() }
    .task(id: app.account.isSignedIn) {
      await readComputers()
      #if DEBUG
        if PairingGallery.isOn && PairingGallery.page == "connect" && group == nil { group = PairingGallery.group(app) }
      #endif
    }
    .onChange(of: app.hosts.count) { Task { await readComputers() } }
    .sheet(item: $pairing) { host in
      AccountPairSheet(host: host) { failure in
        if let failure { notAdded = AccountPairingAlert(name: host.name, failure: failure) }
      }
      .presentationDetents([.height(420)])
      .presentationDragIndicator(.visible)
      .presentationBackground(Palette.card)
    }
    .sheet(item: $group, onDismiss: { Task { await readComputers() } }) { model in
      GroupPairSheet(model: model)
    }
    .accountPairingAlert($notAdded) { alert in
      Task {
        await readComputers()
        pairing = connectable.first { $0.name == alert.name }
      }
    }
  }

  private static let download = "kettu.sh/download"

  private func waits(_ computer: AccountComputer) -> Bool {
    if case .added(let id) = computer.state { app.pairingRequests.waits(on: id) } else { false }
  }

  @ViewBuilder private var empty: some View {
    if !app.account.relayOn {
      Text("Your other computers show up here while the Kettu relay is on for this \(UIDevice.current.model).")
    } else if relay == .unavailable {
      Text("Your other computers show up here once the relay answers.")
    } else {
      Text("No other computers yet.")
    }
  }

  private func readComputers() async {
    guard app.account.isSignedIn else {
      computers = nil
      relay = nil
      return
    }
    failed = false
    guard let read = await app.accountComputers() else {
      if computers == nil { failed = true }
      return
    }
    computers = read.rows
    relay = read.relay
  }
}

/// Adding a computer over SSH needs a computer's own ssh and keys, so this iPhone points there and
/// connects once the new computer signs in to the account.
struct OverSSHPage: View {
  var body: some View {
    Form {
      Section {
        VStack(alignment: .leading, spacing: 0) {
          MarkTile(size: .large, white: true) { Image(icon: .terminal).font(Typography.icon(26)) }
          Text("Add it from a computer")
            .font(Typography.scaled(22, .semibold, relativeTo: .title2))
            .foregroundStyle(Palette.ink)
            .padding(.top, 18)
          Text(
            "Kettu adds a computer over SSH with the ssh and keys of a computer you use. This \(UIDevice.current.model) has neither, and never asks for them."
          )
          .font(Typography.scaled(15.5, relativeTo: .callout))
          .foregroundStyle(Palette.ink2)
          .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
        .formBareRow()
      }

      Section {
        step(
          1,
          Text(
            "In Kettu on a computer, open \(Text("Settings › Hosts › Add host › SSH").fontWeight(.medium)) and add it there."
          ))
        step(2, Text("Sign that computer in to the same Kettu account."))
        step(
          3,
          Text(
            "It shows up here under \(Text("On your account").fontWeight(.medium)). Tap \(Text("Connect").fontWeight(.medium))."
          ))
      } footer: {
        FormFootnoteMark {
          Text("Kettu uses your ssh setup and never reads or stores your keys.")
        }
      }
    }
    .formPage(Text("Over SSH")).contentMargins(.top, 4, for: .scrollContent)
  }

  private func step(_ number: Int, _ text: Text) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(number, format: .number).font(Typography.scaled(12.5, .semibold, relativeTo: .caption)).monospacedDigit()
        .foregroundStyle(Palette.ink2)
        .frame(width: 22, height: 22)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      text.font(Typography.scaled(15.5, relativeTo: .callout))
    }
    .padding(.vertical, 3)
  }
}
