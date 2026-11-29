import KettuKit
import SwiftUI
import os

extension RelayUse {
  /// Builds relay usage summary from current app state.
  @MainActor init(app: AppModel) {
    self.init(
      isSignedIn: app.account.isSignedIn,
      kettuRelayOn: app.account.relayOn,
      hosts: app.hosts.map {
        RelayHostSnapshot(
          state: $0.state, reach: $0.reach, ownRelay: $0.info.ownRelay, usesKettuRelay: $0.usesKettuRelay)
      },
      main: app.account.services.relay)
  }
}

/// What the relay regions say for the screens: the regions of this device's list and its round
/// trip to each, kept current from the region service. Settings' Connection row and the Connection
/// page read it.
@Observable
final class RelayRegionStatus {
  private(set) var snapshot = RelayRegionService.Snapshot()
  @ObservationIgnored private var watching: Task<Void, Never>?

  init(_ service: RelayRegionService) {
    let changes = service.changes()
    watching = Task { [weak self] in
      let first = await service.snapshot
      self?.take(first)
      for await _ in changes {
        guard let self else { return }
        take(await service.snapshot)
      }
    }
  }

  private func take(_ snapshot: RelayRegionService.Snapshot) {
    #if DEBUG
      if gallery { return }
    #endif
    self.snapshot = snapshot
  }

  #if DEBUG
    @ObservationIgnored private var gallery = false

    /// A gallery's regions and round trips, in place of the service's.
    func showGallery(_ snapshot: RelayRegionService.Snapshot) {
      gallery = true
      self.snapshot = snapshot
    }
  #endif

  /// "Main relay", or the region's name in the list, as "Hong Kong".
  func name(_ origin: String, main: String, language: String? = nil) -> String {
    if origin == main { return String(localized: "Main relay") }
    if let fallback = snapshot.names[origin] {
      // 优先按当前应用展示语言选择区域多语言名称，切换语言后可即时生效。
      let current =
        language ?? ShownLanguage.code ?? Bundle.main.preferredLocalizations.first
        ?? Locale.preferredLanguages.first
      return RelayRegions.localizedName(
        fallback: fallback,
        names: snapshot.localizedNames[origin] ?? [:],
        language: current)
    }
    return Relay.region(of: origin, main: main).map { String(localized: "Region \($0.uppercased())") }
      ?? String(localized: "Main relay")
  }

  /// "38 ms", this device's round trip to the region, once timed.
  func roundTrip(_ origin: String) -> String? {
    snapshot.roundTrips[origin].map { "\($0) ms" }
  }

  /// "18 ms", this device's round trip to an owner-hosted relay, once timed.
  func ownRoundTrip(_ origin: String) -> String? {
    snapshot.ownRoundTrips[origin].map { "\($0) ms" }
  }

  /// Resolves the canonical region identifier for a relay origin (`"main"` for the main relay).
  func regionId(for origin: String, main: String) -> String {
    if origin == main { return "main" }
    return snapshot.regions.first { $0.origin == origin }?.id
      ?? Relay.region(of: origin, main: main)
      ?? "main"
  }

  /// Human-readable label for a user's selected relay preference.
  func preferenceLabel(_ preference: RelayPreference, main: String) -> String {
    switch preference {
    case .automatic:
      return String(localized: "Automatic")
    case .official(let id):
      if id == "main" { return String(localized: "Main relay") }
      if let region = snapshot.regions.first(where: { $0.id == id }) {
        return name(region.origin, main: main)
      }
      if let match = snapshot.names.first(where: { Relay.region(of: $0.key, main: main) == id }) {
        return name(match.key, main: main)
      }
      return String(localized: "Region \(id.uppercased())")
    case .own(let origin):
      return OwnRelay.name(origin)
    }
  }
}

/// Connection: official relay toggle, selectable relay nodes (automatic, own relays, official
/// regions) with live speed testing, how each computer is reached now, and privacy details.
struct ConnectionView: View {
  @Environment(AppModel.self) private var app
  @State private var measuring = false

  private var main: String { app.account.services.relay }
  private var regions: RelayRegionStatus { app.account.regionStatus }

