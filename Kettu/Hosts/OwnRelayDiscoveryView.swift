import KettuKit
import SwiftUI

/// 自建中继免账号发现与管理页：支持粘贴/输入自建中继链接（自动拆分地址、密钥与 SPKI 指纹）、
/// 将访问密钥安全存入本机 Keychain、列出在线电脑并支持单台或多台同码配对。
struct OwnRelayDiscoveryView: View {
  @Environment(AppModel.self) private var app
  @State private var editing = false
  @State private var result: OwnRelayHosts?
  @State private var loading = false
  @State private var pairing: AccountHost?
  @State private var group: GroupPairingModel?
  @State private var notAdded: AccountPairingAlert?
  @State private var confirmingClear = false

  /// 将发现结果结合本机已配对列表映射为 `AccountComputer`，可连接项优先排在前面。
  private var computers: [AccountComputer] {
    guard case .listed(let hosts) = result else { return [] }
    let activeKnown = app.knownHosts.hosts.filter { !$0.wasRemoved }
    let rows = hosts.map { host -> AccountComputer in
      if let known = activeKnown.first(where: { $0.publicKey == host.publicKey }) {
        return AccountComputer(
          id: host.relayId, name: host.name, platform: host.platform, client: nil, state: .added(hostId: known.id))
      }
      return AccountComputer(
        id: host.relayId, name: host.name, platform: host.platform, client: nil, state: .connect(host))
    }
    return rows.enumerated().sorted { lhs, rhs in
      let lConnect = lhs.element.host != nil
      let rConnect = rhs.element.host != nil
      if lConnect != rConnect { return lConnect }
      return lhs.offset < rhs.offset
    }.map(\.element)
  }

  /// 当前仍未配对、可立即发起连接的在线电脑。
  private var connectable: [AccountHost] {
    computers.compactMap(\.host)
  }

  private var refreshKey: String {
    "\(app.ownRelayDiscoveryRevision):\(app.hosts.count)"
  }

  var body: some View {
    let summary = app.ownRelayDiscovery
    Form {
      if let summary, !editing {
        OwnRelaySavedSummarySection(
          summary: summary,
          onChange: { editing = true },
          onRemove: { confirmingClear = true }
        )
        OwnRelayDiscoveryHostListSection(
          summary: summary,
          result: result,
          computers: computers,
          connectable: connectable,
          loading: loading,
          waits: waits,
          onRefresh: { Task { await loadHosts() } },
          onUpdateKey: { editing = true },
          onConnect: { pairing = $0 },
          onConnectAll: { group = GroupPairingModel(hosts: $0, app: app) },
          onAnswer: { app.pairingRequests.bringForward($0) }
        )
      } else {
        OwnRelayDiscoveryConfigForm(
          existing: summary,
          onSaved: {
            editing = false
            Task { await loadHosts() }
          },
          onCancel: summary == nil ? nil : { editing = false }
        )
      }
    }
    .formPage(Text("Find on your own relay"), density: .compact)
    .refreshable {
      if app.ownRelayDiscovery != nil && !editing {
        await loadHosts()
      }
    }
    .task(id: refreshKey) {
      if app.ownRelayDiscovery != nil && !editing {
        await loadHosts()
      }
    }
    .sheet(item: $pairing, onDismiss: { Task { await loadHosts() } }) { host in
      AccountPairSheet(host: host) { failure in
        if let failure {
          notAdded = AccountPairingAlert(name: host.name, failure: failure, ownRelayOrigin: host.ownRelayOrigin)
        }
      }
      .presentationDetents([.height(420), .large])
      .presentationDragIndicator(.visible)
      .presentationBackground(Palette.card)
    }
    .sheet(item: $group, onDismiss: { Task { await loadHosts() } }) { model in
      GroupPairSheet(model: model)
    }
    .accountPairingAlert($notAdded) { alert in
      Task {
        await loadHosts()
        pairing = connectable.first { $0.name == alert.name }
      }
    }
    .confirmationDialog(
      Text("Remove saved relay?"),
      isPresented: $confirmingClear,
      titleVisibility: .visible
    ) {
      Button("Remove saved relay", role: .destructive) {
        app.clearOwnRelayDiscovery()
        result = nil
        editing = false
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The access key will be removed from this device's Keychain. Paired computers stay on this device.")
    }
  }

  private func waits(_ computer: AccountComputer) -> Bool {
    if case .added(let id) = computer.state { app.pairingRequests.waits(on: id) } else { false }
  }

  private func loadHosts() async {
    guard app.ownRelayDiscovery != nil else {
      result = nil
      return
    }
    loading = true
    defer { loading = false }
    result = await app.ownRelayHosts(includePaired: true)
  }
}

/// 已保存的自建中继摘要区块：展示域名、脱敏密钥尾号、SPKI 证书锁定状态与更换/清除入口。
private struct OwnRelaySavedSummarySection: View {
  let summary: OwnRelayDiscoverySummary
  let onChange: () -> Void
  let onRemove: () -> Void

