import KettuKit
import SwiftUI

// What the Hosts pages share: the pages under a host's Manage, its logo on a tile, the title bar
// that names the host, rows with a second line, and errors.

/// Which of a host's sessions its page's counts open.
enum HostSessionFilter: Hashable {
  case all, running, waiting

  func includes(_ summary: SessionSummary) -> Bool {
    switch self {
    case .all: true
    case .running: summary.status.isRunning
    case .waiting: summary.attention == .permission
    }
  }
}

/// A page under a host's Manage.
enum HostPage: Hashable {
  case agents
  case harnesses
  /// A harness's page, by its default agent's id.
  case harness(String)
  case agent(String)
  case addAgent
  case remote
  case device(String)
  case activity(String)
  case addDevice
  case updates
  case report
}

/// A page under Manage, which reads what the owner manages on the host first.
struct HostManagePage: View {
  let host: HostModel
  let page: HostPage

  var body: some View {
    content.task { host.admin.start() }
  }

  @ViewBuilder private var content: some View {
    switch page {
    case .agents: AgentsPage(host: host)
    case .harnesses: HarnessesPage(host: host)
    case .harness(let id): HarnessPage(host: host, harnessId: id)
    case .agent(let id): AgentPage(host: host, agentId: id)
    case .addAgent: AddAgentPage(host: host)
    case .remote: RemoteAccessPage(host: host)
    case .device(let id): DevicePage(host: host, deviceId: id)
    case .activity(let id): DeviceActivityPage(host: host, deviceId: id)
    case .addDevice: AddDevicePage(host: host)
    case .updates: UpdatesPage(host: host)
    case .report: ReportPage(host: host)
    }
  }
}

extension HostModel {
  /// The agents set up on the host: those that can start, removed ones left out.
  var setUpAgents: [AgentStatus] {
    let agents = agents.filter { $0.canStart && $0.uninstalled != true && $0.registered != false }
    // A harness's agents sit together, in the order the host lists the harnesses.
    var order: [String] = []
    for agent in agents where !order.contains(AgentMark.harness(agent.id)) { order.append(AgentMark.harness(agent.id)) }
    return order.flatMap { harness in agents.filter { AgentMark.harness($0.id) == harness } }
  }

  /// The sessions waiting for the user's answer.
  var waitingCount: Int { visibleSessions.count { $0.attention == .permission } }
}

extension AgentStatus {
  /// Turned off in the host's settings: it never starts, and keeps everything.
  var isOff: Bool { disabled == true }
}

/// Token counts as the Hosts pages write them: 312M, 18.2M, 940K.
enum UsageText {
  static func tokens(_ count: Int) -> String {
    count.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
  }
}

/// A short dialog that names what a change costs and asks first.
struct Confirmation: Identifiable {
  let id = UUID()
  let title: String
  let message: String
  let action: String
  var destructive = true
  let run: () -> Void
}

extension View {
  /// The confirmation, when one is set, as a system alert.
  func confirmation(_ item: Binding<Confirmation?>) -> some View {
    alert(
      item.wrappedValue?.title ?? "",
      isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
      presenting: item.wrappedValue
    ) { confirmation in
      Button(confirmation.action, role: confirmation.destructive ? .destructive : nil) { confirmation.run() }
      Button("Cancel", role: .cancel) {}
    } message: { confirmation in
      Text(confirmation.message)
    }
  }

  /// An alert for a change the host refused, with its reason.
  func failureAlert(_ message: Binding<String?>, title: LocalizedStringKey = "Couldn't change it") -> some View {
    alert(
      title, isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(message.wrappedValue ?? "")
    }
  }
}

/// A row that stands in while the host has not answered, or says why it could not.
struct LoadingRow: View {
  let host: HostModel

  var body: some View {
    HStack(spacing: 10) {
      if let error = host.admin.readError, host.state.isConnected {
        Image(icon: .alertCircle).foregroundStyle(Palette.dangerStrong)
        Text(error)
      } else if host.state.isConnected {
        ProgressView().controlSize(.small)
        Text("Reading from \(host.displayName)…")
      } else {
        Image(icon: .unavailable).foregroundStyle(.tertiary)
        Text("Opens once \(host.displayName) is online.")
      }
    }
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A host's system as it reports it, "macOS 27.1 (arm64)", told apart into its parts.
enum SystemText {
  static func split(_ full: String) -> (system: String, arch: String?) {
    guard let open = full.lastIndex(of: "("), full.hasSuffix(")") else { return (full, nil) }
    let arch = String(full[full.index(after: open)..<full.index(before: full.endIndex)])
    return (full[..<open].trimmingCharacters(in: .whitespaces), arch)
  }

  /// "macOS 27.1 · Apple silicon".
  static func about(_ full: String) -> String {
    let (system, arch) = split(full)
    guard let arch else { return system }
    let mac = system.hasPrefix("macOS")
    let name =
      switch arch {
      case "arm64" where mac: String(localized: "Apple silicon")
      case "x64" where mac: String(localized: "Intel")
      default: arch
      }
    return "\(system) · \(name)"
  }
}

/// A localized text whose counts agree with their nouns, as `Text` does for a key, as a string.
enum Inflected {
  static func text(_ resource: LocalizedStringResource) -> String {
    String(AttributedString(localized: resource.shown).characters)
  }
}

extension HostModel {
  /// "Online · 2 running", "Offline · 10:42" or "Connecting…".
  var cardStatus: String {
    if let closing, state != .connected { return closing.notice }
    switch state {
    case .connected:
      let running = visibleSessions.count { $0.status.isRunning }
      return running == 0 ? String(localized: "Online") : String(localized: "Online · \(running) running")
    case .hostOffline(let since?):
      return String(localized: "Offline · \(since.formatted(date: .omitted, time: .shortened))")
    case .unreachable:
      // Too long for the card; the host's page says it can't be reached.
      guard let cachedAt else { return String(localized: "Offline") }
      return String(localized: "Offline · \(cachedAt.formatted(date: .omitted, time: .shortened))")
    default:
      return state.label
    }
  }
}