  var body: some View {
    let use = RelayUse(app: app)
    let device = UIDevice.current.model
    let signedIn = app.account.isSignedIn
    let showOfficialNodes = signedIn && app.account.relayOn
    let hasNodes = showOfficialNodes || use.hasOwnRelay
    let preference = app.account.preferredRelay

    Form {
      Section {
        if signedIn {
          Toggle(isOn: Binding(get: { app.account.relayOn }, set: { app.setRelay($0) })) {
            TwoLineLabel(
              title: Text("Use official Kettu relay"),
              note: officialToggleNote(use: use),
              icon: .relay)
          }
        } else {
          LabeledContent {
            Text("Needs an account")
          } label: {
            TwoLineLabel(
              title: Text("Official Kettu relay"),
              note: Text("Used when not on your local network"),
              icon: .relay)
          }
        }
      } footer: {
        if !signedIn {
          FormFootnoteMark {
            if use.hasOwnRelay {
              Text(
                "The official Kettu relay needs a Kettu account. Computers on your own relay still connect without one."
              )
            } else {
              Text(
                "The official Kettu relay needs a Kettu account. Without one this \(device) reaches your computers on your local network or VPN only."
              )
            }
          }
        } else if use.hasOwnRelay {
          FormFootnoteMark {
            Text("This switch controls only the official Kettu relay. Computers on your own relay stay connected.")
          }
        }
      }

      if hasNodes {
        Section {
          automaticRow(selected: preference == .automatic, use: use)
          ForEach(use.ownRelays) { own in
            ownRelayNodeRow(own, selected: preference == .own(origin: own.origin))
          }
          if showOfficialNodes {
            ForEach(regionOrigins(use), id: \.self) { origin in
              let regionId = regions.regionId(for: origin, main: main)
              regionNodeRow(
                origin,
                inUse: use.kettuOrigins.contains(origin),
                selected: preference == .official(id: regionId),
                regionId: regionId)
            }
          }
        } header: {
          Text("Relay nodes")
          Spacer(minLength: 8)
          Button {
            guard !measuring else { return }
            measuring = true
            Task {
              await app.refreshRelaySpeeds()
              measuring = false
            }
          } label: {
            HStack(spacing: 5) {
              if measuring { ProgressView().controlSize(.mini) }
              Text(measuring ? String(localized: "Testing…") : String(localized: "Test speeds"))
            }
            .font(Typography.facts)
            .foregroundStyle(Palette.primaryInk)
          }
          .disabled(measuring)
          .textCase(nil)
        } footer: {
          nodesFooter(use: use, preference: preference, showOfficial: showOfficialNodes)
        }
      }

      if !app.hosts.isEmpty {
        Section {
          ForEach(app.hosts) { reach($0) }
        } header: {
          Text("Each computer now")
        } footer: {
          FormFootnoteMark {
            Text("Kettu moves between direct and the relay by itself, without a drop.")
          }
        }
      }

      Section {
        HStack(alignment: .top, spacing: 0) {
          sees(
            Text("The relay sees"), .eye,
            [Text("Your account"), Text("Which computer"), Text("When you connect"), Text("How much data")])
          Rectangle().fill(Palette.line).frame(width: 0.5)
          sees(
            Text("It never sees"), .eyeOff,
            [
              Text("Sessions and prompts"), Text("Code and files"), Text("Sign-ins and keys"),
              Text("Anything you send"),
            ])
        }
        .formRowInsets(EdgeInsets())
      } footer: {
        FormFootnoteMark {
          Text("Those are end-to-end encrypted between this \(device) and each computer.")
        }
      }
    }
    .formPage(Text("Connection"))
    .refreshable {
      await app.refreshRelaySpeeds()
    }
  }

  private func officialToggleNote(use: RelayUse) -> Text {
    if app.account.relayOn {
      return Text("Used when not on your local network")
    }
    if use.hasOwnRelay {
      return Text("Off: only local network, VPN, or your own relay")
    }
    return Text("Off: only local network or VPN")
  }

  @ViewBuilder
  private func nodesFooter(use: RelayUse, preference: RelayPreference, showOfficial: Bool) -> some View {
    if !showOfficial, case .official = preference {
      FormFootnoteMark {
        Text("Official Kettu relay is off. Automatic or your own relay is used instead.")
      }
    } else if showOfficial && use.kettuUnreachable && use.kettuOrigins.isEmpty {
      FormFootnoteMark {
        Text("Kettu keeps trying. On your local network, computers are still reached directly.")
      }
    }
  }