  var body: some View {
    Section {
      HStack(spacing: 12) {
        MarkTile(size: .small) { Image(icon: .relay).font(Typography.icon(17)).foregroundStyle(Palette.iconInk) }
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: summary.name)
            .font(Typography.scaled(16, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          HStack(spacing: 6) {
            Text(verbatim: summary.maskedKey)
              .font(Typography.mono(12.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
            if summary.isPinned {
              Pill("Cert pinned", tone: .blue)
            }
          }
        }
        Spacer(minLength: 4)
      }
      .padding(.vertical, 2)

      Button(action: onChange) {
        Label("Change relay or key", image: .key)
      }
      .labelStyle(TintedLabelStyle())

      Button(role: .destructive, action: onRemove) {
        Label("Remove saved relay", image: .trash)
          .foregroundStyle(Palette.dangerStrong)
      }
    } header: {
      Text("Saved self-hosted relay")
    } footer: {
      FormFootnoteMark {
        Text("Stored in this device's Keychain and never sent to Kettu's servers.")
      }
    }
  }
}

/// 自建中继发现页的在线电脑列表区块，处理加载态、401/404/不可达错误与单台/批量配对。
private struct OwnRelayDiscoveryHostListSection: View {
  let summary: OwnRelayDiscoverySummary
  let result: OwnRelayHosts?
  let computers: [AccountComputer]
  let connectable: [AccountHost]
  let loading: Bool
  let waits: (AccountComputer) -> Bool
  let onRefresh: () -> Void
  let onUpdateKey: () -> Void
  let onConnect: (AccountHost) -> Void
  let onConnectAll: ([AccountHost]) -> Void
  let onAnswer: (String) -> Void

  var body: some View {
    Section {
      switch result {
      case .listed:
        ForEach(computers) { computer in
          AccountComputerRow(
            computer: computer,
            waiting: waits(computer),
            connect: { if let host = computer.host { onConnect(host) } },
            answer: { if case .added(let id) = computer.state { onAnswer(id) } }
          )
        }
        if computers.isEmpty {
          Text("No discoverable computers are online on \(summary.name) right now.")
            .foregroundStyle(Palette.ink3)
        }
        if connectable.count >= 2 {
          Button {
            onConnectAll(connectable)
          } label: {
            Label("Connect all \(connectable.count) with one code", image: .link)
          }
          .labelStyle(TintedLabelStyle())
          .fontWeight(.medium)
        }

      case .keyRefused:
        VStack(alignment: .leading, spacing: 10) {
          Banner(tone: .bad, icon: .alert) {
            Text("The relay refused this access key. It may be wrong or reset on the relay server.")
          }
          Button("Update key", action: onUpdateKey)
            .buttonStyle(.secondary(.regular, fill: true))
        }
        .formBareRow()

      case .unsupported:
        Banner(tone: .warn, icon: .alert) {
          Text("This self-hosted relay doesn't support discovery yet. Update kettu-relay to the latest version.")
        }
        .formBareRow()

      case .unreachable:
        VStack(alignment: .leading, spacing: 10) {
          Banner(tone: .warn, icon: .alert) {
            Text("Couldn't reach \(summary.name). Check the relay address, certificate, and network connection.")
          }
          Button("Try again", action: onRefresh)
            .buttonStyle(.secondary(.regular, fill: true))
        }
        .formBareRow()

      case nil:
        HStack(spacing: 10) {
          DotMatrix(phase: .fetch, size: 14, tint: Palette.ink3)
          Text("Looking for computers…").foregroundStyle(Palette.ink3)
        }
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
      }
    } header: {
      HStack {
        CountedHeader(title: Text("Computers on this relay"), count: computers.count)
        Spacer()
        Button(action: onRefresh) {
          HStack(spacing: 5) {
            if loading {
              DotMatrix(phase: .fetch, size: 12, tint: Palette.ink3)
            } else {
              Image(icon: .refresh).font(Typography.icon(14))
            }
            Text("Refresh")
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
        }
        .buttonStyle(.plain)
        .disabled(loading)
        .accessibilityLabel("Refresh")
      }
    } footer: {
      FormFootnoteMark {
        Text(
          "Connecting shows a 6-digit code on both devices. Confirm it on that computer or on another paired device."
        )
      }
    }
  }
}

/// 自建中继发现链接输入与编辑表单：支持粘贴自动拆分、证书指纹展示、本地校验与 Keychain 保存。
private struct OwnRelayDiscoveryConfigForm: View {
  private enum Field: Hashable { case address, key }

  let existing: OwnRelayDiscoverySummary?
  let onSaved: () -> Void
  let onCancel: (() -> Void)?

  @Environment(AppModel.self) private var app
  @State private var address = ""
  @State private var key = ""
  @State private var pin: String?
  @State private var pinFor = ""
  @State private var showsKey = false
  @State private var errorMessage: String?
  @State private var initialized = false
  @FocusState private var focused: Field?

  /// 当前输入已满足基础格式要求，允许尝试保存。
  private var ready: Bool {
    guard let link = OwnRelay.parse(address), OwnRelay.problem(link.url) == nil else { return false }
    let resolvedKey = key.isEmpty ? link.key : key
    return resolvedKey.map(OwnRelay.isAccessKey) ?? false
  }

  /// 当前地址对应的已提取 SPKI 指纹。
  private var activePin: String? {
    guard let origin = Relay.origin(of: address) else { return nil }
    return pinFor == origin ? pin : nil
  }

  var body: some View {
    Section {
      TextField(text: $address, prompt: Text(verbatim: "https://relay.example.com#key=krk_…")) {
        Text("Address, or the link the relay printed")
      }
      .font(Typography.mono(15))
      .keyboardType(.URL)
      .textContentType(.URL)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .focused($focused, equals: .address)
      .onChange(of: address) { old, text in
        errorMessage = nil
        if text.contains("#") || text.count > old.count + 1 { split(text) }
      }

      Button {
        pasteFromClipboard()
      } label: {
        Label("Paste relay link", image: .link)
      }
      .labelStyle(TintedLabelStyle())

      if activePin != nil {
        LabeledContent {
          Pill("Cert pinned", tone: .blue)
        } label: {
          Text("Certificate")
        }
      }
    } header: {
      Text("Address, or the link the relay printed")
    } footer: {
      FormFootnoteMark {
        Text(
          "Paste the full link printed by kettu-relay to fill the address, access key, and certificate pin automatically."
        )
      }
    }

    Section {
      HStack {
        Group {
          if showsKey {
            TextField(text: $key, prompt: Text(verbatim: "krk_…")) { Text("Access key") }
          } else {
            SecureField(text: $key, prompt: Text(verbatim: "krk_…")) { Text("Access key") }
          }
        }
        .font(Typography.mono(15))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .focused($focused, equals: .key)
        .onChange(of: key) { _, _ in errorMessage = nil }

        Button {
          showsKey.toggle()
        } label: {
          Image(icon: showsKey ? .eyeOff : .eye).foregroundStyle(Palette.ink3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsKey ? Text("Hide the key") : Text("Show the key"))
      }
    } header: {
      Text("Access key")
    } footer: {
      FormFootnoteMark {
        if let errorMessage {
          HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(icon: .alert).font(Typography.icon(13)).foregroundStyle(Palette.dangerStrong)
            Text(verbatim: errorMessage).foregroundStyle(Palette.dangerStrong)
          }
          .font(Typography.facts)
        }
        Text(
          "Saved securely in this device's Keychain so you can find computers on your relay without a Kettu account."
        )
      }
    }

    Section {
      VStack(spacing: 10) {
        Button {
          save()
        } label: {
          Text("Save & find computers").frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(!ready)

        if let onCancel {
          Button("Cancel", action: onCancel)
            .buttonStyle(.secondary(.large, fill: true))
        }
      }
      .onAppear {
        guard !initialized else { return }
        initialized = true
        if let existing {
          address = existing.url
          pin = existing.pin
          pinFor = existing.url
          focused = .key
        } else {
          focused = .address
        }
      }
      .formBareRow()
    }
  }

  /// 解析完整自建中继链接，自动拆分地址、密钥与证书指纹。
  private func split(_ text: String) {
    guard let link = OwnRelay.parse(text), link.key != nil || link.pin != nil else { return }
    address = link.url
    if let parsedKey = link.key { key = parsedKey }
    pin = link.pin
    pinFor = link.url
  }

  /// 从系统剪贴板读取并自动拆分自建中继链接。
  private func pasteFromClipboard() {
    errorMessage = nil
    guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
      errorMessage = String(localized: "Nothing to paste from the clipboard.")
      return
    }
    guard let link = OwnRelay.parse(text) else {
      errorMessage = String(localized: "Not a relay address. Use https:// and the relay's name or IP address.")
      return
    }
    address = link.url
    if let parsedKey = link.key { key = parsedKey }
    pin = link.pin
    pinFor = link.url
  }

  /// 校验输入并保存至本机 Keychain，随后立即清空表单明文密钥。
  private func save() {
    errorMessage = nil
    guard let parsed = OwnRelay.parse(address) else {
      errorMessage = String(localized: "Not a relay address. Use https:// and the relay's name or IP address.")
      return
    }
    if let problem = OwnRelay.problem(parsed.url) {
      errorMessage = Self.addressProblemMessage(problem)
      return
    }
    let resolvedKey =
      key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? parsed.key : key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let resolvedKey, OwnRelay.isAccessKey(resolvedKey) else {
      errorMessage = String(localized: "Enter the access key the relay printed.")
      return
    }
    let resolvedPin = parsed.pin ?? (pinFor == parsed.url ? pin : nil)
    let link = OwnRelay.Link(url: parsed.url, key: resolvedKey, pin: resolvedPin)
    do {
      try app.saveOwnRelayDiscovery(link)
      // 保存完成后立即清空内存中的明文密钥输入。
      key = ""
      onSaved()
    } catch let error as OwnRelayDiscoveryStore.SaveError {
      errorMessage = Self.saveErrorMessage(error)
    } catch {
      errorMessage = String(localized: "Couldn't save the access key in this device's Keychain.")
    }
  }

  private static func addressProblemMessage(_ problem: OwnRelay.AddressProblem) -> String {
    switch problem {
    case .address:
      String(localized: "Not a relay address. Use https:// and the relay's name or IP address.")
    case .kettu:
      String(localized: "That's the Kettu relay. Sign in to use official Kettu relay discovery instead.")
    case .http:
      String(localized: "Use https. Plain http works only for a loopback relay address.")
    }
  }

  private static func saveErrorMessage(_ error: OwnRelayDiscoveryStore.SaveError) -> String {
    switch error {
    case .invalidAddress(let problem): addressProblemMessage(problem)
    case .invalidKey: String(localized: "Enter the access key the relay printed.")
    case .invalidPin: String(localized: "Invalid certificate pin. Paste the full link the relay printed.")
    }
  }
}

/// Computers 首页（`HostsView`）使用的自建中继发现区块，免登录展示已保存自建中继上的未配对在线电脑。
struct OwnRelayHomeDiscoverySection: View {
  let summary: OwnRelayDiscoverySummary
  let result: OwnRelayHosts?
  let loading: Bool
  let onRefresh: () -> Void
  let onManage: () -> Void
  let onConnect: (AccountHost) -> Void
  let onConnectAll: ([AccountHost]) -> Void

  private var hosts: [AccountHost] {
    if case .listed(let listed) = result { listed } else { [] }
  }

  var body: some View {
    Section {
      switch result {
      case .listed:
        ForEach(hosts) { host in
          AccountComputerRow(
            computer: AccountComputer(
              id: host.relayId, name: host.name, platform: host.platform, client: nil, state: .connect(host)),
            waiting: false,
            connect: { onConnect(host) },
            answer: {}
          )
        }
        if hosts.isEmpty {
          Text("No unpaired computers online on \(summary.name) right now.")
            .foregroundStyle(Palette.ink3)
        }
        if hosts.count >= 2 {
          Button {
            onConnectAll(hosts)
          } label: {
            Label("Connect all \(hosts.count) with one code", image: .link)
          }
          .labelStyle(TintedLabelStyle())
          .fontWeight(.medium)
        }

      case .keyRefused:
        HStack(spacing: 10) {
          Text("The relay refused this access key.").foregroundStyle(Palette.dangerStrong)
          Spacer()
          Button("Update key", action: onManage)
            .buttonStyle(.secondary(.small))
        }

      case .unsupported:
        Text("This self-hosted relay doesn't support discovery yet. Update kettu-relay.")
          .foregroundStyle(Palette.ink3)

      case .unreachable:
        HStack(spacing: 10) {
          Text("Couldn't reach \(summary.name).").foregroundStyle(Palette.ink3)
          Spacer()
          Button("Try again", action: onRefresh).buttonStyle(.secondary(.small))
        }

      case nil:
        HStack(spacing: 10) {
          DotMatrix(phase: .fetch, size: 14, tint: Palette.ink3)
          Text("Looking for computers…").foregroundStyle(Palette.ink3)
        }
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
      }
    } header: {
      HStack {
        CountedHeader(title: Text("On \(summary.name)"), count: hosts.count)
        Spacer()
        Button(action: onRefresh) {
          HStack(spacing: 5) {
            if loading {
              DotMatrix(phase: .fetch, size: 12, tint: Palette.ink3)
            } else {
              Image(icon: .refresh).font(Typography.icon(14))
            }
            Text("Refresh")
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
        }
        .buttonStyle(.plain)
        .disabled(loading)
        .accessibilityLabel("Refresh")
      }
    } footer: {
      FormFootnoteMark {
        Text(
          "Connecting shows a 6-digit code on both devices. Confirm it on that computer or on another paired device."
        )
      }
    }
  }
}