  /// Selectable row for automatic routing.
  private func automaticRow(selected: Bool, use: RelayUse) -> some View {
    Button {
      app.setPreferredRelay(.automatic)
    } label: {
      HStack(spacing: 12) {
        radioIcon(selected: selected)
        VStack(alignment: .leading, spacing: 1) {
          Text("Automatic").foregroundStyle(Palette.ink)
          Text(
            use.hasOwnRelay && app.account.isSignedIn && app.account.relayOn
              ? String(localized: "Fastest across official and own relays")
              : String(localized: "Picks the fastest available path")
          )
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        Spacer(minLength: 8)
      }
      .contentShape(Rectangle())
    }
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  /// Selectable row for an owner-hosted relay node, with RTT measurement and live status.
  private func ownRelayNodeRow(_ own: OwnRelayStatus, selected: Bool) -> some View {
    let signal: HostSignal =
      switch own.state {
      case .inUse: .online
      case .unreachable: .failed
      case .standby: .offline
      }
    let stateLabel: String =
      switch (own.state, regions.ownRoundTrip(own.origin)) {
      case (.inUse, let time?): String(localized: "In use · \(time)")
      case (.inUse, nil): String(localized: "In use")
      case (.unreachable, _): String(localized: "Can't reach")
      case (.standby, let time?): String(localized: "Standing by · \(time)")
      case (.standby, nil): String(localized: "Standing by")
      }
    return Button {
      app.setPreferredRelay(.own(origin: own.origin))
    } label: {
      HStack(spacing: 12) {
        radioIcon(selected: selected)
        HStack(spacing: 6) {
          Text(verbatim: own.name)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .truncationMode(.middle)
          KindTag(Text("Own relay"))
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        Spacer(minLength: 8)
        HStack(spacing: 6) {
          ConnectionMark(signal: signal, size: 8)
          Text(verbatim: stateLabel)
        }
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
        .layoutPriority(1)
      }
      .contentShape(Rectangle())
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  /// Selectable row for an official relay region node, with RTT measurement and live status.
  private func regionNodeRow(_ origin: String, inUse: Bool, selected: Bool, regionId: String) -> some View {
    let stateLabel: String =
      switch (inUse, regions.roundTrip(origin)) {
      case (true, let time?): String(localized: "In use · \(time)")
      case (true, nil): String(localized: "In use")
      case (false, let time?): String(localized: "Standing by · \(time)")
      case (false, nil): String(localized: "Standing by")
      }
    return Button {
      app.setPreferredRelay(.official(id: regionId))
    } label: {
      HStack(spacing: 12) {
        radioIcon(selected: selected)
        Text(verbatim: regions.name(origin, main: main))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        Spacer(minLength: 8)
        HStack(spacing: 6) {
          ConnectionMark(signal: inUse ? .online : .offline, size: 8)
          Text(verbatim: stateLabel)
        }
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
        .layoutPriority(1)
      }
      .contentShape(Rectangle())
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func radioIcon(selected: Bool) -> some View {
    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
      .font(Typography.icon(18, selected ? .semibold : .regular))
      .foregroundStyle(selected ? Palette.control : Palette.ink3)
      .frame(width: 22)
  }

  /// The regions in use first, then the others of the list by this device's round trip to them.
  private func regionOrigins(_ use: RelayUse) -> [String] {
    let listed = regions.snapshot.regions.map(\.origin)
    let all = (listed.isEmpty ? [main] : listed) + use.kettuOrigins.filter { !listed.contains($0) }.sorted()
    let times = regions.snapshot.roundTrips
    return all.enumerated().sorted { a, b in
      let used = (use.kettuOrigins.contains(a.element), use.kettuOrigins.contains(b.element))
      if used.0 != used.1 { return used.0 }
      switch (times[a.element], times[b.element]) {
      case let (x?, y?) where x != y: return x < y
      case (.some, nil): return true
      case (nil, .some): return false
      default: return a.offset < b.offset
      }
    }
    .map(\.element)
  }

  /// A computer and how this device reaches it now; preserves the route label without truncation.
  private func reach(_ host: HostModel) -> some View {
    let line: Text =
      switch (host.state, host.reach) {
      case (.connected, .direct?): Text("LAN")
      case (.connected, .relay(let origin, let region)?)
      where RelayUse.isOwnReach(origin: origin, region: region, main: main):
        Text("Relay · \(OwnRelay.name(origin))")
      case (.connected, .relay(let origin, _)?): Text("Relay · \(regions.name(origin, main: main))")
      case (.connected, _), (.connecting, _), (.reconnecting, _): Text(verbatim: host.statusLabel)
      default: Text("Offline")
      }
    return HStack(spacing: 12) {
      Label {
        Text(verbatim: host.displayName)
          .lineLimit(1)
          .truncationMode(.middle)
      } icon: {
        HostIcon(host.info, size: 19, relativeTo: .callout)
      }
      Spacer(minLength: 8)
      line
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
        .layoutPriority(1)
    }
    .accessibilityElement(children: .combine)
  }

  /// One column of what the relay sees (`.sees`).
  private func sees(_ title: Text, _ icon: ImageResource, _ items: [Text]) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Image(icon: icon).font(Typography.icon(15)).foregroundStyle(Palette.iconInk)
        title.fontWeight(.semibold).foregroundStyle(Palette.ink)
      }
      .padding(.bottom, 3)
      ForEach(Array(items.enumerated()), id: \.offset) { _, item in
        item.foregroundStyle(Palette.ink2)
      }
    }
    .font(Typography.scaled(13.5, relativeTo: .footnote))
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, 12)
    .padding(.horizontal, 14)
    .padding(.bottom, 13)
    .accessibilityElement(children: .combine)
  }
}

extension RelayUse {
  var title: String {
    switch summary {
    case .signedOut: String(localized: "Needs an account")
    case .off: String(localized: "Off")
    case .kettu, .own, .both: String(localized: "Connected")
    case .unreachable: String(localized: "Can't reach the relay")
    case .standby: String(localized: "Not in use")
    }
  }
}
